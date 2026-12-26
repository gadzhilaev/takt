"""Run native HTTP workflows against an ephemeral, loopback-only Takt instance."""

import argparse
import os
import secrets
import shutil
import socket
import subprocess
import sys
import tempfile
import time
import urllib.request
from contextlib import contextmanager
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SERVE = """
import asyncio
import socket
import sys
import uvicorn
from pathlib import Path
from app.services import email_code_service

# The only mail recipient in this process is a disposable local test mailbox.
async def capture_otp(*, to, code, purpose):
    assert to in {"signup-kotlin@example.com", "signup-swift@example.com"}
    Path("test-inbox").write_text(code)

email_code_service.send_otp_email = capture_otp
sock = socket.socket(fileno=int(sys.argv[1]))
config = uvicorn.Config("app.main:app", log_level="warning", access_log=False)
asyncio.run(uvicorn.Server(config).serve(sockets=[sock]))
"""

SEED = """
import asyncio
from pathlib import Path
from app.db.session import AsyncSessionLocal, engine
from app.models import Notification, User
from datetime import datetime, timezone
from app.core.security import hash_password

async def main():
    async with AsyncSessionLocal() as db:
        user = User(email="qa-native@example.com", name="QA Native",
                    password_hash=hash_password(Path("password").read_text()))
        db.add(user)
        await db.flush()
        for platform in ("Kotlin", "Swift"):
            db.add(Notification(user_id=user.id, title="QA " + platform, kind="system",
                                created_at=datetime.now(timezone.utc)))
        await db.commit()
    await engine.dispose()

asyncio.run(main())
"""


@contextmanager
def temporary_backend(work):
    # Settings reads two .env files relative to the source. Never load the developer's
    # credentials or enable external integrations in the test instance.
    backend = ROOT / "backend"
    for folder in ("app", "alembic"):
        shutil.copytree(
            backend / folder,
            work / folder,
            ignore=shutil.ignore_patterns(".env*", "__pycache__", "*.pyc"),
        )
    shutil.copyfile(backend / "alembic.ini", work / "alembic.ini")
    password = work / "password"
    password.write_text(secrets.token_urlsafe(27))
    pg = str(work / "pg")
    # PostgreSQL listens only on a socket in the private temporary directory.
    env = {
        "PATH": os.environ["PATH"],
        "LC_ALL": "C",
        "HOME": str(work),
        "ENV": "test",
        "SECRET_KEY": secrets.token_hex(32),
        "DATABASE_URL": f"postgresql+asyncpg://track@/postgres?host={work}",
        "UPLOAD_DIR": str(work / "uploads"),
        "AUTO_MIGRATE": "false",
        "BACKGROUND_JOBS_ENABLED": "false",
        "SEED_DEMO_DATA": "false",
    }

    def run(*cmd):
        subprocess.run(cmd, check=True, env=env, cwd=work, stdout=subprocess.DEVNULL)

    run("initdb", "-D", pg, "-U", "track", "-A", "trust", "--locale=C", "-E", "UTF8")
    run(
        "pg_ctl",
        "-D",
        pg,
        "-l",
        str(work / "pg.log"),
        "-o",
        f"-k {work} -h ''",
        "-w",
        "start",
    )
    try:
        run(sys.executable, "-m", "alembic", "upgrade", "head")
        run(sys.executable, "-m", "alembic", "check")
        run(sys.executable, "-c", SEED)
        with socket.socket() as sock:
            sock.bind(("127.0.0.1", 0))
            port = sock.getsockname()[1]
            api = subprocess.Popen(
                [sys.executable, "-c", SERVE, str(sock.fileno())],
                env=env,
                cwd=work,
                pass_fds=(sock.fileno(),),
            )
            try:
                for _ in range(100):
                    if api.poll() is not None:
                        raise RuntimeError("The isolated API failed to start")
                    try:
                        with urllib.request.urlopen(
                            f"http://127.0.0.1:{port}/health/ready", timeout=1
                        ) as response:
                            if response.status == 200:
                                break
                    except OSError:
                        time.sleep(0.1)
                else:
                    raise RuntimeError("The isolated API did not become ready")
                yield dict(
                    os.environ,
                    TAKT_LOCAL_QA_PASSWORD_FILE=str(password),
                    TAKT_LOCAL_QA_PORT=str(port),
                )
            finally:
                api.terminate()
                try:
                    api.wait(timeout=10)
                except subprocess.TimeoutExpired:
                    api.kill()
                    api.wait()
    finally:
        run("pg_ctl", "-D", pg, "-m", "fast", "-w", "stop")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("client", choices=("ios", "android", "both"))
    args = parser.parse_args()
    with (
        tempfile.TemporaryDirectory(prefix="takt-qa-", dir="/tmp") as directory,
        temporary_backend(Path(directory)) as env,
    ):
        if args.client in ("ios", "both"):
            subprocess.run(
                ["bash", "native/qa/check-swift.sh"], cwd=ROOT, env=env, check=True
            )
        if args.client in ("android", "both"):
            subprocess.run(
                [
                    os.environ.get("GRADLE", "gradle"),
                    "-p",
                    "native/android",
                    ":app:compileDebugKotlin",
                    ":app:testDebugUnitTest",
                    "--rerun-tasks",
                ],
                cwd=ROOT,
                env=env,
                check=True,
            )


if __name__ == "__main__":
    main()

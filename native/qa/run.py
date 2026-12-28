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
import json
import socket
import sys
import uvicorn
from pathlib import Path
from app.services import email_code_service, oauth_service

# The only mail recipient in this process is a disposable local test mailbox.
async def capture_otp(*, to, code, purpose):
    assert to in {"signup-kotlin@example.com", "signup-swift@example.com"}
    Path("test-inbox").write_text(code)

# Only replace the provider boundary. The real start, state, account, session
# and refresh routes run in the temporary backend. No external OAuth traffic.
async def qa_profile(provider, code, redirect_uri, verifier, device_id, *, state=None):
    assert provider.value in ("vk", "yandex")
    assert code in ("qa-android", "qa-ios") and state and verifier
    assert redirect_uri == "https://taktapp.ru/api/v1/auth/oauth/callback"
    return oauth_service.ProviderProfile(
        provider=provider, provider_user_id=code, email_verified=True,
        email=f"{code}-{provider.value}@example.com", display_name="Test member", raw_claims={}
    )

async def qa_apple_keys(*, force=False):
    return json.loads(Path("test-jwks").read_text())

oauth_service._fetch_apple_jwks = qa_apple_keys
oauth_service._fetch_profile = qa_profile
email_code_service.send_otp_email = capture_otp
sock = socket.socket(fileno=int(sys.argv[1]))
from app.main import app
from session_fixture import fixture
from connectivity import install
install(app, fixture)
from starlette.routing import Mount
# The main app ends with the MCP catch-all mount.
app.router.routes.insert(0, Mount("/qa-session", app=fixture))
config = uvicorn.Config(app, log_level="warning", access_log=False)
server = uvicorn.Server(config)

@fixture.post("/stop-server")
async def stop_disposable_api():
    from fastapi import Response
    server.should_exit = True
    return Response(status_code=204)

asyncio.run(server.serve(sockets=[sock]))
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
        colleague = User(email="qa-colleague@example.com", name="Коллега",
                         password_hash=user.password_hash)
        db.add_all([user, colleague])
        await db.flush()
        if Path("shared-project").is_file():
            from app.services.project_service import create_project
            await create_project(db, name="Практикум", description="", color="#315F72",
                                 icon="folder", creator=colleague, member_ids=[user.id])
        if Path("large_board.py").is_file():
            from large_board import populate
            await populate(db, user)
        for platform in ("Kotlin", "Swift"):
            db.add(Notification(user_id=user.id, title="QA " + platform, kind="system",
                                created_at=datetime.now(timezone.utc)))
        await db.commit()
    await engine.dispose()

asyncio.run(main())
"""


def apple_fixture(work):
    """Provide one local identity and only its public signing key to the test API."""
    import json

    from cryptography.hazmat.primitives import serialization
    from cryptography.hazmat.primitives.asymmetric import rsa
    from jose import jwk, jwt

    key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
    public = key.public_key().public_bytes(
        serialization.Encoding.PEM, serialization.PublicFormat.SubjectPublicKeyInfo
    )
    kid = secrets.token_hex(8)
    jwks = {"keys": [{**jwk.construct(public, "RS256").to_dict(), "kid": kid}]}
    (work / "test-jwks").write_text(json.dumps(jwks))
    nonce = secrets.token_hex(32)
    claims = {
        "iss": "https://appleid.apple.com",
        "aud": "qa.takt.ios",
        "sub": "qa-apple",
        "email": "qa-apple@example.com",
        "email_verified": True,
        "exp": int(time.time()) + 600,
        "nonce": nonce,
    }
    token = jwt.encode(claims, key, algorithm="RS256", headers={"kid": kid})
    (work / "test-apple").write_text(json.dumps({"nonce": nonce, "token": token}))


@contextmanager
def temporary_backend(work, dataset="standard", scenario="login"):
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
    shutil.copyfile(ROOT / "native/qa/session_fixture.py", work / "session_fixture.py")
    shutil.copyfile(ROOT / "native/qa/connectivity.py", work / "connectivity.py")
    if scenario == "projects":
        (work / "shared-project").touch()
    if dataset == "large":
        shutil.copyfile(ROOT / "native/qa/large_board.py", work / "large_board.py")
    apple_fixture(work)
    password = work / "password"
    # Avoid smart punctuation / keyboard layout switches during secure UI entry.
    password.write_text(secrets.token_hex(16))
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
        "OAUTH_APPLE_ENABLED": "true",
        "OAUTH_APPLE_CLIENT_ID": "qa.takt.ios",
        "OAUTH_APPLE_AUDIENCES": "qa.takt.ios",
        "OAUTH_APPLE_TEAM_ID": "test-only",
        "OAUTH_APPLE_KEY_ID": "test-only",
        "OAUTH_APPLE_PRIVATE_KEY": "unused-by-native-login",
        "OAUTH_VK_ENABLED": "true",
        "OAUTH_VK_CLIENT_ID": "local-test",
        "OAUTH_VK_CLIENT_SECRET": secrets.token_hex(16),
        "OAUTH_YANDEX_ENABLED": "true",
        "OAUTH_YANDEX_CLIENT_ID": "local-test",
        "OAUTH_YANDEX_CLIENT_SECRET": secrets.token_hex(16),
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
            env["OAUTH_ALLOWED_REDIRECT_URIS"] = (
                "https://taktapp.ru/api/v1/auth/oauth/callback,"
                f"http://127.0.0.1:{port}/api/v1/auth/oauth/callback"
            )
            api = subprocess.Popen(
                [sys.executable, "-c", SERVE, str(sock.fileno())],
                env=env,
                cwd=work,
                pass_fds=(sock.fileno(),),
            )
            # The child now owns the listening descriptor. Retaining our copy
            # would accept connections after shutdown without any server.
            sock.close()
            try:
                # Startup includes Python imports on shared CI runners. This
                # budget does not affect the timed HTTP or realtime assertions.
                ready_until = time.monotonic() + 120
                while time.monotonic() < ready_until:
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
    parser.add_argument(
        "client", choices=("ios", "android", "both", "ios-ui", "android-ui", "backend")
    )
    parser.add_argument("--device", help="Dedicated simulator UDID or AVD serial")
    parser.add_argument("--theme", choices=("light", "dark"), default="light")
    parser.add_argument(
        "--output", type=Path, default=Path.home() / ".cache/takt-native/screens"
    )
    parser.add_argument("--dataset", choices=("standard", "large"), default="standard")
    parser.add_argument(
        "--scenario",
        choices=(
            "login",
            "board",
            "recovery",
            "web",
            "drag",
            "history",
            "remote-delete",
            "columns",
            "card",
            "search",
            "reorder",
            "projects",
            "invite",
        ),
        default="login",
    )
    parser.add_argument("--skip-build", action="store_true")
    args = parser.parse_args()
    if args.scenario != "login" and not args.client.endswith("-ui"):
        parser.error("The board scenario requires a device suite")
    if (
        args.scenario in ("recovery", "web", "columns", "invite")
        and args.client != "ios-ui"
    ):
        parser.error("Use ios-ui for this scenario")
    if args.dataset == "large" and args.scenario not in ("board", "search"):
        parser.error("Use --scenario board or search for a large workspace")
    if args.scenario == "search" and args.dataset != "large":
        parser.error("Search testing requires --dataset large")
    if args.client.endswith("-ui") and not args.device:
        parser.error("--device is required for UI tests")
    with (
        tempfile.TemporaryDirectory(prefix="takt-qa-", dir="/tmp") as directory,
        temporary_backend(Path(directory), args.dataset, args.scenario) as env,
    ):
        if args.client == "backend":
            from backend_tests import run_tests

            run_tests(Path(directory), ROOT / "backend")
        if args.client.endswith("-ui"):
            from device import device_test

            if args.scenario == "web":
                from web_session import browser_writer

                with browser_writer(args, env):
                    device_test(args, env)
            else:
                device_test(args, env)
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

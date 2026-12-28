"""Run pytest in a second database of run.py's private PostgreSQL instance."""

import os
import shutil
import subprocess
import sys
from pathlib import Path


def run_tests(work: Path, source: Path):
    # The regular conftest deliberately points at a developer database.
    # Its drop_all fixture must run only on a fresh socket-only cluster here.
    if (
        work.parent.resolve() != Path("/tmp").resolve()
        or not work.name.startswith("takt-qa-")
        or not (work / "pg" / "PG_VERSION").is_file()
        or not (work / ".s.PGSQL.5432").is_socket()
    ):
        raise RuntimeError("Only a new local cluster from run.py can run this suite")
    settings = {
        "PATH": os.environ["PATH"],
        "HOME": str(work),
        "ENV": "test",
        "LC_ALL": "C",
        "PYTHONDONTWRITEBYTECODE": "1",
    }
    subprocess.run(
        ["createdb", "-h", str(work), "-p", "5432", "-U", "track", "track_test"],
        check=True,
        env=settings,
        cwd=work,
    )
    # The review-account regression invokes this CLI in dry-run mode.
    (work / "scripts").mkdir()
    shutil.copyfile(
        source / "scripts/seed_review_account.py", work / "scripts/seed_review_account.py"
    )
    tests = work / "tests"
    shutil.copytree(
        source / "tests",
        tests,
        ignore=shutil.ignore_patterns(".env*", "*.pyc", "__pycache__", "bench*"),
    )
    shutil.copyfile(source / "pyproject.toml", work / "pyproject.toml")
    conftest = tests / "conftest.py"
    lines = conftest.read_text().splitlines()
    for key, value in {
        "DATABASE_URL": f"postgresql+asyncpg://track@/track_test?host={work}",
        "UPLOAD_DIR": str(work / "test-uploads"),
    }.items():
        prefix = f'os.environ["{key}"] = '
        (index,) = [i for i, line in enumerate(lines) if line.startswith(prefix)]
        lines[index] = prefix + repr(value)
    conftest.write_text("\n".join(lines) + "\n")
    subprocess.run(
        [sys.executable, "-m", "pytest", "-q", "--tb=short", "tests"],
        env=settings,
        cwd=work,
        check=True,
    )

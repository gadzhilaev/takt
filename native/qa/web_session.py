"""Serve a clean copy of this checkout's web client against the disposable API."""

import os
import shutil
import signal
import socket
import subprocess
import time
from contextlib import contextmanager
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


@contextmanager
def process(command, cwd, env, log):
    with log.open("wb") as stream:
        child = subprocess.Popen(
            command,
            env=env,
            cwd=cwd,
            start_new_session=True,
            stdout=stream,
            stderr=subprocess.STDOUT,
        )
        try:
            yield child
        finally:
            if child.poll() is None:
                os.killpg(child.pid, signal.SIGTERM)
                try:
                    child.wait(timeout=6)
                except subprocess.TimeoutExpired:
                    os.killpg(child.pid, signal.SIGKILL)
                    child.wait()


@contextmanager
def browser_writer(args, env):
    work = Path(env["TAKT_LOCAL_QA_PASSWORD_FILE"]).parent
    if not work.name.startswith("takt-qa-") or not (work / "pg/PG_VERSION").exists():
        raise ValueError("No disposable QA database")
    source = ROOT / "frontend"
    modules = Path(
        os.environ.get("TAKT_WEB_MODULES", source / "node_modules")
    ).resolve()
    for package in ("next", "@playwright/test"):
        if not (modules / package / "package.json").is_file():
            raise ValueError(f"Missing frontend dependency: {package}")
    for path in ("src", "public"):
        shutil.copytree(source / path, work / "frontend" / path)
    front = work / "frontend"
    for path in (
        "package.json",
        "next.config.mjs",
        "tsconfig.json",
        "postcss.config.mjs",
        "tailwind.config.ts",
    ):
        shutil.copyfile(source / path, front / path)
    (front / "node_modules").symlink_to(modules, target_is_directory=True)
    # No Google Fonts request. Font matching is covered by the visual suite.
    fonts = work / "fonts.cjs"
    fonts.write_text(
        "module.exports=new Proxy({},{get:()=> '@font-face { font-family: Inter; font-weight: 100 900; font-display: swap; src: local(Arial); }'});"
    )
    folder = work / "web-writer"
    folder.mkdir(mode=0o700)
    with socket.socket() as reserve:
        reserve.bind(("127.0.0.1", 0))
        port = str(reserve.getsockname()[1])
    settings = {
        "PATH": os.environ["PATH"],
        "HOME": str(work),
        "NEXT_TELEMETRY_DISABLED": "1",
        "NEXT_FONT_GOOGLE_MOCKED_RESPONSES": str(fonts),
        "BACKEND_INTERNAL_URL": "http://127.0.0.1:" + env["TAKT_LOCAL_QA_PORT"],
        "APP_PUBLIC_URL": "http://127.0.0.1:" + port,
    }
    command = [
        "node",
        str(modules / "next/dist/bin/next"),
        "dev",
        "-H",
        "127.0.0.1",
        "-p",
        port,
    ]
    with process(command, front, settings, work / "next.log") as server:
        for _ in range(150):
            if server.poll() is not None:
                raise RuntimeError("The temporary Next server exited")
            try:
                with socket.create_connection(("127.0.0.1", int(port)), timeout=0.1):
                    break
            except OSError:
                time.sleep(0.1)
        else:
            raise TimeoutError("Next did not start")
        browser = dict(
            settings,
            HOME=os.environ["HOME"],
            PW_CHANNEL=os.environ.get("PW_CHANNEL", "chrome"),
            TAKT_WEB_PORT=port,
            TAKT_WEB_FOLDER=str(folder),
            TAKT_LOCAL_QA_PORT=env["TAKT_LOCAL_QA_PORT"],
            TAKT_LOCAL_QA_PASSWORD_FILE=env["TAKT_LOCAL_QA_PASSWORD_FILE"],
        )
        command = ["node", str(ROOT / "native/qa/web_writer.mjs")]
        with process(command, work, browser, work / "writer.log") as playwright:
            try:
                yield
                if playwright.wait(timeout=25) != 0 or not (folder / "done").exists():
                    raise RuntimeError("Web mutation was not confirmed")
                dest = args.output.resolve() / "web" / args.device / args.theme
                dest.mkdir(parents=True, exist_ok=True)
                shutil.copyfile(folder / "web-created.png", dest / "web-created.png")
            finally:
                for line in (work / "writer.log").read_text().splitlines():
                    if (
                        line.startswith("failed: ")
                        and line[8:].replace(" ", "").isalpha()
                    ):
                        print("Web writer", line[:80])

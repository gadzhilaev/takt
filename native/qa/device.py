"""Run device tests against the same disposable API as the HTTP contracts."""

import json
import os
import plistlib
import re
import shutil
import subprocess
import tempfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


def run(*command, **kwargs):
    return subprocess.run(command, cwd=ROOT, check=True, **kwargs)


def output(*command):
    return run(*command, capture_output=True, text=True).stdout.strip()


def require_takt_simulator(udid):
    inventory = json.loads(output("xcrun", "simctl", "list", "devices", "booted", "-j"))
    for devices in inventory["devices"].values():
        for device in devices:
            if device["udid"] == udid and device["name"].startswith("Takt "):
                return
    raise ValueError("Pass the UDID of a booted, dedicated Takt simulator")


def extract_screenshots(result, folder):
    if not result.exists():
        return
    files = result.parent / "attachments"
    run(
        "xcrun",
        "xcresulttool",
        "export",
        "attachments",
        "--path",
        result,
        "--output-path",
        files,
    )
    manifest = json.loads((files / "manifest.json").read_text())
    for test in manifest:
        for entry in test["attachments"]:
            match = re.match(r"^takt-([a-z0-9-]+)", entry["suggestedHumanReadableName"])
            if match:
                source = files / entry["exportedFileName"]
                shutil.copyfile(source, folder / (match[1] + source.suffix))


def ios_ui(args, env):
    require_takt_simulator(args.device)
    dest = f"platform=iOS Simulator,id={args.device}"
    root = args.output.resolve()
    derived = root / "DerivedData"
    products = derived / "Build/Products"
    folder = root / "ios" / args.device / args.theme
    if args.dataset == "large":
        folder = folder / "large"
    folder.mkdir(exist_ok=True, parents=True)
    run("xcrun", "simctl", "ui", args.device, "appearance", args.theme)
    if not args.skip_build:
        run(
            "xcodebuild",
            "build-for-testing",
            "-project",
            "native/ios/TaktNative.xcodeproj",
            "-scheme",
            "TaktNative",
            "-destination",
            dest,
            "-derivedDataPath",
            derived,
            "-parallel-testing-enabled",
            "NO",
            "-quiet",
        )
    spec = max(products.glob("TaktNative_*.xctestrun"), key=lambda f: f.stat().st_mtime)
    config = plistlib.loads(spec.read_bytes())
    # Only the test runner receives the random account password. Never pass it
    # to the app through arguments, write it to the workspace or print it.
    target = config["TaktNativeUITests"]
    board = args.scenario in (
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
    )
    suite = "BoardSyncTests" if board else "LoginTests"
    seed = None
    target["EnvironmentVariables"].update(
        TAKT_LOCAL_QA_PORT=env["TAKT_LOCAL_QA_PORT"],
        TAKT_LOCAL_QA_DATASET=args.dataset,
        TAKT_LOCAL_QA_SCENARIO=args.scenario,
        TAKT_LOCAL_QA_PASSWORD=Path(env["TAKT_LOCAL_QA_PASSWORD_FILE"]).read_text(),
    )
    with (
        tempfile.TemporaryDirectory() as work,
        tempfile.NamedTemporaryFile(dir=products, suffix=".xctestrun") as private_spec,
    ):
        result = Path(work) / "UI.xcresult"
        plistlib.dump(config, private_spec)
        private_spec.flush()
        try:
            if board:
                app = products / "Debug-iphonesimulator/TaktNative.app"
                run("xcrun", "simctl", "install", args.device, app)
                container = Path(
                    output(
                        "xcrun",
                        "simctl",
                        "get_app_container",
                        args.device,
                        "ru.gadzhilaev.takt.native.ios",
                        "data",
                    )
                )
                seed = (
                    container
                    / "Library/Caches"
                    / ("qa-board-" + env["TAKT_LOCAL_QA_PORT"])
                )
                seed.parent.mkdir(exist_ok=True, parents=True)
                with seed.open("xb") as file:
                    seed.chmod(0o600)
                    file.write(Path(env["TAKT_LOCAL_QA_PASSWORD_FILE"]).read_bytes())
            run(
                "xcodebuild",
                "test-without-building",
                f"-only-testing:TaktNativeUITests/{suite}",
                "-xctestrun",
                private_spec.name,
                "-destination",
                dest,
                "-parallel-testing-enabled",
                "NO",
                "-maximum-concurrent-test-simulator-destinations",
                "1",
                "-resultBundlePath",
                result,
                "-quiet",
                timeout=300,
            )
        finally:
            if seed is not None:
                seed.unlink(missing_ok=True)
            extract_screenshots(result, folder)
            if result.exists():
                report = json.loads(
                    output(
                        "xcrun",
                        "xcresulttool",
                        "get",
                        "test-results",
                        "summary",
                        "--path",
                        result,
                    )
                )
                for failure in report.get("testFailures", []):
                    print(
                        "XCUITest failure:",
                        failure.get("testIdentifierString", suite),
                        failure.get("lineNumber", ""),
                    )
                if not report.get("passedTests", 0) and not report.get(
                    "failedTests", 0
                ):
                    raise RuntimeError("The chosen XCUITest scenario did not run")
    print(f"XCUITest passed · {folder}")


def android_ui(args, env):
    if not re.fullmatch(r"emulator-\d+", args.device):
        raise ValueError("A dedicated Takt Android emulator is required")
    adb = ("adb", "-s", args.device)
    if not output(*adb, "emu", "avd", "name").startswith("Takt"):
        raise ValueError("The Android emulator name must start with Takt")
    port = env["TAKT_LOCAL_QA_PORT"]
    endpoint = "tcp:" + port
    package = "ru.gadzhilaev.takt.nativeandroid.debug"
    dest = args.output.resolve() / "android" / args.device / args.theme
    if args.dataset == "large":
        dest = dest / "large"
    dest.mkdir(exist_ok=True, parents=True)
    if not args.skip_build:
        run(
            os.environ.get("GRADLE", "gradle"),
            "-p",
            "native/android",
            ":app:assembleDebug",
            ":app:assembleDebugAndroidTest",
        )
    apk = ROOT / "native/android/app/build/outputs/apk"
    run(*adb, "install", "-r", "-t", apk / "debug/app-debug.apk")
    run(
        *adb, "install", "-r", "-t", apk / "androidTest/debug/app-debug-androidTest.apk"
    )
    night = "yes" if args.theme == "dark" else "no"
    run(*adb, "shell", "cmd", "uimode", "night", night)
    run(*adb, "reverse", "--no-rebind", endpoint, endpoint)
    board = args.scenario == "board"
    first = "board-large.png" if args.dataset == "large" else "board-empty.png"
    files = (
        (first, "board-updated.png") if board else ("login.png", "projects-empty.png")
    )
    if board and args.dataset == "standard":
        files += ("projects-pulled.png", "board-pulled.png")
    if args.scenario == "drag":
        files = tuple(
            f"move-{name}.png"
            for name in ("before", "after", "relaunched", "error", "rollback")
        )
    if args.scenario == "history":
        files = (
            "task-author.png",
            "task-history.png",
            "task-confirm.png",
            "task-deleted.png",
        )
    if args.scenario == "remote-delete":
        files = ("task-deleted-elsewhere.png", "task-removed-from-board.png")
    if args.scenario == "card":
        files = ("card-blocked.png", "card-deadline.png")
    if args.scenario == "search":
        files = tuple(
            f"search-{suffix}.png"
            for suffix in ("title", "description", "completed", "empty", "closed")
        )
    if args.scenario == "reorder":
        files = ("reorder-before.png", "reorder-after.png", "reorder-back.png")
    private = f"run-as {package} "
    cleanup = (
        private
        + "rm -f files/qa-password "
        + " ".join(f"files/{name}" for name in files)
    )
    try:
        run(*adb, "shell", cleanup)
        with Path(env["TAKT_LOCAL_QA_PASSWORD_FILE"]).open("rb") as secret:
            run(
                *adb,
                "shell",
                "-T",
                private
                + "sh -c 'umask 077; mkdir -p files && cat > files/qa-password'",
                stdin=secret,
            )

        def instrument(case):
            test = run(
                *adb,
                "shell",
                "am",
                "instrument",
                "-w",
                "-e",
                "port",
                port,
                "-e",
                "dataset",
                args.dataset,
                "-e",
                "class",
                "ru.gadzhilaev.takt.nativeandroid." + case,
                package + ".test/androidx.test.runner.AndroidJUnitRunner",
                timeout=240,
                capture_output=True,
                text=True,
            )
            if not re.search(
                r"^OK \([1-9]\d* tests?\)", test.stdout, flags=re.MULTILINE
            ):
                # Never print field contents from a failed semantics match.
                frames = re.findall(r"\b\w+\.kt:\d+", test.stdout)
                raise RuntimeError(f"{case} failed at " + ", ".join(frames[:8]))

        if args.scenario == "history":
            instrument(
                "ProjectHistoryInstrumentedTest#historyAndAuthorDeletionRequireConfirmation"
            )
        elif args.scenario == "remote-delete":
            instrument("ProjectHistoryInstrumentedTest#remoteDeletion")
        elif args.scenario == "search":
            instrument("NativeBoardInstrumentedTest#fullBoardSearch")
        elif args.scenario == "card":
            instrument("CardTimingInstrumentedTest")
        elif args.scenario == "reorder":
            instrument("ProjectDragInstrumentedTest#reorder")
        elif args.scenario == "drag":
            instrument("feature.board.ui.BoardDragInstrumentedTest")
            instrument("ProjectDragInstrumentedTest#move")
            run(*adb, "shell", "am", "force-stop", package)
            run(*adb, "shell", private + "rm -f files/qa-password")
            instrument("ProjectDragInstrumentedTest#relaunchAndRollback")
        elif board:
            if args.dataset == "standard":
                instrument("PullRefreshInstrumentedTest")
            instrument("NativeBoardInstrumentedTest#sync")
        else:
            instrument("NativeLoginInstrumentedTest")
        for name in files:
            raw = run(
                *adb,
                "exec-out",
                "run-as",
                package,
                "cat",
                "files/" + name,
                capture_output=True,
            ).stdout
            if not raw.startswith(b"\x89PNG\r\n\x1a\n"):
                raise RuntimeError(f"No valid screenshot for {name}")
            (dest / name).write_bytes(raw)
    finally:
        try:
            run(*adb, "shell", cleanup)
        finally:
            run(*adb, "reverse", "--remove", endpoint)
    print(f"Android UI passed · {dest}")


def device_test(args, env):
    if args.client == "ios-ui":
        ios_ui(args, env)
    elif args.client == "android-ui":
        android_ui(args, env)
    else:
        raise ValueError("Unknown device suite")

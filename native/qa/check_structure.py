"""Enforce the native source limit, including core modules and UI tests."""

import sys
from pathlib import Path

NATIVE = Path(__file__).resolve().parents[1]
ROOTS = (
    (NATIVE / "ios/Sources", ("*.swift",)),
    (NATIVE / "ios/NativeCore/Sources", ("*.swift",)),
    (NATIVE / "ios/NativeCore/Tests", ("*.swift",)),
    (NATIVE / "ios/UITests", ("*.swift",)),
    (NATIVE / "android/app/src", ("*.kt", "*.java")),
    (NATIVE / "qa", ("*.swift",)),
)
LIMIT = 400


def main():
    files = [
        path
        for directory, patterns in ROOTS
        for pattern in patterns
        for path in directory.rglob(pattern)
    ]
    failed = False
    for path in sorted(files):
        count = len(path.read_text(encoding="utf-8").splitlines())
        if count > LIMIT:
            print(f"{path.relative_to(NATIVE.parent)} has {count} lines, limit {LIMIT}")
            failed = True
    print(f"Checked {len(files)} native sources")
    return int(failed or not files)


if __name__ == "__main__":
    sys.exit(main())

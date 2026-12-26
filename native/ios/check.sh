#!/usr/bin/env bash
# Verify the app sources without packaging, signing or starting a simulator.
set -euo pipefail
cd "$(dirname "$0")"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
swift test --package-path NativeCore --scratch-path "$work/package"
sdk="$(xcrun --sdk iphonesimulator --show-sdk-path)"
target="$(uname -m)-apple-ios15.0-simulator"
xcrun swiftc -swift-version 5 -parse-as-library -emit-module -module-name TaktCore \
  -sdk "$sdk" -target "$target" -emit-module-path "$work/TaktCore.swiftmodule" \
  NativeCore/Sources/TaktCore/*.swift
xcrun swiftc -swift-version 5 -parse-as-library -typecheck -sdk "$sdk" -target "$target" \
  -I "$work" Sources/*.swift

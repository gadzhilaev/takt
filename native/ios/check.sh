#!/usr/bin/env bash
# Verify the app sources without packaging, signing or starting a simulator.
set -euo pipefail
cd "$(dirname "$0")"
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
swift test --package-path NativeCore --scratch-path "$work/package"
sdk="$(xcrun --sdk iphonesimulator --show-sdk-path)"
target="$(uname -m)-apple-ios15.0-simulator"
core=()
while IFS= read -r -d '' file; do core+=("$file"); done < <(find NativeCore/Sources/TaktCore -name '*.swift' -print0)
xcrun swiftc -swift-version 5 -parse-as-library -emit-module -module-name TaktCore \
  -sdk "$sdk" -target "$target" -emit-module-path "$work/TaktCore.swiftmodule" \
  "${core[@]}"
app=()
while IFS= read -r -d '' file; do app+=("$file"); done < <(find Sources -name '*.swift' -print0)
xcrun swiftc -swift-version 5 -parse-as-library -typecheck -sdk "$sdk" -target "$target" \
  -I "$work" "${app[@]}"

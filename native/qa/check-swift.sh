#!/usr/bin/env bash
# Compile the production transport against a volatile session store on macOS.
set -euo pipefail
cd "$(dirname "$0")/.."
work="$(mktemp -d)"
trap 'rm -rf "$work"' EXIT
core=()
while IFS= read -r -d '' file; do core+=("$file"); done < <(find ios/NativeCore/Sources/TaktCore -name '*.swift' -print0)
xcrun swiftc -swift-version 5 -parse-as-library -whole-module-optimization \
  -module-name TaktCore -emit-module -emit-module-path "$work/TaktCore.swiftmodule" \
  -emit-object "${core[@]}" -o "$work/TaktCore.o"
xcrun swiftc -swift-version 5 -parse-as-library -I "$work" \
  qa/SwiftWorkflow.swift qa/SwiftRealtime.swift qa/SwiftColumns.swift qa/SwiftProjects.swift "$work/TaktCore.o" -o "$work/workflow"
"$work/workflow" "$TAKT_LOCAL_QA_PASSWORD_FILE"

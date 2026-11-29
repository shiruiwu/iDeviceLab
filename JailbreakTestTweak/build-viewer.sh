#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
APP="$ROOT/Viewer"
OUT="$ROOT/.viewer-build"
rm -rf "$OUT"; mkdir -p "$OUT"
xcodebuild -project "$APP/JailbreakTest.xcodeproj" -scheme JailbreakTest -configuration Release -sdk iphoneos -derivedDataPath "$OUT" CODE_SIGNING_ALLOWED=NO build

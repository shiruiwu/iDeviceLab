#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
: "\${THEOS:?THEOS is required}"
cd "$ROOT"
rm -rf packages release
make clean package FINALPACKAGE=1
TWEAK_DEB="$(find packages -maxdepth 1 -type f -name '*.deb' -print -quit)"
test -n "$TWEAK_DEB"
mkdir -p release
cp "$TWEAK_DEB" release/JailbreakTestTweak.deb
dpkg-deb --info release/JailbreakTestTweak.deb
dpkg-deb --contents release/JailbreakTestTweak.deb > release/package-contents.txt
grep -q 'JailbreakTestTweak.dylib' release/package-contents.txt
grep -q 'JailbreakTestTweak.plist' release/package-contents.txt

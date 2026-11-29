#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
test -n "$THEOS"
cd "$ROOT"
make clean package FINALPACKAGE=1
TWEAK_DEB="$(find packages -maxdepth 1 -name '*.deb' -print -quit)"
test -n "$TWEAK_DEB"
STAGE="$ROOT/.package-stage"
rm -rf "$STAGE"; mkdir -p "$STAGE"
dpkg-deb -x "$TWEAK_DEB" "$STAGE"
dpkg-deb -e "$TWEAK_DEB" "$STAGE/DEBIAN"
mkdir -p "$STAGE/var/jb/usr/bin"
install -m 0755 "$ROOT/bin/jbt-report" "$STAGE/var/jb/usr/bin/jbt-report"
install -m 0755 "$ROOT/layout/DEBIAN/postinst" "$STAGE/DEBIAN/postinst"
install -m 0755 "$ROOT/layout/DEBIAN/prerm" "$STAGE/DEBIAN/prerm"
mkdir -p "$ROOT/release"
dpkg-deb --build --root-owner-group "$STAGE" "$ROOT/release/JailbreakTestTweak.deb"
dpkg-deb --info "$ROOT/release/JailbreakTestTweak.deb"

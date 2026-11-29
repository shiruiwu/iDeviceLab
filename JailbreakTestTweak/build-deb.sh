#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")" && pwd)"
: "${THEOS:?THEOS is required}"
cd "$ROOT"
make clean package FINALPACKAGE=1
TWEAK_DEB="$(find packages -maxdepth 1 -name '*.deb' -print -quit)"
test -n "$TWEAK_DEB"
xcodebuild -project Viewer/JailbreakTest.xcodeproj -scheme JailbreakTest -configuration Release -sdk iphoneos -derivedDataPath "$ROOT/.viewer-build" CODE_SIGNING_ALLOWED=NO build
APP="$ROOT/.viewer-build/Build/Products/Release-iphoneos/JailbreakTest.app"
test -d "$APP"
STAGE="$ROOT/.package-stage"
rm -rf "$STAGE"; mkdir -p "$STAGE"
dpkg-deb -x "$TWEAK_DEB" "$STAGE"
dpkg-deb -e "$TWEAK_DEB" "$STAGE/DEBIAN"
mkdir -p "$STAGE/var/jb/usr/bin" "$STAGE/var/jb/Library/LaunchDaemons" "$STAGE/var/jb/Applications"
install -m 0755 "$ROOT/bin/jbt-report" "$STAGE/var/jb/usr/bin/jbt-report"
install -m 0644 "$ROOT/ReportServer/com.idevelab.jbt-reportd.plist" "$STAGE/var/jb/Library/LaunchDaemons/com.idevelab.jbt-reportd.plist"
cp -R "$APP" "$STAGE/var/jb/Applications/JailbreakTest.app"
if command -v ldid >/dev/null 2>&1; then
  ldid -S "$STAGE/var/jb/Applications/JailbreakTest.app/JailbreakTest"
fi
install -m 0755 "$ROOT/layout/DEBIAN/postinst" "$STAGE/DEBIAN/postinst"
install -m 0755 "$ROOT/layout/DEBIAN/prerm" "$STAGE/DEBIAN/prerm"
mkdir -p "$ROOT/release"
dpkg-deb --build --root-owner-group "$STAGE" "$ROOT/release/JailbreakTestTweak.deb"
dpkg-deb --info "$ROOT/release/JailbreakTestTweak.deb"
dpkg-deb --contents "$ROOT/release/JailbreakTestTweak.deb"

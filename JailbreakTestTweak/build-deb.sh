#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")" && pwd)"
: "\${THEOS:?THEOS is required}"
cd "$ROOT"

rm -rf packages release .package-stage .viewer-build
make clean package FINALPACKAGE=1
TWEAK_DEB="$(find packages -maxdepth 1 -type f -name '*.deb' -print -quit)"
test -n "$TWEAK_DEB"

ICON="$ROOT/Viewer/Assets.xcassets/AppIcon.appiconset/AppIcon.png"
swift "$ROOT/Viewer/generate-app-icon.swift" "$ICON"
xcodebuild \
  -project "$ROOT/Viewer/JailbreakTest.xcodeproj" \
  -scheme JailbreakTest \
  -configuration Release \
  -sdk iphoneos \
  -derivedDataPath "$ROOT/.viewer-build" \
  CODE_SIGNING_ALLOWED=NO \
  build

APP="$ROOT/.viewer-build/Build/Products/Release-iphoneos/JailbreakTest.app"
test -d "$APP"
test -f "$APP/Info.plist"
test -f "$APP/Assets.car"
test -x "$APP/JailbreakTest"
plutil -lint "$APP/Info.plist"
command -v ldid >/dev/null 2>&1
chmod 0755 "$APP/JailbreakTest"
ldid -S "$APP/JailbreakTest"

STAGE="$ROOT/.package-stage"
mkdir -p "$STAGE" "$STAGE/DEBIAN"
dpkg-deb -x "$TWEAK_DEB" "$STAGE"
dpkg-deb -e "$TWEAK_DEB" "$STAGE/DEBIAN"

mkdir -p "$STAGE/var/jb/usr/bin"
mkdir -p "$STAGE/var/jb/Library/LaunchDaemons"
mkdir -p "$STAGE/var/jb/Applications"
install -m 0755 "$ROOT/bin/jbt-report" "$STAGE/var/jb/usr/bin/jbt-report"
install -m 0644 "$ROOT/ReportServer/com.idevelab.jbt-reportd.plist" \
  "$STAGE/var/jb/Library/LaunchDaemons/com.idevelab.jbt-reportd.plist"
cp -R "$APP" "$STAGE/var/jb/Applications/JailbreakTest.app"
chmod 0755 "$STAGE/var/jb/Applications/JailbreakTest.app/JailbreakTest"
ldid -S "$STAGE/var/jb/Applications/JailbreakTest.app/JailbreakTest"

install -m 0755 "$ROOT/layout/DEBIAN/postinst" "$STAGE/DEBIAN/postinst"
install -m 0755 "$ROOT/layout/DEBIAN/prerm" "$STAGE/DEBIAN/prerm"

mkdir -p "$ROOT/release"
OUT="$ROOT/release/JailbreakTestTweak.deb"
rm -f "$OUT"
dpkg-deb --build --root-owner-group "$STAGE" "$OUT"
dpkg-deb --info "$OUT"
dpkg-deb --contents "$OUT" > "$ROOT/release/package-contents.txt"

grep -q 'var/jb/Applications/JailbreakTest.app/Info.plist' "$ROOT/release/package-contents.txt"
grep -q 'var/jb/Applications/JailbreakTest.app/JailbreakTest' "$ROOT/release/package-contents.txt"
grep -q 'var/jb/Library/LaunchDaemons/com.idevelab.jbt-reportd.plist' "$ROOT/release/package-contents.txt"
grep -q 'var/jb/usr/libexec/jbt-reportd' "$ROOT/release/package-contents.txt"
grep -q 'JailbreakTestTweak.dylib' "$ROOT/release/package-contents.txt"

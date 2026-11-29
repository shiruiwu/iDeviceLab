#!/var/jb/bin/sh
# Create a private, timestamped archive of one installed app's data container.
# This does not touch the app, Keychain, App Group containers, or system databases.
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd -P) || exit 1
BIN_DIR="$SCRIPT_DIR"

BACKUP_ROOT='/var/mobile/Library/Application Support/mod_hw_for_ios/app-container-backups'

if [ "$(id -u)" -ne 0 ]; then
  echo '请以 root 权限运行。' >&2
  exit 1
fi
if [ "$#" -ne 1 ]; then
  echo '用法：mod-hw-app-backup <bundle.identifier>' >&2
  exit 2
fi
BUNDLE_ID="$1"
case "$BUNDLE_ID" in
  ''|*[!A-Za-z0-9._-]*|.*|*..*|*.) echo 'Bundle ID 格式无效。' >&2; exit 2 ;;
esac
[ -x "$BIN_DIR/mod-hw-container-path" ] || { echo '缺少系统容器解析工具；未备份。' >&2; exit 3; }
MATCH="$("$BIN_DIR/mod-hw-container-path" "$BUNDLE_ID")" || exit $?
[ -d "$MATCH" ] && [ ! -L "$MATCH" ] || { echo '系统解析到的目标容器不安全。' >&2; exit 6; }

mkdir -p "$BACKUP_ROOT"
[ -d "$BACKUP_ROOT" ] && [ ! -L "$BACKUP_ROOT" ] || {
  echo '备份目录不是安全的普通目录。' >&2
  exit 7
}
BACKUP_OWNER="$(/usr/bin/stat -f '%u' "$BACKUP_ROOT" 2>/dev/null || echo invalid)"
MOBILE_UID="$(id -u mobile 2>/dev/null || echo invalid)"
[ "$MOBILE_UID" != invalid ] || {
  echo '无法定位 mobile 用户；未创建备份。' >&2
  exit 7
}
# Older builds could leave this dedicated directory owned by mobile. Only
# adopt a real directory owned by root or mobile; reject unexpected owners.
case "$BACKUP_OWNER" in
  0|"$MOBILE_UID") ;;
  *) echo '备份目录所有者异常；仅接受 root 或 mobile，未创建备份。' >&2; exit 7 ;;
esac
chown root:mobile "$BACKUP_ROOT"
chmod 0750 "$BACKUP_ROOT"
[ "$(/usr/bin/stat -f '%u:%g:%Lp' "$BACKUP_ROOT" 2>/dev/null || echo invalid)" = "0:$(id -g mobile):750" ] || {
  echo '无法安全设置备份目录为 root:mobile 0750；未创建备份。' >&2
  exit 7
}
STAMP="$(date '+%Y%m%d-%H%M%S')"
CONTAINER_ID="$(basename "$MATCH")"
BASE="$BACKUP_ROOT/$BUNDLE_ID.$STAMP.$CONTAINER_ID"
ARCHIVE="$BASE.tar.gz"
TMP="$ARCHIVE.tmp.$$"
MANIFEST="$BASE.txt"
MANIFEST_TMP="$MANIFEST.tmp.$$"
COMMITTED=0
cleanup_backup() {
  rm -f "$TMP" "$MANIFEST_TMP"
  if [ "$COMMITTED" -ne 1 ]; then
    rm -f "$ARCHIVE" "$MANIFEST"
  fi
}
# EXIT performs cleanup; signal handlers exit so the EXIT trap always runs.
trap 'cleanup_backup' EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM
if [ -e "$ARCHIVE" ] || [ -e "$MANIFEST" ] || [ -e "$TMP" ] || [ -e "$MANIFEST_TMP" ]; then
  echo '备份目标已存在；未覆盖现有文件。' >&2
  exit 8
fi

tar -czpf "$TMP" -C "$MATCH" .
tar -tzf "$TMP" >/dev/null
# Restore and cleanup reject links and special files. Do not publish a backup
# that passes SHA verification but cannot be safely restored.
if ! tar -tvzf "$TMP" | awk 'substr($0,1,1) != "-" && substr($0,1,1) != "d" { bad=1 } END { exit bad }'; then
  echo '目标容器含符号链接或特殊文件；为避免生成不可安全还原的备份，已中止。' >&2
  exit 9
fi
chmod 0640 "$TMP"
chown root:mobile "$TMP"
mv "$TMP" "$ARCHIVE"
HASH="$(sha256sum "$ARCHIVE" | awk '{print $1}')"
{
  echo "bundle_id=$BUNDLE_ID"
  echo "container_id=$CONTAINER_ID"
  echo "created_at=$STAMP"
  echo "archive=$(basename "$ARCHIVE")"
  echo "sha256=$HASH"
  echo 'scope=app-data-container-only'
  echo 'excluded=Keychain, App Groups, shared containers, system databases'
} > "$MANIFEST_TMP"
chmod 0640 "$MANIFEST_TMP"
chown root:mobile "$MANIFEST_TMP"
mv "$MANIFEST_TMP" "$MANIFEST"
COMMITTED=1
trap - EXIT HUP INT TERM
echo "应用数据容器备份完成：$ARCHIVE"
echo "SHA-256：$HASH"
echo '说明：此备份不包含 Keychain、App Groups 或系统级数据；尚未执行任何清理或还原。'

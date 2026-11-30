#!/var/jb/bin/sh
# Create a private, timestamped archive of one installed app's data container.
# This does not touch the app, Keychain, App Group containers, or system databases.
set -eu

APP_ROOT='/var/mobile/Containers/Data/Application'
SUPPORT_ROOT='/var/mobile/Library/Application Support'
BACKUP_PARENT="$SUPPORT_ROOT/mod_hw_for_ios"
BACKUP_ROOT="$BACKUP_PARENT/app-container-backups"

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
if [ ! -d "$APP_ROOT" ] || [ -L "$APP_ROOT" ]; then
  echo "未找到应用容器目录：$APP_ROOT" >&2
  exit 3
fi

MATCH=''
COUNT=0
for META in "$APP_ROOT"/*/.com.apple.mobile_container_manager.metadata.plist; do
  [ -f "$META" ] || continue
  IDENTIFIER="$(plutil -extract MCMMetadataIdentifier raw -o - "$META" 2>/dev/null || true)"
  if [ "$IDENTIFIER" = "$BUNDLE_ID" ]; then
    MATCH="$(dirname "$META")"
    COUNT=$((COUNT + 1))
  fi
done
if [ "$COUNT" -eq 0 ]; then
  echo "没有找到 Bundle ID 对应的数据容器：$BUNDLE_ID" >&2
  exit 4
fi
if [ "$COUNT" -ne 1 ]; then
  echo "发现 $COUNT 个匹配容器，无法安全确定目标；未备份。" >&2
  exit 5
fi
if [ ! -r "$MATCH" ] || [ ! -x "$MATCH" ] || [ -L "$MATCH" ]; then
  echo '目标容器不可读、不可访问或为符号链接。' >&2
  exit 6
fi

MOBILE_UID="$(id -u mobile 2>/dev/null || echo invalid)"
MOBILE_GID="$(id -g mobile 2>/dev/null || echo invalid)"
[ "$MOBILE_UID" != invalid ] && [ "$MOBILE_GID" != invalid ] || {
  echo '无法定位 mobile 账户；未创建备份。' >&2
  exit 7
}
for PARENT in /var/mobile /var/mobile/Library "$SUPPORT_ROOT"; do
  [ -d "$PARENT" ] && [ ! -L "$PARENT" ] || {
    echo "备份路径父目录不存在或不安全：$PARENT" >&2
    exit 7
  }
done
ensure_backup_directory() {
  DIR="$1"
  if [ -L "$DIR" ]; then
    echo "备份路径不能是符号链接：$DIR" >&2
    return 1
  fi
  if [ -e "$DIR" ]; then
    [ -d "$DIR" ] || { echo "备份路径不是目录：$DIR" >&2; return 1; }
    OWNER="$(/usr/bin/stat -f '%u' "$DIR" 2>/dev/null || echo invalid)"
    [ "$OWNER" = 0 ] || [ "$OWNER" = "$MOBILE_UID" ] || {
      echo "备份目录所有者不受信任：$DIR" >&2
      return 1
    }
  else
    mkdir "$DIR" || { echo "无法创建备份目录：$DIR" >&2; return 1; }
  fi
  chown "0:$MOBILE_GID" "$DIR" && chmod 0750 "$DIR" || {
    echo "无法设置备份目录权限：$DIR" >&2
    return 1
  }
  META="$(/usr/bin/stat -f '%u:%g:%Lp' "$DIR" 2>/dev/null || echo invalid)"
  [ "$META" = "0:$MOBILE_GID:750" ] || {
    echo "备份目录权限回读校验失败：$DIR" >&2
    return 1
  }
}
ensure_backup_directory "$BACKUP_PARENT" || exit 7
ensure_backup_directory "$BACKUP_ROOT" || exit 7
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

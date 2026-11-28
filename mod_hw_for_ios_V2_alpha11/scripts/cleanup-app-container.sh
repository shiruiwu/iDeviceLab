#!/var/jb/bin/sh
# Clear one installed app's local data container after making a verified backup.
# Queues private, non-synchronizable Keychain cleanup for the next target-app launch. App Groups and server-side data are not touched.
set -eu
fail() { echo "清理中止：$*" >&2; exit 1; }
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd -P) || exit 1
BIN_DIR="$SCRIPT_DIR"
JBROOT=$(CDPATH= cd -- /var/jb 2>/dev/null && pwd -P) || exit 1
[ -d "$JBROOT/Library/MobileSubstrate/DynamicLibraries" ] || fail "无法定位当前越狱 Bootstrap 的动态库目录。"
APP_ROOT='/var/mobile/Containers/Data/Application'
BUNDLE_ROOT='/var/containers/Bundle/Application'
BACKUP_ROOT='/var/mobile/Library/Application Support/mod_hw_for_ios/app-container-backups'
SNAPSHOT_ROOT="$BACKUP_ROOT/cleanup-snapshots"

[ "$(id -u)" -eq 0 ] || fail '请以 root 权限运行。'
[ "$#" -eq 2 ] && [ "$2" = '--confirm' ] || {
  echo '用法：mod-hw-app-clean <bundle.identifier> --confirm' >&2
  echo '此操作会清空指定 App 的整个本地数据容器；执行前自动备份。' >&2
  exit 2
}
BUNDLE_ID="$1"
case "$BUNDLE_ID" in ''|*[!A-Za-z0-9._-]*|.*|*..*|*.) fail 'Bundle ID 格式无效。' ;; esac
command -v killall >/dev/null 2>&1 || fail '缺少系统 killall，无法确认 App 已退出。'
[ -x "$BIN_DIR/mod-hw-app-backup" ] || fail '缺少 mod-hw-app-backup。'
[ -x "$BIN_DIR/mod-hw-app-backup-verify" ] || fail '缺少 mod-hw-app-backup-verify。'

APP_MATCH=''
APP_COUNT=0
for INFO in "$BUNDLE_ROOT"/*/*.app/Info.plist; do
  [ -f "$INFO" ] || continue
  IDENTIFIER="$(plutil -extract CFBundleIdentifier raw -o - "$INFO" 2>/dev/null || true)"
  if [ "$IDENTIFIER" = "$BUNDLE_ID" ]; then APP_MATCH="$INFO"; APP_COUNT=$((APP_COUNT + 1)); fi
done
[ "$APP_COUNT" -eq 1 ] || fail '无法唯一定位已安装 App。'
EXECUTABLE="$(plutil -extract CFBundleExecutable raw -o - "$APP_MATCH" 2>/dev/null || true)"
[ -n "$EXECUTABLE" ] || fail '无法读取 App 可执行文件名称。'
if killall -0 "$EXECUTABLE" >/dev/null 2>&1; then
  fail '目标 App 仍在运行，请完全退出后重试。'
else
  KILLALL_STATUS=$?
  [ "$KILLALL_STATUS" -eq 1 ] || fail '无法可靠确认 App 进程状态。'
fi

MATCH=''
COUNT=0
for META in "$APP_ROOT"/*/.com.apple.mobile_container_manager.metadata.plist; do
  [ -f "$META" ] && [ ! -L "$META" ] || continue
  IDENTIFIER="$(plutil -extract MCMMetadataIdentifier raw -o - "$META" 2>/dev/null || true)"
  if [ "$IDENTIFIER" = "$BUNDLE_ID" ]; then MATCH="$(dirname "$META")"; COUNT=$((COUNT + 1)); fi
done
[ "$COUNT" -eq 1 ] || fail "目标数据容器匹配数量为 $COUNT，不是唯一值。"
[ -d "$MATCH" ] && [ ! -L "$MATCH" ] || fail '目标数据容器路径不安全。'

# Create and verify an archive before changing anything.
BACKUP_OUTPUT="$("$BIN_DIR/mod-hw-app-backup" "$BUNDLE_ID")" || fail '自动备份失败；未清理数据。'
ARCHIVE_PATH="$(printf '%s\n' "$BACKUP_OUTPUT" | sed -n 's/^应用数据容器备份完成：//p' | tail -n 1)"
[ -n "$ARCHIVE_PATH" ] || fail '无法从备份工具结果中定位归档；未清理数据。'
ARCHIVE_NAME="$(basename "$ARCHIVE_PATH")"
"$BIN_DIR/mod-hw-app-backup-verify" "$ARCHIVE_NAME" >/dev/null || fail '自动备份校验失败；未清理数据。'

[ -d "$BACKUP_ROOT" ] && [ ! -L "$BACKUP_ROOT" ] || fail '备份目录不存在或不安全。'
[ "$(/usr/bin/stat -f '%u' "$BACKUP_ROOT" 2>/dev/null || echo invalid)" = 0 ] || fail '备份目录必须由 root 拥有。'
chown root:mobile "$BACKUP_ROOT"
chmod 0750 "$BACKUP_ROOT"
DETAIL_LIST="$(mktemp "$BACKUP_ROOT/.cleanup-archive-list.XXXXXX")" || fail '无法创建归档检查临时文件。'
SNAPSHOT_READY=0
DESTRUCTIVE_STARTED=0
SUCCESS=0
SNAPSHOT=''
cleanup_on_exit() {
  STATUS=$?
  trap - EXIT HUP INT TERM
  [ -n "$DETAIL_LIST" ] && rm -f "$DETAIL_LIST"
  if [ "$DESTRUCTIVE_STARTED" -eq 1 ] && [ "$SNAPSHOT_READY" -eq 1 ] && [ "$SUCCESS" -ne 1 ]; then
    echo '检测到清理未正常完成，正在从清理前快照自动回滚……' >&2
    if [ -d "$MATCH" ] && [ ! -L "$MATCH" ] &&
       find "$MATCH" -mindepth 1 -maxdepth 1 -exec rm -rf {} + &&
       cp -Rp "$SNAPSHOT/." "$MATCH/" &&
       diff -qr "$SNAPSHOT" "$MATCH" >/dev/null; then
      ROLLBACK_ID="$(plutil -extract MCMMetadataIdentifier raw -o - "$MATCH/.com.apple.mobile_container_manager.metadata.plist" 2>/dev/null || true)"
      if [ "$ROLLBACK_ID" = "$BUNDLE_ID" ]; then
        if [ -n "${TWEAK_FILTER:-}" ] && [ -f "${FILTER_BACKUP:-}" ]; then
          cp -p "$FILTER_BACKUP" "$TWEAK_FILTER" || {
            echo "Hook 注入白名单回滚失败；请手动恢复：$FILTER_BACKUP" >&2
            STATUS=1
          }
        fi
        echo "App 数据自动回滚成功；快照保留：$SNAPSHOT" >&2
      else
        echo "自动回滚后的容器元数据校验失败；请保留快照：$SNAPSHOT" >&2
        STATUS=1
      fi
    else
      echo "自动回滚失败；请保留快照并人工恢复：$SNAPSHOT" >&2
      STATUS=1
    fi
  fi
  exit "$STATUS"
}
trap 'cleanup_on_exit' EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

if ! tar -tvzf "$ARCHIVE_PATH" > "$DETAIL_LIST"; then
  fail '无法读取备份归档目录；已中止清理。'
fi
if ! awk 'substr($0,1,1) != "-" && substr($0,1,1) != "d" { bad=1 } END { exit bad }' "$DETAIL_LIST"; then
  fail '备份包含符号链接或特殊文件，当前还原工具无法安全处理；已中止清理。'
fi
rm -f "$DETAIL_LIST"
DETAIL_LIST=''

STAMP="$(date '+%Y%m%d-%H%M%S')"
if [ -L "$SNAPSHOT_ROOT" ]; then fail '清理快照目录不能是符号链接。'; fi
mkdir -p "$SNAPSHOT_ROOT"
[ -d "$SNAPSHOT_ROOT" ] && [ ! -L "$SNAPSHOT_ROOT" ] || fail '清理快照目录不安全。'
[ "$(/usr/bin/stat -f '%u' "$SNAPSHOT_ROOT" 2>/dev/null || echo invalid)" = 0 ] || fail '清理快照目录必须由 root 拥有。'
chmod 0700 "$SNAPSHOT_ROOT"
SNAPSHOT="$SNAPSHOT_ROOT/$BUNDLE_ID.$STAMP.pid-$$"
mkdir "$SNAPSHOT" || fail '无法创建唯一的清理前快照目录。'
chmod 0700 "$SNAPSHOT"
cp -Rp "$MATCH/." "$SNAPSHOT/" || fail '清理前快照创建失败；未清理数据。'
SNAPSHOT_READY=1

# Keep the MCM metadata marker so iOS retains the current container registration.
DESTRUCTIVE_STARTED=1
find "$MATCH" -mindepth 1 -maxdepth 1 ! -name '.com.apple.mobile_container_manager.metadata.plist' -exec rm -rf {} + ||
  fail '清理过程中发生错误；已触发自动回滚。'
CURRENT_ID="$(plutil -extract MCMMetadataIdentifier raw -o - "$MATCH/.com.apple.mobile_container_manager.metadata.plist" 2>/dev/null || true)"
[ "$CURRENT_ID" = "$BUNDLE_ID" ] || fail '容器元数据校验失败；已触发自动回滚。'
REMAINING="$(find "$MATCH" -mindepth 1 -maxdepth 1 ! -name '.com.apple.mobile_container_manager.metadata.plist' -print -quit)" || fail '清理结果目录检查失败；已触发自动回滚。'
[ -z "$REMAINING" ] || fail '清理后仍有未删除项目；已触发自动回滚。'

# App-container cleanup is the primary operation. Keychain cleanup is an optional
# follow-up: failure here must never roll back already-cleaned app data.
KEYCHAIN_STATUS='未排队'
KEYCHAIN_DETAIL=''
TWEAK_FILTER="$JBROOT/Library/MobileSubstrate/DynamicLibraries/mod_hw_for_ios.plist"
FILTER_BACKUP=''
FILTER_CHANGED=0
REQUEST_TMP=''
queue_keychain_fail() {
  KEYCHAIN_DETAIL="$1"
  if [ -n "${REQUEST_TMP:-}" ]; then rm -f "$REQUEST_TMP" || true; fi
  if [ "$FILTER_CHANGED" -eq 1 ] && [ -n "${FILTER_BACKUP:-}" ] && [ -f "$FILTER_BACKUP" ]; then
    if cp -p "$FILTER_BACKUP" "$TWEAK_FILTER"; then
      rm -f "$FILTER_BACKUP" || true
    else
      KEYCHAIN_DETAIL="$KEYCHAIN_DETAIL；Hook 白名单恢复失败，原始备份保留：$FILTER_BACKUP"
    fi
  elif [ -n "${FILTER_BACKUP:-}" ]; then
    rm -f "$FILTER_BACKUP" || true
  fi
  return 1
}
queue_keychain_cleanup() {
  [ -f "$TWEAK_FILTER" ] && [ ! -L "$TWEAK_FILTER" ] ||
    { queue_keychain_fail 'Hook 注入白名单不存在或不安全'; return 1; }
  [ "$(/usr/bin/stat -f '%u' "$TWEAK_FILTER" 2>/dev/null || echo invalid)" = 0 ] ||
    { queue_keychain_fail 'Hook 注入白名单不是 root 所有'; return 1; }
  /usr/bin/plutil -lint "$TWEAK_FILTER" >/dev/null ||
    { queue_keychain_fail 'Hook 注入白名单格式无效'; return 1; }
  FILTER_BACKUP="$SNAPSHOT_ROOT/$BUNDLE_ID.$STAMP.pid-$$.hook-filter.plist"
  cp -p "$TWEAK_FILTER" "$FILTER_BACKUP" ||
    { queue_keychain_fail '无法备份 Hook 注入白名单'; return 1; }
  FILTER_INDEX=0
  FILTER_FOUND=0
  while [ "$FILTER_INDEX" -lt 512 ]; do
    FILTER_VALUE="$(/usr/bin/plutil -extract "Filter.Bundles.$FILTER_INDEX" raw -o - "$TWEAK_FILTER" 2>/dev/null || true)"
    [ -n "$FILTER_VALUE" ] || break
    if [ "$FILTER_VALUE" = "$BUNDLE_ID" ]; then FILTER_FOUND=1; break; fi
    FILTER_INDEX=$((FILTER_INDEX + 1))
  done
  if [ "$FILTER_FOUND" -eq 0 ]; then
    [ "$FILTER_INDEX" -lt 512 ] ||
      { queue_keychain_fail 'Hook 注入白名单条目过多'; return 1; }
    FILTER_CHANGED=1
    /usr/bin/plutil -insert "Filter.Bundles.$FILTER_INDEX" -string "$BUNDLE_ID" "$TWEAK_FILTER" ||
      { queue_keychain_fail '无法注册目标 App 的 Hook 注入范围'; return 1; }
    /usr/bin/plutil -lint "$TWEAK_FILTER" >/dev/null ||
      { queue_keychain_fail '目标 App Hook 注入白名单校验失败'; return 1; }
  fi

  [ ! -L "$MATCH/Library" ] ||
    { queue_keychain_fail '目标 App 的 Library 是符号链接'; return 1; }
  mkdir -p "$MATCH/Library" ||
    { queue_keychain_fail '无法创建目标 App 的 Library 目录'; return 1; }
  CACHE_DIR="$MATCH/Library/Caches"
  mkdir -p "$CACHE_DIR" ||
    { queue_keychain_fail '无法创建 Keychain 清理任务目录'; return 1; }
  [ -d "$MATCH/Library" ] && [ ! -L "$MATCH/Library" ] &&
    [ -d "$CACHE_DIR" ] && [ ! -L "$CACHE_DIR" ] ||
    { queue_keychain_fail 'Keychain 任务目录类型不安全'; return 1; }
  chown mobile:mobile "$MATCH/Library" "$CACHE_DIR" &&
    chmod 0700 "$MATCH/Library" "$CACHE_DIR" ||
    { queue_keychain_fail '无法设置 Keychain 任务目录权限'; return 1; }

  REQUEST_ID="$(/usr/bin/od -An -N16 -tx1 /dev/urandom | tr -d ' \n')"
  [ "${#REQUEST_ID}" -eq 32 ] ||
    { queue_keychain_fail '无法生成 Keychain 清理任务编号'; return 1; }
  REQUEST_PATH="$CACHE_DIR/.modhw-keychain-clean.request.plist"
  RESULT_PATH="$CACHE_DIR/.modhw-keychain-clean.result.plist"
  REQUEST_TMP="$REQUEST_PATH.tmp.$REQUEST_ID"
  rm -f "$REQUEST_PATH" "$RESULT_PATH" "$REQUEST_TMP" ||
    { queue_keychain_fail '无法清理旧的 Keychain 任务文件'; return 1; }
  umask 077
  if ! cat > "$REQUEST_TMP" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>bundleIdentifier</key><string>$BUNDLE_ID</string>
<key>requestID</key><string>$REQUEST_ID</string>
</dict></plist>
EOF
  then
    queue_keychain_fail '写入 Keychain 清理任务失败'
    return 1
  fi
  chown mobile:mobile "$REQUEST_TMP" &&
    chmod 0600 "$REQUEST_TMP" &&
    mv "$REQUEST_TMP" "$REQUEST_PATH" ||
    { queue_keychain_fail '发布 Keychain 清理任务失败'; return 1; }
  KEYCHAIN_DETAIL='目标 App 私有 Keychain 清理任务已排队；首次打开目标 App 后执行。'
  return 0
}

if queue_keychain_cleanup; then
  KEYCHAIN_STATUS='已排队'
else
  KEYCHAIN_STATUS="未排队：$KEYCHAIN_DETAIL"
fi

SUCCESS=1
echo "App 本地数据容器清理完成：$BUNDLE_ID"
echo "自动备份：$ARCHIVE_NAME"
echo "回滚快照：$SNAPSHOT"
echo "Keychain 状态：$KEYCHAIN_STATUS"
if [ "$KEYCHAIN_STATUS" = '已排队' ]; then echo '范围：仅目标 App 私有 application-identifier 访问组的本机条目；共享 Keychain 组及 iCloud 同步条目不删除。'; else echo "Keychain 说明：$KEYCHAIN_DETAIL；App 本地数据清理不受影响。"; fi
echo '范围：仅目标 App 私有 application-identifier 访问组的本机条目；共享 Keychain 组及 iCloud 同步条目不删除。'
echo 'App Groups、共享容器、系统数据库、通知/云端记录或服务端数据不在清理范围内。'

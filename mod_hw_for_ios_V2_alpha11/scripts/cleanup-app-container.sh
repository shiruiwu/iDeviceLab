#!/var/jb/bin/sh
# Clear one installed app's local data container without creating an archive.
# Keychain is queued separately for execution inside the target app process.
set -eu
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd -P) || exit 1
BIN_DIR="$SCRIPT_DIR"

fail() { echo "清理中止：$*" >&2; exit 1; }
[ "$(id -u)" -eq 0 ] || fail '请以 root 权限运行。'
[ "$#" -eq 2 ] && [ "$2" = '--confirm' ] || {
  echo '用法：mod-hw-app-clean <bundle.identifier> --confirm' >&2
  echo '此操作直接清空指定 App 的本地数据容器，不创建备份。' >&2
  exit 2
}
BUNDLE_ID="$1"
case "$BUNDLE_ID" in ''|*[!A-Za-z0-9._-]*|.*|*..*|*.) fail 'Bundle ID 格式无效。' ;; esac
command -v killall >/dev/null 2>&1 || fail '缺少系统 killall，无法确认 App 已退出。'
[ -x "$BIN_DIR/mod-hw-container-path" ] || fail '缺少系统应用注册表查询工具。'

EXECUTABLE="$("$BIN_DIR/mod-hw-container-path" --executable "$BUNDLE_ID")" || fail '无法通过 LaunchServices 唯一定位目标 App；未清理数据。'
case "$EXECUTABLE" in ''|*/*|*..*) fail 'LaunchServices 返回的 App 可执行文件名称不安全。' ;; esac
if killall -0 "$EXECUTABLE" >/dev/null 2>&1; then
  fail '目标 App 仍在运行，请完全退出后重试。'
else
  KILLALL_STATUS=$?
  [ "$KILLALL_STATUS" -eq 1 ] || fail '无法可靠确认 App 进程状态。'
fi

MATCH="$("$BIN_DIR/mod-hw-container-path" "$BUNDLE_ID")" || fail '无法通过系统容器注册表唯一定位目标 App 数据容器。'
[ -d "$MATCH" ] && [ ! -L "$MATCH" ] || fail '系统解析到的目标数据容器路径不安全。'
MARKER="$MATCH/.com.apple.mobile_container_manager.metadata.plist"
[ -f "$MARKER" ] && [ ! -L "$MARKER" ] || fail '系统解析到的目标容器缺少有效注册标记；未清理数据。'
# mod-hw-container-path validates MCMMetadataIdentifier via Foundation. Avoid
# plutil's raw extraction here: some jailbreak builds return no value for it.
VERIFIED_MATCH="$("$BIN_DIR/mod-hw-container-path" "$BUNDLE_ID")" || fail '目标容器注册信息校验失败；未清理数据。'
[ "$VERIFIED_MATCH" = "$MATCH" ] || fail '目标容器路径在校验期间发生变化；未清理数据。'

STATUS_DIR='/var/mobile/Library/Preferences/com.modhw.ios.hook-status'
STATUS_PATH="$STATUS_DIR/$BUNDLE_ID.keychain.plist"

# Preserve only iOS's container registration marker. This module deliberately
# performs no archive, checksum snapshot, or automatic rollback.
if ! find "$MATCH" -mindepth 1 -maxdepth 1 ! -name '.com.apple.mobile_container_manager.metadata.plist' -exec rm -rf {} +; then
  fail '清理过程中发生错误；本地数据可能已部分删除，未安排 Keychain 清理。'
fi
[ -f "$MARKER" ] && [ ! -L "$MARKER" ] || fail '清理后目标容器注册标记异常；请检查目标 App。'
VERIFIED_MATCH="$("$BIN_DIR/mod-hw-container-path" "$BUNDLE_ID")" || fail '清理后容器注册信息校验失败；请检查目标 App。'
[ "$VERIFIED_MATCH" = "$MATCH" ] || fail '清理后系统解析的容器路径发生变化；请检查目标 App。'
REMAINING="$(find "$MATCH" -mindepth 1 -maxdepth 1 ! -name '.com.apple.mobile_container_manager.metadata.plist' -print -quit)" ||
  fail '无法核验清理结果；请检查目标 App。'
[ -z "$REMAINING" ] || fail '清理后仍有本地数据项目；请检查目标 App。'

# Queue the private Keychain deletion for the target app's next launch. A queue
# failure does not misreport or undo the already completed local-data cleanup.
queue_keychain_cleanup() {
  MOBILE_UID="$(id -u mobile 2>/dev/null || echo invalid)"
  MOBILE_GID="$(id -g mobile 2>/dev/null || echo invalid)"
  [ "$MOBILE_UID" != invalid ] && [ "$MOBILE_GID" != invalid ] || return 1
  PREFERENCES_DIR='/var/mobile/Library/Preferences'
  [ -d "$PREFERENCES_DIR" ] && [ ! -L "$PREFERENCES_DIR" ] || return 1
  [ "$(/usr/bin/stat -f '%u:%g' "$PREFERENCES_DIR" 2>/dev/null || echo invalid)" = "$MOBILE_UID:$MOBILE_GID" ] || return 1
  if [ -L "$STATUS_DIR" ] || { [ -e "$STATUS_DIR" ] && [ ! -d "$STATUS_DIR" ]; }; then return 1; fi
  mkdir -p "$STATUS_DIR" || return 1
  [ -d "$STATUS_DIR" ] && [ ! -L "$STATUS_DIR" ] || return 1
  chown mobile:mobile "$STATUS_DIR" && chmod 0700 "$STATUS_DIR" || return 1
  [ "$(/usr/bin/stat -f '%u:%g:%Lp' "$STATUS_DIR" 2>/dev/null || echo invalid)" = "$MOBILE_UID:$MOBILE_GID:700" ] || return 1
  if [ -e "$STATUS_PATH" ] || [ -L "$STATUS_PATH" ]; then
    [ -f "$STATUS_PATH" ] && [ ! -L "$STATUS_PATH" ] || return 1
    chown mobile:mobile "$STATUS_PATH" && chmod 0600 "$STATUS_PATH" || return 1
  fi
  CACHE_DIR="$MATCH/Library/Caches"
  mkdir -p "$CACHE_DIR" || return 1
  [ -d "$MATCH/Library" ] && [ ! -L "$MATCH/Library" ] || return 1
  [ -d "$CACHE_DIR" ] && [ ! -L "$CACHE_DIR" ] || return 1
  chown mobile:mobile "$MATCH/Library" "$CACHE_DIR" || return 1
  chmod 0700 "$MATCH/Library" "$CACHE_DIR" || return 1

  REQUEST_ID="$(/usr/bin/od -An -N16 -tx1 /dev/urandom | tr -d ' \n')"
  [ "${#REQUEST_ID}" -eq 32 ] || return 1
  REQUEST_PATH="$CACHE_DIR/.modhw-keychain-clean.request.plist"
  REQUEST_TMP="$REQUEST_PATH.tmp.$REQUEST_ID"
  RESULT_PATH="$CACHE_DIR/.modhw-keychain-clean.result.plist"
  rm -f "$REQUEST_PATH" "$RESULT_PATH" "$REQUEST_TMP" || return 1
  umask 077
  cat > "$REQUEST_TMP" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>bundleIdentifier</key><string>$BUNDLE_ID</string>
<key>requestID</key><string>$REQUEST_ID</string>
</dict></plist>
EOF
  chown mobile:mobile "$REQUEST_TMP" && chmod 0600 "$REQUEST_TMP" && mv "$REQUEST_TMP" "$REQUEST_PATH" || {
    rm -f "$REQUEST_TMP" "$REQUEST_PATH"
    return 1
  }

  STATUS_TMP="$STATUS_PATH.tmp.$REQUEST_ID"
  cat > "$STATUS_TMP" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>bundleIdentifier</key><string>$BUNDLE_ID</string>
<key>requestID</key><string>$REQUEST_ID</string>
<key>state</key><string>pending</string>
</dict></plist>
EOF
  chown mobile:mobile "$STATUS_TMP" && chmod 0600 "$STATUS_TMP" && mv "$STATUS_TMP" "$STATUS_PATH" || {
    rm -f "$STATUS_TMP" "$REQUEST_PATH"
    return 1
  }
  return 0
}

if queue_keychain_cleanup; then
  echo "App 本地数据容器清理完成：$BUNDLE_ID"
  echo 'Keychain 私有条目已排队：打开目标 App 一次后执行。'
  echo 'Keychain 范围仅限目标 App 私有 application-identifier 组的本机条目；共享组和 iCloud 同步条目不清理。'
else
  echo "App 本地数据容器清理完成：$BUNDLE_ID"
  echo 'Keychain 清理未能排队；本地容器已清理。请先检查 Hook 状态目录权限，再单独重试 Keychain 排队。' >&2
fi
echo 'App Groups、共享容器、系统数据库、云端与服务端数据不在清理范围内。'

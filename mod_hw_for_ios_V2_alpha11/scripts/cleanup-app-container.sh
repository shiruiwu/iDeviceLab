#!/var/jb/bin/sh
# Clear a single installed app's private data container directly.
# No app-data backup or rollback is performed. Keychain cleanup is queued
# separately and must never undo a completed container clear.
set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd -P) || exit 1
BIN_DIR="$SCRIPT_DIR"
JBROOT=$(CDPATH= cd -- "$BIN_DIR/../.." && pwd -P) || exit 1
APP_ROOT='/var/mobile/Containers/Data/Application'
BUNDLE_ROOT='/var/containers/Bundle/Application'

fail() { echo "清理中止：$*" >&2; exit 1; }
[ "$(id -u)" -eq 0 ] || fail '请以 root 权限运行。'
[ "$#" -eq 2 ] && [ "$2" = '--confirm' ] || {
  echo '用法：mod-hw-app-clean <bundle.identifier> --confirm' >&2
  echo '此操作会直接清空指定 App 的整个本地数据容器，不创建备份或回滚快照。' >&2
  exit 2
}
BUNDLE_ID="$1"
case "$BUNDLE_ID" in ''|*[!A-Za-z0-9._-]*|.*|*..*|*.) fail 'Bundle ID 格式无效。' ;; esac
command -v killall >/dev/null 2>&1 || fail '缺少系统 killall，无法确认 App 已退出。'

# Resolve exactly one installed app and require it to be closed before deletion.
APP_MATCH=''
APP_COUNT=0
INFO_COUNT=0
PARSED_COUNT=0
MATCH_PATHS=''
PLUTIL="$(command -v plutil 2>/dev/null || true)"
if [ -z "$PLUTIL" ]; then fail "PATH 中找不到 plutil，无法读取已安装 App 的 Bundle ID（PATH=$PATH）。"; fi
for INFO in "$BUNDLE_ROOT"/*/*.app/Info.plist; do
  [ -f "$INFO" ] || continue
  INFO_COUNT=$((INFO_COUNT + 1))
  IDENTIFIER="$("$PLUTIL" -extract CFBundleIdentifier raw -o - "$INFO" 2>/dev/null || true)"
  [ -n "$IDENTIFIER" ] && PARSED_COUNT=$((PARSED_COUNT + 1))
  if [ "$IDENTIFIER" = "$BUNDLE_ID" ]; then
    APP_MATCH="$INFO"
    APP_COUNT=$((APP_COUNT + 1))
    MATCH_PATHS="${MATCH_PATHS}${MATCH_PATHS:+; }$INFO"
  fi
done
if [ "$APP_COUNT" -ne 1 ]; then
  fail "无法唯一定位已安装 App：Bundle ID=$BUNDLE_ID；Bundle 根目录=$BUNDLE_ROOT；Info.plist 候选=$INFO_COUNT；成功解析 Bundle ID=$PARSED_COUNT；匹配数=$APP_COUNT；plutil=$PLUTIL；匹配路径=${MATCH_PATHS:-无}。"
fi
EXECUTABLE="$(plutil -extract CFBundleExecutable raw -o - "$APP_MATCH" 2>/dev/null || true)"
[ -n "$EXECUTABLE" ] || fail '无法读取 App 可执行文件名称。'
if killall -0 "$EXECUTABLE" >/dev/null 2>&1; then
  fail '目标 App 仍在运行，请完全退出后重试。'
else
  KILLALL_STATUS=$?
  [ "$KILLALL_STATUS" -eq 1 ] || fail '无法可靠确认 App 进程状态。'
fi

# Match by the system container registration metadata, never by a guessed path.
MATCH=''
COUNT=0
for META in "$APP_ROOT"/*/.com.apple.mobile_container_manager.metadata.plist; do
  [ -f "$META" ] && [ ! -L "$META" ] || continue
  IDENTIFIER="$(plutil -extract MCMMetadataIdentifier raw -o - "$META" 2>/dev/null || true)"
  if [ "$IDENTIFIER" = "$BUNDLE_ID" ]; then MATCH="$(dirname "$META")"; COUNT=$((COUNT + 1)); fi
done
[ "$COUNT" -eq 1 ] || fail "目标数据容器匹配数量为 $COUNT，不是唯一值。"
[ -d "$MATCH" ] && [ ! -L "$MATCH" ] || fail '目标数据容器路径不安全。'

# Preserve only Apple's container registration marker so iOS keeps the app
# installation/container mapping. Everything else under this private container
# is deleted; no failure below may restore old account/cache data.
find "$MATCH" -mindepth 1 -maxdepth 1 ! -name '.com.apple.mobile_container_manager.metadata.plist' -exec rm -rf {} + ||
  fail '删除目标容器内容时发生文件系统错误；请检查执行结果并重试。'
CURRENT_ID="$(plutil -extract MCMMetadataIdentifier raw -o - "$MATCH/.com.apple.mobile_container_manager.metadata.plist" 2>/dev/null || true)"
[ "$CURRENT_ID" = "$BUNDLE_ID" ] || fail '容器元数据校验失败。'
REMAINING="$(find "$MATCH" -mindepth 1 -maxdepth 1 ! -name '.com.apple.mobile_container_manager.metadata.plist' -print -quit)" || fail '清理结果目录检查失败。'
[ -z "$REMAINING" ] || fail '清理后仍有未删除项目。'

echo "App 本地数据容器清理完成：$BUNDLE_ID"

# Keychain is handled independently by the target process on its next launch.
# Queueing/status-index problems are reported, but must not roll back or mark
# the already completed filesystem clear as failed.
KEYCHAIN_STATUS='未排队'
REQUEST_ID=''
OD="$JBROOT/usr/bin/od"
TR="$JBROOT/usr/bin/tr"
STATUS_DIR='/var/mobile/Library/Preferences/com.modhw.ios.hook-status'
STATUS_PATH="$STATUS_DIR/$BUNDLE_ID.keychain.plist"
if [ ! -x "$OD" ]; then OD="$(command -v od || true)"; fi
if [ ! -x "$TR" ]; then TR="$(command -v tr || true)"; fi
if [ -x "$OD" ] && [ -x "$TR" ] && mkdir -p "$MATCH/Library/Caches" &&
   [ -d "$MATCH/Library" ] && [ ! -L "$MATCH/Library" ]; then
  CACHE_DIR="$MATCH/Library/Caches"
  if mkdir -p "$CACHE_DIR" && [ ! -L "$CACHE_DIR" ] &&
     chown mobile:mobile "$MATCH/Library" "$CACHE_DIR" &&
     chmod 0700 "$MATCH/Library" "$CACHE_DIR"; then
    REQUEST_ID="$("$OD" -An -N16 -tx1 /dev/urandom 2>/dev/null | "$TR" -d ' \n' || true)"
    REQUEST_PATH="$CACHE_DIR/.modhw-keychain-clean.request.plist"
    RESULT_PATH="$CACHE_DIR/.modhw-keychain-clean.result.plist"
    REQUEST_TMP="$REQUEST_PATH.tmp.$$"
    if [ "${#REQUEST_ID}" -eq 32 ]; then
      rm -f "$REQUEST_PATH" "$RESULT_PATH" "$REQUEST_TMP"
      umask 077
      if cat > "$REQUEST_TMP" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>bundleIdentifier</key><string>$BUNDLE_ID</string>
<key>requestID</key><string>$REQUEST_ID</string>
</dict></plist>
EOF
      then
        if chown mobile:mobile "$REQUEST_TMP" && chmod 0600 "$REQUEST_TMP" && mv "$REQUEST_TMP" "$REQUEST_PATH"; then
          STATUS_TMP="$STATUS_PATH.tmp.$REQUEST_ID"
          # Remove any old completed record before publishing this request.
          # If writing the new status fails, the checker must report no status,
          # never mistake a previous cleanup's success for this request.
          STATUS_READY=1
          if [ -e "$STATUS_PATH" ] || [ -L "$STATUS_PATH" ]; then
            if [ -f "$STATUS_PATH" ] && [ ! -L "$STATUS_PATH" ]; then
              rm -f "$STATUS_PATH" || STATUS_READY=0
            else
              STATUS_READY=0
            fi
          fi
          if [ "$STATUS_READY" -eq 1 ] && mkdir -p "$STATUS_DIR" && [ ! -L "$STATUS_DIR" ] &&
             chown mobile:mobile "$STATUS_DIR" && chmod 0700 "$STATUS_DIR" &&
             cat > "$STATUS_TMP" <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>bundleIdentifier</key><string>$BUNDLE_ID</string>
<key>requestID</key><string>$REQUEST_ID</string>
<key>state</key><string>pending</string>
</dict></plist>
EOF
          then
            if chown mobile:mobile "$STATUS_TMP" && chmod 0600 "$STATUS_TMP" && mv "$STATUS_TMP" "$STATUS_PATH"; then
              KEYCHAIN_STATUS='已排队；目标 App 下次启动时执行'
            else
              rm -f "$STATUS_TMP"
              KEYCHAIN_STATUS='状态索引写入失败；本地数据已清理，Keychain 未确认排队'
            fi
          else
            rm -f "$STATUS_TMP"
            KEYCHAIN_STATUS='状态目录不可用；本地数据已清理，Keychain 已排队但结果状态不可见'
          fi
        else
          rm -f "$REQUEST_TMP"
          KEYCHAIN_STATUS='任务文件写入失败；本地数据已清理，Keychain 未排队'
        fi
      else
        rm -f "$REQUEST_TMP"
        KEYCHAIN_STATUS='任务文件创建失败；本地数据已清理，Keychain 未排队'
      fi
    else
      KEYCHAIN_STATUS='随机任务编号生成失败；本地数据已清理，Keychain 未排队'
    fi
  else
    KEYCHAIN_STATUS='Library/Caches 权限设置失败；本地数据已清理，Keychain 未排队'
  fi
else
  KEYCHAIN_STATUS='缺少随机数工具或 Library 目录不安全；本地数据已清理，Keychain 未排队'
fi

echo "Keychain 清理状态：$KEYCHAIN_STATUS"
echo '范围：仅目标 App 私有 application-identifier 访问组的本机条目；共享 Keychain 组及 iCloud 同步条目不删除。'
echo 'App Groups、共享容器、系统数据库、通知/云端记录或服务端数据不在清理范围内。'
exit 0

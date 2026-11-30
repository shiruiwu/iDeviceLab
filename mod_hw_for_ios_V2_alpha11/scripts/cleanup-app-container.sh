#!/var/jb/bin/sh
# Clear a single installed app's private data container directly.
# No app-data backup or rollback is performed. Keychain cleanup is queued
# separately and must never undo a completed container clear.
set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd -P) || exit 1
BIN_DIR="$SCRIPT_DIR"
JBROOT=$(CDPATH= cd -- "$BIN_DIR/../.." && pwd -P) || exit 1
APP_ROOT='/var/mobile/Containers/Data/Application'

fail() { echo "清理中止：$*" >&2; exit 1; }
[ "$(id -u)" -eq 0 ] || fail '请以 root 权限运行。'
[ "$#" -eq 4 ] && [ "$2" = '--confirm' ] || {
  echo '用法：mod-hw-app-clean <bundle.identifier> --confirm <validated-container-path> <app-executable>' >&2
  echo '此操作会直接清空指定 App 的整个本地数据容器，不创建备份或回滚快照。' >&2
  exit 2
}
BUNDLE_ID="$1"
case "$BUNDLE_ID" in ''|*[!A-Za-z0-9._-]*|.*|*..*|*.) fail 'Bundle ID 格式无效。' ;; esac
command -v killall >/dev/null 2>&1 || fail '缺少系统 killall，无法确认 App 已退出。'

# The Root Helper resolves both values with Foundation before launching this
# script. Do not rely on plutil: it is not present in every Dopamine bootstrap.
MATCH="$3"
EXECUTABLE="$4"
[ "${MATCH%/*}" = "$APP_ROOT" ] || fail 'Root Helper 提供的数据容器路径不在允许目录中。'
[ -d "$MATCH" ] && [ ! -L "$MATCH" ] || fail '目标数据容器路径不存在或不是安全目录。'
META="$MATCH/.com.apple.mobile_container_manager.metadata.plist"
[ -f "$META" ] && [ ! -L "$META" ] || fail 'Root Helper 校验过的容器注册信息缺失或类型异常。'
case "$EXECUTABLE" in ''|*/*|.|..) fail '目标 App 可执行文件名称无效。' ;; esac
if killall -0 "$EXECUTABLE" >/dev/null 2>&1; then
  fail '目标 App 仍在运行，请完全退出后重试。'
else
  KILLALL_STATUS=$?
  [ "$KILLALL_STATUS" -eq 1 ] || fail '无法可靠确认 App 进程状态。'
fi

# Preserve only Apple's container registration marker so iOS keeps the app
# installation/container mapping. Everything else under this private container
# is deleted; no failure below may restore old account/cache data.
find "$MATCH" -mindepth 1 -maxdepth 1 ! -name '.com.apple.mobile_container_manager.metadata.plist' -exec rm -rf {} + ||
  fail '删除目标容器内容时发生文件系统错误；请检查执行结果并重试。'
[ -f "$META" ] && [ ! -L "$META" ] || fail '清理后容器注册信息缺失或类型异常。'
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
echo '目标 App 下次启动时会按签名 Entitlements 清理其全部本机 Keychain 访问组和 App Group 容器；iCloud 同步条目不删除。'
echo '共享 Keychain 组和 App Group 中的数据也会被删除，并可能影响使用这些组的其他 App。系统数据、通知/云端记录及服务端数据不在清理范围内。'
exit 0

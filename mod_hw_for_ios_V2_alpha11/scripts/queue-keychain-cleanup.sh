#!/var/jb/bin/sh
# Queue private Keychain cleanup for exactly one installed app. Resolve the
# app container with the same checked helper used by the local-data cleaner.
set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd -P) || exit 1
fail() { echo "Keychain 排队失败：$*" >&2; exit 1; }
[ "$(id -u)" -eq 0 ] || fail '需要 root 权限。'
[ "$#" -eq 1 ] || fail '必须提供一个目标 Bundle ID。'
BUNDLE_ID="$1"
case "$BUNDLE_ID" in ''|*[!A-Za-z0-9._-]*|.*|*..*|*.) fail 'Bundle ID 格式无效。' ;; esac
RESOLVER="$SCRIPT_DIR/mod-hw-container-path"
[ -x "$RESOLVER" ] || fail '缺少系统容器解析工具；没有排队。'

# Both lookups must agree on the same installed target before any write.
EXECUTABLE="$("$RESOLVER" --executable "$BUNDLE_ID")" || fail '无法通过 LaunchServices 唯一定位目标 App；没有排队。'
case "$EXECUTABLE" in ''|*/*|*..*) fail '目标 App 可执行文件名不安全；没有排队。' ;; esac
command -v killall >/dev/null 2>&1 || fail '缺少进程状态检查工具；没有排队。'
if killall -0 "$EXECUTABLE" >/dev/null 2>&1; then
  fail '目标 App 仍在运行，请完全退出后再排队。'
else
  KILLALL_STATUS=$?
  [ "$KILLALL_STATUS" -eq 1 ] || fail '无法可靠确认目标 App 已退出；没有排队。'
fi
CONTAINER="$("$RESOLVER" "$BUNDLE_ID")" || fail '系统容器注册表未能唯一定位目标 App；没有排队。'
case "$CONTAINER" in /var/mobile/Containers/Data/Application/*) ;; *) fail '解析出的路径不属于 App 数据容器；没有排队。' ;; esac
[ -d "$CONTAINER" ] && [ ! -L "$CONTAINER" ] || fail '目标容器路径不安全；没有排队。'
MARKER="$CONTAINER/.com.apple.mobile_container_manager.metadata.plist"
[ -f "$MARKER" ] && [ ! -L "$MARKER" ] || fail '目标容器注册标记缺失；没有排队。'

MOBILE_UID="$(id -u mobile 2>/dev/null || echo invalid)"
MOBILE_GID="$(id -g mobile 2>/dev/null || echo invalid)"
[ "$MOBILE_UID" != invalid ] && [ "$MOBILE_GID" != invalid ] || fail '无法定位 mobile 账户；没有排队。'
OD_TOOL="$SCRIPT_DIR/od"
[ -x "$OD_TOOL" ] || OD_TOOL="$(command -v od 2>/dev/null || true)"
[ -n "$OD_TOOL" ] && [ -x "$OD_TOOL" ] || fail '找不到 rootless bootstrap 中的 od 工具；没有排队。'

LIBRARY="$CONTAINER/Library"
CACHE_DIR="$LIBRARY/Caches"
if [ -L "$LIBRARY" ] || { [ -e "$LIBRARY" ] && [ ! -d "$LIBRARY" ]; }; then fail '目标 App Library 路径不安全；没有排队。'; fi
mkdir -p "$CACHE_DIR" || fail '无法准备目标 App 请求目录；没有排队。'
[ -d "$LIBRARY" ] && [ ! -L "$LIBRARY" ] || fail '目标 App Library 目录类型不安全；没有排队。'
chown "$MOBILE_UID:$MOBILE_GID" "$LIBRARY" && chmod 0700 "$LIBRARY" || fail '无法恢复目标 App Library 目录权限；没有排队。'
[ -d "$CACHE_DIR" ] && [ ! -L "$CACHE_DIR" ] || fail '目标 App 请求目录类型不安全；没有排队。'
chown "$MOBILE_UID:$MOBILE_GID" "$CACHE_DIR" && chmod 0700 "$CACHE_DIR" || fail '无法设置目标 App 请求目录权限；没有排队。'

REQUEST_PATH="$CACHE_DIR/.modhw-keychain-clean.request.plist"
RESULT_PATH="$CACHE_DIR/.modhw-keychain-clean.result.plist"
REQUEST_EXISTS=0
REQUEST_CREATED=0
if [ -e "$REQUEST_PATH" ] || [ -L "$REQUEST_PATH" ]; then
  [ -f "$REQUEST_PATH" ] && [ ! -L "$REQUEST_PATH" ] || fail '已有请求文件类型不安全；没有排队。'
  chown "$MOBILE_UID:$MOBILE_GID" "$REQUEST_PATH" && chmod 0600 "$REQUEST_PATH" || fail '无法修复现有请求文件权限；没有排队。'
  REQUEST_BUNDLE="$(plutil -extract bundleIdentifier raw -o - "$REQUEST_PATH" 2>/dev/null || true)"
  REQUEST_ID="$(plutil -extract requestID raw -o - "$REQUEST_PATH" 2>/dev/null || true)"
  [ "$REQUEST_BUNDLE" = "$BUNDLE_ID" ] || fail '已有请求不是此目标 App 的任务；拒绝覆盖。'
  case "$REQUEST_ID" in *[!0-9a-fA-F]*|'') fail '已有请求编号无效；拒绝覆盖。' ;; esac
  [ "${#REQUEST_ID}" -eq 32 ] || fail '已有请求编号长度无效；拒绝覆盖。'
  REQUEST_EXISTS=1
  if [ -e "$RESULT_PATH" ] || [ -L "$RESULT_PATH" ]; then
    [ -f "$RESULT_PATH" ] && [ ! -L "$RESULT_PATH" ] || fail '已有结果文件类型不安全；没有排队。'
    RESULT_BUNDLE="$(plutil -extract bundleIdentifier raw -o - "$RESULT_PATH" 2>/dev/null || true)"
    RESULT_ID="$(plutil -extract requestID raw -o - "$RESULT_PATH" 2>/dev/null || true)"
    if [ "$RESULT_BUNDLE" = "$BUNDLE_ID" ] && [ "$RESULT_ID" = "$REQUEST_ID" ]; then
      rm -f "$REQUEST_PATH"
      echo "Keychain 清理任务已有 App 容器内完成回报：$BUNDLE_ID。"
      exit 0
    fi
  fi
else
  REQUEST_ID="$("$OD_TOOL" -An -N16 -tx1 /dev/urandom | tr -d ' \n')"
  [ "${#REQUEST_ID}" -eq 32 ] || fail '无法生成安全请求标识；没有排队。'
fi

umask 077
if [ "$REQUEST_EXISTS" -eq 0 ]; then
  REQUEST_TMP="$REQUEST_PATH.tmp.$("$OD_TOOL" -An -N8 -tx1 /dev/urandom | tr -d ' \n')"
  if ! (set -C; cat > "$REQUEST_TMP") <<EOF
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict><key>bundleIdentifier</key><string>$BUNDLE_ID</string><key>requestID</key><string>$REQUEST_ID</string></dict></plist>
EOF
  then
    rm -f "$REQUEST_TMP"; fail '无法安全写入目标 App 请求；没有排队。'
  fi
  chown "$MOBILE_UID:$MOBILE_GID" "$REQUEST_TMP" && chmod 0600 "$REQUEST_TMP" && mv "$REQUEST_TMP" "$REQUEST_PATH" || {
    rm -f "$REQUEST_TMP"; fail '无法安全写入目标 App 请求；没有排队。'
  }
  REQUEST_CREATED=1
fi

if [ "$REQUEST_EXISTS" -eq 1 ]; then
  echo "目标 App 已有 Keychain 清理请求：$BUNDLE_ID。打开目标 App 一次后检查结果。"
else
  echo "Keychain 清理请求已写入目标 App 容器：$BUNDLE_ID。请打开目标 App 一次，再检查清理结果。"
fi

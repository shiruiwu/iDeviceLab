#!/usr/bin/env bash
# KSHideBypass 一键编译：自动装依赖 → 装 Theos → 下 iOS SDK → make package
# 用法: ./build.sh   (Linux/macOS 均可用)
set -euo pipefail
cd "$(dirname "$0")"

OS="$(uname -s)"
echo "[*] OS = $OS"

# ---------- 1. 工具链依赖 ----------
if command -v apt-get >/dev/null 2>&1; then
    echo "[*] apt 安装依赖"
    sudo apt-get update -y
    sudo apt-get install -y clang make git perl dpkg-dev libssl-dev zlib1g-dev \
        || sudo apt-get install -y clang make git perl dpkg-dev
elif command -v brew >/dev/null 2>&1; then
    echo "[*] brew 安装依赖"
    brew install ldid dpkg make 2>/dev/null || true
fi

# ldid 兜底：包管理器没有就从源码编
if ! command -v ldid >/dev/null 2>&1; then
    echo "[*] ldid 缺失，源码编译"
    rm -rf /tmp/ldid-build
    git clone --depth 1 https://github.com/ProcursusTeam/ldid.git /tmp/ldid-build
    make -C /tmp/ldid-build -j"$(nproc 2>/dev/null || echo 2)"
    (sudo cp /tmp/ldid-build/ldid /usr/local/bin/ 2>/dev/null \
        || { mkdir -p "$HOME/.local/bin"; cp /tmp/ldid-build/ldid "$HOME/.local/bin/"; }) \
        && echo "[*] ldid 就绪"
fi

# ---------- 2. Theos ----------
export THEOS="${THEOS:-$HOME/theos}"
if [ ! -f "$THEOS/makefiles/common.mk" ]; then
    echo "[*] 克隆 Theos"
    git clone --recursive --depth 1 https://github.com/theos/theos.git "$THEOS"
fi
export PATH="$THEOS/bin:$PATH"

# ---------- 3. iOS SDK ----------
SDK_DIR="$THEOS/sdks"
mkdir -p "$SDK_DIR"
if ! ls "$SDK_DIR"/iPhoneOS*.sdk >/dev/null 2>&1; then
    echo "[*] 下载 iOS SDK (theos/sdks)"
    rm -rf /tmp/theos-sdks
    git clone --depth 1 --filter=tree:0 https://github.com/theos/sdks.git /tmp/theos-sdks
    SDK_NAME="$(git -C /tmp/theos-sdks ls-tree --name-only HEAD \
        | grep -E '^iPhoneOS.*\.sdk$' | sort -V | tail -1)"
    echo "[*] 选择 SDK: $SDK_NAME"
    git -C /tmp/theos-sdks sparse-checkout set "$SDK_NAME"
    cp -r "/tmp/theos-sdks/$SDK_NAME" "$SDK_DIR/"
fi

# ---------- 4. 编译 ----------
echo "[*] 开始编译"
make clean || true
make package -j"$(nproc 2>/dev/null || echo 4)"

echo "[*] 完成，产物："
ls -lh packages/

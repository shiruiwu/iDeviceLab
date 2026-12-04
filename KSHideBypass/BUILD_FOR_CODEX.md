# 给 Codex 的编译指令卡

> 目标：把这个目录编译成 iOS 越狱插件 `KSHideBypass.deb`。
> 已确认快手 bundle id = `com.jiangjia.gif`（已写入 KSHideBypass.plist，无需再改）。

## 最快路径（一条命令）

```bash
./build.sh
```

它会自动完成：装 clang/ldid/dpkg → 克隆 Theos → 下载 iPhoneOS SDK → `make package`。

## 手动路径（如果 build.sh 某步失败）

```bash
export THEOS=$HOME/theos
git clone --recursive --depth 1 https://github.com/theos/theos.git "$THEOS"

# 下载 iOS SDK 到 $THEOS/sdks/（确保目录下有 iPhoneOS*.sdk）
git clone --depth 1 --filter=tree:0 https://github.com/theos/sdks.git /tmp/sdks
SDK=$(git -C /tmp/sdks ls-tree --name-only HEAD | grep -E '^iPhoneOS.*\.sdk$' | sort -V | tail -1)
git -C /tmp/sdks sparse-checkout set "$SDK"
mkdir -p "$THEOS/sdks" && cp -r "/tmp/sdks/$SDK" "$THEOS/sdks/"

# 编译
make clean && make package
```

## 成功判据

- 无 `error:` 输出；
- 出现 `==> Signing KSHideBypass…`（或类似签名日志）；
- `packages/` 下生成 `com.yg.kshidebypass_1.0.0_iphoneos-arm64.deb`。

## 常见报错 → 修法（按顺序试）

| 报错 | 原因 | 处理 |
|---|---|---|
| `no SDK found` / `SDK missing` | 没下 SDK | 手动下载 iPhoneOS SDK 放 `$THEOS/sdks/` |
| `ldid: command not found` | 缺签名工具 | `git clone https://github.com/ProcursusTeam/ldid && cd ldid && make && cp ldid /usr/local/bin` |
| `_dyld_get_image_name undeclared` | SDK 头不全/过旧 | 换更新的 SDK，或在 Tweak.xm 顶部加 `extern uint32_t _dyld_image_count(void); extern const char *_dyld_get_image_name(uint32_t);` |
| `open undeclared` / `open$UNIX2003` | SDK 符号别名 | 把 `&open` 改成 `(void *)open` 并保留原 hook |
| prefs 报 `_specifiers` | Theos 版本旧 | 升级 Theos，或把 RootListController 改成静态 specifier 数组 |

## 不需要动的东西

- bundle id 已正确，别改。
- `Tweak.xm` 的 hook 逻辑已完整，除非上面报错项命中，否则别动。

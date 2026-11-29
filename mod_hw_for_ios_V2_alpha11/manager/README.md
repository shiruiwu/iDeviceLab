# mod_hw Manager — Alpha11 / Build 22

这是 Alpha11 的中文 SwiftUI 管理器，独立以 TrollStore IPA 交付。Bundle ID 为 `com.modhw.manager`，最低系统版本 iOS 16.0，设备目标为 iPhone 12 / iOS 16.2（Dopamine Rootless）。

## 主要功能

- 全局 Hook 配置与按 Bundle ID 管理的分 App 配置。
- 导入、校验和导出设备配置 plist。
- 查看已安装 App、Core 状态、Root Helper 状态和 Hook 启动记录。
- 对应用本地数据执行备份、校验、还原和备份优先的清理。
- 查看维护工具、自检结果、iPhone 12 最终验收结果和操作记录。
- 内置 IPA 编辑器入口。

## 安装与首次配对（不需要终端）

1. 在 Dopamine Rootless 环境中，通过 Sileo 安装 `mod_hw_for_ios_V2_FULL_SUITE_ALPHA11.deb`。该整合包包含原始 Hook、Core、Root Helper 和维护工具。
2. 通过 TrollStore 安装 `mod_hw_manager_trollstore_build22.ipa`。
3. 打开管理器，进入「设置 → 权限助手配对」，点击「直接配对权限助手」。
4. 配对成功后，进入「高级维护与 iPhone 12 最终验收」，先运行只读设备自检，再运行 iPhone 12 / iOS 16.2 最终验收。

配对由 Manager 的设置页面发起。Core 验证 Manager 的 App Group 通信凭据、进程 PID 和 Bundle ID；Root Helper 再验证 Core 连接，并核对当前 Manager 的代码签名 CDHash 后保存配对记录。正常的应用内配对不要求打开终端或输入 root 密码。Manager 更新后若签名变化，可在同一页面重新配对。

## Hook 配置路径

- 全局配置：`/var/mobile/Library/Preferences/com.modhw.ios.devices.plist`
- 分 App 配置：`/var/mobile/Library/Preferences/com.modhw.ios.profiles/<Bundle-ID>.plist`

目标进程启动时优先读取对应的分 App 配置，其次读取全局配置，最后才尝试旧版 `/tmp/devices.plist`。配置文件写入成功不等于目标进程已重新加载；应用配置后，按管理器提示 Respring，并强制退出、重新打开目标 App，再检查 Hook 启动记录。

## 备份、还原与清理范围

应用容器备份和还原针对明确选择的 App 本地数据容器，并带有校验及还原前回滚快照。清理采用先备份再执行的流程。App Groups、共享容器、iCloud 同步数据、服务端数据和系统管理数据库不属于普通 App 容器清理范围。

Keychain 操作是单独的受限步骤：当前流程只尝试处理目标 App 私有 application-identifier 访问组的本机条目，并可能需要在目标 App 下次启动后读取执行结果；共享 Keychain 组和 iCloud 同步条目不在范围内。该功能不等同于刷机或整机恢复出厂设置。

## 构建

在 macOS、Xcode 和 iOS SDK 环境中，从仓库根目录执行：

```sh
cd mod_hw_for_ios_V2_alpha11
bash scripts/build-trollstore-ipa.sh
```

Rootless 整合 DEB 由 Theos 构建流程生成：

```sh
make clean package FINALPACKAGE=1
bash scripts/build-diagnostics-deb.sh
bash scripts/build-core-deb.sh
bash scripts/build-unified-deb.sh
```

## 验收边界

GitHub Actions 的 Swift 语法检查、IPA/DEB 构建、包结构校验和模拟器启动检查只能证明相应构建步骤通过，不能替代 iPhone 12 / iOS 16.2 真机验收。实际 Hook 注入、Core/Helper 启动、应用内配对、配置读取和维护操作仍需在目标设备上逐项观察并记录结果。

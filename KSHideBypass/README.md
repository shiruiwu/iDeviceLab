# KSHideBypass

快手越狱检测屏蔽 + 可扩展参数注入框架（Theos tweak）。

## 检测点覆盖

| 模块 | 命名空间开关 | 覆盖内容 |
|------|-------------|---------|
| 文件检测 | `filehide.enabled` | fopen/open/access/stat/lstat/statfs + NSFileManager + NSBundle 隐藏越狱路径 |
| 进程检测 | `fork.enabled` | fork / vfork / posix_spawn 直接返回 -1 |
| 内核检测 | `sysctl.enabled` | sysctlbyname 屏蔽 security.mac / proc_enforce / vnode_enforce |
| 镜像检测 | `dyldhide.enabled` | _dyld_image_count / _dyld_get_image_name / dladdr 隐藏注入库 |
| URL 检测 | `urlhide.enabled` | UIApplication canOpenURL 屏蔽 cydia/sileo/zebra 等 |
| 环境变量 | `env.enabled` | getenv 屏蔽 DYLD_INSERT_LIBRARIES |
| 参数注入 | `spoof.*` | UIDevice / UIScreen 设备指纹伪装（示例，可扩展） |

## 构建 & 安装

```bash
# 在已装好 Theos 的 Mac/Linux 上
cd KSHideBypass
make package
make install          # 需越狱设备 ssh 可达
# 或 scp 到设备后用 Sileo/Filza 安装 .deb
```

安装后到 设置 → 快手屏蔽 里开关模块并注入参数；改完 respring 或杀掉快手重开即可（
ParamRegistry 监听 NSUserDefaultsDidChangeNotification 会热刷新）。

## 参数注入（不冲突的核心设计）

所有参数走单一 `ParamRegistry`，key 用 `命名空间.key` 形式：

- 屏蔽模块用 `filehide.*` / `fork.*` / `dyldhide.*` / `urlhide.*` / `sysctl.*` / `env.*`
- 伪装模块用 `spoof.*`

后期要加新参数，两步即可，互不干扰：

1. 在 `Tweak.xm` 新增一个 hook，用你自己的命名空间读值：
   ```objc
   // 例如注入自定义 UA 或 IDFV，用命名空间 mymod.*
   NSString *v = [[ParamRegistry shared] stringForKey:@"mymod.idfv" default:nil];
   ```
2. 在 `prefs/Resources/Root.plist` 加对应 `key` 项。

不同模块只碰自己的命名空间，共享同一份 reload 缓存，天然无变量名冲突。

## 快手 Bundle ID

默认 `com.jiangjia.gif`（App Store 版）。若无效，用下面命令确认：

```bash
# 设备上解包后查
grep -a -o 'com\.[a-z0-9.]*' /var/containers/Bundle/Application/*/kwai.app/Info.plist | head
# 或
plutil -p .../kwai.app/Info.plist | grep -i CFBundleIdentifier
```

## 追加隐藏路径

越狱环境差异导致的漏网路径，直接往偏好里塞 `filehide.extraPaths`（数组）即可，
无需重新编译：

```
defaults write com.yg.kshidebypass filehide.extraPaths -array "/xxx/yyy" "/aaa/bbb"
```

## 说明

- 快手若更新检测逻辑（比如新增内联校验、Swift 反射、字符串加密），按同样套路追加
  hook：先 `strings` / Frida 定位检测函数，再补 C/ObjC hook。
- 自身 dylib 名 `KSHideBypass` 已加入 `g_hiddenDylibFragments`，避免被镜像枚举发现。
- rootless（Dopamine/palera1n）已通过 `THEOS_PACKAGE_SCHEME = rootless` 适配，
  产物装到 `/var/jb`。

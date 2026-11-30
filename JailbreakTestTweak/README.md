# 越狱环境检测诊断（独立 Rootless DEB）

- 目标进程：com.kuaishou.nebula
- 注入方式：Logos + libhooker；仅注入上述 Bundle ID
- 安装后桌面入口：越狱检测诊断
- 默认模式：观察模式，只记录检测命中，不改变目标 App 的检测结果
- 诊断页面通过 127.0.0.1 本机回环接口读取报告；Hook 事件由目标进程发送给本机报告服务保存，避免目标 App 沙盒无法写入系统日志目录
- 本地报告服务只绑定回环地址，不监听局域网网卡
- 共存模式在管理器初始化完成后恢复 `/var/jb/`、`/Library/MobileSubstrate/` 与 `/private/preboot/` 隐藏，同时保留管理器配置、dylib 和 Substrate runtime；管理器源码无需修改
- 检测到管理器时，JBT 延迟到其他 tweak 构造函数完成后再安装测试 hooks，避免抢先影响管理器初始化
- 文件探测覆盖 NSFileManager 路径与 URL 查询、目录枚举，以及 `open/openat/faccessat/fstatat/statfs/getattrlist/readlink/readlinkat/opendir/readdir` 常见入口；相对路径会先解析，管理器路径继续透传
- 文件检测分类可点开查看记录的具体路径与结果，诊断服务最多保留最近 10000 条事件
- 诊断统计区分探测命中、已模拟返回、未模拟检测和仅观察，避免把“已模拟隐藏”的探测记录误看成目标已成功检测
- 诊断统计区始终显示“导出诊断报告”按钮；报告生成失败时会在页面显示具体错误
- 报告服务由 rootless LaunchDaemon 启动；启动诊断写入 `/var/mobile/Library/Logs/JailbreakTestTweak/install.log`
- 模拟模式优先从本机报告服务读取，避免目标 App 沙盒无法读取偏好文件造成界面与 Hook 状态不一致

## 检测项目

1. 文件路径：NSFileManager、access、stat、lstat、fopen
2. 动态库：_dyld_image_count、_dyld_get_image_name
3. URL Scheme：Cydia、Sileo、Zebra、Filza、Dopamine 等
4. 环境变量：DYLD、Substrate、libhooker、Frida 相关变量
5. 进程枚举：sysctl(KERN_PROC_*) 返回的 kinfo_proc 进程列表
6. Hook 加载状态与最近事件

## 使用

1. 在 Dopamine Rootless 环境中通过 Sileo 安装本 DEB。
2. 确认桌面出现“越狱检测诊断”图标并打开。
3. 启动目标测试 App；诊断页面每 2 秒刷新一次。
4. 查看 Hook 加载状态、检测项目计数、命中记录和最近事件。
5. 默认关闭模拟隐藏，仅观察记录；如需测试模拟结果，可在页面启用后完全退出并重新启动目标 App。
6. 可清空记录或导出 JSON 报告。

该模块在独立分支构建，不改动 main 或 mod-hw-alpha11。

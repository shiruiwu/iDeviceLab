// 快手越狱检测屏蔽 + 可扩展参数注入框架
#import <substrate.h>
#import <dlfcn.h>
#import <mach-o/dyld.h>
#import <sys/stat.h>
#import <sys/mount.h>
#import <sys/sysctl.h>
#import <sys/types.h>
#import <unistd.h>
#import <stdarg.h>
#import <fcntl.h>
#import <errno.h>
#import <spawn.h>
#import <UIKit/UIKit.h>
#import "ParamRegistry.h"

#define P_ON(ns, key, def) \
    [[ParamRegistry shared] boolForKey:[NSString stringWithFormat:@"%@.%@", ns, key] default:def]

// C-level hooks use cached flags only; they never call Objective-C/Foundation.
static BOOL g_filehideEnabled = NO;
static BOOL g_forkEnabled = NO;
static BOOL g_sysctlEnabled = NO;
static BOOL g_envEnabled = NO;
static BOOL g_dyldhideEnabled = NO;

static void refreshCFlags(void) {
    ParamRegistry *r = [ParamRegistry shared];
    g_filehideEnabled = [r boolForKey:@"filehide.enabled" default:YES];
    g_forkEnabled = [r boolForKey:@"fork.enabled" default:NO];
    g_sysctlEnabled = [r boolForKey:@"sysctl.enabled" default:NO];
    g_envEnabled = [r boolForKey:@"env.enabled" default:NO];
    g_dyldhideEnabled = [r boolForKey:@"dyldhide.enabled" default:NO];
}

// ---------- 越狱文件路径表 ----------
static const char *g_hiddenPathFragments[] = {
    "/Applications/Cydia.app", "/Applications/Sileo.app",
    "/Applications/Zebra.app", "/Applications/Filza.app",
    "/Applications/iCleaner.app",
    "/Library/MobileSubstrate/MobileSubstrate.dylib",
    "/Library/MobileSubstrate/DynamicLibraries",
    "/usr/lib/TweakInject.dylib", "/usr/lib/TweakInject",
    "/usr/lib/libsubstrate.dylib", "/usr/lib/libsubstitute.dylib",
    "/usr/lib/libhooker.dylib", "/usr/lib/libellekit.dylib",
    "/usr/bin/ssh", "/usr/sbin/sshd", "/bin/bash", "/bin/sh",
    "/etc/apt", "/etc/ssh/sshd_config", "/private/etc/apt",
    "/private/var/lib/apt", "/private/var/lib/cydia",
    "/private/var/stash", "/private/var/tmp/cydia.log",
    "/var/cache/apt", "/var/lib/apt", "/var/lib/cydia",
    "/var/log/syslog", "/var/mobile/Library/Cydia",
    "/var/mobile/Library/SBSettings",
    "/Library/PreferenceBundles/LibertyPref.bundle",
    "/Library/PreferenceBundles/ShadowPrefs.bundle",
    "/var/jb", "/var/jb/Library/MobileSubstrate", "/var/jb/usr/bin/ssh",
    NULL
};

// ---------- 需要从 dyld 镜像列表隐藏的注入库名片段 ----------
static const char *g_hiddenDylibFragments[] = {
    "Substrate", "Substitute", "TweakInject", "libhooker",
    "ElleKit", "CydiaSubstrate", "KSHideBypass", "ABypass",
    "Shadow", "Liberty", "Choicy",
    NULL
};

// Called from C hooks: deliberately C-only and safe during file-system callbacks.
static BOOL isHiddenPath(const char *p) {
    if (!p || !g_filehideEnabled) return NO;
    for (int i = 0; g_hiddenPathFragments[i]; i++)
        if (strstr(p, g_hiddenPathFragments[i])) return YES;
    return NO;
}

// Foundation-only extension paths are checked only from Objective-C methods.
static BOOL shouldHidePathObjC(const char *p) {
    if (isHiddenPath(p)) return YES;
    if (!p) return NO;
    NSArray *extra = [[ParamRegistry shared] arrayForKey:@"filehide.extraPaths" default:@[]];
    for (NSString *e in extra) {
        const char *extraPath = [e UTF8String];
        if (extraPath && extraPath[0] && strstr(p, extraPath)) return YES;
    }
    return NO;
}

static BOOL isHiddenDylib(const char *name) {
    if (!name || !g_dyldhideEnabled) return NO;
    for (int i = 0; g_hiddenDylibFragments[i]; i++)
        if (strstr(name, g_hiddenDylibFragments[i])) return YES;
    return NO;
}

static BOOL isHiddenURL(NSURL *url) {
    if (!url || !P_ON(@"urlhide", @"enabled", YES)) return NO;
    NSString *s = url.scheme.lowercaseString;
    return ([s isEqualToString:@"cydia"] || [s isEqualToString:@"sileo"] ||
            [s isEqualToString:@"zebra"] || [s isEqualToString:@"filza"] ||
            [s isEqualToString:@"undecimus"] || [s isEqualToString:@"taurine"]);
}

// ---------- C 函数原指针（前向声明） ----------
static FILE *(*orig_fopen)(const char *, const char *);
static int (*orig_open)(const char *, int, ...);
static int (*orig_access)(const char *, int);
static int (*orig_stat)(const char *, struct stat *);
static int (*orig_lstat)(const char *, struct stat *);
static int (*orig_statfs)(const char *, struct statfs *);
static pid_t (*orig_fork)(void);
static pid_t (*orig_vfork)(void);
static int (*orig_posix_spawn)(pid_t *, const char *, const posix_spawn_file_actions_t *, const posix_spawnattr_t *, char *const[], char *const[]);
static int (*orig_sysctl)(int *, u_int, void *, size_t *, const void *, size_t);
static int (*orig_sysctlbyname)(const char *, void *, size_t *, const void *, size_t);
static char *(*orig_getenv)(const char *);
static uint32_t (*orig_dyld_image_count)(void);
static const char *(*orig_dyld_get_image_name)(uint32_t);
static int (*orig_dladdr)(const void *, Dl_info *);

// ---------- C 函数实现 ----------
static FILE *hook_fopen(const char *path, const char *mode) {
    if (isHiddenPath(path)) { errno = ENOENT; return NULL; }
    return orig_fopen(path, mode);
}
static int hook_open(const char *path, int flags, ...) {
    if (isHiddenPath(path)) { errno = ENOENT; return -1; }

    // open() only receives a third argument when creating a file. Do not read
    // an absent variadic argument: that is undefined behavior and can crash callers.
    BOOL hasMode = (flags & O_CREAT) != 0;
#ifdef O_TMPFILE
    if ((flags & O_TMPFILE) == O_TMPFILE) hasMode = YES;
#endif
    if (hasMode) {
        va_list ap;
        va_start(ap, flags);
        int mode = va_arg(ap, int);
        va_end(ap);
        return orig_open(path, flags, mode);
    }
    return orig_open(path, flags);
}
static int hook_access(const char *path, int mode) {
    if (isHiddenPath(path)) { errno = ENOENT; return -1; }
    return orig_access(path, mode);
}
static int hook_stat(const char *path, struct stat *buf) {
    if (isHiddenPath(path)) { errno = ENOENT; return -1; }
    return orig_stat(path, buf);
}
static int hook_lstat(const char *path, struct stat *buf) {
    if (isHiddenPath(path)) { errno = ENOENT; return -1; }
    return orig_lstat(path, buf);
}
static int hook_statfs(const char *path, struct statfs *buf) {
    if (isHiddenPath(path)) { errno = ENOENT; return -1; }
    return orig_statfs(path, buf);
}
static pid_t hook_fork(void) {
    if (g_forkEnabled) { errno = ENOSYS; return -1; }
    return orig_fork();
}
static pid_t hook_vfork(void) {
    if (P_ON(@"fork", @"enabled", NO)) { errno = ENOSYS; return -1; }
    return orig_vfork();
}
static int hook_posix_spawn(pid_t *pid, const char *path, const posix_spawn_file_actions_t *fa, const posix_spawnattr_t *attr, char *const argv[], char *const envp[]) {
    if (P_ON(@"fork", @"enabled", NO)) return -1;
    return orig_posix_spawn(pid, path, fa, attr, argv, envp);
}
static int hook_sysctl(int *name, u_int namelen, void *oldp, size_t *oldlenp, const void *newp, size_t newlen) {
    // 需要时在此过滤 KERN_PROC 的 p_flag（如 P_TRACED）；默认透传
    return orig_sysctl(name, namelen, oldp, oldlenp, newp, newlen);
}
static int hook_sysctlbyname(const char *name, void *oldp, size_t *oldlenp, const void *newp, size_t newlen) {
    if (name && P_ON(@"sysctl", @"enabled", YES)) {
        if (strstr(name, "security.mac") || strstr(name, "proc_enforce") ||
            strstr(name, "vnode_enforce") || strstr(name, "cs_enforcement")) {
            errno = ENOENT; return -1;
        }
    }
    return orig_sysctlbyname(name, oldp, oldlenp, newp, newlen);
}
static char *hook_getenv(const char *name) {
    if (name && g_envEnabled) {
        if (strcmp(name, "DYLD_INSERT_LIBRARIES") == 0) return NULL;
    }
    return orig_getenv(name);
}
static uint32_t hook_dyld_image_count(void) {
    if (!g_dyldhideEnabled) return orig_dyld_image_count();
    uint32_t total = orig_dyld_image_count(), hidden = 0;
    for (uint32_t i = 0; i < total; i++) {
        const char *n = orig_dyld_get_image_name(i);
        if (isHiddenDylib(n)) hidden++;
    }
    return total - hidden;
}
static const char *hook_dyld_get_image_name(uint32_t index) {
    if (!P_ON(@"dyldhide", @"enabled", YES)) return orig_dyld_get_image_name(index);
    uint32_t total = orig_dyld_image_count();
    for (uint32_t i = 0, j = 0; i < total; i++) {
        const char *n = orig_dyld_get_image_name(i);
        if (isHiddenDylib(n)) continue;
        if (j == index) return n;
        j++;
    }
    return NULL;
}
static int hook_dladdr(const void *addr, Dl_info *info) {
    int ret = orig_dladdr(addr, info);
    if (ret && info && P_ON(@"dyldhide", @"enabled", YES) && isHiddenDylib(info->dli_fname)) {
        memset(info, 0, sizeof(Dl_info));
        return 0;
    }
    return ret;
}

// ---------- ObjC 方法 hook ----------
%hook UIApplication
- (BOOL)canOpenURL:(NSURL *)url {
    if (isHiddenURL(url)) return NO;
    return %orig;
}
%end

%hook NSFileManager
- (BOOL)fileExistsAtPath:(NSString *)path {
    if (shouldHidePathObjC(path.UTF8String)) return NO;
    return %orig;
}
- (BOOL)fileExistsAtPath:(NSString *)path isDirectory:(BOOL *)isDir {
    if (shouldHidePathObjC(path.UTF8String)) return NO;
    return %orig;
}
%end

%hook NSBundle
- (NSString *)bundlePath {
    NSString *r = %orig;
    if (shouldHidePathObjC(r.UTF8String)) return nil;
    return r;
}
- (NSString *)resourcePath {
    NSString *r = %orig;
    if (shouldHidePathObjC(r.UTF8String)) return nil;
    return r;
}
%end

// ---------- 通用参数注入（命名空间 spoof.*，可无限扩展且互不冲突） ----------
%hook UIDevice
- (NSString *)name {
    NSString *v = [[ParamRegistry shared] stringForKey:@"spoof.deviceName" default:nil];
    return v ?: %orig;
}
- (NSString *)systemVersion {
    NSString *v = [[ParamRegistry shared] stringForKey:@"spoof.systemVersion" default:nil];
    return v ?: %orig;
}
- (NSString *)model {
    NSString *v = [[ParamRegistry shared] stringForKey:@"spoof.model" default:nil];
    return v ?: %orig;
}
- (NSString *)localizedModel {
    NSString *v = [[ParamRegistry shared] stringForKey:@"spoof.localizedModel" default:nil];
    return v ?: %orig;
}
- (NSString *)systemName {
    NSString *v = [[ParamRegistry shared] stringForKey:@"spoof.systemName" default:nil];
    return v ?: %orig;
}
%end

%hook UIScreen
+ (CGRect)mainScreenBounds {
    NSString *w = [[ParamRegistry shared] stringForKey:@"spoof.screenW" default:nil];
    NSString *h = [[ParamRegistry shared] stringForKey:@"spoof.screenH" default:nil];
    if (w && h) return CGRectMake(0, 0, w.floatValue, h.floatValue);
    return %orig;
}
- (CGFloat)scale {
    NSString *s = [[ParamRegistry shared] stringForKey:@"spoof.screenScale" default:nil];
    if (s) return s.floatValue;
    return %orig;
}
%end

#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
%ctor {
    // Delay initialization until UIKit/Foundation are settled. C hooks below use
    // cached primitive flags and never message Objective-C objects.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC),
                   dispatch_get_main_queue(), ^{
        @autoreleasepool {
            refreshCFlags();
            %init;

            if (g_filehideEnabled) {
                MSHookFunction((void *)&fopen, (void *)hook_fopen, (void **)&orig_fopen);
                MSHookFunction((void *)&open, (void *)hook_open, (void **)&orig_open);
                MSHookFunction((void *)&access, (void *)hook_access, (void **)&orig_access);
                MSHookFunction((void *)&stat, (void *)hook_stat, (void **)&orig_stat);
                MSHookFunction((void *)&lstat, (void *)hook_lstat, (void **)&orig_lstat);
                MSHookFunction((void *)&statfs, (void *)hook_statfs, (void **)&orig_statfs);
            }
            if (g_forkEnabled) {
                MSHookFunction((void *)&fork, (void *)hook_fork, (void **)&orig_fork);
                MSHookFunction((void *)&vfork, (void *)hook_vfork, (void **)&orig_vfork);
                MSHookFunction((void *)&posix_spawn, (void *)hook_posix_spawn, (void **)&orig_posix_spawn);
            }
            if (g_sysctlEnabled) {
                MSHookFunction((void *)&sysctl, (void *)hook_sysctl, (void **)&orig_sysctl);
                MSHookFunction((void *)&sysctlbyname, (void *)hook_sysctlbyname, (void **)&orig_sysctlbyname);
            }
            if (g_envEnabled)
                MSHookFunction((void *)&getenv, (void *)hook_getenv, (void **)&orig_getenv);
            if (g_dyldhideEnabled) {
                MSHookFunction((void *)&_dyld_image_count, (void *)hook_dyld_image_count, (void **)&orig_dyld_image_count);
                MSHookFunction((void *)&_dyld_get_image_name, (void *)hook_dyld_get_image_name, (void **)&orig_dyld_get_image_name);
                MSHookFunction((void *)&dladdr, (void *)hook_dladdr, (void **)&orig_dladdr);
            }
        }
    });
}
#pragma clang diagnostic pop

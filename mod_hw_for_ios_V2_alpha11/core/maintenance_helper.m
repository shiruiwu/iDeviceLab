#import <Foundation/Foundation.h>
#import <CoreFoundation/CoreFoundation.h>
#include <sys/types.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <sys/stat.h>
#include <dlfcn.h>
#include <objc/message.h>
#include <objc/runtime.h>
#include <sys/sysctl.h>
#include <pwd.h>
#include <unistd.h>
#include <errno.h>
#include <signal.h>
#include <spawn.h>
#include <poll.h>
#include <sys/wait.h>
#include <fcntl.h>
#include <stdio.h>
#include <limits.h>
#include <math.h>
#include <sys/time.h>
#include <time.h>
#include <stdlib.h>
#include <string.h>

#ifndef CS_VALID
#define CS_VALID 0x0000001
#endif
#ifndef CS_KILLED
#define CS_KILLED 0x1000000
#endif
#ifndef CS_OPS_STATUS
#define CS_OPS_STATUS 0
#endif
#ifndef CS_OPS_CDHASH
#define CS_OPS_CDHASH 5
#endif
#ifndef CS_CDHASH_LEN
#define CS_CDHASH_LEN 20
#endif

static int QueryCSOps(pid_t pid, unsigned int operation, void *buffer, size_t length) {
    typedef int (*CSOpsFunction)(pid_t, unsigned int, void *, size_t);
    CSOpsFunction function = (CSOpsFunction)dlsym(RTLD_DEFAULT, "csops");
    return function ? function(pid, operation, buffer, length) : -1;
}

extern char **environ;

static const char *kSocketPath = "/var/run/com.idevelab.maintenance.sock";

// Resolve the active rootless bootstrap instead of assuming its physical path.
// /var/jb is Dopamine's stable alias; realpath follows it to the actual bootstrap.
static NSString *JailbreakRootPath(void) {
    char resolved[PATH_MAX] = {0};
    // Dopamine exposes a stable /var/jb alias; resolve the symlink to the
    // actual preboot bootstrap directory and build every tool path from it.
    if (realpath("/var/jb", resolved) && resolved[0] == '/' &&
        strcmp(resolved, "/") != 0) {
        return [NSString stringWithUTF8String:resolved];
    }
    return nil;
}
static NSString *JailbreakPath(NSString *relativePath) {
    NSString *root = JailbreakRootPath();
    if (!root || ![relativePath isKindOfClass:NSString.class] ||
        [relativePath hasPrefix:@"/"] || [relativePath containsString:@".."]) return nil;
    return [root stringByAppendingPathComponent:relativePath];
}
static NSString *ManagerPinPath(void) {
    return JailbreakPath(@"var/root/Library/Preferences/com.idevelab.manager-cdhash");
}
static const size_t kRequestLimit = 4096;
static const size_t kOutputLimit = 65536;

static NSDictionary *Failure(NSString *message) {
    return @{@"ok": @NO, @"error": message ?: @"操作失败"};
}

static void SendJSON(int fd, NSDictionary *object) {
    NSError *error = nil;
    NSMutableData *data = [[NSJSONSerialization dataWithJSONObject:object options:0 error:&error] mutableCopy];
    if (!data) data = [[NSMutableData alloc] initWithData:[@"{\"ok\":false,\"error\":\"response serialization failed\"}" dataUsingEncoding:NSUTF8StringEncoding]];
    const uint8_t newline = '\n';
    [data appendBytes:&newline length:1];
    const uint8_t *bytes = data.bytes;
    size_t offset = 0;
    while (offset < data.length) {
        ssize_t count = send(fd, bytes + offset, data.length - offset, 0);
        if (count < 0 && errno == EINTR) continue;
        if (count <= 0) break;
        offset += (size_t)count;
    }
}

static BOOL ReadRequest(int fd, NSDictionary **result) {
    NSMutableData *data = [NSMutableData data];
    uint8_t buffer[512];
    while (data.length < kRequestLimit) {
        ssize_t count = recv(fd, buffer, sizeof(buffer), 0);
        if (count < 0 && errno == EINTR) continue;
        if (count <= 0) return NO;
        const uint8_t *newline = memchr(buffer, '\n', (size_t)count);
        size_t appendCount = newline ? (size_t)(newline - buffer) : (size_t)count;
        if (data.length + appendCount > kRequestLimit) return NO;
        [data appendBytes:buffer length:appendCount];
        if (newline) break;
    }
    if (data.length == 0 || data.length >= kRequestLimit) return NO;
    id object = [NSJSONSerialization JSONObjectWithData:data options:NSJSONReadingFragmentsAllowed error:nil];
    if (![object isKindOfClass:NSDictionary.class]) return NO;
    *result = object;
    return YES;
}

static BOOL IsHexString(NSString *value, NSUInteger length) {
    if (![value isKindOfClass:NSString.class] || value.length != length) return NO;
    NSCharacterSet *invalid = [[NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdefABCDEF"] invertedSet];
    return [value rangeOfCharacterFromSet:invalid].location == NSNotFound;
}

static BOOL ValidBundleID(NSString *value) {
    if (![value isKindOfClass:NSString.class] || value.length < 3 || value.length > 255 ||
        [value hasPrefix:@"."] || [value hasSuffix:@"."] || [value containsString:@".."]) return NO;
    NSCharacterSet *invalid = [[NSCharacterSet characterSetWithCharactersInString:@"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789.-"] invertedSet];
    if ([value rangeOfCharacterFromSet:invalid].location != NSNotFound) return NO;
    return [value containsString:@"."];
}

static BOOL ValidateHookProfile(NSDictionary *profile, NSString **errorMessage);

static BOOL ValidArchiveName(NSString *value) {
    if (![value isKindOfClass:NSString.class] || value.length < 8 || value.length > 160 ||
        ![value hasSuffix:@".tar.gz"] || [value hasPrefix:@"."] ||
        [value containsString:@".."] || [value containsString:@"/"] ||
        [value containsString:@"\\"]) return NO;
    NSCharacterSet *invalid = [[NSCharacterSet characterSetWithCharactersInString:@"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-"] invertedSet];
    return [value rangeOfCharacterFromSet:invalid].location == NSNotFound;
}

static BOOL ReadPinnedHash(uint8_t output[CS_CDHASH_LEN]) {
    NSString *pinPath = ManagerPinPath();
    if (!pinPath) return NO;
    struct stat st;
    if (lstat(pinPath.fileSystemRepresentation, &st) != 0 || !S_ISREG(st.st_mode) || st.st_uid != 0 ||
        st.st_gid != 0 || (st.st_mode & 07777) != 0600) return NO;
    FILE *file = fopen(pinPath.fileSystemRepresentation, "r");
    if (!file) return NO;
    char text[64] = {0};
    size_t count = fread(text, 1, sizeof(text) - 1, file);
    fclose(file);
    if (!((count == 40) || (count == 41 && text[40] == '\n'))) return NO;
    for (size_t i = 0; i < CS_CDHASH_LEN; i++) {
        char pair[3] = {text[i * 2], text[i * 2 + 1], 0};
        char *end = NULL;
        long value = strtol(pair, &end, 16);
        if (!end || *end != '\0' || value < 0 || value > 255) return NO;
        output[i] = (uint8_t)value;
    }
    return YES;
}

static BOOL PeerPID(int fd, pid_t *pid) {
    socklen_t length = sizeof(*pid);
    *pid = 0;
    return getsockopt(fd, SOL_LOCAL, LOCAL_PEERPID, pid, &length) == 0 && length == sizeof(*pid) && *pid > 0;
}

static BOOL PeerIsMobile(int fd, pid_t *pid) {
    uid_t uid = (uid_t)-1;
    gid_t gid = (gid_t)-1;
    struct passwd *mobile = getpwnam("mobile");
    if (!mobile || getpeereid(fd, &uid, &gid) != 0 || uid != mobile->pw_uid) return NO;
    return PeerPID(fd, pid);
}

static BOOL PeerMatchesPinned(pid_t pid) {
    uint32_t status = 0;
    if (QueryCSOps(pid, CS_OPS_STATUS, &status, sizeof(status)) != 0 ||
        (status & CS_VALID) == 0 || (status & CS_KILLED) != 0) return NO;
    uint8_t expected[CS_CDHASH_LEN] = {0};
    uint8_t actual[CS_CDHASH_LEN] = {0};
    if (!ReadPinnedHash(expected) || QueryCSOps(pid, CS_OPS_CDHASH, actual, sizeof(actual)) != 0) return NO;
    return memcmp(expected, actual, sizeof(expected)) == 0;
}


static BOOL ProcessExecutablePath(pid_t pid, char output[4096]) {
    if (pid <= 1) return NO;
    int mib[3] = {CTL_KERN, KERN_PROCARGS2, pid};
    size_t size = 0;
    if (sysctl(mib, 3, NULL, &size, NULL, 0) != 0 || size < sizeof(int) + 2 || size > 1024 * 1024) return NO;
    char *buffer = calloc(1, size + 1);
    if (!buffer) return NO;
    BOOL success = NO;
    if (sysctl(mib, 3, buffer, &size, NULL, 0) == 0 && size > sizeof(int)) {
        char *cursor = buffer + sizeof(int);
        char *end = buffer + size;
        while (cursor < end && *cursor == '\0') cursor++;
        size_t length = strnlen(cursor, (size_t)(end - cursor));
        if (length > 0 && length < 4096) {
            memcpy(output, cursor, length);
            output[length] = '\0';
            success = YES;
        }
    }
    free(buffer);
    return success;
}

static NSString *ApplicationBundleIdentifierForPID(pid_t pid) {
    char executable[4096] = {0};
    if (!ProcessExecutablePath(pid, executable)) return nil;
    NSString *executablePath = [NSString stringWithUTF8String:executable];
    NSRange marker = [executablePath rangeOfString:@".app/" options:NSBackwardsSearch];
    if (marker.location == NSNotFound) return nil;
    NSString *appPath = [executablePath substringToIndex:marker.location + 4];
    // procargs may expose either the /var symlink path or its canonical
    // /private/var target. Both identify the same iOS app bundle location.
    // Rejecting only /var caused live, suspended apps to be misreported as
    // historical when the kernel returned the canonical path.
    BOOL isApplicationContainer =
        [appPath hasPrefix:@"/var/containers/Bundle/Application/"] ||
        [appPath hasPrefix:@"/private/var/containers/Bundle/Application/"];
    if (!isApplicationContainer ||
        ![appPath.lastPathComponent hasSuffix:@".app"]) return nil;
    NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:[appPath stringByAppendingPathComponent:@"Info.plist"]];
    NSString *bundleID = info[@"CFBundleIdentifier"];
    return ValidBundleID(bundleID) ? bundleID : nil;
}

// Enumerate the live process table instead of treating a persisted Hook PID as
// the only possible instance. Apps routinely receive a new PID after relaunch.
static NSArray<NSNumber *> *RunningPIDsForBundleIdentifier(NSString *bundleID, BOOL *enumerationSucceeded) {
    if (enumerationSucceeded) *enumerationSucceeded = NO;
    int mib[4] = {CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0};
    size_t size = 0;
    if (sysctl(mib, 4, NULL, &size, NULL, 0) != 0 || size < sizeof(struct kinfo_proc)) return @[];
    for (int attempt = 0; attempt < 3; attempt++) {
        struct kinfo_proc *processes = calloc(1, size);
        if (!processes) return @[];
        size_t actualSize = size;
        if (sysctl(mib, 4, processes, &actualSize, NULL, 0) == 0) {
            NSMutableArray<NSNumber *> *matches = [NSMutableArray array];
            size_t count = actualSize / sizeof(struct kinfo_proc);
            for (size_t index = 0; index < count; index++) {
                pid_t pid = processes[index].kp_proc.p_pid;
                if (pid > 1 && [ApplicationBundleIdentifierForPID(pid) isEqualToString:bundleID])
                    [matches addObject:@(pid)];
            }
            free(processes);
            if (enumerationSucceeded) *enumerationSucceeded = YES;
            return matches;
        }
        int error = errno;
        free(processes);
        if (error != ENOMEM || attempt == 2) return @[];
        size = size * 2;
    }
    return @[];
}

static NSDictionary *HookProfileForBundleIdentifier(NSString *bundleID, NSString **source) {
    if (!ValidBundleID(bundleID)) return nil;
    struct passwd *mobile = getpwnam("mobile");
    if (!mobile) return nil;
    NSString *preferences = @"/var/mobile/Library/Preferences";
    NSString *profileRoot = [preferences stringByAppendingPathComponent:@"com.modhw.ios.profiles"];
    NSArray<NSDictionary *> *candidates = @[
        @{ @"path": [[profileRoot stringByAppendingPathComponent:bundleID] stringByAppendingPathExtension:@"plist"], @"source": @"per-app", @"owner": @0 },
        @{ @"path": [preferences stringByAppendingPathComponent:@"com.modhw.ios.devices.plist"], @"source": @"global", @"owner": @0 },
        @{ @"path": @"/tmp/devices.plist", @"source": @"legacy", @"owner": @(mobile->pw_uid) }
    ];
    for (NSDictionary *candidate in candidates) {
        NSString *path = candidate[@"path"];
        struct stat metadata;
        if (lstat(path.fileSystemRepresentation, &metadata) != 0 || !S_ISREG(metadata.st_mode) ||
            metadata.st_uid != [candidate[@"owner"] unsignedIntValue] ||
            metadata.st_gid != mobile->pw_gid || (metadata.st_mode & 0777) != 0640) continue;
        NSDictionary *profile = [NSDictionary dictionaryWithContentsOfFile:path];
        NSString *validationError = nil;
        if (!ValidateHookProfile(profile, &validationError)) continue;
        if (source) *source = candidate[@"source"];
        return profile;
    }
    return nil;
}

static BOOL PairManagerProcess(pid_t pid, NSString **message) {
    if (pid <= 1) {
        if (message) *message = @"Manager 进程标识无效。";
        return NO;
    }
    char executable[4096] = {0};
    if (!ProcessExecutablePath(pid, executable)) {
        if (message) *message = @"无法读取管理器进程路径。";
        return NO;
    }
    NSString *executablePath = [NSString stringWithUTF8String:executable];
    NSRange marker = [executablePath rangeOfString:@".app/" options:NSBackwardsSearch];
    if (marker.location == NSNotFound) {
        if (message) *message = @"请求配对的进程不是应用程序。";
        return NO;
    }
    NSString *appPath = [executablePath substringToIndex:marker.location + 4];
    if (![appPath.lastPathComponent isEqualToString:@"ModHWManager.app"]) {
        if (message) *message = @"只有 iDeviceLab Manager 可以发起配对。";
        return NO;
    }
    NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:[appPath stringByAppendingPathComponent:@"Info.plist"]];
    NSString *bundleID = info[@"CFBundleIdentifier"];
    if (![bundleID isEqualToString:@"com.modhw.manager"] &&
        ![bundleID isEqualToString:@"com.modhw.manager.sandboxed"]) {
        if (message) *message = @"Manager Bundle ID 不匹配。";
        return NO;
    }

    uint32_t status = 0;
    uint8_t hash[CS_CDHASH_LEN] = {0};
    if (QueryCSOps(pid, CS_OPS_STATUS, &status, sizeof(status)) != 0 ||
        (status & CS_VALID) == 0 || (status & CS_KILLED) != 0 ||
        QueryCSOps(pid, CS_OPS_CDHASH, hash, sizeof(hash)) != 0) {
        if (message) *message = @"无法验证 Manager 代码签名。";
        return NO;
    }
    char hex[CS_CDHASH_LEN * 2 + 1] = {0};
    for (size_t i = 0; i < CS_CDHASH_LEN; i++) snprintf(hex + i * 2, 3, "%02x", hash[i]);

    NSString *pinPath = ManagerPinPath();
    NSString *pinDirectory = [pinPath stringByDeletingLastPathComponent];
    if (!pinPath || !pinDirectory) {
        if (message) *message = @"无法自动识别 Rootless Bootstrap 路径。";
        return NO;
    }
    NSError *directoryError = nil;
    [[NSFileManager defaultManager] createDirectoryAtPath:pinDirectory
                              withIntermediateDirectories:YES
                                               attributes:@{NSFilePosixPermissions: @0700}
                                                    error:&directoryError];
    struct stat directoryStat;
    if (lstat(pinDirectory.fileSystemRepresentation, &directoryStat) != 0 ||
        !S_ISDIR(directoryStat.st_mode) || directoryStat.st_uid != 0 ||
        chmod(pinDirectory.fileSystemRepresentation, 0700) != 0) {
        if (message) *message = @"无法安全创建 Manager 配对目录。";
        return NO;
    }

    char temporary[512];
    snprintf(temporary, sizeof(temporary), "%s.tmp.%d", pinPath.fileSystemRepresentation, getpid());
    int fd = open(temporary, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0600);
    if (fd < 0) {
        if (message) *message = [NSString stringWithFormat:@"无法创建配对记录：%s", strerror(errno)];
        return NO;
    }
    size_t length = strlen(hex);
    ssize_t written = write(fd, hex, length);
    BOOL saved = written == (ssize_t)length && fsync(fd) == 0 &&
                 fchown(fd, 0, 0) == 0 && fchmod(fd, 0600) == 0;
    close(fd);
    if (!saved || rename(temporary, pinPath.fileSystemRepresentation) != 0) {
        unlink(temporary);
        if (message) *message = @"写入 Manager 配对记录失败。";
        return NO;
    }
    uint8_t persistedHash[CS_CDHASH_LEN] = {0};
    if (!ReadPinnedHash(persistedHash) || memcmp(hash, persistedHash, sizeof(hash)) != 0) {
        unlink(pinPath.fileSystemRepresentation);
        if (message) *message = @"配对记录写入后校验失败，已清除无效记录。";
        return NO;
    }
    uint32_t finalStatus = 0;
    uint8_t finalHash[CS_CDHASH_LEN] = {0};
    if (QueryCSOps(pid, CS_OPS_STATUS, &finalStatus, sizeof(finalStatus)) != 0 ||
        (finalStatus & CS_VALID) == 0 || (finalStatus & CS_KILLED) != 0 ||
        QueryCSOps(pid, CS_OPS_CDHASH, finalHash, sizeof(finalHash)) != 0 ||
        memcmp(hash, finalHash, sizeof(hash)) != 0) {
        unlink(pinPath.fileSystemRepresentation);
        if (message) *message = @"配对期间 Manager 进程已退出或签名发生变化，请重新打开管理器后配对。";
        return NO;
    }
    if (message) *message = @"Manager 已完成签名配对。现在可以使用受限维护功能。";
    return YES;
}

static double MonotonicSeconds(void) {
    struct timespec ts = {0};
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (double)ts.tv_sec + ((double)ts.tv_nsec / 1000000000.0);
}

static int RunFixedTool(const char *path, NSArray<NSString *> *arguments, NSString **output, BOOL *timedOut, BOOL *truncated) {
    if (output) *output = @"";
    int pipes[2] = {-1, -1};
    if (pipe(pipes) != 0) {
        int pipeError = errno;
        if (output) *output = [NSString stringWithFormat:@"无法创建维护输出管道：errno=%d（%s）", pipeError, strerror(pipeError)];
        return 125;
    }
    fcntl(pipes[0], F_SETFL, fcntl(pipes[0], F_GETFL) | O_NONBLOCK);

    posix_spawn_file_actions_t actions;
    posix_spawnattr_t attributes;
    posix_spawn_file_actions_init(&actions);
    posix_spawn_file_actions_adddup2(&actions, pipes[1], STDOUT_FILENO);
    posix_spawn_file_actions_adddup2(&actions, pipes[1], STDERR_FILENO);
    posix_spawn_file_actions_addclose(&actions, pipes[0]);
    posix_spawn_file_actions_addclose(&actions, pipes[1]);
    posix_spawnattr_init(&attributes);
    posix_spawnattr_setpgroup(&attributes, 0);
    posix_spawnattr_setflags(&attributes, POSIX_SPAWN_SETPGROUP);

    // Dopamine/Procursus rootless keeps its shell inside the jailbreak prefix.
    NSString *bootstrapRoot = JailbreakRootPath();
    NSString *bootstrapBin = [bootstrapRoot stringByAppendingPathComponent:@"bin/sh"];
    NSString *bootstrapUsrBin = [bootstrapRoot stringByAppendingPathComponent:@"usr/bin/sh"];
    const char *shellCandidates[] = {
        bootstrapBin.fileSystemRepresentation,
        bootstrapUsrBin.fileSystemRepresentation,
        "/bin/sh", "/usr/bin/sh"
    };
    const char *shellPath = NULL;
    for (size_t i = 0; i < sizeof(shellCandidates) / sizeof(shellCandidates[0]); i++) {
        if (shellCandidates[i] && access(shellCandidates[i], X_OK) == 0) { shellPath = shellCandidates[i]; break; }
    }
    if (!shellPath) {
        posix_spawn_file_actions_destroy(&actions);
        posix_spawnattr_destroy(&attributes);
        close(pipes[0]);
        close(pipes[1]);
        if (output) *output = [NSString stringWithFormat:@"未找到可执行 Shell。自动识别的 Bootstrap：%@；同时检查 Bootstrap/bin/sh、Bootstrap/usr/bin/sh、/bin/sh、/usr/bin/sh。", bootstrapRoot ?: @"未识别"];
        return 127;
    }
    NSString *toolPath = [NSString stringWithFormat:@"%@/usr/bin:%@/bin:/usr/bin:/bin:/usr/sbin:/sbin",
                          bootstrapRoot ?: @"", bootstrapRoot ?: @""];
    setenv("PATH", toolPath.UTF8String, 1);
    // argv includes sh, script, up to five script arguments, then NULL.
    // Cleanup needs four arguments (bundle ID, confirmation, validated
    // container path, executable); the old three-argument cap dropped the
    // executable and made cleanup stop at the script's usage check.
    if (arguments.count > 5) {
        posix_spawn_file_actions_destroy(&actions);
        posix_spawnattr_destroy(&attributes);
        close(pipes[0]);
        close(pipes[1]);
        if (output) *output = @"维护脚本参数过多；拒绝执行。";
        return 125;
    }
    char *argv[8] = {0};
    argv[0] = (char *)shellPath;
    argv[1] = (char *)path;
    for (NSUInteger i = 0; i < arguments.count; i++) argv[i + 2] = (char *)arguments[i].UTF8String;
    argv[arguments.count + 2] = NULL;
    pid_t child = 0;
    int spawnError = posix_spawn(&child, shellPath, &actions, &attributes, argv, environ);
    posix_spawn_file_actions_destroy(&actions);
    posix_spawnattr_destroy(&attributes);
    close(pipes[1]);
    if (spawnError != 0) {
        int savedError = spawnError;
        close(pipes[0]);
        if (output) *output = [NSString stringWithFormat:@"Root Helper 无法启动 Shell 执行维护脚本。脚本：%s；Shell：%s；posix_spawn errno=%d（%s）",
                               path, shellPath, savedError, strerror(savedError)];
        return savedError == ENOENT ? 127 : 126;
    }

    NSMutableData *captured = [NSMutableData data];
    BOOL childExited = NO, eof = NO;
    int childStatus = 0;
    double deadline = MonotonicSeconds() + 300.0;
    *timedOut = NO;
    *truncated = NO;

    while (!childExited || !eof) {
        struct pollfd descriptor = {.fd = pipes[0], .events = POLLIN | POLLHUP, .revents = 0};
        int pollResult = poll(&descriptor, 1, 500);
        if (pollResult > 0 && (descriptor.revents & (POLLIN | POLLHUP))) {
            uint8_t buffer[4096];
            for (;;) {
                ssize_t count = read(pipes[0], buffer, sizeof(buffer));
                if (count > 0) {
                    size_t remaining = captured.length < kOutputLimit ? kOutputLimit - captured.length : 0;
                    size_t keep = MIN((size_t)count, remaining);
                    if (keep > 0) [captured appendBytes:buffer length:keep];
                    if (keep < (size_t)count) *truncated = YES;
                    continue;
                }
                if (count == 0) eof = YES;
                if (count < 0 && errno == EINTR) continue;
                break;
            }
        }

        if (!childExited) {
            pid_t waited = waitpid(child, &childStatus, WNOHANG);
            if (waited == child) childExited = YES;
        }
        if (MonotonicSeconds() > deadline && (!childExited || !eof)) {
            *timedOut = YES;
            kill(-child, SIGTERM);
            usleep(500000);
            kill(-child, SIGKILL);
            if (!childExited) {
                while (waitpid(child, &childStatus, 0) < 0 && errno == EINTR) {}
                childExited = YES;
            }
            if (!eof) {
                uint8_t discard[4096];
                while (read(pipes[0], discard, sizeof(discard)) > 0) {}
                eof = YES;
            }
        }
        if (pollResult < 0 && errno != EINTR) break;
    }
    close(pipes[0]);
    *output = [[NSString alloc] initWithData:captured encoding:NSUTF8StringEncoding] ?: @"（输出包含非 UTF-8 数据）";
    if (*timedOut) return 124;
    if (WIFEXITED(childStatus)) return WEXITSTATUS(childStatus);
    if (WIFSIGNALED(childStatus)) return 128 + WTERMSIG(childStatus);
    return 1;
}


static BOOL PeerIsTrustedCore(int fd, pid_t *peerPID) {
    if (!PeerIsMobile(fd, peerPID)) return NO;
    char executable[4096] = {0};
    char actualPath[PATH_MAX] = {0};
    char expectedPath[PATH_MAX] = {0};
    NSString *corePath = JailbreakPath(@"usr/libexec/idevelab-core");
    if (!corePath || !ProcessExecutablePath(*peerPID, executable) ||
        !realpath(executable, actualPath) ||
        !realpath(corePath.fileSystemRepresentation, expectedPath)) return NO;
    return strcmp(actualPath, expectedPath) == 0;
}

static BOOL MatchesCharacterSet(NSString *value, NSUInteger minimum, NSUInteger maximum, NSString *allowedCharacters) {
    if (![value isKindOfClass:NSString.class] || value.length < minimum || value.length > maximum) return NO;
    NSCharacterSet *invalid = [[NSCharacterSet characterSetWithCharactersInString:allowedCharacters] invertedSet];
    return [value rangeOfCharacterFromSet:invalid].location == NSNotFound;
}

static BOOL ValidIMEI(NSString *value) {
    if (!MatchesCharacterSet(value, 15, 15, @"0123456789")) return NO;
    NSInteger sum = 0;
    for (NSInteger index = 13; index >= 0; index--) {
        NSInteger digit = [value characterAtIndex:(NSUInteger)index] - '0';
        if (((13 - index) % 2) == 0) {
            NSInteger doubled = digit * 2;
            sum += (doubled / 10) + (doubled % 10);
        } else {
            sum += digit;
        }
    }
    sum += [value characterAtIndex:14] - '0';
    return (sum % 10) == 0;
}

static BOOL ValidMACAddress(NSString *value) {
    if (![value isKindOfClass:NSString.class]) return NO;
    NSString *compact = [[value stringByReplacingOccurrencesOfString:@":" withString:@""] uppercaseString];
    return MatchesCharacterSet(compact, 12, 12, @"0123456789ABCDEF");
}

static BOOL ValidateHookProfile(NSDictionary *profile, NSString **errorMessage) {
    if (![profile isKindOfClass:NSDictionary.class] || profile.count == 0 || profile.count > 32) {
        if (errorMessage) *errorMessage = @"Hook 配置必须是非空字典，最多 32 个字段。";
        return NO;
    }
    NSSet *stringKeys = [NSSet setWithArray:@[
        @"SerialNumber", @"InternationalMobileEquipmentIdentity", @"MobileEquipmentIdentifier",
        @"WifiAddress", @"BluetoothAddress", @"UniqueDeviceID", @"ProductId", @"UniqueChipId",
        @"ProductType", @"HWModelStr", @"ProductVersion", @"BuildVersion", @"IDFA", @"IDFV", @"PhoneNumber",
        @"Language", @"Region", @"TimeZone", @"Network"
    ]];
    NSSet *booleanKeys = [NSSet setWithArray:@[
        @"UniqueDeviceIDData", @"WifiAddressData", @"BluetoothAddressData"
    ]];
    NSSet *integerKeys = [NSSet setWithArray:@[@"BatteryPercent", @"MemoryGB"]];
    NSSet *coordinateKeys = [NSSet setWithArray:@[@"Latitude", @"Longitude"]];
    for (id rawKey in profile) {
        if (![rawKey isKindOfClass:NSString.class] ||
            (![stringKeys containsObject:rawKey] && ![booleanKeys containsObject:rawKey] &&
             ![integerKeys containsObject:rawKey] && ![coordinateKeys containsObject:rawKey])) {
            if (errorMessage) *errorMessage = @"Hook 配置包含未允许的字段。";
            return NO;
        }
        id value = profile[rawKey];
        if ([stringKeys containsObject:rawKey]) {
            if (![value isKindOfClass:NSString.class]) {
                if (errorMessage) *errorMessage = [NSString stringWithFormat:@"%@ 必须是字符串。", rawKey];
                return NO;
            }
            NSString *text = [value stringByTrimmingCharactersInSet:[NSCharacterSet whitespaceAndNewlineCharacterSet]];
            BOOL valid = NO;
            if ([rawKey isEqualToString:@"SerialNumber"]) {
                valid = MatchesCharacterSet(text, 1, 32, @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789");
            } else if ([rawKey isEqualToString:@"InternationalMobileEquipmentIdentity"]) {
                valid = ValidIMEI(text);
            } else if ([rawKey isEqualToString:@"MobileEquipmentIdentifier"]) {
                valid = MatchesCharacterSet(text, 14, 14, @"0123456789ABCDEFabcdef");
            } else if ([rawKey isEqualToString:@"WifiAddress"] || [rawKey isEqualToString:@"BluetoothAddress"]) {
                valid = ValidMACAddress(text);
            } else if ([rawKey isEqualToString:@"UniqueDeviceID"]) {
                valid = MatchesCharacterSet(text, 40, 40, @"0123456789ABCDEFabcdef");
            } else if ([rawKey isEqualToString:@"ProductId"]) {
                valid = MatchesCharacterSet(text, 12, 12, @"0123456789ABCDEFabcdef");
            } else if ([rawKey isEqualToString:@"UniqueChipId"]) {
                valid = MatchesCharacterSet(text, 12, 12, @"0123456789ABCDEFabcdef");
            } else if ([rawKey isEqualToString:@"ProductType"]) {
                valid = MatchesCharacterSet(text, 1, 32, @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789,.");
            } else if ([rawKey isEqualToString:@"HWModelStr"]) {
                valid = MatchesCharacterSet(text, 1, 32, @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789");
            } else if ([rawKey isEqualToString:@"ProductVersion"]) {
                valid = MatchesCharacterSet(text, 3, 16, @"0123456789.") &&
                    [text rangeOfString:@".."].location == NSNotFound &&
                    ![text hasPrefix:@"."] && ![text hasSuffix:@"."];
            } else if ([rawKey isEqualToString:@"BuildVersion"]) {
                valid = MatchesCharacterSet(text, 1, 24, @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789");
            } else if ([rawKey isEqualToString:@"IDFA"] || [rawKey isEqualToString:@"IDFV"]) {
                valid = [[NSUUID alloc] initWithUUIDString:text] != nil;
            } else if ([rawKey isEqualToString:@"PhoneNumber"]) {
                NSString *digits = [[text componentsSeparatedByCharactersInSet:
                    [[NSCharacterSet decimalDigitCharacterSet] invertedSet]] componentsJoinedByString:@""];
                NSCharacterSet *allowed = [NSCharacterSet characterSetWithCharactersInString:@"0123456789+()- ."];
                valid = digits.length >= 3 && digits.length <= 20 &&
                    [text rangeOfCharacterFromSet:[allowed invertedSet]].location == NSNotFound;
            } else if ([rawKey isEqualToString:@"Language"]) {
                valid = [text isEqualToString:@"zh-Hans"];
            } else if ([rawKey isEqualToString:@"Region"]) {
                valid = [text isEqualToString:@"CN"];
            } else if ([rawKey isEqualToString:@"TimeZone"]) {
                valid = [text isEqualToString:@"Asia/Shanghai"];
            } else if ([rawKey isEqualToString:@"Network"]) {
                valid = [@[@"Wi-Fi", @"蜂窝网络"] containsObject:text];
            }
            if (!valid) {
                if (errorMessage) *errorMessage = [NSString stringWithFormat:@"%@ 格式无效。", rawKey];
                return NO;
            }
        } else if ([coordinateKeys containsObject:rawKey]) {
            if (![value isKindOfClass:NSNumber.class] || CFGetTypeID((__bridge CFTypeRef)value) == CFBooleanGetTypeID()) {
                if (errorMessage) *errorMessage = [NSString stringWithFormat:@"%@ 必须是数字。", rawKey];
                return NO;
            }
            double number = [value doubleValue];
            double limit = [rawKey isEqualToString:@"Latitude"] ? 90.0 : 180.0;
            if (!isfinite(number) || number < -limit || number > limit) {
                if (errorMessage) *errorMessage = [NSString stringWithFormat:@"%@ 超出有效经纬度范围。", rawKey];
                return NO;
            }
        } else if ([integerKeys containsObject:rawKey]) {
            if (![value isKindOfClass:NSNumber.class] || CFGetTypeID((__bridge CFTypeRef)value) == CFBooleanGetTypeID()) {
                if (errorMessage) *errorMessage = [NSString stringWithFormat:@"%@ 必须是整数。", rawKey];
                return NO;
            }
            double number = [value doubleValue];
            BOOL valid = NO;
            if ([rawKey isEqualToString:@"BatteryPercent"])
                valid = number >= 1 && number <= 100 && number == (NSInteger)number;
            else
                valid = number >= 2 && number <= 16 && number == (NSInteger)number && ((NSInteger)number % 2) == 0;
            if (!valid) {
                if (errorMessage) *errorMessage = [NSString stringWithFormat:@"%@ 数值超出允许范围。", rawKey];
                return NO;
            }
        } else {
            if (![value isKindOfClass:NSNumber.class] ||
                CFGetTypeID((__bridge CFTypeRef)value) != CFBooleanGetTypeID()) {
                if (errorMessage) *errorMessage = [NSString stringWithFormat:@"%@ 必须是布尔值。", rawKey];
                return NO;
            }
        }
    }
    NSString *udid = profile[@"UniqueDeviceID"];
    if (![udid isKindOfClass:NSString.class] || !MatchesCharacterSet(udid, 40, 40, @"0123456789ABCDEFabcdef")) {
        if (errorMessage) *errorMessage = @"必须提供 40 位十六进制 UniqueDeviceID。";
        return NO;
    }
    return YES;
}

static BOOL EnsureRootMobileDirectory(NSString *path, mode_t mode, gid_t mobileGID) {
    struct stat metadata;
    if (lstat(path.fileSystemRepresentation, &metadata) == 0) {
        if (!S_ISDIR(metadata.st_mode)) return NO;
    } else if (errno == ENOENT) {
        if (mkdir(path.fileSystemRepresentation, mode) != 0 && errno != EEXIST) return NO;
    } else {
        return NO;
    }
    if (lstat(path.fileSystemRepresentation, &metadata) != 0 || !S_ISDIR(metadata.st_mode)) return NO;
    return chown(path.fileSystemRepresentation, 0, mobileGID) == 0 &&
           chmod(path.fileSystemRepresentation, mode) == 0;
}

static BOOL WriteSecureFile(NSString *path, NSData *data, gid_t mobileGID) {
    NSString *temporary = [path stringByAppendingFormat:@".tmp.%d", getpid()];
    int fd = open(temporary.fileSystemRepresentation, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0600);
    if (fd < 0) return NO;
    const uint8_t *bytes = data.bytes;
    size_t offset = 0;
    BOOL okay = YES;
    while (offset < data.length) {
        ssize_t count = write(fd, bytes + offset, data.length - offset);
        if (count < 0 && errno == EINTR) continue;
        if (count <= 0) { okay = NO; break; }
        offset += (size_t)count;
    }
    if (okay) okay = fchown(fd, 0, mobileGID) == 0 && fchmod(fd, 0640) == 0 && fsync(fd) == 0;
    close(fd);
    if (!okay || rename(temporary.fileSystemRepresentation, path.fileSystemRepresentation) != 0) {
        unlink(temporary.fileSystemRepresentation);
        return NO;
    }
    struct stat metadata;
    return lstat(path.fileSystemRepresentation, &metadata) == 0 &&
           S_ISREG(metadata.st_mode) && metadata.st_uid == 0 &&
           metadata.st_gid == mobileGID && (metadata.st_mode & 07777) == 0640;
}

static BOOL AddBundleToSubstrateFilter(NSString *bundleID, NSString **message) {
    NSString *path = JailbreakPath(@"Library/MobileSubstrate/DynamicLibraries/mod_hw_for_ios.plist");
    if (!path) {
        if (message) *message = @"无法自动识别 Rootless Bootstrap 路径。";
        return NO;
    }
    NSDictionary *root = [NSDictionary dictionaryWithContentsOfFile:path];
    if (![root isKindOfClass:NSDictionary.class]) {
        if (message) *message = @"无法读取 Hook 注入过滤配置文件。";
        return NO;
    }
    NSMutableDictionary *updated = [root mutableCopy];
    NSDictionary *filter = root[@"Filter"];
    if (![filter isKindOfClass:NSDictionary.class]) {
        if (message) *message = @"Hook 注入过滤配置缺少 Filter 字典。";
        return NO;
    }
    NSMutableDictionary *updatedFilter = [filter mutableCopy];
    NSArray *existing = filter[@"Bundles"];
    if (![existing isKindOfClass:NSArray.class]) existing = @[];
    NSMutableArray *bundles = [existing mutableCopy];
    if (![bundles containsObject:bundleID]) [bundles addObject:bundleID];
    updatedFilter[@"Bundles"] = bundles;
    updated[@"Filter"] = updatedFilter;

    NSError *error = nil;
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:updated
                                                              format:NSPropertyListXMLFormat_v1_0
                                                             options:0
                                                               error:&error];
    if (!data) {
        if (message) *message = [NSString stringWithFormat:@"Hook 注入过滤配置序列化失败：%@", error.localizedDescription ?: @"未知错误"];
        return NO;
    }
    struct stat oldStat;
    if (lstat(path.fileSystemRepresentation, &oldStat) != 0 ||
        !S_ISREG(oldStat.st_mode) || oldStat.st_uid != 0) {
        if (message) *message = @"Hook 注入过滤配置文件权限或类型不安全。";
        return NO;
    }
    NSString *temporary = [path stringByAppendingFormat:@".tmp.%d", getpid()];
    int fd = open(temporary.fileSystemRepresentation, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0644);
    if (fd < 0) {
        if (message) *message = [NSString stringWithFormat:@"无法创建 Hook 过滤配置临时文件：%s", strerror(errno)];
        return NO;
    }
    const uint8_t *bytes = data.bytes;
    size_t offset = 0;
    BOOL okay = YES;
    while (offset < data.length) {
        ssize_t count = write(fd, bytes + offset, data.length - offset);
        if (count < 0 && errno == EINTR) continue;
        if (count <= 0) { okay = NO; break; }
        offset += (size_t)count;
    }
    if (okay) okay = fchown(fd, 0, oldStat.st_gid) == 0 && fchmod(fd, oldStat.st_mode & 0777) == 0 && fsync(fd) == 0;
    close(fd);
    if (!okay || rename(temporary.fileSystemRepresentation, path.fileSystemRepresentation) != 0) {
        unlink(temporary.fileSystemRepresentation);
        if (message) *message = @"Hook 过滤配置原子写入失败。";
        return NO;
    }
    NSDictionary *verified = [NSDictionary dictionaryWithContentsOfFile:path];
    NSArray *verifiedBundles = [verified[@"Filter"] isKindOfClass:NSDictionary.class] ? verified[@"Filter"][@"Bundles"] : nil;
    if (![verifiedBundles isKindOfClass:NSArray.class] || ![verifiedBundles containsObject:bundleID]) {
        if (message) *message = @"Hook 过滤配置写入后回读校验失败。";
        return NO;
    }
    return YES;
}

static NSString *FindUniqueAppContainer(NSString *bundleID, NSString **diagnostic) {
    // Do not enumerate Data/Application: current iOS sandbox rules can deny
    // that listing even to a root launch daemon. Resolve only the requested,
    // already-existing bundle through MobileContainerManager.
    const char *framework = "/System/Library/PrivateFrameworks/MobileContainerManager.framework/MobileContainerManager";
    void *handle = dlopen(framework, RTLD_NOW | RTLD_LOCAL);
    Class containerClass = objc_getClass("MCMAppDataContainer");
    SEL lookup = sel_registerName("containerWithIdentifier:createIfNecessary:existed:error:");
    if (!handle || !containerClass || ![containerClass respondsToSelector:lookup]) {
        const char *loadError = dlerror();
        NSString *reason = loadError ? [NSString stringWithUTF8String:loadError] : @"MCMAppDataContainer 未加载";
        if (diagnostic) *diagnostic = [NSString stringWithFormat:@"MobileContainerManager 查询接口不可用：%@。", reason ?: @"未知错误"];
        return nil;
    }

    BOOL existed = NO;
    NSError *lookupError = nil;
    id (*lookupContainer)(id, SEL, id, BOOL, BOOL *, NSError **) = (void *)objc_msgSend;
    id containerObject = lookupContainer(containerClass, lookup, bundleID, NO, &existed, &lookupError);
    NSURL *(*readURL)(id, SEL) = (void *)objc_msgSend;
    NSURL *url = [containerObject respondsToSelector:@selector(url)] ? readURL(containerObject, @selector(url)) : nil;
    NSString *path = url.isFileURL ? url.URLByStandardizingPath.path : nil;
    NSString *root = @"/var/mobile/Containers/Data/Application/";
    NSString *privateRoot = @"/private/var/mobile/Containers/Data/Application/";
    NSString *privatePrefix = @"/private";
    if ([path hasPrefix:privateRoot]) path = [path substringFromIndex:privatePrefix.length];
    if (!containerObject || !existed || ![path isKindOfClass:NSString.class] || ![path hasPrefix:root]) {
        if (diagnostic) *diagnostic = [NSString stringWithFormat:@"MCM 未返回目标 App 已存在的数据容器：%@。", lookupError.localizedDescription ?: @"请确认目标 App 已安装并启动过"];
        return nil;
    }

    struct stat containerStat, metadataStat;
    NSString *metadataPath = [path stringByAppendingPathComponent:@".com.apple.mobile_container_manager.metadata.plist"];
    if (lstat(path.fileSystemRepresentation, &containerStat) != 0 || !S_ISDIR(containerStat.st_mode) ||
        lstat(metadataPath.fileSystemRepresentation, &metadataStat) != 0 || !S_ISREG(metadataStat.st_mode)) {
        if (diagnostic) *diagnostic = @"MCM 返回的目标目录或容器注册信息不可安全读取。";
        return nil;
    }
    NSDictionary *metadata = [NSDictionary dictionaryWithContentsOfFile:metadataPath];
    id identifier = metadata[@"MCMMetadataIdentifier"];
    if (![identifier isKindOfClass:NSString.class] || ![identifier isEqualToString:bundleID]) {
        if (diagnostic) *diagnostic = @"目标容器注册 Bundle ID 与请求不一致；为安全起见未执行操作。";
        return nil;
    }
    if (diagnostic) *diagnostic = [NSString stringWithFormat:@"MCM 已验证目标 App 容器：%@。", path.lastPathComponent];
    return path;
}

static NSString *FindUniqueInstalledAppExecutable(NSString *bundleID, NSString **diagnostic) {
    NSString *root = @"/var/containers/Bundle/Application";
    NSArray<NSString *> *containerEntries = [NSFileManager.defaultManager contentsOfDirectoryAtPath:root error:nil];
    if (![containerEntries isKindOfClass:NSArray.class]) {
        if (diagnostic) *diagnostic = [NSString stringWithFormat:@"无法枚举已安装 App Bundle：%@。", root];
        return nil;
    }
    NSMutableArray<NSString *> *executables = [NSMutableArray array];
    NSMutableArray<NSString *> *matches = [NSMutableArray array];
    for (NSString *entry in containerEntries) {
        if (![entry isKindOfClass:NSString.class] || [entry hasPrefix:@"."] || [entry containsString:@"/"] || [entry containsString:@".."])
            continue;
        NSString *containerPath = [root stringByAppendingPathComponent:entry];
        struct stat containerStat;
        if (lstat(containerPath.fileSystemRepresentation, &containerStat) != 0 || !S_ISDIR(containerStat.st_mode)) continue;
        NSArray<NSString *> *children = [NSFileManager.defaultManager contentsOfDirectoryAtPath:containerPath error:nil];
        for (NSString *child in children) {
            if (![child hasSuffix:@".app"] || [child containsString:@"/"] || [child containsString:@".."] ) continue;
            NSString *appPath = [containerPath stringByAppendingPathComponent:child];
            struct stat appStat;
            if (lstat(appPath.fileSystemRepresentation, &appStat) != 0 || !S_ISDIR(appStat.st_mode)) continue;
            NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:[appPath stringByAppendingPathComponent:@"Info.plist"]];
            if (![info[@"CFBundleIdentifier"] isEqualToString:bundleID]) continue;
            id executable = info[@"CFBundleExecutable"];
            if (![executable isKindOfClass:NSString.class] || [(NSString *)executable length] == 0 ||
                [executable containsString:@"/"] || [executable isEqualToString:@"."] || [executable isEqualToString:@".."])
                continue;
            [executables addObject:executable];
            [matches addObject:appPath];
        }
    }
    if (matches.count == 1 && executables.count == 1) return executables.firstObject;
    if (diagnostic) *diagnostic = [NSString stringWithFormat:@"目标 Bundle ID %@ 匹配到 %lu 个有效 App Bundle（必须恰好 1 个）：%@。",
                                   bundleID, (unsigned long)matches.count,
                                   matches.count ? [matches componentsJoinedByString:@", "] : @"无"];
    return nil;
}

static NSDictionary *HookRuntimeStatus(NSString *bundleID) {
    if (!ValidBundleID(bundleID)) return Failure(@"Bundle ID 格式无效。");
    struct passwd *mobile = getpwnam("mobile");
    if (!mobile) return Failure(@"无法定位 mobile 用户。");
    NSString *directory = @"/var/mobile/Library/Preferences/com.modhw.ios.hook-status";
    NSString *statusPath = [[directory stringByAppendingPathComponent:bundleID] stringByAppendingPathExtension:@"plist"];
    struct stat directoryStat, statusStat;
    NSDictionary *status = nil;
    if (lstat(directory.fileSystemRepresentation, &directoryStat) == 0 &&
        S_ISDIR(directoryStat.st_mode) && directoryStat.st_uid == mobile->pw_uid &&
        (directoryStat.st_mode & 0777) == 0700 &&
        lstat(statusPath.fileSystemRepresentation, &statusStat) == 0 &&
        S_ISREG(statusStat.st_mode) && statusStat.st_uid == mobile->pw_uid &&
        (statusStat.st_mode & 0777) == 0600) {
        status = [NSDictionary dictionaryWithContentsOfFile:statusPath];
    }
    // Preserve compatibility with earlier Hook builds if the shared Core report
    // is not present. Newer iOS releases restrict this container enumeration.
    if (![status isKindOfClass:NSDictionary.class]) {
        NSString *containerDiagnostic = nil;
        NSString *container = FindUniqueAppContainer(bundleID, &containerDiagnostic);
        if (container) {
            NSString *cache = [[container stringByAppendingPathComponent:@"Library"] stringByAppendingPathComponent:@"Caches"];
            NSString *legacyPath = [cache stringByAppendingPathComponent:@".modhw-hook-status.plist"];
            struct stat cacheStat, legacyStat;
            if (lstat(cache.fileSystemRepresentation, &cacheStat) == 0 && S_ISDIR(cacheStat.st_mode) &&
                lstat(legacyPath.fileSystemRepresentation, &legacyStat) == 0 && S_ISREG(legacyStat.st_mode) &&
                legacyStat.st_uid == mobile->pw_uid && (legacyStat.st_mode & 0777) == 0600)
                status = [NSDictionary dictionaryWithContentsOfFile:legacyPath];
        } else if (containerDiagnostic) {
            return Failure([NSString stringWithFormat:@"尚未收到目标 App 的 Hook 启动记录。请在目标 App 前台运行时点“检查 Hook”。设备限制读取 App 沙盒（%@）；请确认 Core 服务正在运行并重新打开目标 App。", containerDiagnostic]);
        }
    }
    if (![status isKindOfClass:NSDictionary.class] ||
        ![status[@"bundleIdentifier"] isEqualToString:bundleID]) {
        return Failure(@"尚未读取到目标 App 的 Hook 启动记录。请在目标 App 前台运行时点“检查 Hook”；没有运行记录通常表示 Hook 尚未注入，或 Core 未收到状态回报。");
    }
    // Hook reports are persisted across launches. Never present an old report
    // as a live check: verify that the recorded PID still belongs to this app.
    NSNumber *recordedPID = [status[@"processID"] respondsToSelector:@selector(intValue)] ? status[@"processID"] : nil;
    NSString *liveBundleID = recordedPID.intValue > 0 ? ApplicationBundleIdentifierForPID((pid_t)recordedPID.intValue) : nil;
    if (![liveBundleID isEqualToString:bundleID]) {
        BOOL processEnumerationSucceeded = NO;
        NSArray<NSNumber *> *livePIDs = RunningPIDsForBundleIdentifier(bundleID, &processEnumerationSucceeded);
        NSDate *oldTimestamp = [status[@"timestamp"] isKindOfClass:NSDate.class] ? status[@"timestamp"] : nil;
        NSDateFormatter *oldFormatter = [[NSDateFormatter alloc] init];
        oldFormatter.locale = [[NSLocale alloc] initWithLocaleIdentifier:@"en_US_POSIX"];
        oldFormatter.dateFormat = @"yyyy-MM-dd HH:mm:ss";
        NSString *oldTime = oldTimestamp ? [oldFormatter stringFromDate:oldTimestamp] : @"未知时间";
        if (livePIDs.count > 0) {
            return Failure([NSString stringWithFormat:@"检测到目标 App 当前正在运行（PID %@），但 Hook 状态文件仍是历史记录（PID %@，%@）。当前进程没有上报 Hook 启动状态；旧记录的字段结果不能代表当前 Hook 状态。请检查当前进程是否加载插件及状态回报。", [livePIDs componentsJoinedByString:@", "], recordedPID ?: @"未知", oldTime]);
        }
        if (!processEnumerationSucceeded) {
            return Failure([NSString stringWithFormat:@"无法验证目标 App 的当前进程状态。Hook 状态文件记录的是历史 PID %@（%@），且系统进程枚举失败；不能据此判定 App 未运行或 Hook 已通过。", recordedPID ?: @"未知", oldTime]);
        }
        return Failure([NSString stringWithFormat:@"没有当前运行中的 %@ 进程可供实测。找到的是历史启动记录（PID %@，%@）；记录里的字段结果不能代表当前 Hook 状态。请打开目标 App 后再点“检查 Hook”。", bundleID, recordedPID ?: @"未知", oldTime]);
    }
    BOOL configLoaded = [status[@"configLoaded"] respondsToSelector:@selector(boolValue)] &&
                        [status[@"configLoaded"] boolValue];
    BOOL mgAnswer = [status[@"mgCopyAnswerInstalled"] respondsToSelector:@selector(boolValue)] &&
                    [status[@"mgCopyAnswerInstalled"] boolValue];
    BOOL mgMultiple = [status[@"mgCopyMultipleAnswersInstalled"] respondsToSelector:@selector(boolValue)] &&
                      [status[@"mgCopyMultipleAnswersInstalled"] boolValue];
    BOOL sysctlByName = [status[@"sysctlByNameInstalled"] respondsToSelector:@selector(boolValue)] &&
                        [status[@"sysctlByNameInstalled"] boolValue];
    NSString *source = status[@"configSource"] ?: @"unknown";
    NSString *phase = status[@"phase"] ?: @"unknown";
    BOOL fieldTestsPending = [status[@"fieldTestsPending"] respondsToSelector:@selector(boolValue)] &&
                             [status[@"fieldTestsPending"] boolValue];
    NSNumber *pid = status[@"processID"];
    NSDate *timestamp = status[@"timestamp"];
    NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
    formatter.locale = [[NSLocale alloc] initWithLocaleIdentifier:@"en_US_POSIX"];
    formatter.dateFormat = @"yyyy-MM-dd HH:mm:ss";
    NSString *timeText = [timestamp isKindOfClass:NSDate.class] ? [formatter stringFromDate:timestamp] : @"未知";
    NSString *sourceText = [source isEqualToString:@"per-app"] ? @"分 App 配置" :
                            ([source isEqualToString:@"global"] ? @"全局配置" :
                             ([source isEqualToString:@"legacy"] ? @"旧路径配置" : @"无有效配置"));
    NSString *output = [NSString stringWithFormat:
        @"目标 App Hook 启动记录：%@\n配置来源：%@\n配置解析：%@\nMGCopyAnswer：%@\nMGCopyMultipleAnswers：%@\nsysctlbyname：%@\n初始化阶段：%@\n进程 PID：%@\n记录时间：%@",
        bundleID, sourceText, configLoaded ? @"成功" : @"失败/未找到",
        mgAnswer ? @"已安装" : @"未安装",
        mgMultiple ? @"已安装" : @"未安装",
        sysctlByName ? @"已安装" : @"未安装",
        phase, pid ?: @"未知", timeText];
    NSDictionary *fieldTests = [status[@"fieldTests"] isKindOfClass:NSDictionary.class] ? status[@"fieldTests"] : @{};
    NSMutableArray<NSString *> *testLines = [NSMutableArray array];
    for (NSString *key in [[fieldTests allKeys] sortedArrayUsingSelector:@selector(compare:)]) {
        NSString *result = fieldTests[key];
        NSString *resultText = [result isEqualToString:@"pass"] ? @"通过" :
                               ([result isEqualToString:@"fail"] ? @"失败（返回值不匹配配置）" :
                                ([result isEqualToString:@"type-mismatch"] ? @"失败（接口返回类型与配置格式不同）" :
                                 ([result isEqualToString:@"value-mismatch"] ? @"失败（接口返回了值，但与配置不一致）" :
                                  ([result isEqualToString:@"no-answer"] ? @"失败（接口未返回值；配置替换未生效）" :
                                    ([result isEqualToString:@"partial"] ? @"部分生效（网络标记可模拟；不包含限速或丢包）" :
                                     ([result isEqualToString:@"not-configured"] ? @"未配置（当前 Hook 未收到该字段）" : @"无法测试（接口不可用）"))))));
        [testLines addObject:[NSString stringWithFormat:@"%@：%@", key, resultText]];
    }
    NSString *fieldTestSummary = testLines.count ? [testLines componentsJoinedByString:@"\n"] :
        (fieldTestsPending ? @"自检正在后台运行；稍后再次点击“检查 Hook”，无需重启目标 App。" :
                             @"本次自检已完成，但没有配置可直接核对的字段。请检查当前环境是否已应用可测试参数；这不代表 Hook 已通过。");
    output = [output stringByAppendingFormat:@"\n字段自检（本进程主动查询，不显示标识值）：\n%@", fieldTestSummary];
    output = [output stringByAppendingString:@"\n机型/系统版本按接口分别实测：MobileGestalt、Foundation、sysctlbyname 与 sysctl MIB；未配置项不会标为通过。"];
    return @{@"ok": @YES, @"action": @"hook-status", @"output": output};
}

static NSDictionary *KeychainCleanupStatus(NSString *bundleID) {
    if (!ValidBundleID(bundleID)) return Failure(@"Bundle ID 格式无效。");
    // Read the mobile-owned status mirror. Do not enumerate Data/Application:
    // iOS may deny that directory even when the Root Helper can perform cleanup.
    struct passwd *mobile = getpwnam("mobile");
    NSString *sharedDirectory = @"/var/mobile/Library/Preferences/com.modhw.ios.hook-status";
    NSString *sharedPath = [[sharedDirectory stringByAppendingPathComponent:bundleID] stringByAppendingPathExtension:@"keychain.plist"];
    struct stat sharedDirectoryStat, sharedStat;
    if (mobile && lstat(sharedDirectory.fileSystemRepresentation, &sharedDirectoryStat) == 0 &&
        S_ISDIR(sharedDirectoryStat.st_mode) && sharedDirectoryStat.st_uid == mobile->pw_uid &&
        (sharedDirectoryStat.st_mode & 0777) == 0700 && lstat(sharedPath.fileSystemRepresentation, &sharedStat) == 0) {
        if (!S_ISREG(sharedStat.st_mode) || sharedStat.st_uid != mobile->pw_uid || (sharedStat.st_mode & 0777) != 0600)
            return Failure(@"Keychain 清理状态文件权限校验失败。");
        NSDictionary *shared = [NSDictionary dictionaryWithContentsOfFile:sharedPath];
        if (![shared isKindOfClass:NSDictionary.class] || ![shared[@"bundleIdentifier"] isEqualToString:bundleID])
            return Failure(@"Keychain 清理状态与目标 App 不匹配。");
        if ([shared[@"state"] isEqualToString:@"pending"])
            return @{ @"ok": @YES, @"pending": @YES, @"action": @"keychain-clean-status",
                      @"output": @"Keychain 清理任务已排队，尚未收到目标 App 的完成回报。请打开目标 App 一次，再检查结果。" };
        if ([shared[@"state"] isEqualToString:@"completed"] && [shared[@"success"] respondsToSelector:@selector(boolValue)]) {
            BOOL success = [shared[@"success"] boolValue];
            BOOL keychainSuccess = [shared[@"keychainCleanupSuccess"] respondsToSelector:@selector(boolValue)]
                ? [shared[@"keychainCleanupSuccess"] boolValue] : success;
            NSUInteger matchedItemCount = [shared[@"matchedItemCount"] respondsToSelector:@selector(unsignedIntegerValue)]
                ? [shared[@"matchedItemCount"] unsignedIntegerValue] : 0;
            NSNumber *remainingItemCount = [shared[@"remainingItemCount"] respondsToSelector:@selector(unsignedIntegerValue)]
                ? shared[@"remainingItemCount"] : nil;
            NSNumber *appGroupCleanupSuccess = [shared[@"appGroupCleanupSuccess"] respondsToSelector:@selector(boolValue)]
                ? shared[@"appGroupCleanupSuccess"] : nil;
            NSUInteger appGroupContainerCount = [shared[@"appGroupContainerCount"] respondsToSelector:@selector(unsignedIntegerValue)]
                ? [shared[@"appGroupContainerCount"] unsignedIntegerValue] : 0;
            NSUInteger appGroupRemainingCount = [shared[@"appGroupRemainingCount"] respondsToSelector:@selector(unsignedIntegerValue)]
                ? [shared[@"appGroupRemainingCount"] unsignedIntegerValue] : 0;
            NSString *cleanupFailureReason = [shared[@"failureReason"] isKindOfClass:NSString.class]
                ? shared[@"failureReason"] : nil;
            NSDate *completedAt = [shared[@"completedAt"] isKindOfClass:NSDate.class] ? shared[@"completedAt"] : nil;
            NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
            formatter.locale = [[NSLocale alloc] initWithLocaleIdentifier:@"en_US_POSIX"];
            formatter.dateFormat = @"yyyy-MM-dd HH:mm:ss";
            NSString *time = completedAt ? [formatter stringFromDate:completedAt] : @"未知";
            NSString *summary = remainingItemCount
                ? [NSString stringWithFormat:@"Keychain %@；目标 App 声明的访问组删除前命中 %lu 条，删除后复核剩余 %lu 条本机条目",
                   (keychainSuccess && remainingItemCount.unsignedIntegerValue == 0) ? @"清理并复核成功" : @"清理未通过复核",
                   (unsigned long)matchedItemCount, (unsigned long)remainingItemCount.unsignedIntegerValue]
                : (!success ? @"Keychain 清理失败；旧版状态没有删除后复核数据" : (matchedItemCount > 0
                    ? [NSString stringWithFormat:@"Keychain 清理请求完成；删除前命中 %lu 条，但旧版状态没有删除后复核数据", (unsigned long)matchedItemCount]
                    : @"Keychain 任务完成，但目标 App 声明的访问组没有命中可删除的本机条目"));
            if ([appGroupCleanupSuccess boolValue]) {
                summary = [summary stringByAppendingFormat:@"；App Group 容器已检查 %lu 个，仍有 %lu 个未清空",
                           (unsigned long)appGroupContainerCount, (unsigned long)appGroupRemainingCount];
            } else {
                summary = [summary stringByAppendingFormat:@"；App Group 清理失败或未收到复核结果（已检查 %lu 个，未通过复核 %lu 个）",
                           (unsigned long)appGroupContainerCount, (unsigned long)appGroupRemainingCount];
            }
            if (cleanupFailureReason.length > 0)
                summary = [summary stringByAppendingFormat:@"。失败详情：%@", cleanupFailureReason];
            return @{ @"ok": @(success), @"pending": @NO, @"action": @"keychain-clean-status",
                      @"output": [NSString stringWithFormat:@"%@。\n完成时间：%@\n范围：目标 App 签名声明的全部 Keychain 访问组本机条目和 App Group 容器；iCloud 同步条目及服务端数据不清理。共享组中的数据会同时影响使用该组的其他 App。", summary, time] };
        }
    }
    return Failure(@"当前没有共享状态记录。升级后先打开目标 App 一次，让仍在队列中的清理任务执行并回报，再检查结果。此提示本身不代表清理成功或失败，也不需要重做 App 数据清理。");
}

static BOOL ApplyHookProfile(NSString *bundleID, NSDictionary *profile, BOOL global, NSString **message) {
    NSString *validationError = nil;
    if ((!global && !ValidBundleID(bundleID)) || !ValidateHookProfile(profile, &validationError)) {
        if (message) *message = validationError ?: @"Bundle ID 无效。";
        return NO;
    }
    struct passwd *mobile = getpwnam("mobile");
    if (!mobile) {
        if (message) *message = @"找不到 mobile 账户。";
        return NO;
    }
    NSString *preferences = @"/var/mobile/Library/Preferences";
    struct stat parentMetadata;
    if (lstat(preferences.fileSystemRepresentation, &parentMetadata) != 0 || !S_ISDIR(parentMetadata.st_mode)) {
        if (message) *message = @"Hook 配置父目录不存在或不是普通目录。";
        return NO;
    }
    NSString *root = [preferences stringByAppendingPathComponent:@"com.modhw.ios.profiles"];
    NSString *backupRoot = [root stringByAppendingPathComponent:(global ? @"global-backups" : @"backups")];
    if (!EnsureRootMobileDirectory(root, 0750, mobile->pw_gid) ||
        !EnsureRootMobileDirectory(backupRoot, 0750, mobile->pw_gid)) {
        if (message) *message = @"无法安全创建或验证 Hook 配置目录。";
        return NO;
    }

    NSString *target = global ? [preferences stringByAppendingPathComponent:@"com.modhw.ios.devices.plist"] : [[root stringByAppendingPathComponent:bundleID] stringByAppendingPathExtension:@"plist"];
    struct stat existing;
    BOOL hasExisting = lstat(target.fileSystemRepresentation, &existing) == 0;
    if (hasExisting && !S_ISREG(existing.st_mode)) {
        if (message) *message = @"目标配置不是普通文件，拒绝覆盖。";
        return NO;
    }
    if (!hasExisting && errno != ENOENT) {
        if (message) *message = @"无法检查目标配置文件。";
        return NO;
    }

    NSString *backupPath = nil;
    if (hasExisting) {
        NSData *oldData = [NSData dataWithContentsOfFile:target options:NSDataReadingMappedIfSafe error:nil];
        if (!oldData || oldData.length == 0) {
            if (message) *message = @"无法读取旧配置，未进行覆盖。";
            return NO;
        }
        NSDateFormatter *formatter = [[NSDateFormatter alloc] init];
        formatter.locale = [[NSLocale alloc] initWithLocaleIdentifier:@"en_US_POSIX"];
        formatter.dateFormat = @"yyyyMMdd-HHmmss";
        NSString *backupLabel = global ? @"global" : bundleID;
        NSString *backupName = [NSString stringWithFormat:@"%@-%@-%d.plist", backupLabel, [formatter stringFromDate:[NSDate date]], getpid()];
        backupPath = [backupRoot stringByAppendingPathComponent:backupName];
        if (!WriteSecureFile(backupPath, oldData, mobile->pw_gid)) {
            if (message) *message = @"旧配置备份失败，已取消写入。";
            return NO;
        }
    }

    NSError *serializationError = nil;
    NSData *plistData = [NSPropertyListSerialization dataWithPropertyList:profile
                                                                    format:NSPropertyListXMLFormat_v1_0
                                                                   options:0
                                                                     error:&serializationError];
    if (!plistData) {
        if (message) *message = [NSString stringWithFormat:@"Hook 配置序列化失败：%@", serializationError.localizedDescription ?: @"未知错误"];
        return NO;
    }
    if (!WriteSecureFile(target, plistData, mobile->pw_gid)) {
        if (message) *message = @"Hook 配置原子写入失败；旧文件保持不变。";
        return NO;
    }
    if (!global && !AddBundleToSubstrateFilter(bundleID, &validationError)) {
        if (message) *message = validationError ?: @"Hook 注入目标登记失败。配置已保存，但尚未启用注入。";
        return NO;
    }
    if (message) {
    NSString *scopeLabel = global ? @"全局" : [NSString stringWithFormat:@"App %@", bundleID];
    if (global) {
        *message = backupPath
            ? [NSString stringWithFormat:@"%@ Hook 配置文件已写入并通过回读校验。此状态仅代表配置写入成功，不代表运行时 Hook 已加载；请先执行一次 Respring，再强制关闭并重新打开目标 App。旧配置备份：%@。", scopeLabel, backupPath]
            : [NSString stringWithFormat:@"%@ Hook 配置文件已写入并通过回读校验。此状态仅代表配置写入成功，不代表运行时 Hook 已加载；请先执行一次 Respring，再强制关闭并重新打开目标 App。", scopeLabel];
    } else {
        *message = backupPath
            ? [NSString stringWithFormat:@"%@ Hook 配置文件已写入并通过回读校验，目标 Bundle ID 已加入 Substrate 过滤名单。此状态仅代表配置写入成功，不代表运行时 Hook 已加载；请先执行一次 Respring，再强制关闭并重新打开目标 App。旧配置备份：%@。", scopeLabel, backupPath]
            : [NSString stringWithFormat:@"%@ Hook 配置文件已写入并通过回读校验，目标 Bundle ID 已加入 Substrate 过滤名单。此状态仅代表配置写入成功，不代表运行时 Hook 已加载；请先执行一次 Respring，再强制关闭并重新打开目标 App。", scopeLabel];
    }
    }
    return YES;
}
static NSDictionary *ExecuteRequest(NSDictionary *request) {
    NSString *action = request[@"action"];
    if (![action isKindOfClass:NSString.class]) return Failure(@"缺少操作类型。");

    if ([action isEqualToString:@"status"]) {
        return @{@"ok": @YES, @"paired": @NO, @"helper": @"Alpha11 Maintenance Helper"};
    }
    if ([action isEqualToString:@"installed-apps"]) {
        // The Core daemon runs as mobile and cannot enumerate other apps'
        // protected bundle containers. Perform this read-only inventory from
        // the already authenticated, root-owned maintenance helper instead.
        NSString *root = @"/var/containers/Bundle/Application";
        NSError *scanError = nil;
        NSArray *containers = [NSFileManager.defaultManager contentsOfDirectoryAtPath:root error:&scanError];
        if (!containers) {
            NSString *message = [NSString stringWithFormat:@"无法读取系统应用容器目录 %@：%@",
                root, scanError.localizedDescription ?: @"未知错误"];
            return Failure(message);
        }
        NSMutableArray *apps = [NSMutableArray array];
        NSUInteger bundleCount = 0;
        NSMutableArray *warnings = [NSMutableArray array];
        for (NSString *container in containers) {
            if ([container hasPrefix:@"."]) continue;
            NSString *containerPath = [root stringByAppendingPathComponent:container];
            NSError *containerError = nil;
            NSArray *children = [NSFileManager.defaultManager contentsOfDirectoryAtPath:containerPath error:&containerError];
            if (!children) {
                if (warnings.count < 8) [warnings addObject:[NSString stringWithFormat:@"%@：%@", container, containerError.localizedDescription ?: @"读取失败"]];
                continue;
            }
            for (NSString *child in children) {
                if (![child.pathExtension.lowercaseString isEqualToString:@"app"]) continue;
                bundleCount++;
                NSString *appPath = [containerPath stringByAppendingPathComponent:child];
                NSString *plistPath = [appPath stringByAppendingPathComponent:@"Info.plist"];
                NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:plistPath];
                NSString *bundleID = info[@"CFBundleIdentifier"];
                if (![bundleID isKindOfClass:NSString.class] || bundleID.length == 0) continue;
                NSString *name = info[@"CFBundleDisplayName"] ?: info[@"CFBundleName"] ?: child.stringByDeletingPathExtension;
                NSString *version = info[@"CFBundleShortVersionString"] ?: @"";
                [apps addObject:@{@"name": name, @"bundleIdentifier": bundleID, @"version": version}];
            }
        }
        [apps sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
            return [a[@"name"] localizedCaseInsensitiveCompare:b[@"name"]];
        }];
        NSDictionary *inventory = @{@"apps": apps, @"scanRoot": root,
                                    @"containerCount": @(containers.count), @"bundleCount": @(bundleCount),
                                    @"warnings": warnings};
        NSData *data = [NSJSONSerialization dataWithJSONObject:inventory options:0 error:nil];
        NSString *output = data ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding] : nil;
        if (!output) return Failure(@"应用清单序列化失败。");
        return @{@"ok": @YES, @"action": action, @"output": output};
    }
    if ([action isEqualToString:@"hook-status"]) {
        return HookRuntimeStatus(request[@"bundleID"]);
    }
    if ([action isEqualToString:@"keychain-clean-status"]) {
        return KeychainCleanupStatus(request[@"bundleID"]);
    }

    BOOL isGlobalProfile = [action isEqualToString:@"apply-global-profile"];
    if (isGlobalProfile || [action isEqualToString:@"apply-profile"]) {
        NSString *bundleID = request[@"bundleID"];
        BOOL confirm = [request[@"confirm"] isKindOfClass:NSNumber.class] && [request[@"confirm"] boolValue];
        if (!confirm) return Failure(@"应用 Hook 配置必须明确确认。");
        NSString *message = nil;
        if (!ApplyHookProfile(isGlobalProfile ? nil : bundleID, request[@"profile"], isGlobalProfile, &message))
            return Failure(message ?: @"Hook 配置应用失败。");
        return @{@"ok": @YES, @"action": action, @"output": message ?: @"Hook 配置已写入。"};
    }

    NSString *path = nil;
    NSMutableArray<NSString *> *arguments = [NSMutableArray array];
    NSString *bundleID = request[@"bundleID"];
    NSString *archive = request[@"archive"];
    BOOL confirm = [request[@"confirm"] isKindOfClass:NSNumber.class] && [request[@"confirm"] boolValue];

    if ([action isEqualToString:@"backup"]) {
        if (!ValidBundleID(bundleID)) return Failure(@"Bundle ID 格式无效。");
        path = JailbreakPath(@"usr/bin/mod-hw-app-backup");
        [arguments addObject:bundleID];
    } else if ([action isEqualToString:@"verify"]) {
        if (!ValidArchiveName(archive)) return Failure(@"备份文件名无效。");
        path = JailbreakPath(@"usr/bin/mod-hw-app-backup-verify");
        [arguments addObject:archive];
    } else if ([action isEqualToString:@"restore"]) {
        if (!ValidBundleID(bundleID) || !ValidArchiveName(archive) || !confirm)
            return Failure(@"还原必须提供有效 Bundle ID、备份文件名和明确确认。");
        path = JailbreakPath(@"usr/bin/mod-hw-app-restore");
        [arguments addObjectsFromArray:@[bundleID, archive, @"--confirm"]];
    } else if ([action isEqualToString:@"clean"]) {
        if (!ValidBundleID(bundleID) || !confirm)
            return Failure(@"清理必须提供有效 Bundle ID 和明确确认。");
        NSString *containerDiagnostic = nil;
        NSString *containerPath = FindUniqueAppContainer(bundleID, &containerDiagnostic);
        if (!containerPath) return Failure(containerDiagnostic ?: @"无法安全定位目标 App 数据容器。");
        NSString *appDiagnostic = nil;
        NSString *appExecutable = FindUniqueInstalledAppExecutable(bundleID, &appDiagnostic);
        if (!appExecutable) return Failure(appDiagnostic ?: @"无法读取目标 App 可执行文件名称。");
        NSString *filterError = nil;
        if (!AddBundleToSubstrateFilter(bundleID, &filterError))
            return Failure(filterError ?: @"无法将目标 App 加入 Hook 注入名单，未执行清理。");
        path = JailbreakPath(@"usr/bin/mod-hw-app-clean");
        [arguments addObjectsFromArray:@[bundleID, @"--confirm", containerPath, appExecutable]];
    } else if ([action isEqualToString:@"config-backup"]) {
        path = JailbreakPath(@"usr/bin/mod-hw-config-backup");
    } else if ([action isEqualToString:@"config-restore"]) {
        if (!confirm) return Failure(@"配置还原必须明确确认。");
        path = JailbreakPath(@"usr/bin/mod-hw-config-restore");
    } else if ([action isEqualToString:@"keychain-diagnose"]) {
        if (!ValidBundleID(bundleID)) return Failure(@"Bundle ID 格式无效。");
        path = JailbreakPath(@"usr/bin/mod-hw-keychain-diagnose");
        [arguments addObject:bundleID];
    } else if ([action isEqualToString:@"diagnose-config"]) {
        path = JailbreakPath(@"usr/bin/mod-hw-diagnose");
    } else if ([action isEqualToString:@"selftest"]) {
        path = JailbreakPath(@"usr/bin/mod-hw-selftest");
    } else if ([action isEqualToString:@"acceptance-iphone12"]) {
        path = JailbreakPath(@"usr/bin/mod-hw-acceptance-iphone12");
    } else {
        return Failure(@"只允许 status、installed-apps、backup、verify、restore、clean、config-backup、config-restore、keychain-diagnose、diagnose-config、selftest、acceptance-iphone12、keychain-clean-status、hook-status。");
    }

    if (!path || access(path.fileSystemRepresentation, X_OK) != 0)
        return Failure([NSString stringWithFormat:@"维护脚本未安装或不可执行。自动识别的 Bootstrap：%@；脚本：%@",
                        JailbreakRootPath() ?: @"未识别", path ?: @"路径解析失败"]);
    NSString *output = @"";
    BOOL timedOut = NO, truncated = NO;
    int exitCode = RunFixedTool(path.fileSystemRepresentation, arguments, &output, &timedOut, &truncated);
    NSMutableDictionary *response = [@{
        @"ok": (exitCode == 0 ? @YES : @NO),
        @"action": action,
        @"exitCode": @(exitCode),
        @"output": output
    } mutableCopy];
    if (timedOut) response[@"error"] = @"操作超过 300 秒，已终止执行。";
    if (truncated) response[@"outputTruncated"] = @YES;
    return response;
}

static void HandleClient(int fd) {
    struct timeval timeout = {.tv_sec = 5, .tv_usec = 0};
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof(timeout));
    pid_t peer = 0;
    if (!PeerIsMobile(fd, &peer)) {
        SendJSON(fd, Failure(@"仅允许本机 mobile 进程连接。"));
        return;
    }
    NSDictionary *request = nil;
    if (!ReadRequest(fd, &request)) {
        SendJSON(fd, Failure(@"请求格式无效或超过长度限制。"));
        return;
    }
    NSString *action = request[@"action"];
    if ([action isEqualToString:@"hook-profile"]) {
        NSString *bundleID = request[@"bundleID"];
        NSString *actualBundleID = ApplicationBundleIdentifierForPID(peer);
        if (!actualBundleID || ![actualBundleID isEqualToString:bundleID]) {
            SendJSON(fd, Failure(@"调用进程与请求 Bundle ID 不匹配，拒绝读取 Hook 配置。"));
            return;
        }
        NSString *source = nil;
        NSDictionary *profile = HookProfileForBundleIdentifier(actualBundleID, &source);
        if (!profile) {
            SendJSON(fd, Failure(@"该 App 没有可用的分 App 或全局 Hook 配置。"));
            return;
        }
        SendJSON(fd, @{ @"ok": @YES, @"action": @"hook-profile", @"bundleIdentifier": actualBundleID,
                        @"source": source ?: @"unknown", @"profile": profile });
        return;
    }
    if (!PeerIsTrustedCore(fd, &peer)) {
        SendJSON(fd, Failure(@"仅允许已安装的 iDeviceLab Core 服务执行维护请求。"));
        return;
    }
    NSNumber *managerPIDValue = request[@"managerPID"];
    if (![managerPIDValue isKindOfClass:NSNumber.class] ||
        managerPIDValue.longLongValue <= 1 || managerPIDValue.longLongValue > INT_MAX) {
        SendJSON(fd, Failure(@"缺少有效的 Manager 进程标识。"));
        return;
    }
    pid_t managerPID = (pid_t)managerPIDValue.intValue;
    if (managerPID <= 1) {
        SendJSON(fd, Failure(@"Manager 进程标识无效。"));
        return;
    }
    if ([action isEqualToString:@"status"]) {
        BOOL paired = PeerMatchesPinned(managerPID);
        SendJSON(fd, @{@"ok": @YES, @"paired": @(paired), @"helper": @"Alpha11 Maintenance Helper"});
        return;
    }
    if ([action isEqualToString:@"pair"]) {
        NSString *message = nil;
        BOOL paired = PairManagerProcess(managerPID, &message);
        SendJSON(fd, paired
            ? @{@"ok": @YES, @"paired": @YES, @"action": @"pair", @"output": message ?: @"配对成功。"}
            : @{@"ok": @NO, @"paired": @NO, @"action": @"pair", @"error": message ?: @"配对失败。"});
        return;
    }
    if (!PeerMatchesPinned(managerPID)) {
        SendJSON(fd, Failure(@"管理器尚未配对或签名已变化；请在管理器设置中点击“直接配对权限助手”。"));
        return;
    }
    SendJSON(fd, ExecuteRequest(request));
}

int main(void) {
    @autoreleasepool {
        if (geteuid() != 0) return 1;
        signal(SIGPIPE, SIG_IGN);
        NSString *root = JailbreakRootPath() ?: @"";
        NSString *pathValue = [NSString stringWithFormat:@"%@/usr/bin:%@/bin:/usr/bin:/bin:/usr/sbin:/sbin", root, root];
        setenv("PATH", pathValue.UTF8String, 1);
        setenv("HOME", "/var/root", 1);
        struct passwd *mobile = getpwnam("mobile");
        if (!mobile) return 2;

        struct stat existing;
        if (lstat(kSocketPath, &existing) == 0) {
            if (!S_ISSOCK(existing.st_mode) || existing.st_uid != 0) return 3;
            if (unlink(kSocketPath) != 0) return 4;
        } else if (errno != ENOENT) {
            return 5;
        }

        int server = socket(AF_UNIX, SOCK_STREAM, 0);
        if (server < 0) return 6;
        struct sockaddr_un address = {0};
        address.sun_family = AF_UNIX;
        strlcpy(address.sun_path, kSocketPath, sizeof(address.sun_path));
        if (bind(server, (struct sockaddr *)&address, sizeof(address)) != 0) {
            close(server);
            return 7;
        }
        if (chown(kSocketPath, 0, mobile->pw_gid) != 0 || chmod(kSocketPath, 0660) != 0 ||
            listen(server, 8) != 0) {
            unlink(kSocketPath);
            close(server);
            return 8;
        }

        for (;;) {
            int client = accept(server, NULL, NULL);
            if (client < 0) {
                if (errno == EINTR) continue;
                sleep(1);
                continue;
            }
            @autoreleasepool { HandleClient(client); }
            close(client);
        }
    }
    return 0;
}

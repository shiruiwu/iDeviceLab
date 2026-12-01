%config(generator=libhooker);
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <dispatch/dispatch.h>
#import <mach-o/dyld.h>
#import <sys/sysctl.h>
#import <sys/types.h>
#import <stdint.h>
#import <fcntl.h>
#import <sys/stat.h>
#import <sys/mount.h>
#import <sys/attr.h>
#import <dirent.h>
#import <limits.h>
#import <sys/socket.h>
#import <sys/time.h>
#import <netinet/in.h>
#import <arpa/inet.h>
#import <unistd.h>
#import <stdio.h>
#import <stdlib.h>
#import <errno.h>

static NSString * const kTarget = @"com.kuaishou.nebula";
static NSString * const kConfig = @"/var/mobile/Library/Preferences/com.idevelab.jailbreaktesttweak.plist";
static BOOL gEnabled = NO;
static BOOL gManagerLoaded = NO;
static __thread BOOL gWriting = NO;
static uint32_t gLastImageCount = UINT32_MAX;

static BOOL MatchPath(NSString *path) {
    if (!path.length) return NO;
    // The profile manager lives under /var/jb and must remain visible to its
    // own checks while JBT simulates hiding other jailbreak paths.
    if ([path rangeOfString:@"mod_hw_for_ios.dylib" options:NSCaseInsensitiveSearch].location != NSNotFound ||
        [path rangeOfString:@"mod_hw_for_ios.plist" options:NSCaseInsensitiveSearch].location != NSNotFound ||
        [path rangeOfString:@"/var/mobile/Library/Preferences/com.modhw.ios.devices.plist" options:NSCaseInsensitiveSearch].location != NSNotFound ||
        [path rangeOfString:@"/var/mobile/Library/Preferences/com.modhw.ios.profiles/" options:NSCaseInsensitiveSearch].location != NSNotFound) {
        return NO;
    }
    // The profile manager resolves Substrate symbols during its constructor.
    // Keep its runtime visible to MSGetImageByName/dlsym when both tweaks load.
    if (gManagerLoaded &&
        ([path rangeOfString:@"CydiaSubstrate.framework" options:NSCaseInsensitiveSearch].location != NSNotFound ||
         [path rangeOfString:@"/usr/lib/libsubstrate" options:NSCaseInsensitiveSearch].location != NSNotFound)) {
        return NO;
    }
    NSArray<NSString *> *markers = @[
        @"/Applications/Cydia.app", @"/Applications/Sileo.app",
        @"/Applications/Zebra.app", @"/Applications/Filza.app",
        @"/JailbreakTestTweak.dylib", @"/MobileSubstrate.dylib",
        @"/Library/MobileSubstrate/", @"/var/jb/", @"/private/preboot/",
        @"/usr/lib/libsubstrate",
        @"/usr/lib/libhooker", @"/usr/lib/substitute",
        @"/usr/lib/TweakInject",
        @"/private/var/stash/", @"/usr/bin/ssh",
        @"/usr/sbin/sshd", @"/etc/apt/", @"/var/lib/dpkg/"
    ];
    for (NSString *marker in markers) {
        if ([path rangeOfString:marker options:NSCaseInsensitiveSearch].location != NSNotFound) return YES;
    }
    return NO;
}

static BOOL MatchEnvironmentKey(NSString *key) {
    if (!key.length) return NO;
    NSArray<NSString *> *keys = @[
        @"DYLD_INSERT_LIBRARIES", @"DYLD_LIBRARY_PATH",
        @"DYLD_FRAMEWORK_PATH", @"_MSSafeMode",
        @"SUBSTRATE", @"LIBHOOKER", @"FRIDA"
    ];
    for (NSString *candidate in keys) {
        if ([key caseInsensitiveCompare:candidate] == NSOrderedSame) return YES;
    }
    return NO;
}

static BOOL MatchURLScheme(NSString *scheme) {
    if (!scheme.length) return NO;
    return [@[@"cydia", @"sileo", @"zbra", @"filza", @"activator",
               @"dopamine", @"undecimus", @"frida", @"ssh"]
        containsObject:scheme.lowercaseString];
}

static BOOL IsProfileManagerLoaded(void) {
    uint32_t imageCount = _dyld_image_count();
    for (uint32_t index = 0; index < imageCount; index++) {
        const char *rawPath = _dyld_get_image_name(index);
        if (!rawPath) continue;
        NSString *path = [NSString stringWithUTF8String:rawPath];
        if ([path rangeOfString:@"mod_hw_for_ios.dylib" options:NSCaseInsensitiveSearch].location != NSNotFound ||
            [path rangeOfString:@"idevelab_profile_hook.dylib" options:NSCaseInsensitiveSearch].location != NSNotFound) {
            return YES;
        }
    }
    return NO;
}

static BOOL IsSuspiciousProcess(const char *rawName) {
    if (!rawName) return NO;
    NSString *name = [NSString stringWithUTF8String:rawName];
    if (!name.length) return NO;
    NSArray<NSString *> *markers = @[
        @"sshd", @"frida", @"dopamine", @"sileo", @"filza", @"zebra",
        @"ellekit", @"substrate", @"substitute", @"tweak", @"jailbreakd",
        @"launchdhook", @"libhooker"
    ];
    for (NSString *marker in markers) {
        if ([name rangeOfString:marker options:NSCaseInsensitiveSearch].location != NSNotFound) return YES;
    }
    return NO;
}

static BOOL SendAll(int fd, const void *bytes, size_t length) {
    const uint8_t *cursor = (const uint8_t *)bytes;
    while (length > 0) {
        ssize_t sent = send(fd, cursor, length, 0);
        if (sent < 0 && errno == EINTR) continue;
        if (sent <= 0) return NO;
        cursor += sent;
        length -= (size_t)sent;
    }
    return YES;
}

// Read the same authoritative mode value shown by the viewer. Reading the
// preference file from inside a sandboxed app process can be denied by the
// app's sandbox even when the mobile-owned file is present.
static int ReadEnabledFromReportDaemon(void) {
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd < 0) return -1;
    struct timeval timeout = {0, 300000};
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, sizeof(timeout));
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof(timeout));

    struct sockaddr_in address;
    memset(&address, 0, sizeof(address));
    address.sin_family = AF_INET;
    address.sin_port = htons(38491);
    address.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    if (connect(fd, (struct sockaddr *)&address, sizeof(address)) != 0) {
        close(fd);
        return -1;
    }

    static const char request[] =
        "GET /mode HTTP/1.1\r\nHost: 127.0.0.1\r\nConnection: close\r\n\r\n";
    if (!SendAll(fd, request, sizeof(request) - 1)) {
        close(fd);
        return -1;
    }
    shutdown(fd, SHUT_WR);
    char response[512] = {0};
    size_t used = 0;
    while (used + 1 < sizeof(response)) {
        ssize_t received = recv(fd, response + used, sizeof(response) - used - 1, 0);
        if (received < 0 && errno == EINTR) continue;
        if (received <= 0) break;
        used += (size_t)received;
    }
    close(fd);
    response[used] = '\0';

    char *body = strstr(response, "\r\n\r\n");
    if (!body) return -1;
    body += 4;
    if (strstr(body, "\"enabled\":true")) return 1;
    if (strstr(body, "\"enabled\":false")) return 0;
    return -1;
}

/*
 * The target app is sandboxed. It cannot reliably write into /var/mobile/Library/Logs.
 * Send each event to the local-only report daemon; the daemon runs as mobile and owns
 * the report file. No LAN listener or external network connection is opened.
 */
static dispatch_queue_t RecordQueue(void) {
    static dispatch_queue_t queue;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        queue = dispatch_queue_create("com.idevelab.jbt.event-writer", DISPATCH_QUEUE_SERIAL);
    });
    return queue;
}

static void SendEventBody(NSData *body) {
    int fd = socket(AF_INET, SOCK_STREAM, 0);
    if (fd < 0) return;

    struct timeval timeout = {0, 300000};
    setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, sizeof(timeout));
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof(timeout));
    struct sockaddr_in address;
    memset(&address, 0, sizeof(address));
    address.sin_family = AF_INET;
    address.sin_port = htons(38491);
    address.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
    if (connect(fd, (struct sockaddr *)&address, sizeof(address)) == 0) {
        char header[256];
        int headerLength = snprintf(header, sizeof(header),
            "POST /event HTTP/1.1\r\nHost: 127.0.0.1\r\n"
            "Content-Type: application/json\r\nContent-Length: %lu\r\n"
            "Connection: close\r\n\r\n", (unsigned long)body.length);
        if (headerLength > 0 &&
            SendAll(fd, header, (size_t)headerLength) &&
            SendAll(fd, body.bytes, body.length)) {
            shutdown(fd, SHUT_WR);
            char response[128];
            (void)recv(fd, response, sizeof(response), 0);
        }
    }
    close(fd);
}

static void Record(NSString *kind, NSString *value, NSString *action) {
    if (gWriting) return;
    gWriting = YES;
    NSData *body = nil;
    @autoreleasepool {
        NSString *safeValue = value ?: @"";
        if (safeValue.length > 256) {
            safeValue = [[safeValue substringToIndex:256] stringByAppendingString:@"…"];
        }
        NSDictionary *event = @{
            @"time": @([[NSDate date] timeIntervalSince1970]),
            @"kind": kind ?: @"unknown",
            @"value": safeValue,
            @"action": action ?: @"observed"
        };
        body = [NSJSONSerialization dataWithJSONObject:event options:0 error:nil];
    }
    gWriting = NO;
    if (!body || body.length >= 1800) return;
    dispatch_async(RecordQueue(), ^{
        @autoreleasepool { SendEventBody(body); }
    });
}

static NSString *StringFromPath(const char *path) {
    return path ? ([NSString stringWithUTF8String:path] ?: @"") : @"";
}

static NSString *ResolvePathAt(int directoryFD, const char *path) {
    NSString *value = StringFromPath(path);
    if (!value.length || value.isAbsolutePath) return [value stringByStandardizingPath];

    char base[PATH_MAX] = {0};
    if (directoryFD == AT_FDCWD) {
        if (!getcwd(base, sizeof(base))) return value;
    } else if (fcntl(directoryFD, F_GETPATH, base) != 0) {
        return value;
    }
    return [[NSString stringWithUTF8String:base] stringByAppendingPathComponent:value].stringByStandardizingPath;
}

static NSString *DirectoryPathForStream(DIR *directory) {
    if (!directory) return @"";
    int directoryFD = dirfd(directory);
    if (directoryFD < 0) return @"";
    char path[PATH_MAX] = {0};
    if (fcntl(directoryFD, F_GETPATH, path) != 0) return @"";
    return StringFromPath(path);
}

static BOOL ShouldHidePath(NSString *path, NSString *kind) {
    if (gWriting) return NO;
    gWriting = YES;
    BOOL hit = MatchPath(path);
    gWriting = NO;
    if (hit) Record(kind, path, gEnabled ? @"simulated-not-found" : @"detected");
    return gEnabled && hit;
}

/*
 * Low-level filesystem hooks must not enter Foundation while resolving paths:
 * Foundation can call back into stat/open/readdir. A thread-local guard makes
 * those nested calls pass straight through to the original implementation.
 */
static BOOL ShouldHideCStringPath(int directoryFD, const char *path, NSString *kind) {
    if (gWriting) return NO;
    gWriting = YES;
    NSString *value = ResolvePathAt(directoryFD, path);
    BOOL hit = MatchPath(value);
    gWriting = NO;
    if (hit) Record(kind, value, gEnabled ? @"simulated-not-found" : @"detected");
    return gEnabled && hit;
}

%group JBTObjC
%hook NSFileManager
- (BOOL)fileExistsAtPath:(NSString *)path {
    if (ShouldHidePath(path, @"fileExistsAtPath")) return NO;
    return %orig;
}
- (BOOL)fileExistsAtPath:(NSString *)path isDirectory:(BOOL *)isDirectory {
    if (ShouldHidePath(path, @"fileExistsAtPath")) {
        if (isDirectory) *isDirectory = NO;
        return NO;
    }
    return %orig;
}
- (NSArray<NSString *> *)contentsOfDirectoryAtPath:(NSString *)path error:(NSError **)error {
    NSArray<NSString *> *contents = %orig;
    if (![contents isKindOfClass:NSArray.class]) return contents;
    NSMutableArray<NSString *> *visible = [NSMutableArray arrayWithCapacity:contents.count];
    for (NSString *entry in contents) {
        NSString *childPath = [path stringByAppendingPathComponent:entry];
        if (ShouldHidePath(childPath, @"contentsOfDirectoryAtPath")) continue;
        [visible addObject:entry];
    }
    return visible;
}
- (NSArray<NSURL *> *)contentsOfDirectoryAtURL:(NSURL *)url includingPropertiesForKeys:(NSArray<NSURLResourceKey> *)keys options:(NSDirectoryEnumerationOptions)mask error:(NSError **)error {
    NSArray<NSURL *> *contents = %orig;
    if (![contents isKindOfClass:NSArray.class]) return contents;
    NSMutableArray<NSURL *> *visible = [NSMutableArray arrayWithCapacity:contents.count];
    for (NSURL *entry in contents) {
        if (ShouldHidePath(entry.path, @"contentsOfDirectoryAtURL")) continue;
        [visible addObject:entry];
    }
    return visible;
}
- (NSDictionary<NSFileAttributeKey, id> *)attributesOfItemAtPath:(NSString *)path error:(NSError **)error {
    if (ShouldHidePath(path, @"attributesOfItemAtPath")) {
        if (error) *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileNoSuchFileError userInfo:nil];
        return nil;
    }
    return %orig;
}
- (NSDictionary<NSFileAttributeKey, id> *)attributesOfItemAtURL:(NSURL *)url error:(NSError **)error {
    if (ShouldHidePath(url.path, @"attributesOfItemAtURL")) {
        if (error) *error = [NSError errorWithDomain:NSCocoaErrorDomain code:NSFileNoSuchFileError userInfo:nil];
        return nil;
    }
    return %orig;
}
%end

%hook NSProcessInfo
- (NSDictionary<NSString *, NSString *> *)environment {
    if (gWriting) return %orig;
    gWriting = YES;
    NSDictionary<NSString *, NSString *> *environment = %orig;
    if (!gEnabled || ![environment isKindOfClass:NSDictionary.class]) {
        gWriting = NO;
        return environment;
    }
    NSMutableDictionary<NSString *, NSString *> *visible = [NSMutableDictionary dictionaryWithCapacity:environment.count];
    NSMutableArray<NSString *> *hiddenKeys = [NSMutableArray array];
    [environment enumerateKeysAndObjectsUsingBlock:^(NSString *key, NSString *value, BOOL *stop) {
        BOOL hit = MatchEnvironmentKey(key);
        if (hit) [hiddenKeys addObject:key];
        else visible[key] = value;
    }];
    gWriting = NO;
    for (NSString *key in hiddenKeys) Record(@"processInfo.environment", key, @"simulated-unset");
    return visible;
}
%end

%hook UIApplication
- (BOOL)canOpenURL:(NSURL *)url {
    if (gWriting) return %orig(url);
    gWriting = YES;
    NSString *scheme = url.scheme.lowercaseString ?: @"";
    BOOL hit = MatchURLScheme(scheme);
    NSString *value = url.absoluteString ?: scheme;
    BOOL hide = gEnabled && hit;
    gWriting = NO;
    if (hit) Record(@"canOpenURL", value, gEnabled ? @"simulated-unavailable" : @"detected");
    if (hide) return NO;
    return %orig;
}
%end
%end

%hookf(int, access, const char *path, int mode) {
    if (ShouldHideCStringPath(AT_FDCWD, path, @"access")) { errno = ENOENT; return -1; }
    return %orig;
}
%hookf(int, stat, const char *path, struct stat *buffer) {
    if (ShouldHideCStringPath(AT_FDCWD, path, @"stat")) { errno = ENOENT; return -1; }
    return %orig;
}
%hookf(int, lstat, const char *path, struct stat *buffer) {
    if (ShouldHideCStringPath(AT_FDCWD, path, @"lstat")) { errno = ENOENT; return -1; }
    return %orig;
}
%hookf(FILE *, fopen, const char *path, const char *mode) {
    if (ShouldHideCStringPath(AT_FDCWD, path, @"fopen")) { errno = ENOENT; return NULL; }
    return %orig;
}
%hookf(int, open, const char *path, int flags, mode_t mode) {
    if (ShouldHideCStringPath(AT_FDCWD, path, @"open")) { errno = ENOENT; return -1; }
    return %orig;
}
%hookf(int, openat, int directoryFD, const char *path, int flags, mode_t mode) {
    if (ShouldHideCStringPath(directoryFD, path, @"openat")) { errno = ENOENT; return -1; }
    return %orig;
}
%hookf(ssize_t, readlink, const char *path, char *buffer, size_t bufferSize) {
    if (ShouldHideCStringPath(AT_FDCWD, path, @"readlink")) { errno = ENOENT; return -1; }
    return %orig;
}
%hookf(ssize_t, readlinkat, int directoryFD, const char *path, char *buffer, size_t bufferSize) {
    if (ShouldHideCStringPath(directoryFD, path, @"readlinkat")) { errno = ENOENT; return -1; }
    return %orig;
}
%hookf(char *, realpath, const char *path, char *resolvedPath) {
    if (ShouldHideCStringPath(AT_FDCWD, path, @"realpath")) { errno = ENOENT; return NULL; }
    return %orig;
}
%hookf(int, faccessat, int directoryFD, const char *path, int mode, int flags) {
    if (ShouldHideCStringPath(directoryFD, path, @"faccessat")) { errno = ENOENT; return -1; }
    return %orig;
}
%hookf(int, fstatat, int directoryFD, const char *path, struct stat *buffer, int flags) {
    if (ShouldHideCStringPath(directoryFD, path, @"fstatat")) { errno = ENOENT; return -1; }
    return %orig;
}
%hookf(int, statfs, const char *path, struct statfs *buffer) {
    if (ShouldHideCStringPath(AT_FDCWD, path, @"statfs")) { errno = ENOENT; return -1; }
    return %orig;
}
%hookf(int, fstatfs, int fileDescriptor, struct statfs *buffer) {
    if (gWriting) return %orig;
    gWriting = YES;
    char path[PATH_MAX] = {0};
    NSString *value = fcntl(fileDescriptor, F_GETPATH, path) == 0 ? StringFromPath(path) : @"";
    BOOL hit = MatchPath(value);
    gWriting = NO;
    if (hit) Record(@"fstatfs", value, gEnabled ? @"simulated-not-found" : @"detected");
    if (gEnabled && hit) { errno = ENOENT; return -1; }
    return %orig;
}
%hookf(int, getattrlist, const char *path, struct attrlist *attributes, void *attributeBuffer, size_t bufferSize, unsigned long options) {
    if (ShouldHideCStringPath(AT_FDCWD, path, @"getattrlist")) { errno = ENOENT; return -1; }
    return %orig;
}
%hookf(struct dirent *, readdir, DIR *directory) {
    if (gWriting) return %orig(directory);
    gWriting = YES;
    NSString *directoryPath = DirectoryPathForStream(directory);
    gWriting = NO;
    struct dirent *entry = %orig(directory);
    while (entry) {
        if (gWriting) return entry;
        gWriting = YES;
        NSString *name = StringFromPath(entry->d_name);
        NSString *fullPath = [directoryPath stringByAppendingPathComponent:name];
        BOOL hit = MatchPath(fullPath);
        gWriting = NO;
        if (hit) Record(@"readdir", fullPath, gEnabled ? @"simulated-not-found" : @"detected");
        if (gEnabled && hit) {
            entry = %orig(directory);
            continue;
        }
        return entry;
    }
    return NULL;
}
%hookf(DIR *, opendir, const char *path) {
    if (ShouldHideCStringPath(AT_FDCWD, path, @"opendir")) { errno = ENOENT; return NULL; }
    return %orig;
}
%hookf(const char *, getenv, const char *name) {
    const char *value = %orig;
    if (gWriting) return value;
    gWriting = YES;
    NSString *key = StringFromPath(name);
    BOOL hit = MatchEnvironmentKey(key);
    gWriting = NO;
    if (hit) Record(@"getenv", key, gEnabled ? @"simulated-unset" : @"detected");
    if (gEnabled && hit) return NULL;
    return value;
}
%hookf(uint32_t, _dyld_image_count) {
    uint32_t count = %orig;
    if (count != gLastImageCount) {
        gLastImageCount = count;
        Record(@"dyld_image_count", [NSString stringWithFormat:@"%u", count], @"observed");
    }
    return count;
}
%hookf(const char *, _dyld_get_image_name, uint32_t index) {
    const char *raw = %orig;
    if (gWriting) return raw;
    gWriting = YES;
    NSString *path = StringFromPath(raw);
    BOOL hit = MatchPath(path);
    gWriting = NO;
    if (hit) Record(@"dyld_image", path, gEnabled ? @"simulated-hidden" : @"detected");
    if (gEnabled && hit) return "";
    return raw;
}
%hookf(int, sysctl, int *name, u_int nameCount, void *oldp, size_t *oldlenp, void *newp, size_t newlen) {
    if (gWriting) return %orig;
    int result = %orig;
    BOOL processQuery = name && nameCount >= 3 && name[0] == CTL_KERN && name[1] == KERN_PROC;
    if (!processQuery) return result;

    gWriting = YES;
    NSString *mib = [NSString stringWithFormat:@"%d.%d.%d", name[0], name[1], name[2]];
    if (result != 0 || !oldp || !oldlenp || *oldlenp < sizeof(struct kinfo_proc)) {
        gWriting = NO;
        Record(@"sysctl", mib, @"observed-size-query");
        return result;
    }

    struct kinfo_proc *items = (struct kinfo_proc *)oldp;
    size_t count = *oldlenp / sizeof(struct kinfo_proc);
    size_t outputCount = 0;
    size_t hiddenCount = 0;
    NSMutableArray<NSString *> *hiddenNames = [NSMutableArray array];
    for (size_t i = 0; i < count; i++) {
        BOOL hit = IsSuspiciousProcess(items[i].kp_proc.p_comm);
        if (hit) {
            NSString *process = StringFromPath(items[i].kp_proc.p_comm);
            [hiddenNames addObject:process];
            if (gEnabled) {
                hiddenCount++;
                continue;
            }
        }
        if (gEnabled && outputCount != i) items[outputCount] = items[i];
        outputCount++;
    }
    if (gEnabled) {
        *oldlenp = outputCount * sizeof(struct kinfo_proc);
    }
    NSString *summary = [NSString stringWithFormat:@"subtype=%d %@=%zu", name[2],
        gEnabled ? @"hidden" : @"entries", gEnabled ? hiddenCount : count];
    BOOL enabled = gEnabled;
    gWriting = NO;
    for (NSString *process in hiddenNames)
        Record(@"sysctl", process, enabled ? @"simulated-hidden-process" : @"detected");
    Record(@"sysctl", summary, enabled ? @"simulated-process-list" : @"observed-process-list");
    return result;
}

%ctor {
    @autoreleasepool {
        if (![[[NSBundle mainBundle] bundleIdentifier] isEqualToString:kTarget]) return;
        // Detect before installing our dyld hooks so the manager can keep its
        // substrate runtime visible throughout its own initialization.
        gManagerLoaded = IsProfileManagerLoaded();
        // Let all injected tweak constructors finish before JBT starts altering
        // process-wide API results. This gives the profile manager the first
        // chance to load its profile and register its parameter hooks.
        dispatch_async(dispatch_get_main_queue(), ^{
            @autoreleasepool {
                int serverMode = ReadEnabledFromReportDaemon();
                if (serverMode >= 0) {
                    gEnabled = serverMode == 1;
                } else {
                    NSDictionary *config = [NSDictionary dictionaryWithContentsOfFile:kConfig];
                    gEnabled = [config[@"enabled"] boolValue];
                }
                %init(JBTObjC);
                %init;
                Record(@"module", @"JailbreakTestTweak", gManagerLoaded ? @"profile-manager-coexist-hooks-active" : (gEnabled ? @"test-hooks-enabled" : @"observe-only"));
                if (gManagerLoaded) NSLog(@"[JBT] Profile manager detected; JBT hooks initialized after manager constructors.");
            }
        });
    }
}

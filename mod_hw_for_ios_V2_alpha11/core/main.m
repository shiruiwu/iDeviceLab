#import <Foundation/Foundation.h>
#import <sys/socket.h>
#import <sys/un.h>
#import <netinet/in.h>
#import <arpa/inet.h>
#import <unistd.h>
#import <signal.h>
#import <errno.h>
#import <string.h>
#import <sys/sysctl.h>
#import <sys/time.h>
#import <sys/stat.h>
#import <pwd.h>
#import <stdlib.h>
#import <limits.h>

// Alpha11 companion Core: read-only local diagnostics, bound to loopback.
static const int kPort = 18081;

// Do not follow symlinks when enumerating privileged backup storage.
// Require exact ownership and mode, not merely a subset of permission bits.
static BOOL HasSecureBackupMetadata(NSString *path, BOOL directory, gid_t mobileGID) {
    struct stat st;
    if (lstat(path.fileSystemRepresentation, &st) != 0) return NO;
    if (directory ? !S_ISDIR(st.st_mode) : !S_ISREG(st.st_mode)) return NO;
    mode_t expectedMode = directory ? 0750 : 0640;
    return st.st_uid == 0 && st.st_gid == mobileGID &&
           (st.st_mode & 07777) == expectedMode;
}

static NSString *SysctlString(const char *key) {
    size_t size = 0;
    if (sysctlbyname(key, NULL, &size, NULL, 0) != 0 || size == 0) return @"Unknown";
    char *value = calloc(1, size);
    if (!value) return @"Unknown";
    NSString *result = @"Unknown";
    if (sysctlbyname(key, value, &size, NULL, 0) == 0)
        result = [NSString stringWithUTF8String:value] ?: @"Unknown";
    free(value);
    return result;
}

static NSDictionary *SystemSummary(void) {
    NSFileManager *fm = NSFileManager.defaultManager;
    NSDictionary *attributes = [fm attributesOfFileSystemForPath:@"/var" error:nil] ?: @{};
    unsigned long long total = [attributes[NSFileSystemSize] unsignedLongLongValue];
    unsigned long long free = [attributes[NSFileSystemFreeSize] unsignedLongLongValue];
    NSOperatingSystemVersion os = NSProcessInfo.processInfo.operatingSystemVersion;
    NSString *osVersion = [NSString stringWithFormat:@"%ld.%ld.%ld", (long)os.majorVersion, (long)os.minorVersion, (long)os.patchVersion];
    return @{
        @"ok": @YES,
        @"productType": SysctlString("hw.machine"),
        @"architecture": @"arm64",
        @"osVersion": osVersion,
        @"hostname": NSProcessInfo.processInfo.hostName ?: @"",
        @"diskTotalBytes": @(total),
        @"diskFreeBytes": @(free),
        @"uptimeSeconds": @(NSProcessInfo.processInfo.systemUptime)
    };
}

static NSArray *InstalledApplications(void) {
    NSString *root = @"/var/containers/Bundle/Application";
    NSArray *containers = [NSFileManager.defaultManager contentsOfDirectoryAtPath:root error:nil] ?: @[];
    NSMutableArray *apps = [NSMutableArray array];
    for (NSString *container in containers) {
        if ([container hasPrefix:@"."]) continue;
        NSString *containerPath = [root stringByAppendingPathComponent:container];
        NSArray *children = [NSFileManager.defaultManager contentsOfDirectoryAtPath:containerPath error:nil] ?: @[];
        for (NSString *child in children) {
            if (![child.pathExtension.lowercaseString isEqualToString:@"app"]) continue;
            NSString *appPath = [containerPath stringByAppendingPathComponent:child];
            NSString *plistPath = [appPath stringByAppendingPathComponent:@"Info.plist"];
            NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:plistPath];
            NSString *bundleID = info[@"CFBundleIdentifier"];
            if (![bundleID isKindOfClass:NSString.class] || bundleID.length == 0) continue;
            NSString *name = info[@"CFBundleDisplayName"] ?: info[@"CFBundleName"] ?: child.stringByDeletingPathExtension;
            NSString *version = info[@"CFBundleShortVersionString"] ?: @"";
            [apps addObject:@{@"name":name, @"bundleIdentifier":bundleID, @"version":version}];
        }
    }
    [apps sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [a[@"name"] localizedCaseInsensitiveCompare:b[@"name"]];
    }];
    return apps;
}


static NSArray *InstalledMaintenanceTools(void) {
    NSArray<NSString *> *names = @[
        @"mod-hw-diagnose",
        @"mod-hw-config-backup",
        @"mod-hw-config-restore",
        @"mod-hw-app-backup",
        @"mod-hw-app-backup-verify",
        @"mod-hw-app-restore",
        @"mod-hw-app-clean",
        @"mod-hw-maintenance",
        @"mod-hw-maintenance-helper",
        @"mod-hw-manager-pair",
        @"mod-hw-keychain-diagnose",
        @"mod-hw-selftest",
        @"mod-hw-acceptance-iphone12"
    ];
    NSMutableArray *tools = [NSMutableArray arrayWithCapacity:names.count];
    for (NSString *name in names) {
        NSString *path = [@"/var/jb/usr/bin" stringByAppendingPathComponent:name];
        BOOL installed = access(path.fileSystemRepresentation, X_OK) == 0;
        [tools addObject:@{@"name": name, @"path": path, @"installed": @(installed)}];
    }
    return tools;
}

static NSArray *InstalledProfiles(void) {
    NSString *root = @"/var/mobile/Library/Preferences/com.modhw.ios.profiles";
    NSArray *files = [NSFileManager.defaultManager contentsOfDirectoryAtPath:root error:nil] ?: @[];
    NSMutableArray *profiles = [NSMutableArray array];
    for (NSString *file in files) {
        if (![file.pathExtension.lowercaseString isEqualToString:@"plist"]) continue;
        NSString *bundleID = file.stringByDeletingPathExtension;
        if (bundleID.length == 0 || [bundleID containsString:@"/"] || [bundleID containsString:@".."]) continue;
        NSString *path = [root stringByAppendingPathComponent:file];
        NSDictionary *attributes = [NSFileManager.defaultManager attributesOfItemAtPath:path error:nil];
        if (![attributes[NSFileType] isEqualToString:NSFileTypeRegular]) continue;
        NSData *data = [NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:nil];
        id object = data ? [NSPropertyListSerialization propertyListWithData:data options:NSPropertyListImmutable format:nil error:nil] : nil;
        BOOL valid = [object isKindOfClass:NSDictionary.class];
        [profiles addObject:@{@"bundleIdentifier": bundleID, @"valid": @(valid), @"path": path}];
    }
    [profiles sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [a[@"bundleIdentifier"] localizedCaseInsensitiveCompare:b[@"bundleIdentifier"]];
    }];
    return profiles;
}


static NSArray *AvailableBackups(void) {
    NSString *root = @"/var/mobile/Library/Application Support/mod_hw_for_ios/app-container-backups";
    struct passwd *mobileAccount = getpwnam("mobile");
    if (!mobileAccount || !HasSecureBackupMetadata(root, YES, mobileAccount->pw_gid)) return @[];
    gid_t mobileGID = mobileAccount->pw_gid;
    NSArray *files = [NSFileManager.defaultManager contentsOfDirectoryAtPath:root error:nil] ?: @[];
    NSMutableArray *backups = [NSMutableArray array];
    for (NSString *file in files) {
        if (![file hasSuffix:@".tar.gz"] || [file containsString:@"/"] || [file containsString:@".."]) continue;
        NSString *archive = [root stringByAppendingPathComponent:file];
        if (!HasSecureBackupMetadata(archive, NO, mobileGID)) continue;
        NSDictionary *attrs = [NSFileManager.defaultManager attributesOfItemAtPath:archive error:nil];
        NSString *manifestPath = [archive stringByReplacingOccurrencesOfString:@".tar.gz" withString:@".txt"];
        if (!HasSecureBackupMetadata(manifestPath, NO, mobileGID)) continue;
        NSString *manifest = [NSString stringWithContentsOfFile:manifestPath encoding:NSUTF8StringEncoding error:nil];
        NSMutableDictionary *fields = [NSMutableDictionary dictionary];
        for (NSString *line in [manifest componentsSeparatedByCharactersInSet:NSCharacterSet.newlineCharacterSet]) {
            NSRange separator = [line rangeOfString:@"="];
            if (separator.location == NSNotFound) continue;
            NSString *key = [line substringToIndex:separator.location];
            NSString *value = [line substringFromIndex:separator.location + 1];
            if ([@[@"bundle_id", @"container_id", @"created_at", @"archive", @"sha256", @"scope"] containsObject:key]) fields[key] = value;
        }
        NSString *hash = fields[@"sha256"];
        NSString *bundleID = fields[@"bundle_id"];
        NSString *containerID = fields[@"container_id"];
        NSCharacterSet *nonHex = [[NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdef"] invertedSet];
        NSCharacterSet *invalidIdentity = [[NSCharacterSet characterSetWithCharactersInString:@"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-"] invertedSet];
        BOOL validBundle = [bundleID isKindOfClass:NSString.class] && bundleID.length > 0 &&
            ![bundleID hasPrefix:@"."] && ![bundleID hasSuffix:@"."] &&
            ![bundleID containsString:@".."] && [bundleID rangeOfCharacterFromSet:invalidIdentity].location == NSNotFound;
        BOOL validContainer = [containerID isKindOfClass:NSString.class] && containerID.length > 0 &&
            ![containerID hasPrefix:@"."] && ![containerID hasSuffix:@"."] &&
            ![containerID containsString:@".."] && [containerID rangeOfCharacterFromSet:invalidIdentity].location == NSNotFound;
        BOOL validHash = [hash isKindOfClass:NSString.class] && hash.length == 64 &&
            [hash rangeOfCharacterFromSet:nonHex].location == NSNotFound;
        if (![fields[@"archive"] isEqualToString:file] || !validBundle || !validContainer ||
            !validHash || [attrs[NSFileSize] unsignedLongLongValue] == 0) continue;
        [backups addObject:@{
            @"archive": file,
            @"bundleIdentifier": fields[@"bundle_id"],
            @"containerIdentifier": fields[@"container_id"] ?: @"",
            @"createdAt": fields[@"created_at"] ?: @"",
            @"sha256": hash,
            @"sizeBytes": attrs[NSFileSize] ?: @0
        }];
    }
    [backups sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        return [b[@"createdAt"] compare:a[@"createdAt"]];
    }];
    return backups;
}

static NSString *gManagerBridgeTokenFailureReason = @"not-checked";

static BOOL ManagerBundleIdentifierForPID(pid_t pid, NSString **bundleIdentifier) {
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
            NSString *executable = [[NSString alloc] initWithBytes:cursor length:length encoding:NSUTF8StringEncoding];
            NSRange marker = [executable rangeOfString:@".app/" options:NSBackwardsSearch];
            if (marker.location != NSNotFound) {
                NSString *appPath = [executable substringToIndex:marker.location + 4];
                NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:[appPath stringByAppendingPathComponent:@"Info.plist"]];
                NSString *identifier = info[@"CFBundleIdentifier"];
                if ([appPath.lastPathComponent isEqualToString:@"ModHWManager.app"] &&
                    ([identifier isEqualToString:@"com.modhw.manager.sandboxed"] ||
                     [identifier isEqualToString:@"com.modhw.manager"])) {
                    if (bundleIdentifier) *bundleIdentifier = identifier;
                    success = YES;
                }
            }
        }
    }
    free(buffer);
    return success;
}

static BOOL ManagerBridgeTokenMatches(NSString *candidate, pid_t managerPID, NSString *managerGroupContainerPath, NSString **matchedBundleIdentifier) {
    gManagerBridgeTokenFailureReason = @"invalid-header";
    if (![candidate isKindOfClass:NSString.class] || candidate.length != 64 || managerPID <= 1 ||
        ![managerGroupContainerPath isKindOfClass:NSString.class] || managerGroupContainerPath.length == 0) return NO;
    NSCharacterSet *invalid = [[NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdefABCDEF"] invertedSet];
    if ([candidate rangeOfCharacterFromSet:invalid].location != NSNotFound) return NO;

    // The Manager and mobile Core share this explicitly entitled
    // App Group. Do not traverse another app's private data container.
    char resolved[PATH_MAX] = {0};
    if (!realpath(managerGroupContainerPath.fileSystemRepresentation, resolved)) {
        gManagerBridgeTokenFailureReason = @"manager-app-group-unreadable";
        return NO;
    }
    NSString *container = [NSString stringWithUTF8String:resolved];
    NSString *root = @"/var/mobile/Containers/Shared/AppGroup";
    char rootBuffer[PATH_MAX] = {0};
    if (!realpath(root.fileSystemRepresentation, rootBuffer)) {
        gManagerBridgeTokenFailureReason = @"app-group-containers-unavailable";
        return NO;
    }
    NSString *rootResolved = [NSString stringWithUTF8String:rootBuffer];
    NSString *prefix = [rootResolved stringByAppendingString:@"/"];
    if (rootResolved.length == 0 || ![container hasPrefix:prefix]) {
        gManagerBridgeTokenFailureReason = @"manager-app-group-path-invalid";
        return NO;
    }

    NSString *identifier = nil;
    if (!ManagerBundleIdentifierForPID(managerPID, &identifier)) {
        gManagerBridgeTokenFailureReason = @"manager-process-identity-invalid";
        return NO;
    }
    struct passwd *mobile = getpwnam("mobile");
    if (!mobile) { gManagerBridgeTokenFailureReason = @"mobile-account-missing"; return NO; }
    struct stat containerStat;
    if (stat(container.fileSystemRepresentation, &containerStat) != 0 ||
        !S_ISDIR(containerStat.st_mode) || containerStat.st_uid != mobile->pw_uid) {
        gManagerBridgeTokenFailureReason = @"manager-app-group-unreadable";
        return NO;
    }

    NSString *metadataPath = [container stringByAppendingPathComponent:@".com.apple.mobile_container_manager.metadata.plist"];
    NSDictionary *metadata = [NSDictionary dictionaryWithContentsOfFile:metadataPath];
    if (![metadata[@"MCMMetadataIdentifier"] isEqualToString:@"group.com.idevelab.manager"]) {
        gManagerBridgeTokenFailureReason = @"manager-app-group-identifier-mismatch";
        return NO;
    }
    NSString *tokenPath = [[container stringByAppendingPathComponent:@"Library/Application Support"] stringByAppendingPathComponent:@"idevelab-manager-bridge.token"];
    struct stat tokenStat;
    if (lstat(tokenPath.fileSystemRepresentation, &tokenStat) != 0) {
        gManagerBridgeTokenFailureReason = @"manager-token-file-not-found";
        return NO;
    }
    if (!S_ISREG(tokenStat.st_mode) || tokenStat.st_uid != mobile->pw_uid ||
        (tokenStat.st_mode & 0777) != 0600 || tokenStat.st_size != 64) {
        gManagerBridgeTokenFailureReason = @"manager-token-file-permissions-or-format-invalid";
        return NO;
    }
    NSData *stored = [NSData dataWithContentsOfFile:tokenPath options:NSDataReadingMappedIfSafe error:nil];
    NSData *supplied = [candidate dataUsingEncoding:NSASCIIStringEncoding];
    if (stored.length != 64 || supplied.length != 64) {
        gManagerBridgeTokenFailureReason = @"manager-token-read-failed";
        return NO;
    }
    const uint8_t *a = stored.bytes, *b = supplied.bytes;
    uint8_t difference = 0;
    for (NSUInteger i = 0; i < 64; i++) difference |= (uint8_t)(a[i] ^ b[i]);
    if (difference != 0) { gManagerBridgeTokenFailureReason = @"manager-token-mismatch"; return NO; }
    gManagerBridgeTokenFailureReason = @"matched";
    if (matchedBundleIdentifier) *matchedBundleIdentifier = identifier;
    return YES;
}
static NSString *HTTPHeaderValue(NSArray<NSString *> *lines, NSString *headerName) {
    for (NSString *line in lines) {
        NSRange separator = [line rangeOfString:@":"];
        if (separator.location == NSNotFound) continue;
        NSString *name = [[line substringToIndex:separator.location] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if ([name caseInsensitiveCompare:headerName] != NSOrderedSame) continue;
        return [[line substringFromIndex:separator.location + 1] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    }
    return nil;
}

static NSDictionary *ForwardMaintenanceRequest(NSDictionary *request) {
    NSData *payload = [NSJSONSerialization dataWithJSONObject:request options:0 error:nil];
    if (!payload || payload.length > 32768) return @{@"ok": @NO, @"error": @"维护请求无效或过大。"};
    NSMutableData *line = [payload mutableCopy];
    const uint8_t newline = '\n';
    [line appendBytes:&newline length:1];

    int fd = socket(AF_UNIX, SOCK_STREAM, 0);
    if (fd < 0) return @{@"ok": @NO, @"error": [NSString stringWithFormat:@"无法创建 Helper 连接：%s", strerror(errno)]};
    struct sockaddr_un address = {0};
    address.sun_family = AF_UNIX;
    strlcpy(address.sun_path, "/var/run/com.idevelab.maintenance.sock", sizeof(address.sun_path));
    if (connect(fd, (struct sockaddr *)&address, sizeof(address)) != 0) {
        int saved = errno; close(fd);
        return @{@"ok": @NO, @"error": [NSString stringWithFormat:@"Root Helper 尚未启动或不可访问：%s", strerror(saved)]};
    }
    struct timeval timeout = {.tv_sec = 300, .tv_usec = 0};
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof(timeout));
    const uint8_t *bytes = line.bytes;
    size_t offset = 0;
    while (offset < line.length) {
        ssize_t sent = send(fd, bytes + offset, line.length - offset, 0);
        if (sent < 0 && errno == EINTR) continue;
        if (sent <= 0) { int saved = errno; close(fd); return @{@"ok": @NO, @"error": [NSString stringWithFormat:@"发送到 Root Helper 失败：%s", strerror(saved)]}; }
        offset += (size_t)sent;
    }
    NSMutableData *response = [NSMutableData data];
    uint8_t buffer[4096];
    BOOL complete = NO;
    while (response.length < 131072 && !complete) {
        ssize_t count = recv(fd, buffer, sizeof(buffer), 0);
        if (count < 0 && errno == EINTR) continue;
        if (count <= 0) break;
        uint8_t *newlinePtr = memchr(buffer, '\n', (size_t)count);
        size_t appendCount = newlinePtr ? (size_t)(newlinePtr - buffer) : (size_t)count;
        [response appendBytes:buffer length:appendCount];
        complete = newlinePtr != NULL;
    }
    close(fd);
    id object = complete ? [NSJSONSerialization JSONObjectWithData:response options:NSJSONReadingFragmentsAllowed error:nil] : nil;
    if (![object isKindOfClass:NSDictionary.class]) return @{@"ok": @NO, @"error": @"Root Helper 未返回有效响应。"};
    return object;
}

static NSString *HookReportValue(NSURLComponents *components, NSString *name) {
    for (NSURLQueryItem *item in components.queryItems)
        if ([item.name isEqualToString:name]) return item.value;
    return nil;
}

static NSDictionary *StoreHookRuntimeReport(NSString *target) {
    NSURLComponents *components = [NSURLComponents componentsWithString:[@"http://127.0.0.1" stringByAppendingString:target]];
    NSString *bundleID = HookReportValue(components, @"bundleID");
    NSCharacterSet *invalid = [[NSCharacterSet characterSetWithCharactersInString:@"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-"] invertedSet];
    if (![bundleID isKindOfClass:NSString.class] || bundleID.length == 0 || bundleID.length > 255 ||
        [bundleID hasPrefix:@"."] || [bundleID hasSuffix:@"."] || [bundleID containsString:@".."] ||
        [bundleID rangeOfCharacterFromSet:invalid].location != NSNotFound)
        return @{ @"ok": @NO, @"error": @"Bundle ID 格式无效。" };

    NSString *phase = HookReportValue(components, @"phase");
    NSString *source = HookReportValue(components, @"source");
    NSArray *validPhases = @[@"hooks-initialized", @"no-valid-profile"];
    NSArray *validSources = @[@"per-app", @"global", @"legacy", @"none"];
    if (![validPhases containsObject:phase] || ![validSources containsObject:source])
        return @{ @"ok": @NO, @"error": @"Hook 状态字段无效。" };

    NSMutableDictionary *values = [NSMutableDictionary dictionary];
    for (NSString *key in @[@"loaded", @"mg", @"multiple", @"sysctlByName"]) {
        NSString *value = HookReportValue(components, key);
        if (![value isEqualToString:@"0"] && ![value isEqualToString:@"1"])
            return @{ @"ok": @NO, @"error": @"Hook 布尔状态无效。" };
        values[key] = @([value boolValue]);
    }
    NSString *fieldTestsPending = HookReportValue(components, @"fieldTestsPending");
    if (![fieldTestsPending isEqualToString:@"0"] && ![fieldTestsPending isEqualToString:@"1"])
        return @{ @"ok": @NO, @"error": @"Hook 自检进行状态无效。" };
    values[@"fieldTestsPending"] = @([fieldTestsPending boolValue]);
    NSMutableDictionary *fieldTests = [NSMutableDictionary dictionary];
    NSString *fieldTestText = HookReportValue(components, @"fieldTests") ?: @"";
    NSSet *allowedFieldTests = [NSSet setWithArray:@[
        @"MG.SerialNumber", @"MG.InternationalMobileEquipmentIdentity", @"MG.MobileEquipmentIdentifier",
        @"MG.WifiAddress", @"MG.BluetoothAddress", @"MG.UniqueDeviceID", @"MG.UniqueDeviceIDData",
        @"MG.ProductId", @"MG.UniqueChipId", @"MG.ProductType", @"MG.HWModelStr",
        @"MG.ProductVersion", @"MG.BuildVersion",
        @"MG.WifiAddressData", @"MG.BluetoothAddressData", @"sysctl.hw.machine", @"sysctl.hw.model",
        @"sysctl.MIB.ProductType", @"sysctl.MIB.HWModelStr",
        @"sysctl.MIB.KERN_OSVERSION", @"sysctl.kern.osproductversion", @"sysctl.kern.osversion",
        @"CoreTelephony.PhoneNumber", @"API.IDFA", @"API.IDFV", @"API.UIDevice.batteryLevel",
        @"API.UIDevice.systemVersion", @"API.NSProcessInfo.operatingSystemVersion",
        @"API.NSProcessInfo.physicalMemory", @"sysctl.hw.memsize", @"sysctl.HW_MEMSIZE",
        @"API.CLLocationManager.location", @"API.CLLocation.coordinate",
        @"API.NSLocale.currentLocale", @"API.NSLocale.preferredLanguages",
        @"API.NSTimeZone.defaultTimeZone", @"API.NSTimeZone.systemTimeZone",
        @"API.NSTimeZone.localTimeZone", @"API.SCNetworkReachability.flags"
    ]];
    if (fieldTestText.length > 4096) return @{ @"ok": @NO, @"error": @"Hook 字段自检报告超出长度限制。" };
    if (fieldTestText.length > 0) {
        NSArray<NSString *> *tokens = [fieldTestText componentsSeparatedByString:@","];
        if (tokens.count > 64) return @{ @"ok": @NO, @"error": @"Hook 字段自检项过多。" };
        for (NSString *token in tokens) {
            NSArray<NSString *> *parts = [token componentsSeparatedByString:@":"];
            if (parts.count != 2 || ![allowedFieldTests containsObject:parts[0]] ||
            ![@[@"pass", @"fail", @"unavailable", @"not-configured", @"type-mismatch",
                @"no-answer", @"value-mismatch", @"partial"] containsObject:parts[1]] || fieldTests[parts[0]])
                return @{ @"ok": @NO, @"error": @"Hook 字段自检项无效。" };
            fieldTests[parts[0]] = parts[1];
        }
    }
    NSScanner *pidScanner = [NSScanner scannerWithString:HookReportValue(components, @"pid") ?: @""];
    int pid = 0;
    if (![pidScanner scanInt:&pid] || !pidScanner.isAtEnd || pid <= 1)
        return @{ @"ok": @NO, @"error": @"Hook 进程标识无效。" };
    NSScanner *timeScanner = [NSScanner scannerWithString:HookReportValue(components, @"timestamp") ?: @""];
    double timestamp = 0;
    if (![timeScanner scanDouble:&timestamp] || !timeScanner.isAtEnd || timestamp <= 0)
        return @{ @"ok": @NO, @"error": @"Hook 状态时间无效。" };

    NSString *keychainToken = HookReportValue(components, @"keychain");
    NSString *keychainDetail = HookReportValue(components, @"keychainDetail");
    if (keychainDetail.length > 512)
        return @{ @"ok": @NO, @"error": @"Keychain 清理详情超出长度限制。" };
    NSDictionary *keychainStatus = nil;
    if (keychainToken.length > 0) {
        NSArray<NSString *> *keychainParts = [keychainToken componentsSeparatedByString:@"-"];
        if ((keychainParts.count != 3 && keychainParts.count != 4 && keychainParts.count != 7 && keychainParts.count != 8) || keychainParts[0].length != 32 || keychainParts[1].length != 1 ||
            (![keychainParts[1] isEqualToString:@"0"] && ![keychainParts[1] isEqualToString:@"1"]) ||
            (keychainParts.count == 8 && (![keychainParts[2] isEqualToString:@"0"] && ![keychainParts[2] isEqualToString:@"1"])) ||
            (keychainParts.count != 8 && keychainParts[2].length > 9) ||
            ((keychainParts.count == 4 || keychainParts.count == 7) && keychainParts[3].length > 9) ||
            (keychainParts.count == 8 && (keychainParts[3].length > 9 || keychainParts[4].length > 9)) ||
            ((keychainParts.count == 7 || keychainParts.count == 8) && (![keychainParts[keychainParts.count == 8 ? 5 : 4] isEqualToString:@"0"] &&
                                                                       ![keychainParts[keychainParts.count == 8 ? 5 : 4] isEqualToString:@"1"])) ||
            (keychainParts.count == 7 && (keychainParts[5].length > 9 || keychainParts[6].length > 9)) ||
            (keychainParts.count == 8 && (keychainParts[6].length > 9 || keychainParts[7].length > 9)))
            return @{ @"ok": @NO, @"error": @"Keychain 清理回报格式无效。" };
        NSCharacterSet *invalidRequestID = [[NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdefABCDEF"] invertedSet];
        NSCharacterSet *invalidCount = [NSCharacterSet.decimalDigitCharacterSet invertedSet];
        if ([keychainParts[0] rangeOfCharacterFromSet:invalidRequestID].location != NSNotFound ||
            (keychainParts.count != 8 && [keychainParts[2] rangeOfCharacterFromSet:invalidCount].location != NSNotFound) ||
            ((keychainParts.count == 4 || keychainParts.count == 7) && [keychainParts[3] rangeOfCharacterFromSet:invalidCount].location != NSNotFound) ||
            (keychainParts.count == 7 && ([keychainParts[5] rangeOfCharacterFromSet:invalidCount].location != NSNotFound ||
                                           [keychainParts[6] rangeOfCharacterFromSet:invalidCount].location != NSNotFound)) ||
            (keychainParts.count == 8 && ([keychainParts[3] rangeOfCharacterFromSet:invalidCount].location != NSNotFound ||
                                           [keychainParts[4] rangeOfCharacterFromSet:invalidCount].location != NSNotFound ||
                                           [keychainParts[6] rangeOfCharacterFromSet:invalidCount].location != NSNotFound ||
                                           [keychainParts[7] rangeOfCharacterFromSet:invalidCount].location != NSNotFound)))
            return @{ @"ok": @NO, @"error": @"Keychain 清理任务编号无效。" };
        unsigned long long matchedItemCount = strtoull(keychainParts[keychainParts.count == 8 ? 3 : 2].UTF8String, NULL, 10);
        NSMutableDictionary *mutableKeychainStatus = [@{
            @"bundleIdentifier": bundleID,
            @"requestID": keychainParts[0],
            @"state": @"completed",
            @"success": @([keychainParts[1] isEqualToString:@"1"]),
            @"matchedItemCount": @(matchedItemCount),
            @"completedAt": [NSDate dateWithTimeIntervalSince1970:timestamp]
        } mutableCopy];
        if (keychainParts.count == 8) {
            mutableKeychainStatus[@"keychainCleanupSuccess"] = @([keychainParts[2] isEqualToString:@"1"]);
            mutableKeychainStatus[@"matchedItemCount"] = @(matchedItemCount);
            mutableKeychainStatus[@"remainingItemCount"] = @(strtoull(keychainParts[4].UTF8String, NULL, 10));
            mutableKeychainStatus[@"appGroupCleanupSuccess"] = @([keychainParts[5] isEqualToString:@"1"]);
            mutableKeychainStatus[@"appGroupContainerCount"] = @(strtoull(keychainParts[6].UTF8String, NULL, 10));
            mutableKeychainStatus[@"appGroupRemainingCount"] = @(strtoull(keychainParts[7].UTF8String, NULL, 10));
        } else if (keychainParts.count == 4) {
            mutableKeychainStatus[@"matchedItemCount"] = @(matchedItemCount);
            mutableKeychainStatus[@"remainingItemCount"] = @(strtoull(keychainParts[3].UTF8String, NULL, 10));
        } else if (keychainParts.count == 7) {
            mutableKeychainStatus[@"matchedItemCount"] = @(matchedItemCount);
            mutableKeychainStatus[@"remainingItemCount"] = @(strtoull(keychainParts[3].UTF8String, NULL, 10));
            mutableKeychainStatus[@"appGroupCleanupSuccess"] = @([keychainParts[4] isEqualToString:@"1"]);
            mutableKeychainStatus[@"appGroupContainerCount"] = @(strtoull(keychainParts[5].UTF8String, NULL, 10));
            mutableKeychainStatus[@"appGroupRemainingCount"] = @(strtoull(keychainParts[6].UTF8String, NULL, 10));
        } else {
            mutableKeychainStatus[@"matchedItemCount"] = @(matchedItemCount);
        }
        if (keychainDetail.length > 0)
            mutableKeychainStatus[@"failureReason"] = keychainDetail;
        keychainStatus = mutableKeychainStatus;
    }

    struct passwd *mobile = getpwnam("mobile");
    if (!mobile) return @{ @"ok": @NO, @"error": @"无法定位 mobile 用户。" };
    NSString *directory = @"/var/mobile/Library/Preferences/com.modhw.ios.hook-status";
    NSError *directoryError = nil;
    [NSFileManager.defaultManager createDirectoryAtPath:directory withIntermediateDirectories:YES
                                             attributes:@{NSFilePosixPermissions: @0700} error:&directoryError];
    struct stat directoryStat;
    if (lstat(directory.fileSystemRepresentation, &directoryStat) != 0 || !S_ISDIR(directoryStat.st_mode) ||
        directoryStat.st_uid != mobile->pw_uid || chmod(directory.fileSystemRepresentation, 0700) != 0)
        return @{ @"ok": @NO, @"error": @"Hook 状态目录权限检查失败。" };
    NSString *path = [[directory stringByAppendingPathComponent:bundleID] stringByAppendingPathExtension:@"plist"];
    NSString *keychainPath = [[directory stringByAppendingPathComponent:bundleID] stringByAppendingPathExtension:@"keychain.plist"];
    struct stat existing;
    if (lstat(path.fileSystemRepresentation, &existing) == 0 &&
        (!S_ISREG(existing.st_mode) || existing.st_uid != mobile->pw_uid))
        return @{ @"ok": @NO, @"error": @"现有 Hook 状态文件类型或所有者不安全。" };
    struct stat keychainExisting;
    if (keychainStatus && lstat(keychainPath.fileSystemRepresentation, &keychainExisting) == 0 &&
        (!S_ISREG(keychainExisting.st_mode) || keychainExisting.st_uid != mobile->pw_uid))
        return @{ @"ok": @NO, @"error": @"现有 Keychain 状态文件类型或所有者不安全。" };
    if (keychainStatus) {
        // A Hook can report a completion from an earlier launch (including a
        // legacy result). Accept it only when it matches the pending request
        // written by the most recent explicit cleanup action.
        NSDictionary *pending = [NSDictionary dictionaryWithContentsOfFile:keychainPath];
        if (![pending isKindOfClass:NSDictionary.class] ||
            ![pending[@"state"] isEqualToString:@"pending"] ||
            ![pending[@"requestID"] isEqualToString:keychainStatus[@"requestID"]]) {
            keychainStatus = nil;
        }
    }

    NSDictionary *status = @{
        @"bundleIdentifier": bundleID,
        @"configSource": source,
        @"configLoaded": values[@"loaded"],
        @"phase": phase,
        @"mgCopyAnswerInstalled": values[@"mg"],
        @"mgCopyMultipleAnswersInstalled": values[@"multiple"],
        @"sysctlByNameInstalled": values[@"sysctlByName"],
        @"fieldTestsPending": values[@"fieldTestsPending"],
        @"fieldTests": fieldTests,
        @"processID": @(pid),
        @"timestamp": [NSDate dateWithTimeIntervalSince1970:timestamp]
    };
    if (keychainStatus && ![keychainStatus writeToFile:keychainPath atomically:YES])
        return @{ @"ok": @NO, @"error": @"Keychain 清理结果写入共享状态失败。" };
    if (keychainStatus && chmod(keychainPath.fileSystemRepresentation, 0600) != 0)
        return @{ @"ok": @NO, @"error": @"Keychain 清理结果权限设置失败。" };
    if (![status writeToFile:path atomically:YES] || chmod(path.fileSystemRepresentation, 0600) != 0)
        return @{ @"ok": @NO, @"error": @"Hook 状态写入失败。" };
    return @{ @"ok": @YES, @"action": @"hook-report", @"bundleIdentifier": bundleID };
}

static NSDictionary *ReadSafeModelProfile(NSString *path, BOOL requireRootOwnership, gid_t mobileGID) {
    struct stat metadata;
    if (lstat(path.fileSystemRepresentation, &metadata) != 0 || !S_ISREG(metadata.st_mode) ||
        (metadata.st_mode & 0777) != 0640 || metadata.st_gid != mobileGID ||
        (requireRootOwnership ? metadata.st_uid != 0 : (metadata.st_uid != 0 && metadata.st_uid != getuid()))) return nil;
    NSDictionary *profile = [NSDictionary dictionaryWithContentsOfFile:path];
    if (![profile isKindOfClass:NSDictionary.class]) return nil;
    NSString *productType = profile[@"ProductType"];
    NSString *modelString = profile[@"HWModelStr"];
    NSCharacterSet *invalidProduct = [[NSCharacterSet characterSetWithCharactersInString:@"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789,."] invertedSet];
    NSCharacterSet *invalidModel = [[NSCharacterSet characterSetWithCharactersInString:@"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789"] invertedSet];
    if (![productType isKindOfClass:NSString.class] || productType.length == 0 || productType.length > 32 ||
        [productType rangeOfCharacterFromSet:invalidProduct].location != NSNotFound ||
        ![modelString isKindOfClass:NSString.class] || modelString.length == 0 || modelString.length > 32 ||
        [modelString rangeOfCharacterFromSet:invalidModel].location != NSNotFound) return nil;
    // This Core path is also the compatibility fallback when the authenticated
    // helper socket is unavailable. Return the complete Bundle-ID-scoped profile
    // so battery, memory and location values are not silently lost.
    NSSet *allowedKeys = [NSSet setWithArray:@[
        @"SerialNumber", @"InternationalMobileEquipmentIdentity", @"MobileEquipmentIdentifier",
        @"WifiAddress", @"BluetoothAddress", @"UniqueDeviceID", @"ProductId", @"UniqueChipId",
        @"ProductType", @"HWModelStr", @"ProductVersion", @"BuildVersion", @"IDFA", @"IDFV", @"PhoneNumber",
        @"UniqueDeviceIDData", @"WifiAddressData", @"BluetoothAddressData",
        @"BatteryPercent", @"MemoryGB", @"Latitude", @"Longitude",
        @"Language", @"Region", @"TimeZone", @"Network"
    ]];
    NSMutableDictionary *safeProfile = [NSMutableDictionary dictionary];
    for (NSString *key in allowedKeys) {
        id value = profile[key];
        if (value) safeProfile[key] = value;
    }
    return safeProfile;
}

static NSDictionary *HookModelConfiguration(NSString *target) {
    NSURLComponents *components = [NSURLComponents componentsWithString:[@"http://127.0.0.1" stringByAppendingString:target]];
    NSString *bundleID = HookReportValue(components, @"bundleID");
    NSCharacterSet *invalid = [[NSCharacterSet characterSetWithCharactersInString:@"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-"] invertedSet];
    if (![bundleID isKindOfClass:NSString.class] || bundleID.length < 3 || bundleID.length > 255 ||
        [bundleID hasPrefix:@"."] || [bundleID hasSuffix:@"."] || [bundleID containsString:@".."] ||
        ![bundleID containsString:@"."] || [bundleID rangeOfCharacterFromSet:invalid].location != NSNotFound)
        return @{ @"ok": @NO, @"error": @"Bundle ID 格式无效。" };

    struct passwd *mobile = getpwnam("mobile");
    if (!mobile) return @{ @"ok": @NO, @"error": @"无法定位 mobile 用户。" };
    NSString *root = @"/var/mobile/Library/Preferences/com.modhw.ios.profiles";
    NSString *profilePath = [[root stringByAppendingPathComponent:bundleID] stringByAppendingPathExtension:@"plist"];
    struct stat directoryStat;
    if (lstat(root.fileSystemRepresentation, &directoryStat) == 0 && S_ISDIR(directoryStat.st_mode) &&
        directoryStat.st_uid == 0 && directoryStat.st_gid == mobile->pw_gid &&
        (directoryStat.st_mode & 0777) == 0750) {
        NSDictionary *profile = ReadSafeModelProfile(profilePath, YES, mobile->pw_gid);
        if (profile) return @{ @"ok": @YES, @"source": @"per-app", @"profile": profile };
    }

    NSDictionary *global = ReadSafeModelProfile(@"/var/mobile/Library/Preferences/com.modhw.ios.devices.plist", YES, mobile->pw_gid);
    if (global) return @{ @"ok": @YES, @"source": @"global", @"profile": global };
    NSDictionary *legacy = ReadSafeModelProfile(@"/tmp/devices.plist", NO, mobile->pw_gid);
    if (legacy) return @{ @"ok": @YES, @"source": @"legacy", @"profile": legacy };
    return @{ @"ok": @NO, @"error": @"没有找到该 App 的有效机型配置。" };
}

static NSDictionary *ProcessRequest(NSString *method, NSString *target, NSString *bridgeToken) {
    NSString *path = [[target componentsSeparatedByString:@"?"] firstObject] ?: @"/";
    if ([path isEqualToString:@"/maintenance"] && [method isEqualToString:@"GET"]) {
        NSURLComponents *components = [NSURLComponents componentsWithString:[@"http://127.0.0.1" stringByAppendingString:target]];
        NSString *json = nil;
        for (NSURLQueryItem *item in components.queryItems) if ([item.name isEqualToString:@"request"]) { json = item.value; break; }
        NSData *data = [json dataUsingEncoding:NSUTF8StringEncoding];
        id object = data ? [NSJSONSerialization JSONObjectWithData:data options:NSJSONReadingFragmentsAllowed error:nil] : nil;
        if (![object isKindOfClass:NSDictionary.class]) return @{@"ok": @NO, @"error": @"维护请求格式无效。"};
        NSDictionary *request = object;
        NSNumber *pid = request[@"managerPID"];
        if (![pid isKindOfClass:NSNumber.class] || pid.longLongValue <= 1 || pid.longLongValue > INT_MAX)
            return @{@"ok": @NO, @"error": @"缺少有效的 Manager 进程标识。"};
        NSString *authenticatedBundleIdentifier = nil;
        NSString *managerGroupContainer = request[@"managerGroupContainer"];
        if (!ManagerBridgeTokenMatches(bridgeToken, (pid_t)pid.intValue, managerGroupContainer, &authenticatedBundleIdentifier)) {
            return @{@"ok": @NO, @"error": [NSString stringWithFormat:@"Manager 共享通信凭据验证失败（%@），拒绝维护请求。", gManagerBridgeTokenFailureReason]};
        }
        NSString *liveBundleIdentifier = nil;
        if (!ManagerBundleIdentifierForPID((pid_t)pid.intValue, &liveBundleIdentifier) ||
            ![liveBundleIdentifier isEqualToString:authenticatedBundleIdentifier]) {
            return @{@"ok": @NO, @"error": @"通信凭据与当前 Manager 进程不匹配，已拒绝权限请求。"};
        }
        return ForwardMaintenanceRequest(request);
    }
    if ([path isEqualToString:@"/hook-report"] && [method isEqualToString:@"GET"])
        return StoreHookRuntimeReport(target);
    if ([path isEqualToString:@"/hook-model"] && [method isEqualToString:@"GET"])
        return HookModelConfiguration(target);
    if (![method isEqualToString:@"GET"]) {
        return @{@"ok": @NO, @"error": @"method not allowed"};
    }
    if ([path isEqualToString:@"/status"]) {
        return @{@"ok": @YES, @"service": @"iDeviceLab Rootless Core", @"version": @"0.3.22-alpha11", @"port": @(kPort), @"mode": @"sandboxed-app-group-bridge"};
    }
    if ([path isEqualToString:@"/system"]) return SystemSummary();
    if ([path isEqualToString:@"/apps"]) return @{@"ok": @YES, @"apps": InstalledApplications()};
    if ([path isEqualToString:@"/tools"]) return @{@"ok": @YES, @"tools": InstalledMaintenanceTools()};
    if ([path isEqualToString:@"/profiles"]) return @{@"ok": @YES, @"profiles": InstalledProfiles(), @"directory": @"/var/mobile/Library/Preferences/com.modhw.ios.profiles"};
    if ([path isEqualToString:@"/backups"]) return @{@"ok": @YES, @"backups": AvailableBackups()};
    return @{@"ok": @NO, @"error": @"not found"};
}

static void Reply(int fd, NSDictionary *payload, int status) {
    NSData *body = [NSJSONSerialization dataWithJSONObject:payload options:0 error:nil] ?: [@"{}" dataUsingEncoding:NSUTF8StringEncoding];
    NSString *reason = status == 200 ? @"OK" : (status == 405 ? @"Method Not Allowed" : @"Not Found");
    NSString *header = [NSString stringWithFormat:@"HTTP/1.1 %d %@\r\nContent-Type: application/json; charset=utf-8\r\nContent-Length: %lu\r\nConnection: close\r\nCache-Control: no-store\r\n\r\n", status, reason, (unsigned long)body.length];
    const char *headerBytes = header.UTF8String;
    size_t headerLength = strlen(headerBytes);
    size_t headerOffset = 0;
    while (headerOffset < headerLength) {
        ssize_t sent = send(fd, headerBytes + headerOffset, headerLength - headerOffset, 0);
        if (sent < 0 && errno == EINTR) continue;
        if (sent <= 0) return;
        headerOffset += (size_t)sent;
    }
    size_t bodyOffset = 0;
    while (bodyOffset < body.length) {
        ssize_t sent = send(fd, (const uint8_t *)body.bytes + bodyOffset, body.length - bodyOffset, 0);
        if (sent < 0 && errno == EINTR) continue;
        if (sent <= 0) return;
        bodyOffset += (size_t)sent;
    }
}

int main(void) {
    @autoreleasepool {
        signal(SIGPIPE, SIG_IGN);
        fprintf(stderr, "[idevelab-core] starting version 0.3.22-alpha11 pid=%d uid=%d\n", getpid(), getuid());
        fflush(stderr);
        int server = socket(AF_INET, SOCK_STREAM, 0);
        if (server < 0) { fprintf(stderr, "[idevelab-core] socket failed errno=%d (%s)\n", errno, strerror(errno)); return 1; }
        int yes = 1;
        setsockopt(server, SOL_SOCKET, SO_REUSEADDR, &yes, sizeof(yes));
        struct sockaddr_in addr = {0};
        addr.sin_len = sizeof(addr);
        addr.sin_family = AF_INET;
        addr.sin_port = htons(kPort);
        addr.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
        if (bind(server, (struct sockaddr *)&addr, sizeof(addr)) < 0) { int saved = errno; fprintf(stderr, "[idevelab-core] bind 127.0.0.1:%d failed errno=%d (%s)\n", kPort, saved, strerror(saved)); close(server); return 2; }
        if (listen(server, 8) < 0) { int saved = errno; fprintf(stderr, "[idevelab-core] listen failed errno=%d (%s)\n", saved, strerror(saved)); close(server); return 3; }
        fprintf(stderr, "[idevelab-core] LISTENING 127.0.0.1:%d\n", kPort);
        fflush(stderr);
        for (;;) {
            int client = accept(server, NULL, NULL);
            if (client < 0) {
                if (errno == EINTR) continue;
                sleep(1);
                continue;
            }
            struct timeval timeout = {.tv_sec = 2, .tv_usec = 0};
            setsockopt(client, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof(timeout));
            char buffer[16385] = {0};
            size_t used = 0;
            BOOL headerComplete = NO;
            while (used < sizeof(buffer) - 1 && !headerComplete) {
                ssize_t count = recv(client, buffer + used, sizeof(buffer) - 1 - used, 0);
                if (count < 0 && errno == EINTR) continue;
                if (count <= 0) break;
                used += (size_t)count;
                buffer[used] = '\0';
                headerComplete = strstr(buffer, "\r\n\r\n") != NULL;
            }
            if (headerComplete && used > 0) {
                @autoreleasepool {
                    NSString *request = [[NSString alloc] initWithBytes:buffer length:used encoding:NSUTF8StringEncoding];
                    NSArray *lines = [request componentsSeparatedByString:@"\r\n"];
                    NSArray *first = lines.firstObject ? [lines.firstObject componentsSeparatedByString:@" "] : @[];
                    if (first.count >= 2) {
                        NSString *method = first[0], *target = first[1];
                        NSString *path = [[target componentsSeparatedByString:@"?"] firstObject] ?: @"";
                        BOOL known = [path isEqualToString:@"/maintenance"] ||
                                     [path isEqualToString:@"/status"] ||
                                     [path isEqualToString:@"/system"] ||
                                     [path isEqualToString:@"/apps"] ||
                                     [path isEqualToString:@"/tools"] ||
                                     [path isEqualToString:@"/profiles"] ||
                                     [path isEqualToString:@"/backups"];
                        known = known || [path isEqualToString:@"/hook-report"];
                        known = known || [path isEqualToString:@"/hook-model"];
                        NSString *bridgeToken = HTTPHeaderValue(lines, @"X-iDeviceLab-Manager-Token");
                        NSDictionary *result = ProcessRequest(method, target, bridgeToken);
                        int status = ![method isEqualToString:@"GET"] ? 405 : (known ? 200 : 404);
                        Reply(client, result, status);
                    } else {
                        Reply(client, @{@"ok": @NO, @"error": @"malformed request"}, 404);
                    }
                }
            }
            close(client);
        }
    }
    return 0;
}

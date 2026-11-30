#import <UIKit/UIKit.h>
#import <sys/sysctl.h>
#import <sys/mount.h>
#import <mach/mach_host.h>
#import <sys/utsname.h>
#import <Foundation/Foundation.h>
#import <pthread.h>
#import <objc/runtime.h>

#define FP_CONFIG_PATH  @"/var/jb/Library/KSSnapshot/fp.json"

static NSDictionary *g_fingerprintCfg = nil;
static NSUUID *g_fakeIDFV = nil;
static NSMutableDictionary *g_apiStats = nil;
static pthread_mutex_t g_diagnosticLock = PTHREAD_MUTEX_INITIALIZER;
static dispatch_queue_t g_diagnosticQueue;
static BOOL g_diagnosticWriteScheduled = NO;
static BOOL g_loadedConfigFile = NO;
static BOOL g_hooksInitialized = NO;
static NSString *g_configStatus = @"not-loaded";
static NSString *g_configError = @"";

static NSString *DiagnosticPath(void)
{
    NSString *cacheDir = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Caches"];
    [[NSFileManager defaultManager] createDirectoryAtPath:cacheDir withIntermediateDirectories:YES attributes:nil error:nil];
    return [cacheDir stringByAppendingPathComponent:@"KSSpoofDiagnostics.json"];
}

static void WriteDiagnosticSnapshot(void)
{
    pthread_mutex_lock(&g_diagnosticLock);
    NSDictionary *snapshot = @{
        @"bundle_id": @"com.kuaishou.nebula",
        @"hooks_initialized": @(g_hooksInitialized),
        @"config_source": g_loadedConfigFile ? @"fp.json" : @"builtin-fallback",
        @"config_status": g_configStatus ?: @"unknown",
        @"config_error": g_configError ?: @"",
        @"config_path": FP_CONFIG_PATH,
        @"api_stats": [g_apiStats copy] ?: @{},
        @"updated_at": @([[NSDate date] timeIntervalSince1970]),
    };
    pthread_mutex_unlock(&g_diagnosticLock);

    NSError *error = nil;
    NSData *data = [NSJSONSerialization dataWithJSONObject:snapshot options:NSJSONWritingPrettyPrinted error:&error];
    if (data && !error) [data writeToFile:DiagnosticPath() options:NSDataWritingAtomic error:nil];
}

static void RecordAPI(NSString *name, BOOL overridden)
{
    if (!name.length) return;
    pthread_mutex_lock(&g_diagnosticLock);
    if (!g_apiStats) g_apiStats = [NSMutableDictionary dictionary];
    NSMutableDictionary *entry = [g_apiStats[name] mutableCopy] ?: [@{@"calls": @0, @"overridden": @0} mutableCopy];
    entry[@"calls"] = @([entry[@"calls"] unsignedIntegerValue] + 1);
    if (overridden) entry[@"overridden"] = @([entry[@"overridden"] unsignedIntegerValue] + 1);
    entry[@"last_call_at"] = @([[NSDate date] timeIntervalSince1970]);
    entry[@"last_call_overridden"] = @(overridden);
    g_apiStats[name] = entry;
    BOOL shouldSchedule = !g_diagnosticWriteScheduled;
    if (shouldSchedule) g_diagnosticWriteScheduled = YES;
    pthread_mutex_unlock(&g_diagnosticLock);

    if (shouldSchedule) {
        if (!g_diagnosticQueue) g_diagnosticQueue = dispatch_queue_create("com.ks.spoof.diagnostics", DISPATCH_QUEUE_SERIAL);
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(NSEC_PER_SEC)), g_diagnosticQueue, ^{
            WriteDiagnosticSnapshot();
            pthread_mutex_lock(&g_diagnosticLock);
            g_diagnosticWriteScheduled = NO;
            pthread_mutex_unlock(&g_diagnosticLock);
        });
    }
}

static void LoadFingerprintConfig(void)
{
    NSError *err = nil;
    NSDictionary *cfg = [NSJSONSerialization JSONObjectWithData:[NSData dataWithContentsOfFile:FP_CONFIG_PATH] options:0 error:&err];
    if (![cfg isKindOfClass:[NSDictionary class]] || err) {
        g_loadedConfigFile = NO;
        g_configStatus = @"fallback";
        g_configError = err.localizedDescription ?: @"fp.json missing or invalid";
        // iPhone12 真实对齐参数
        cfg = @{
            @"machine":@"iPhone13,2",
            @"model":@"iPhone 12",
            @"memSize":@4294967296ULL,
            @"osVersion":@"20D50",
            @"osRelease":@"21.6.0",
            @"cpuType":@16777228,
            @"cpuSubtype":@0,
            @"ncpu":@2,
            @"physCpu":@2,
            @"logCpu":@4,
            @"screenPointW":@390.0,
            @"screenPointH":@844.0,
            @"scale":@3.0,
            @"diskTotal":@127000000000ULL,
            @"diskFree":@60000000000ULL,
            @"systemVerStr":@"16.2",
            @"unameVer":@"Darwin Kernel Version 21.6.0: Wed Jul 27 20:12:55 PDT 2022; root:xnu-8020.140.49~1/RELEASE_ARM64_T8101"
        };
    }
    else {
        g_loadedConfigFile = YES;
        g_configStatus = @"loaded";
        g_configError = @"";
    }
    g_fingerprintCfg = cfg;
}

@interface KSSnapshotHelper : NSObject
+ (void)resetKuaishouEnv;
@end

@implementation KSSnapshotHelper
+ (void)resetKuaishouEnv {
    g_fakeIDFV = [NSUUID UUID];
    LoadFingerprintConfig();
    WriteDiagnosticSnapshot();
}
@end

#pragma mark - UIDevice
%hook UIDevice
- (NSUUID *)identifierForVendor {
    RecordAPI(@"UIDevice.identifierForVendor", YES);
    return g_fakeIDFV;
}
- (NSString *)name {
    RecordAPI(@"UIDevice.name", YES);
    return @"iPhone";
}
- (NSString *)systemVersion {
    RecordAPI(@"UIDevice.systemVersion", YES);
    return g_fingerprintCfg[@"systemVerStr"];
}
- (UIDeviceBatteryState)batteryState {
    RecordAPI(@"UIDevice.batteryState", YES);
    return UIDeviceBatteryStateUnplugged;
}
- (float)batteryLevel {
    RecordAPI(@"UIDevice.batteryLevel", YES);
    return 0.75f;
}
%end

#pragma mark - UIScreen 【修复：使用点尺寸，不再混用像素】
%hook UIScreen
- (CGRect)bounds {
    RecordAPI(@"UIScreen.bounds", YES);
    CGFloat w = [g_fingerprintCfg[@"screenPointW"] doubleValue];
    CGFloat h = [g_fingerprintCfg[@"screenPointH"] doubleValue];
    return CGRectMake(0,0,w,h);
}
- (CGFloat)scale {
    RecordAPI(@"UIScreen.scale", YES);
    return [g_fingerprintCfg[@"scale"] doubleValue];
}
%end

#pragma mark - NSFileManager
%hook NSFileManager
- (NSDictionary *)attributesOfFileSystemForPath:(NSString *)path error:(NSError **)error
{
    RecordAPI(@"NSFileManager.attributesOfFileSystemForPath", YES);
    NSDictionary *origDict = %orig;
    NSMutableDictionary *newDict = [origDict mutableCopy];
    unsigned long long total = [g_fingerprintCfg[@"diskTotal"] unsignedLongLongValue];
    unsigned long long free = [g_fingerprintCfg[@"diskFree"] unsignedLongLongValue];
    newDict[NSFileSystemSize] = @(total);
    newDict[NSFileSystemFreeSize] = @(free);
    return newDict;
}
%end

#pragma mark - statfs
%hookf(int, statfs, const char *path, struct statfs *buf)
{
    int ret = %orig;
    if (ret == 0 && buf) {
        RecordAPI(@"statfs", YES);
        unsigned long long total = [g_fingerprintCfg[@"diskTotal"] unsignedLongLongValue];
        unsigned long long free = [g_fingerprintCfg[@"diskFree"] unsignedLongLongValue];
        buf->f_blocks = total / buf->f_bsize;
        buf->f_bfree  = free / buf->f_bsize;
        buf->f_bavail = free / buf->f_bsize;
    }
    else RecordAPI(@"statfs", NO);
    return ret;
}

#pragma mark - host_info
%hookf(kern_return_t, host_info, host_t host, host_flavor_t flavor, host_info_t info, mach_msg_type_number_t *infoCnt)
{
    kern_return_t ret = %orig;
    if (flavor == HOST_BASIC_INFO && ret == KERN_SUCCESS) {
        RecordAPI(@"host_info.HOST_BASIC_INFO", YES);
        struct host_basic_info *hinfo = (struct host_basic_info *)info;
        hinfo->max_mem = [g_fingerprintCfg[@"memSize"] unsignedLongLongValue];
    }
    else RecordAPI(@"host_info", NO);
    return ret;
}

#pragma mark - sysctlbyname 【修复：长度查询分支、空判断、缓冲区边界】
%hookf(int, sysctlbyname, const char *name, void *oldp, size_t *oldlenp, void *newp, size_t newlen)
{
    if (!name) return EINVAL;
    NSString *apiName = [NSString stringWithFormat:@"sysctlbyname.%s", name];
    // 长度查询分支：只需要返回真实需要的长度，不走伪造逻辑
    if (oldp == NULL && oldlenp != NULL) {
        RecordAPI(apiName, NO);
        return %orig;
    }
    if (!oldp || !oldlenp || *oldlenp == 0) { RecordAPI(apiName, NO); return 0; }

    if (strcmp(name, "hw.machine") == 0) {
        RecordAPI(apiName, YES);
        const char *s = [g_fingerprintCfg[@"machine"] UTF8String];
        size_t slen = strlen(s);
        size_t cpLen = MIN(slen, *oldlenp - 1);
        strncpy((char*)oldp, s, cpLen);
        ((char*)oldp)[cpLen] = '\0';
        *oldlenp = slen + 1;
        return 0;
    }
    if (strcmp(name, "hw.model") == 0) {
        RecordAPI(apiName, YES);
        const char *s = [g_fingerprintCfg[@"model"] UTF8String];
        size_t slen = strlen(s);
        size_t cpLen = MIN(slen, *oldlenp - 1);
        strncpy((char*)oldp, s, cpLen);
        ((char*)oldp)[cpLen] = '\0';
        *oldlenp = slen + 1;
        return 0;
    }
    if (strcmp(name, "hw.memsize") == 0) {
        RecordAPI(apiName, YES);
        uint64_t val = [g_fingerprintCfg[@"memSize"] unsignedLongLongValue];
        if (*oldlenp >= sizeof(val)) {
            memcpy(oldp, &val, sizeof(val));
            *oldlenp = sizeof(val);
        }
        return 0;
    }
    if (strcmp(name, "hw.cputype") == 0) {
        RecordAPI(apiName, YES);
        cpu_type_t val = [g_fingerprintCfg[@"cpuType"] intValue];
        if (*oldlenp >= sizeof(val)) {
            memcpy(oldp, &val, sizeof(val));
            *oldlenp = sizeof(val);
        }
        return 0;
    }
    if (strcmp(name, "hw.cpusubtype") == 0) {
        RecordAPI(apiName, YES);
        cpu_subtype_t val = [g_fingerprintCfg[@"cpuSubtype"] intValue];
        if (*oldlenp >= sizeof(val)) {
            memcpy(oldp, &val, sizeof(val));
            *oldlenp = sizeof(val);
        }
        return 0;
    }
    if (strcmp(name, "hw.ncpu") == 0) {
        RecordAPI(apiName, YES);
        int val = [g_fingerprintCfg[@"ncpu"] intValue];
        if (*oldlenp >= sizeof(val)) {
            memcpy(oldp, &val, sizeof(val));
            *oldlenp = sizeof(val);
        }
        return 0;
    }
    if (strcmp(name, "hw.physicalcpu") == 0) {
        RecordAPI(apiName, YES);
        int val = [g_fingerprintCfg[@"physCpu"] intValue];
        if (*oldlenp >= sizeof(val)) {
            memcpy(oldp, &val, sizeof(val));
            *oldlenp = sizeof(val);
        }
        return 0;
    }
    if (strcmp(name, "hw.logicalcpu") == 0) {
        RecordAPI(apiName, YES);
        int val = [g_fingerprintCfg[@"logCpu"] intValue];
        if (*oldlenp >= sizeof(val)) {
            memcpy(oldp, &val, sizeof(val));
            *oldlenp = sizeof(val);
        }
        return 0;
    }
    if (strcmp(name, "kern.osversion") == 0) {
        RecordAPI(apiName, YES);
        const char *s = [g_fingerprintCfg[@"osVersion"] UTF8String];
        size_t slen = strlen(s);
        size_t cpLen = MIN(slen, *oldlenp - 1);
        strncpy((char*)oldp, s, cpLen);
        ((char*)oldp)[cpLen] = '\0';
        *oldlenp = slen + 1;
        return 0;
    }
    if (strcmp(name, "kern.osrelease") == 0) {
        RecordAPI(apiName, YES);
        const char *s = [g_fingerprintCfg[@"osRelease"] UTF8String];
        size_t slen = strlen(s);
        size_t cpLen = MIN(slen, *oldlenp - 1);
        strncpy((char*)oldp, s, cpLen);
        ((char*)oldp)[cpLen] = '\0';
        *oldlenp = slen + 1;
        return 0;
    }
    RecordAPI(apiName, NO);
    return %orig;
}

#pragma mark - uname 【修复：version字段单独读取unameVer，不再复用kern.osversion】
%hookf(int, uname, struct utsname *un)
{
    int ret = %orig;
    BOOL overridden = ret == 0 && un != NULL;
    RecordAPI(@"uname", overridden);
    if (overridden) {
        strncpy(un->sysname, "Darwin", sizeof(un->sysname)-1);
        strncpy(un->nodename, "iPhone", sizeof(un->nodename)-1);
        const char *rel = [g_fingerprintCfg[@"osRelease"] UTF8String];
        const char *ver = [g_fingerprintCfg[@"unameVer"] UTF8String];
        const char *mach = [g_fingerprintCfg[@"machine"] UTF8String];
        strncpy(un->release, rel, sizeof(un->release)-1);
        strncpy(un->version, ver, sizeof(un->version)-1);
        strncpy(un->machine, mach, sizeof(un->machine)-1);
    }
    return ret;
}

%ctor {
    g_diagnosticQueue = dispatch_queue_create("com.ks.spoof.diagnostics", DISPATCH_QUEUE_SERIAL);
    LoadFingerprintConfig();
    g_fakeIDFV = [NSUUID UUID];
    %init;
    g_hooksInitialized = YES;
    WriteDiagnosticSnapshot();
}

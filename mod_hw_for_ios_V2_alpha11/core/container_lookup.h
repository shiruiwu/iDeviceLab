#import <Foundation/Foundation.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <dlfcn.h>
#import <sys/stat.h>
#include <stdio.h>

// Resolve an installed app's data container through LaunchServices first, then
// MobileContainerManager as a compatibility fallback. Never enumerate the
// protected Data/Application directory.
static NSString *ResolveAppDataContainer(NSString *bundleID, NSString **diagnostic) {
    if (![bundleID isKindOfClass:NSString.class] || bundleID.length < 3 ||
        [bundleID containsString:@"/"] || [bundleID containsString:@".."])
        { if (diagnostic) *diagnostic = @"Bundle ID 无效。"; return nil; }

    NSString *lookupFailure = nil;
    NSURL *url = nil;
    const char *launchServices = "/System/Library/Frameworks/MobileCoreServices.framework/MobileCoreServices";
    if (dlopen(launchServices, RTLD_NOW | RTLD_GLOBAL)) {
        Class proxyClass = NSClassFromString(@"LSApplicationProxy");
        SEL lookupSelector = NSSelectorFromString(@"applicationProxyForIdentifier:");
        if (proxyClass && [proxyClass respondsToSelector:lookupSelector]) {
            id (*lookupProxy)(id, SEL, id) = (void *)objc_msgSend;
            id proxy = lookupProxy(proxyClass, lookupSelector, bundleID);
            SEL dataURLSelector = NSSelectorFromString(@"dataContainerURL");
            if (proxy && [proxy respondsToSelector:dataURLSelector]) {
                id (*getDataURL)(id, SEL) = (void *)objc_msgSend;
                id candidate = getDataURL(proxy, dataURLSelector);
                if ([candidate isKindOfClass:NSURL.class]) url = candidate;
            }
        }
    }
    if (!url) {
        const char *framework = "/System/Library/PrivateFrameworks/MobileContainerManager.framework/MobileContainerManager";
        void *handle = dlopen(framework, RTLD_NOW | RTLD_GLOBAL);
        if (handle) {
            Class containerClass = NSClassFromString(@"MCMAppDataContainer");
            SEL selector = NSSelectorFromString(@"containerWithIdentifier:createIfNecessary:existed:error:");
            if (containerClass && [containerClass respondsToSelector:selector]) {
                BOOL existed = NO;
                NSError *error = nil;
                id (*lookup)(id, SEL, id, BOOL, BOOL *, NSError **) = (void *)objc_msgSend;
                id container = lookup(containerClass, selector, bundleID, NO, &existed, &error);
                SEL urlSelector = NSSelectorFromString(@"url");
                if (container && existed && [container respondsToSelector:urlSelector]) {
                    id (*getURL)(id, SEL) = (void *)objc_msgSend;
                    id candidate = getURL(container, urlSelector);
                    if ([candidate isKindOfClass:NSURL.class]) url = candidate;
                }
                if (!url) lookupFailure = [NSString stringWithFormat:@"MCM 查询失败：%@。", error.localizedDescription ?: @"未返回已存在的容器"];
            } else {
                lookupFailure = @"MCM 查询接口不可用。";
            }
        } else {
            lookupFailure = [NSString stringWithFormat:@"无法加载 MCM：%s。", dlerror() ?: "未知错误"];
        }
    }
    if (!url) {
        if (diagnostic) *diagnostic = [NSString stringWithFormat:@"LaunchServices 未返回目标 App 的 dataContainerURL；%@", lookupFailure ?: @"未找到已安装 App 容器"];
        return nil;
    }
    NSString *path = [[url path] stringByStandardizingPath];
    NSString *prefix = @"/var/mobile/Containers/Data/Application/";
    if (![url isKindOfClass:NSURL.class] || ![path hasPrefix:prefix] ||
        path.length <= prefix.length || [[path substringFromIndex:prefix.length] containsString:@"/"]) {
        if (diagnostic) *diagnostic = [NSString stringWithFormat:@"系统返回了不符合预期的 App 数据容器路径：%@。", path ?: @"空"];
        return nil;
    }
    NSString *uuid = [path lastPathComponent];
    NSCharacterSet *invalidUUID = [[NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdefABCDEF-"] invertedSet];
    if (uuid.length != 36 || [uuid rangeOfCharacterFromSet:invalidUUID].location != NSNotFound ||
        [uuid characterAtIndex:8] != '-' || [uuid characterAtIndex:13] != '-' ||
        [uuid characterAtIndex:18] != '-' || [uuid characterAtIndex:23] != '-') {
        if (diagnostic) *diagnostic = @"系统返回的容器目录标识格式无效。";
        return nil;
    }
    struct stat pathStat, metadataStat;
    NSString *metadataPath = [path stringByAppendingPathComponent:@".com.apple.mobile_container_manager.metadata.plist"];
    if (lstat(path.fileSystemRepresentation, &pathStat) != 0 || !S_ISDIR(pathStat.st_mode) ||
        lstat(metadataPath.fileSystemRepresentation, &metadataStat) != 0 || !S_ISREG(metadataStat.st_mode)) {
        if (diagnostic) *diagnostic = @"系统解析到的容器不存在，或容器元数据不是普通文件。";
        return nil;
    }
    NSDictionary *metadata = [NSDictionary dictionaryWithContentsOfFile:metadataPath];
    if (![metadata[@"MCMMetadataIdentifier"] isEqualToString:bundleID]) {
        if (diagnostic) *diagnostic = @"容器元数据 Bundle ID 与目标不符，已拒绝清理。";
        return nil;
    }
    if (diagnostic) *diagnostic = [NSString stringWithFormat:@"已按 Bundle ID 定点解析并校验 App 数据容器：%@。", uuid];
    return path;
}

// Resolve the executable name for one bundle ID through LaunchServices. The
// cleanup scripts need it only to refuse removal while that exact app runs.
static NSString *ResolveInstalledAppExecutable(NSString *bundleID, NSString **diagnostic) {
    if (![bundleID isKindOfClass:NSString.class] || bundleID.length < 3 ||
        [bundleID containsString:@"/"] || [bundleID containsString:@".."])
        { if (diagnostic) *diagnostic = @"Bundle ID 无效。"; return nil; }
    const char *framework = "/System/Library/Frameworks/MobileCoreServices.framework/MobileCoreServices";
    if (!dlopen(framework, RTLD_NOW | RTLD_GLOBAL)) {
        if (diagnostic) *diagnostic = [NSString stringWithFormat:@"无法加载 LaunchServices：%s", dlerror() ?: "未知错误"];
        return nil;
    }
    Class proxyClass = NSClassFromString(@"LSApplicationProxy");
    SEL lookupSelector = NSSelectorFromString(@"applicationProxyForIdentifier:");
    if (!proxyClass || ![proxyClass respondsToSelector:lookupSelector]) {
        if (diagnostic) *diagnostic = @"LaunchServices 未提供按 Bundle ID 查询应用的接口。";
        return nil;
    }
    id (*lookup)(id, SEL, id) = (void *)objc_msgSend;
    id proxy = lookup(proxyClass, lookupSelector, bundleID);
    if (!proxy) {
        if (diagnostic) *diagnostic = [NSString stringWithFormat:@"LaunchServices 中没有已安装的应用：%@。", bundleID];
        return nil;
    }
    SEL bundleIDSelector = NSSelectorFromString(@"bundleIdentifier");
    if ([proxy respondsToSelector:bundleIDSelector]) {
        id (*getBundleID)(id, SEL) = (void *)objc_msgSend;
        id registeredBundleID = getBundleID(proxy, bundleIDSelector);
        if ([registeredBundleID isKindOfClass:NSString.class] && ![registeredBundleID isEqualToString:bundleID]) {
            if (diagnostic) *diagnostic = @"LaunchServices 返回的应用 Bundle ID 与请求不符。";
            return nil;
        }
    }
    SEL bundleURLSelector = NSSelectorFromString(@"bundleURL");
    if (![proxy respondsToSelector:bundleURLSelector]) {
        if (diagnostic) *diagnostic = @"LaunchServices 返回的应用记录没有 bundleURL。";
        return nil;
    }
    id (*getBundleURL)(id, SEL) = (void *)objc_msgSend;
    id rawURL = getBundleURL(proxy, bundleURLSelector);
    if (![rawURL isKindOfClass:NSURL.class]) {
        if (diagnostic) *diagnostic = @"LaunchServices 未返回有效的 App 安装路径。";
        return nil;
    }
    NSString *bundlePath = [[(NSURL *)rawURL path] stringByStandardizingPath];
    NSString *prefix = @"/var/containers/Bundle/Application/";
    if (![bundlePath hasPrefix:prefix]) prefix = @"/private/var/containers/Bundle/Application/";
    if (![bundlePath hasPrefix:prefix]) {
        if (diagnostic) *diagnostic = [NSString stringWithFormat:@"LaunchServices 返回的安装路径不在 App Bundle 容器内：%@。", bundlePath ?: @"空"];
        return nil;
    }
    NSString *relative = [bundlePath substringFromIndex:prefix.length];
    NSArray<NSString *> *components = [relative componentsSeparatedByString:@"/"];
    if (components.count != 2 || components[0].length != 36 || ![components[1] hasSuffix:@".app"]) {
        if (diagnostic) *diagnostic = @"LaunchServices 返回的 App Bundle 路径结构无效。";
        return nil;
    }
    NSCharacterSet *invalidUUID = [[NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdefABCDEF-"] invertedSet];
    NSString *containerUUID = components[0];
    if ([containerUUID rangeOfCharacterFromSet:invalidUUID].location != NSNotFound ||
        [containerUUID characterAtIndex:8] != '-' || [containerUUID characterAtIndex:13] != '-' ||
        [containerUUID characterAtIndex:18] != '-' || [containerUUID characterAtIndex:23] != '-') {
        if (diagnostic) *diagnostic = @"LaunchServices 返回的安装容器标识格式无效。";
        return nil;
    }
    NSString *infoPath = [bundlePath stringByAppendingPathComponent:@"Info.plist"];
    NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:infoPath];
    if (![info[@"CFBundleIdentifier"] isEqualToString:bundleID]) {
        if (diagnostic) *diagnostic = @"App Info.plist 的 Bundle ID 与请求不符，已拒绝继续。";
        return nil;
    }
    NSString *executable = info[@"CFBundleExecutable"];
    NSCharacterSet *invalidExecutable = [[NSCharacterSet characterSetWithCharactersInString:@"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-"] invertedSet];
    if (![executable isKindOfClass:NSString.class] || executable.length == 0 ||
        [executable containsString:@".."] || [executable rangeOfCharacterFromSet:invalidExecutable].location != NSNotFound) {
        if (diagnostic) *diagnostic = @"App 的 CFBundleExecutable 缺失或格式不安全。";
        return nil;
    }
    if (diagnostic) *diagnostic = [NSString stringWithFormat:@"LaunchServices 已按 Bundle ID 唯一定位 App：%@。", bundlePath.lastPathComponent];
    return executable;
}

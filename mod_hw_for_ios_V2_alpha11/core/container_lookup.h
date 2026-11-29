#import <Foundation/Foundation.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <dlfcn.h>
#import <sys/stat.h>
#include <stdio.h>

// Resolve exactly one installed app's data container through iOS's container
// registry. Never enumerate the protected Data/Application directory.
static NSString *ResolveAppDataContainer(NSString *bundleID, NSString **diagnostic) {
    if (![bundleID isKindOfClass:NSString.class] || bundleID.length < 3 ||
        [bundleID containsString:@"/"] || [bundleID containsString:@".."])
        { if (diagnostic) *diagnostic = @"Bundle ID 无效。"; return nil; }

    const char *framework = "/System/Library/PrivateFrameworks/MobileContainerManager.framework/MobileContainerManager";
    void *handle = dlopen(framework, RTLD_NOW | RTLD_GLOBAL);
    if (!handle) {
        if (diagnostic) *diagnostic = [NSString stringWithFormat:@"无法加载系统容器注册服务：%s", dlerror() ?: "未知错误"];
        return nil;
    }
    Class containerClass = NSClassFromString(@"MCMAppDataContainer");
    SEL selector = NSSelectorFromString(@"containerWithIdentifier:createIfNecessary:existed:error:");
    if (!containerClass || ![containerClass respondsToSelector:selector]) {
        if (diagnostic) *diagnostic = @"系统容器注册服务不提供 MCMAppDataContainer 查询接口。";
        return nil;
    }
    BOOL existed = NO;
    NSError *error = nil;
    id (*lookup)(id, SEL, id, BOOL, BOOL *, NSError **) = (void *)objc_msgSend;
    id container = lookup(containerClass, selector, bundleID, NO, &existed, &error);
    if (!container || !existed) {
        if (diagnostic) *diagnostic = [NSString stringWithFormat:@"系统容器注册表未返回已存在的目标 App 容器：%@。", error.localizedDescription ?: @"未找到或 App 尚未完成首次启动"];
        return nil;
    }
    SEL urlSelector = NSSelectorFromString(@"url");
    if (![container respondsToSelector:urlSelector]) {
        if (diagnostic) *diagnostic = @"系统返回的容器对象没有路径接口。";
        return nil;
    }
    id (*getURL)(id, SEL) = (void *)objc_msgSend;
    NSURL *url = getURL(container, urlSelector);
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
    if (diagnostic) *diagnostic = [NSString stringWithFormat:@"系统容器注册表已按 Bundle ID 定点解析并校验：%@。", uuid];
    return path;
}

%config(generator=libhooker);

#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <mach-o/dyld.h>
#import <sys/sysctl.h>
#import <sys/types.h>
#import <stdlib.h>
#import <string.h>

static NSString * const kTargetBundle = @"com.kuaishou.nebula";
static NSString * const kConfigPath = @"/var/mobile/Library/Preferences/com.idevelab.jailbreaktesttweak.plist";
static NSString * const kReportPath = @"/var/mobile/Library/Logs/JailbreakTestTweak/report.json";

static BOOL JBTEnabled(void) {
    NSDictionary *cfg = [NSDictionary dictionaryWithContentsOfFile:kConfigPath];
    return [cfg[@"enabled"] boolValue];
}
static BOOL JBTInTarget(void) {
    return [[[NSBundle mainBundle] bundleIdentifier] isEqualToString:kTargetBundle];
}
static BOOL JBTMatchesPath(NSString *s) {
    if (!s.length) return NO;
    NSArray *needles = @[@"/Applications/Cydia.app", @"/Library/MobileSubstrate/",
      @"/usr/lib/lib substrate", @"/var/jb/", @"/private/var/stash/"];
    for (NSString *n in needles) if ([s rangeOfString:n options:NSCaseInsensitiveSearch].location != NSNotFound) return YES;
    return NO;
}
static void JBTRecord(NSString *kind, NSString *value, NSString *action) {
    @synchronized ([NSObject class]) {
        NSFileManager *fm = [NSFileManager defaultManager];
        NSString *dir = [kReportPath stringByDeletingLastPathComponent];
        [fm createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
        NSMutableDictionary *report = [NSMutableDictionary dictionaryWithContentsOfFile:kReportPath] ?: [NSMutableDictionary dictionary];
        NSMutableArray *events = [report[@"events"] mutableCopy] ?: [NSMutableArray array];
        [events addObject:@{@"time":@([[NSDate date] timeIntervalSince1970]), @"kind":kind ?: @"unknown", @"value":value ?: @"", @"action":action ?: @"observed"}];
        report[@"bundleID"] = kTargetBundle;
        report[@"events"] = events;
        report[@"mode"] = JBTEnabled() ? @"test-hooks-enabled" : @"observe-only";
        [report writeToFile:kReportPath atomically:YES];
    }
}

%group JBTObjectiveC
%hook NSFileManager
- (BOOL)fileExistsAtPath:(NSString *)path {
    BOOL hit = JBTMatchesPath(path);
    JBTRecord(@"fileExistsAtPath", path, (JBTEnabled() && hit) ? @"simulated-not-found" : (hit ? @"detected" : @"pass-through"));
    if (JBTEnabled() && hit) return NO;
    return %orig;
}
%end

%hook UIApplication
- (BOOL)canOpenURL:(NSURL *)url {
    NSString *scheme = url.scheme.lowercaseString ?: @"";
    BOOL hit = [@[@"cydia", @"sileo", @"zbra", @"filza"] containsObject:scheme];
    JBTRecord(@"canOpenURL", url.absoluteString, (JBTEnabled() && hit) ? @"simulated-unavailable" : (hit ? @"detected" : @"pass-through"));
    if (JBTEnabled() && hit) return NO;
    return %orig;
}
%end
%end

%hookf(const char *, getenv, const char *name) {
    const char *result = %orig;
    if (JBTInTarget() && name) {
        NSString *key = [NSString stringWithUTF8String:name];
        BOOL hit = [@[@"DYLD_INSERT_LIBRARIES", @"_MSSafeMode", @"SUBSTRATE"] containsObject:key];
        JBTRecord(@"getenv", key, (JBTEnabled() && hit) ? @"simulated-unset" : (hit ? @"detected" : @"pass-through"));
        if (JBTEnabled() && hit) return NULL;
    }
    return result;
}

%ctor {
    @autoreleasepool {
        if (!JBTInTarget()) return;
        %init(JBTObjectiveC);
        JBTRecord(@"module", @"JailbreakTestTweak", JBTEnabled() ? @"test-hooks-enabled" : @"observe-only");
    }
}

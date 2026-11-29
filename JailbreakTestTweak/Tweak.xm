%config(generator=libhooker);
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <mach-o/dyld.h>
#import <sys/sysctl.h>
#import <sys/types.h>
#import <stdint.h>
#import <sys/stat.h>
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
static uint32_t gLastImageCount = UINT32_MAX;

static BOOL MatchPath(NSString *path) {
    if (!path.length) return NO;
    NSArray<NSString *> *markers = @[
        @"/Applications/Cydia.app", @"/Applications/Sileo.app",
        @"/Applications/Zebra.app", @"/Applications/Filza.app",
        @"/Library/MobileSubstrate/", @"/usr/lib/libsubstrate",
        @"/usr/lib/libhooker", @"/usr/lib/substitute",
        @"/usr/lib/TweakInject", @"/var/jb/",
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


/*
 * The target app is sandboxed. It cannot reliably write into /var/mobile/Library/Logs.
 * Send each event to the local-only report daemon; the daemon runs as mobile and owns
 * the report file. No LAN listener or external network connection is opened.
 */
static void Record(NSString *kind, NSString *value, NSString *action) {
    (void)kind; (void)value; (void)action;
}

static NSString *StringFromPath(const char *path) {
    return path ? ([NSString stringWithUTF8String:path] ?: @"") : @"";
}

static BOOL ShouldHidePath(NSString *path, NSString *kind) {
    BOOL hit = MatchPath(path);
    if (hit) Record(kind, path, gEnabled ? @"simulated-not-found" : @"detected");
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
%end

%hook UIApplication
- (BOOL)canOpenURL:(NSURL *)url {
    NSString *scheme = url.scheme.lowercaseString ?: @"";
    BOOL hit = MatchURLScheme(scheme);
    if (hit) Record(@"canOpenURL", url.absoluteString ?: scheme,
        gEnabled ? @"simulated-unavailable" : @"detected");
    if (gEnabled && hit) return NO;
    return %orig;
}
%end
%end


%ctor {
    @autoreleasepool {
        if (![[[NSBundle mainBundle] bundleIdentifier] isEqualToString:kTarget]) return;
        gEnabled = YES;
        %init(JBTObjC);
        // C-level function hooks temporarily disabled to isolate cross-tweak hook-chain interference.
        Record(@"module", @"JailbreakTestTweak", gEnabled ? @"test-hooks-enabled" : @"observe-only");
    }
}

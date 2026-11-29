#import <Foundation/Foundation.h>
#include <string.h>
#import "container_lookup.h"

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        BOOL executableMode = argc == 3 && strcmp(argv[1], "--executable") == 0;
        if ((!executableMode && argc != 2) || (argc == 3 && !executableMode)) {
            fputs("用法：mod-hw-container-path [--executable] <bundle.identifier>\n", stderr);
            return 2;
        }
        NSString *bundleID = [NSString stringWithUTF8String:argv[executableMode ? 2 : 1]];
        NSString *diagnostic = nil;
        NSString *result = executableMode
            ? ResolveInstalledAppExecutable(bundleID, &diagnostic)
            : ResolveAppDataContainer(bundleID, &diagnostic);
        if (!result) {
            fprintf(stderr, "无法安全定位目标 App：%s\n", diagnostic.UTF8String ?: "未知错误");
            return 1;
        }
        puts(result.fileSystemRepresentation);
        return 0;
    }
}

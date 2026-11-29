#import <Foundation/Foundation.h>
#import "container_lookup.h"

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc != 2) {
            fputs("用法：mod-hw-container-path <bundle.identifier>\n", stderr);
            return 2;
        }
        NSString *bundleID = [NSString stringWithUTF8String:argv[1]];
        NSString *diagnostic = nil;
        NSString *path = ResolveAppDataContainer(bundleID, &diagnostic);
        if (!path) {
            fprintf(stderr, "无法安全定位目标 App 数据容器：%s\n", diagnostic.UTF8String ?: "未知错误");
            return 1;
        }
        puts(path.fileSystemRepresentation);
        return 0;
    }
}

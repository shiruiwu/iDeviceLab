%config(generator=libhooker);
#import <Foundation/Foundation.h>
#import <mach-o/dyld.h>

static NSString * const kTargetBundle = @"com.kuaishou.nebula";

// Coexistence probe only. Do not install hooks or alter application behavior here.
%ctor {
    @autoreleasepool {
        NSString *bundle = [[NSBundle mainBundle] bundleIdentifier] ?: @"";
        if (![bundle isEqualToString:kTargetBundle]) return;

        uint32_t count = _dyld_image_count();
        BOOL managerLoaded = NO;
        BOOL diagnosticLoaded = NO;
        for (uint32_t i = 0; i < count; i++) {
            const char *raw = _dyld_get_image_name(i);
            if (!raw) continue;
            NSString *path = [NSString stringWithUTF8String:raw];
            if ([path rangeOfString:@"mod_hw" options:NSCaseInsensitiveSearch].location != NSNotFound)
                managerLoaded = YES;
            if ([path rangeOfString:@"JailbreakTestTweak" options:NSCaseInsensitiveSearch].location != NSNotFound)
                diagnosticLoaded = YES;
        }

        NSLog(@"[JBT-DIAG] bundle=%@ images=%u managerImage=%@ diagnosticImage=%@",
              bundle, count, managerLoaded ? @"YES" : @"NO",
              diagnosticLoaded ? @"YES" : @"NO");
    }
}

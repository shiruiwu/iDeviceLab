#import "ParamRegistry.h"

static NSString *const kPrefDomain = @"com.yg.kshidebypass";

@implementation ParamRegistry {
    NSDictionary *_cache;
}

+ (instancetype)shared {
    static ParamRegistry *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [ParamRegistry new]; });
    return s;
}

- (instancetype)init {
    if ((self = [super init])) {
        [self reload];
        [[NSNotificationCenter defaultCenter] addObserver:self
                                                 selector:@selector(reload)
                                                     name:NSUserDefaultsDidChangeNotification
                                                   object:nil];
    }
    return self;
}

- (void)reload {
    NSMutableDictionary *m = [NSMutableDictionary dictionary];
    // rootful / rootless 双路径读取，保证读到偏好包写出的 plist
    NSArray *candidates = @[
        @"/var/mobile/Library/Preferences/com.yg.kshidebypass.plist",
        @"/var/jb/var/mobile/Library/Preferences/com.yg.kshidebypass.plist"
    ];
    for (NSString *p in candidates) {
        NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:p];
        if (d) [m addEntriesFromDictionary:d];
    }
    NSUserDefaults *d = [[NSUserDefaults alloc] initWithSuiteName:kPrefDomain];
    NSDictionary *s = [d dictionaryRepresentation];
    if (s) [m addEntriesFromDictionary:s];
    _cache = [m copy];
}

- (id)objectForKey:(NSString *)key defaultValue:(id)def {
    id v = _cache[key];
    return (v == nil || v == [NSNull null]) ? def : v;
}

- (BOOL)boolForKey:(NSString *)key default:(BOOL)def {
    id v = _cache[key];
    return v ? [v boolValue] : def;
}

- (NSInteger)intForKey:(NSString *)key default:(NSInteger)def {
    id v = _cache[key];
    return v ? [v integerValue] : def;
}

- (NSString *)stringForKey:(NSString *)key default:(NSString *)def {
    id v = _cache[key];
    return [v isKindOfClass:[NSString class]] ? v : def;
}

- (NSArray *)arrayForKey:(NSString *)key default:(NSArray *)def {
    id v = _cache[key];
    return [v isKindOfClass:[NSArray class]] ? v : def;
}

@end

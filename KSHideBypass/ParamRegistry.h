#import <Foundation/Foundation.h>

// 参数中心：所有模块从这里读写参数。
// 约定：key 一律使用 "命名空间.key"（如 filehide.enabled / spoof.model），
// 各模块只碰自己的命名空间，天然不冲突。
@interface ParamRegistry : NSObject

+ (instancetype)shared;

- (id)objectForKey:(NSString *)key defaultValue:(id)def;
- (BOOL)boolForKey:(NSString *)key default:(BOOL)def;
- (NSInteger)intForKey:(NSString *)key default:(NSInteger)def;
- (NSString *)stringForKey:(NSString *)key default:(NSString *)def;
- (NSArray *)arrayForKey:(NSString *)key default:(NSArray *)def;

- (void)reload;

@end

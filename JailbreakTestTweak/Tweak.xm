%config(generator=libhooker);
#import <Foundation/Foundation.h>
#import <UIKit/UIKit.h>
#import <mach-o/dyld.h>
#import <sys/sysctl.h>
#import <sys/types.h>
#import <stdlib.h>
static NSString * const kTarget=@"com.kuaishou.nebula";
static NSString * const kConfig=@"/var/mobile/Library/Preferences/com.idevelab.jailbreaktesttweak.plist";
static NSString * const kReport=@"/var/mobile/Library/Logs/JailbreakTestTweak/report.json";
static BOOL gEnabled=NO; static __thread BOOL gWriting=NO;
static BOOL MatchPath(NSString *p){if(!p.length)return NO;for(NSString *n in @[@"/Applications/Cydia.app",@"/Library/MobileSubstrate/",@"/usr/lib/libsubstrate",@"/usr/lib/libhooker",@"/var/jb/",@"/private/var/stash/"])if([p rangeOfString:n options:NSCaseInsensitiveSearch].location!=NSNotFound)return YES;return NO;}
static void Record(NSString *kind,NSString *value,NSString *action){if(gWriting)return;gWriting=YES;@autoreleasepool{NSFileManager *fm=[NSFileManager defaultManager];[fm createDirectoryAtPath:[kReport stringByDeletingLastPathComponent] withIntermediateDirectories:YES attributes:nil error:nil];NSData *existing=[NSData dataWithContentsOfFile:kReport];NSDictionary *loaded=existing?[NSJSONSerialization JSONObjectWithData:existing options:NSJSONReadingMutableContainers error:nil]:nil;NSMutableDictionary *r=[loaded mutableCopy]?:[NSMutableDictionary dictionary];NSMutableArray *e=[r[@"events"] mutableCopy]?:[NSMutableArray array];[e addObject:@{@"time":@([[NSDate date] timeIntervalSince1970]),@"kind":kind?:@"unknown",@"value":value?:@"",@"action":action?:@"observed"}];if(e.count>300)[e removeObjectsInRange:NSMakeRange(0,e.count-300)];r[@"bundleID"]=kTarget;r[@"mode"]=gEnabled?@"test-hooks-enabled":@"observe-only";r[@"events"]=e;NSData *json=[NSJSONSerialization dataWithJSONObject:r options:NSJSONWritingPrettyPrinted error:nil];if(json)[json writeToFile:kReport options:NSDataWritingAtomic error:nil];}gWriting=NO;}
%group JBTObjC
%hook NSFileManager
- (BOOL)fileExistsAtPath:(NSString *)path{BOOL hit=MatchPath(path);Record(@"fileExistsAtPath",path,(gEnabled&&hit)?@"simulated-not-found":(hit?@"detected":@"pass-through"));if(gEnabled&&hit)return NO;return %orig;}
%end
%hook UIApplication
- (BOOL)canOpenURL:(NSURL *)url{NSString *s=url.scheme.lowercaseString?:@"";BOOL hit=[@[@"cydia",@"sileo",@"zbra",@"filza"] containsObject:s];Record(@"canOpenURL",url.absoluteString,(gEnabled&&hit)?@"simulated-unavailable":(hit?@"detected":@"pass-through"));if(gEnabled&&hit)return NO;return %orig;}
%end
%end
%group JBTFunctions
%hookf(const char *,getenv,const char *name){const char *v=%orig;if(name){NSString *k=[NSString stringWithUTF8String:name];BOOL hit=[@[@"DYLD_INSERT_LIBRARIES",@"_MSSafeMode",@"SUBSTRATE"] containsObject:k];Record(@"getenv",k,(gEnabled&&hit)?@"simulated-unset":(hit?@"detected":@"pass-through"));if(gEnabled&&hit)return NULL;}return v;}
%hookf(uint32_t,_dyld_image_count){uint32_t n=%orig;Record(@"dyld_image_count",[NSString stringWithFormat:@"%u",n],@"observed");return n;}
%hookf(const char *,_dyld_get_image_name,uint32_t i){const char *v=%orig;NSString *p=v?[NSString stringWithUTF8String:v]:@"";BOOL hit=MatchPath(p);Record(@"dyld_image",p,(gEnabled&&hit)?@"simulated-hidden":(hit?@"detected":@"pass-through"));if(gEnabled&&hit)return "";return v;}
%hookf(int,sysctl,int *name,u_int n,void *oldp,size_t *oldlenp,void *newp,size_t newlen){int r=%orig;NSMutableArray *a=[NSMutableArray array];for(u_int i=0;name&&i<n&&i<8;i++)[a addObject:@(name[i])];Record(@"sysctl",[a componentsJoinedByString:@"."],[NSString stringWithFormat:@"observed-result-%d",r]);return r;}
%end
%ctor{@autoreleasepool{if(![[[NSBundle mainBundle] bundleIdentifier] isEqualToString:kTarget])return;NSDictionary *c=[NSDictionary dictionaryWithContentsOfFile:kConfig];gEnabled=[c[@"enabled"] boolValue];%init(JBTObjC);%init(JBTFunctions);Record(@"module",@"JailbreakTestTweak",gEnabled?@"test-hooks-enabled":@"observe-only");}}

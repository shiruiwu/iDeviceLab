// 序列号-IMEI-MEID-Wlan地址-蓝牙地址-ECID-UDID-主板序列号-产品类型-销售型号-硬件模型-芯片型号-编译版本-固件版本

// 什么是Apple ID锁？
// AppleID锁是苹果在iOS 7.0及更高系统推出的苹果设备防盗功能，又称ID锁、激活锁等。在设备的“设置--iCloud”中打开“查找我的iPhone/iPad”后，就会开启Apple ID锁；
// 若开启Apple ID锁，抹除所有资料和设置或刷机后，都需要输入对应的Apple ID和密码才能激活设备，否则设备将无法使用。

// 什么是序列号匹配？
// 苹果设备的序列号和销售型号、硬盘容量这两项是有对应关系的，如果爱思验机里面提示序列号匹配为“否”，则说明此设备的序列号、销售型号、硬盘容量这三项最少有一项是被修改过的。

// 什么是五码匹配？
// 苹果设备的UDID是由IMEI号（iPad、iPod为ECID）、序列号、WiFi地址、蓝牙地址这四项生成的，所以如果爱思验机里面提示五码匹配为“否”，则说明此设备这五项最少有一项是被修改过的。

#import <dlfcn.h>
#import <Security/Security.h>
#include <stdint.h>
#include <string.h>
#include <math.h>
#import <CoreLocation/CoreLocation.h>
#import <SystemConfiguration/SystemConfiguration.h>
#import <sys/stat.h>
#include <unistd.h>
#if __arm64e__
#include <ptrauth.h>
#endif

static void *MGSymbolReadable(void *pointer) {
#if __arm64e__
  if (pointer != NULL) pointer = ptrauth_strip(pointer, ptrauth_key_function_pointer);
#endif
  return pointer;
}

static void *MGSymbolCallable(void *pointer) {
#if __arm64e__
  if (pointer != NULL) pointer = ptrauth_sign_unauthenticated(
      ptrauth_strip(pointer, ptrauth_key_function_pointer),
      ptrauth_key_function_pointer, 0);
#endif
  return pointer;
}
#import <stdio.h>

#include <sys/sysctl.h>
#include <sys/utsname.h>
#include <errno.h>
#include <sys/types.h>
#include <sys/param.h>
#include <sys/ioctl.h>
#include <sys/socket.h>
#include <sys/un.h>
#include <sys/time.h>
#include <net/if.h>
#include <netinet/in.h>
#include <net/if_dl.h>
#include <pthread.h>
#include <dlfcn.h>
#include <stdio.h>
#include <stdlib.h>
#include <stddef.h>
#include <execinfo.h>
#include <signal.h>
#include <objc/runtime.h>
#include <objc/message.h>
#include <CoreFoundation/CFData.h>
#include <CoreFoundation/CoreFoundation.h>
#include <CoreFoundation/CFString.h>
#include <Foundation/NSData.h>
#include <CoreFoundation/CFData.h>
#include <Foundation/Foundation.h>
#include <dispatch/dispatch.h>
#include "mobile_gestalt/mobile_gestalt.h"
#include "captain_hook/CaptainHook.h"
#include "cydia_substrate_hook/HookUtil.h"
#include "third_party/IOKit/IOKitLib.h"
#include "third_party/uidevice-extension/UIDevice-IOKitExtensions.h"
#include "mg_copy_answer_table.h"
#include "CoreTelephony.h"

static NSMutableDictionary* cf_device = nil;
static NSString *gModHWConfigSource = @"none";
static BOOL gModHWConfigLoaded = NO;
static BOOL gModHWMGCopyAnswerInstalled = NO;
static BOOL gModHWMGCopyMultipleAnswersInstalled = NO;
static BOOL gModHWSysctlByNameInstalled = NO;
static BOOL gModHWSysctlInstalled = NO;
static BOOL gModHWOSVersionHooksInstalled = NO;
static BOOL gModHWBatteryHookInstalled = NO;
static BOOL gModHWMemoryHookInstalled = NO;
static BOOL gModHWLocationHookInstalled = NO;
static uint64_t gModHWConfiguredMemoryBytes = 0;
static CLLocationCoordinate2D gModHWConfiguredCoordinate = {0, 0};
static BOOL gModHWLocationConfigured = NO;
static BOOL gModHWLocaleHooksInstalled = NO;
static BOOL gModHWNetworkHookInstalled = NO;
static NSDictionary *gModHWFieldTests = nil;
static BOOL gModHWFieldTestsPending = NO;
static NSDictionary *gModHWKeychainCleanupStatus = nil;
typedef CFStringRef (*CopyPhoneNumberFunction)(void);
static CopyPhoneNumberFunction gModHWPhoneNumberEntryPoint = NULL;
static BOOL gModHWPhoneNumberHookInstalled = NO;
static void InstallPhoneNumberHook(void);
static BOOL IsValidKeychainCleanupRequestID(NSString *value);

OBJC_EXPORT const char *object_getClassName(id obj);

static BOOL IsArm64()
{
  static BOOL arm64 = NO ;
  static dispatch_once_t once ;
  dispatch_once(&once, ^{
    arm64 = sizeof(int *) == 8 ;
  });
  return arm64 ;
}
// Configuration values are untrusted input. Accept only the exact byte
// lengths used by the corresponding hardware-address fields.
static BOOL IsHexStringOfLength(NSString *value, NSUInteger expectedLength) {
  if (![value isKindOfClass:[NSString class]] || value.length != expectedLength) return NO;
  NSCharacterSet *nonHex = [[NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdefABCDEF"] invertedSet];
  return [value rangeOfCharacterFromSet:nonHex].location == NSNotFound;
}

static NSData* dataFromHexString(NSString* str) {
  if (!IsHexStringOfLength(str, 12)) return nil;
  UInt8 bytes[6] = {0};
  for (NSUInteger i = 0; i < 6; i++) {
    NSString *pair = [str substringWithRange:NSMakeRange(i * 2, 2)];
    unsigned int value = 0;
    NSScanner *scanner = [NSScanner scannerWithString:pair];
    if (![scanner scanHexInt:&value] || !scanner.isAtEnd) return nil;
    bytes[i] = (UInt8)value;
  }
  return [NSData dataWithBytes:bytes length:sizeof(bytes)];
}
static CFDataRef HexToByte(const char* hex_str){
  if (hex_str == NULL) return NULL;
  size_t length = strlen(hex_str);
  if (length == 0 || (length % 2) != 0 || (length / 2) > 1024) return NULL;
  UInt8 bytes[1024] = {0};
  for (size_t index = 0; index < length; index += 2) {
    unsigned char high = (unsigned char)hex_str[index];
    unsigned char low = (unsigned char)hex_str[index + 1];
    if (strchr("0123456789abcdefABCDEF", high) == NULL ||
        strchr("0123456789abcdefABCDEF", low) == NULL) return NULL;
    char pair[3] = {(char)high, (char)low, '\0'};
    char *end = NULL;
    unsigned long value = strtoul(pair, &end, 16);
    if (end == pair || *end != '\0' || value > 0xFF) return NULL;
    bytes[index / 2] = (UInt8)value;
  }
  return CFDataCreate(kCFAllocatorDefault, bytes, (CFIndex)(length / 2));
}
/*
 From Apple open source: SecTrustSettings.c (APSL license)
 Return a (hex)string representation of a CFDataRef.
 */
static CFStringRef APCopyHexStringFromData(CFDataRef data)
{
  CFIndex ix, length;
  const UInt8 *bytes;
  CFMutableStringRef string;
  
  if (data) {
    length = CFDataGetLength(data);
    bytes = CFDataGetBytePtr(data);
  } else {
    length = 0;
    bytes = NULL;
  }
  string = CFStringCreateMutable(kCFAllocatorDefault, length * 2);
  for (ix = 0; ix < length; ++ix)
    CFStringAppendFormat(string, NULL, CFSTR("%02X"), bytes[ix]);
  
  return string;
}
/* Adapted from StackOverflow: */
/* http://stackoverflow.com/a/12535482 */
static CFDataRef APCopyDataFromHexString(CFStringRef string)
{
  if (string == NULL || CFGetTypeID(string) != CFStringGetTypeID()) return NULL;
  NSString *hex = (__bridge NSString *)string;
  // A UDID is 20 bytes represented by exactly 40 hexadecimal characters.
  if (!IsHexStringOfLength(hex, 40)) return NULL;
  UInt8 bytes[20] = {0};
  for (NSUInteger i = 0; i < 20; i++) {
    NSString *pair = [hex substringWithRange:NSMakeRange(i * 2, 2)];
    unsigned int value = 0;
    NSScanner *scanner = [NSScanner scannerWithString:pair];
    if (![scanner scanHexInt:&value] || !scanner.isAtEnd) return NULL;
    bytes[i] = (UInt8)value;
  }
  return CFDataCreate(kCFAllocatorDefault, bytes, sizeof(bytes));
}
static int NumberCountOfString(NSString* str,const char a){
  int count=0;
  int len = (int)[str length];
  for(int i=0;i<len;i++){
    unsigned char c = [str characterAtIndex:i];
    if(c==a){
      count++;
    }
  }
  return count;
}
static void CFShowType(CFTypeRef err_test){
  if (err_test) {
    NSLog(@"CFShowType:%@!!!!!!!!!!!!!!!!",
          CFCopyTypeIDDescription(CFGetTypeID(err_test)));
  }
}
static bool IsNil(NSString* aString) {
  return !(aString && aString.length);
}
static BOOL PreferenceBooleanIsTrue(NSDictionary *dictionary, NSString *key) {
  id value = dictionary[key];
  if (!value) return NO;
  CFTypeRef ref = (__bridge CFTypeRef)value;
  return CFGetTypeID(ref) == CFBooleanGetTypeID() && CFBooleanGetValue((CFBooleanRef)ref);
}
static bool IsCFData(CFTypeRef data){
  return (CFGetTypeID(data)==CFDataGetTypeID());
}
static bool IsCFString(CFTypeRef data){
  return (CFGetTypeID(data)==CFStringGetTypeID());
}
static CFStringRef ComToStrRef(CFTypeRef data){
  CFStringRef va = nil;
  if (data) {
    va = CFStringCreateWithFormat(NULL,NULL,CFSTR("%@"),data);
  }
  return va;
}
static int GetIdLength(CFTypeRef data){
  // NSLog(@"%s-%d",__PRETTY_FUNCTION__,__LINE__);
  // CFShowType(data);
  // if (!data) {
  //   // NSLog(@"%s-%d",__PRETTY_FUNCTION__,__LINE__);
  //   return 0;
  // }
  if (CFGetTypeID(data)==CFStringGetTypeID()){
    // NSLog(@"%s-%d",__PRETTY_FUNCTION__,__LINE__);
    CFIndex len = CFStringGetLength((__bridge CFStringRef)data);
    return (int)len;
  }
  else if (CFGetTypeID(data) == CFDataGetTypeID()){
    // NSLog(@"%s-%d",__PRETTY_FUNCTION__,__LINE__);
    CFIndex len = CFDataGetLength((__bridge CFDataRef)data);
    return (int)len;
  }
  else{
    // NSLog(@"%s-%d",__PRETTY_FUNCTION__,__LINE__);
    return 0;
  }
}
static void Show(NSString* title,NSString* msg){
  UIAlertView *alert = [[UIAlertView alloc] initWithTitle:title
                                                  message:msg
                                                 delegate:nil
                                        cancelButtonTitle:@"OK"
                                        otherButtonTitles:nil];
  [alert show];
  [alert release];
}

static NSDictionary *FetchHookModelFromCore(NSString *bundleID, NSString **source) {
  if (![bundleID isKindOfClass:NSString.class] || bundleID.length == 0 || bundleID.length > 255) return nil;
  NSCharacterSet *invalid = [[NSCharacterSet characterSetWithCharactersInString:@"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-"] invertedSet];
  if ([bundleID rangeOfCharacterFromSet:invalid].location != NSNotFound ||
      [bundleID hasPrefix:@"."] || [bundleID containsString:@".."] || [bundleID hasSuffix:@"."]) return nil;

  int fd = socket(AF_INET, SOCK_STREAM, 0);
  if (fd < 0) return nil;
  struct timeval timeout = {.tv_sec = 0, .tv_usec = 300000};
  setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, sizeof(timeout));
  setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof(timeout));
  struct sockaddr_in address = {0};
  address.sin_len = sizeof(address);
  address.sin_family = AF_INET;
  address.sin_port = htons(18081);
  address.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
  if (connect(fd, (struct sockaddr *)&address, sizeof(address)) != 0) { close(fd); return nil; }

  NSString *request = [NSString stringWithFormat:@"GET /hook-model?bundleID=%@ HTTP/1.1\r\nHost: 127.0.0.1\r\nConnection: close\r\n\r\n", bundleID];
  const char *bytes = request.UTF8String;
  size_t remaining = strlen(bytes);
  while (remaining > 0) {
    ssize_t sent = send(fd, bytes, remaining, 0);
    if (sent < 0 && errno == EINTR) continue;
    if (sent <= 0) { close(fd); return nil; }
    bytes += sent;
    remaining -= (size_t)sent;
  }

  NSMutableData *response = [NSMutableData data];
  uint8_t buffer[2048];
  while (response.length < 8192) {
    ssize_t count = recv(fd, buffer, sizeof(buffer), 0);
    if (count < 0 && errno == EINTR) continue;
    if (count <= 0) break;
    [response appendBytes:buffer length:(NSUInteger)count];
  }
  close(fd);
  const uint8_t *raw = response.bytes;
  const uint8_t *separator = NULL;
  for (NSUInteger index = 0; index + 3 < response.length; index++) {
    if (raw[index] == '\r' && raw[index + 1] == '\n' && raw[index + 2] == '\r' && raw[index + 3] == '\n') {
      separator = raw + index + 4;
      break;
    }
  }
  if (!separator) return nil;
  NSUInteger headerLength = (NSUInteger)(separator - raw);
  NSData *header = [NSData dataWithBytes:raw length:headerLength];
  NSString *headerText = [[NSString alloc] initWithData:header encoding:NSASCIIStringEncoding];
  if (![headerText hasPrefix:@"HTTP/1.1 200 "]) return nil;
  NSData *body = [NSData dataWithBytes:separator length:response.length - headerLength];
  NSDictionary *object = [NSJSONSerialization JSONObjectWithData:body options:0 error:nil];
  NSDictionary *profile = [object isKindOfClass:NSDictionary.class] ? object[@"profile"] : nil;
  NSString *productType = [profile isKindOfClass:NSDictionary.class] ? profile[@"ProductType"] : nil;
  NSString *modelString = [profile isKindOfClass:NSDictionary.class] ? profile[@"HWModelStr"] : nil;
  NSString *profileSource = [object isKindOfClass:NSDictionary.class] ? object[@"source"] : nil;
  if (![object[@"ok"] boolValue] || ![productType isKindOfClass:NSString.class] || productType.length == 0 ||
      ![modelString isKindOfClass:NSString.class] || modelString.length == 0 ||
      ![@[@"per-app", @"global", @"legacy"] containsObject:profileSource]) return nil;
  if (source) *source = profileSource;
  // Core now returns a key-filtered, Bundle-ID-scoped profile. Keep the full
  // response so this fallback preserves numeric test values as well as model IDs.
  return profile;
}

static NSDictionary *FetchHookProfileFromHelper(NSString *bundleID, NSString **source) {
  int fd = socket(AF_UNIX, SOCK_STREAM, 0);
  if (fd < 0) return nil;
  struct timeval timeout = {.tv_sec = 0, .tv_usec = 400000};
  setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, sizeof(timeout));
  setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof(timeout));
  struct sockaddr_un address = {0};
  address.sun_family = AF_UNIX;
  strlcpy(address.sun_path, "/var/run/com.idevelab.maintenance.sock", sizeof(address.sun_path));
  if (connect(fd, (struct sockaddr *)&address, sizeof(address)) != 0) { close(fd); return nil; }

  NSDictionary *payload = @{ @"action": @"hook-profile", @"bundleID": bundleID ?: @"" };
  NSMutableData *request = [[NSJSONSerialization dataWithJSONObject:payload options:0 error:nil] mutableCopy];
  if (!request) { close(fd); return nil; }
  const uint8_t newline = '\n';
  [request appendBytes:&newline length:1];
  const uint8_t *bytes = request.bytes;
  size_t offset = 0;
  while (offset < request.length) {
    ssize_t sent = send(fd, bytes + offset, request.length - offset, 0);
    if (sent < 0 && errno == EINTR) continue;
    if (sent <= 0) { close(fd); return nil; }
    offset += (size_t)sent;
  }

  NSMutableData *response = [NSMutableData data];
  uint8_t buffer[2048];
  BOOL complete = NO;
  while (response.length < 16384 && !complete) {
    ssize_t count = recv(fd, buffer, sizeof(buffer), 0);
    if (count < 0 && errno == EINTR) continue;
    if (count <= 0) break;
    uint8_t *lineEnd = memchr(buffer, '\n', (size_t)count);
    size_t appendCount = lineEnd ? (size_t)(lineEnd - buffer) : (size_t)count;
    [response appendBytes:buffer length:appendCount];
    complete = lineEnd != NULL;
  }
  close(fd);
  NSDictionary *object = complete ? [NSJSONSerialization JSONObjectWithData:response options:NSJSONReadingFragmentsAllowed error:nil] : nil;
  NSDictionary *profile = [object isKindOfClass:NSDictionary.class] ? object[@"profile"] : nil;
  NSString *profileSource = [object isKindOfClass:NSDictionary.class] ? object[@"source"] : nil;
  if (![object[@"ok"] boolValue] || ![object[@"bundleIdentifier"] isEqualToString:bundleID] ||
      ![profile isKindOfClass:NSDictionary.class] || ![@[@"per-app", @"global", @"legacy"] containsObject:profileSource]) return nil;
  if (source) *source = profileSource;
  return profile;
}

static NSMutableDictionary *PrepareHookProfile(NSDictionary *profile) {
  if (![profile isKindOfClass:NSDictionary.class]) return nil;
  NSMutableDictionary *prepared = [profile mutableCopy];
  NSString *deviceID = [prepared[@"UniqueDeviceID"] isKindOfClass:NSString.class] ? prepared[@"UniqueDeviceID"] : nil;
  if (deviceID) {
    CFDataRef bytes = APCopyDataFromHexString((__bridge CFStringRef)deviceID);
    if (!bytes) { [prepared release]; return nil; }
    if (PreferenceBooleanIsTrue(profile, @"UniqueDeviceIDData"))
      prepared[@"UniqueDeviceIDData"] = [NSData dataWithBytes:CFDataGetBytePtr(bytes) length:(NSUInteger)CFDataGetLength(bytes)];
    else
      [prepared removeObjectForKey:@"UniqueDeviceIDData"];
    CFRelease(bytes);
  }
  for (NSArray *mapping in @[
      @[@"WifiAddressData", @"WifiAddress"],
      @[@"BluetoothAddressData", @"BluetoothAddress"]
  ]) {
    NSString *dataKey = mapping[0], *addressKey = mapping[1];
    if (!PreferenceBooleanIsTrue(profile, dataKey)) {
      [prepared removeObjectForKey:dataKey];
      continue;
    }
    NSString *mac = [prepared[addressKey] isKindOfClass:NSString.class] ? prepared[addressKey] : nil;
    mac = [[mac stringByReplacingOccurrencesOfString:@":" withString:@""] copy];
    NSData *data = mac ? dataFromHexString(mac) : nil;
    [mac release];
    if (data) prepared[dataKey] = data;
    else [prepared removeObjectForKey:dataKey];
  }
  return prepared;
}

void initPrefFile(){
  // Primary Rootless preference path shared with the manager and package layout.
  static NSString* kPref = @"/var/mobile/Library/Preferences/com.modhw.ios.devices.plist";
  static NSString* profileRoot = @"/var/mobile/Library/Preferences/com.modhw.ios.profiles";
  // Keep the original temporary path as a compatibility fallback for existing setups.
  static NSString* legacyPref = @"/tmp/devices.plist";
  NSString *bundleID = [[NSBundle mainBundle] bundleIdentifier];
  NSString *profilePref = nil;
  NSCharacterSet *invalidBundleChars = [[NSCharacterSet characterSetWithCharactersInString:@"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-"] invertedSet];
  if ([bundleID isKindOfClass:[NSString class]] && bundleID.length > 0 &&
      [bundleID rangeOfCharacterFromSet:invalidBundleChars].location == NSNotFound &&
      ![bundleID hasPrefix:@"."] && [bundleID rangeOfString:@".."].location == NSNotFound &&
      ![bundleID hasSuffix:@"."]) {
    profilePref = [[profileRoot stringByAppendingPathComponent:bundleID] stringByAppendingPathExtension:@"plist"];
  }
  NSString *selectedPref = (profilePref && [[NSFileManager defaultManager] fileExistsAtPath:profilePref])
      ? profilePref : ([[NSFileManager defaultManager] fileExistsAtPath:kPref] ? kPref : legacyPref);
  if (profilePref != nil && [selectedPref isEqualToString:profilePref]) gModHWConfigSource = @"per-app";
  else if ([selectedPref isEqualToString:kPref]) gModHWConfigSource = @"global";
  else gModHWConfigSource = @"legacy";
  gModHWConfigLoaded = NO;
  NSLog(@"[mod_hw] Loading configuration from %@.", [selectedPref isEqualToString:profilePref] ? @"per-app profile" : ([selectedPref isEqualToString:kPref] ? @"global profile" : @"legacy fallback"));
  if (cf_device != nil) [cf_device release];
  NSDictionary *diskProfile = [NSDictionary dictionaryWithContentsOfFile:selectedPref];
  NSMutableDictionary *prepared = PrepareHookProfile(diskProfile);
  NSString *resolvedSource = gModHWConfigSource;
  BOOL hasUniqueDeviceID = [prepared[@"UniqueDeviceID"] isKindOfClass:NSString.class];

  // Sandboxed target apps cannot read the root-owned shared preference files.
  // The helper authenticates this process and returns only its matching profile.
  if ([resolvedSource isEqualToString:@"legacy"] || !hasUniqueDeviceID) {
    NSString *helperSource = nil;
    NSDictionary *helperProfile = FetchHookProfileFromHelper(bundleID, &helperSource);
    NSMutableDictionary *helperPrepared = PrepareHookProfile(helperProfile);
    if ([helperPrepared[@"UniqueDeviceID"] isKindOfClass:NSString.class]) {
      [prepared release];
      prepared = helperPrepared;
      helperPrepared = nil;
      resolvedSource = helperSource ?: resolvedSource;
      hasUniqueDeviceID = YES;
      NSLog(@"[mod_hw] Loaded complete profile for %@ through the authenticated helper (%@).", bundleID, resolvedSource);
    }
    [helperPrepared release];
  }

  cf_device = prepared ?: [[NSMutableDictionary alloc] init];
  gModHWConfigSource = resolvedSource ?: @"none";
  hasUniqueDeviceID = [cf_device[@"UniqueDeviceID"] isKindOfClass:NSString.class];
  BOOL hasModelProfile = [cf_device[@"ProductType"] isKindOfClass:NSString.class] &&
                         [cf_device[@"HWModelStr"] isKindOfClass:NSString.class];
  gModHWConfigLoaded = (cf_device != nil && cf_device.count > 0 && (hasUniqueDeviceID || hasModelProfile));
  // Compatibility fallback for a missing helper response. Current Core returns
  // the complete key-filtered profile, including metrics and location fields.
  if ([gModHWConfigSource isEqualToString:@"legacy"] || !hasModelProfile) {
    NSString *coreSource = nil;
    NSDictionary *modelProfile = FetchHookModelFromCore(bundleID, &coreSource);
    if (modelProfile) {
      [cf_device addEntriesFromDictionary:modelProfile];
      gModHWConfigSource = coreSource ?: @"per-app";
      hasModelProfile = YES;
      gModHWConfigLoaded = YES;
      NSLog(@"[mod_hw] Loaded model fields from local Core (%@).", gModHWConfigSource);
    }
  }
  // if (![cf_device count]) {
  //   NSLog(@"cf_device init failed.");
  // }
  // else{
  //   NSLog(@"cf_device init ok:%@.",cf_device);
  // }
}

static void WriteModHWRuntimeStatus(NSString *phase) {
  @autoreleasepool {
    NSString *bundleID = [[NSBundle mainBundle] bundleIdentifier] ?: @"";
    NSString *cache = [[NSHomeDirectory() stringByAppendingPathComponent:@"Library"] stringByAppendingPathComponent:@"Caches"];
    NSError *directoryError = nil;
    [[NSFileManager defaultManager] createDirectoryAtPath:cache
                              withIntermediateDirectories:YES
                                               attributes:@{NSFilePosixPermissions: @0700}
                                                    error:&directoryError];
    if (directoryError != nil) {
      NSLog(@"[mod_hw] Cannot create Hook status directory: %@.", directoryError.localizedDescription);
      return;
    }
    NSMutableDictionary *status = [[@{
      @"bundleIdentifier": bundleID,
      @"configSource": gModHWConfigSource ?: @"none",
      @"configLoaded": @(gModHWConfigLoaded),
      @"phase": phase ?: @"unknown",
      @"mgCopyAnswerInstalled": @(gModHWMGCopyAnswerInstalled),
      @"mgCopyMultipleAnswersInstalled": @(gModHWMGCopyMultipleAnswersInstalled),
      @"sysctlByNameInstalled": @(gModHWSysctlByNameInstalled),
      @"fieldTests": gModHWFieldTests ?: @{},
      @"fieldTestsPending": @(gModHWFieldTestsPending),
      @"processID": @(getpid()),
      @"timestamp": [NSDate date]
    } mutableCopy] autorelease];
    if ([gModHWKeychainCleanupStatus isKindOfClass:NSDictionary.class])
      status[@"keychainCleanup"] = gModHWKeychainCleanupStatus;
    NSString *statusPath = [cache stringByAppendingPathComponent:@".modhw-hook-status.plist"];
    if (![status writeToFile:statusPath atomically:YES] || chmod(statusPath.fileSystemRepresentation, 0600) != 0) {
      NSLog(@"[mod_hw] Cannot persist Hook runtime status for %@.", bundleID);
    }
    // App sandbox containers are not readable by the Root Helper on current iOS.
    // Send only diagnostic flags to the loopback Core, which stores them in a
    // mobile-owned shared directory that the helper can safely read.
    if (bundleID.length > 0 && [bundleID rangeOfCharacterFromSet:
        [[NSCharacterSet characterSetWithCharactersInString:@"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-"] invertedSet]].location == NSNotFound) {
      int reportAttempts = [gModHWKeychainCleanupStatus isKindOfClass:NSDictionary.class] ? 8 : 1;
      for (int reportAttempt = 0; reportAttempt < reportAttempts; ++reportAttempt) {
      int fd = socket(AF_INET, SOCK_STREAM, 0);
      BOOL reportSent = NO;
      if (fd >= 0) {
        struct timeval timeout = {.tv_sec = 0, .tv_usec = 250000};
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &timeout, sizeof(timeout));
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, sizeof(timeout));
        struct sockaddr_in address = {0};
        address.sin_len = sizeof(address);
        address.sin_family = AF_INET;
        address.sin_port = htons(18081);
        address.sin_addr.s_addr = htonl(INADDR_LOOPBACK);
        if (connect(fd, (struct sockaddr *)&address, sizeof(address)) == 0) {
          NSMutableArray<NSString *> *testTokens = [NSMutableArray array];
          for (NSString *key in [[gModHWFieldTests allKeys] sortedArrayUsingSelector:@selector(compare:)]) {
            NSString *result = gModHWFieldTests[key];
            if ([result isEqualToString:@"pass"] || [result isEqualToString:@"fail"] ||
                [result isEqualToString:@"unavailable"] || [result isEqualToString:@"no-answer"] ||
                [result isEqualToString:@"type-mismatch"] || [result isEqualToString:@"value-mismatch"] ||
                [result isEqualToString:@"partial"])
              [testTokens addObject:[NSString stringWithFormat:@"%@:%@", key, result]];
          }
          NSString *fieldTests = [testTokens componentsJoinedByString:@","];
          NSString *encodedTests = [fieldTests stringByAddingPercentEncodingWithAllowedCharacters:NSCharacterSet.URLQueryAllowedCharacterSet] ?: @"";
          NSString *keychainReport = @"";
          NSString *keychainDetail = @"";
          if ([gModHWKeychainCleanupStatus isKindOfClass:NSDictionary.class]) {
            NSString *requestID = gModHWKeychainCleanupStatus[@"requestID"];
            NSNumber *success = gModHWKeychainCleanupStatus[@"success"];
            NSNumber *keychainSuccess = gModHWKeychainCleanupStatus[@"keychainCleanupSuccess"];
            NSNumber *matchedCount = gModHWKeychainCleanupStatus[@"matchedItemCount"];
            NSNumber *remainingCount = gModHWKeychainCleanupStatus[@"remainingItemCount"];
            NSNumber *appGroupsSuccess = gModHWKeychainCleanupStatus[@"appGroupCleanupSuccess"];
            NSNumber *appGroupCount = gModHWKeychainCleanupStatus[@"appGroupContainerCount"];
            NSNumber *appGroupRemaining = gModHWKeychainCleanupStatus[@"appGroupRemainingCount"];
            NSString *failureReason = [gModHWKeychainCleanupStatus[@"failureReason"] isKindOfClass:NSString.class]
                ? gModHWKeychainCleanupStatus[@"failureReason"] : @"";
            NSMutableCharacterSet *detailAllowed = [NSCharacterSet.URLQueryAllowedCharacterSet mutableCopy];
            [detailAllowed removeCharactersInString:@"&=+#?%"];
            keychainDetail = [failureReason stringByAddingPercentEncodingWithAllowedCharacters:detailAllowed] ?: @"";
            [detailAllowed release];
            if (IsValidKeychainCleanupRequestID(requestID) && [success respondsToSelector:@selector(boolValue)])
              keychainReport = [NSString stringWithFormat:@"%@-%d-%d-%lu-%lu-%d-%lu-%lu", requestID, [success boolValue],
                  [keychainSuccess respondsToSelector:@selector(boolValue)] ? [keychainSuccess boolValue] : 0,
                  (unsigned long)([matchedCount respondsToSelector:@selector(unsignedIntegerValue)] ? [matchedCount unsignedIntegerValue] : 0),
                  (unsigned long)([remainingCount respondsToSelector:@selector(unsignedIntegerValue)] ? [remainingCount unsignedIntegerValue] : 0),
                  [appGroupsSuccess respondsToSelector:@selector(boolValue)] ? [appGroupsSuccess boolValue] : 0,
                  (unsigned long)([appGroupCount respondsToSelector:@selector(unsignedIntegerValue)] ? [appGroupCount unsignedIntegerValue] : 0),
                  (unsigned long)([appGroupRemaining respondsToSelector:@selector(unsignedIntegerValue)] ? [appGroupRemaining unsignedIntegerValue] : 0)];
          }
          NSString *target = [NSString stringWithFormat:
              @"/hook-report?bundleID=%@&phase=%@&source=%@&loaded=%d&mg=%d&multiple=%d&sysctlByName=%d&pid=%d&timestamp=%.0f&fieldTestsPending=%d&fieldTests=%@&keychain=%@&keychainDetail=%@",
              bundleID, phase ?: @"unknown", gModHWConfigSource ?: @"none",
              gModHWConfigLoaded, gModHWMGCopyAnswerInstalled,
              gModHWMGCopyMultipleAnswersInstalled, gModHWSysctlByNameInstalled,
              getpid(), [NSDate date].timeIntervalSince1970, gModHWFieldTestsPending,
              encodedTests, keychainReport, keychainDetail];
          NSString *request = [NSString stringWithFormat:@"GET %@ HTTP/1.1\r\nHost: 127.0.0.1\r\nConnection: close\r\n\r\n", target];
          const char *bytes = request.UTF8String;
          size_t remaining = strlen(bytes);
          size_t requestLength = remaining;
          while (remaining > 0) {
            ssize_t sent = send(fd, bytes, remaining, 0);
            if (sent < 0 && errno == EINTR) continue;
            if (sent <= 0) break;
            bytes += sent;
            remaining -= (size_t)sent;
          }
          char response[256] = {0};
          ssize_t received = remaining == 0 ? recv(fd, response, sizeof(response) - 1, 0) : -1;
          reportSent = (remaining == 0 && requestLength > 0 && received > 0 && strstr(response, " 200 ") != NULL);
        }
        close(fd);
      }
      if (reportSent) break;
      if (reportAttempt + 1 < reportAttempts) usleep(250000);
      }
    }
  }
}
//////////////////////////////////////////////////////////
//IMEI/WifiAddress
//////////////////////////////////////////////////////////
#define HOOK_IOKIT(RET, ...) HOOK_FUNCTION(RET, /System/Library/Frameworks/IOKit.framework/Versions/A/IOKit, __VA_ARGS__)
HOOK_IOKIT(CFTypeRef,IORegistryEntrySearchCFProperty,
           io_registry_entry_t entry,
           const io_name_t plane,
           CFStringRef key,
           CFAllocatorRef allocator,
           IOOptionBits options){
  CFTypeRef rv = _IORegistryEntrySearchCFProperty(entry,plane,
                                                    key,allocator,options);
  // NSLog(@"%s:hook_iokit: %@-%@",__func__,key,rv);
  if (key!=nil&&(CFStringGetLength(key)>0)) {
    unsigned int mask = NSCaseInsensitiveSearch;
    NSString *key_str = (__bridge NSString*)key;
    if([key_str compare:@"IOPlatformSerialNumber" options:mask]==NSOrderedSame){
      NSString* SerialNumber = [[NSString alloc] init];
      SerialNumber = [cf_device objectForKey:@"SerialNumber"];
      if (SerialNumber!=nil&&(GetIdLength(SerialNumber)>0)&&IsCFString(SerialNumber)) {
        // NSLog(@"%s:hook_iokit: %@-%@",__func__,key,result);
        return CFStringCreateCopy(kCFAllocatorDefault,(__bridge CFStringRef)SerialNumber);
      }
    }
    if ([key_str compare:@"device-imei" options:mask]==NSOrderedSame) {
      NSString* ss1 = @"InternationalMobileEquipmentIdentity";
      CFTypeRef imei = [cf_device objectForKey:ss1];
      if (imei!=nil&&(GetIdLength(imei)>0)&&IsCFString(imei)) {
        // NSLog(@"%s:hook_iokit: %@-%@",__func__,key,rv);
        return CFStringCreateCopy(kCFAllocatorDefault,(__bridge CFStringRef)imei);
      }
    }
    if ([key_str compare:@"local-mac-address" options:mask]==NSOrderedSame) {
      NSString* mac = (NSString*)[cf_device objectForKey:@"BluetoothAddress"];
      if (mac!=nil&&([mac length]>0)) {
        mac = [mac stringByReplacingOccurrencesOfString:@":" withString:@""];
        NSData* data = dataFromHexString(mac);
        // NSLog(@"%s:hook_iokit: %@-%@",__func__,key,rv);
        if (data != nil) return CFDataCreate(NULL, [data bytes],[data length]);
      }
    }
    if ([key_str compare:@"product-id" options:mask]==NSOrderedSame) {
      NSString* mac = (NSString*)[cf_device objectForKey:@"ProductId"];
      if (mac!=nil&&([mac length]>0)) {
        NSData* data = dataFromHexString(mac);
        // NSLog(@"%s:hook_iokit: %@-%@",__func__,key,rv);
        if (data != nil) return CFDataCreate(NULL, [data bytes],[data length]);
      }
    }
    if ([key_str compare:@"unique-chip-id" options:mask]==NSOrderedSame) {
      NSString* mac = (NSString*)[cf_device objectForKey:@"UniqueChipId"];
      if (mac!=nil&&([mac length]>0)) {
        NSData* data = dataFromHexString(mac);
        // NSLog(@"%s:hook_iokit: %@-%@",__func__,key,rv);
        if (data != nil) return CFDataCreate(NULL, [data bytes],[data length]);
      }
    }
    // NSLog(@"%s:hook_iokit: %@-%@",__func__,key,rv);
  }
  return rv;
}
//////////////////////////////////////////////////////////
//SerialNumber/WifiAddress/BluetoothAddress
//////////////////////////////////////////////////////////
HOOK_IOKIT(CFTypeRef,IORegistryEntryCreateCFProperty,
           io_registry_entry_t entry,
           CFStringRef key,
           CFAllocatorRef allocator,
           IOOptionBits options){
  CFTypeRef original = _IORegistryEntryCreateCFProperty(entry, key, allocator, options);
  if (key == NULL || CFGetTypeID(key) != CFStringGetTypeID()) return original;

  NSString *field = nil;
  BOOL wantsString = NO;
  if (CFStringCompare(key, CFSTR("IOPlatformSerialNumber"), kCFCompareCaseInsensitive) == kCFCompareEqualTo) {
    field = @"SerialNumber";
    wantsString = YES;
  } else if (CFStringCompare(key, CFSTR("device-imei"), kCFCompareCaseInsensitive) == kCFCompareEqualTo) {
    field = @"InternationalMobileEquipmentIdentity";
    wantsString = YES;
  } else if (CFStringCompare(key, CFSTR("IOMacAddress"), kCFCompareCaseInsensitive) == kCFCompareEqualTo ||
             CFStringCompare(key, CFSTR("mac-address-wifi"), kCFCompareCaseInsensitive) == kCFCompareEqualTo) {
    field = @"WifiAddress";
  } else if (CFStringCompare(key, CFSTR("local-mac-address"), kCFCompareCaseInsensitive) == kCFCompareEqualTo ||
             CFStringCompare(key, CFSTR("mac-address-bluetooth"), kCFCompareCaseInsensitive) == kCFCompareEqualTo) {
    field = @"BluetoothAddress";
  } else if (CFStringCompare(key, CFSTR("product-id"), kCFCompareCaseInsensitive) == kCFCompareEqualTo) {
    field = @"ProductId";
  } else if (CFStringCompare(key, CFSTR("unique-chip-id"), kCFCompareCaseInsensitive) == kCFCompareEqualTo) {
    field = @"UniqueChipId";
  }

  id configured = field ? cf_device[field] : nil;
  CFTypeRef replacement = NULL;
  if ([configured isKindOfClass:NSString.class] && [configured length] > 0) {
    if (wantsString) {
      replacement = CFStringCreateCopy(kCFAllocatorDefault, (__bridge CFStringRef)configured);
    } else {
      NSString *compact = [[configured stringByReplacingOccurrencesOfString:@":" withString:@""] copy];
      NSData *bytes = dataFromHexString(compact);
      [compact release];
      if (bytes.length > 0) replacement = CFDataCreate(kCFAllocatorDefault, bytes.bytes, (CFIndex)bytes.length);
    }
  }

  // CreateCFProperty follows the Create ownership rule. A matching configured
  // value must also work when iOS no longer exposes the original property.
  if (replacement != NULL) {
    if (original != NULL) CFRelease(original);
    return replacement;
  }
  return original;
}
// static void(*orig_CTServerConnectionCopyMobileEquipmentInfo)(struct CTResult* result, CTServerConnectionRef conn, CFMutableDictionaryRef* dicts) = NULL;
// static void replace_CTServerConnectionCopyMobileEquipmentInfo(struct CTResult* result, CTServerConnectionRef conn, CFMutableDictionaryRef* dicts){
//   @autoreleasepool {
//     NSLog(@"hook_CTServerConnectionCopyMobileEquipmentInfo");
//     orig_CTServerConnectionCopyMobileEquipmentInfo(result, conn, dicts);
//   }
// }
// static void HookCoreTelephony(){
//   void *lib1 = dlopen("/System/Library/Frameworks/CoreTelephony.framework/CoreTelephony", RTLD_NOW);
//   void* ptr = dlsym(lib1, "_CTServerConnectionCopyMobileEquipmentInfo");
//   if (ptr!=NULL) {
//     // NSLog(@"_CTServerConnectionCopyMobileEquipmentInfo found:%p",ptr);
//     CallMSHookFunction((void*)ptr, (void*)replace_CTServerConnectionCopyMobileEquipmentInfo, (void**)&orig_CTServerConnectionCopyMobileEquipmentInfo);
//     if (orig_CTServerConnectionCopyMobileEquipmentInfo != NULL) {
//       // NSLog(@"Hook_CTServerConnectionCopyMobileEquipmentInfo success.");
//     }
//     return;
//   }
//   else{
//     // NSLog(@"_CTServerConnectionCopyMobileEquipmentInfo failed:%p",ptr);
//     return;
//   }
// }
// HOOK_MESSAGE(id,AADeviceInfo,appleIDClientIdentifier){
//   NSString* ss1 = @"appleIDClientIdentifier";
//   id aaa = [cf_device objectForKey:ss1];
//   if (aaa==nil) {
//     return _AADeviceInfo_appleIDClientIdentifier(self,sel);
//   }
//   return aaa;
// }
//////////////////////////////////////////////////////////
//DeviceDataFilter
//////////////////////////////////////////////////////////
static CFTypeRef (*HookNextMGCopyAnswer)(CFTypeRef prop,uint32_t *outTypeCode);
static CFTypeRef (*HookMGCopyAnswer)(CFTypeRef prop);
static CFTypeRef ChooseCallHookedMGCopyAnswer(CFTypeRef prop,uint32_t *outTypeCode,bool is_show){
  CFTypeRef result = nil;
  if (HookNextMGCopyAnswer != NULL) {
    result = HookNextMGCopyAnswer(prop,outTypeCode);
    if (is_show) {
      NSLog(@"hook_FN_MGCopyAnswer_prop_arm64:%@---value:%@",
            prop,result);
      if (result != nil) {
        NSLog(@"hook_FN_MGCopyAnswer_prop_arm64:%@---value:%@-type:%s",
              prop,result,object_getClassName(result));
      }
    }
  }
  else if (HookMGCopyAnswer != NULL) {
    result = HookMGCopyAnswer(prop);
    if (is_show) {
      NSLog(@"hook_FN_MGCopyAnswer_prop_armv7:%@---value:%@",
            prop,result);
      if (result != nil) {
        NSLog(@"hook_FN_MGCopyAnswer_prop_armv7:%@---value:%@-type:%s",
              prop,result,object_getClassName(result));
      }
    }
  }
  return result;
}
static CFTypeRef DeviceDataFilter(CFTypeRef prop,uint32_t *outTypeCode){
  CFTypeRef return_value = nil;
  return_value = ChooseCallHookedMGCopyAnswer(prop, outTypeCode, false);
  // NSLog(@"hook_key_no:%@=%@",prop, return_value);
  if (prop == NULL || CFGetTypeID(prop) != CFStringGetTypeID()) return return_value;
  CFStringRef pkey = CFStringCreateCopy(kCFAllocatorDefault, prop);
  NSString* key = (NSString*)CFBridgingRelease(pkey);
  if (![key isKindOfClass:NSString.class]) return return_value;
  id aaaaa = [cf_device objectForKey:key];
  if (aaaaa == nil) {
    for (int i = 0; keyMappingTable[i].obfuscatedKey != NULL; ++i) {
      if (!strcmp(keyMappingTable[i].obfuscatedKey, key.UTF8String) && keyMappingTable[i].key!=NULL) {
        key = [NSString stringWithUTF8String:keyMappingTable[i].key];
        break;
      }
    }
    aaaaa = [cf_device objectForKey:key];
    if (aaaaa == nil) {
      // NSLog(@"hook_key_no:%@=%@:%s=%@",prop, return_value, object_getClassName(return_value));
      return return_value;
    }
  }
  // Some identifier answers are intentionally unavailable from the system
  // on modern iOS. A configured answer must still be usable in that case.
  if (return_value == nil) return CFBridgingRetain(aaaaa);
  if (CFGetTypeID(return_value) != CFGetTypeID((__bridge CFTypeRef)aaaaa)){
    // NSLog(@"hook_key_except:%@=%@:%s=%s",prop, return_value, object_getClassName(return_value), object_getClassName(aaaaa));
    return return_value;
  }
  // NSLog(@"hook_key_to:%@=%@:%@", prop, return_value, aaaaa);
  // NSLog(@"hook_key_to:%@=%@:%s=%s", prop, return_value, object_getClassName(return_value), object_getClassName(CFBridgingRetain(aaaaa)));
  CFRelease(return_value);
  return CFBridgingRetain(aaaaa);
}
static CFTypeRef FN_NextMGCopyAnswer(CFTypeRef prop, uint32_t *outTypeCode){
  @autoreleasepool {
    CFTypeRef result;
    if (prop == NULL || prop == nil) {
      result = HookNextMGCopyAnswer(prop, outTypeCode);
    }
    else{
      result = DeviceDataFilter(prop, outTypeCode);
    }
    return result;
  }
}
static CFTypeRef FN_MGCopyAnswer(CFTypeRef prop){
  @autoreleasepool {
    CFTypeRef result;
    if (prop == NULL || prop == nil) {
      result = HookMGCopyAnswer(prop);
    }
    else{
      result = DeviceDataFilter(prop, NULL);
    }
    return result;
  }
}
//sftp://127.0.0.1:2222/private/var/containers/Shared/SystemGroup/systemgroup.com.apple.mobilegestaltcache/Library/Caches/com.apple.MobileGestalt.plist
//////////////////////////////////////////////////////////
//MGCopyAnswer
//////////////////////////////////////////////////////////
static void MGCopyAnswerHookImpl(const void* mg_copy_answer_addr){
  HookMGCopyAnswer = NULL;
  HookNextMGCopyAnswer = NULL;
  if (mg_copy_answer_addr == NULL) {
    NSLog(@"[mod_hw] MGCopyAnswer symbol address is null.");
    return;
  }
  if (IsArm64()) {
    // On ARM64 the exported MGCopyAnswer entry is a short thunk. Do not
    // blindly hook +8: newer iOS builds branch to the internal routine at
    // a branch-relative address. Decode the actual B immediate instead.
    const uint8_t *readableEntry = (const uint8_t *)MGSymbolReadable((void *)mg_copy_answer_addr);
    if (readableEntry == NULL) {
      NSLog(@"[mod_hw] MGCopyAnswer entry cannot be PAC-stripped.");
      return;
    }
    uint32_t firstInstruction = 0, branchInstruction = 0;
    memcpy(&firstInstruction, readableEntry, sizeof(firstInstruction));
    memcpy(&branchInstruction, readableEntry + 4, sizeof(branchInstruction));
    if (firstInstruction != 0xD2800001 ||
        (branchInstruction & 0xFC000000) != 0x14000000) {
      // A newer MobileGestalt may expose a different entry sequence. Hook
      // the exported function itself when the known internal thunk is absent.
      CallMSHookFunction((void *)mg_copy_answer_addr, (void *)FN_MGCopyAnswer, (void **)&HookMGCopyAnswer);
      gModHWMGCopyAnswerInstalled = (HookMGCopyAnswer != NULL);
      NSLog(@"[mod_hw] MGCopyAnswer exported entry hook %@ (first=0x%08x branch=0x%08x).",
            gModHWMGCopyAnswerInstalled ? @"installed" : @"failed", firstInstruction, branchInstruction);
      return;
    }
    int64_t immediate26 = (int64_t)(branchInstruction & 0x03FFFFFF);
    if (immediate26 & 0x02000000) immediate26 -= 0x04000000;
    intptr_t branchOffset = (intptr_t)(immediate26 * 4);
    void *internalAddress = (void *)(readableEntry + 4 + branchOffset);
    NSLog(@"[mod_hw] MGCopyAnswer internal target resolved at %p (offset=%ld).",
          internalAddress, (long)branchOffset);
    CallMSHookFunction(MGSymbolCallable(internalAddress), (void *)FN_NextMGCopyAnswer, (void **)&HookNextMGCopyAnswer);
    gModHWMGCopyAnswerInstalled = (HookNextMGCopyAnswer != NULL);
    if (HookNextMGCopyAnswer == NULL) {
      NSLog(@"[mod_hw] MGCopyAnswer internal hook installation failed.");
    } else {
      NSLog(@"[mod_hw] MGCopyAnswer internal hook installed.");
    }
  } else {
    CallMSHookFunction((void *)mg_copy_answer_addr, (void *)FN_MGCopyAnswer, (void **)&HookMGCopyAnswer);
    gModHWMGCopyAnswerInstalled = (HookMGCopyAnswer != NULL);
    if (HookMGCopyAnswer == NULL) NSLog(@"[mod_hw] 32-bit MGCopyAnswer hook installation failed.");
    else NSLog(@"[mod_hw] 32-bit MGCopyAnswer hook installed.");
  }
}

static void HookerForMGCopyAnswer(){
  const char* name = "MGCopyAnswer";
  void *lib1 = dlopen("/usr/lib/libMobileGestalt.dylib", RTLD_NOW);
  MSImageRef image = CallMSGetImageByName("/usr/lib/libMobileGestalt.dylib");
  const void* ptr = CallMSFindSymbol(image, name);
  if (!ptr) {
    ptr = dlsym(lib1, "MGCopyAnswer");
  }
  if (!ptr) {
    ptr = CallMSFindSymbol(image, "_MGCopyAnswer");
    if (!ptr) {
      ptr = CallMSFindSymbol(NULL, "_MGCopyAnswer");
    }
  }
  if (ptr!=NULL) {
    // NSLog(@"MGCopyAnswer found:%p",ptr);
    MGCopyAnswerHookImpl(ptr);
    return;
  }
  else{
    NSLog(@"MGCopyAnswer failed:%p",ptr);
    return;
  }
}
//////////////////////////////////////////////////////////
//MGCopyMultipleAnswers
//////////////////////////////////////////////////////////
static CFPropertyListRef (*HookMGCopyMultipleAnswers)(CFArrayRef questions, int unknown0);
static CFPropertyListRef FnMGCopyMultipleAnswers(CFArrayRef questions, int unknown0){
  CFPropertyListRef original = HookMGCopyMultipleAnswers(questions, unknown0);
  if (original == NULL || questions == NULL ||
      CFGetTypeID(original) != CFDictionaryGetTypeID() ||
      CFGetTypeID(questions) != CFArrayGetTypeID()) {
    return original;
  }

  CFMutableDictionaryRef modified = CFDictionaryCreateMutableCopy(
      kCFAllocatorDefault, 0, (CFDictionaryRef)original);
  if (modified == NULL) return original;

  BOOL changed = NO;
  CFIndex count = CFArrayGetCount(questions);
  for (CFIndex index = 0; index < count; index++) {
    CFTypeRef key = CFArrayGetValueAtIndex(questions, index);
    if (key == NULL || CFGetTypeID(key) != CFStringGetTypeID()) continue;

    CFTypeRef replacement = DeviceDataFilter(key, NULL);
    if (replacement == NULL) continue;
    CFTypeRef previous = CFDictionaryGetValue((CFDictionaryRef)original, key);
    if (previous == NULL || !CFEqual(previous, replacement)) {
      CFDictionarySetValue(modified, key, replacement);
      changed = YES;
    }
    CFRelease(replacement);
  }

  if (!changed) {
    CFRelease(modified);
    return original;
  }
  CFRelease(original);
  return modified;
}

static void MGCopyMultipleAnswersImpl(const void* ptr){
  HookMGCopyMultipleAnswers = NULL;
  CallMSHookFunction((void*)((unsigned long)ptr), (void*)FnMGCopyMultipleAnswers, (void**)&HookMGCopyMultipleAnswers);
  gModHWMGCopyMultipleAnswersInstalled = (HookMGCopyMultipleAnswers != NULL);
  if(HookMGCopyMultipleAnswers!=NULL){
    // NSLog(@"HookMGCopyMultipleAnswers success.");
  }
  else{
    NSLog(@"HookMGCopyMultipleAnswers failed.");
  }
}

static void HookerForMGCopyMultipleAnswers(){
  const char *name = "_MGCopyMultipleAnswers";
  MSImageRef image = CallMSGetImageByName("/usr/lib/libMobileGestalt.dylib");
  void *library = dlopen("/usr/lib/libMobileGestalt.dylib", RTLD_NOW);
  const void *ptr = CallMSFindSymbol(image, name);
  if (ptr == NULL && library != NULL) ptr = dlsym(library, name);
  if (ptr == NULL) ptr = CallMSFindSymbol(NULL, name);
  if (ptr == NULL && library != NULL) ptr = dlsym(library, "MGCopyMultipleAnswers");
  if (ptr != NULL) {
    MGCopyMultipleAnswersImpl(ptr);
  } else {
    NSLog(@"[mod_hw] MGCopyMultipleAnswers symbol unavailable; single-answer Hook remains active.");
  }
}
//////////////////////////////////////////////////////////
//MGCopyAnswer/MGCopyMultipleAnswers
//////////////////////////////////////////////////////////
void MobileGestaltHooker(){
  @autoreleasepool {
    HookerForMGCopyAnswer();
    HookerForMGCopyMultipleAnswers();
  }
}
static char* MachineData = NULL;
static int MachineDataLen = 0;
static char* ModelData = NULL;
static int ModelDataLen = 0;
void initGlobalSysCtl() {
  if (MachineData == NULL || !MachineDataLen) {
    NSString* ProductType = [cf_device objectForKey:@"ProductType"];
    if (ProductType != nil) {
      MachineData = malloc(ProductType.length + 1);
      memset(MachineData, 0, ProductType.length + 1);
      strlcpy(MachineData, ProductType.UTF8String, ProductType.length + 1);
      MachineDataLen = ProductType.length + 1;
      // NSLog(@"hook_key_to1:%s:%@", MachineData, ProductType);
    }
  }
  if (ModelData == NULL || !ModelDataLen) {
    NSString* HWModelStr = [cf_device objectForKey:@"HWModelStr"];
    if (HWModelStr != nil) {
      ModelData = malloc(HWModelStr.length + 2);
      memset(ModelData, 0, HWModelStr.length + 2);
      strlcpy(ModelData, HWModelStr.UTF8String, HWModelStr.length + 1);
      ModelDataLen = HWModelStr.length + 1;
      // NSLog(@"hook_key_to1:%s:%@", ModelData, HWModelStr);
    }
  }
}
//////////////////////////////////////////////////////////
//sysctlbyname
//////////////////////////////////////////////////////////
static int (*orig_sysctlbyname)(const char *name, void *oldp, size_t *oldlenp, void *newp, size_t newlen) = NULL;
static int CopyModelValue(const char *value, size_t length, void *oldp, size_t *oldlenp) {
  if (oldp == NULL) {
    *oldlenp = length;
    return 0;
  }
  size_t capacity = *oldlenp;
  *oldlenp = length;
  if (capacity < length) {
    errno = ENOMEM;
    return -1;
  }
  memcpy(oldp, value, length);
  return 0;
}
static int CopyRawValue(const void *value, size_t length, void *oldp, size_t *oldlenp) {
  if (value == NULL || oldlenp == NULL) { errno = EINVAL; return -1; }
  if (oldp == NULL) { *oldlenp = length; return 0; }
  size_t capacity = *oldlenp;
  *oldlenp = length;
  if (capacity < length) { errno = ENOMEM; return -1; }
  memcpy(oldp, value, length);
  return 0;
}
static int replace_sysctlbyname(const char *name, void *oldp, size_t *oldlenp, void *newp, size_t newlen){
  if (name != NULL && oldlenp != NULL && newp == NULL) {
    if (strcmp(name, "hw.model") == 0 && ModelDataLen > 0)
      return CopyModelValue(ModelData, (size_t)ModelDataLen, oldp, oldlenp);
    if (strcmp(name, "hw.machine") == 0 && MachineDataLen > 0)
      return CopyModelValue(MachineData, (size_t)MachineDataLen, oldp, oldlenp);
    if (strcmp(name, "hw.memsize") == 0 && gModHWConfiguredMemoryBytes > 0)
      return CopyRawValue(&gModHWConfiguredMemoryBytes, sizeof(gModHWConfiguredMemoryBytes), oldp, oldlenp);
    if (strcmp(name, "kern.osproductversion") == 0 && [cf_device[@"ProductVersion"] isKindOfClass:NSString.class])
      return CopyModelValue([cf_device[@"ProductVersion"] UTF8String], [cf_device[@"ProductVersion"] lengthOfBytesUsingEncoding:NSUTF8StringEncoding] + 1, oldp, oldlenp);
    if (strcmp(name, "kern.osversion") == 0 && [cf_device[@"BuildVersion"] isKindOfClass:NSString.class])
      return CopyModelValue([cf_device[@"BuildVersion"] UTF8String], [cf_device[@"BuildVersion"] lengthOfBytesUsingEncoding:NSUTF8StringEncoding] + 1, oldp, oldlenp);
  }
  return orig_sysctlbyname(name, oldp, oldlenp, newp, newlen);
}

static void hook_sysctlbyname() {
  CallMSHookFunction((void*)sysctlbyname, (void*)replace_sysctlbyname, (void**)&orig_sysctlbyname);
  gModHWSysctlByNameInstalled = (orig_sysctlbyname != NULL);
}

static NSString *(*orig_UIDeviceSystemVersion)(id, SEL) = NULL;
static NSString *replace_UIDeviceSystemVersion(id self, SEL selector) {
  NSString *configured = [cf_device[@"ProductVersion"] isKindOfClass:NSString.class] ? cf_device[@"ProductVersion"] : nil;
  return configured ?: (orig_UIDeviceSystemVersion ? orig_UIDeviceSystemVersion(self, selector) : @"");
}

static NSOperatingSystemVersion (*orig_NSProcessInfoOperatingSystemVersion)(id, SEL) = NULL;
static NSOperatingSystemVersion replace_NSProcessInfoOperatingSystemVersion(id self, SEL selector) {
  NSString *configured = [cf_device[@"ProductVersion"] isKindOfClass:NSString.class] ? cf_device[@"ProductVersion"] : nil;
  if (configured.length > 0) {
    NSArray<NSString *> *parts = [configured componentsSeparatedByString:@"."];
    NSOperatingSystemVersion version = {0, 0, 0};
    if (parts.count > 0) version.majorVersion = parts[0].integerValue;
    if (parts.count > 1) version.minorVersion = parts[1].integerValue;
    if (parts.count > 2) version.patchVersion = parts[2].integerValue;
    return version;
  }
  return orig_NSProcessInfoOperatingSystemVersion ? orig_NSProcessInfoOperatingSystemVersion(self, selector) : (NSOperatingSystemVersion){0, 0, 0};
}

static void hook_operating_system_version_apis(void) {
  Class deviceClass = objc_getClass("UIDevice");
  Class processInfoClass = objc_getClass("NSProcessInfo");
  if (deviceClass != Nil)
    _HookMessage(deviceClass, "systemVersion", (void *)replace_UIDeviceSystemVersion, (void **)&orig_UIDeviceSystemVersion);
  if (processInfoClass != Nil)
    _HookMessage(processInfoClass, "operatingSystemVersion", (void *)replace_NSProcessInfoOperatingSystemVersion, (void **)&orig_NSProcessInfoOperatingSystemVersion);
  gModHWOSVersionHooksInstalled = orig_UIDeviceSystemVersion != NULL && orig_NSProcessInfoOperatingSystemVersion != NULL;
}

static float (*orig_UIDeviceBatteryLevel)(id, SEL) = NULL;
static float replace_UIDeviceBatteryLevel(id self, SEL selector) {
  NSNumber *configured = [cf_device[@"BatteryPercent"] isKindOfClass:NSNumber.class] ? cf_device[@"BatteryPercent"] : nil;
  if (configured) return configured.floatValue / 100.0f;
  return orig_UIDeviceBatteryLevel ? orig_UIDeviceBatteryLevel(self, selector) : -1.0f;
}

static uint64_t (*orig_NSProcessInfoPhysicalMemory)(id, SEL) = NULL;
static uint64_t replace_NSProcessInfoPhysicalMemory(id self, SEL selector) {
  if (gModHWConfiguredMemoryBytes > 0) return gModHWConfiguredMemoryBytes;
  return orig_NSProcessInfoPhysicalMemory ? orig_NSProcessInfoPhysicalMemory(self, selector) : 0;
}

static NSString *ConfiguredLocaleIdentifier(void) {
  NSString *language = [cf_device[@"Language"] isKindOfClass:NSString.class] ? cf_device[@"Language"] : nil;
  NSString *region = [cf_device[@"Region"] isKindOfClass:NSString.class] ? cf_device[@"Region"] : nil;
  if (language.length == 0 || region.length == 0) return nil;
  return [NSString stringWithFormat:@"%@_%@", language, region];
}

static id ConfiguredLocale(void) {
  NSString *identifier = ConfiguredLocaleIdentifier();
  return identifier ? [[[NSLocale alloc] initWithLocaleIdentifier:identifier] autorelease] : nil;
}

static id (*orig_NSLocaleCurrentLocale)(id, SEL) = NULL;
static id replace_NSLocaleCurrentLocale(id self, SEL selector) {
  id locale = ConfiguredLocale();
  return locale ?: (orig_NSLocaleCurrentLocale ? orig_NSLocaleCurrentLocale(self, selector) : nil);
}

static id (*orig_NSLocaleSystemLocale)(id, SEL) = NULL;
static id replace_NSLocaleSystemLocale(id self, SEL selector) {
  id locale = ConfiguredLocale();
  return locale ?: (orig_NSLocaleSystemLocale ? orig_NSLocaleSystemLocale(self, selector) : nil);
}

static id (*orig_NSLocaleAutoupdatingCurrentLocale)(id, SEL) = NULL;
static id replace_NSLocaleAutoupdatingCurrentLocale(id self, SEL selector) {
  id locale = ConfiguredLocale();
  return locale ?: (orig_NSLocaleAutoupdatingCurrentLocale ? orig_NSLocaleAutoupdatingCurrentLocale(self, selector) : nil);
}

static id (*orig_NSLocalePreferredLanguages)(id, SEL) = NULL;
static id replace_NSLocalePreferredLanguages(id self, SEL selector) {
  NSString *language = [cf_device[@"Language"] isKindOfClass:NSString.class] ? cf_device[@"Language"] : nil;
  if (language.length > 0) return [NSArray arrayWithObject:language];
  return orig_NSLocalePreferredLanguages ? orig_NSLocalePreferredLanguages(self, selector) : @[];
}

static NSTimeZone *ConfiguredTimeZone(void) {
  NSString *identifier = [cf_device[@"TimeZone"] isKindOfClass:NSString.class] ? cf_device[@"TimeZone"] : nil;
  return identifier.length > 0 ? [NSTimeZone timeZoneWithName:identifier] : nil;
}

static id (*orig_NSTimeZoneDefaultTimeZone)(id, SEL) = NULL;
static id replace_NSTimeZoneDefaultTimeZone(id self, SEL selector) {
  NSTimeZone *zone = ConfiguredTimeZone();
  return zone ?: (orig_NSTimeZoneDefaultTimeZone ? orig_NSTimeZoneDefaultTimeZone(self, selector) : nil);
}

static id (*orig_NSTimeZoneSystemTimeZone)(id, SEL) = NULL;
static id replace_NSTimeZoneSystemTimeZone(id self, SEL selector) {
  NSTimeZone *zone = ConfiguredTimeZone();
  return zone ?: (orig_NSTimeZoneSystemTimeZone ? orig_NSTimeZoneSystemTimeZone(self, selector) : nil);
}

static id (*orig_NSTimeZoneLocalTimeZone)(id, SEL) = NULL;
static id replace_NSTimeZoneLocalTimeZone(id self, SEL selector) {
  NSTimeZone *zone = ConfiguredTimeZone();
  return zone ?: (orig_NSTimeZoneLocalTimeZone ? orig_NSTimeZoneLocalTimeZone(self, selector) : nil);
}

static Boolean (*orig_SCNetworkReachabilityGetFlags)(SCNetworkReachabilityRef, SCNetworkReachabilityFlags *) = NULL;
static Boolean replace_SCNetworkReachabilityGetFlags(SCNetworkReachabilityRef target,
                                                      SCNetworkReachabilityFlags *flags) {
  NSString *scenario = [cf_device[@"Network"] isKindOfClass:NSString.class] ? cf_device[@"Network"] : nil;
  if (scenario.length > 0 && flags != NULL) {
    if ([scenario isEqualToString:@"离线测试"]) {
      *flags = 0;
      return true;
    }
    if ([scenario isEqualToString:@"Wi-Fi"]) {
      *flags = kSCNetworkReachabilityFlagsReachable;
      return true;
    }
    if ([scenario isEqualToString:@"蜂窝网络"]) {
      *flags = kSCNetworkReachabilityFlagsReachable | kSCNetworkReachabilityFlagsIsWWAN;
      return true;
    }
  }
  return orig_SCNetworkReachabilityGetFlags ? orig_SCNetworkReachabilityGetFlags(target, flags) : false;
}

static void HookLocaleAndNetworkEnvironment(void) {
  BOOL hasLocale = ConfiguredLocaleIdentifier().length > 0;
  BOOL hasTimeZone = ConfiguredTimeZone() != nil;
  Class localeClass = objc_getClass("NSLocale");
  Class timeZoneClass = objc_getClass("NSTimeZone");
  BOOL localeInstalled = NO;
  BOOL timeZoneInstalled = NO;
  if (hasLocale && localeClass != Nil) {
    Class meta = object_getClass(localeClass);
    _HookMessage(meta, "currentLocale", (void *)replace_NSLocaleCurrentLocale, (void **)&orig_NSLocaleCurrentLocale);
    _HookMessage(meta, "systemLocale", (void *)replace_NSLocaleSystemLocale, (void **)&orig_NSLocaleSystemLocale);
    _HookMessage(meta, "autoupdatingCurrentLocale", (void *)replace_NSLocaleAutoupdatingCurrentLocale, (void **)&orig_NSLocaleAutoupdatingCurrentLocale);
    _HookMessage(meta, "preferredLanguages", (void *)replace_NSLocalePreferredLanguages, (void **)&orig_NSLocalePreferredLanguages);
    localeInstalled = orig_NSLocaleCurrentLocale != NULL && orig_NSLocaleSystemLocale != NULL &&
                      orig_NSLocaleAutoupdatingCurrentLocale != NULL && orig_NSLocalePreferredLanguages != NULL;
  }
  if (hasTimeZone && timeZoneClass != Nil) {
    Class meta = object_getClass(timeZoneClass);
    _HookMessage(meta, "defaultTimeZone", (void *)replace_NSTimeZoneDefaultTimeZone, (void **)&orig_NSTimeZoneDefaultTimeZone);
    _HookMessage(meta, "systemTimeZone", (void *)replace_NSTimeZoneSystemTimeZone, (void **)&orig_NSTimeZoneSystemTimeZone);
    _HookMessage(meta, "localTimeZone", (void *)replace_NSTimeZoneLocalTimeZone, (void **)&orig_NSTimeZoneLocalTimeZone);
    timeZoneInstalled = orig_NSTimeZoneDefaultTimeZone != NULL && orig_NSTimeZoneSystemTimeZone != NULL &&
                        orig_NSTimeZoneLocalTimeZone != NULL;
  }
  gModHWLocaleHooksInstalled = localeInstalled && timeZoneInstalled;

  if ([cf_device[@"Network"] isKindOfClass:NSString.class]) {
    void *systemConfiguration = dlopen("/System/Library/Frameworks/SystemConfiguration.framework/SystemConfiguration", RTLD_NOW | RTLD_LOCAL);
    void *symbol = dlsym(RTLD_DEFAULT, "SCNetworkReachabilityGetFlags");
    if (!symbol && systemConfiguration) symbol = dlsym(systemConfiguration, "SCNetworkReachabilityGetFlags");
    if (symbol) CallMSHookFunction(symbol, (void *)replace_SCNetworkReachabilityGetFlags,
                                   (void **)&orig_SCNetworkReachabilityGetFlags);
    gModHWNetworkHookInstalled = orig_SCNetworkReachabilityGetFlags != NULL;
  }
}

static id (*orig_CLLocationManagerLocation)(id, SEL) = NULL;
static id replace_CLLocationManagerLocation(id self, SEL selector) {
  if (gModHWLocationConfigured) {
    CLLocation *location = [[CLLocation alloc] initWithCoordinate:gModHWConfiguredCoordinate
                                                        altitude:0.0
                                              horizontalAccuracy:5.0
                                                verticalAccuracy:-1.0
                                                       timestamp:[NSDate date]];
    return [location autorelease];
  }
  return orig_CLLocationManagerLocation ? orig_CLLocationManagerLocation(self, selector) : nil;
}

static CLLocationCoordinate2D (*orig_CLLocationCoordinate)(id, SEL) = NULL;
static CLLocationCoordinate2D replace_CLLocationCoordinate(id self, SEL selector) {
  if (gModHWLocationConfigured) return gModHWConfiguredCoordinate;
  return orig_CLLocationCoordinate ? orig_CLLocationCoordinate(self, selector) : kCLLocationCoordinate2DInvalid;
}

static void hook_test_device_metrics(void) {
  Class deviceClass = objc_getClass("UIDevice");
  if (deviceClass != Nil && [cf_device[@"BatteryPercent"] isKindOfClass:NSNumber.class]) {
    _HookMessage(deviceClass, "batteryLevel", (void *)replace_UIDeviceBatteryLevel,
                 (void **)&orig_UIDeviceBatteryLevel);
    gModHWBatteryHookInstalled = (orig_UIDeviceBatteryLevel != NULL);
  }
  Class processInfoClass = objc_getClass("NSProcessInfo");
  if (processInfoClass != Nil && gModHWConfiguredMemoryBytes > 0) {
    _HookMessage(processInfoClass, "physicalMemory", (void *)replace_NSProcessInfoPhysicalMemory,
                 (void **)&orig_NSProcessInfoPhysicalMemory);
    gModHWMemoryHookInstalled = (orig_NSProcessInfoPhysicalMemory != NULL);
  }
  Class locationManagerClass = objc_getClass("CLLocationManager");
  Class locationClass = objc_getClass("CLLocation");
  if (gModHWLocationConfigured && locationManagerClass != Nil && locationClass != Nil) {
    _HookMessage(locationManagerClass, "location", (void *)replace_CLLocationManagerLocation,
                 (void **)&orig_CLLocationManagerLocation);
    _HookMessage(locationClass, "coordinate", (void *)replace_CLLocationCoordinate,
                 (void **)&orig_CLLocationCoordinate);
    gModHWLocationHookInstalled = (orig_CLLocationManagerLocation != NULL && orig_CLLocationCoordinate != NULL);
  }
}
//////////////////////////////////////////////////////////
//sysctl
//////////////////////////////////////////////////////////
static int (*orig_sysctl)(int *name, u_int namelen, void *oldp, size_t *oldlenp, void *newp, size_t newlen) = NULL;
int replace_sysctl(int *name, u_int namelen, void *oldp, size_t *oldlenp, void *newp, size_t newlen) {
  if (name != NULL && namelen == 2 && name[0] == CTL_KERN && oldlenp != NULL && newp == NULL) {
#ifdef KERN_OSVERSION
    if (name[1] == KERN_OSVERSION && [cf_device[@"BuildVersion"] isKindOfClass:NSString.class]) {
      NSString *build = cf_device[@"BuildVersion"];
      return CopyModelValue(build.UTF8String, [build lengthOfBytesUsingEncoding:NSUTF8StringEncoding] + 1, oldp, oldlenp);
    }
#endif
  }
  if (name != NULL && namelen == 2 && name[0] == CTL_HW &&
      oldlenp != NULL && newp == NULL) {
    if (name[1] == HW_MACHINE && MachineDataLen > 0)
      return CopyModelValue(MachineData, (size_t)MachineDataLen, oldp, oldlenp);
    if (name[1] == HW_MODEL && ModelDataLen > 0)
      return CopyModelValue(ModelData, (size_t)ModelDataLen, oldp, oldlenp);
#ifdef HW_MEMSIZE
    if (name[1] == HW_MEMSIZE && gModHWConfiguredMemoryBytes > 0)
      return CopyRawValue(&gModHWConfiguredMemoryBytes, sizeof(gModHWConfiguredMemoryBytes), oldp, oldlenp);
#endif
  }
  return orig_sysctl(name, namelen, oldp, oldlenp, newp, newlen);
}
static void hook_sysctl() {
  CallMSHookFunction((void*)sysctl, (void*)replace_sysctl, (void**)&orig_sysctl);
  gModHWSysctlInstalled = (orig_sysctl != NULL);
}
static int (*orig_uname)(struct utsname *name) = NULL;
static int replace_uname(struct utsname *name) {
  int result = orig_uname(name);
  if (result == 0 && name != NULL && MachineDataLen > 0)
    strlcpy(name->machine, MachineData, sizeof(name->machine));
  return result;
}
static void hook_uname() {
  CallMSHookFunction((void*)uname, (void*)replace_uname, (void**)&orig_uname);
}

//////////////////////////////////////////////////////////
//IMEI Cache
//////////////////////////////////////////////////////////
CHDeclareClass(CTMobileEquipmentInfo);
CHOptimizedMethod1(self, void, CTMobileEquipmentInfo, setIMEI, NSString*, imei) {
  static NSString* MY_IMEI = nil;
  if (MY_IMEI == nil) {
    MY_IMEI = (NSString*)[cf_device objectForKey:@"InternationalMobileEquipmentIdentity"];
    MY_IMEI = [MY_IMEI copy];
  }
  if (MY_IMEI != nil) {
    // NSLog(@"hook_imei:%@:%@", imei, MY_IMEI);
    return CHSuper1(CTMobileEquipmentInfo, setIMEI, MY_IMEI);
  }
  return CHSuper1(CTMobileEquipmentInfo, setIMEI, imei);
}
void CTMobileEquipmentInfo_setIMEI() {
  dlopen("/System/Library/Frameworks/CoreTelephony.framework/CoreTelephony", RTLD_NOW);
  CHLoadLateClass(CTMobileEquipmentInfo);
  CHClassHook1(CTMobileEquipmentInfo, setIMEI);
}
//////////////////////////////////////////////////////////
//MEID Cache
//////////////////////////////////////////////////////////
CHDeclareClass(CTMobileEquipmentInfo);
CHOptimizedMethod1(self, void, CTMobileEquipmentInfo, setMEID, NSString*, meid) {
  static NSString* MY_MEID = nil;
  if (MY_MEID == nil) {
    MY_MEID = (NSString*)[cf_device objectForKey:@"MobileEquipmentIdentifier"];
    MY_MEID = [MY_MEID copy];
  }
  if (MY_MEID != nil) {
    return CHSuper1(CTMobileEquipmentInfo, setMEID, MY_MEID);
  }
  return CHSuper1(CTMobileEquipmentInfo, setMEID, meid);
}
void CTMobileEquipmentInfo_setMEID() {
  dlopen("/System/Library/Frameworks/CoreTelephony.framework/CoreTelephony", RTLD_NOW);
  CHLoadLateClass(CTMobileEquipmentInfo);
  CHClassHook1(CTMobileEquipmentInfo, setMEID);
}
//////////////////////////////////////////////////////////
//IDFA
//////////////////////////////////////////////////////////
CHDeclareClass(ASIdentifierManager);
CHOptimizedMethod0(self, NSUUID*, ASIdentifierManager, advertisingIdentifier) {
  NSString *configuredIDFA = [cf_device objectForKey:@"IDFA"];
  if (![configuredIDFA isKindOfClass:[NSString class]] || configuredIDFA.length == 0) {
    return CHSuper0(ASIdentifierManager, advertisingIdentifier);
  }
  NSUUID *replacement = [[NSUUID alloc] initWithUUIDString:configuredIDFA];
  if (replacement == nil) return CHSuper0(ASIdentifierManager, advertisingIdentifier);
  return [replacement autorelease];
}
void HOOK_IDFA() {
  CHLoadLateClass(ASIdentifierManager);
  CHClassHook0(ASIdentifierManager, advertisingIdentifier);
}
//////////////////////////////////////////////////////////
//IDFV
//////////////////////////////////////////////////////////
CHDeclareClass(UIDevice);
CHOptimizedMethod0(self, NSUUID*, UIDevice, identifierForVendor) {
  NSString *configuredIDFV = [cf_device objectForKey:@"IDFV"];
  if (![configuredIDFV isKindOfClass:[NSString class]] || configuredIDFV.length == 0) {
    return CHSuper0(UIDevice, identifierForVendor);
  }
  NSUUID *replacement = [[NSUUID alloc] initWithUUIDString:configuredIDFV];
  if (replacement == nil) return CHSuper0(UIDevice, identifierForVendor);
  return [replacement autorelease];
}
void HOOK_IDFV() {
  CHLoadLateClass(UIDevice);
  CHClassHook0(UIDevice, identifierForVendor);
}
static BOOL IsValidKeychainCleanupBundleID(NSString *value) {
  if (![value isKindOfClass:NSString.class] || value.length == 0 || value.length > 255) return NO;
  NSCharacterSet *invalid = [[NSCharacterSet characterSetWithCharactersInString:@"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-"] invertedSet];
  return [value rangeOfCharacterFromSet:invalid].location == NSNotFound &&
         ![value hasPrefix:@"."] && ![value hasSuffix:@"."] && ![value containsString:@".."];
}

static BOOL IsValidKeychainCleanupRequestID(NSString *value) {
  if (![value isKindOfClass:NSString.class] || value.length != 32) return NO;
  NSCharacterSet *invalid = [[NSCharacterSet characterSetWithCharactersInString:@"0123456789abcdefABCDEF"] invertedSet];
  return [value rangeOfCharacterFromSet:invalid].location == NSNotFound;
}

static void StoreKeychainCleanupCompletion(NSString *requestID, BOOL success, BOOL keychainCleanupSuccess,
                                          NSUInteger matchedItemCount, NSUInteger remainingItemCount, BOOL appGroupCleanupSuccess,
                                          NSUInteger appGroupContainerCount, NSUInteger appGroupRemainingCount,
                                          NSString *failureReason) {
  if (!IsValidKeychainCleanupRequestID(requestID)) return;
  [gModHWKeychainCleanupStatus release];
  gModHWKeychainCleanupStatus = [[NSDictionary alloc] initWithObjectsAndKeys:
      requestID, @"requestID", @(success), @"success", @(keychainCleanupSuccess), @"keychainCleanupSuccess",
      @(matchedItemCount), @"matchedItemCount",
      @(remainingItemCount), @"remainingItemCount",
      @(appGroupCleanupSuccess), @"appGroupCleanupSuccess",
      @(appGroupContainerCount), @"appGroupContainerCount",
      @(appGroupRemainingCount), @"appGroupRemainingCount",
      ([failureReason isKindOfClass:NSString.class] ? [failureReason substringToIndex:MIN(failureReason.length, 512)] : @""), @"failureReason",
      [NSDate date], @"completedAt", nil];
}

static NSUInteger CountKeychainItems(NSDictionary *query, BOOL *success) {
  NSMutableDictionary *countQuery = [query mutableCopy];
  countQuery[(__bridge id)kSecReturnAttributes] = @YES;
  countQuery[(__bridge id)kSecMatchLimit] = (__bridge id)kSecMatchLimitAll;
  CFTypeRef matches = NULL;
  OSStatus status = SecItemCopyMatching((__bridge CFDictionaryRef)countQuery, &matches);
  [countQuery release];
  if (status == errSecItemNotFound) {
    if (success) *success = YES;
    return 0;
  }
  if (status != errSecSuccess || matches == NULL) {
    if (matches) CFRelease(matches);
    if (success) *success = NO;
    return 0;
  }
  NSUInteger count = 0;
  if (CFGetTypeID(matches) == CFArrayGetTypeID()) count = CFArrayGetCount((CFArrayRef)matches);
  else count = 1;
  CFRelease(matches);
  if (success) *success = YES;
  return count;
}

typedef CFTypeRef (*ModHWSecTaskCreateFromSelfFn)(CFAllocatorRef allocator);
typedef CFTypeRef (*ModHWSecTaskCopyValueForEntitlementFn)(CFTypeRef task, CFStringRef entitlement, CFErrorRef *error);

static CFTypeRef CopyCurrentApplicationEntitlement(NSString *name) {
  static void *securityHandle = NULL;
  static dispatch_once_t onceToken;
  dispatch_once(&onceToken, ^{
    securityHandle = dlopen("/System/Library/Frameworks/Security.framework/Security", RTLD_NOW | RTLD_LOCAL);
  });

  void *createAddress = securityHandle ? dlsym(securityHandle, "SecTaskCreateFromSelf") : NULL;
  void *copyAddress = securityHandle ? dlsym(securityHandle, "SecTaskCopyValueForEntitlement") : NULL;
  if (createAddress == NULL) createAddress = dlsym(RTLD_DEFAULT, "SecTaskCreateFromSelf");
  if (copyAddress == NULL) copyAddress = dlsym(RTLD_DEFAULT, "SecTaskCopyValueForEntitlement");
  if (createAddress == NULL || copyAddress == NULL) {
    NSLog(@"[mod_hw] SecTask entitlement APIs are unavailable in this OS build.");
    return nil;
  }

  ModHWSecTaskCreateFromSelfFn createTask = (ModHWSecTaskCreateFromSelfFn)createAddress;
  ModHWSecTaskCopyValueForEntitlementFn copyEntitlement = (ModHWSecTaskCopyValueForEntitlementFn)copyAddress;
  CFTypeRef task = createTask(kCFAllocatorDefault);
  if (task == NULL) return nil;
  CFTypeRef entitlement = copyEntitlement(task, (__bridge CFStringRef)name, NULL);
  CFRelease(task);
  return entitlement;
}

static NSString *CurrentApplicationIdentifier(void) {
  CFTypeRef entitlement = CopyCurrentApplicationEntitlement(@"application-identifier");
  if (entitlement == NULL) return nil;
  id value = CFBridgingRelease(entitlement);
  return [value isKindOfClass:[NSString class]] ? value : nil;
}

static NSArray<NSString *> *CurrentApplicationKeychainGroups(NSString *applicationIdentifier, BOOL *valid) {
  if (valid) *valid = NO;
  if (![applicationIdentifier isKindOfClass:NSString.class] || applicationIdentifier.length == 0) return @[];
  NSMutableOrderedSet<NSString *> *groups = [NSMutableOrderedSet orderedSetWithObject:applicationIdentifier];
  CFTypeRef entitlement = CopyCurrentApplicationEntitlement(@"keychain-access-groups");
  if (entitlement == NULL) {
    if (valid) *valid = YES;
    return groups.array;
  }
  id value = CFBridgingRelease(entitlement);
  if (![value isKindOfClass:NSArray.class]) return @[];
  NSArray *components = [applicationIdentifier componentsSeparatedByString:@"."];
  if (components.count < 2 || [components[0] length] == 0) return @[];
  NSString *teamPrefix = [components[0] stringByAppendingString:@"."];
  NSCharacterSet *invalid = [[NSCharacterSet characterSetWithCharactersInString:
      @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789.-"] invertedSet];
  for (id rawGroup in (NSArray *)value) {
    if (![rawGroup isKindOfClass:NSString.class]) return @[];
    NSString *group = rawGroup;
    if (group.length == 0 || group.length > 255 || ![group hasPrefix:teamPrefix] ||
        [group containsString:@".."] || [group hasSuffix:@"."] ||
        [group rangeOfCharacterFromSet:invalid].location != NSNotFound) return @[];
    [groups addObject:group];
  }
  if (valid) *valid = YES;
  return groups.array;
}

static NSArray<NSString *> *CurrentApplicationGroupIdentifiers(BOOL *valid) {
  if (valid) *valid = NO;
  CFTypeRef entitlement = CopyCurrentApplicationEntitlement(@"com.apple.security.application-groups");
  if (entitlement == NULL) {
    if (valid) *valid = YES;
    return @[];
  }
  id value = CFBridgingRelease(entitlement);
  if (![value isKindOfClass:NSArray.class]) return @[];
  NSMutableOrderedSet<NSString *> *groups = [NSMutableOrderedSet orderedSet];
  NSCharacterSet *invalid = [[NSCharacterSet characterSetWithCharactersInString:
      @"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789.-"] invertedSet];
  for (id rawGroup in (NSArray *)value) {
    if (![rawGroup isKindOfClass:NSString.class]) return @[];
    NSString *group = rawGroup;
    if (group.length < 7 || group.length > 255 || ![group hasPrefix:@"group."] ||
        [group containsString:@".."] || [group hasSuffix:@"."] ||
        [group rangeOfCharacterFromSet:invalid].location != NSNotFound) return @[];
    [groups addObject:group];
  }
  if (valid) *valid = YES;
  return groups.array;
}

static BOOL ClearDeclaredAppGroupContainers(NSArray<NSString *> *groups, NSUInteger *containerCount,
                                             NSUInteger *remainingContainerCount, NSString **failureReason) {
  if (containerCount) *containerCount = 0;
  if (remainingContainerCount) *remainingContainerCount = 0;
  if (groups.count == 0) return YES;
  NSFileManager *fileManager = [NSFileManager defaultManager];
  SEL containerSelector = sel_registerName("containerURLForSecurityApplicationGroupIdentifier:");
  if (![fileManager respondsToSelector:containerSelector]) {
    if (failureReason) *failureReason = @"当前系统不支持查询 App Group 容器。";
    return NO;
  }
  NSString *sharedRoot = @"/var/mobile/Containers/Shared/AppGroup";
  char resolvedRoot[PATH_MAX] = {0};
  if (!realpath(sharedRoot.fileSystemRepresentation, resolvedRoot)) {
    if (failureReason) *failureReason = @"无法验证 App Group 容器根目录。";
    return NO;
  }
  NSString *rootPrefix = [[NSString stringWithUTF8String:resolvedRoot] stringByAppendingString:@"/"];
  BOOL success = YES;
  NSUInteger processed = 0, remainingGroups = 0;
  NSURL *(*containerURL)(id, SEL, id) = (void *)objc_msgSend;
  for (NSString *group in groups) {
    NSURL *url = containerURL(fileManager, containerSelector, group);
    NSString *path = url.isFileURL ? url.URLByStandardizingPath.path : nil;
    char resolvedPath[PATH_MAX] = {0};
    if (![path isKindOfClass:NSString.class] || !realpath(path.fileSystemRepresentation, resolvedPath)) {
      success = NO; remainingGroups++;
      if (failureReason && !*failureReason) *failureReason = [NSString stringWithFormat:@"无法解析 App Group 容器 %@。", group];
      continue;
    }
    NSString *safePath = [NSString stringWithUTF8String:resolvedPath];
    NSString *resolvedRootPath = [NSString stringWithUTF8String:resolvedRoot];
    if (![safePath hasPrefix:rootPrefix] ||
        ![[safePath stringByDeletingLastPathComponent] isEqualToString:resolvedRootPath]) {
      success = NO; remainingGroups++;
      if (failureReason && !*failureReason)
        *failureReason = [NSString stringWithFormat:@"App Group %@ 的容器路径超出系统共享容器目录。", group];
      continue;
    }
    struct stat containerStat;
    if (lstat(safePath.fileSystemRepresentation, &containerStat) != 0 ||
        !S_ISDIR(containerStat.st_mode) || S_ISLNK(containerStat.st_mode)) {
      success = NO; remainingGroups++;
      if (failureReason && !*failureReason)
        *failureReason = [NSString stringWithFormat:@"App Group %@ 的系统返回路径不是普通容器目录。", group];
      continue;
    }
    NSString *metadataPath = [safePath stringByAppendingPathComponent:@".com.apple.mobile_container_manager.metadata.plist"];
    struct stat metadataStat;
    int metadataStatus = lstat(metadataPath.fileSystemRepresentation, &metadataStat);
    int metadataError = metadataStatus == 0 ? 0 : errno;
    NSDictionary *metadata = metadataStatus == 0 && S_ISREG(metadataStat.st_mode) && !S_ISLNK(metadataStat.st_mode)
        ? [NSDictionary dictionaryWithContentsOfFile:metadataPath] : nil;
    id registeredIdentifierValue = metadata[@"MCMMetadataIdentifier"];
    BOOL metadataIsSafe = (metadataStatus == 0 && S_ISREG(metadataStat.st_mode) && !S_ISLNK(metadataStat.st_mode)) ||
                          (metadataStatus != 0 && metadataError == ENOENT);
    BOOL metadataIdentifiesDifferentGroup = [registeredIdentifierValue isKindOfClass:NSString.class] &&
                                            [registeredIdentifierValue length] > 0 &&
                                            ![registeredIdentifierValue isEqualToString:group];
    // containerURLForSecurityApplicationGroupIdentifier is resolved by iOS
    // from this process's signed application-groups entitlement. Some valid
    // group containers do not expose a readable MCMMetadataIdentifier in the
    // app process. Trust that entitlement-scoped URL after canonical-path and
    // container-type checks; reject explicit conflicting metadata and preserve
    // the registration marker if it exists.
    if (!metadataIsSafe || metadataIdentifiesDifferentGroup) {
      success = NO; remainingGroups++;
      NSString *registeredIdentifier = [registeredIdentifierValue isKindOfClass:NSString.class]
          ? [registeredIdentifierValue substringToIndex:MIN([registeredIdentifierValue length], 180)]
          : @"<不可读取或类型异常>";
      if (failureReason && !*failureReason)
        *failureReason = [NSString stringWithFormat:@"App Group %@ 的容器元数据不安全或明确登记为 %@。", group, registeredIdentifier];
      continue;
    }
    NSArray<NSString *> *children = [fileManager contentsOfDirectoryAtPath:safePath error:nil];
    if (![children isKindOfClass:NSArray.class]) {
      success = NO; remainingGroups++;
      if (failureReason && !*failureReason) *failureReason = [NSString stringWithFormat:@"无法枚举 App Group 容器 %@。", group];
      continue;
    }
    processed++;
    for (NSString *child in children) {
      if ([child isEqualToString:@".com.apple.mobile_container_manager.metadata.plist"]) continue;
      NSError *removeError = nil;
      if (![fileManager removeItemAtPath:[safePath stringByAppendingPathComponent:child] error:&removeError]) {
        success = NO;
        if (failureReason && !*failureReason)
          *failureReason = [NSString stringWithFormat:@"清除 App Group 容器 %@ 失败：%@。", group, removeError.localizedDescription ?: @"文件系统错误"];
      }
    }
    NSArray<NSString *> *remaining = [fileManager contentsOfDirectoryAtPath:safePath error:nil];
    if (![remaining isKindOfClass:NSArray.class]) {
      success = NO; remainingGroups++;
      if (failureReason && !*failureReason) *failureReason = [NSString stringWithFormat:@"无法复核 App Group 容器 %@。", group];
      continue;
    }
    NSUInteger remainingCount = 0;
    for (NSString *child in remaining)
      if (![child isEqualToString:@".com.apple.mobile_container_manager.metadata.plist"]) remainingCount++;
    if (remainingCount > 0) { success = NO; remainingGroups++; }
  }
  if (containerCount) *containerCount = processed;
  if (remainingContainerCount) *remainingContainerCount = remainingGroups;
  return success;
}

static void ProcessPendingKeychainCleanup(void) {
  @autoreleasepool {
    NSString *bundleID = [[NSBundle mainBundle] bundleIdentifier];
    if (!IsValidKeychainCleanupBundleID(bundleID)) return;

    NSString *cacheDirectory = [[NSHomeDirectory() stringByAppendingPathComponent:@"Library"] stringByAppendingPathComponent:@"Caches"];
    NSString *requestPath = [cacheDirectory stringByAppendingPathComponent:@".modhw-keychain-clean.request.plist"];
    NSString *resultPath = [cacheDirectory stringByAppendingPathComponent:@".modhw-keychain-clean.result.plist"];
    struct stat requestStat;
    if (lstat(requestPath.fileSystemRepresentation, &requestStat) != 0) {
      // Recover a result left by an older Hook build that wrote only inside
      // the protected app container and could not report it to Core.
      struct stat oldResultStat;
      if (lstat(resultPath.fileSystemRepresentation, &oldResultStat) == 0 &&
          S_ISREG(oldResultStat.st_mode) && oldResultStat.st_uid == getuid() &&
          (oldResultStat.st_mode & 0777) == 0600) {
        NSDictionary *oldResult = [NSDictionary dictionaryWithContentsOfFile:resultPath];
        if ([oldResult isKindOfClass:NSDictionary.class] && [oldResult[@"bundleIdentifier"] isEqualToString:bundleID]) {
          NSString *oldRequestID = oldResult[@"requestID"];
          if (
            IsValidKeychainCleanupRequestID(oldRequestID)) {
            BOOL oldKeychainSuccess = [oldResult[@"success"] respondsToSelector:@selector(boolValue)] && [oldResult[@"success"] boolValue];
            BOOL oldAppGroupSuccess = [oldResult[@"appGroupCleanupSuccess"] respondsToSelector:@selector(boolValue)] && [oldResult[@"appGroupCleanupSuccess"] boolValue];
            BOOL oldSuccess = oldKeychainSuccess && oldAppGroupSuccess;
            NSUInteger oldCount = [oldResult[@"matchedItemCount"] respondsToSelector:@selector(unsignedIntegerValue)]
                ? [oldResult[@"matchedItemCount"] unsignedIntegerValue] : 0;
            NSUInteger oldRemainingCount = [oldResult[@"remainingItemCount"] respondsToSelector:@selector(unsignedIntegerValue)]
                ? [oldResult[@"remainingItemCount"] unsignedIntegerValue] : 0;
            StoreKeychainCleanupCompletion(oldRequestID, oldSuccess, oldKeychainSuccess, oldCount, oldRemainingCount, oldAppGroupSuccess, 0, 0,
                                           @"旧版清理结果不包含失败原因。");
          }
        }
      }
      return;
    }
    if (!S_ISREG(requestStat.st_mode) || requestStat.st_uid != getuid() || (requestStat.st_mode & 0777) != 0600) return;

    NSDictionary *request = [NSDictionary dictionaryWithContentsOfFile:requestPath];
    if (![request isKindOfClass:NSDictionary.class] ||
        ![request[@"bundleIdentifier"] isEqualToString:bundleID]) return;
    NSString *requestID = request[@"requestID"];
    if (!IsValidKeychainCleanupRequestID(requestID)) return;

    NSMutableArray *itemResults = [NSMutableArray array];
    BOOL overallSuccess = YES;
    BOOL keychainCleanupSuccess = YES;
    NSUInteger matchedItemCount = 0;
    NSUInteger remainingItemCount = 0;
    NSUInteger appGroupContainerCount = 0;
    NSUInteger appGroupRemainingCount = 0;
    BOOL appGroupCleanupSuccess = NO;
    NSString *applicationIdentifier = nil;
    NSString *failureReason = nil;

    applicationIdentifier = CurrentApplicationIdentifier();
    NSString *requiredSuffix = [@"." stringByAppendingString:bundleID];
    if (![applicationIdentifier isKindOfClass:NSString.class] ||
        applicationIdentifier.length <= requiredSuffix.length ||
        ![applicationIdentifier hasSuffix:requiredSuffix]) {
      overallSuccess = NO;
      keychainCleanupSuccess = NO;
      failureReason = @"无法读取或验证目标 App 的 application-identifier Entitlement。";
    } else {
      BOOL accessGroupsValid = NO;
      NSArray<NSString *> *accessGroups = CurrentApplicationKeychainGroups(applicationIdentifier, &accessGroupsValid);
      if (!accessGroupsValid || accessGroups.count == 0) {
        overallSuccess = NO;
        keychainCleanupSuccess = NO;
        failureReason = @"无法读取或验证目标 App 签名声明的 Keychain 访问组。";
      }
      NSArray *classes = @[
        @{@"name": @"generic-password", @"class": (__bridge id)kSecClassGenericPassword},
        @{@"name": @"internet-password", @"class": (__bridge id)kSecClassInternetPassword},
        @{@"name": @"certificate", @"class": (__bridge id)kSecClassCertificate},
        @{@"name": @"key", @"class": (__bridge id)kSecClassKey},
        @{@"name": @"identity", @"class": (__bridge id)kSecClassIdentity}
      ];
      if (accessGroupsValid) {
        for (NSString *accessGroup in accessGroups) {
          for (NSDictionary *entry in classes) {
            NSDictionary *query = @{
              (__bridge id)kSecClass: entry[@"class"],
              (__bridge id)kSecAttrAccessGroup: accessGroup,
              (__bridge id)kSecAttrSynchronizable: @NO
            };
            BOOL countSucceeded = NO;
            NSUInteger classMatchCount = CountKeychainItems(query, &countSucceeded);
            OSStatus status = SecItemDelete((__bridge CFDictionaryRef)query);
            BOOL remainingCountSucceeded = NO;
            NSUInteger classRemainingCount = CountKeychainItems(query, &remainingCountSucceeded);
            BOOL okay = (status == errSecSuccess || status == errSecItemNotFound) && countSucceeded &&
                        remainingCountSucceeded && classRemainingCount == 0;
            if (!okay) { overallSuccess = NO; keychainCleanupSuccess = NO; }
            if (countSucceeded) matchedItemCount += classMatchCount;
            if (remainingCountSucceeded) remainingItemCount += classRemainingCount;
            [itemResults addObject:@{
              @"accessGroup": accessGroup,
              @"class": entry[@"name"],
              @"status": @(status),
              @"matchedBeforeDelete": @(classMatchCount),
              @"remainingAfterDelete": @(classRemainingCount),
              @"countQuerySucceeded": @(countSucceeded),
              @"remainingCountQuerySucceeded": @(remainingCountSucceeded),
              @"success": @(okay)
            }];
          }
        }
      }

      BOOL appGroupsValid = NO;
      NSArray<NSString *> *appGroups = CurrentApplicationGroupIdentifiers(&appGroupsValid);
      if (appGroupsValid) {
        appGroupCleanupSuccess = ClearDeclaredAppGroupContainers(appGroups, &appGroupContainerCount,
                                                                   &appGroupRemainingCount, &failureReason);
      } else {
        failureReason = failureReason ?: @"无法读取或验证目标 App 签名声明的 App Group。";
      }
      if (!appGroupsValid || !appGroupCleanupSuccess) overallSuccess = NO;
    }

    NSMutableDictionary *result = [@{
      @"bundleIdentifier": bundleID,
      @"requestID": requestID,
      @"success": @(overallSuccess),
      @"keychainCleanupSuccess": @(keychainCleanupSuccess),
      @"matchedItemCount": @(matchedItemCount),
      @"remainingItemCount": @(remainingItemCount),
      @"appGroupCleanupSuccess": @(appGroupCleanupSuccess),
      @"appGroupContainerCount": @(appGroupContainerCount),
      @"appGroupRemainingCount": @(appGroupRemainingCount),
      @"applicationIdentifier": applicationIdentifier ?: @"",
      @"scope": @"all signed target-app Keychain access groups (local only) and declared App Group containers; iCloud synchronization excluded",
      @"items": itemResults,
      @"completedAt": [NSDate date]
    } mutableCopy];
    if (failureReason) result[@"error"] = failureReason;

    BOOL saved = [result writeToFile:resultPath atomically:YES];
    if (saved) {
      [[NSFileManager defaultManager] setAttributes:@{NSFilePosixPermissions: @0600}
                                       ofItemAtPath:resultPath error:nil];
      unlink(requestPath.fileSystemRepresentation);
      // Mirror completion to Core so Root Helper does not need to enumerate
      // the protected Data/Application directory.
      StoreKeychainCleanupCompletion(requestID, overallSuccess, keychainCleanupSuccess,
                                     matchedItemCount, remainingItemCount,
                                     appGroupCleanupSuccess, appGroupContainerCount, appGroupRemainingCount,
                                     failureReason ?: @"");
      NSLog(@"[mod_hw] Local Keychain/App Group cleanup %@ for %@.",
            overallSuccess ? @"completed" : @"failed", bundleID);
    } else {
      NSLog(@"[mod_hw] Keychain cleanup result could not be saved for %@.", bundleID);
    }
  }
}

//////////////////////////////////////////////////////////
//_MSInitialize
//////////////////////////////////////////////////////////
static NSString *HookSelfTestResult(BOOL success) { return success ? @"pass" : @"fail"; }

static NSDictionary *RunHookFieldSelfTest(void) {
  NSMutableDictionary *results = [NSMutableDictionary dictionary];
  @autoreleasepool {
    void *gestaltHandle = dlopen("/usr/lib/libMobileGestalt.dylib", RTLD_LAZY | RTLD_LOCAL);
    typedef CFTypeRef (*MGCopyAnswerFunction)(CFStringRef);
    MGCopyAnswerFunction copyAnswer = (MGCopyAnswerFunction)dlsym(RTLD_DEFAULT, "MGCopyAnswer");
    if (!copyAnswer && gestaltHandle) copyAnswer = (MGCopyAnswerFunction)dlsym(gestaltHandle, "MGCopyAnswer");

    NSArray<NSString *> *gestaltFields = @[
      @"SerialNumber", @"InternationalMobileEquipmentIdentity", @"MobileEquipmentIdentifier",
      @"WifiAddress", @"BluetoothAddress", @"UniqueDeviceID", @"UniqueDeviceIDData",
      @"ProductType", @"HWModelStr", @"ProductVersion", @"BuildVersion",
      @"WifiAddressData", @"BluetoothAddressData"
    ];
    for (NSString *key in gestaltFields) {
      id expected = cf_device[key];
      if (!expected || CFGetTypeID((__bridge CFTypeRef)expected) == CFBooleanGetTypeID()) continue;
      NSString *testKey = [@"MG." stringByAppendingString:key];
      if (!gModHWMGCopyAnswerInstalled || !copyAnswer) {
        results[testKey] = @"unavailable";
        continue;
      }
      BOOL mappedQuestionFound = NO;
      NSString *fieldResult = @"no-answer";
      for (int mappingIndex = 0; keyMappingTable[mappingIndex].obfuscatedKey != NULL; ++mappingIndex) {
        const struct tKeyMapping *mapping = &keyMappingTable[mappingIndex];
        if (mapping->key == NULL || strcmp(mapping->key, key.UTF8String) != 0) continue;
        mappedQuestionFound = YES;
        CFStringRef question = CFStringCreateWithCString(kCFAllocatorDefault, mapping->obfuscatedKey, kCFStringEncodingUTF8);
        CFTypeRef actual = question ? copyAnswer(question) : NULL;
        if (actual) {
          if (CFGetTypeID(actual) != CFGetTypeID((__bridge CFTypeRef)expected)) {
            fieldResult = @"type-mismatch";
          } else if (CFEqual(actual, (__bridge CFTypeRef)expected)) {
            fieldResult = @"pass";
          } else {
            fieldResult = @"value-mismatch";
          }
          CFRelease(actual);
        }
        if (question) CFRelease(question);
        if ([fieldResult isEqualToString:@"pass"]) break;
      }
      // ProductId and UniqueChipId are IOKit properties, not MobileGestalt
      // questions; only report fields with a known MG mapping here.
      if (mappedQuestionFound) results[testKey] = fieldResult;
    }

    for (NSArray<NSString *> *mapping in @[
        @[@"ProductType", @"hw.machine"],
        @[@"HWModelStr", @"hw.model"]
    ]) {
      NSString *field = mapping[0], *sysctlName = mapping[1];
      NSString *expected = [cf_device[field] isKindOfClass:NSString.class] ? cf_device[field] : nil;
      if (!expected) continue;
      NSString *testKey = [NSString stringWithFormat:@"sysctl.%@", sysctlName];
      if (!gModHWSysctlByNameInstalled) {
        results[testKey] = @"unavailable";
        continue;
      }
      size_t length = 0;
      NSString *actualString = nil;
      if (sysctlbyname(sysctlName.UTF8String, NULL, &length, NULL, 0) == 0 && length > 0 && length < 256) {
        char value[256] = {0};
        if (sysctlbyname(sysctlName.UTF8String, value, &length, NULL, 0) == 0)
          actualString = [NSString stringWithUTF8String:value];
      }
      results[testKey] = HookSelfTestResult([actualString isEqualToString:expected]);
    }

    for (NSArray<NSString *> *mapping in @[
        @[@"ProductType", @(HW_MACHINE)],
        @[@"HWModelStr", @(HW_MODEL)]
    ]) {
      NSString *field = mapping[0];
      NSString *expected = [cf_device[field] isKindOfClass:NSString.class] ? cf_device[field] : nil;
      NSString *testKey = [NSString stringWithFormat:@"sysctl.MIB.%@", field];
      if (expected.length == 0) { results[testKey] = @"not-configured"; continue; }
      if (!gModHWSysctlInstalled) { results[testKey] = @"unavailable"; continue; }
      int mib[2] = {CTL_HW, [mapping[1] intValue]};
      size_t length = 0;
      NSString *actual = nil;
      if (sysctl(mib, 2, NULL, &length, NULL, 0) == 0 && length > 0 && length < 256) {
        char value[256] = {0};
        if (sysctl(mib, 2, value, &length, NULL, 0) == 0) actual = [NSString stringWithUTF8String:value];
      }
      results[testKey] = HookSelfTestResult([actual isEqualToString:expected]);
    }

    NSString *buildVersion = [cf_device[@"BuildVersion"] isKindOfClass:NSString.class] ? cf_device[@"BuildVersion"] : nil;
#ifdef KERN_OSVERSION
    if (buildVersion.length > 0) {
      if (!gModHWSysctlInstalled) {
        results[@"sysctl.MIB.KERN_OSVERSION"] = @"unavailable";
      } else {
        int mib[2] = {CTL_KERN, KERN_OSVERSION};
        size_t length = 0;
        NSString *actual = nil;
        if (sysctl(mib, 2, NULL, &length, NULL, 0) == 0 && length > 0 && length < 64) {
          char value[64] = {0};
          if (sysctl(mib, 2, value, &length, NULL, 0) == 0) actual = [NSString stringWithUTF8String:value];
        }
        results[@"sysctl.MIB.KERN_OSVERSION"] = HookSelfTestResult([actual isEqualToString:buildVersion]);
      }
    } else {
      results[@"sysctl.MIB.KERN_OSVERSION"] = @"not-configured";
    }
#endif

    NSString *productVersion = [cf_device[@"ProductVersion"] isKindOfClass:NSString.class] ? cf_device[@"ProductVersion"] : nil;
    if (productVersion.length > 0) {
      Class deviceClass = objc_getClass("UIDevice");
      id device = deviceClass ? ((id (*)(id, SEL))objc_msgSend)(deviceClass, sel_registerName("currentDevice")) : nil;
      NSString *actual = device ? ((id (*)(id, SEL))objc_msgSend)(device, sel_registerName("systemVersion")) : nil;
      results[@"API.UIDevice.systemVersion"] = !gModHWOSVersionHooksInstalled ? @"unavailable" : HookSelfTestResult([actual isEqualToString:productVersion]);

      Class processInfoClass = objc_getClass("NSProcessInfo");
      id processInfo = processInfoClass ? ((id (*)(id, SEL))objc_msgSend)(processInfoClass, sel_registerName("processInfo")) : nil;
      NSOperatingSystemVersion (*sendOSVersion)(id, SEL) = (NSOperatingSystemVersion (*)(id, SEL))objc_msgSend;
      NSOperatingSystemVersion actualVersion = processInfo ? sendOSVersion(processInfo, sel_registerName("operatingSystemVersion")) : (NSOperatingSystemVersion){0, 0, 0};
      NSArray<NSString *> *versionParts = [productVersion componentsSeparatedByString:@"."];
      NSInteger expectedMajor = versionParts.count > 0 ? versionParts[0].integerValue : 0;
      NSInteger expectedMinor = versionParts.count > 1 ? versionParts[1].integerValue : 0;
      NSInteger expectedPatch = versionParts.count > 2 ? versionParts[2].integerValue : 0;
      BOOL versionMatches = actualVersion.majorVersion == expectedMajor && actualVersion.minorVersion == expectedMinor && actualVersion.patchVersion == expectedPatch;
      results[@"API.NSProcessInfo.operatingSystemVersion"] = !gModHWOSVersionHooksInstalled ? @"unavailable" : HookSelfTestResult(versionMatches);
    } else {
      results[@"API.UIDevice.systemVersion"] = @"not-configured";
      results[@"API.NSProcessInfo.operatingSystemVersion"] = @"not-configured";
    }

    for (NSArray<NSString *> *mapping in @[
        @[@"ProductVersion", @"kern.osproductversion"],
        @[@"BuildVersion", @"kern.osversion"]
    ]) {
      NSString *field = mapping[0], *sysctlName = mapping[1];
      NSString *expected = [cf_device[field] isKindOfClass:NSString.class] ? cf_device[field] : nil;
      NSString *testKey = [NSString stringWithFormat:@"sysctl.%@", sysctlName];
      if (expected.length == 0) { results[testKey] = @"not-configured"; continue; }
      if (!gModHWSysctlByNameInstalled) { results[testKey] = @"unavailable"; continue; }
      size_t length = 0;
      NSString *actual = nil;
      if (sysctlbyname(sysctlName.UTF8String, NULL, &length, NULL, 0) == 0 && length > 0 && length <= 64) {
        char value[64] = {0};
        if (sysctlbyname(sysctlName.UTF8String, value, &length, NULL, 0) == 0)
          actual = [NSString stringWithUTF8String:value];
      }
      results[testKey] = HookSelfTestResult([actual isEqualToString:expected]);
    }

    NSNumber *batteryPercent = [cf_device[@"BatteryPercent"] isKindOfClass:NSNumber.class] ? cf_device[@"BatteryPercent"] : nil;
    if (batteryPercent) {
      Class deviceClass = objc_getClass("UIDevice");
      id device = deviceClass ? ((id (*)(id, SEL))objc_msgSend)(deviceClass, sel_registerName("currentDevice")) : nil;
      float (*sendFloatMessage)(id, SEL) = (float (*)(id, SEL))objc_msgSend;
      if (!gModHWBatteryHookInstalled || !device) {
        results[@"API.UIDevice.batteryLevel"] = @"unavailable";
      } else {
        float actual = sendFloatMessage(device, sel_registerName("batteryLevel"));
        float expected = batteryPercent.floatValue / 100.0f;
        results[@"API.UIDevice.batteryLevel"] = HookSelfTestResult(fabsf(actual - expected) < 0.0001f);
      }
    } else {
      results[@"API.UIDevice.batteryLevel"] = @"not-configured";
    }

    if (gModHWConfiguredMemoryBytes > 0) {
      Class processInfoClass = objc_getClass("NSProcessInfo");
      id processInfo = processInfoClass ? ((id (*)(id, SEL))objc_msgSend)(processInfoClass, sel_registerName("processInfo")) : nil;
      uint64_t (*sendUInt64Message)(id, SEL) = (uint64_t (*)(id, SEL))objc_msgSend;
      if (!gModHWMemoryHookInstalled || !processInfo) {
        results[@"API.NSProcessInfo.physicalMemory"] = @"unavailable";
      } else {
        uint64_t actual = sendUInt64Message(processInfo, sel_registerName("physicalMemory"));
        results[@"API.NSProcessInfo.physicalMemory"] = HookSelfTestResult(actual == gModHWConfiguredMemoryBytes);
      }

      size_t length = sizeof(uint64_t);
      uint64_t byName = 0;
      int byNameResult = sysctlbyname("hw.memsize", &byName, &length, NULL, 0);
      results[@"sysctl.hw.memsize"] = HookSelfTestResult(byNameResult == 0 && byName == gModHWConfiguredMemoryBytes);
#ifdef HW_MEMSIZE
      int mib[2] = {CTL_HW, HW_MEMSIZE};
      length = sizeof(uint64_t);
      uint64_t byMib = 0;
      int byMibResult = sysctl(mib, 2, &byMib, &length, NULL, 0);
      results[@"sysctl.HW_MEMSIZE"] = HookSelfTestResult(byMibResult == 0 && byMib == gModHWConfiguredMemoryBytes);
#endif
    } else {
      results[@"API.NSProcessInfo.physicalMemory"] = @"not-configured";
      results[@"sysctl.hw.memsize"] = @"not-configured";
#ifdef HW_MEMSIZE
      results[@"sysctl.HW_MEMSIZE"] = @"not-configured";
#endif
    }

    NSNumber *latitude = [cf_device[@"Latitude"] isKindOfClass:NSNumber.class] ? cf_device[@"Latitude"] : nil;
    NSNumber *longitude = [cf_device[@"Longitude"] isKindOfClass:NSNumber.class] ? cf_device[@"Longitude"] : nil;
    if (latitude && longitude) {
      Class locationManagerClass = objc_getClass("CLLocationManager");
      Class locationClass = objc_getClass("CLLocation");
      if (!gModHWLocationHookInstalled || locationManagerClass == Nil || locationClass == Nil) {
        results[@"API.CLLocationManager.location"] = @"unavailable";
        results[@"API.CLLocation.coordinate"] = @"unavailable";
      } else {
        gModHWConfiguredCoordinate = CLLocationCoordinate2DMake(latitude.doubleValue, longitude.doubleValue);
        id manager = [[locationManagerClass alloc] init];
        CLLocation *actualLocation = ((id (*)(id, SEL))objc_msgSend)(manager, sel_registerName("location"));
        results[@"API.CLLocationManager.location"] = HookSelfTestResult(actualLocation != nil);
        if (actualLocation) {
          CLLocationCoordinate2D actual = ((CLLocationCoordinate2D (*)(id, SEL))objc_msgSend)(actualLocation, sel_registerName("coordinate"));
          BOOL matches = fabs(actual.latitude - latitude.doubleValue) < 0.000001 &&
                         fabs(actual.longitude - longitude.doubleValue) < 0.000001;
          results[@"API.CLLocation.coordinate"] = HookSelfTestResult(matches);
        } else {
          results[@"API.CLLocation.coordinate"] = @"fail";
        }
        [manager release];
      }
    } else {
      results[@"API.CLLocationManager.location"] = @"not-configured";
      results[@"API.CLLocation.coordinate"] = @"not-configured";
    }

    NSString *phone = [cf_device[@"PhoneNumber"] isKindOfClass:NSString.class] ? cf_device[@"PhoneNumber"] : nil;
    if (phone.length > 0) {
      InstallPhoneNumberHook();
      if (!gModHWPhoneNumberHookInstalled || !gModHWPhoneNumberEntryPoint) {
        results[@"CoreTelephony.PhoneNumber"] = @"unavailable";
      } else {
        // Call the resolved CoreTelephony entry point after hook installation.
        // This checks the same interface the target app calls, rather than
        // treating a configured profile value as proof that the hook worked.
        CFStringRef actual = gModHWPhoneNumberEntryPoint();
        results[@"CoreTelephony.PhoneNumber"] = HookSelfTestResult(actual &&
            CFGetTypeID(actual) == CFStringGetTypeID() && CFEqual(actual, (__bridge CFStringRef)phone));
        if (actual) CFRelease(actual);
      }
    }

    id (*sendObjectMessage)(id, SEL) = (id (*)(id, SEL))objc_msgSend;
    NSString *idfa = [cf_device[@"IDFA"] isKindOfClass:NSString.class] ? cf_device[@"IDFA"] : nil;
    if (idfa.length > 0) {
      Class managerClass = NSClassFromString(@"ASIdentifierManager");
      id manager = managerClass ? sendObjectMessage(managerClass, NSSelectorFromString(@"sharedManager")) : nil;
      id actual = manager ? sendObjectMessage(manager, NSSelectorFromString(@"advertisingIdentifier")) : nil;
      results[@"API.IDFA"] = actual ? HookSelfTestResult([[actual UUIDString] caseInsensitiveCompare:idfa] == NSOrderedSame) : @"unavailable";
    }
    NSString *idfv = [cf_device[@"IDFV"] isKindOfClass:NSString.class] ? cf_device[@"IDFV"] : nil;
    if (idfv.length > 0) {
      Class deviceClass = NSClassFromString(@"UIDevice");
      id device = deviceClass ? sendObjectMessage(deviceClass, NSSelectorFromString(@"currentDevice")) : nil;
      id actual = device ? sendObjectMessage(device, NSSelectorFromString(@"identifierForVendor")) : nil;
      results[@"API.IDFV"] = actual ? HookSelfTestResult([[actual UUIDString] caseInsensitiveCompare:idfv] == NSOrderedSame) : @"unavailable";
    }

    NSString *language = [cf_device[@"Language"] isKindOfClass:NSString.class] ? cf_device[@"Language"] : nil;
    NSString *region = [cf_device[@"Region"] isKindOfClass:NSString.class] ? cf_device[@"Region"] : nil;
    if (language.length > 0 && region.length > 0 && gModHWLocaleHooksInstalled) {
      NSLocale *actualLocale = [NSLocale currentLocale];
      NSString *languagePart = [[language componentsSeparatedByString:@"-"] firstObject];
      NSArray *languageComponents = [language componentsSeparatedByString:@"-"];
      NSString *scriptPart = languageComponents.count > 1 ? languageComponents[1] : nil;
      BOOL localeMatches = actualLocale != nil &&
          [[actualLocale objectForKey:NSLocaleLanguageCode] caseInsensitiveCompare:languagePart] == NSOrderedSame &&
          [[actualLocale objectForKey:NSLocaleCountryCode] caseInsensitiveCompare:region] == NSOrderedSame;
      if (scriptPart.length > 0)
        localeMatches = localeMatches && [[actualLocale objectForKey:NSLocaleScriptCode] caseInsensitiveCompare:scriptPart] == NSOrderedSame;
      results[@"API.NSLocale.currentLocale"] = HookSelfTestResult(localeMatches);
      NSArray<NSString *> *languages = [NSLocale preferredLanguages];
      results[@"API.NSLocale.preferredLanguages"] = HookSelfTestResult(languages.count > 0 && [languages[0] caseInsensitiveCompare:language] == NSOrderedSame);
    } else if (language.length > 0 && region.length > 0) {
      results[@"API.NSLocale.currentLocale"] = @"unavailable";
      results[@"API.NSLocale.preferredLanguages"] = @"unavailable";
    } else {
      results[@"API.NSLocale.currentLocale"] = @"not-configured";
      results[@"API.NSLocale.preferredLanguages"] = @"not-configured";
    }

    NSString *timeZoneIdentifier = [cf_device[@"TimeZone"] isKindOfClass:NSString.class] ? cf_device[@"TimeZone"] : nil;
    if (timeZoneIdentifier.length > 0) {
      NSTimeZone *defaultZone = [NSTimeZone defaultTimeZone];
      NSTimeZone *systemZone = [NSTimeZone systemTimeZone];
      NSTimeZone *localZone = [NSTimeZone localTimeZone];
      results[@"API.NSTimeZone.defaultTimeZone"] = HookSelfTestResult(gModHWLocaleHooksInstalled && [defaultZone.name isEqualToString:timeZoneIdentifier]);
      results[@"API.NSTimeZone.systemTimeZone"] = HookSelfTestResult(gModHWLocaleHooksInstalled && [systemZone.name isEqualToString:timeZoneIdentifier]);
      results[@"API.NSTimeZone.localTimeZone"] = HookSelfTestResult(gModHWLocaleHooksInstalled && [localZone.name isEqualToString:timeZoneIdentifier]);
      if (!gModHWLocaleHooksInstalled) {
        results[@"API.NSTimeZone.defaultTimeZone"] = @"unavailable";
        results[@"API.NSTimeZone.systemTimeZone"] = @"unavailable";
        results[@"API.NSTimeZone.localTimeZone"] = @"unavailable";
      }
    } else {
      results[@"API.NSTimeZone.defaultTimeZone"] = @"not-configured";
      results[@"API.NSTimeZone.systemTimeZone"] = @"not-configured";
      results[@"API.NSTimeZone.localTimeZone"] = @"not-configured";
    }

    NSString *networkScenario = [cf_device[@"Network"] isKindOfClass:NSString.class] ? cf_device[@"Network"] : nil;
    if (networkScenario.length > 0) {
      if (!gModHWNetworkHookInstalled || !orig_SCNetworkReachabilityGetFlags) {
        results[@"API.SCNetworkReachability.flags"] = @"unavailable";
      } else if ([networkScenario isEqualToString:@"弱网测试"]) {
        results[@"API.SCNetworkReachability.flags"] = @"partial";
      } else {
        SCNetworkReachabilityRef reachability = SCNetworkReachabilityCreateWithName(kCFAllocatorDefault, "example.com");
        SCNetworkReachabilityFlags flags = 0;
        Boolean queried = reachability && SCNetworkReachabilityGetFlags(reachability, &flags);
        BOOL matches = NO;
        if ([networkScenario isEqualToString:@"Wi-Fi"])
          matches = queried && (flags & kSCNetworkReachabilityFlagsReachable) != 0 &&
                    (flags & kSCNetworkReachabilityFlagsIsWWAN) == 0;
        else if ([networkScenario isEqualToString:@"蜂窝网络"])
          matches = queried && (flags & kSCNetworkReachabilityFlagsReachable) != 0 &&
                    (flags & kSCNetworkReachabilityFlagsIsWWAN) != 0;
        else if ([networkScenario isEqualToString:@"离线测试"])
          matches = queried && (flags & kSCNetworkReachabilityFlagsReachable) == 0;
        results[@"API.SCNetworkReachability.flags"] = HookSelfTestResult(matches);
        if (reachability) CFRelease(reachability);
      }
    } else {
      results[@"API.SCNetworkReachability.flags"] = @"not-configured";
    }
  }
  return [results copy];
}

// UIKit processes are admitted by the Substrate filter, but only processes with a valid profile install hooks.
__attribute__((__constructor__)) static void _MSInitialize(void) {
  ProcessPendingKeychainCleanup();
  initPrefFile();
  if (cf_device == nil || [cf_device count] == 0) {
    NSLog(@"[mod_hw] No valid profile for this process; skipping Hook installation.");
    WriteModHWRuntimeStatus(@"no-valid-profile");
    return;
  }
  dlopen("/System/Library/Frameworks/CoreTelephony.framework/CoreTelephony", RTLD_NOW);
  dlopen("/System/Library/Frameworks/CoreLocation.framework/CoreLocation", RTLD_NOW);
  NSNumber *memoryGB = [cf_device[@"MemoryGB"] isKindOfClass:NSNumber.class] ? cf_device[@"MemoryGB"] : nil;
  if (memoryGB.integerValue >= 2 && memoryGB.integerValue <= 16 && (memoryGB.integerValue % 2) == 0)
    gModHWConfiguredMemoryBytes = (uint64_t)memoryGB.unsignedLongLongValue * 1024ULL * 1024ULL * 1024ULL;
  NSNumber *latitude = [cf_device[@"Latitude"] isKindOfClass:NSNumber.class] ? cf_device[@"Latitude"] : nil;
  NSNumber *longitude = [cf_device[@"Longitude"] isKindOfClass:NSNumber.class] ? cf_device[@"Longitude"] : nil;
  if (latitude && longitude && isfinite(latitude.doubleValue) && isfinite(longitude.doubleValue) &&
      fabs(latitude.doubleValue) <= 90.0 && fabs(longitude.doubleValue) <= 180.0) {
    gModHWConfiguredCoordinate = CLLocationCoordinate2DMake(latitude.doubleValue, longitude.doubleValue);
    gModHWLocationConfigured = YES;
  }
  initGlobalSysCtl();
  MobileGestaltHooker();
  hook_sysctlbyname();
  hook_operating_system_version_apis();
  hook_sysctl();
  HookLocaleAndNetworkEnvironment();
  hook_test_device_metrics();
  hook_uname();
  CTMobileEquipmentInfo_setIMEI();
  CTMobileEquipmentInfo_setMEID();
  HOOK_IDFA();
  HOOK_IDFV();
  // Publish a current-PID Hook report as soon as installation is complete.
  // The field probes include CoreLocation, IDFA and reachability calls; doing
  // them inside dyld's constructor stalls the target app's launch thread.
  gModHWFieldTests = @{};
  gModHWFieldTestsPending = YES;
  WriteModHWRuntimeStatus(@"hooks-initialized");
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
    @autoreleasepool {
      NSDictionary *fieldTests = RunHookFieldSelfTest();
      @synchronized([NSObject class]) {
        gModHWFieldTests = [fieldTests copy];
        gModHWFieldTestsPending = NO;
      }
      WriteModHWRuntimeStatus(@"hooks-initialized");
    }
  });
}
//////////////////////////////////////////////////////////
//CoreTelephony
//////////////////////////////////////////////////////////
#define HOOK_CORE_TELEPHONY(RET, ...) HOOK_FUNCTION(RET, /System/Library/Frameworks/CoreTelephony.framework/CoreTelephony, __VA_ARGS__)
// #define FIRMWARE_VERSION "5.30.01"


HOOK_CORE_TELEPHONY(CFStringRef, _CTSettingCopyMyPhoneNumber) {
  NSString *phoneNumber = [cf_device[@"PhoneNumber"] isKindOfClass:NSString.class]
      ? cf_device[@"PhoneNumber"] : nil;
  if (phoneNumber.length > 0) return CFStringCreateCopy(kCFAllocatorDefault, (__bridge CFStringRef)phoneNumber);
  return __CTSettingCopyMyPhoneNumber ? __CTSettingCopyMyPhoneNumber() : NULL;
}

static void InstallPhoneNumberHook(void) {
  static BOOL attempted = NO;
  if (attempted) return;
  attempted = YES;

  const char *libraryPath = "/System/Library/Frameworks/CoreTelephony.framework/CoreTelephony";
  void *library = dlopen(libraryPath, RTLD_LAZY | RTLD_LOCAL);
  MSImageRef image = CallMSGetImageByName(libraryPath);
  const char *symbolNames[] = {
    "__CTSettingCopyMyPhoneNumber",
    "_CTSettingCopyMyPhoneNumber",
    "CTSettingCopyMyPhoneNumber",
    NULL
  };
  void *symbol = NULL;
  for (NSUInteger i = 0; symbolNames[i] != NULL && symbol == NULL; i++) {
    symbol = CallMSFindSymbol(image, symbolNames[i]);
    if (symbol == NULL) symbol = CallMSFindSymbol(NULL, symbolNames[i]);
    if (symbol == NULL && library != NULL) symbol = dlsym(library, symbolNames[i]);
  }

  if (symbol == NULL) {
    NSLog(@"[mod_hw] CoreTelephony phone-number entry point is not exported in this OS build.");
    return;
  }

  gModHWPhoneNumberEntryPoint = (CopyPhoneNumberFunction)MGSymbolCallable(symbol);
  // The constructor-based HOOK_FUNCTION may already have installed this hook.
  // If its dlsym lookup missed the symbol, retry with Substrate's image lookup.
  if (__CTSettingCopyMyPhoneNumber == NULL) {
    CallMSHookFunction(MGSymbolCallable(symbol), (void *)$_CTSettingCopyMyPhoneNumber,
                       (void **)&__CTSettingCopyMyPhoneNumber);
  }
  gModHWPhoneNumberHookInstalled = (__CTSettingCopyMyPhoneNumber != NULL);
  if (!gModHWPhoneNumberHookInstalled) {
    NSLog(@"[mod_hw] CoreTelephony phone-number hook could not be installed.");
  } else {
    NSLog(@"[mod_hw] CoreTelephony phone-number hook installed; target API can be verified.");
  }
}

HOOK_CORE_TELEPHONY(CFStringRef, _CTSIMSupportGetSIMStatus) {
  // NSLog(@"xxxxxxx00");
  return CFSTR("kCTSIMSupportSIMStatusReady");
}

HOOK_CORE_TELEPHONY(CFStringRef, _CTSIMSupportGetSIMTrayStatus) {
  // NSLog(@"xxxxxxx001");
  return CFSTR("kCTSIMSupportSIMTrayInsertedWithSIM");
}

// HOOK_CORE_TELEPHONY(PINT, _CTServerConnectionCopyFirmwareVersion, PCORE_TELEPHONY_ERROR_STATUS Status, PVOID Connection, CFStringRef *FirmwareVersion) {
//   // NSLog(@"xxxxxxx1");
//   PINT Data = __CTServerConnectionCopyFirmwareVersion(Status, Connection, FirmwareVersion);
//   // if (FirmwareVersion != NULL) {
//     // NSLog(@"xxxxxxx1:%@", FirmwareVersion);
//     // *FirmwareVersion = CFStringCreateWithCString(0, FIRMWARE_VERSION, kCFStringEncodingMacRoman);
//     // NSLog(@"xxxxxxx1:%@", FirmwareVersion);
//   // }
//   return Data;
// }

// HOOK_CORE_TELEPHONY(PINT, _CTServerConnectionCopyMobileEquipmentInfo, struct CTResult* Status, CTServerConnectionRef conn, CFMutableDictionaryRef* Dictionary) {
//   CFStringRef Keys[7];
//   CFStringRef Values[7];
//   CFStringRef FirmwareVersion;
//   Keys[0] = kCTMobileEquipmentInfoIMEI;
//   Keys[1] = kCTMobileEquipmentInfoICCID;
//   Keys[2] = kCTMobileEquipmentInfoIMSI;
//   Keys[3] = kCTMobileEquipmentInfoMEID;
//   Keys[4] = kCTMobileEquipmentInfoCurrentMobileId;
//   Keys[5] = kCTMobileEquipmentInfoMIN;
//   Keys[6] = kCTMobileEquipmentInfoCurrentSubscriberId;
//   Values[0] = CFSTR(IMEI);
//   Values[1] = CFSTR(ICCID);
//   Values[2] = CFSTR(IMSI);
//   Values[3] = CFSTR(MEID);
//   Values[4] = CFSTR(MEID);
//   Values[5] = CFSTR(SubscriberId);
//   Values[6] = CFSTR(SubscriberId);
//   NSLog(@"xxxxxxx2");
//   PINT Data = __CTServerConnectionCopyMobileEquipmentInfo(Status, conn, Dictionary);
//   // NSLog(@"MobileEquipmentInfo:%@", Dictionary);
//   Data = $_CTServerConnectionCopyFirmwareVersion(Status, conn, &FirmwareVersion);
//   *Dictionary = CFDictionaryCreateMutable(NULL, 0, &kCFTypeDictionaryKeyCallBacks, &kCFTypeDictionaryValueCallBacks);
//   for(INT i = 0; i < 7; i++) {
//     CFDictionaryAddValue(*Dictionary, Keys[i], Values[i]); 
//   }
//   return Data;
// }

// HOOK_CORE_TELEPHONY(PINT, _CTServerConnectionCopyMobileIdentity, PCORE_TELEPHONY_ERROR_STATUS Status, PVOID Connection, CFStringRef *Imei){
//   NSLog(@"xxxxxxx3");
//   PINT Data = __CTServerConnectionCopyMobileIdentity(Status, Connection, Imei);
//   *Imei = CFStringCreateWithCString(0, IMEI, kCFStringEncodingMacRoman);
//   return Data;
// }

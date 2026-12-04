#import <Preferences/PSListController.h>

@interface KSHideBypassRootListController : PSListController
@end

@implementation KSHideBypassRootListController

- (NSArray *)specifiers {
    if (!_specifiers) {
        _specifiers = [self loadSpecifiersFromPlistName:@"Root" target:self];
    }
    return _specifiers;
}

@end

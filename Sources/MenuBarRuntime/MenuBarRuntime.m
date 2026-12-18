#import "MenuBarRuntime.h"
#import <dlfcn.h>
#import <objc/runtime.h>

// No private headers or link-time symbols. Keep Objective-C exception
// handling on this side of the Swift boundary, including during teardown.
@protocol MBConfigurationAPI
- (instancetype)initWithAllowedSystemItems:(NSArray<NSNumber *> *)items
                 allowedBundleIdentifiers:(NSArray<NSString *> *)identifiers;
@end

@protocol MBAssertionAPI
- (void)activateWithConfiguration:(id)configuration
               completionHandler:(void (^)(NSError *error))completion;
- (void)invalidate;
@end

static Class configurationClass;
static Class assertionClass;

static BOOL matches(Class cls, SEL selector, const char *encoding) {
    Method method = class_getInstanceMethod(cls, selector);
    const char *actual = method ? method_getTypeEncoding(method) : NULL;
    return actual && strcmp(actual, encoding) == 0;
}

@implementation MBVisibilityToken {
    id<MBAssertionAPI> _assertion;
    id _configuration;
}

+ (BOOL)isSupported {
    static dispatch_once_t once;
    static BOOL supported;
    dispatch_once(&once, ^{
        @try {
            // The Objective-C classes must remain loaded for the process lifetime.
            if (!dlopen("/System/Library/PrivateFrameworks/MenuBarClientCore.framework/MenuBarClientCore",
                        RTLD_LOCAL | RTLD_NOW)) return;
            configurationClass = NSClassFromString(@"MBAssessmentModeConfiguration");
            assertionClass = NSClassFromString(@"MBAssessmentModeAssertion");
            supported = configurationClass && assertionClass &&
                matches(configurationClass, @selector(initWithAllowedSystemItems:allowedBundleIdentifiers:),
                        "@32@0:8@16@24") &&
                matches(assertionClass, @selector(init), "@16@0:8") &&
                matches(assertionClass, @selector(activateWithConfiguration:completionHandler:),
                        "v32@0:8@16@?24") &&
                matches(assertionClass, @selector(invalidate), "v16@0:8");
        } @catch (NSException *exception) {
            supported = NO;
        }
    });
    return supported;
}

+ (instancetype)startWithBundles:(NSArray<NSString *> *)bundles
                    systemItems:(NSArray<NSNumber *> *)items
                     completion:(void (^)(BOOL))completion {
    if (![self isSupported] || bundles.count == 0) return nil;
    MBVisibilityToken *token = [self new];
    @try {
        token->_configuration = [(id<MBConfigurationAPI>)[configurationClass alloc]
            initWithAllowedSystemItems:[items copy] allowedBundleIdentifiers:[bundles copy]];
        token->_assertion = [[assertionClass alloc] init];
        if (!token->_configuration || !token->_assertion) return nil;
        [token->_assertion activateWithConfiguration:token->_configuration
                                  completionHandler:^(NSError *error) { completion(error == nil); }];
        return token;
    } @catch (NSException *exception) {
        [token invalidate];
        return nil;
    }
}

- (void)invalidate {
    id<MBAssertionAPI> active = _assertion;
    _assertion = nil;
    @try {
        [active invalidate];
    } @catch (NSException *exception) {
        // Even if explicit invalidation fails, drop our last reference.
    }
}

- (void)dealloc {
    [self invalidate];
}
@end

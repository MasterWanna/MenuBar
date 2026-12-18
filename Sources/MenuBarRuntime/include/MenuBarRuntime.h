#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Owns one process-scoped MenuBarAgent visibility request.
@interface MBVisibilityToken : NSObject
+ (BOOL)isSupported;
+ (nullable instancetype)startWithBundles:(NSArray<NSString *> *)bundles
                             systemItems:(NSArray<NSNumber *> *)items
                              completion:(void (^)(BOOL success))completion
    NS_SWIFT_NAME(start(bundles:systemItems:completion:));
- (void)invalidate;
@end

NS_ASSUME_NONNULL_END

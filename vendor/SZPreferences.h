#pragma once

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// The bridge and the archive agent must use the app's store, not a second defaults suite.
@protocol SZPreferences <NSObject>
@property (nonatomic, readonly) BOOL inMemory;
- (nullable id)objectForKey:(NSString*)key;
- (nullable NSString*)stringForKey:(NSString*)key;
- (BOOL)boolForKey:(NSString*)key;
- (NSInteger)integerForKey:(NSString*)key;
- (void)setObject:(nullable id)value forKey:(NSString*)key NS_SWIFT_NAME(set(_:forKey:));
@end

typedef id<SZPreferences> _Nonnull (*SZWorkDirPreferencesProvider)(void);
FOUNDATION_EXPORT void SZSetWorkDirPreferencesProvider(SZWorkDirPreferencesProvider provider);

NS_ASSUME_NONNULL_END

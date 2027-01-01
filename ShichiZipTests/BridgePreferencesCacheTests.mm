#import <XCTest/XCTest.h>

#import "../ShichiZip/Bridge/SZBridgeCommon.h"

@interface BridgePreferencesCacheTests : XCTestCase
@end

@implementation BridgePreferencesCacheTests

- (void)testCachedDefaultsAndLocalizationRefreshAfterLanguageChanges {
    id<SZPreferences> defaults = SZSharedPreferences();
    if (!defaults.inMemory) {
        XCTFail(@"Test host must install in-memory preferences");
        return;
    }
    NSBundle* baseBundle = SZLocalizationBundle();
    XCTAssertTrue(defaults == SZSharedPreferences());
    XCTAssertTrue(baseBundle == SZLocalizationBundle());

    id originalLanguage = [defaults objectForKey:@"LanguageOverride"];
    NSString* key = @"app.fileManager.statusFiles";
    NSString* baseValue = [baseBundle localizedStringForKey:key value:nil table:@"App"];

    @try {
        for (NSString* language in @[ @"en", @"zh-Hans", @"en" ]) {
            [defaults setObject:language forKey:@"LanguageOverride"];
            XCTAssertEqualObjects([defaults stringForKey:@"LanguageOverride"], language);
            XCTAssertEqualObjects(SZLocalizedString(key), [language isEqualToString:@"en"] ? @"files" : @"个文件");
        }

        for (NSString* language in @[ @"missing-language", @"" ]) {
            [defaults setObject:language forKey:@"LanguageOverride"];
            XCTAssertEqualObjects(SZLocalizedString(key), baseValue);
        }
        XCTAssertEqualObjects(SZLocalizedString(@"bridge.cache.missing-key"), @"bridge.cache.missing-key");
    } @finally {
        [defaults setObject:originalLanguage forKey:@"LanguageOverride"];
        SZLocalizedString(key);
    }
}

@end

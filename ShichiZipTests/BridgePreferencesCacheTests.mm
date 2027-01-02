#import <XCTest/XCTest.h>

#import "../ShichiZip/Bridge/SZBridgeCommon.h"

@interface BridgePreferencesCacheTests : XCTestCase
@end

@implementation BridgePreferencesCacheTests

- (void)testUpstreamEscapesAreDecodedBeforeSubstitutingArchivePaths {
    XCTAssertEqualObjects(SZDecodedUpstreamTemplate(@"one\\r\\ntwo\\n\\t{0}"), @"one\r\ntwo\n\t{0}");
    id<SZPreferences> defaults = SZSharedPreferences();
    if (!defaults.inMemory) {
        XCTFail(@"Test host must install in-memory preferences");
        return;
    }
    id originalLanguage = [defaults objectForKey:@"LanguageOverride"];
    NSString* key = @"archive.cannotUpdateFile";
    NSString* path = @"/tmp/\\new\\tab\\r\\n{0}%@.7z";
    @try {
        for (NSString* language in @[ @"de", @"ja", @"fr", @"ru" ]) {
            [defaults setObject:language forKey:@"LanguageOverride"];
            NSString* text = SZLocalizedStringIfPresent(key, NO);
            XCTAssertTrue([text containsString:@"\n"], @"%@", language);
            XCTAssertFalse([text containsString:@"\\n"], @"%@", language);
            NSString* message = SZLocalizedStringWithFirstPlaceholder(key, path);
            XCTAssertTrue([message containsString:path], @"%@", language);
            XCTAssertEqualObjects(message, [text stringByReplacingOccurrencesOfString:@"{0}" withString:path]);
        }
    } @finally {
        [defaults setObject:originalLanguage forKey:@"LanguageOverride"];
        SZLocalizedString(key);
    }
}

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

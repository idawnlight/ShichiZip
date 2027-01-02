// SZBridgeCommon.mm — Shared bridge infrastructure (codecs, password, GUIDs)

// This TU defines INITGUID so all IID constants are instantiated here
#define INITGUID

#include "SZBridgeCommon.h"
#include "CPP/Windows/ErrorMsg.h"
#include <os/lock.h>

__attribute__((constructor)) static void SZRegisterWorkDirPreferences(void) {
    SZSetWorkDirPreferencesProvider(SZSharedPreferences);
}

NSString* const SZArchiveErrorDomain = @"SZArchiveErrorDomain";
NSString* const SZArchiveMutationCommittedErrorKey = @"SZArchiveMutationCommitted";
NSString* const SZArchiveMutationReopenFailedErrorKey = @"SZArchiveMutationReopenFailed";

int SZPosixErrorCodeFromSystemError(UInt32 errorCode) {
    if (errorCode == 0) {
        return 0;
    }
    if ((errorCode & 0x80000000u) == 0) {
        return (int)errorCode;
    }
    // Only HRESULTs tagged with 7-Zip's system-error facility wrap errno.
    if ((errorCode & 0xFFFF0000u) == (((UInt32)MY_FACILITY_WRes << 16) | 0x80000000u)) {
        return (int)(errorCode & 0xFFFFu);
    }
    return 0;
}

NSString* SZFormatSystemErrorMessage(UInt32 errorCode) {
    if (const int posixCode = SZPosixErrorCodeFromSystemError(errorCode); posixCode > 0) {
        NSError* posixError = [NSError errorWithDomain:NSPOSIXErrorDomain code:posixCode userInfo:nil];
        return posixError.localizedFailureReason ?: posixError.localizedDescription;
    }
    return ToNS(NWindows::NError::MyFormatMessage(errorCode));
}

// ============================================================
// Shared preferences and localization
// ============================================================

NSBundle* SZLocalizationBundle(void) {
    static NSBundle* bundle;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        NSString* identifier = @"ee.dawn.ShichiZip.Localization";
        bundle = [NSBundle bundleWithIdentifier:identifier];
        if (bundle) {
            return;
        }

        NSMutableArray<NSURL*>* candidateURLs = [NSMutableArray array];
        NSURL* privateFrameworksURL = [[NSBundle mainBundle] privateFrameworksURL];
        if (privateFrameworksURL) {
            [candidateURLs addObject:[privateFrameworksURL URLByAppendingPathComponent:@"ShichiZipLocalization.framework"
                                                                           isDirectory:YES]];
        }
        [candidateURLs addObject:[[[NSBundle mainBundle] bundleURL]
                                     URLByAppendingPathComponent:@"Contents/Frameworks/ShichiZipLocalization.framework"
                                                     isDirectory:YES]];
        [candidateURLs addObject:[[[[[NSBundle mainBundle] bundleURL] URLByDeletingLastPathComponent]
                                     URLByDeletingLastPathComponent]
                                     URLByAppendingPathComponent:@"Frameworks/ShichiZipLocalization.framework"
                                                     isDirectory:YES]];

        for (NSURL* candidateURL in candidateURLs) {
            NSBundle* candidateBundle = [NSBundle bundleWithURL:candidateURL];
            if ([candidateBundle.bundleIdentifier isEqualToString:identifier]) {
                bundle = candidateBundle;
                return;
            }
        }
        bundle = [NSBundle mainBundle];
    });
    return bundle;
}

static NSBundle* SZPreferredLocalizationBundle(NSBundle* baseBundle) {
    static os_unfair_lock lock = OS_UNFAIR_LOCK_INIT;
    static NSString* cachedOverride;
    static NSBundle* cachedBundle;
    NSString* override = [SZSharedPreferences() stringForKey:@"LanguageOverride"] ?: @"";

    os_unfair_lock_lock(&lock);
    if (!cachedBundle || ![cachedOverride isEqualToString:override]) {
        cachedOverride = [override copy];
        cachedBundle = baseBundle;
        if (override.length > 0) {
            NSString* path = [baseBundle pathForResource:override ofType:@"lproj"];
            NSBundle* overrideBundle = path ? [NSBundle bundleWithPath:path] : nil;
            if (overrideBundle) {
                cachedBundle = overrideBundle;
            }
        }
    }
    NSBundle* bundle = cachedBundle;
    os_unfair_lock_unlock(&lock);
    return bundle;
}

static NSString* _Nullable SZLocalizedStringInBundle(NSBundle* bundle, NSString* key) {
    NSString* appValue = [bundle localizedStringForKey:key value:nil table:@"App"];
    if (![appValue isEqualToString:key])
        return appValue;
    NSString* upstreamValue = [bundle localizedStringForKey:key value:nil table:@"Upstream"];
    return [upstreamValue isEqualToString:key] ? nil : SZDecodedUpstreamTemplate(upstreamValue);
}

NSString* _Nullable SZLocalizedStringIfPresent(NSString* key, BOOL allowFallback) {
    NSBundle* baseBundle = SZLocalizationBundle();
    NSBundle* bundle = SZPreferredLocalizationBundle(baseBundle);
    NSString* value = SZLocalizedStringInBundle(bundle, key);
    if (value || !allowFallback)
        return value;
    if (bundle != baseBundle) {
        value = SZLocalizedStringInBundle(baseBundle, key);
    }
    if (!value && baseBundle != [NSBundle mainBundle]) {
        value = SZLocalizedStringInBundle([NSBundle mainBundle], key);
    }
    return value;
}

NSString* SZLocalizedString(NSString* key) {
    return SZLocalizedStringIfPresent(key, YES) ?: key;
}

// ============================================================
// Codec manager singleton
// ============================================================

CCodecs* _Nullable SZGetCodecs() {
    static CCodecs* codecs = []() -> CCodecs* {
        CrcGenerateTable();

        CCodecs* loadedCodecs = new CCodecs;
        if (loadedCodecs->Load() != S_OK) {
            delete loadedCodecs;
            return nullptr;
        }

        return loadedCodecs;
    }();

    return codecs;
}

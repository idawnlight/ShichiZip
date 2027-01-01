// SZBridgeCommon.h — Shared includes and helpers for the 7-Zip bridge
// All .mm files in Bridge/ should include this instead of duplicating setup

#pragma once

// Workaround for BOOL typedef conflict between 7-Zip (int) and ObjC (bool on arm64)
#import "../../vendor/SZPreferences.h"
#import "SZArchive.h"
#import "SZOperationSession.h"
#import <Foundation/Foundation.h>

#ifdef __cplusplus
#define BOOL BOOL_7Z_COMPAT
#if __has_include("CPP/Common/MyWindows.h")
#include "C/7zCrc.h"
#include "CPP/7zip/Archive/IArchive.h"
#include "CPP/7zip/Common/FileStreams.h"
#include "CPP/7zip/Common/StreamObjects.h"
#include "CPP/7zip/ICoder.h"
#include "CPP/7zip/IPassword.h"
#include "CPP/7zip/PropID.h"
#include "CPP/7zip/UI/Common/IFileExtractCallback.h"
#include "CPP/7zip/UI/Common/LoadCodecs.h"
#include "CPP/7zip/UI/Common/OpenArchive.h"
#include "CPP/Common/IntToString.h"
#include "CPP/Common/MyString.h"
#include "CPP/Common/MyWindows.h"
#include "CPP/Windows/FileDir.h"
#include "CPP/Windows/FileFind.h"
#include "CPP/Windows/FileName.h"
#include "CPP/Windows/PropVariant.h"
#include "CPP/Windows/PropVariantConv.h"
#include "CPP/Windows/TimeUtils.h"
#elif __has_include("../../vendor/7zip/CPP/Common/MyWindows.h")
#include "../../vendor/7zip/C/7zCrc.h"
#include "../../vendor/7zip/CPP/7zip/Archive/IArchive.h"
#include "../../vendor/7zip/CPP/7zip/Common/FileStreams.h"
#include "../../vendor/7zip/CPP/7zip/Common/StreamObjects.h"
#include "../../vendor/7zip/CPP/7zip/ICoder.h"
#include "../../vendor/7zip/CPP/7zip/IPassword.h"
#include "../../vendor/7zip/CPP/7zip/PropID.h"
#include "../../vendor/7zip/CPP/7zip/UI/Common/IFileExtractCallback.h"
#include "../../vendor/7zip/CPP/7zip/UI/Common/LoadCodecs.h"
#include "../../vendor/7zip/CPP/7zip/UI/Common/OpenArchive.h"
#include "../../vendor/7zip/CPP/Common/IntToString.h"
#include "../../vendor/7zip/CPP/Common/MyString.h"
#include "../../vendor/7zip/CPP/Common/MyWindows.h"
#include "../../vendor/7zip/CPP/Windows/FileDir.h"
#include "../../vendor/7zip/CPP/Windows/FileFind.h"
#include "../../vendor/7zip/CPP/Windows/FileName.h"
#include "../../vendor/7zip/CPP/Windows/PropVariant.h"
#include "../../vendor/7zip/CPP/Windows/PropVariantConv.h"
#include "../../vendor/7zip/CPP/Windows/TimeUtils.h"
#elif __has_include("../../vendor/7zip-zstd/CPP/Common/MyWindows.h")
#include "../../vendor/7zip-zstd/C/7zCrc.h"
#include "../../vendor/7zip-zstd/CPP/7zip/Archive/IArchive.h"
#include "../../vendor/7zip-zstd/CPP/7zip/Common/FileStreams.h"
#include "../../vendor/7zip-zstd/CPP/7zip/Common/StreamObjects.h"
#include "../../vendor/7zip-zstd/CPP/7zip/ICoder.h"
#include "../../vendor/7zip-zstd/CPP/7zip/IPassword.h"
#include "../../vendor/7zip-zstd/CPP/7zip/PropID.h"
#include "../../vendor/7zip-zstd/CPP/7zip/UI/Common/IFileExtractCallback.h"
#include "../../vendor/7zip-zstd/CPP/7zip/UI/Common/LoadCodecs.h"
#include "../../vendor/7zip-zstd/CPP/7zip/UI/Common/OpenArchive.h"
#include "../../vendor/7zip-zstd/CPP/Common/IntToString.h"
#include "../../vendor/7zip-zstd/CPP/Common/MyString.h"
#include "../../vendor/7zip-zstd/CPP/Common/MyWindows.h"
#include "../../vendor/7zip-zstd/CPP/Windows/FileDir.h"
#include "../../vendor/7zip-zstd/CPP/Windows/FileFind.h"
#include "../../vendor/7zip-zstd/CPP/Windows/FileName.h"
#include "../../vendor/7zip-zstd/CPP/Windows/PropVariant.h"
#include "../../vendor/7zip-zstd/CPP/Windows/PropVariantConv.h"
#include "../../vendor/7zip-zstd/CPP/Windows/TimeUtils.h"
#else
#error "7-Zip headers not found"
#endif
#undef BOOL

#include "../../vendor/SZStringConversion.h"
#endif

NS_ASSUME_NONNULL_BEGIN

// ============================================================
// Error helpers
// ============================================================

extern NSString* const SZArchiveErrorDomain;

#ifdef __cplusplus
int SZPosixErrorCodeFromSystemError(UInt32 errorCode);
NSString* SZFormatSystemErrorMessage(UInt32 errorCode);
#endif

static inline NSError* SZMakeError(NSInteger code, NSString* desc) {
    return [NSError errorWithDomain:SZArchiveErrorDomain
                               code:code
                           userInfo:@ { NSLocalizedDescriptionKey : desc }];
}

static inline NSError* SZMakeDetailedError(NSInteger code, NSString* desc, NSString* _Nullable failureReason) {
    if (!failureReason || failureReason.length == 0) {
        return SZMakeError(code, desc);
    }

    return [NSError errorWithDomain:SZArchiveErrorDomain
                               code:code
                           userInfo:@ {
                               NSLocalizedDescriptionKey : desc,
                               NSLocalizedFailureReasonErrorKey : failureReason,
                           }];
}

FOUNDATION_EXPORT id<SZPreferences> SZSharedPreferences(void);
FOUNDATION_EXPORT NSBundle* SZLocalizationBundle(void);

/// Look up a localized string: checks App.strings first, then Upstream.strings.
/// Mirrors the SZL10n.string() Swift API for use in Objective-C bridge code.
FOUNDATION_EXPORT NSString* SZLocalizedString(NSString* key);
FOUNDATION_EXPORT NSString* _Nullable SZLocalizedStringIfPresent(NSString* key, BOOL allowFallback);

// The generated Upstream table stores literal escapes. Decode the template,
// never the supplied path. Keep this in sync with SZL10n.decodedUpstreamTemplate.
static inline NSString* SZDecodedUpstreamTemplate(NSString* text) {
    if (![text containsString:@"\\"])
        return text;
    text = [text stringByReplacingOccurrencesOfString:@"\\r\\n" withString:@"\r\n"];
    text = [text stringByReplacingOccurrencesOfString:@"\\n" withString:@"\n"];
    return [text stringByReplacingOccurrencesOfString:@"\\t" withString:@"\t"];
}

static inline NSString* SZLocalizedStringReplacingPlaceholder(NSString* key,
    NSString* placeholder,
    NSString* _Nullable value) {
    return [SZLocalizedString(key) stringByReplacingOccurrencesOfString:placeholder
                                                             withString:value ?: @""];
}

static inline NSString* SZLocalizedStringWithFirstPlaceholder(NSString* key,
    NSString* _Nullable value) {
    return SZLocalizedStringReplacingPlaceholder(key, @"{0}", value);
}

static NSString* const SZSettingsDidChangeNotificationName = @"SZSettingsDidChange";
static NSString* const SZSettingsDidChangeKeyUserInfoKey = @"key";
static NSString* const SZExtractionMemoryLimitEnabledPreferenceKey = @"MemLimitEnabled";
static NSString* const SZExtractionMemoryLimitGBPreferenceKey = @"MemLimitGB";

static inline uint32_t SZRoundUpByteCountToGB(uint64_t byteCount) {
    if (byteCount == 0) {
        return 1;
    }

    const uint64_t rounded = 1 + ((byteCount - 1) >> 30);
    return rounded > UINT32_MAX ? UINT32_MAX : (uint32_t)rounded;
}

static inline BOOL SZExtractionMemoryLimitIsEnabled(void) {
    return [SZSharedPreferences() boolForKey:SZExtractionMemoryLimitEnabledPreferenceKey];
}

static inline uint32_t SZConfiguredExtractionMemoryLimitGB(void) {
    const NSInteger storedValue = [SZSharedPreferences() integerForKey:SZExtractionMemoryLimitGBPreferenceKey];
    return storedValue > 0 ? (uint32_t)storedValue : 4;
}

static inline uint64_t SZConfiguredExtractionMemoryLimitBytes(void) {
    return ((uint64_t)SZConfiguredExtractionMemoryLimitGB()) << 30;
}

static inline void SZPostSettingsDidChange(NSString* key) {
    [[NSNotificationCenter defaultCenter] postNotificationName:SZSettingsDidChangeNotificationName
                                                        object:nil
                                                      userInfo:@ { SZSettingsDidChangeKeyUserInfoKey : key }];
}

static inline void SZPersistExtractionMemoryLimitGB(uint32_t limitGB) {
    const NSInteger resolvedLimitGB = MAX((NSInteger)limitGB, 1);
    id<SZPreferences> defaults = SZSharedPreferences();
    [defaults setObject:@YES forKey:SZExtractionMemoryLimitEnabledPreferenceKey];
    [defaults setObject:@(resolvedLimitGB) forKey:SZExtractionMemoryLimitGBPreferenceKey];
    SZPostSettingsDidChange(SZExtractionMemoryLimitEnabledPreferenceKey);
    SZPostSettingsDidChange(SZExtractionMemoryLimitGBPreferenceKey);
}

// ============================================================
// Codec manager singleton
// ============================================================

#ifdef __cplusplus
CCodecs* _Nullable SZGetCodecs(void);

// ============================================================
// String conversion: UString <-> NSString
// ============================================================
static inline UString ToU(NSString* _Nullable s) {
    return SZToUString(s);
}

static inline NSString* ToNS(const UString& u) {
    return SZToNSString(u);
}

// Convert a C string to NSString without returning nil; invalid UTF-8
// falls back to Mac Roman.
static inline NSString* NSFromCString(const char* _Nullable cstr) {
    if (!cstr)
        return @"";
    NSString* utf8 = [[NSString alloc] initWithUTF8String:cstr];
    if (utf8)
        return utf8;
    NSString* fallback = [[NSString alloc] initWithCString:cstr
                                                  encoding:NSMacOSRomanStringEncoding];
    return fallback ?: @"";
}

// ============================================================
// Archive property helpers
// ============================================================

static inline NSString* _Nullable ItemStr(IInArchive* _Nonnull ar, UInt32 i, PROPID p) {
    NWindows::NCOM::CPropVariant v;
    if (ar->GetProperty(i, p, &v) != S_OK)
        return nil;
    if (v.vt == VT_BSTR && v.bstrVal)
        return ToNS(UString(v.bstrVal));
    return nil;
}

static inline NSNumber* _Nullable ItemU64Number(IInArchive* _Nonnull ar, UInt32 i, PROPID p) {
    NWindows::NCOM::CPropVariant v;
    if (ar->GetProperty(i, p, &v) != S_OK)
        return nil;
    if (v.vt == VT_UI8)
        return @(v.uhVal.QuadPart);
    if (v.vt == VT_UI4)
        return @(v.ulVal);
    return nil;
}

static inline uint64_t ItemU64(IInArchive* _Nonnull ar, UInt32 i, PROPID p) {
    return ItemU64Number(ar, i, p).unsignedLongLongValue;
}

static inline int ItemBool(IInArchive* _Nonnull ar, UInt32 i, PROPID p) {
    NWindows::NCOM::CPropVariant v;
    if (ar->GetProperty(i, p, &v) != S_OK)
        return 0;
    return (v.vt == VT_BOOL && v.boolVal != VARIANT_FALSE) ? 1 : 0;
}

static inline NSDate* _Nullable ItemDate(IInArchive* _Nonnull ar, UInt32 i, PROPID p) {
    NWindows::NCOM::CPropVariant v;
    if (ar->GetProperty(i, p, &v) != S_OK || v.vt != VT_FILETIME)
        return nil;
    uint64_t ft = ((uint64_t)v.filetime.dwHighDateTime << 32) | v.filetime.dwLowDateTime;
    static const uint64_t EPOCH_DIFF = 116444736000000000ULL;
    if (ft < EPOCH_DIFF)
        return nil;
    return [NSDate dateWithTimeIntervalSince1970:(double)(ft - EPOCH_DIFF) / 10000000.0];
}
#endif

NS_ASSUME_NONNULL_END

import Foundation
import XCTest
#if SHICHIZIP_ZS_VARIANT
    @testable import ShichiZip_ZS
#else
    @testable import ShichiZip
#endif

final class SharedArchivePreferencesTests: XCTestCase {
    func testAppAndPreviewFormattersDoNotShareMutableInstances() {
        let defaults = PreferencesStore()
        defaults.set(false, forKey: "FileManager.TimestampSystemFormat")
        defaults.set(4, forKey: "FileManager.TimestampLevel")
        defaults.set(true, forKey: "FileManager.TimestampUTC")

        let appFormatter = FileManagerViewPreferences.makeListDateFormatter(defaults: defaults)
        let previewFormatter = ArchivePreviewPreferences.makeListDateFormatter(defaults: defaults)
        XCTAssertEqual(appFormatter.dateFormat, "yyyy-MM-dd HH:mm:ss.SSSSSSSSS")
        XCTAssertEqual(previewFormatter.dateFormat, "yyyy-MM-dd HH:mm:ss.SSSSSSSSS")
        XCTAssertEqual(previewFormatter.timeZone, TimeZone(secondsFromGMT: 0))

        previewFormatter.dateFormat = "yyyy"

        XCTAssertEqual(appFormatter.dateFormat, "yyyy-MM-dd HH:mm:ss.SSSSSSSSS")
        XCTAssertEqual(ArchivePreviewPreferences.makeListDateFormatter(defaults: defaults).dateFormat,
                       "yyyy-MM-dd HH:mm:ss.SSSSSSSSS")
    }

    func testNewPreviewFormatterReadsChangedTimestampPreferences() {
        let defaults = PreferencesStore()
        defaults.set(false, forKey: "FileManager.TimestampSystemFormat")
        defaults.set(0, forKey: "FileManager.TimestampLevel")
        let first = ArchivePreviewPreferences.makeListDateFormatter(defaults: defaults)
        XCTAssertEqual(first.dateFormat, "yyyy-MM-dd")

        defaults.set(2, forKey: "FileManager.TimestampLevel")
        defaults.set(true, forKey: "FileManager.TimestampUTC")
        let second = ArchivePreviewPreferences.makeListDateFormatter(defaults: defaults)

        XCTAssertEqual(second.dateFormat, "yyyy-MM-dd HH:mm:ss")
        XCTAssertEqual(second.timeZone, TimeZone(secondsFromGMT: 0))
        XCTAssertEqual(first.dateFormat, "yyyy-MM-dd")
    }

    func testReloadBundleRefreshesLanguageForAnotherPreview() {
        let defaults = PreferencesStore()
        defer { SZL10n.reloadBundle() }

        defaults.set("en", forKey: "LanguageOverride")
        SZL10n.reloadBundle(defaults: defaults)
        XCTAssertEqual(SZL10n.string("app.fileManager.statusFiles"), "files")

        defaults.set("zh-Hans", forKey: "LanguageOverride")
        SZL10n.reloadBundle(defaults: defaults)
        XCTAssertEqual(SZL10n.string("app.fileManager.statusFiles"), "个文件")

        defaults.set("en", forKey: "LanguageOverride")
        SZL10n.reloadBundle(defaults: defaults)
        XCTAssertEqual(SZL10n.string("app.fileManager.statusFiles"), "files")
    }

    func testColonLabelsApplyConfiguredFormatAndSkipUnconfiguredLocales() {
        let defaults = PreferencesStore()
        defer { SZL10n.reloadBundle() }

        for (language, suffix) in [("en", ":"), ("zh-Hans", "："), ("zh-Hant", "：")] {
            defaults.set(language, forKey: "LanguageOverride")
            SZL10n.reloadBundle(defaults: defaults)
            XCTAssertNotEqual(SZL10n.string("app.labelColon", fallback: false), "app.labelColon", language)
            for key in ["password.password", "column.path"] {
                let bareLabel = SZL10n.string(key)
                XCTAssertNotEqual(bareLabel, key)
                let label = SZL10n.colonLabel(key)
                XCTAssertEqual(label, bareLabel + suffix, language)
                XCTAssertEqual(SZL10n.colonLabel(text: label), label, language)
                XCTAssertEqual(SZL10n.strippingTrailingColon(label), bareLabel, language)
            }
            let opening = SZL10n.string("progress.opening")
            XCTAssertEqual(SZL10n.colonLabel(text: opening), opening, language)
        }

        for language in ["fr", "he", "hy", "ps", "bn"] {
            defaults.set(language, forKey: "LanguageOverride")
            SZL10n.reloadBundle(defaults: defaults)
            XCTAssertEqual(SZL10n.string("app.labelColon", fallback: false), "app.labelColon", language)
            XCTAssertNil(SZL10n.resolvedString("app.labelColon", fallback: false), language)
            for key in ["password.password", "column.path"] {
                let bareLabel = SZL10n.string(key)
                XCTAssertEqual(SZL10n.colonLabel(key), bareLabel, language)
            }
            let upstreamSpeed = SZL10n.string("progress.speed")
            XCTAssertEqual(SZL10n.strippingTrailingColon(upstreamSpeed), upstreamSpeed, language)
        }
    }

    func testLabelHelpersPreserveInteriorPunctuation() {
        for colon in [":", "：", "︓", "﹕"] {
            let label = "A:B\u{A0}\(colon)"
            XCTAssertEqual(SZL10n.colonLabel(text: label), label)
            XCTAssertEqual(SZL10n.strippingTrailingColon(" \(label)\n"), "A:B")
        }
        for ellipsis in ["…", "...", "."] {
            XCTAssertEqual(SZL10n.strippingTrailingEllipsis("\t…A.B \(ellipsis)\n"), "…A.B")
        }
    }

    func testUpstreamTemplatesInsertNamesAndCountsLiterally() {
        let name = "%@-{0}.7z"
        XCTAssertTrue(SZL10n.upstream("delete.askFile", name).contains(name))
        let multiple = SZL10n.upstream("delete.askMultiple", 73)
        XCTAssertTrue(multiple.contains("73"))
        XCTAssertFalse(multiple.contains("{0}"))
    }

    func testUpstreamEscapesAreDecodedBeforeSubstitutingArguments() {
        XCTAssertEqual(SZL10n.decodedUpstreamTemplate(#"one\r\ntwo\n\t{0}"#), "one\r\ntwo\n\t{0}")
        let defaults = PreferencesStore()
        defer { SZL10n.reloadBundle() }
        let argument = #"\new\tab\r\n{0}%@.7z"#
        for language in ["de", "ja", "fr", "ru"] {
            defaults.set(language, forKey: "LanguageOverride")
            SZL10n.reloadBundle(defaults: defaults)
            for key in ["archive.cannotUpdateFile", "archive.fileModifiedUpdatePrompt", "split.confirmSmallVolume"] {
                let template = SZL10n.string(key, fallback: false)
                XCTAssertTrue(template.contains("\n"), "\(language): \(key)")
                XCTAssertFalse(template.contains(#"\n"#), "\(language): \(key)")
                let message = SZL10n.upstream(key, argument)
                XCTAssertTrue(message.contains(argument), "\(language): \(key)")
                XCTAssertEqual(message, template.replacing("{0}", with: argument))
            }
        }
    }

    func testBundleReloadKeepsInjectedSuitesIsolatedAndClearsInvalidOverrides() {
        let english = PreferencesStore()
        let chinese = PreferencesStore()
        let fallback = PreferencesStore()
        defer { SZL10n.reloadBundle() }

        SZL10n.reloadBundle(defaults: fallback)
        let baseBundle = SZL10n.bundle
        english.set("en", forKey: "LanguageOverride")
        chinese.set("zh-Hans", forKey: "LanguageOverride")

        for defaults in [english, chinese, english] {
            SZL10n.reloadBundle(defaults: defaults)
            let expected = defaults === chinese ? "个文件" : "files"
            XCTAssertEqual(SZL10n.string("app.fileManager.statusFiles"), expected)
        }

        chinese.set("missing-language", forKey: "LanguageOverride")
        SZL10n.reloadBundle(defaults: chinese)
        XCTAssertTrue(SZL10n.bundle === baseBundle)

        english.removeObject(forKey: "LanguageOverride")
        SZL10n.reloadBundle(defaults: english)
        XCTAssertTrue(SZL10n.bundle === baseBundle)
    }
}

import Foundation
import Security
import XCTest
#if SHICHIZIP_ZS_VARIANT
    @testable import ShichiZip_ZS
#else
    @testable import ShichiZip
#endif

final class SharedUserDefaultsTests: XCTestCase {
    private let revealPreferenceKeys: [SZSettingsKey] = [
        .revealAfterExtractInFileManager,
        .revealAfterTransfer,
        .launchOpenRevealAfterExtract,
    ]

    func testIntegerEnumReadsAcceptNumericStringsAndRejectInvalidTypes() {
        let defaults = PreferencesStore()
        let key = FileManagerTimestampPreferences.displayLevelKey
        let fallback = FileManagerTimestampPreferences.DisplayLevel.nanoseconds
        XCTAssertEqual(defaults.enumValue(forKey: key, default: fallback), fallback)

        let cases: [(Any, FileManagerTimestampPreferences.DisplayLevel)] = [
            (0, .day),
            ("0", .day),
            (2.0, .second),
            ("2", .second),
            (false, .nanoseconds),
            (true, .nanoseconds),
            (1.5, .nanoseconds),
            ("invalid", .nanoseconds),
            (99, .nanoseconds),
        ]
        for (storedValue, expected) in cases {
            defaults.set(storedValue, forKey: key)
            XCTAssertEqual(defaults.enumValue(forKey: key, default: fallback), expected,
                           "Stored value: \(storedValue)")
        }
    }

    func testHostedProcessesNeverOpenProductionSuites() {
        XCTAssertTrue(SZSharedUserDefaults.isTesting)
        XCTAssertNil(SZSharedUserDefaults.appGroupIdentifier)
        let store = SZSharedUserDefaults.defaults
        XCTAssertTrue(store.inMemory)
        XCTAssertTrue(sharedBridgePreferences() === store)
        XCTAssertNil(store.object(forKey: "ShichiZip.SharedUserDefaultsMigrationVersion"))
    }

    func testInitialPreferencesAcceptArbitraryPropertyListsAndRemainWritable() throws {
        let layout = try PropertyListSerialization.data(fromPropertyList: [
            "version": 1, "sortKey": "name", "ascending": true,
            "columns": [["id": "name", "width": 360.0, "isVisible": true]],
        ] as [String: Any], format: .xml, options: 0)
        let seed: [String: Any] = ["LanguageOverride": "ja", "FileManagerShortcutPreset": 2,
                                   "SZLaunchOpenDelaySeconds": 1.75, "FileManager.ExtractSplitDestination": false,
                                   "FileManager.ListViewInfo.FSFolder": layout, "custom": ["items": [1, 2, 3]]]
        let data = try PropertyListSerialization.data(fromPropertyList: seed, format: .binary, options: 0)
        let store = SZSharedUserDefaults.testPreferences(encoded: data.base64EncodedString())
        XCTAssertTrue(store.inMemory)
        XCTAssertEqual(store.string(forKey: "LanguageOverride"), "ja")
        XCTAssertEqual(store.integer(forKey: "FileManagerShortcutPreset"), 2)
        XCTAssertEqual(store.double(forKey: "SZLaunchOpenDelaySeconds"), 1.75)
        XCTAssertFalse(store.bool(forKey: "FileManager.ExtractSplitDestination", default: true))
        XCTAssertEqual(store.data(forKey: "FileManager.ListViewInfo.FSFolder"), layout)
        XCTAssertEqual(store.dictionary(forKey: "custom")?["items"] as? [Int], [1, 2, 3])
        store.set("en", forKey: "LanguageOverride")
        XCTAssertEqual(store.string(forKey: "LanguageOverride"), "en")

        for value in [nil, "not base64", Data("not a plist".utf8).base64EncodedString()] {
            let empty = SZSharedUserDefaults.testPreferences(encoded: value)
            XCTAssertTrue(empty.inMemory)
            XCTAssertTrue(empty.keys(withPrefix: "").isEmpty)
        }
    }

    func testMemoryValuesAreIndependentPropertyListSnapshots() throws {
        let store = PreferencesStore()
        let text = NSMutableString(string: "old")
        let bytes = NSMutableData(data: Data([1, 2]))
        let rows = NSMutableArray(array: [text, bytes])
        store.set(["rows": rows], forKey: "item.1")
        text.append("-changed")
        bytes.append(Data([3]))
        rows.removeAllObjects()
        let stored = try XCTUnwrap(store.dictionary(forKey: "item.1")?["rows"] as? [Any])
        XCTAssertEqual(stored.first as? String, "old")
        XCTAssertEqual(stored.last as? Data, Data([1, 2]))
        XCTAssertNil(PreferencesStore().object(forKey: "item.1"))
        store.set(false, forKey: "other")
        XCTAssertFalse(store.bool(forKey: "other", default: true))
        store.set(nil, forKey: "item.1")
        XCTAssertEqual(store.keys(withPrefix: "item."), [])
        XCTAssertEqual(store.keys(withPrefix: ""), ["other"])
    }

    func testConcurrentWritesAndRemovalAreScopedToOneStore() {
        let store = PreferencesStore()
        DispatchQueue.concurrentPerform(iterations: 128) { index in
            store.set(index, forKey: "row.\(index)")
            if index.isMultiple(of: 2) { store.removeObject(forKey: "row.\(index)") }
        }
        XCTAssertEqual(store.keys(withPrefix: "row.").count, 64)
        for index in stride(from: 1, to: 128, by: 2) {
            XCTAssertEqual(store.integer(forKey: "row.\(index)"), index)
        }
    }

    @MainActor
    func testRecentDocumentsAreNeitherReadNorRecordedInTests() {
        RecentArchiveHistory.recordOpenedArchive(URL(fileURLWithPath: "/tmp/never-opened.7z"))
        XCTAssertTrue(RecentArchiveHistory.recentArchiveURLs.isEmpty)
        RecentArchiveHistory.clear()
        XCTAssertTrue(RecentArchiveHistory.recentArchiveURLs.isEmpty)
    }

    func testEntitledAppGroupResolutionRequiresNonAdHocSignatureAndEntitlement() {
        XCTAssertEqual(
            SZSharedUserDefaults.resolveEntitledAppGroupIdentifier(configuredIdentifier: " VNM753Y3JX.ShichiZip ",
                                                                   signingIdentifier: "ee.dawn.ShichiZip",
                                                                   signatureFlags: 0,
                                                                   entitledGroups: ["VNM753Y3JX.ShichiZip"]),
            "VNM753Y3JX.ShichiZip",
        )

        // Empty DEVELOPMENT_TEAM expands to ".ShichiZip" / ".ShichiZipZS" in Info.plist and entitlements.
        XCTAssertNil(SZSharedUserDefaults.resolveEntitledAppGroupIdentifier(configuredIdentifier: ".ShichiZip",
                                                                            signingIdentifier: "ee.dawn.ShichiZip",
                                                                            signatureFlags: 0,
                                                                            entitledGroups: [".ShichiZip"]))
        XCTAssertNil(SZSharedUserDefaults.resolveEntitledAppGroupIdentifier(configuredIdentifier: ".ShichiZipZS",
                                                                            signingIdentifier: "ee.dawn.ShichiZipZS",
                                                                            signatureFlags: 0,
                                                                            entitledGroups: [".ShichiZipZS"]))

        // Ad-hoc and linker-signed builds set .adhoc even when entitlements are embedded.
        XCTAssertNil(SZSharedUserDefaults.resolveEntitledAppGroupIdentifier(configuredIdentifier: "VNM753Y3JX.ShichiZip",
                                                                            signingIdentifier: "ee.dawn.ShichiZip",
                                                                            signatureFlags: SecCodeSignatureFlags.adhoc.rawValue,
                                                                            entitledGroups: ["VNM753Y3JX.ShichiZip"]))

        // Unsigned, missing suffix, missing entitlement, or empty configuration must fall back.
        XCTAssertNil(SZSharedUserDefaults.resolveEntitledAppGroupIdentifier(configuredIdentifier: "VNM753Y3JX.ShichiZip",
                                                                            signingIdentifier: nil,
                                                                            signatureFlags: 0,
                                                                            entitledGroups: ["VNM753Y3JX.ShichiZip"]))
        XCTAssertNil(SZSharedUserDefaults.resolveEntitledAppGroupIdentifier(configuredIdentifier: "VNM753Y3JX.",
                                                                            signingIdentifier: "ee.dawn.ShichiZip",
                                                                            signatureFlags: 0,
                                                                            entitledGroups: ["VNM753Y3JX."]))
        XCTAssertNil(SZSharedUserDefaults.resolveEntitledAppGroupIdentifier(configuredIdentifier: "VNM753Y3JX.ShichiZip",
                                                                            signingIdentifier: "ee.dawn.ShichiZip",
                                                                            signatureFlags: 0,
                                                                            entitledGroups: []))
        XCTAssertNil(SZSharedUserDefaults.resolveEntitledAppGroupIdentifier(configuredIdentifier: nil,
                                                                            signingIdentifier: "ee.dawn.ShichiZip",
                                                                            signatureFlags: 0,
                                                                            entitledGroups: ["VNM753Y3JX.ShichiZip"]))
    }

    func testFallbackSkipsStandardDefaultsMigrationAndPreservesSourceDomain() {
        let source: [String: Any] = ["FileManager.ToolbarStyle": "unified", "ShowHiddenFiles": true]
        XCTAssertFalse(SZSharedUserDefaults.migrateStandardDefaultsIfNeeded(from: source, existing: [:], to: nil) {
            XCTFail("A missing group must not remove the app domain")
        })
    }

    func testMigrationCopiesAppDomainWithoutOverwritingSharedValuesAndRemovesSource() {
        var source: [String: Any] = [
            "ShowHiddenFiles": true, "SZShowPasswordInPrompts": true,
            "FileManager.CompressArchivePathHistory": ["/tmp/archive.zip"],
            "UnrelatedPreference": "domain-owned",
        ]
        let destination = PreferencesStore()
        destination.set(false, forKey: "ShowHiddenFiles")
        XCTAssertTrue(SZSharedUserDefaults.migrateStandardDefaultsIfNeeded(from: source,
                                                                           existing: ["ShowHiddenFiles": false],
                                                                           to: destination) { source.removeAll() })
        XCTAssertTrue(source.isEmpty)
        XCTAssertEqual(destination.object(forKey: "ShowHiddenFiles") as? Bool, false)
        XCTAssertTrue(destination.bool(forKey: "SZShowPasswordInPrompts"))
        XCTAssertEqual(destination.stringArray(forKey: "FileManager.CompressArchivePathHistory"), ["/tmp/archive.zip"])
        XCTAssertEqual(destination.string(forKey: "UnrelatedPreference"), "domain-owned")
        XCTAssertFalse(SZSharedUserDefaults.migrateStandardDefaultsIfNeeded(from: ["late": true], existing: [:], to: destination) {
            XCTFail("Migration must run only once")
        })
        XCTAssertNil(destination.object(forKey: "late"))
    }

    func testSettingsMigrationPreservesBothBooleanValues() {
        for value in [false, true] {
            let defaults = PreferencesStore()
            defaults.set(value, forKey: "RevealAfterExtract")

            SZSettingsMigrations.run(defaults: defaults)

            for key in revealPreferenceKeys {
                XCTAssertEqual(defaults.object(forKey: key.rawValue) as? Bool,
                               value,
                               key.rawValue)
            }
            XCTAssertNil(defaults.object(forKey: "RevealAfterExtract"))
        }
    }

    func testSettingsMigrationPreservesNewValueAndRemovesObsoleteKey() {
        for preservedKey in revealPreferenceKeys {
            let defaults = PreferencesStore()
            defaults.set(true, forKey: "RevealAfterExtract")
            defaults.set(false, forKey: preservedKey.rawValue)

            SZSettingsMigrations.run(defaults: defaults)
            SZSettingsMigrations.run(defaults: defaults)

            for key in revealPreferenceKeys {
                XCTAssertEqual(defaults.object(forKey: key.rawValue) as? Bool,
                               key != preservedKey,
                               key.rawValue)
            }
            XCTAssertNil(defaults.object(forKey: "RevealAfterExtract"))
        }
    }

    func testSettingsMigrationDoesNotCreateValuesOnFreshInstall() {
        let defaults = PreferencesStore()

        SZSettingsMigrations.run(defaults: defaults)

        for key in revealPreferenceKeys {
            XCTAssertNil(defaults.object(forKey: key.rawValue))
        }
    }

    func testBaselineRevealPreferenceIsUnchanged() {
        let defaults = PreferencesStore()
        let baselineKey = SZSettingsKey.launchOpenRevealAfterExtract.rawValue
        defaults.set(true, forKey: baselineKey)

        SZSettingsMigrations.run(defaults: defaults)

        XCTAssertTrue(defaults.bool(forKey: baselineKey))
        XCTAssertNil(defaults.object(forKey: SZSettingsKey.revealAfterExtractInFileManager.rawValue))
        XCTAssertNil(defaults.object(forKey: SZSettingsKey.revealAfterTransfer.rawValue))
    }
}

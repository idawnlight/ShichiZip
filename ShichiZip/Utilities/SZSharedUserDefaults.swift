import Foundation
import Security

enum SZSharedUserDefaults {
    static let appGroupIdentifierInfoKey = "ShichiZipQuickActionAppGroupIdentifier"
    private static let applicationGroupsEntitlementKey = "com.apple.security.application-groups"

    private static let migrationVersionKey = "ShichiZip.SharedUserDefaultsMigrationVersion"
    private static let currentMigrationVersion = 1

    /// Resolve once, before any lazy Swift or bridge access can open a native suite.
    static let isTesting: Bool = {
        #if DEBUG
            let environment = ProcessInfo.processInfo.environment
            return environment["SHICHIZIP_TEST_HOST"] != nil || environment.keys.contains { $0.hasPrefix("SHICHIZIP_UI_TEST_") } ||
                environment["XCTestConfigurationFilePath"] != nil || environment["XCTestBundlePath"] != nil ||
                NSClassFromString("XCTestCase") != nil
        #else
            return false
        #endif
    }()

    static let defaults: PreferencesStore = {
        #if DEBUG
            if isTesting {
                return testPreferences(encoded: ProcessInfo.processInfo.environment["SHICHIZIP_UI_TEST_PREFERENCES_V1"])
            }
        #endif
        return PreferencesStore(userDefaults: sharedDefaults ?? .standard)
    }()

    #if DEBUG
        static func testPreferences(encoded: String?) -> PreferencesStore {
            let store = PreferencesStore()
            if let encoded, let data = Data(base64Encoded: encoded),
               let seed = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
            {
                for (key, value) in seed { store.set(value, forKey: key) }
            }
            return store
        }
    #endif

    /// macOS only persists App Group preference suites and containers when the
    /// binary is signed with a real Team Identifier matching `<TeamID>.<GroupName>`.
    static let appGroupIdentifier: String? = isTesting ? nil : resolveCurrentProcessAppGroupIdentifier()

    /// Foundation documents UserDefaults as thread-safe, but does not declare it Sendable.
    private nonisolated(unsafe) static let sharedDefaults: UserDefaults? = {
        guard let appGroupIdentifier else {
            return nil
        }

        return UserDefaults(suiteName: appGroupIdentifier)
    }()

    static func resolveEntitledAppGroupIdentifier(configuredIdentifier: String?,
                                                  signingIdentifier: String?,
                                                  signatureFlags: UInt32,
                                                  entitledGroups: [Any]?) -> String?
    {
        guard let identifier = configuredIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines),
              let dotIndex = identifier.firstIndex(of: "."),
              dotIndex > identifier.startIndex,
              identifier.index(after: dotIndex) < identifier.endIndex,
              let signingIdentifier,
              !signingIdentifier.isEmpty,
              !SecCodeSignatureFlags(rawValue: signatureFlags).contains(.adhoc)
        else {
            return nil
        }

        let groups = entitledGroups?.compactMap { $0 as? String } ?? []
        return groups.contains(identifier) ? identifier : nil
    }

    private static func resolveCurrentProcessAppGroupIdentifier() -> String? {
        guard let rawIdentifier = Bundle.main.object(forInfoDictionaryKey: appGroupIdentifierInfoKey) as? String else {
            return nil
        }

        let configuredIdentifier = rawIdentifier.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !configuredIdentifier.isEmpty, !configuredIdentifier.hasPrefix(".") else {
            return nil
        }

        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else {
            return nil
        }

        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else {
            return nil
        }

        var signingInfoRef: CFDictionary?
        guard SecCodeCopySigningInformation(staticCode, [], &signingInfoRef) == errSecSuccess,
              let signingInfo = signingInfoRef as? [String: Any],
              let signatureFlags = (signingInfo[kSecCodeInfoFlags as String] as? NSNumber)?.uint32Value
        else {
            return nil
        }

        let signingIdentifier = signingInfo[kSecCodeInfoIdentifier as String] as? String
        let entitlements = signingInfo[kSecCodeInfoEntitlementsDict as String] as? [String: Any]
        let entitledGroups = entitlements?[applicationGroupsEntitlementKey] as? [Any]
        return resolveEntitledAppGroupIdentifier(configuredIdentifier: configuredIdentifier,
                                                 signingIdentifier: signingIdentifier,
                                                 signatureFlags: signatureFlags,
                                                 entitledGroups: entitledGroups)
    }

    static func migrateStandardDefaultsIfNeeded() {
        guard !isTesting, let appGroupIdentifier, let sharedDefaults,
              let appDomain = Bundle.main.bundleIdentifier,
              sharedDefaults.integer(forKey: migrationVersionKey) < currentMigrationVersion
        else { return }

        let standard = UserDefaults.standard
        migrateStandardDefaultsIfNeeded(from: standard.persistentDomain(forName: appDomain),
                                        existing: sharedDefaults.persistentDomain(forName: appGroupIdentifier) ?? [:],
                                        to: defaults)
        {
            standard.removePersistentDomain(forName: appDomain)
        }
    }

    /// Only the production entry point can read or delete a named domain.
    @discardableResult
    static func migrateStandardDefaultsIfNeeded(from source: [String: Any]?,
                                                existing: [String: Any],
                                                to shared: PreferencesStore?,
                                                removeSource: () -> Void) -> Bool
    {
        guard let shared, shared.integer(forKey: migrationVersionKey) < currentMigrationVersion else { return false }
        if let source {
            for (key, value) in source where existing[key] == nil {
                shared.set(value, forKey: key)
            }
            removeSource()
        }
        shared.set(currentMigrationVersion, forKey: migrationVersionKey)
        return true
    }
}

extension PreferencesStore {
    func bool(forKey key: String, default defaultValue: Bool) -> Bool {
        object(forKey: key) == nil ? defaultValue : bool(forKey: key)
    }

    func integer(forKey key: String, default defaultValue: Int) -> Int {
        object(forKey: key) == nil ? defaultValue : integer(forKey: key)
    }

    func double(forKey key: String, default defaultValue: Double) -> Double {
        object(forKey: key) == nil ? defaultValue : double(forKey: key)
    }

    func enumValue<Value: RawRepresentable>(forKey key: String, default defaultValue: Value) -> Value
        where Value.RawValue == Int
    {
        let rawValue: Int? = switch object(forKey: key) {
        case let number as NSNumber where CFGetTypeID(number) != CFBooleanGetTypeID(): number as? Int
        case let string as String: Int(string)
        default: nil
        }
        guard let rawValue else { return defaultValue }
        return Value(rawValue: rawValue) ?? defaultValue
    }

    func enumValue<Value: RawRepresentable>(forKey key: String, default defaultValue: Value) -> Value
        where Value.RawValue == String
    {
        guard let rawValue = string(forKey: key) else { return defaultValue }
        return Value(rawValue: rawValue) ?? defaultValue
    }
}

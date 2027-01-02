import Foundation
import Security

enum AppBuildInfo {
    struct AboutMetadata: Sendable {
        let appName: String
        let version: String?
        let bundleIdentifier: String?
        let signing: String?
        let buildTimestamp: String?
        let coreVersion: String
        let buildSummary: String?
        let sdkSummary: String?
        let xcodeSummary: String?
        let copyright: String?

        init(appName: String,
             version: String?,
             bundleIdentifier: String?,
             signing: String? = nil,
             buildTimestamp: String? = nil,
             coreVersion: String,
             buildSummary: String? = nil,
             sdkSummary: String? = nil,
             xcodeSummary: String? = nil,
             copyright: String?)
        {
            self.appName = appName
            self.version = version
            self.bundleIdentifier = bundleIdentifier
            self.signing = signing
            self.buildTimestamp = buildTimestamp
            self.coreVersion = coreVersion
            self.buildSummary = buildSummary
            self.sdkSummary = sdkSummary
            self.xcodeSummary = xcodeSummary
            self.copyright = copyright
        }
    }

    private static let gitShortHashKey = "ShichiZipGitShortHash"
    private static let buildTimestampKey = "ShichiZipBuildTimestamp"
    private static let licenseResourceName = "7zip-license"
    private static let archiveCoreNameKey = "ShichiZipArchiveCoreName"

    static func appDisplayName(bundle: Bundle = .main) -> String {
        (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? "ShichiZip"
    }

    static func archiveCoreName(bundle: Bundle = .main) -> String {
        if let configuredName = infoString(archiveCoreNameKey, bundle: bundle),
           !configuredName.isEmpty
        {
            return configuredName
        }

        #if SHICHIZIP_ZS_VARIANT
            return "7-Zip-zstd"
        #else
            return "7-Zip"
        #endif
    }

    static func displayVersion(bundle: Bundle = .main) -> String? {
        let shortVersion = infoString("CFBundleShortVersionString", bundle: bundle)
        let buildVersion = infoString("CFBundleVersion", bundle: bundle)
        let gitHash = infoString(gitShortHashKey, bundle: bundle)

        switch (shortVersion, buildVersion, gitHash) {
        case let (.some(shortVersion), .some(buildVersion), .some(gitHash))
            where !shortVersion.isEmpty && !buildVersion.isEmpty && !gitHash.isEmpty:
            return "\(shortVersion) (\(buildVersion), \(gitHash))"
        case let (.some(shortVersion), .some(buildVersion), _)
            where !shortVersion.isEmpty && !buildVersion.isEmpty && shortVersion != buildVersion:
            return "\(shortVersion) (\(buildVersion))"
        case let (.some(shortVersion), _, _) where !shortVersion.isEmpty:
            return shortVersion
        case let (_, .some(buildVersion), _) where !buildVersion.isEmpty:
            return buildVersion
        default:
            return nil
        }
    }

    static func aboutMetadata(bundle: Bundle = .main) -> AboutMetadata {
        let coreName = archiveCoreName(bundle: bundle)
        let rawBundleId = bundle.bundleIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines)
        let timestamp = infoString(buildTimestampKey, bundle: bundle)
        return AboutMetadata(
            appName: appDisplayName(bundle: bundle),
            version: displayVersion(bundle: bundle),
            bundleIdentifier: (rawBundleId?.isEmpty == false) ? rawBundleId : nil,
            signing: currentProcessSigningSummary(),
            buildTimestamp: (timestamp?.isEmpty == false) ? timestamp : nil,
            coreVersion: "\(coreName) \(SZArchive.sevenZipVersionString())",
            buildSummary: currentBuildSummary(),
            sdkSummary: sdkSummary(bundle: bundle),
            xcodeSummary: xcodeSummary(bundle: bundle),
            copyright: infoString("NSHumanReadableCopyright", bundle: bundle),
        )
    }

    static func currentBuildSummary() -> String {
        #if DEBUG
            let configuration = "Debug"
        #else
            let configuration = "Release"
        #endif

        #if arch(arm64)
            let architecture = "arm64"
        #elseif arch(x86_64)
            let architecture = "x86_64"
        #else
            let architecture = "unknown"
        #endif

        return "\(configuration) (\(architecture))"
    }

    static func sdkSummary(bundle: Bundle = .main) -> String? {
        sdkSummary(platformVersion: infoString("DTPlatformVersion", bundle: bundle),
                   minimumSystemVersion: infoString("LSMinimumSystemVersion", bundle: bundle))
    }

    static func sdkSummary(platformVersion: String?, minimumSystemVersion: String?) -> String? {
        let platform = platformVersion?.trimmingCharacters(in: .whitespacesAndNewlines)
        let minimum = minimumSystemVersion?.trimmingCharacters(in: .whitespacesAndNewlines)
        switch (platform, minimum) {
        case let (.some(platform), .some(minimum)) where !platform.isEmpty && !minimum.isEmpty:
            return "macOS \(platform) (min \(minimum))"
        case let (.some(platform), _) where !platform.isEmpty:
            return "macOS \(platform)"
        case let (_, .some(minimum)) where !minimum.isEmpty:
            return "min macOS \(minimum)"
        default:
            return nil
        }
    }

    static func xcodeSummary(bundle: Bundle = .main) -> String? {
        xcodeSummary(dtXcode: infoString("DTXcode", bundle: bundle),
                     dtXcodeBuild: infoString("DTXcodeBuild", bundle: bundle))
    }

    static func xcodeSummary(dtXcode: String?, dtXcodeBuild: String?) -> String? {
        let version = formattedXcodeVersion(from: dtXcode)
        let build = dtXcodeBuild?.trimmingCharacters(in: .whitespacesAndNewlines)
        switch (version, build) {
        case let (.some(version), .some(build)) where !build.isEmpty:
            return "\(version) (\(build))"
        case let (.some(version), _):
            return version
        case let (nil, .some(build)) where !build.isEmpty:
            return build
        default:
            return nil
        }
    }

    static func formattedXcodeVersion(from dtXcode: String?) -> String? {
        guard let raw = dtXcode?.trimmingCharacters(in: .whitespacesAndNewlines),
              raw.count >= 3, raw.allSatisfy(\.isNumber)
        else { return nil }

        let patchChar = raw.last!
        let withoutPatch = raw.dropLast()
        let minorChar = withoutPatch.last!
        guard let major = Int(withoutPatch.dropLast()) else { return nil }
        if patchChar == "0" {
            return "\(major).\(minorChar)"
        }
        return "\(major).\(minorChar).\(patchChar)"
    }

    static func signingSummary(identifier: String?,
                               signatureFlags: UInt32,
                               teamIdentifier: String?,
                               uniqueHash: Data?) -> String
    {
        guard let identifier, !identifier.isEmpty else {
            return "Unsigned"
        }
        if SecCodeSignatureFlags(rawValue: signatureFlags).contains(.adhoc) {
            if let uniqueHash, uniqueHash.count >= 4 {
                let prefix = uniqueHash.prefix(4).map { String(format: "%02x", $0) }.joined()
                return "Ad-hoc (\(prefix))"
            }
            return "Ad-hoc"
        }
        if let team = teamIdentifier?.trimmingCharacters(in: .whitespacesAndNewlines), !team.isEmpty {
            return "Signed (\(team))"
        }
        return "Signed"
    }

    private static func currentProcessSigningSummary() -> String? {
        var code: SecCode?
        var staticCode: SecStaticCode?
        var infoRef: CFDictionary?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode
        else {
            return nil
        }
        let status = SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &infoRef)
        if status == errSecCSUnsigned {
            return "Unsigned"
        }
        guard status == errSecSuccess, let info = infoRef as? [String: Any] else {
            return nil
        }

        let flags = (info[kSecCodeInfoFlags as String] as? NSNumber)?.uint32Value ?? 0
        return signingSummary(identifier: info[kSecCodeInfoIdentifier as String] as? String,
                              signatureFlags: flags,
                              teamIdentifier: info[kSecCodeInfoTeamIdentifier as String] as? String,
                              uniqueHash: info[kSecCodeInfoUnique as String] as? Data)
    }

    static func missingLicenseMessage(bundle: Bundle = .main) -> String {
        "\(archiveCoreName(bundle: bundle)) license information is unavailable."
    }

    static func bundled7ZipLicense(bundle: Bundle = .main) -> String? {
        guard let url = bundle.url(forResource: licenseResourceName, withExtension: "txt") else {
            return nil
        }

        return try? String(contentsOf: url, encoding: .utf8)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func infoString(_ key: String, bundle: Bundle) -> String? {
        (bundle.object(forInfoDictionaryKey: key) as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

import Foundation

enum AppBuildInfo {
    struct AboutMetadata: Sendable {
        let appName: String
        let version: String?
        let bundleIdentifier: String?
        let coreVersion: String
        let copyright: String?
    }

    private static let gitShortHashKey = "ShichiZipGitShortHash"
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
        return AboutMetadata(
            appName: appDisplayName(bundle: bundle),
            version: displayVersion(bundle: bundle),
            bundleIdentifier: (rawBundleId?.isEmpty == false) ? rawBundleId : nil,
            coreVersion: "\(coreName) \(SZArchive.sevenZipVersionString())",
            copyright: infoString("NSHumanReadableCopyright", bundle: bundle),
        )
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

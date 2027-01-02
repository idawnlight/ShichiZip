import AppKit
import CryptoKit
import Foundation
import os
import Security

public enum ShichiZipQuickActionTransport {
    private enum Payload {
        case file(UUID)
        case pasteboard(UUID, sha256: String)
    }

    private static let launchHost = "quick-action"
    private static let launchPath = "/finder"
    private static let requestQueryItemName = "request"
    private static let defaultURLScheme = "shichizip"
    private static let urlSchemeInfoKey = "ShichiZipQuickActionURLScheme"
    private static let requestDirectoryName = "QuickActionRequests"
    private static let staleRequestLifetime: TimeInterval = 24 * 60 * 60

    #if DEBUG
        private static let requestDirectoryOverrideEnvironmentKey = "SHICHIZIP_QUICK_ACTION_REQUEST_DIRECTORY"
    #endif

    private static var bundleIdentifier: String {
        Bundle.main.bundleIdentifier ?? "<unknown>"
    }

    public static var urlScheme: String {
        infoString(forKey: urlSchemeInfoKey) ?? defaultURLScheme
    }

    private static var appGroupIdentifier: String? {
        SZSharedUserDefaults.appGroupIdentifier
    }

    static var usesAdHocPasteboard: Bool {
        #if DEBUG
            if getenv(requestDirectoryOverrideEnvironmentKey) != nil { return false }
        #endif
        guard appGroupIdentifier == nil else { return false }

        var code: SecCode?
        var staticCode: SecStaticCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code,
              SecCodeCheckValidity(code, [], nil) == errSecSuccess,
              SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode
        else { return false }
        return adHocCodeHash(staticCode) != nil
    }

    public static func canHandle(_ url: URL) -> Bool {
        guard let scheme = url.scheme?.lowercased(),
              let host = url.host?.lowercased()
        else {
            return false
        }

        return scheme == urlScheme && host == launchHost && url.path == launchPath
    }

    static func launchURL(for request: ShichiZipQuickActionRequest) throws -> URL {
        cleanupStalePayloads()
        let requestIdentifier = try store(request)
        let launchURL = try makeLaunchURL(queryItems: [URLQueryItem(name: requestQueryItemName, value: requestIdentifier)])
        log("staged request action=\(request.action.rawValue) bundle=\(bundleIdentifier) appGroupIdentifier=\(appGroupIdentifier ?? "<missing>") launchURL=\(launchURL.absoluteString)")
        return launchURL
    }

    public static func consumeRequest(from launchURL: URL, senderAuditToken: Data? = nil) throws -> ShichiZipQuickActionRequest {
        try consumeRequest(from: launchURL, senderAuditToken: senderAuditToken, allowPasteboard: usesAdHocPasteboard)
    }

    static func consumeRequest(from launchURL: URL, senderAuditToken: Data?, allowPasteboard: Bool,
                               verifySender: (Data) -> Bool = isEmbeddedQuickAction) throws -> ShichiZipQuickActionRequest
    {
        switch try payload(from: launchURL) {
        case let .file(id):
            return try consumeFileRequest(for: id)
        case let .pasteboard(id, sha256):
            // Never open a named pasteboard on the authority of a URL alone.
            guard allowPasteboard, let senderAuditToken,
                  senderAuditToken.count == MemoryLayout<audit_token_t>.size,
                  verifySender(senderAuditToken)
            else { throw ShichiZipQuickActionError.transportUnavailable }

            let board = pasteboard(for: id)
            defer { board.clearContents() }
            guard let data = board.data(forType: payloadType), hex(SHA256.hash(data: data)) == sha256 else {
                throw ShichiZipQuickActionError.invalidPayload
            }
            return try decodeRequest(data)
        }
    }

    private static func consumeFileRequest(for id: UUID) throws -> ShichiZipQuickActionRequest {
        let requestFileURL = try requestFileURL(for: id)
        log("consuming request bundle=\(bundleIdentifier) appGroupIdentifier=\(appGroupIdentifier ?? "<missing>") requestFile=\(requestFileURL.path)")
        defer { removeRequestFile(at: requestFileURL, reason: "consumed") }

        let data: Data
        do {
            data = try Data(contentsOf: requestFileURL)
        } catch {
            if isTransportAccessDenied(error) {
                log("transport unavailable denied request read bundle=\(bundleIdentifier) appGroupIdentifier=\(appGroupIdentifier ?? "<missing>") requestFile=\(requestFileURL.path) error=\(String(describing: error))")
                throw ShichiZipQuickActionError.transportUnavailable
            }

            throw ShichiZipQuickActionError.missingPayload
        }

        let request = try decodeRequest(data)
        log("consumed request action=\(request.action.rawValue) requestFile=\(requestFileURL.path)")
        return request
    }

    private static func decodeRequest(_ data: Data) throws -> ShichiZipQuickActionRequest {
        let request = try JSONDecoder().decode(ShichiZipQuickActionRequest.self, from: data)
        guard request.version == ShichiZipQuickActionRequest.currentVersion else {
            throw ShichiZipQuickActionError.invalidPayload
        }
        return request
    }

    static func releasePayload(for launchURL: URL) {
        guard case let .file(id) = try? payload(from: launchURL),
              let requestFileURL = try? requestFileURL(for: id) else { return }

        removeRequestFile(at: requestFileURL, reason: "released")
    }

    public static func cleanupStalePayloads(now: Date = Date()) {
        guard let requestDirectoryURL = try? requestDirectoryURL(),
              let requestFileURLs = try? FileManager.default.contentsOfDirectory(at: requestDirectoryURL,
                                                                                 includingPropertiesForKeys: [.isRegularFileKey,
                                                                                                              .contentModificationDateKey,
                                                                                                              .creationDateKey],
                                                                                 options: [])
        else {
            log("stale cleanup skipped bundle=\(bundleIdentifier) appGroupIdentifier=\(appGroupIdentifier ?? "<missing>")")
            return
        }

        var removedCount = 0
        for requestFileURL in requestFileURLs where requestFileURL.pathExtension == "json" {
            guard let resourceValues = try? requestFileURL.resourceValues(forKeys: [.isRegularFileKey,
                                                                                    .contentModificationDateKey,
                                                                                    .creationDateKey]),
                resourceValues.isRegularFile != false,
                let fileDate = resourceValues.contentModificationDate ?? resourceValues.creationDate,
                now.timeIntervalSince(fileDate) >= staleRequestLifetime
            else {
                continue
            }

            if removeRequestFile(at: requestFileURL, reason: "stale-cleanup") {
                removedCount += 1
            }
        }

        log("stale cleanup bundle=\(bundleIdentifier) appGroupIdentifier=\(appGroupIdentifier ?? "<missing>") requestDirectory=\(requestDirectoryURL.path) scanned=\(requestFileURLs.count) removed=\(removedCount)")
    }

    private static func store(_ request: ShichiZipQuickActionRequest) throws -> String {
        let requestIdentifier = UUID()
        let requestFileURL = try requestFileURL(for: requestIdentifier)
        let data = try JSONEncoder().encode(request)

        do {
            try FileManager.default.createDirectory(at: requestFileURL.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true)
            try data.write(to: requestFileURL, options: .atomic)
        } catch {
            log("failed to stage request action=\(request.action.rawValue) bundle=\(bundleIdentifier) appGroupIdentifier=\(appGroupIdentifier ?? "<missing>") requestFile=\(requestFileURL.path) error=\(String(describing: error))")
            throw ShichiZipQuickActionError.transportUnavailable
        }

        log("wrote request payload action=\(request.action.rawValue) bundle=\(bundleIdentifier) appGroupIdentifier=\(appGroupIdentifier ?? "<missing>") requestFile=\(requestFileURL.path)")
        return requestIdentifier.uuidString.lowercased()
    }

    private static func makeLaunchURL(queryItems: [URLQueryItem]) throws -> URL {
        var components = URLComponents()
        components.scheme = urlScheme
        components.host = launchHost
        components.path = launchPath
        components.queryItems = queryItems

        guard let launchURL = components.url else {
            throw ShichiZipQuickActionError.invalidLaunchURL
        }

        return launchURL
    }

    private static func payload(from launchURL: URL) throws -> Payload {
        guard canHandle(launchURL),
              let items = URLComponents(url: launchURL, resolvingAgainstBaseURL: false)?.queryItems
        else { throw ShichiZipQuickActionError.invalidLaunchURL }

        if items.count == 1, items[0].name == requestQueryItemName,
           let value = items[0].value, let id = UUID(uuidString: value)
        {
            return .file(id)
        }

        guard items.count == 2,
              let value = items.first(where: { $0.name == "pasteboard" })?.value, let id = UUID(uuidString: value),
              let digest = items.first(where: { $0.name == "sha256" })?.value,
              digest.wholeMatch(of: /[0-9a-f]{64}/) != nil
        else { throw ShichiZipQuickActionError.invalidLaunchURL }
        return .pasteboard(id, sha256: digest)
    }

    private static func requestFileURL(for id: UUID) throws -> URL {
        try requestDirectoryURL()
            .appendingPathComponent(id.uuidString.lowercased())
            .appendingPathExtension("json")
    }

    private static func requestDirectoryURL() throws -> URL {
        #if DEBUG
            if let override = getenv(requestDirectoryOverrideEnvironmentKey) {
                let url = URL(fileURLWithPath: String(cString: override))
                log("using test request directory bundle=\(bundleIdentifier) requestDirectory=\(url.path)")
                return url
            }
        #endif

        guard let appGroupIdentifier else {
            let configuredIdentifier = infoString(forKey: SZSharedUserDefaults.appGroupIdentifierInfoKey) ?? "<missing>"
            log("transport unavailable missing entitled app group bundle=\(bundleIdentifier) configuredGroupIdentifier=\(configuredIdentifier)")
            throw ShichiZipQuickActionError.transportUnavailable
        }

        guard let containerURL = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupIdentifier) else {
            log("transport unavailable unresolved app group container bundle=\(bundleIdentifier) appGroupIdentifier=\(appGroupIdentifier)")
            throw ShichiZipQuickActionError.transportUnavailable
        }

        let requestDirectoryURL = containerURL
            .appendingPathComponent("Library", isDirectory: true)
            .appendingPathComponent("Application Support", isDirectory: true)
            .appendingPathComponent(requestDirectoryName, isDirectory: true)

        log("resolved app group container bundle=\(bundleIdentifier) appGroupIdentifier=\(appGroupIdentifier) container=\(containerURL.path) requestDirectory=\(requestDirectoryURL.path)")
        return requestDirectoryURL
    }

    @discardableResult
    private static func removeRequestFile(at requestFileURL: URL, reason: String) -> Bool {
        do {
            try FileManager.default.removeItem(at: requestFileURL)
            log("removed request file reason=\(reason) requestFile=\(requestFileURL.path)")
            return true
        } catch {
            let nsError = error as NSError
            if nsError.domain == NSCocoaErrorDomain,
               nsError.code == CocoaError.fileNoSuchFile.rawValue
            {
                return false
            }

            log("failed to remove request file reason=\(reason) requestFile=\(requestFileURL.path) error=\(String(describing: error))")
            return false
        }
    }

    private static func infoString(forKey key: String) -> String? {
        (Bundle.main.object(forInfoDictionaryKey: key) as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func isTransportAccessDenied(_ error: Error) -> Bool {
        let nsError = error as NSError

        if nsError.domain == NSPOSIXErrorDomain,
           nsError.code == EACCES || nsError.code == EPERM
        {
            return true
        }

        if nsError.domain == NSCocoaErrorDomain {
            if nsError.code == CocoaError.fileReadNoPermission.rawValue ||
                nsError.code == CocoaError.fileWriteNoPermission.rawValue
            {
                return true
            }

            if nsError.code == CocoaError.fileReadNoSuchFile.rawValue,
               let underlyingError = nsError.userInfo[NSUnderlyingErrorKey] as? NSError,
               underlyingError.domain == NSPOSIXErrorDomain,
               underlyingError.code == EACCES || underlyingError.code == EPERM
            {
                return true
            }
        }

        if let underlyingError = nsError.userInfo[NSUnderlyingErrorKey] as? NSError {
            return isTransportAccessDenied(underlyingError)
        }

        return false
    }

    private static func log(_ message: String) {
        SZLog.info("QuickActionTransport", message)
    }
}

// MARK: - Ad-hoc Quick Actions

extension ShichiZipQuickActionTransport {
    private static let payloadType = NSPasteboard.PasteboardType("ee.dawn.ShichiZip.quick-action-request")

    private static func pasteboard(for id: UUID) -> NSPasteboard {
        NSPasteboard(name: NSPasteboard.Name("ee.dawn.ShichiZip.quick-action.\(id.uuidString.lowercased())"))
    }

    @MainActor
    static func sendViaPasteboard(_ request: ShichiZipQuickActionRequest,
                                  timeout: Duration = .seconds(10),
                                  release: (NSPasteboard) -> Void = { $0.releaseGlobally() },
                                  open: @MainActor (URL) async throws -> Bool) async throws
    {
        let id = UUID()
        let data = try JSONEncoder().encode(request)
        let url = try makeLaunchURL(queryItems: [
            URLQueryItem(name: "pasteboard", value: id.uuidString.lowercased()),
            URLQueryItem(name: "sha256", value: hex(SHA256.hash(data: data))),
        ])
        let board = pasteboard(for: id)
        defer { release(board) }
        board.clearContents()
        guard board.setData(data, forType: payloadType) else { throw ShichiZipQuickActionError.transportUnavailable }
        let initialChangeCount = board.changeCount
        try Task.checkCancellation()
        guard try await open(url) else { throw ShichiZipQuickActionError.launchFailed }

        // The app must validate the live extension before it can take the request.
        let deadline = ContinuousClock.now + timeout
        while board.changeCount == initialChangeCount {
            guard ContinuousClock.now < deadline else { throw ShichiZipQuickActionError.launchFailed }
            try await Task.sleep(for: .milliseconds(25))
        }
    }

    private static func isEmbeddedQuickAction(_ token: Data) -> Bool {
        var guest: SecCode?
        var staticGuest: SecStaticCode?
        var path: CFURL?
        let attributes = [kSecGuestAttributeAudit as String: token] as CFDictionary
        guard SecCodeCopyGuestWithAttributes(nil, attributes, [], &guest) == errSecSuccess, let guest,
              SecCodeCopyStaticCode(guest, [], &staticGuest) == errSecSuccess, let staticGuest,
              SecCodeCopyPath(staticGuest, [], &path) == errSecSuccess, let path,
              let plugIns = Bundle.main.builtInPlugInsURL?.resolvingSymlinksInPath(),
              let urls = try? FileManager.default.contentsOfDirectory(at: plugIns, includingPropertiesForKeys: nil)
        else { return false }

        let guestPath = (path as URL).resolvingSymlinksInPath().standardizedFileURL.path
        guard let url = urls.first(where: { $0.pathExtension == "appex" && $0.standardizedFileURL.path == guestPath }),
              let bundle = Bundle(url: url),
              let info = bundle.object(forInfoDictionaryKey: "NSExtension") as? [String: Any],
              info["NSExtensionPointIdentifier"] as? String == "com.apple.services",
              let architectures = bundle.executableArchitectures
        else { return false }

        // Pin to the installed extension, not a requirement supplied by the sender.
        // Each slice of a universal executable has its own CodeDirectory.
        return architectures.contains { architecture in
            var embedded: SecStaticCode?
            var requirement: SecRequirement?
            let attributes = [kSecCodeAttributeArchitecture as String: architecture] as CFDictionary
            guard SecStaticCodeCreateWithPathAndAttributes(url as CFURL, [], attributes, &embedded) == errSecSuccess, let embedded,
                  let hash = adHocCodeHash(embedded),
                  SecRequirementCreateWithString("cdhash H\"\(hex(hash))\"" as CFString, [], &requirement) == errSecSuccess,
                  let requirement else { return false }
            return SecCodeCheckValidity(guest, [], requirement) == errSecSuccess
        }
    }

    private static func adHocCodeHash(_ code: SecStaticCode) -> Data? {
        var information: CFDictionary?
        guard SecCodeCopySigningInformation(code, [], &information) == errSecSuccess,
              let info = information as? [String: Any],
              let flags = info[kSecCodeInfoFlags as String] as? NSNumber,
              SecCodeSignatureFlags(rawValue: flags.uint32Value).contains(.adhoc)
        else { return nil }
        return info[kSecCodeInfoUnique as String] as? Data
    }

    private static func hex(_ bytes: some Sequence<UInt8>) -> String {
        bytes.map { String(format: "%02x", $0) }.joined()
    }
}

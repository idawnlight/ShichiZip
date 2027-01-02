#if SHICHIZIP_ZS_VARIANT
    @testable import ShichiZip_ZS
#else
    @testable import ShichiZip
#endif
import XCTest

final class ArchiveOpenErrorClassificationTests: XCTestCase {
    func testHashMissingFilePreservesPOSIXErrorAndPath() throws {
        let root = try makeTemporaryDirectory(named: "hash-missing-input")
        let missing = root.appending(component: "missing.bin")
        XCTAssertThrowsError(try SZArchive.calculateHash(forPath: missing.path, methods: ["CRC32"], session: nil)) {
            let error = $0 as NSError
            XCTAssertEqual(error.domain, NSPOSIXErrorDomain)
            XCTAssertEqual(error.code, Int(ENOENT))
            XCTAssertEqual(error.userInfo[NSFilePathErrorKey] as? String, missing.path)
            XCTAssertNil(error.userInfo[NSLocalizedDescriptionKey])
            XCTAssertNil(error.userInfo[NSLocalizedFailureReasonErrorKey])
        }
    }

    func testWrongSevenZipHeaderPasswordIsAmbiguousAndDoesNotReprompt() throws {
        let archiveURL = try makeArchive(named: "encrypted-header-wrong-password",
                                         payloadFileName: "secret.txt",
                                         payloadContents: "secret payload",
                                         password: "correct-password",
                                         encryptFileNames: true)

        let archive = SZArchive()
        XCTAssertThrowsError(try archive.open(atPath: archiveURL.path, password: "wrong-password", session: nil)) {
            self.assertArchiveError($0, .invalidArchive)
        }
        assertInvalidInteractiveOpen(archiveURL, password: "wrong-password", expectedPrompts: 1)

        try archive.open(atPath: archiveURL.path, password: "correct-password", session: nil)
        defer { archive.close() }
        XCTAssertEqual(archive.entries().map(\.path), ["secret.txt"])
    }

    func testDamagedEncryptedSevenZipHeadersDoNotRepromptForTheCorrectPassword() throws {
        let archiveURL = try makeArchive(named: "corrupted-encrypted",
                                         payloadFileName: "secret.txt",
                                         payloadContents: "secret payload",
                                         password: "correct-password",
                                         encryptFileNames: true)
        let original = try Data(contentsOf: archiveURL)
        // The encoded header immediately precedes the next-header descriptor;
        // leave the descriptor and signature intact so the decoder runs.
        let offset = original.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 12, as: UInt64.self) }
        let nextHeader = 32 + Int(UInt64(littleEndian: offset))
        var corrupted = original
        corrupted[nextHeader - 32] ^= 0x01
        try corrupted.write(to: archiveURL, options: .atomic)
        assertInvalidInteractiveOpen(archiveURL, password: "correct-password", expectedPrompts: 1)

        try original.dropLast().write(to: archiveURL, options: .atomic)
        assertInvalidInteractiveOpen(archiveURL, password: "correct-password", expectedPrompts: 0)
    }

    func testSevenZipPayloadDecodeErrorDuringExtractionRemainsAPartialFailure() throws {
        let archiveURL = try makeArchive(named: "extract-wrong-password",
                                         payloadFileName: "secret.txt",
                                         payloadContents: "secret payload",
                                         password: "correct-password")

        let archive = SZArchive()
        try archive.open(atPath: archiveURL.path, session: SZOperationSession())
        defer { archive.close() }

        let extractDir = try makeTemporaryDirectory(named: "extract-wrong-password-output")
        let settings = SZExtractionSettings()
        settings.password = "wrong-password"

        XCTAssertThrowsError(try archive.extract(toPath: extractDir.path, settings: settings, session: SZOperationSession())) {
            self.assertArchiveError($0, .partialFailure)
            let issues = ($0 as NSError).userInfo[SZArchiveErrorIssuesKey] as? [SZArchiveUpdateIssue]
            XCTAssertEqual(issues?.map(\.stage), [.extract])
            XCTAssertEqual(issues?.map(\.path), ["secret.txt"])
        }
    }

    func testSevenZipIntegrityFailureDoesNotRetryOrCacheTheFailedPassword() throws {
        let archiveURL = try makeArchive(named: "test-wrong-password",
                                         payloadFileName: "secret.txt",
                                         payloadContents: "secret payload",
                                         password: "correct-password")
        let archive = SZArchive()
        try archive.open(atPath: archiveURL.path, session: SZOperationSession())
        defer { archive.close() }

        for password in ["wrong-password", "correct-password"] {
            let session = SZOperationSession()
            var prompts = 0
            session.passwordRequestHandler = { request, output in
                prompts += 1
                guard prompts == 1 else {
                    XCTFail("A 7z decode error is not proof of a wrong password")
                    return false
                }
                XCTAssertFalse(request.isRetryAfterFailure)
                output?.pointee = password as NSString
                return true
            }
            if password == "wrong-password" {
                XCTAssertThrowsError(try archive.test(with: session)) { self.assertArchiveError($0, .partialFailure) }
            } else {
                try archive.test(with: session)
            }
            XCTAssertEqual(prompts, 1)
        }
        try archive.test(with: SZOperationSession())
    }

    /// Exercise the generic test loop with a real password verifier. Unlike 7z,
    /// the ZIP handler can report kWrongPassword; bypass its entry preflight here.
    private final class GenericTestArchive: SZArchive, @unchecked Sendable {
        override var formatName: String? { "generic" }
    }

    func testGenericIntegrityRetryDoesNotCarryFailureIntoSuccessfulAttempt() throws {
        let root = try makeTemporaryDirectory(named: "generic-password-retry")
        let payload = root.appendingPathComponent("secret.txt")
        let url = root.appendingPathComponent("verified.zip")
        try Data("secret payload".utf8).write(to: payload)
        let settings = SZCompressionSettings()
        settings.format = .formatZip
        settings.pathMode = .relativePaths
        settings.method = .copy
        settings.methodName = "Copy"
        settings.encryption = .AES256
        settings.password = "correct-password"
        try SZArchive.create(atPath: url.path, fromPaths: [payload.path], settings: settings, session: SZOperationSession())

        let archive = GenericTestArchive()
        try archive.open(atPath: url.path, session: SZOperationSession())
        defer { archive.close() }
        let session = SZOperationSession()
        var retries: [Bool] = []
        session.passwordRequestHandler = { request, password in
            guard retries.count < 2 else {
                XCTFail("A successful retry must end the generic integrity test")
                return false
            }
            XCTAssertNil(request.entryPath)
            retries.append(request.isRetryAfterFailure)
            password?.pointee = (retries.count == 1 ? "wrong-password" : "correct-password") as NSString
            return true
        }
        try archive.test(with: session)
        XCTAssertEqual(retries, [false, true])
        let snapshot = session.snapshot()
        XCTAssertEqual(snapshot.totalIssueCount, 0)
        XCTAssertTrue(snapshot.issues.isEmpty)
        XCTAssertFalse(snapshot.areIssuesTruncated)
        try archive.test(with: SZOperationSession())
    }

    private func assertInvalidInteractiveOpen(_ url: URL, password: String, expectedPrompts: Int) {
        let session = SZOperationSession()
        var prompts = 0
        session.passwordRequestHandler = { request, output in
            prompts += 1
            guard prompts <= expectedPrompts else {
                XCTFail("Unexpected password retry for a failed 7z open")
                return false
            }
            XCTAssertEqual(request.archivePath, url.path)
            XCTAssertNil(request.entryPath)
            XCTAssertFalse(request.isRetryAfterFailure)
            output?.pointee = password as NSString
            return true
        }
        XCTAssertThrowsError(try SZArchive().open(atPath: url.path, session: session)) {
            self.assertArchiveError($0, .invalidArchive)
        }
        XCTAssertEqual(prompts, expectedPrompts)
    }

    private func assertArchiveError(_ error: Error, _ expected: SZArchiveError.Code,
                                    file: StaticString = #filePath, line: UInt = #line)
    {
        let error = error as NSError
        XCTAssertEqual(error.domain, SZArchiveErrorDomain, file: file, line: line)
        XCTAssertEqual(error.code, expected.rawValue, file: file, line: line)
    }
}

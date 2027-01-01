#if SHICHIZIP_ZS_VARIANT
    @testable import ShichiZip_ZS
#else
    @testable import ShichiZip
#endif
import XCTest

final class FileManagerTrashOperationTests: XCTestCase {
    func testTrashItemsAttemptsEveryPathOnceAndCollectsFailures() throws {
        let paths = ["/tmp/alpha.txt", "/tmp/bravo.txt", "/tmp/charlie.txt"]
        let rejectedNames: Set = ["alpha.txt", "charlie.txt"]
        var attemptedPaths: [String] = []

        let error = FileManagerTrashOperation.trashItems(at: paths) { url in
            attemptedPaths.append(url.path)
            if rejectedNames.contains(url.lastPathComponent) {
                throw CocoaError(.fileWriteNoPermission)
            }
        }

        XCTAssertEqual(attemptedPaths, paths)
        let issues = try XCTUnwrap(error?.userInfo[SZArchiveErrorIssuesKey] as? [SZArchiveUpdateIssue])
        XCTAssertEqual(issues.map(\.path), [paths[0], paths[2]])
    }

    func testSingleTrashFailureKeepsNativeErrorAndAddsOnlyAMissingPath() throws {
        let url = URL(filePath: "/tmp/locked.txt")
        let cause = NSError(domain: NSPOSIXErrorDomain, code: Int(EACCES))
        let original = CocoaError(.fileWriteNoPermission, userInfo: [NSUnderlyingErrorKey: cause])
        let error = try XCTUnwrap(FileManagerTrashOperation.trashItems(at: [url.path]) { _ in throw original })
        XCTAssertEqual(error.domain, NSCocoaErrorDomain)
        XCTAssertEqual(error.code, CocoaError.fileWriteNoPermission.rawValue)
        XCTAssertEqual(error.userInfo[NSFilePathErrorKey] as? String, url.path)
        XCTAssertEqual(error.userInfo[NSUnderlyingErrorKey] as? NSError, cause)
        XCTAssertNil(error.userInfo[NSLocalizedDescriptionKey])
        XCTAssertNil(error.userInfo[SZArchiveErrorIssuesKey])

        let existing = CocoaError(.fileWriteNoPermission, userInfo: [NSFilePathErrorKey: "/tmp/original.txt"]) as NSError
        let withURL = CocoaError(.fileWriteNoPermission, userInfo: [NSURLErrorKey: url]) as NSError
        for failure in [existing, withURL] {
            XCTAssertTrue(FileManagerTrashOperation.trashItems(at: [url.path]) { _ in throw failure } === failure)
        }
        XCTAssertNil(FileManagerTrashOperation.trashItems(at: [url.path]) { _ in })
    }

    func testTrashCancellationsNeitherHideRealFailuresNorBecomeIssues() throws {
        func reject(_ url: URL) throws {
            switch url.lastPathComponent {
            case "task": throw CancellationError()
            case "cocoa": throw CocoaError(.userCancelled)
            case "archive": throw NSError(domain: SZArchiveErrorDomain, code: SZArchiveError.Code.userCancelled.rawValue)
            default: throw POSIXError(.EPERM)
            }
        }
        let cancellations = ["/tmp/task", "/tmp/cocoa", "/tmp/archive"]
        let cancelled = try XCTUnwrap(FileManagerTrashOperation.trashItems(at: cancellations, trashItem: reject))
        XCTAssertTrue(szIsUserCancellation(cancelled))
        XCTAssertNil(cancelled.userInfo[SZArchiveErrorIssuesKey])

        let locked = "/tmp/locked.txt"
        let mixed = try XCTUnwrap(FileManagerTrashOperation.trashItems(at: cancellations + [locked], trashItem: reject))
        XCTAssertFalse(szIsUserCancellation(mixed))
        XCTAssertEqual(mixed.domain, NSPOSIXErrorDomain)
        XCTAssertEqual(mixed.code, Int(EPERM))
        XCTAssertEqual(mixed.userInfo[NSFilePathErrorKey] as? String, locked)
        XCTAssertEqual(mixed.userInfo[SZArchiveErrorTotalIssueCountKey] as? UInt64, 1)
        XCTAssertEqual((mixed.userInfo[SZArchiveErrorIssuesKey] as? [SZArchiveUpdateIssue])?.map(\.path), [locked])
    }

    func testBatchTrashCapsDetailsButStillAttemptsAndCountsEveryFailure() throws {
        for count in [256, 300] {
            let paths = (0 ..< count).map { "/tmp/failure-\($0)" }
            var attempted = 0
            let error = try XCTUnwrap(FileManagerTrashOperation.trashItems(at: paths) { _ in
                attempted += 1
                throw CocoaError(.fileWriteNoPermission)
            })
            XCTAssertEqual(attempted, count)
            let issues = try XCTUnwrap(error.userInfo[SZArchiveErrorIssuesKey] as? [SZArchiveUpdateIssue])
            XCTAssertEqual(issues.map(\.path), Array(paths.prefix(256)))
            XCTAssertEqual(error.userInfo[SZArchiveErrorTotalIssueCountKey] as? UInt64, UInt64(count))
            XCTAssertEqual(error.userInfo[SZArchiveErrorIssuesTruncatedKey] as? Bool, count > 256)
        }
    }

    func testBatchTrashFailureRetainsAllIssuesAndFirstSystemError() throws {
        let first = CocoaError(.fileWriteNoPermission) as NSError
        let second = NSError(domain: NSPOSIXErrorDomain, code: Int(EBUSY))
        let paths = ["/tmp/locked.txt", "/tmp/busy.txt", "/tmp/other.txt"]

        for batch in [[first], [first, second]] {
            let error = try XCTUnwrap(FileManagerTrashOperation.trashItems(at: paths) { url in
                if url.path == paths[0] { throw first }
                if url.path == paths[1], batch.count == 2 { throw second }
            })
            XCTAssertEqual(error.domain, first.domain)
            XCTAssertEqual(error.code, first.code)
            XCTAssertEqual(error.userInfo[NSFilePathErrorKey] as? String, paths[0])
            XCTAssertTrue(error.userInfo[NSUnderlyingErrorKey] as? NSError === first)
            XCTAssertEqual(error.userInfo[SZArchiveErrorTotalIssueCountKey] as? UInt64, UInt64(batch.count))
            XCTAssertEqual(error.userInfo[SZArchiveErrorIssuesTruncatedKey] as? Bool, false)
            let issues = try XCTUnwrap(error.userInfo[SZArchiveErrorIssuesKey] as? [SZArchiveUpdateIssue])
            XCTAssertEqual(issues.map(\.path), Array(paths.prefix(batch.count)))
            XCTAssertTrue(issues.allSatisfy { $0.stage == .delete })
            XCTAssertEqual(issues.map(\.errorCode), batch.map { Int32($0.code) })
            XCTAssertTrue(issues.allSatisfy { $0.message?.isEmpty == false })
        }
    }
}

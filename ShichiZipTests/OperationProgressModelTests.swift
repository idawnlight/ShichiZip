import Observation
import os
import XCTest
#if SHICHIZIP_ZS_VARIANT
    @testable import ShichiZip_ZS
#else
    @testable import ShichiZip
#endif

@MainActor
final class OperationProgressModelTests: XCTestCase {
    private final class RecordingSession: SZOperationSession, @unchecked Sendable {
        private(set) var issuesAtFileCompletion: [UInt64] = []

        override func reportFilesCompleted(_ count: UInt64) {
            super.reportFilesCompleted(count)
            issuesAtFileCompletion.append(totalIssueCount)
        }
    }

    func testCorruptedArchiveStreamsMemberErrorsWhileExtractingAndTesting() throws {
        let root = try makeTemporaryDirectory(named: "live-errors")
        let archiveURL = root.appending(path: "corrupt.zip")
        let names = ["alpha.txt", "beta.txt"]
        let sources = try names.map { name in
            let file = root.appending(path: name)
            try Data(name.utf8).write(to: file)
            return file.path
        }
        let settings = SZCompressionSettings()
        settings.format = .formatZip
        settings.method = .copy
        settings.methodName = "Copy"
        settings.pathMode = .relativePaths
        try SZArchive.create(atPath: archiveURL.path, fromPaths: sources, settings: settings, session: nil)
        var data = try Data(contentsOf: archiveURL)
        for member in try zipFixtureRecords(in: data) {
            data[member.packedDataRange.lowerBound] ^= 1
        }
        try data.write(to: archiveURL)

        let archive = SZArchive()
        try archive.open(atPath: archiveURL.path, session: nil)
        defer { archive.close() }
        for stage: SZArchiveUpdateIssueStage in [.extract, .test] {
            let session = RecordingSession()
            do {
                if stage == .extract {
                    try archive.extract(toPath: root.appending(path: "output").path,
                                        settings: SZExtractionSettings(), session: session)
                } else {
                    try archive.test(with: session)
                }
                XCTFail("Corruption should fail the operation")
            } catch {
                let error = error as NSError
                XCTAssertEqual(error.domain, SZArchiveErrorDomain)
                XCTAssertEqual(error.code, SZArchiveError.Code.partialFailure.rawValue)
                XCTAssertEqual(error.userInfo[NSFilePathErrorKey] as? String, archiveURL.path)
                XCTAssertEqual(session.issuesAtFileCompletion, [1, 2])
                let snapshot = session.snapshot()
                XCTAssertEqual(snapshot.totalIssueCount, 2)
                XCTAssertEqual(snapshot.issues.map(\.path), names)
                XCTAssertEqual(snapshot.issues.map(\.stage), [stage, stage])
                let issues = try XCTUnwrap(error.userInfo[SZArchiveErrorIssuesKey] as? [SZArchiveUpdateIssue])
                XCTAssertEqual(error.userInfo[SZArchiveErrorTotalIssueCountKey] as? UInt64, snapshot.totalIssueCount)
                XCTAssertEqual(error.userInfo[SZArchiveErrorIssuesTruncatedKey] as? Bool, false)
                XCTAssertEqual(issues.map(\.stage), snapshot.issues.map(\.stage))
                XCTAssertEqual(issues.map(\.path), snapshot.issues.map(\.path))
                XCTAssertEqual(issues.map(\.errorCode), snapshot.issues.map(\.errorCode))
                for issue in issues {
                    let reason = try XCTUnwrap(issue.message)
                    XCTAssertFalse(reason.contains(issue.path))
                    XCTAssertNotEqual(issue.errorCode, 0)
                }
            }
        }
    }

    func testFailedArchiveWritesCarryTheArchivePathAndLiveScanIssue() throws {
        let url = try makeArchive(named: "strict-write")
        let missing = url.deletingLastPathComponent().appending(path: "missing.txt")
        let archive = SZArchive()
        try archive.open(atPath: url.path, session: nil)
        defer { archive.close() }
        for inPlace in [true, false] {
            let session = SZOperationSession()
            do {
                if inPlace {
                    try archive.addPaths([missing.path], toArchiveSubdir: "", moveMode: false, session: session)
                } else {
                    try SZArchive.create(atPath: url.path, fromPaths: [missing.path],
                                         settings: SZCompressionSettings(), session: session)
                }
                XCTFail("Updating an existing archive must fail for a missing input")
            } catch {
                let error = error as NSError
                XCTAssertEqual(error.domain, SZArchiveErrorDomain)
                XCTAssertEqual(error.userInfo[NSFilePathErrorKey] as? String, url.path)
                let issues = try XCTUnwrap(error.userInfo[SZArchiveErrorIssuesKey] as? [SZArchiveUpdateIssue])
                XCTAssertEqual(issues.map(\.stage), [.scan])
                XCTAssertEqual(issues.map(\.path), session.snapshot().issues.map(\.path))
                let systemError = NSError(domain: NSPOSIXErrorDomain, code: Int(ENOENT))
                XCTAssertEqual(issues.first?.message, systemError.localizedFailureReason ?? systemError.localizedDescription)
                XCTAssertEqual(error.userInfo[SZArchiveErrorTotalIssueCountKey] as? UInt64, 1)
                XCTAssertEqual(error.userInfo[SZArchiveErrorIssuesTruncatedKey] as? Bool, false)
            }
        }
    }

    func testDisplayTitleUsesOneLineAndOnlyTransientPhaseOverridesOperation() {
        let session = SZOperationSession()
        let model = OperationProgressModel(
            operationTitle: SZL10n.string("progress.updating"),
            initialFileName: nil,
            session: session,
        )
        session.reportPhase(.updating)
        model.apply(session.snapshot())

        XCTAssertEqual(model.displayTitle,
                       SZL10n.string("progress.updating"))

        session.reportPhase(.scanning)
        model.apply(session.snapshot())
        XCTAssertEqual(model.displayTitle,
                       SZL10n.string("progress.scanning"))
    }

    func testModelSwitchesFromIndeterminateToDeterminateProgress() {
        let session = SZOperationSession()
        let model = OperationProgressModel(operationTitle: "Compressing",
                                           initialFileName: nil,
                                           session: session)

        XCTAssertNil(model.progressValue)
        session.reportBytesCompleted(25, total: 100)
        model.apply(session.snapshot())

        XCTAssertEqual(model.progressValue, 0.25)
        XCTAssertNotNil(model.bytesText)
    }

    func testModelCalculatesSpeedAndRemainingTimeWithInjectedClock() throws {
        var currentTime: TimeInterval = 10
        let session = SZOperationSession()
        let model = OperationProgressModel(operationTitle: "Compressing",
                                           initialFileName: nil,
                                           session: session,
                                           now: { currentTime })

        session.reportBytesCompleted(0, total: 1000)
        model.apply(session.snapshot())
        currentTime = 12
        session.reportBytesCompleted(500, total: 1000)
        model.apply(session.snapshot())

        XCTAssertEqual(try XCTUnwrap(model.speedBytesPerSecond),
                       250,
                       accuracy: 0.001)
        XCTAssertNotNil(model.speedText)
        XCTAssertNotNil(model.elapsedDuration())
    }

    func testModelCoalescesRoutineProgressIntoLatestScheduledSnapshot() throws {
        var scheduledUpdate: (() -> Void)?
        let session = SZOperationSession()
        let model = OperationProgressModel(
            operationTitle: "Compressing",
            initialFileName: nil,
            session: session,
            snapshotUpdateScheduler: { action in
                var isCancelled = false
                scheduledUpdate = {
                    guard !isCancelled else { return }
                    action()
                }
                return {
                    isCancelled = true
                }
            },
        )
        let snapshotChanges = OSAllocatedUnfairLock(initialState: 0)
        withObservationTracking {
            _ = model.snapshot
        } onChange: {
            snapshotChanges.withLock { $0 += 1 }
        }

        session.reportBytesCompleted(10, total: 100)
        XCTAssertFalse(model.receive(session.snapshot()))
        XCTAssertEqual(snapshotChanges.withLock { $0 }, 0)
        session.reportBytesCompleted(75, total: 100)
        XCTAssertFalse(model.receive(session.snapshot()))
        XCTAssertEqual(snapshotChanges.withLock { $0 }, 0)

        XCTAssertNil(model.progressValue)
        try XCTUnwrap(scheduledUpdate)()
        XCTAssertEqual(snapshotChanges.withLock { $0 }, 1)
        XCTAssertEqual(model.progressValue, 0.75)
        XCTAssertEqual(model.snapshot.bytesCompleted, 75)
    }

    func testModelAppliesCancellationWithoutWaitingForScheduledProgress() throws {
        var scheduledUpdate: (() -> Void)?
        let session = SZOperationSession()
        let model = OperationProgressModel(
            operationTitle: "Extracting",
            initialFileName: nil,
            session: session,
            snapshotUpdateScheduler: { action in
                var isCancelled = false
                scheduledUpdate = {
                    guard !isCancelled else { return }
                    action()
                }
                return {
                    isCancelled = true
                }
            },
        )

        session.reportProgressFraction(0.5)
        XCTAssertFalse(model.receive(session.snapshot()))
        let staleScheduledUpdate = try XCTUnwrap(scheduledUpdate)

        session.requestCancel()
        XCTAssertTrue(model.receive(session.snapshot()))
        XCTAssertEqual(model.snapshot.phase, .cancelling)
        XCTAssertTrue(model.snapshot.isCancellationRequested)

        staleScheduledUpdate()
        XCTAssertEqual(model.snapshot.phase, .cancelling)
    }

    func testModelEntersTerminalWarningState() {
        let session = SZOperationSession()
        let model = OperationProgressModel(operationTitle: "Compressing",
                                           initialFileName: nil,
                                           session: session)
        session.report(
            SZArchiveUpdateIssue(stage: .open,
                                 path: "/tmp/missing",
                                 errorCode: Int32(ENOENT),
                                 message: "No such file"),
        )

        model.complete(updateOutcome: nil)

        XCTAssertTrue(model.isTerminalWarning)
        XCTAssertFalse(model.isCancelEnabled)
        XCTAssertEqual(model.snapshot.totalIssueCount, 1)
    }

    func testExplicitOutcomeCanDriveTerminalWarningWithoutLiveIssueDelivery() {
        let session = SZOperationSession()
        let model = OperationProgressModel(operationTitle: "Compressing",
                                           initialFileName: nil,
                                           session: session)
        let issue = SZArchiveUpdateIssue(stage: .scan,
                                         path: "/tmp/missing",
                                         errorCode: Int32(ENOENT),
                                         message: "No such file")
        let outcome = SZArchiveUpdateOutcome(completion: .completedWithWarnings,
                                             archiveCommitted: true,
                                             issues: [issue],
                                             totalIssueCount: 1,
                                             issuesTruncated: false)

        model.complete(updateOutcome: outcome)

        XCTAssertTrue(model.isTerminalWarning)
        XCTAssertEqual(model.totalIssueCount, 1)
        XCTAssertEqual(model.displayedIssues.first?.path, "/tmp/missing")
    }

    func testCancelRequestsSessionImmediately() {
        let session = SZOperationSession()
        let model = OperationProgressModel(operationTitle: "Extracting",
                                           initialFileName: nil,
                                           session: session)

        model.requestCancel()

        XCTAssertTrue(session.shouldCancel())
        XCTAssertEqual(model.snapshot.phase, .cancelling)
        XCTAssertFalse(model.isCancelEnabled)
    }

    func testLocalizedLabelValueRespectsColonWidth() {
        XCTAssertEqual(
            SZL10n.labelValue(label: "Speed:", value: "1 MB/s"),
            "Speed: 1 MB/s",
        )
        XCTAssertEqual(
            SZL10n.labelValue(label: "速度：", value: "1 MB/s"),
            "速度：1 MB/s",
        )
        XCTAssertEqual(
            SZL10n.labelValue(label: "速度：  ", value: "1 MB/s"),
            "速度：1 MB/s",
        )
        XCTAssertEqual(
            SZL10n.labelValue(label: "速度:", value: "1 MB/s"),
            "速度: 1 MB/s",
        )
    }

    func testFinalizingDisablesCancellation() {
        let session = SZOperationSession()
        let model = OperationProgressModel(operationTitle: "Updating",
                                           initialFileName: nil,
                                           session: session)
        session.beginFinalizing()
        model.apply(session.snapshot())

        XCTAssertFalse(model.isCancelEnabled)
        XCTAssertEqual(model.snapshot.phase, .finalizing)
    }
}

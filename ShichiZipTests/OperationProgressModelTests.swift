import AppKit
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
            operationTitle: "batch.zip",
            initialFileName: nil,
            session: session,
        )
        session.reportPhase(.updating)
        model.apply(session.snapshot())

        XCTAssertEqual(model.displayTitle, model.operationTitle)

        session.reportPhase(.scanning)
        model.apply(session.snapshot())
        XCTAssertNotEqual(model.displayTitle, model.operationTitle)
        XCTAssertEqual(model.displayTitle, model.phaseText)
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

    func testElapsedClockIncludesScanningAndSamplerResetsWhenMovingArchive() {
        var time: TimeInterval = 0
        let session = SZOperationSession()
        let model = OperationProgressModel(operationTitle: "Update", initialFileName: nil,
                                           session: session, now: { time })
        session.reportPhase(.scanning)
        model.apply(session.snapshot())
        time = 30
        XCTAssertEqual(model.elapsedClockString(), "00:30")

        session.reportPhase(.updating)
        session.reportBytesCompleted(0, total: 10000)
        model.apply(session.snapshot())
        XCTAssertEqual(model.elapsedClockString(), "00:30")
        time = 31
        session.reportBytesCompleted(10000, total: 10000)
        model.apply(session.snapshot())
        XCTAssertEqual(model.speedBytesPerSecond, 10000)
        let revision = model.speedHistoryRevision

        session.reportPhase(.movingArchive)
        session.reportBytesCompleted(0, total: 2000)
        model.apply(session.snapshot())
        XCTAssertNil(model.speedBytesPerSecond)
        XCTAssertNil(model.remainingClockString)
        XCTAssertTrue(model.speedHistory.isEmpty)
        XCTAssertGreaterThan(model.speedHistoryRevision, revision)
        time = 32
        session.reportBytesCompleted(500, total: 2000)
        model.apply(session.snapshot())
        XCTAssertEqual(model.speedBytesPerSecond, 500)
        XCTAssertEqual(model.speedHistory, [500])
        XCTAssertEqual(model.remainingClockString, "00:03")
        XCTAssertEqual(model.elapsedClockString(), "00:32")
    }

    func testByteRollbackWithinPhaseStartsANewSample() {
        var time: TimeInterval = 0
        let session = SZOperationSession()
        let model = OperationProgressModel(operationTitle: "Copy", initialFileName: nil,
                                           session: session, now: { time })
        for bytes: UInt64 in [0, 500, 100, 300] {
            session.reportBytesCompleted(bytes, total: 1000)
            model.apply(session.snapshot())
            time += 1
        }
        XCTAssertEqual(model.speedHistory, [200])
        XCTAssertEqual(model.remainingClockString, "00:03")
    }

    func testPromptExcludesThinkingTimeFromSpeedAndStallDeadline() {
        var time: TimeInterval = 0
        let session = SZOperationSession()
        let model = OperationProgressModel(operationTitle: "Copy", initialFileName: nil,
                                           session: session, now: { time })
        session.reportBytesCompleted(0, total: 1000)
        model.apply(session.snapshot())
        time = 1
        session.reportBytesCompleted(100, total: 1000)
        model.apply(session.snapshot())
        model.beginUserInteractionPrompt()
        time = 31
        model.apply(session.snapshot())
        model.expireSpeedIfStalled()
        XCTAssertEqual(model.speedBytesPerSecond, 100)
        model.endUserInteractionPrompt()
        time = 32
        session.reportBytesCompleted(200, total: 1000)
        model.apply(session.snapshot())
        XCTAssertEqual(model.speedHistory, [100, 100])
        XCTAssertEqual(model.remainingClockString, "00:08")
        XCTAssertEqual(model.elapsedClockString(), "00:32")

        time = 36
        model.expireSpeedIfStalled()
        XCTAssertNil(model.speedBytesPerSecond)
        XCTAssertNil(model.remainingClockString)
    }

    func testNonfiniteAndUnrepresentableElapsedTimeAreUnavailable() {
        var time: TimeInterval = 0
        let model = OperationProgressModel(operationTitle: "Copy", initialFileName: nil,
                                           session: SZOperationSession(), now: { time })
        for value: TimeInterval in [-1, .nan, .infinity, Double(Int.max)] {
            time = value
            XCTAssertNil(model.elapsedDuration())
            XCTAssertEqual(model.elapsedClockString(), "—")
        }
    }

    func testRepeatedUnchangedSnapshotsHoldThenExpireSpeedAndETA() {
        var time: TimeInterval = 0
        let session = SZOperationSession()
        let model = OperationProgressModel(operationTitle: "Copy", initialFileName: nil,
                                           session: session, now: { time })
        session.reportBytesCompleted(0, total: 1000)
        model.apply(session.snapshot())
        time = 1
        session.reportBytesCompleted(250, total: 1000)
        model.apply(session.snapshot())
        let revision = model.speedHistoryRevision
        time = 2
        model.apply(session.snapshot())
        XCTAssertEqual(model.speedBytesPerSecond, 250)
        XCTAssertEqual(model.remainingClockString, "00:03")
        XCTAssertEqual(model.speedHistoryRevision, revision)

        for _ in 0 ..< 150 {
            time += 0.2
            model.apply(session.snapshot())
        }
        XCTAssertNil(model.speedBytesPerSecond)
        XCTAssertTrue(model.speedHistory.isEmpty)
        XCTAssertGreaterThan(model.speedHistoryRevision, revision)
        XCTAssertNil(model.remainingClockString)
    }

    func testStallDuringWarmupDoesNotTurnPendingBytesIntoASpeedSample() {
        var time: TimeInterval = 0
        let session = SZOperationSession()
        let model = OperationProgressModel(operationTitle: "Copy", initialFileName: nil,
                                           session: session, now: { time })
        session.reportBytesCompleted(0, total: 1000)
        model.apply(session.snapshot())
        time = 0.1
        session.reportBytesCompleted(100, total: 1000)
        model.apply(session.snapshot())
        time = 5
        model.apply(session.snapshot())
        XCTAssertNil(model.speedBytesPerSecond)
        XCTAssertTrue(model.speedHistory.isEmpty)
        time = 6
        session.reportBytesCompleted(200, total: 1000)
        model.apply(session.snapshot())
        XCTAssertEqual(model.speedHistory, [100])
    }

    func testRemainingClockPreservesHoursLargerThanInt32() {
        var time: TimeInterval = 0
        let session = SZOperationSession()
        let model = OperationProgressModel(operationTitle: "Copy", initialFileName: nil,
                                           session: session, now: { time })
        let total = (UInt64(Int32.max) + 1) * 3600 + 1
        session.reportBytesCompleted(0, total: total)
        model.apply(session.snapshot())
        time = 1
        session.reportBytesCompleted(1, total: total)
        model.apply(session.snapshot())
        XCTAssertEqual(model.remainingClockString, "2147483648:00:00")
    }

    func testUnrepresentableRemainingClockIsUnavailable() {
        var time: TimeInterval = 0
        let session = SZOperationSession()
        let model = OperationProgressModel(operationTitle: "Copy", initialFileName: nil,
                                           session: session, now: { time })
        session.reportBytesCompleted(0, total: .max)
        model.apply(session.snapshot())
        time = 1
        session.reportBytesCompleted(1, total: .max)
        model.apply(session.snapshot())
        XCTAssertNil(model.remainingClockString)
    }

    func testOnlyFirstWarningBypassesScheduler() throws {
        var scheduledUpdates: [() -> Void] = []
        let session = SZOperationSession()
        let model = OperationProgressModel(operationTitle: "Copy", initialFileName: nil, session: session,
                                           snapshotUpdateScheduler: { action in
                                               scheduledUpdates.append(action)
                                               return {}
                                           })
        var immediateUpdates: [Int] = []
        for index in 1 ... 300 {
            session.report(SZArchiveUpdateIssue(stage: .scan, path: "file-\(index)",
                                                errorCode: Int32(EACCES), message: nil))
            if model.receive(session.snapshot()) { immediateUpdates.append(index) }
        }
        XCTAssertEqual(immediateUpdates, [1])
        XCTAssertEqual(model.totalIssueCount, 1)
        XCTAssertEqual(scheduledUpdates.count, 1)
        try XCTUnwrap(scheduledUpdates.first)()
        XCTAssertEqual(model.totalIssueCount, 300)
        XCTAssertEqual(model.displayedIssues.count, 256)
    }

    func testUserCancellationIncludesTaskAndCocoaCancellations() {
        XCTAssertTrue(szIsUserCancellation(CancellationError()))
        XCTAssertTrue(szIsUserCancellation(NSError(domain: NSCocoaErrorDomain, code: NSUserCancelledError)))
        XCTAssertFalse(szIsUserCancellation(CocoaError(.fileReadNoPermission)))
    }

    func testCancelledTaskDoesNotWaitForTerminalWarningAcknowledgement() async {
        let presenter = ArchiveOperationPresenter(operationTitle: "Copy", initialFileName: nil,
                                                  parentWindow: nil, deferredDisplay: true)
        presenter.session.report(SZArchiveUpdateIssue(stage: .scan, path: "input", errorCode: Int32(EACCES), message: nil))
        let task = Task { await presenter.finishSuccessfully(updateOutcome: nil) }
        task.cancel()
        await task.value
        XCTAssertTrue(presenter.model.isTerminalWarning)
        XCTAssertNil(presenter.model.closeAction)
    }

    func testStandaloneProgressWindowKeepsItsCloseButtonAboveContentAndRequestsCancellation() throws {
        let presenter = ArchiveOperationPresenter(operationTitle: "Copy", initialFileName: nil,
                                                  parentWindow: nil, deferredDisplay: false)
        presenter.start()
        defer { presenter.finishWithFailure() }
        let window = try standaloneProgressWindow(for: presenter)
        XCTAssertFalse(presenter.session.isCancellationRequested)
        window.performClose(nil)
        XCTAssertTrue(presenter.session.isCancellationRequested)
    }

    func testStandalonePreferenceKeepsProgressAndCompletionWarningsNonModalWithAParent() async throws {
        XCTAssertFalse(SZSettings.preferStandaloneDialogWindows)
        SZSettings.preferStandaloneDialogWindows = true
        defer { SZSettings.preferStandaloneDialogWindows = false }
        let parent = makeProgressParent()
        defer { parent.close() }
        let presenter = ArchiveOperationPresenter(operationTitle: "Copy", initialFileName: nil,
                                                  parentWindow: parent, deferredDisplay: false)
        presenter.start()
        defer { presenter.finishWithFailure() }
        let window = try standaloneProgressWindow(for: presenter)
        XCTAssertNil(parent.attachedSheet)
        presenter.session.report(SZArchiveUpdateIssue(stage: .read, path: "input", errorCode: Int32(EACCES), message: nil))
        szAfterModalEvent {
            XCTAssertTrue(presenter.model.isTerminalWarning)
            XCTAssertTrue(window.isVisible)
            XCTAssertNil(NSApp.modalWindow)
            XCTAssertNil(parent.attachedSheet)
            XCTAssertNil(window.sheetParent)
            window.performClose(nil)
        }
        await presenter.finishSuccessfully(updateOutcome: nil)
        XCTAssertFalse(window.isVisible)
        XCTAssertFalse(presenter.session.isCancellationRequested)
    }

    private func standaloneProgressWindow(for presenter: ArchiveOperationPresenter) throws -> NSWindow {
        let window = try XCTUnwrap(NSApp.windows.first { $0.delegate === presenter })
        XCTAssertTrue(window.isVisible)
        XCTAssertNil(NSApp.modalWindow)
        XCTAssertNil(window.sheetParent)
        XCTAssertTrue(window.styleMask.contains([.titled, .closable]))
        XCTAssertFalse(window.styleMask.contains(.fullSizeContentView))
        XCTAssertEqual(window.titleVisibility, .visible)
        XCTAssertFalse(window.titlebarAppearsTransparent)
        let content = try XCTUnwrap(window.contentView)
        let close = try XCTUnwrap(window.standardWindowButton(.closeButton))
        let closeFrame = close.convert(close.bounds, to: nil)
        XCTAssertFalse(closeFrame.isEmpty)
        XCTAssertFalse(closeFrame.intersects(content.convert(content.bounds, to: nil)))
        return window
    }

    func testExternalSheetDismissalCancelsAndDoesNotReopenOnLateSnapshotsOrWarnings() async throws {
        let parent = makeProgressParent()
        defer { parent.close() }
        let presenter = ArchiveOperationPresenter(operationTitle: "Copy", initialFileName: nil,
                                                  parentWindow: parent, deferredDisplay: false)
        presenter.start()
        let sheet = try XCTUnwrap(parent.attachedSheet)
        let deliver = try XCTUnwrap(presenter.session.snapshotHandler)
        parent.endSheet(sheet)
        XCTAssertTrue(presenter.session.isCancellationRequested)
        XCTAssertFalse(sheet.isVisible)
        XCTAssertNil(parent.attachedSheet)
        presenter.session.report(SZArchiveUpdateIssue(stage: .read, path: "late", errorCode: Int32(EACCES), message: nil))
        deliver(presenter.session.snapshot())
        XCTAssertNil(parent.attachedSheet)
        XCTAssertFalse(sheet.isVisible)

        let timeout = Timer(fire: Date(timeIntervalSinceNow: 3), interval: 0, repeats: false) { _ in
            MainActor.assumeIsolated {
                XCTFail("An externally dismissed sheet must not wait for acknowledgement")
                presenter.model.close()
            }
        }
        RunLoop.main.add(timeout, forMode: .common)
        defer { timeout.invalidate() }
        await presenter.finishSuccessfully(updateOutcome: nil)
        XCTAssertTrue(presenter.model.isTerminalWarning)
        XCTAssertNil(presenter.session.snapshotHandler)
        XCTAssertNil(presenter.model.closeAction)
        XCTAssertNil(parent.attachedSheet)
        XCTAssertFalse(sheet.isVisible)
    }

    func testFailureDetachesProgressBeforeTheCallerPresentsItsError() throws {
        let parent = makeProgressParent()
        defer { parent.close() }
        let presenter = ArchiveOperationPresenter(operationTitle: "Extract", initialFileName: nil,
                                                  parentWindow: parent, deferredDisplay: false)
        presenter.start()
        let sheet = try XCTUnwrap(parent.attachedSheet)
        let deliver = try XCTUnwrap(presenter.session.snapshotHandler)
        presenter.finishWithFailure()
        XCTAssertFalse(sheet.isVisible)
        XCTAssertNil(parent.attachedSheet)
        XCTAssertNil(presenter.session.snapshotHandler)
        XCTAssertFalse(presenter.session.isCancellationRequested)
        szPresentError(CocoaError(.fileReadNoPermission), for: parent)
        let errorSheet = try XCTUnwrap(parent.attachedSheet)
        XCTAssertFalse(sheet === errorSheet)
        presenter.session.requestCancel()
        deliver(presenter.session.snapshot())
        XCTAssertTrue(parent.attachedSheet === errorSheet)
        XCTAssertFalse(sheet.isVisible)
        (errorSheet.windowController as? SZModalDialogController)?.cancelModalPresentation()
    }

    private func makeProgressParent() -> NSWindow {
        let parent = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 480),
                              styleMask: .titled, backing: .buffered, defer: false)
        parent.isRestorable = false
        parent.isReleasedWhenClosed = false
        parent.orderFront(nil)
        return parent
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

    func testProgressViewControllerUsesNativeProgressIndicatorAndTransitionsToTerminalWarnings() throws {
        var currentTime: TimeInterval = 100
        let session = SZOperationSession()
        let model = OperationProgressModel(operationTitle: "Extracting",
                                           initialFileName: "sample.7z",
                                           session: session,
                                           now: { currentTime })
        let controller = OperationProgressViewController(model: model)
        let window = NSWindow(contentViewController: controller)
        window.isRestorable = false
        window.isReleasedWhenClosed = false
        defer { window.close() }

        let indeterminate = try XCTUnwrap(
            findView(withIdentifier: "operationProgress.progress", in: controller.view) as? NSProgressIndicator,
        )
        XCTAssertTrue(indeterminate.isIndeterminate)
        XCTAssertFalse(indeterminate.isHidden)
        let bars = try XCTUnwrap(indeterminate.superview).subviews.compactMap { $0 as? NSProgressIndicator }
        XCTAssertEqual(bars.count, 2)
        let progressIndicator = try XCTUnwrap(bars.first { !$0.isIndeterminate })
        XCTAssertTrue(progressIndicator.isHidden)
        XCTAssertTrue(progressIndicator.accessibilityIdentifier().isEmpty)

        var layoutCallbacks = 0
        controller.onLayoutMetricsChanged = {
            layoutCallbacks += 1
        }

        session.reportBytesCompleted(0, total: 100)
        model.apply(session.snapshot())
        XCTAssertTrue(indeterminate.isIndeterminate)
        XCTAssertTrue(indeterminate.isHidden)
        XCTAssertTrue(indeterminate.accessibilityIdentifier().isEmpty)
        XCTAssertFalse(progressIndicator.isIndeterminate)
        XCTAssertFalse(progressIndicator.isHidden)
        XCTAssertEqual(progressIndicator.accessibilityIdentifier(), "operationProgress.progress")
        XCTAssertEqual(progressIndicator.doubleValue, 0, accuracy: 0.001)

        currentTime = 104
        session.reportBytesCompleted(50, total: 100)
        session.report(
            SZArchiveUpdateIssue(stage: .open,
                                 path: "docs/locked.pdf",
                                 errorCode: Int32(EACCES),
                                 message: "Permission denied"),
        )
        model.apply(session.snapshot())
        XCTAssertGreaterThan(layoutCallbacks, 0)
        XCTAssertEqual(progressIndicator.doubleValue, 0.5, accuracy: 0.001)
        XCTAssertEqual(model.elapsedClockString(), "00:04")
        XCTAssertEqual(model.remainingClockString, "00:04")
        window.setContentSize(controller.preferredWindowContentSize())
        XCTAssertNotNil(findView(withIdentifier: "operationProgress.liveIssues", in: controller.view))
        XCTAssertNil(findView(withIdentifier: "operationProgress.issues", in: controller.view))

        model.complete(updateOutcome: nil)
        XCTAssertTrue(model.isTerminalWarning)
        let size = controller.preferredWindowContentSize()
        window.setContentSize(size)
        controller.view.layoutSubtreeIfNeeded()
        XCTAssertNil(findView(withIdentifier: "operationProgress.liveIssues", in: controller.view))
        XCTAssertNil(findView(withIdentifier: "operationProgress.progress", in: controller.view))
        let issues = try XCTUnwrap(findView(withIdentifier: "operationProgress.issues", in: controller.view) as? NSScrollView)
        XCTAssertLessThan(issues.frame.height, 100)
        let summary = try XCTUnwrap(findView(withIdentifier: "issueList.summary", in: controller.view) as? NSTextField)
        XCTAssertEqual(summary.textColor, .systemOrange)
        XCTAssertNil(findView(withIdentifier: "issueList.truncated", in: controller.view))
        XCTAssertNotNil(findView(withIdentifier: "operationProgress.issue.0", in: controller.view))
        let close = try XCTUnwrap(findView(withIdentifier: "operationProgress.close", in: controller.view))
        let closeRect = controller.view.convert(close.alignmentRect(forFrame: close.frame), from: close.superview)
        XCTAssertEqual(closeRect.minY, 18, accuracy: 0.5)
    }

    func testVisibleProgressTransitionsKeepBarGeometryAndDoNotInheritTheSweepingAnimation() throws {
        let session = SZOperationSession()
        let model = OperationProgressModel(operationTitle: "Copy", initialFileName: nil, session: session)
        let controller = OperationProgressViewController(model: model)
        let window = NSWindow(contentViewController: controller)
        window.isRestorable = false
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let root = controller.view
        root.wantsLayer = true
        window.setContentSize(controller.preferredWindowContentSize())
        window.setFrameOrigin(NSPoint(x: -10000, y: -10000))
        window.orderFront(nil)
        XCTAssertTrue(window.isVisible)

        func visibleBar() throws -> NSProgressIndicator {
            root.layoutSubtreeIfNeeded()
            window.displayIfNeeded()
            CATransaction.flush()
            let bar = try XCTUnwrap(findView(withIdentifier: "operationProgress.progress", in: root) as? NSProgressIndicator)
            XCTAssertFalse(bar.isHiddenOrHasHiddenAncestor)
            return bar
        }
        func verifyLayers(_ layer: CALayer) {
            XCTAssertFalse(layer.animationKeys()?.contains("overallIndeterminateAnimation") == true)
            XCTAssertGreaterThanOrEqual(layer.transform.m11, 0)
            for child in layer.sublayers ?? [] { verifyLayers(child) }
        }
        let initialSnapshot = session.snapshot()
        let initial = try visibleBar()
        XCTAssertTrue(initial.isIndeterminate)
        let originalFrame = initial.convert(initial.bounds, to: root)
        let cancel = try XCTUnwrap(findView(withIdentifier: "operationProgress.cancel", in: root) as? NSButton)
        let originalButtonWidth = cancel.frame.width
        XCTAssertGreaterThan(originalFrame.width, 0)
        for fraction in [0.0, 0.24, 0.8, 0.4, 1.0] {
            session.reportProgressFraction(fraction)
            model.apply(session.snapshot())
            let bar = try visibleBar()
            XCTAssertTrue(initial.isHidden)
            XCTAssertFalse(bar === initial)
            XCTAssertFalse(bar.isIndeterminate)
            XCTAssertEqual(bar.doubleValue, fraction, accuracy: 0.001)
            XCTAssertEqual(bar.convert(bar.bounds, to: root), originalFrame)
            try verifyLayers(XCTUnwrap(bar.layer))
        }
        model.apply(initialSnapshot)
        XCTAssertTrue(try visibleBar() === initial)
        for phase: SZOperationPhase in [.cancelling, .finalizing] {
            session.reportPhase(phase)
            model.apply(session.snapshot())
            let bar = try visibleBar()
            XCTAssertEqual(bar.convert(bar.bounds, to: root), originalFrame)
            XCTAssertEqual(cancel.frame.width, originalButtonWidth)
            XCTAssertGreaterThanOrEqual(cancel.frame.width, cancel.intrinsicContentSize.width)
        }
    }

    func testLongCountsAndClockValuesTruncateInsideTheirColumns() throws {
        var time: TimeInterval = 0
        let session = SZOperationSession()
        let model = OperationProgressModel(operationTitle: "Copy", initialFileName: nil, session: session, now: { time })
        let controller = OperationProgressViewController(model: model)
        let root = controller.view
        let size = controller.preferredWindowContentSize()
        root.setFrameSize(size)
        session.reportFilesTotal(.max)
        session.reportFilesCompleted(.max - 1)
        let total = UInt64(Int64.max / 2)
        session.reportBytesCompleted(0, total: total)
        model.apply(session.snapshot())
        time = 1
        session.reportBytesCompleted(1, total: total)
        model.apply(session.snapshot())
        func check(_ name: String, width: CGFloat) throws {
            root.layoutSubtreeIfNeeded()
            let label = try XCTUnwrap(findView(withIdentifier: "operationProgress.\(name)", in: root) as? NSTextField)
            let visibleWidth = label.alignmentRect(forFrame: label.frame).width
            XCTAssertEqual(label.lineBreakMode, .byTruncatingTail)
            XCTAssertTrue(label.usesSingleLineMode)
            XCTAssertGreaterThan(visibleWidth, 0)
            XCTAssertLessThanOrEqual(visibleWidth, width)
            XCTAssertGreaterThan(label.intrinsicContentSize.width, visibleWidth)
        }
        try check("files", width: 232)
        try check("remaining", width: 110)
        time = Double(total)
        model.apply(session.snapshot())
        try check("elapsed", width: 110)
        XCTAssertEqual(controller.preferredWindowContentSize(), size)
    }

    func testFirstIssueExpandsLivePreviewAndDisclosureTogglesIt() throws {
        let session = SZOperationSession()
        let model = OperationProgressModel(operationTitle: "sample.zip", initialFileName: nil, session: session)
        let controller = OperationProgressViewController(model: model)
        let root = controller.view
        session.report(SZArchiveUpdateIssue(stage: .scan, path: "first.txt", errorCode: Int32(EACCES), message: nil))
        XCTAssertTrue(model.receive(session.snapshot()))
        let header = try XCTUnwrap(findView(withIdentifier: "operationProgress.liveIssues", in: root) as? LiveWarningDisclosureHeaderView)
        let preview = try XCTUnwrap(findView(withIdentifier: "operationProgress.livePreview", in: root))
        XCTAssertTrue(header.isExpanded)
        XCTAssertFalse(preview.isHiddenOrHasHiddenAncestor)
        let expandedHeight = controller.preferredWindowContentSize().height
        XCTAssertTrue(header.accessibilityPerformPress())
        XCTAssertFalse(header.isExpanded)
        XCTAssertLessThan(controller.preferredWindowContentSize().height, expandedHeight)
        XCTAssertTrue(header.accessibilityPerformPress())
        XCTAssertTrue(header.isExpanded)
        XCTAssertEqual(controller.preferredWindowContentSize().height, expandedHeight)
    }

    func testLiveBadgeAndPreviewFollowIssueSeverityAcrossRetries() throws {
        let session = SZOperationSession()
        let model = OperationProgressModel(operationTitle: "sample.zip", initialFileName: nil, session: session)
        let controller = OperationProgressViewController(model: model)
        let root = controller.view
        var previousPreview: NSView?
        for stage: SZArchiveUpdateIssueStage in [.open, .extract, .scan, .test] {
            session.clearIssues()
            session.report(SZArchiveUpdateIssue(stage: stage, path: "file-\(stage.rawValue)", errorCode: 1, message: nil))
            model.apply(session.snapshot())
            let header = try XCTUnwrap(findView(withIdentifier: "operationProgress.liveIssues", in: root) as? LiveWarningDisclosureHeaderView)
            XCTAssertEqual(model.hasErrorIssues, stage == .test || stage == .extract)
            XCTAssertEqual(header.isError, model.hasErrorIssues)
            let preview = try XCTUnwrap(findView(withIdentifier: "operationProgress.livePreview", in: root))
            XCTAssertFalse(preview === previousPreview)
            previousPreview = preview
        }
        session.clearIssues()
        XCTAssertTrue(model.receive(session.snapshot()))
        XCTAssertFalse(model.hasErrorIssues)
        XCTAssertEqual(model.totalIssueCount, 0)
    }

    func testExpandedLiveWarningsReuseTheirPreviewOnceRetainedIssuesAreCapped() throws {
        let session = SZOperationSession()
        let model = OperationProgressModel(operationTitle: "Copy", initialFileName: nil, session: session)
        let controller = OperationProgressViewController(model: model)
        let root = controller.view
        for index in 0 ..< 256 {
            session.report(SZArchiveUpdateIssue(stage: .scan, path: "file-\(index)",
                                                errorCode: Int32(EACCES), message: nil))
        }
        model.apply(session.snapshot())
        let preview = try XCTUnwrap(findView(withIdentifier: "operationProgress.livePreview", in: root))
        var layoutChanges = 0
        controller.onLayoutMetricsChanged = { layoutChanges += 1 }
        session.report(SZArchiveUpdateIssue(stage: .read, path: "file-257", errorCode: Int32(EACCES), message: nil))
        model.apply(session.snapshot())
        XCTAssertEqual(model.totalIssueCount, 257)
        XCTAssertEqual(layoutChanges, 0)
        XCTAssertTrue(preview === findView(withIdentifier: "operationProgress.livePreview", in: root))
        XCTAssertTrue(model.issuesTruncated)
        session.clearIssues()
        model.apply(session.snapshot())
        XCTAssertFalse(model.issuesTruncated)
        XCTAssertTrue(model.displayedIssues.isEmpty)
    }

    private func findView(withIdentifier identifier: String, in view: NSView) -> NSView? {
        if view.accessibilityIdentifier() == identifier {
            return view
        }
        for subview in view.subviews {
            if let match = findView(withIdentifier: identifier, in: subview) {
                return match
            }
        }
        return nil
    }
}

import Foundation
import Observation

enum OperationIssueSeverity {
    case warning, error

    func summary(totalIssueCount: UInt64) -> String {
        let key = self == .error ? "column.errors" : "column.warningFlags"
        return SZL10n.labelValue(label: SZL10n.colonLabel(key), value: "\(totalIssueCount)")
    }
}

@MainActor
@Observable
final class OperationProgressModel {
    typealias SnapshotUpdateScheduler = (
        _ action: @escaping @MainActor () -> Void,
    ) -> () -> Void

    enum CompletionState: Equatable {
        case running
        case completedWithWarnings
    }

    private nonisolated static let snapshotUpdateInterval: Duration = .milliseconds(200)

    let operationTitle: String

    private(set) var snapshot: SZOperationSnapshot
    private(set) var completionState = CompletionState.running
    private(set) var speedBytesPerSecond: Double?
    @ObservationIgnored private(set) var speedHistory: [Double] = []
    @ObservationIgnored private(set) var speedHistoryRevision = 0
    private(set) var updateOutcome: SZArchiveUpdateOutcome?

    @ObservationIgnored var closeAction: (() -> Void)?
    @ObservationIgnored var onUpdate: (() -> Void)?

    private let session: SZOperationSession
    private let now: () -> TimeInterval
    private let snapshotUpdateScheduler: SnapshotUpdateScheduler
    @ObservationIgnored private let operationStartTime: TimeInterval
    @ObservationIgnored private var promptStartTime: TimeInterval?
    @ObservationIgnored private var lastSampleTime: TimeInterval
    @ObservationIgnored private var lastSampleBytes: UInt64
    @ObservationIgnored private var lastByteAdvanceTime: TimeInterval
    @ObservationIgnored private var cachedBytesTotal: UInt64 = 0
    @ObservationIgnored private var cachedBytesTotalText = ""
    @ObservationIgnored private var pendingSnapshot: SZOperationSnapshot?
    @ObservationIgnored private var cancelScheduledSnapshotUpdate: (() -> Void)?

    init(operationTitle: String,
         initialFileName: String?,
         session: SZOperationSession,
         now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
         snapshotUpdateScheduler: @escaping SnapshotUpdateScheduler = OperationProgressModel
             .scheduleSnapshotUpdate)
    {
        self.operationTitle = operationTitle
        self.session = session
        self.now = now
        self.snapshotUpdateScheduler = snapshotUpdateScheduler
        operationStartTime = now()
        lastSampleTime = operationStartTime
        lastByteAdvanceTime = operationStartTime

        if let initialFileName, !initialFileName.isEmpty {
            session.reportCurrentFileName(initialFileName)
        }
        let initialSnapshot = session.snapshot()
        snapshot = initialSnapshot
        lastSampleBytes = initialSnapshot.bytesCompleted
        speedHistory.reserveCapacity(32)
    }

    @discardableResult
    func receive(_ snapshot: SZOperationSnapshot) -> Bool {
        if requiresImmediateUpdate(snapshot) {
            apply(snapshot)
            return true
        }

        pendingSnapshot = snapshot
        guard cancelScheduledSnapshotUpdate == nil else {
            return false
        }

        cancelScheduledSnapshotUpdate = snapshotUpdateScheduler { [weak self] in
            guard let self else { return }
            cancelScheduledSnapshotUpdate = nil
            guard let pendingSnapshot else { return }
            self.pendingSnapshot = nil
            applyNow(pendingSnapshot)
        }
        return false
    }

    func apply(_ snapshot: SZOperationSnapshot) {
        discardPendingSnapshot()
        applyNow(snapshot)
    }

    private func applyNow(_ snapshot: SZOperationSnapshot) {
        updateMetrics(using: snapshot)
        self.snapshot = snapshot
        onUpdate?()
    }

    func complete(updateOutcome: SZArchiveUpdateOutcome?) {
        let finalSnapshot = session.snapshot()
        discardPendingSnapshot()
        updateMetrics(using: finalSnapshot)
        snapshot = finalSnapshot
        self.updateOutcome = updateOutcome
        if finalSnapshot.totalIssueCount > 0 || updateOutcome?.hasWarnings == true {
            completionState = .completedWithWarnings
        }
        onUpdate?()
    }

    func requestCancel() {
        guard isCancelEnabled else { return }
        session.requestCancel()
        apply(session.snapshot())
    }

    /// A synchronous prompt can run a nested event loop. Freeze only the sampler,
    /// including its stall deadline; the operation clock continues to show wall time.
    func beginUserInteractionPrompt() {
        promptStartTime = now()
    }

    func endUserInteractionPrompt() {
        guard let promptStartTime else { return }
        let paused = now() - promptStartTime
        lastSampleTime += paused
        lastByteAdvanceTime += paused
        self.promptStartTime = nil
    }

    func close() {
        closeAction?()
    }

    var isTerminalWarning: Bool {
        completionState == .completedWithWarnings
    }

    var isCancelEnabled: Bool {
        completionState == .running
            && snapshot.isCancellationAllowed
            && !snapshot.isCancellationRequested
    }

    var phaseText: String {
        if isTerminalWarning {
            return SZL10n.string("app.progress.completedWithWarnings")
        }
        if snapshot.isCancellationRequested || snapshot.phase == .cancelling {
            return SZL10n.string("app.progress.cancelling")
        }

        switch snapshot.phase {
        case .waiting:
            return SZL10n.string("app.progress.working")
        case .scanning:
            return SZL10n.string("progress.scanning")
        case .opening:
            return SZL10n.string("progress.opening")
        case .reading:
            return SZL10n.string("progress.analyzing")
        case .compressing:
            return SZL10n.string("progress.compressing")
        case .extracting:
            return SZL10n.string("progress.extracting")
        case .updating:
            return SZL10n.string("progress.updating")
        case .deleting:
            return SZL10n.string("progress.deleting")
        case .movingArchive:
            return SZL10n.string("progress.repacking")
        case .cancelling:
            return SZL10n.string("app.progress.cancelling")
        case .finalizing:
            return SZL10n.string("app.progress.finalizing")
        @unknown default:
            return SZL10n.string("app.progress.working")
        }
    }

    var displayTitle: String {
        if isTerminalWarning {
            return phaseText
        }

        switch snapshot.phase {
        case .scanning, .opening, .movingArchive, .cancelling, .finalizing:
            return phaseText
        default:
            return operationTitle
        }
    }

    var progressValue: Double? {
        guard snapshot.hasReportedProgress else { return nil }
        return min(max(snapshot.progressFraction, 0), 1)
    }

    var bytesText: String? {
        guard snapshot.bytesTotal > 0 else { return nil }
        let completed = DialogLayout.formatFileBytes(snapshot.bytesCompleted)
        let total = formattedBytesTotal(snapshot.bytesTotal)
        let percentage = Int(min(max(snapshot.progressFraction, 0), 1) * 100)
        return "\(completed) / \(total) (\(percentage)%)"
    }

    var byteCountsText: String? {
        guard snapshot.bytesTotal > 0 else { return nil }
        let completed = DialogLayout.formatFileBytes(snapshot.bytesCompleted)
        let total = formattedBytesTotal(snapshot.bytesTotal)
        return "\(completed) / \(total)"
    }

    var speedText: String? {
        guard let speedBytesPerSecond, speedBytesPerSecond > 0 else { return nil }
        let displaySpeed = UInt64(
            min(speedBytesPerSecond, Double(Int64.max)),
        )
        return "\(DialogLayout.formatFileBytes(displaySpeed))/s"
    }

    var displayedIssues: [SZArchiveUpdateIssue] {
        if snapshot.totalIssueCount > 0 {
            return snapshot.issues
        }
        return updateOutcome?.issues ?? []
    }

    var totalIssueCount: UInt64 {
        if snapshot.totalIssueCount > 0 {
            return snapshot.totalIssueCount
        }
        return updateOutcome?.totalIssueCount ?? 0
    }

    var issuesTruncated: Bool {
        if snapshot.totalIssueCount > 0 {
            return snapshot.areIssuesTruncated
        }
        return updateOutcome?.areIssuesTruncated ?? false
    }

    var hasErrorIssues: Bool {
        displayedIssues.contains { $0.stage == .extract || $0.stage == .test }
    }

    var issueSummary: String {
        let severity: OperationIssueSeverity = hasErrorIssues ? .error : .warning
        return severity.summary(totalIssueCount: totalIssueCount)
    }

    func elapsedDuration() -> String? {
        let elapsed = now() - operationStartTime
        guard elapsed >= 0.3 else { return nil }
        return Self.durationString(elapsed)
    }

    func elapsedClockString() -> String {
        Self.clockString(now() - operationStartTime) ?? "—"
    }

    var remainingClockString: String? {
        guard snapshot.bytesTotal > snapshot.bytesCompleted,
              let speedBytesPerSecond,
              speedBytesPerSecond > 0
        else {
            return nil
        }
        let remainingBytes = snapshot.bytesTotal - snapshot.bytesCompleted
        return Self.clockString(Double(remainingBytes) / speedBytesPerSecond)
    }

    static func issueStageText(_ stage: SZArchiveUpdateIssueStage) -> String {
        switch stage {
        case .scan:
            SZL10n.string("progress.scanning")
        case .open:
            SZL10n.string("progress.opening")
        case .read:
            SZL10n.string("progress.analyzing")
        case .update:
            SZL10n.string("progress.updating")
        case .extract:
            SZL10n.string("progress.extracting")
        case .test:
            SZL10n.string("progress.testing")
        case .delete:
            SZL10n.string("delete.deleting")
        @unknown default:
            SZL10n.string("progress.errors")
        }
    }

    static func issueMessage(_ issue: SZArchiveUpdateIssue) -> String {
        if let message = issue.message, !message.isEmpty {
            return message
        }
        return String(format: "0x%08X", UInt32(bitPattern: issue.errorCode))
    }

    private func resetSampler(at time: TimeInterval, bytes: UInt64) {
        lastSampleTime = time
        lastByteAdvanceTime = time
        lastSampleBytes = bytes
        guard speedBytesPerSecond != nil else { return }
        speedBytesPerSecond = nil
        speedHistory.removeAll(keepingCapacity: true)
        speedHistoryRevision &+= 1
    }

    func expireSpeedIfStalled() {
        expireSpeedIfStalled(at: promptStartTime ?? now())
    }

    private func expireSpeedIfStalled(at time: TimeInterval) {
        // Bytes that arrived during warmup may not have produced a sample yet.
        guard time - lastByteAdvanceTime > 3,
              speedBytesPerSecond != nil || snapshot.bytesCompleted > lastSampleBytes else { return }
        resetSampler(at: time, bytes: snapshot.bytesCompleted)
    }

    private func updateMetrics(using candidate: SZOperationSnapshot) {
        let time = promptStartTime ?? now()
        let bytes = candidate.bytesCompleted
        // A growing estimate in the same phase is not a new byte counter.
        if candidate.bytesTotal < snapshot.bytesTotal || bytes < snapshot.bytesCompleted
            || (snapshot.bytesTotal == 0 && candidate.bytesTotal > 0)
            || (candidate.phase != snapshot.phase && candidate.phase == .movingArchive)
        {
            resetSampler(at: time, bytes: bytes)
            return
        }
        guard candidate.bytesTotal > 0 else { return }
        guard bytes > snapshot.bytesCompleted else {
            expireSpeedIfStalled(at: time)
            return
        }
        lastByteAdvanceTime = time
        let dt = time - lastSampleTime
        guard dt.isFinite, dt >= (speedBytesPerSecond == nil ? 0.3 : 0.15) else { return }
        let instantSpeed = Double(bytes - lastSampleBytes) / dt
        lastSampleTime = time
        lastSampleBytes = bytes
        speedBytesPerSecond = if let previousSpeed = speedBytesPerSecond {
            previousSpeed * 0.65 + instantSpeed * 0.35
        } else {
            instantSpeed
        }
        if speedHistory.count == 32 { speedHistory.removeFirst() }
        speedHistory.append(instantSpeed)
        speedHistoryRevision &+= 1
    }

    private func formattedBytesTotal(_ total: UInt64) -> String {
        if total != cachedBytesTotal || cachedBytesTotalText.isEmpty {
            cachedBytesTotal = total
            cachedBytesTotalText = DialogLayout.formatFileBytes(total)
        }
        return cachedBytesTotalText
    }

    private func requiresImmediateUpdate(_ candidate: SZOperationSnapshot) -> Bool {
        candidate.phase != snapshot.phase
            || candidate.isWaitingForUserInteraction != snapshot.isWaitingForUserInteraction
            || candidate.isCancellationRequested != snapshot.isCancellationRequested
            || candidate.isCancellationAllowed != snapshot.isCancellationAllowed
            || (snapshot.totalIssueCount == 0) != (candidate.totalIssueCount == 0)
    }

    private func discardPendingSnapshot() {
        cancelScheduledSnapshotUpdate?()
        cancelScheduledSnapshotUpdate = nil
        pendingSnapshot = nil
    }

    private nonisolated static func scheduleSnapshotUpdate(
        _ action: @escaping @MainActor () -> Void,
    ) -> () -> Void {
        let task = Task { @MainActor in
            do {
                try await Task.sleep(for: snapshotUpdateInterval)
            } catch {
                return
            }
            action()
        }
        return {
            task.cancel()
        }
    }

    private static func wholeSeconds(_ seconds: TimeInterval) -> Int? {
        guard seconds.isFinite, seconds >= 0 else { return nil }
        return Int(exactly: seconds.rounded(.down))
    }

    private static func durationString(_ seconds: TimeInterval) -> String? {
        guard let totalSeconds = wholeSeconds(seconds) else { return nil }
        if totalSeconds < 60 {
            return "\(totalSeconds)s"
        }
        if totalSeconds < 3600 {
            return "\(totalSeconds / 60)m \(totalSeconds % 60)s"
        }
        return "\(totalSeconds / 3600)h \((totalSeconds % 3600) / 60)m"
    }

    private static func clockString(_ seconds: TimeInterval) -> String? {
        guard let totalSeconds = wholeSeconds(seconds) else { return nil }
        func padded(_ value: Int) -> String { value < 10 ? "0\(value)" : "\(value)" }
        let hours = totalSeconds / 3600
        let minutesAndSeconds = "\(padded(totalSeconds / 60 % 60)):\(padded(totalSeconds % 60))"
        return hours > 0 ? "\(hours):\(minutesAndSeconds)" : minutesAndSeconds
    }
}

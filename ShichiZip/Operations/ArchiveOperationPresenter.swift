import AppKit

@MainActor
final class ArchiveOperationPresenter: NSObject, NSWindowDelegate {
    static let deferredPresentationDelay: Duration = .milliseconds(500)

    let session: SZOperationSession
    let model: OperationProgressModel

    private let progressViewController: OperationProgressViewController
    private let windowController: NSWindowController
    private weak var requestedParentWindow: NSWindow?
    private weak var activeSheetParent: NSWindow?
    private let deferredDisplay: Bool
    private var deferredPresentationTask: Task<Void, Never>?
    private var warningContinuation: CheckedContinuation<Void, Never>?
    private var dockProgressToken: UUID?
    private var isSheetVisible = false
    private var isDismissing = false
    private var wasExternallyDismissed = false
    private var isFinished = false

    init(operationTitle: String,
         initialFileName: String?,
         parentWindow: NSWindow?,
         deferredDisplay: Bool)
    {
        session = SZOperationSession()
        model = OperationProgressModel(operationTitle: operationTitle,
                                       initialFileName: initialFileName,
                                       session: session)
        requestedParentWindow = parentWindow
        self.deferredDisplay = deferredDisplay

        progressViewController = OperationProgressViewController(model: model)
        let window = NSWindow(contentViewController: progressViewController)
        if SZSharedUserDefaults.isTesting { window.isRestorable = false }
        window.title = AppBuildInfo.appDisplayName()
        window.styleMask = [.titled, .closable]
        window.isReleasedWhenClosed = false
        window.tabbingMode = .disallowed
        window.isMovableByWindowBackground = true

        let initialSize = progressViewController.preferredWindowContentSize()
        window.setContentSize(initialSize)
        window.minSize = NSSize(width: 480, height: 140)
        window.center()
        windowController = NSWindowController(window: window)

        super.init()

        window.delegate = self
        progressViewController.onLayoutMetricsChanged = { [weak self] in
            guard let self,
                  let window = windowController.window,
                  window.isVisible || window.sheetParent != nil
            else { return }
            updateWindowSizeForContent()
        }
        model.closeAction = { [weak self] in
            self?.acknowledgeWarnings()
        }
        model.onUpdate = { [weak self, refreshView = model.onUpdate] in
            refreshView?()
            guard let self, let dockProgressToken else { return }
            DockProgressController.shared.update(dockProgressToken, fraction: model.progressValue)
        }
        session.snapshotHandler = { [weak self] snapshot in
            MainActor.assumeIsolated {
                self?.receive(snapshot)
            }
        }
        AppOperationSessionFactory.configureHandlers(
            on: session,
            willPresentPrompt: { [weak self] in
                self?.model.beginUserInteractionPrompt()
                self?.showProgressIfNeeded()
            },
            didFinishPrompt: { [weak self] in self?.model.endUserInteractionPrompt() },
        )
    }

    func start() {
        guard !isFinished, !wasExternallyDismissed else { return }
        if deferredDisplay {
            deferredPresentationTask = Task { @MainActor [weak self] in
                do {
                    try await Task.sleep(for: Self.deferredPresentationDelay)
                } catch {
                    return
                }
                self?.showProgressIfNeeded()
            }
        } else {
            showProgressIfNeeded()
        }
        receive(session.snapshot())
    }

    func finishSuccessfully(updateOutcome: SZArchiveUpdateOutcome?) async {
        guard !isFinished else { return }
        finishWork()
        model.complete(updateOutcome: updateOutcome)

        if model.isTerminalWarning, !wasExternallyDismissed {
            await withTaskCancellationHandler {
                await withCheckedContinuation { continuation in
                    warningContinuation = continuation
                    if Task.isCancelled || !showProgressIfNeeded() {
                        acknowledgeWarnings()
                    }
                }
            } onCancel: { [weak self] in
                Task { @MainActor in self?.acknowledgeWarnings() }
            }
        }
        finishTeardown()
    }

    func finishWithFailure() {
        guard !isFinished else { return }
        finishWork()
        finishTeardown()
    }

    func windowShouldClose(_: NSWindow) -> Bool {
        if isDismissing {
            return true
        }
        if model.isTerminalWarning {
            acknowledgeWarnings()
        } else {
            model.requestCancel()
        }
        return false
    }

    func windowWillClose(_: Notification) {
        handleExternalDismissal()
    }

    private func handleExternalDismissal() {
        guard !isDismissing, !isFinished, !wasExternallyDismissed else { return }
        // Cancellation itself posts a snapshot. Disallow presentation before requesting it.
        wasExternallyDismissed = true
        deferredPresentationTask?.cancel()
        deferredPresentationTask = nil
        endDockProgress()
        dismiss()
        if model.isTerminalWarning {
            acknowledgeWarnings()
        } else {
            model.requestCancel()
        }
    }

    private func receive(_ snapshot: SZOperationSnapshot) {
        guard !isFinished, !wasExternallyDismissed, !model.isTerminalWarning else { return }
        model.receive(snapshot)
        if snapshot.isWaitingForUserInteraction
            || snapshot.isCancellationRequested
            || snapshot.totalIssueCount > 0
        {
            showProgressIfNeeded()
        }
    }

    private func updateWindowSizeForContent() {
        guard let window = windowController.window else { return }
        let targetContentSize = progressViewController.preferredWindowContentSize()
        window.minSize = NSSize(width: 480, height: 140)

        let currentContentSize = window.contentRect(forFrameRect: window.frame).size
        guard abs(currentContentSize.width - targetContentSize.width) > 0.5
            || abs(currentContentSize.height - targetContentSize.height) > 0.5
        else {
            return
        }

        if window.sheetParent != nil {
            window.setContentSize(targetContentSize)
            return
        }

        // Anchor the top edge (maxY) so expanding live warnings grows strictly downward.
        let oldFrame = window.frame
        var newFrame = window.frameRect(forContentRect: NSRect(origin: .zero, size: targetContentSize))
        newFrame.origin.x = oldFrame.midX - newFrame.width * 0.5
        newFrame.origin.y = oldFrame.maxY - newFrame.height
        window.setFrame(newFrame, display: window.isVisible, animate: false)
    }

    @discardableResult
    private func showProgressIfNeeded() -> Bool {
        guard !isFinished, !wasExternallyDismissed, let window = windowController.window else { return false }
        if !model.isTerminalWarning { beginDockProgress() }
        if isSheetVisible || window.isVisible { return true }

        deferredPresentationTask?.cancel()
        deferredPresentationTask = nil
        updateWindowSizeForContent()

        if let parent = szSheetParentWindow(requestedParentWindow),
           parent !== window
        {
            activeSheetParent = parent
            isSheetVisible = true
            parent.beginSheet(window) { [weak self] _ in
                guard let self, isSheetVisible else { return }
                isSheetVisible = false
                activeSheetParent = nil
                handleExternalDismissal()
            }
            return window.sheetParent === parent || window.isVisible
        }

        window.center()
        window.makeKeyAndOrderFront(nil)
        return window.isVisible
    }

    private func acknowledgeWarnings() {
        guard let continuation = warningContinuation else { return }
        warningContinuation = nil
        continuation.resume()
    }

    private func dismiss() {
        guard let window = windowController.window else { return }
        isDismissing = true
        if isSheetVisible, let activeSheetParent {
            isSheetVisible = false
            self.activeSheetParent = nil
            activeSheetParent.endSheet(window)
        }
        window.orderOut(nil)
        isDismissing = false
    }

    private func beginDockProgress() {
        guard dockProgressToken == nil else { return }
        let token = DockProgressController.shared.begin()
        dockProgressToken = token
        DockProgressController.shared.update(token, fraction: model.progressValue)
    }

    private func endDockProgress() {
        guard let dockProgressToken else { return }
        self.dockProgressToken = nil
        DockProgressController.shared.end(dockProgressToken)
    }

    private func finishWork() {
        deferredPresentationTask?.cancel()
        deferredPresentationTask = nil
        endDockProgress()
        session.snapshotHandler = nil
        session.passwordRequestHandler = nil
        session.choiceRequestHandler = nil
        session.updateEncryptionRequestHandler = nil
        session.memoryLimitRequestHandler = nil
    }

    private func finishTeardown() {
        guard !isFinished else { return }
        isFinished = true
        acknowledgeWarnings()
        dismiss()
        progressViewController.onLayoutMetricsChanged = nil
        model.onUpdate = nil
        model.closeAction = nil
        requestedParentWindow = nil
        activeSheetParent = nil
    }
}

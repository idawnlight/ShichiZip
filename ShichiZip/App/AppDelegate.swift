import Cocoa
import os
import ShichiZipQuickActionCore

@MainActor
class AppDelegate: NSObject, NSApplicationDelegate, FileManagerDocumentOpenRouting {
    #if DEBUG
        private static let disableSmartQuickExtractRevealEnvironmentKey = "SHICHIZIP_DISABLE_SMART_QUICK_EXTRACT_REVEAL"
        private static let launchOpenUITestArchivePathsEnvironmentKey = "SHICHIZIP_UI_TEST_LAUNCH_OPEN_ARCHIVES"
    #endif

    private static var shouldRevealSmartQuickExtractDestination: Bool {
        #if DEBUG
            if let value = getenv(disableSmartQuickExtractRevealEnvironmentKey) {
                return String(cString: value) != "1"
            }
        #endif

        return true
    }

    private let fileManagerWindowRegistry: FileManagerWindowRegistry
    private let quickActionHandler: AppQuickActionHandler
    private var benchmarkWindowController: BenchmarkWindowController?
    private var deleteTemporaryFilesWindowController: DeleteTemporaryFilesWindowController?
    private var settingsWindowController: SettingsWindowController?
    private var recentArchiveDocumentController: ShichiZipDocumentController?
    private var applicationTerminationTask: Task<Void, Never>?
    private let launchOpenCoordinator = LaunchOpenCoordinator()
    private lazy var lastWindowCloseTerminationDeferrer = LastWindowCloseTerminationDeferrer(
        shouldTerminate: { [weak self] in
            guard let self else { return false }
            return SZSettings.bool(.quitAfterLastWindowClosed)
                && !launchOpenCoordinator.shouldKeepProcessAlive
                && !NSApp.windows.contains(where: \.isVisible)
        },
        terminate: {
            NSApp.terminate(nil)
        },
    )

    override init() {
        SZSettingsMigrations.preparePreferences()
        let fileManagerWindowRegistry = FileManagerWindowRegistry()
        self.fileManagerWindowRegistry = fileManagerWindowRegistry
        quickActionHandler = AppQuickActionHandler(fileManagerWindowRegistry: fileManagerWindowRegistry,
                                                   shouldRevealSmartQuickExtractDestination: {
                                                       AppDelegate.shouldRevealSmartQuickExtractDestination
                                                   })
        super.init()
        AppOperationSessionFactory.install()
    }

    func applicationWillFinishLaunching(_: Notification) {
        let documentController = ShichiZipDocumentController()
        precondition(NSDocumentController.shared === documentController,
                     "ShichiZipDocumentController must be the shared document controller")
        recentArchiveDocumentController = documentController
        if !SZSettings.bool(.rememberRecentArchives) {
            RecentArchiveHistory.clear()
        }
        NSWindow.allowsAutomaticWindowTabbing = false
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if !SZSharedUserDefaults.isTesting {
            ShichiZipQuickActionTransport.cleanupStalePayloads()
        }
        if #available(macOS 26.0, *) {
            lastWindowCloseTerminationDeferrer.startObservingClosingWindows()
        }
        MainMenu.setup()
        #if DEBUG
            // A hosted unit test has no interactive first window. UI tests opt in below.
            if SZSharedUserDefaults.isTesting, FileManagerTemporaryDirectorySupport.testDirectory == nil,
               getenv(Self.launchOpenUITestArchivePathsEnvironmentKey) == nil { return }
        #endif
        var isDefaultLaunch = notification.userInfo?[NSApplication.launchIsDefaultUserInfoKey] as? Bool ?? true
        SZLog.info("AppDelegate", "didFinishLaunching isDefaultLaunch=\(isDefaultLaunch)")
        #if DEBUG
            if getenv("SHICHIZIP_FORCE_DEFAULT_LAUNCH") != nil {
                isDefaultLaunch = true
                SZLog.info("AppDelegate", "Forcing isDefaultLaunch=true due to environment variable")
            }
        #endif
        if !isDefaultLaunch {
            launchOpenCoordinator.noteLaunchExpectsExternalOpen()
        }
        #if DEBUG
            if presentLaunchOpenUITestArchivesIfRequested() {
                return
            }
        #endif
        // Only show file manager if no documents are being opened
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let suppress = launchOpenCoordinator.shouldSuppressInitialFileManager
            let docsEmpty = NSDocumentController.shared.documents.isEmpty
            let noWindows = NSApp.windows.filter(\.isVisible).isEmpty
            if !suppress, docsEmpty, noWindows {
                showFileManager(nil)
            } else {
                SZLog.info("AppDelegate", "skipped file manager: suppress=\(suppress) docsEmpty=\(docsEmpty) noWindows=\(noWindows)")
            }
        }
    }

    func applicationWillTerminate(_: Notification) {
        if #available(macOS 26.0, *) {
            lastWindowCloseTerminationDeferrer.stop()
        }
    }

    func applicationShouldOpenUntitledFile(_: NSApplication) -> Bool {
        false
    }

    func applicationShouldTerminate(_ application: NSApplication) -> NSApplication.TerminateReply {
        guard applicationTerminationTask == nil else {
            return .terminateLater
        }

        applicationTerminationTask = Task { @MainActor [weak self] in
            guard let self else {
                application.reply(toApplicationShouldTerminate: false)
                return
            }

            let shouldTerminate = await fileManagerWindowRegistry.prepareForApplicationTermination()
            applicationTerminationTask = nil
            application.reply(toApplicationShouldTerminate: shouldTerminate)
        }
        return .terminateLater
    }

    func applicationShouldTerminateAfterLastWindowClosed(_: NSApplication) -> Bool {
        guard SZSettings.bool(.quitAfterLastWindowClosed), !launchOpenCoordinator.shouldKeepProcessAlive else { return false }
        if #available(macOS 26.0, *),
           lastWindowCloseTerminationDeferrer.deferTerminationUntilCloseAnimationFinishes()
        {
            return false
        }
        return true
    }

    func applicationShouldHandleReopen(_: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            showFileManager(nil)
        }
        return true
    }

    func application(_: NSApplication, open urls: [URL]) {
        let senderAuditToken = urls.count == 1 ? NSAppleEventManager.shared().currentAppleEvent?
            .attributeDescriptor(forKeyword: AEKeyword(keySenderAuditTokenAttr))?.data : nil
        launchOpenCoordinator.noteLaunchOpenDelivered()

        var archiveURLs: [URL] = []

        for url in urls {
            if url.isFileURL {
                archiveURLs.append(url)
            } else if ShichiZipQuickActionTransport.canHandle(url) {
                quickActionHandler.handleLaunchURL(url, senderAuditToken: senderAuditToken)
            }
        }

        guard !archiveURLs.isEmpty else { return }

        presentLaunchOpenHUD(for: archiveURLs)
    }

    private func presentLaunchOpenHUD(for urls: [URL]) {
        LaunchOpenHUDController.present(urls: urls,
                                        holdAlive: { [weak self] in
                                            self?.beginExternalArchiveOpen()
                                        },
                                        release: { [weak self] in
                                            self?.endExternalArchiveOpen()
                                        },
                                        proceed: { [weak self] in
                                            guard let self else { return }
                                            await openArchiveURLs(urls,
                                                                  preferReusableWindow: false)
                                        })
    }

    #if DEBUG
        private func presentLaunchOpenUITestArchivesIfRequested() -> Bool {
            guard let rawPaths = getenv(Self.launchOpenUITestArchivePathsEnvironmentKey) else {
                return false
            }

            let urls = String(cString: rawPaths)
                .split(separator: "\n")
                .map { URL(fileURLWithPath: String($0)) }
                .filter { FileManager.default.fileExists(atPath: $0.path) }
            guard !urls.isEmpty else { return false }

            launchOpenCoordinator.suppressInitialFileManager()
            presentLaunchOpenHUD(for: urls)
            return true
        }
    #endif

    func applicationSupportsSecureRestorableState(_: NSApplication) -> Bool {
        true
    }

    // MARK: - Menu Actions

    @IBAction func showFileManager(_ sender: Any?) {
        fileManagerWindowRegistry.showFileManager(sender)
    }

    @IBAction func openArchives(_: Any?) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.prompt = SZL10n.string("menu.open")
        panel.message = SZL10n.string("app.panel.chooseArchives", AppBuildInfo.appDisplayName())

        panel.begin { [weak self] response in
            guard response == .OK else { return }
            Task { @MainActor [weak self] in
                guard let self else { return }
                await openArchiveURLs(panel.urls,
                                      preferReusableWindow: true)
            }
        }
    }

    @IBAction func openRecentArchive(_ sender: Any?) {
        guard let menuItem = sender as? NSMenuItem,
              let url = menuItem.representedObject as? URL,
              url.isFileURL
        else {
            SZLog.error("AppDelegate", "Open Recent received an invalid menu item")
            NSSound.beep()
            return
        }

        Task { @MainActor [weak self] in
            await self?.openArchiveURLs([url],
                                        preferReusableWindow: true)
        }
    }

    @IBAction func clearRecentArchives(_ sender: Any?) {
        RecentArchiveHistory.clear(sender)
    }

    /// Open an archive file in the file manager (navigate into it inline)
    func openArchiveInFileManager(_ url: URL) async {
        await fileManagerWindowRegistry.openArchiveInFileManager(url)
    }

    /// Open an archive in a NEW file manager window (for "Open With" from Finder)
    func openArchiveInNewFileManager(_ url: URL) async {
        await fileManagerWindowRegistry.openArchiveInNewFileManager(url)
    }

    @discardableResult
    func openFileSystemItemInNewFileManager(_ url: URL) async -> Bool {
        await fileManagerWindowRegistry.openFileSystemItemInNewFileManager(url)
    }

    func beginExternalArchiveOpen() {
        launchOpenCoordinator.beginExternalOpen()
    }

    func endExternalArchiveOpen() {
        launchOpenCoordinator.endExternalOpen()
    }

    private func openArchiveURLs(_ urls: [URL], preferReusableWindow: Bool) async {
        guard !urls.isEmpty else { return }

        if preferReusableWindow {
            await openArchiveInFileManager(urls[0])
            for url in urls.dropFirst() {
                await openArchiveInNewFileManager(url)
            }
            return
        }

        for url in urls {
            await openArchiveInNewFileManager(url)
        }
    }

    @IBAction func newArchive(_: Any?) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = SZL10n.string("toolbar.add")
        panel.message = SZL10n.string("app.panel.selectFilesToCompress")

        guard panel.runModal() == .OK else { return }

        let sourceURLs = panel.urls.map(\.standardizedFileURL)
        guard !sourceURLs.isEmpty else { return }

        let parentWindow = NSApp.keyWindow ?? NSApp.mainWindow
        Task { @MainActor in
            let dialog = CompressDialogController(sourceURLs: sourceURLs)
            guard let result = await dialog.runModal(for: parentWindow) else { return }

            do {
                _ = try await ArchiveOperationRunner.run(operationTitle: SZL10n.string("progress.compressing"),
                                                         parentWindow: parentWindow)
                { session in
                    try SZArchive.create(atPath: result.archiveURL.path,
                                         fromPaths: sourceURLs.map(\.path),
                                         settings: result.settings,
                                         session: session)
                }
                NSWorkspace.shared.selectFile(result.archiveURL.path, inFileViewerRootedAtPath: "")
            } catch {
                szPresentError(error, for: parentWindow)
            }
        }
    }

    @IBAction func showBenchmark(_: Any?) {
        if benchmarkWindowController == nil {
            benchmarkWindowController = BenchmarkWindowController()
        }
        benchmarkWindowController?.showWindow(self)
    }

    @IBAction func showDeleteTemporaryFiles(_: Any?) {
        if deleteTemporaryFilesWindowController == nil {
            deleteTemporaryFilesWindowController = DeleteTemporaryFilesWindowController()
        }
        deleteTemporaryFilesWindowController?.showWindow(self)
    }

    @IBAction func showPreferences(_: Any?) {
        if settingsWindowController == nil {
            let controller = SettingsWindowController()
            controller.onWindowWillClose = { [weak self, weak controller] in
                guard self?.settingsWindowController === controller else { return }
                self?.settingsWindowController = nil
            }
            settingsWindowController = controller
        }
        settingsWindowController?.showWindow(self)
    }

    @IBAction func showAbout(_: Any?) {
        let metadata = AppBuildInfo.aboutMetadata()
        let details = AppBuildInfo.bundled7ZipLicense() ?? AppBuildInfo.missingLicenseMessage()
        let parentWindow = NSApp.keyWindow ?? NSApp.mainWindow
        let appIcon = NSApp.applicationIconImage.copy() as? NSImage
        appIcon?.size = NSSize(width: 44, height: 44)

        let controller = szMakeAboutDialogController(metadata: metadata,
                                                     licenseText: details,
                                                     detailsHeight: 280,
                                                     customIcon: appIcon)
        controller.szBeginSheetOrOrderFront(for: parentWindow)
    }
}

import AppKit
import XCTest
#if SHICHIZIP_ZS_VARIANT
    @testable import ShichiZip_ZS
#else
    @testable import ShichiZip
#endif

@MainActor
final class LastWindowCloseTerminationDeferrerTests: XCTestCase {
    private static let animationFinishedNotification =
        Notification.Name("NSWindowDidOrderOffScreenAndFinishAnimatingNotification")

    func testDeliveryAndConcurrentExternalOpensHoldTerminationUntilTheLastCompletion() {
        let coordinator = LaunchOpenCoordinator()
        XCTAssertFalse(coordinator.shouldSuppressInitialFileManager)
        XCTAssertFalse(coordinator.shouldKeepProcessAlive)
        coordinator.noteLaunchExpectsExternalOpen()
        XCTAssertTrue(coordinator.shouldSuppressInitialFileManager)
        XCTAssertTrue(coordinator.shouldKeepProcessAlive)
        coordinator.beginExternalOpen()
        coordinator.noteLaunchOpenDelivered()
        coordinator.beginExternalOpen()
        coordinator.endExternalOpen()
        XCTAssertTrue(coordinator.shouldKeepProcessAlive)
        coordinator.endExternalOpen()
        XCTAssertFalse(coordinator.shouldKeepProcessAlive)
        XCTAssertTrue(coordinator.shouldSuppressInitialFileManager)

        let deliveredFirst = LaunchOpenCoordinator()
        deliveredFirst.noteLaunchOpenDelivered()
        deliveredFirst.noteLaunchExpectsExternalOpen()
        XCTAssertTrue(deliveredFirst.shouldSuppressInitialFileManager)
        XCTAssertFalse(deliveredFirst.shouldKeepProcessAlive)
    }

    func testHoldingBrowseAtLaunchReleasesTheOpenRequestAndDoesNotRetainTheHUD() async {
        let browsed = expectation(description: "Open the archive instead of extracting")
        let released = expectation(description: "Release the launch hold")
        weak var retainedHUD: LaunchOpenHUDController?
        autoreleasepool {
            let hud = LaunchOpenHUDController(urls: [URL(filePath: "/tmp/input.zip")], seconds: 60, browseModifier: .option)
            retainedHUD = hud
            hud.show(proceed: { browsed.fulfill() }, release: { released.fulfill() }, currentModifiers: { .option })
        }
        await fulfillment(of: [browsed, released], timeout: 2, enforceOrder: true)
        XCTAssertNil(retainedHUD, "A finished HUD must not be retained by a repeating countdown timer")
    }

    func testInvisibleCloseNotificationDoesNotDeferTermination() {
        let notificationCenter = NotificationCenter()
        var didTerminate = false
        let deferrer = LastWindowCloseTerminationDeferrer(notificationCenter: notificationCenter,
                                                          shouldTerminate: { true },
                                                          terminate: { didTerminate = true })
        deferrer.startObservingClosingWindows()

        let window = VisibilityTestWindow(isVisible: false)
        notificationCenter.post(name: NSWindow.willCloseNotification, object: window)

        XCTAssertFalse(deferrer.deferTerminationUntilCloseAnimationFinishes())
        XCTAssertFalse(didTerminate)
    }

    func testInvisibleCloseNotificationClearsStaleVisibleCandidate() {
        let notificationCenter = NotificationCenter()
        let deferrer = LastWindowCloseTerminationDeferrer(notificationCenter: notificationCenter,
                                                          shouldTerminate: { true },
                                                          terminate: {})
        deferrer.startObservingClosingWindows()

        let visibleWindow = VisibilityTestWindow(isVisible: true)
        let invisibleWindow = VisibilityTestWindow(isVisible: false)
        notificationCenter.post(name: NSWindow.willCloseNotification, object: visibleWindow)
        notificationCenter.post(name: NSWindow.willCloseNotification, object: invisibleWindow)

        XCTAssertFalse(deferrer.deferTerminationUntilCloseAnimationFinishes())
    }

    func testMissingAnimationNotificationFallsBackToTermination() async {
        let notificationCenter = NotificationCenter()
        let terminated = expectation(description: "termination after animation timeout")
        let deferrer = LastWindowCloseTerminationDeferrer(notificationCenter: notificationCenter,
                                                          shouldTerminate: { true },
                                                          terminate: { terminated.fulfill() })
        defer { deferrer.stop() }
        deferrer.startObservingClosingWindows()
        let window = VisibilityTestWindow(isVisible: true)
        notificationCenter.post(name: NSWindow.willCloseNotification, object: window)
        XCTAssertTrue(deferrer.deferTerminationUntilCloseAnimationFinishes())
        await fulfillment(of: [terminated], timeout: 2)
    }

    func testVisibleCloseDefersUntilAnimationFinishedNotification() {
        let notificationCenter = NotificationCenter()
        var didTerminate = false
        let deferrer = LastWindowCloseTerminationDeferrer(notificationCenter: notificationCenter,
                                                          shouldTerminate: { true },
                                                          terminate: { didTerminate = true })
        deferrer.startObservingClosingWindows()

        let window = VisibilityTestWindow(isVisible: true)
        notificationCenter.post(name: NSWindow.willCloseNotification, object: window)

        XCTAssertTrue(deferrer.deferTerminationUntilCloseAnimationFinishes())
        XCTAssertFalse(didTerminate)

        notificationCenter.post(name: Self.animationFinishedNotification, object: window)

        XCTAssertTrue(didTerminate)
    }
}

private final class VisibilityTestWindow: NSWindow {
    private let forcedIsVisible: Bool

    init(isVisible: Bool) {
        forcedIsVisible = isVisible
        super.init(contentRect: NSRect(x: 0, y: 0, width: 100, height: 100),
                   styleMask: [.titled],
                   backing: .buffered,
                   defer: false)
    }

    override var isVisible: Bool {
        forcedIsVisible
    }
}

/// Primary coordination hub for zone management, window placement, and system integration
import Foundation
import AppKit
import ApplicationServices

class AppController: NSObject,
    ZoneIndicatorManagerDelegate, ZoneResizeHandleManagerDelegate,
    FloatingZoneIndicatorManagerDelegate, AddZoneIndicatorManagerDelegate,
    TargetedZoneManagerDelegate, WindowPlacementManagerDelegate, DragDropCoordinatorDelegate,
    HotkeyServiceDelegate, SystemEventMonitorDelegate, DisplayReconfigurationMonitorDelegate,
    MouseGestureInterceptorDelegate, MenuBarManagerDelegate, FloatingZoneCoordinatorHost,
    DisplacedWindowCoordinatorHost, DeferredMinimizationCoordinatorHost,
    FullScreenTrackerDelegate, ExternalZoneDropInterceptorHost
{
    internal let dockPatchController = DockPatchController()
    /// Which windows may be lowered for "Keep floating zone windows always on top" (see AppController+TilingLayer).
    internal var tilingLayerLedger = TilingLayerLedger()
    /// While set, indicator refreshes leave the tiling layer alone (a WinShot restore in progress).
    internal var isTilingLayerDeferred = false
    enum SuppressedEvent: String {
        case miniaturized
        case deminiaturized
    }
    struct FocusedWindowCheckRetryState {
        let pid: pid_t
        var attempt: Int
        var workItem: DispatchWorkItem?
    }
    struct UnmanagedWindowEdgeDragState {
        let elementKey: AccessibilityElementKey
        let pid: pid_t
        var cgWindowId: Int?
        let originFrame: CGRect
        var latestFrame: CGRect
        var isActive: Bool
        var parkedCapturedWindowId: Int?
        var hoveredAddZonePill: AddZonePillKey?
        var hoveredFloatingScreenId: CGDirectDisplayID?
    }
    static let shared = AppController()

    internal let windowController: WindowController
    internal var configuration: Configuration
    internal let validationRetryManager = ValidationRetryManager()
    internal let targetedZoneManager = TargetedZoneManager()
    internal let windowPlacementManager = WindowPlacementManager()
    internal let browserLaunchController = BrowserLaunchController()
    internal let dragDropCoordinator = DragDropCoordinator()
    internal let screenContextStore: ScreenContextStore
    internal let hotkeyService = HotkeyService()
    /// The armed hold follow-up of the most recent paired-shortcut press, if its chord may still
    /// be held (see `AppController+ShortcutHold.swift`).
    internal var pendingShortcutHoldFollowUp: PendingShortcutHoldFollowUp?
    internal let cmdTabKeyInterceptor = CmdTabKeyInterceptor()
    internal let zoneNavigationInterceptor = ZoneNavigationInterceptor()
    internal let zoneNavigationDotOverlay = ZoneNavigationDotOverlay()
    /// Live state for an in-progress Control-Command zone-navigation gesture, or nil when idle.
    internal var zoneNavigationState: ZoneNavigationState?
    /// True while the zone-navigation gesture itself is mutating zone topology (its Add/Remove
    /// Zone keys), so the canonical topology cancel leaves the gesture alive for its rebuild.
    internal var zoneNavigationDrivenTopologyChange = false
    internal let systemEventMonitor = SystemEventMonitor()
    internal let dockHidingApplicationMonitor = DockHidingApplicationMonitor()
    internal let displayMonitor = DisplayReconfigurationMonitor()
    internal let mouseGestureInterceptor = MouseGestureInterceptor()
    internal let notificationCenterMonitor = NotificationCenterMonitor()
    internal let notificationGestureInterceptor = NotificationGestureInterceptor()
    internal lazy var notificationDragController = makeNotificationDragController()
    internal lazy var externalZoneDropInterceptor = ExternalZoneDropInterceptor(host: self)
    // Cached primary-display identity/bounds. Refreshed on every screen-topology change from the
    // screen-context store (the single source of truth) via refreshCachedPrimaryScreenBounds().
    internal var primaryScreenId: CGDirectDisplayID  // stable CGDirectDisplayID
    internal var primaryScreenBounds: CGRect
    internal let zoneMargin: CGFloat = 8
    internal let edgeAlignmentTolerance: CGFloat = 0.5
    internal var isSyncingWindows = false
    internal var pendingSync = false
    internal var pendingSyncRecentlyPlacedInFloatingZone: Int?
    internal var pendingSyncExplicitlyVacatedZones: Set<ZoneKey> = []
    /// Only a previously occupied zone can become newly empty and take a floating window.
    internal var lastSyncOccupiedZoneKeys: Set<ZoneKey> = []
    /// PIDs already queued for next-runloop validation after a prune decision was deferred.
    internal var pendingPrunePidValidationRequests: Set<pid_t> = []
    /// Window IDs whose geometry reapply should be skipped for an immediate full sync pass.
    internal var pendingSyncSkipGeometryWindowIds: Set<Int> = []
    /// Next-runloop cleanup for unconsumed sync geometry-skip marks.
    internal var pendingSyncSkipGeometryCleanupWorkItem: DispatchWorkItem?
    /// Coalesces scheduled placeholder pass-through refreshes onto the next runloop turn.
    internal var placeholderPassThroughRefreshScheduled = false
    /// True while any placeholder currently has pass-through holes; gates the global
    /// mouse-up re-check so it costs nothing in the common hole-free state.
    internal var placeholderPassThroughHasHoles = false
    /// Global mouse-up monitor (all buttons) that re-checks pass-through regions after
    /// clicks land in other apps (such clicks can raise windows or hit stale regions
    /// without producing any focus or sync event).
    internal var placeholderPassThroughMouseUpMonitor: Any?
    /// Watches the Desktop folder and volume mounts so pass-through holes track desktop
    /// icon changes that produce no click or focus event.
    internal let desktopChangeWatchService = DesktopChangeWatchService()
    /// Last successfully read desktop icon frames; also the fallback while Finder's
    /// hierarchy is transiently unreadable (see `currentDesktopIconFrames`).
    internal var lastKnownDesktopIconFrames: [CGRect] = []
    /// When the icon frames were last read successfully; nil forces the next pass-through
    /// refresh to re-read. Cleared whenever icons may have changed: desktop-change
    /// notifications (Desktop file events including Finder's icon-position writes, volume
    /// mounts, Finder relaunch) and display changes.
    internal var lastDesktopIconFramesReadTime: Date?
    /// The screen being resized during a zone resize drag, or nil if no drag is active.
    /// Used to temporarily suppress ActiveFit and AX frame retries during the gesture.
    internal var zoneResizeDragScreenId: CGDirectDisplayID?
    internal var zoneResizeDragInProgress: Bool { zoneResizeDragScreenId != nil }
    /// The window a zone-resize drag returned from reveal to rest mode on its display; the drag end
    /// re-evaluates it with the final zone geometry.
    internal var zoneResizeDragRevealedWindowId: Int?
    /// Per-window target frames from the previous live-resize tick.
    /// Used to detect which frame components changed so we can skip unchanged AX writes.
    /// Cleared when the drag ends.
    internal var liveResizePreviousFrames: [Int: CGRect] = [:]
    internal var lastActiveApplicationPid: pid_t?
    /// False while `init` seeds windows and sets the initial target; true once startup completes.
    /// Gates the target-change border flash so launching the app doesn't flash while zones are seeded.
    internal var hasCompletedInitialStartup = false
    /// When true, target changes do not flash the zone border. Scoped via `withTargetChangeFlashSuppressed`
    /// around operations (e.g. creating a zone) whose retarget should not draw a flash.
    internal var suppressTargetChangeFlash = false
    /// When true, an emptied tiling zone does not auto-show the Launcher. Scoped via
    /// `withLauncherAutoShowSuppressed` around operations that fill the zone right away.
    internal var suppressLauncherAutoShow = false
    internal let capturePipeline: WindowCapturePipeline
    internal let placeholderManager: PlaceholderManager
    internal let placeholderCoordinator: PlaceholderCoordinator
    internal let occupiedZoneTargetOverlay = OccupiedZoneTargetOverlay()
    internal let indicatorManager = ZoneIndicatorManager()
    internal let floatingIndicatorManager = FloatingZoneIndicatorManager()
    internal let addZoneIndicatorManager = AddZoneIndicatorManager()
    internal let resizeHandleManager = ZoneResizeHandleManager()
    /// Screens whose resize bars are temporarily pinned visible after placeholder activation.
    internal var pinnedResizeBarScreenIds: Set<CGDirectDisplayID> = []
    internal var pinnedResizeBarClickMonitor: ClickOutsideMonitor?
    internal let placeholderExternalDragOverlayManager = DragOverlayManager()
    internal var placeholderExternalDragOverlayKey: ZoneKey?
    internal var placeholderExternalDragOverlayTeardownWorkItem: DispatchWorkItem?
    /// True once AppKit has confirmed a real external drag entered a placeholder during the current mouse gesture.
    /// This avoids treating stale `.drag` pasteboard contents as a live drag.
    internal var hasObservedRealPlaceholderExternalDragThisGesture = false
    /// Captured bundle identifier for the app that started the current external drag gesture.
    internal var externalDragSourceBundleIdentifier: String?
    /// When an edge pill (add-zone or floating) last received an external drop through AppKit.
    /// The monitor-side drop rescue checks this so the same gesture is never handled twice.
    internal var lastEdgePillExternalDropAt: Date?
    internal lazy var displacedWindowCoordinator = DisplacedWindowCoordinator(host: self)
    internal lazy var deferredMinimizationCoordinator = DeferredMinimizationCoordinator(host: self)
    internal let minimizeLoopGuard = MinimizeLoopGuard()
    internal let recentUserMinimizeTracker = RecentUserMinimizeTracker()
    internal lazy var floatingZoneCoordinator = FloatingZoneCoordinator(
        host: self,
        displacedWindowCoordinator: displacedWindowCoordinator
    )
    internal lazy var floatingDragHandler = FloatingDragHandler(host: self)
    internal let floatingDragOverlayManager = DragOverlayManager()
    /// Tracks screens where the single-zone placeholder has been temporarily hidden (UnderCovers mode).
    internal var underCoversScreens: Set<CGDirectDisplayID> = []
    /// Screen ID where an unmanaged window (or a managed window's sheet) currently has focus, or nil
    /// if the active window is managed. Used to hide zone resize bars on that screen.
    internal var unmanagedFocusedWindowScreenId: CGDirectDisplayID?
    /// Retry state for the focused-window check while its result is unresolved.
    /// A focus is only treated as unmanaged once confirmed; transient AX failures retry first.
    internal var focusedWindowCheckRetryState: FocusedWindowCheckRetryState?
    internal let focusedWindowCheckRetryDelays: [TimeInterval] = [0.2, 0.4, 0.8, 1.6, 3.2]
    /// The application Zonogy last heard was activated, and when (system uptime). The implicit
    /// floating target's follows of that application's windows count from its activation (see
    /// `runFocusedWindowCheck()`).
    internal var lastApplicationActivation: (pid: pid_t, time: TimeInterval)?
    /// The window ID of the currently frontmost managed window, or nil if no managed window is focused.
    /// Updated by windowFocusChanged; used by CmdTab to determine initial selection without an AX call.
    /// All mutations must go through `setCurrentFrontmostManagedWindowId(_:reason:)` so transitions
    /// are logged — resize-bar visibility depends on this value.
    internal private(set) var currentFrontmostManagedWindowId: Int?

    /// Updates `currentFrontmostManagedWindowId` and logs each transition with a short reason, so
    /// we can explain why the resize-handle avoidance frame changed (or was missing) when
    /// diagnosing bar-overlap bugs.
    internal func setCurrentFrontmostManagedWindowId(_ newValue: Int?, reason: String) {
        let oldValue = currentFrontmostManagedWindowId
        guard oldValue != newValue else { return }
        currentFrontmostManagedWindowId = newValue
        let oldDescription = oldValue.map { "window \($0)" } ?? "none"
        let newDescription = newValue.map { "window \($0)" } ?? "none"
        Logger.debug("Frontmost managed window: \(oldDescription) -> \(newDescription) (reason: \(reason))")
    }
    /// Last logged fingerprint per screen for `refreshResizeHandles`. Refreshes that produce the
    /// same inputs and per-separator outcomes are suppressed to keep the log readable during
    /// sync/focus bursts.
    internal var lastLoggedResizeHandleFingerprint: [CGDirectDisplayID: String] = [:]
    internal var tiledToFloatingDragContexts: [Int: TiledToFloatingDragContext] = [:]
    /// The window grabbed with the gesture modifiers held and being dragged, if any.
    internal var windowGrab: WindowGrabDrag?
    internal var unmanagedWindowEdgeDragState: UnmanagedWindowEdgeDragState?
    internal var unmanagedWindowEdgeDragLocalMouseUpMonitor: Any?
    internal var unmanagedWindowEdgeDragGlobalMouseUpMonitor: Any?
    internal var unmanagedWindowEdgeDragSuppressedManagedWindowIds: Set<Int> = []
    internal var unmanagedWindowEdgeIndicatorMousePassthroughEnabled = false
    internal let addIndicatorTracker = EdgeIndicatorTracker<AddZonePillKey>()
    internal let floatingIndicatorTracker = EdgeIndicatorTracker<CGDirectDisplayID>()
    internal let menuBarManager = MenuBarManager()
    internal let softwareUpdater = SoftwareUpdater()
    internal let launcherInstallWatchService = LauncherInstallWatchService()
    internal let winShotManager = WinShotManager()
    internal let winShotAutoSaveScheduler = WinShotAutoSaveScheduler()
    /// Set while a re-check requested by `scheduleWinShotAutoSaveEvaluation()` waits for the next turn.
    internal var isWinShotAutoSaveEvaluationScheduled = false
    internal lazy var winShotChooserController: WinShotChooserController = {
        let controller = WinShotChooserController()
        controller.delegate = self
        controller.onActiveChanged = { [weak self] in self?.syncEventTapGates() }
        return controller
    }()
    /// Highlights the display a dragged WinShot thumbnail would open its arrangement on.
    internal let winShotDragOverlayManager = DragOverlayManager()
    internal lazy var launcherController: LauncherController = {
        let controller = LauncherController()
        controller.delegate = self
        return controller
    }()
    internal lazy var cmdTabController: CmdTabController = {
        let controller = CmdTabController()
        controller.delegate = self
        controller.onActiveChanged = { [weak self] in self?.syncEventTapGates() }
        return controller
    }()
    internal var fullScreenTracker: FullScreenTracker!
    internal var fullScreenDebugOverlay: FullScreenDebugOverlayController?
    internal var notificationDebugOverlay: NotificationDebugOverlayController?
    internal var fullScreenElementCache: [AccessibilityElementKey: FullScreenElementInfo] = [:]
    internal var fullScreenCheckWorkItemsByWindowId: [Int: DispatchWorkItem] = [:]
    internal var fullScreenCheckWorkItemsByElement: [AccessibilityElementKey: DispatchWorkItem] = [:]
    internal var pendingFullScreenSpaceChangeWorkItem: DispatchWorkItem?
    internal var pendingFullScreenRestores: Set<CGDirectDisplayID> = []
    /// True when the Launcher should auto-show for empty zones: tiling zones as they empty or are
    /// added, and the floating zone when a zone-navigation commit targets it empty.
    internal var autoShowLauncherForEmptyZonesEnabled: Bool
    /// True when manually resized tiled windows should restore their remembered size on re-activation.
    internal var stickyResizeEnabled: Bool
    /// True when DockMenus should use the active window's zone for placement-oriented actions.
    internal var dockMenusTargetsZoneWithActiveWindowEnabled: Bool
    /// Which CmdTab shortcuts temporarily retarget to the active window's zone before opening.
    internal var cmdTabActiveWindowTargetingMode: CmdTabActiveWindowTargetingMode
    /// True when the Launcher keyboard shortcut should retarget to the active window's zone before opening.
    internal var launcherShortcutTargetsZoneWithActiveWindowEnabled: Bool
    internal var dockMenusCoordinator: DockMenusCoordinator?
    internal var pendingScreenChangeWorkItem: DispatchWorkItem?
    /// The resize-bar refresh that follows a change to one of Zonogy's own content windows.
    private var pendingOwnContentWindowRefreshWorkItem: DispatchWorkItem?
    internal var pendingScreenChangeReason: String?
    /// True when the pending screen-topology refresh includes a wake trigger.
    internal var pendingScreenChangeIncludesWake: Bool = false
    internal var pendingScreenChangeDisplayIds: Set<CGDirectDisplayID> = []
    /// Pending recapture work items that should be cancelled when screens go to sleep.
    internal var pendingRecaptureWorkItems: [String: DispatchWorkItem] = [:]
    /// How soon a postponed recapture pass (mouse button held, display change pending) tries again.
    internal let recapturePostponeRetryInterval: TimeInterval = 0.5
    /// Applications whose hide sleep/wake protection ignored, or whose minimize checks it cut short;
    /// handled after wake if still hidden.
    internal var applicationsHiddenDuringProtection: Set<pid_t> = []
    /// Applications whose quit sleep/wake protection ignored; handled after wake.
    internal var applicationsTerminatedDuringProtection: [TerminatedApplication] = []
    /// Set at wake: the first recapture pass then handles the frontmost application as activated.
    internal var wakeActivationCatchUpPending = false
    internal let screenChangeDebounceInterval: TimeInterval = 0.25
    internal let fullScreenCheckDebounceInterval: TimeInterval = 0.25
    internal let fullScreenSpaceChangeDebounceInterval: TimeInterval = 0.25
    internal let manualMoveSuppressionDuration: TimeInterval = 1.5
    internal var manualMoveSuppressionDeadline: Date?
    /// Windows that were manually resized while tiled and should snap back to their zone frame on focus loss or the next layout sync.
    internal var manualResizeDetachedWindowIds: Set<Int> = []
    /// Remembered manual tiled-window sizes used by Sticky Resize when the window becomes active again.
    internal var rememberedManualResizeSizesByWindowId: [Int: CGSize] = [:]
    /// Debounce state for per-app self-resize snap-to-zone exceptions.
    internal var selfResizeSnapDebouncer = WindowFrameDebouncer(minimumInterval: 0.25)

    // MARK: - Sleep/Wake State
    /// Timer used to poll for wake readiness (display awake + session unlocked).
    internal var wakeReadinessTimer: DispatchSourceTimer?
    /// Timestamp captured when wake readiness polling starts.
    internal var wakeReadinessPollingStartedAt: Date?
    /// Number of wake readiness polling attempts in the current cycle.
    internal var wakeReadinessPollingAttemptCount: Int = 0
    /// Timer used to poll for AX window readiness during sleep/wake restoration.
    internal var wakeAXWindowPollingTimer: DispatchSourceTimer?
    /// True from physical screen sleep or loginwindow activation until completion of the wake
    /// pipeline. When true, external events are ignored because AX is temporarily unreliable.
    internal var sleepWakeProtectionActive: Bool = false {
        didSet { syncEventTapGates() }
    }
    /// Events ignored so far in the current sleep/wake protection episode. Only the first is logged
    /// individually; the total is logged when protection ends.
    internal var sleepWakeIgnoredEventCount = 0
    /// Tracks the login-screen portion of sleep/wake protection so the first regular-app
    /// activation can start recovery even when macOS emitted no physical screen-wake event.
    internal var loginWindowIsActive: Bool = false
    /// Ensures we only re-key the Launcher once while waiting for wake readiness.
    internal var wakeLauncherFocusRequested: Bool = false

    // MARK: - ActiveFit State (reveal mode vs rest mode)
    /// Tolerance in pixels for determining if a window overflows in rest mode and needs reveal mode.
    internal let activeFitOverflowTolerance: CGFloat = 1.0
    /// Windows currently in reveal mode (shifted to fit on screen), keyed by window id. Displays are
    /// independent: at most one window per display is revealed.
    internal var activeFitStates: [Int: ActiveFitState] = [:]
    /// Windows temporarily excluded from reveal mode evaluation (e.g., during drag or restore flows).
    internal var activeFitSuppressedWindowIds: Set<Int> = []
    /// Windows for which we've already logged zone-resize suppression (prevents log spam).
    internal var activeFitZoneResizeLoggedWindowIds: Set<Int> = []
    internal var floatingZoneProtectionDeadlines: [Int: Date] = [:]
    internal let floatingZoneProtectionDuration: TimeInterval = 0.5
    /// Work items scheduled to reactivate floating zone windows when protection expires.
    internal var floatingZoneProtectionExpirationWorkItems: [Int: DispatchWorkItem] = [:]
    /// Suppresses notification-driven recency recording and parked-window rescue during
    /// floating zone placement, WinShot restore, and native full-screen Space restoration.
    internal var activityRecordingSuppressedUntil: Date?
    /// Minimum time a window must remain focused before it is recorded for CmdTab/Launcher recency ordering.
    internal let windowActivityRecordingStabilityDelay: TimeInterval = 0.25
    /// Pending delayed activity recording work item for the currently focused window.
    internal var pendingWindowActivityRecordWorkItem: DispatchWorkItem?
    /// Monotonic token used to invalidate previously scheduled recordings.
    internal var pendingWindowActivityRecordToken: Int = 0
    /// Bundle identifiers of applications launched for the Launcher, DockMenus, or a new-window
    /// request whose first window Zonogy has not captured yet (see `AppController+AppLaunch.swift`).
    internal var launchesAwaitingFirstWindow: Set<String> = []
    /// Active Launcher shortcut-targeting session, used to toggle between the session's
    /// original target and the currently active window's destination while Launcher is open.
    internal var launcherRetargetSession: TemporaryRetargetSession?
    /// Set (via `performTargetChangeKeepingLauncherVisible`) by target-changing keyboard shortcuts —
    /// zone navigation's empty-zone commit and "Toggle Target Zone w/ Focused Window" — so the
    /// retarget keeps an already-visible Launcher anchored to the new target, even when that target is
    /// an occupied tiling zone, rather than dismissing it. Restored after the retarget is processed.
    internal var keepLauncherVisibleAcrossTargetNavigation: Bool = false
    /// True only while a tentative in-chooser retarget (the "Toggle Target Zone w/ Focused Window"
    /// shortcut) is being applied. Suppresses the chooser-session invalidation in the refresh paths so
    /// the session survives to be rebound and restored on cancel, instead of being committed like an
    /// ordinary navigation/external retarget.
    internal var isApplyingTentativeChooserRetarget = false
    /// Active CmdTab temporary-retarget session, if CmdTab opened after changing the target.
    internal var cmdTabRetargetSession: TemporaryRetargetSession?
    /// The app that was frontmost when the current CmdTab session opened. It is that session's
    /// single "current app": it both filters app-specific mode and receives the in-CmdTab
    /// "new window" (Cmd-N) keystroke, so the two can never disagree. Nil while CmdTab is closed.
    internal var cmdTabCurrentAppPid: pid_t?
    /// The key-interceptor session whose chooser is showing (or was last asked to show); ended when
    /// that chooser dismisses.
    internal var cmdTabEngagement: CmdTabKeyInterceptor.Engagement?
    /// Delay before evaluating reveal mode after a restore flow (WinShot, sleep/wake).
    internal let activeFitRestoreDelay: TimeInterval = 1.0
    struct SuppressionEntry {
        var remaining: Int
        var deadline: Date
    }

    internal var eventSuppressions: [Int: [SuppressedEvent: SuppressionEntry]] = [:]

    /// Tracks the active window to re-focus after each unminimize completes during WinShot
    /// restoration: every unminimized window lands in front, so windows restored after the active
    /// one would cover it. Cleared when all expected deminiaturize notifications arrive.
    struct PendingRestoreRaise {
        let activeWindowId: Int
        var pendingWindowIds: Set<Int>
    }
    internal var pendingRestoreRaise: PendingRestoreRaise?
    /// An arrangement chosen on a display paused for native full-screen, waiting for that display
    /// to leave its full-screen Space before it opens (see AppController+WinShotFullScreenExit.swift).
    struct PendingWinShotOpenAfterFullScreenExit {
        /// Identifies this wait so its timeout and re-check fire only while it is still current.
        let token: UUID
        var snapshotId: UUID
        var reason: String
        /// The window that was full-screen; the arrangement waits for it to be back on screen.
        let fullScreenWindow: FullScreenElementInfo
        let timeout: DispatchWorkItem
        /// Re-check scheduled while a readiness signal is still outstanding.
        var recheck: DispatchWorkItem?
    }
    /// At most one waiting arrangement per display.
    internal var pendingWinShotOpensAfterFullScreenExit: [CGDirectDisplayID: PendingWinShotOpenAfterFullScreenExit] = [:]
    /// Windows from a disconnected display that were asked to leave native full-screen, by CGWindowID;
    /// each is minimized once it has (see AppController+DisplayRemoval.swift).
    internal var windowsLeavingFullScreenToMinimize: Set<CGWindowID> = []
    /// Windows a WinShot restore removed from their zones and minimizes once it has activated the
    /// restored active window (see AppController+WinShotRestore.swift).
    internal var windowsAwaitingRestoreMinimize: Set<Int> = []
    /// How long Zonogy waits for a window it asked to leave full-screen (a chosen arrangement, or the
    /// minimize of a disconnected display's window) before giving up.
    internal let fullScreenExitTimeout: TimeInterval = 3.0
    /// Polling interval while waiting for a full-screen exit to finish (the former full-screen
    /// window's re-presentation is announced by nothing).
    internal let fullScreenExitRecheckInterval: TimeInterval = 0.05
    /// Minimized windows explicitly selected or dropped by the user should become frontmost
    /// after the deminiaturize path finishes placement or native-tab adoption.
    internal var pendingExplicitUnminimizeFocusWindowIds: Set<Int> = []
    /// Scheduled checks that programmatic minimizes took effect, by window, so a restore Zonogy
    /// requests can cancel the check before macOS announces either change.
    internal var pendingMinimizeVerifications: [Int: DispatchWorkItem] = [:]

    // Computed property for backward compatibility
    internal var targetedZoneKey: ZoneKey? {
        targetedZoneManager.targetedZoneKey
    }

    internal var targetedFloatingScreenId: CGDirectDisplayID? {
        targetedZoneManager.targetedFloatingScreenId
    }

    internal var screenContexts: [CGDirectDisplayID: ScreenContext] {
        screenContextStore.contexts
    }

    internal var isLauncherVisible: Bool {
        launcherController.isActive
    }

    internal var screenOrder: [CGDirectDisplayID] {
        screenContextStore.order
    }

    internal var fullScreenDisplayIds: Set<CGDirectDisplayID> {
        fullScreenTracker?.fullScreenDisplayIds ?? []
    }

    private override init() {
        // Ensure config.json exists (seeded from bundled defaults if needed)
        ExceptionsConfigurationStore.ensureConfigExists()

        let configuration = Configuration.load() ?? .withoutUserConfig
        self.configuration = configuration
        self.autoShowLauncherForEmptyZonesEnabled = LauncherBehaviorPreferencesStore.loadAutoShowForEmptyZones()
        self.stickyResizeEnabled = StickyResizePreferencesStore.loadEnabled()
        self.dockMenusTargetsZoneWithActiveWindowEnabled = DockMenusBehaviorPreferencesStore.loadTargetsZoneWithActiveWindow()
        self.cmdTabActiveWindowTargetingMode = CmdTabBehaviorPreferencesStore.loadTargetingMode()
        self.launcherShortcutTargetsZoneWithActiveWindowEnabled = LauncherBehaviorPreferencesStore.loadShortcutTargetsZoneWithActiveWindow()

        let screens = NSScreen.screens
        guard let contextStore = ScreenContextStore(
            screens: screens,
            zoneLayoutStyle: ZoneLayoutStylePreferencesStore.loadStyle()
        ) else {
            fatalError("No primary screen found")
        }

        self.screenContextStore = contextStore
        self.primaryScreenId = contextStore.primaryDisplayId
        self.primaryScreenBounds = contextStore.primaryScreenBounds

        self.windowController = WindowController(
            nativeTabHandlingDisabled: DebugPreferencesStore.loadDisableNativeTabHandling(),
            primaryScreenBounds: contextStore.primaryScreenBounds,
            applicationExceptionPolicy: configuration.applicationExceptionPolicy
        )
        self.capturePipeline = WindowCapturePipeline(windowController: self.windowController)
        self.placeholderManager = PlaceholderManager()
        self.placeholderCoordinator = PlaceholderCoordinator(placeholderManager: self.placeholderManager)

        // Initialize full-screen debug overlay from persisted Debug preferences
        self.fullScreenDebugOverlay = DebugPreferencesStore.loadFullScreenOverlayEnabled()
            ? FullScreenDebugOverlayController(primaryScreenBounds: contextStore.primaryScreenBounds)
            : nil

        super.init()

        // Initialize full-screen tracker after super.init()
        self.fullScreenTracker = FullScreenTracker()
        self.fullScreenTracker.delegate = self

        // Listen for exception config changes from Preferences
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleExceptionsConfigurationDidChange),
            name: .exceptionsConfigurationDidChange,
            object: nil
        )

        // Captures of an application that stopped answering failed; redo them once it answers.
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleAccessibilityApplicationAnswered(_:)),
            name: .accessibilityApplicationAnswered,
            object: nil
        )

        // Zone resize bars keep clear of our content windows (Preferences, the tour, the update
        // windows), and placeholders punch pass-through holes for them, so refresh both when one
        // of those, or a sheet on it, appears or closes (its occlusion state changes), moves,
        // resizes (the update alert can), or ends a sheet. None of these depends on Zonogy being
        // active.
        for name in [
            NSWindow.didChangeOcclusionStateNotification, NSWindow.didMoveNotification,
            NSWindow.didResizeNotification, NSWindow.didEndSheetNotification,
        ] {
            NotificationCenter.default.addObserver(
                self,
                selector: #selector(handleOwnContentWindowChange(_:)),
                name: name,
                object: nil
            )
        }

        // Quitting exits moments after its last lines are logged; let the log file write them first.
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleApplicationWillTerminate),
            name: NSApplication.willTerminateNotification,
            object: nil
        )

        self.capturePipeline.delegate = self
        self.placeholderCoordinator.delegate = self
        self.placeholderManager.delegate = self
        installPlaceholderPassThroughClickMonitor()
        desktopChangeWatchService.changeHandler = { [weak self] in
            guard let self else { return }
            // The desktop's icons just changed; don't serve the pre-change cached frames.
            self.lastDesktopIconFramesReadTime = nil
            self.schedulePlaceholderPassThroughRefresh(reason: "desktop-changed")
        }
        desktopChangeWatchService.start()
        self.windowController.delegate = self
        self.indicatorManager.delegate = self
        self.floatingIndicatorManager.delegate = self
        self.addZoneIndicatorManager.delegate = self
        self.resizeHandleManager.delegate = self
        self.validationRetryManager.delegate = self
        self.targetedZoneManager.delegate = self
        self.targetedZoneManager.initialize(primaryScreenId: primaryScreenId)
        self.windowPlacementManager.delegate = self
        self.dragDropCoordinator.delegate = self
        self.menuBarManager.delegate = self
        // An open chooser shows a snapshot's thumbnail as soon as it is redrawn.
        self.winShotManager.onThumbnailReady = { [weak self] snapshot in
            self?.winShotChooserController.showThumbnail(of: snapshot)
        }
        // Auto-save re-checks whenever the windows occupying the zones change, whatever changed them.
        self.screenContextStore.onZoneOccupancyChange = { [weak self] in
            self?.scheduleWinShotAutoSaveEvaluation()
        }
        self.floatingZoneCoordinator.onOccupancyChange = { [weak self] in
            self?.scheduleWinShotAutoSaveEvaluation()
        }
        self.launcherInstallWatchService.reloadHandler = { [weak self] in
            self?.reloadLauncherItems()
        }
        prepareExistingApplicationWindows()
        scanAllWindowsForFullScreenState()
        enforceHiddenParkedSpaces(reason: "startup")
        focusStartupWindow()
        hotkeyService.start(delegate: self)
        systemEventMonitor.start(delegate: self)
        dockHidingApplicationMonitor.start()
        displayMonitor.start(delegate: self)
        mouseGestureInterceptor.start(delegate: self)
        externalZoneDropInterceptor.start()
        cmdTabKeyInterceptor.start(delegate: self)
        zoneNavigationInterceptor.start(delegate: self)
        syncEventTapGates()
        startDockMenusIfConfigured()
        startNotificationGestures()
        startSoftwareUpdater()

        Logger.debug("AppController initialized with multi-screen support across \(screenContexts.count) display(s)")

        // Create initial placeholder for the first empty zone
        syncWindowsToZones()
        targetedZoneManager.ensureTargetedZone(reason: "startup")
        if !hasAvailableTiledZone() {
            targetedZoneManager.setFloatingTarget(on: primaryScreenId, reason: "startup-all-zones-filled")
        }
        refreshIndicators()

        // Startup seeding and initial targeting are complete; allow target-change border flashes now.
        hasCompletedInitialStartup = true

        startDockPatch()

        // Watch app install roots and refresh launcher cache when installations change.
        launcherInstallWatchService.start()

        // Pre-load launcher app list in background for instant launcher opens
        Task.detached(priority: .utility) {
            await LauncherAppCache.shared.preload()
        }
    }

    /// Reloads all configuration from config.json (see `reloadExceptionPolicy`) and refreshes the
    /// launcher app cache. Returns false when config.json fails to decode.
    @discardableResult
    internal func reloadConfiguration() -> Bool {
        let reloaded = reloadExceptionPolicy()
        reloadLauncherItems()
        return reloaded
    }

    /// Refreshes the resize bars and placeholder holes once the change has settled: a dragged
    /// window reports every step of its move, and showing or closing a window posts several of
    /// these notifications.
    @objc private func handleOwnContentWindowChange(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, OwnContentWindows.contains(window) else {
            return
        }
        pendingOwnContentWindowRefreshWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            self?.refreshResizeHandles()
            self?.schedulePlaceholderPassThroughRefresh(reason: "own-content-window")
        }
        pendingOwnContentWindowRefreshWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: workItem)
    }

    @objc private func handleApplicationWillTerminate() {
        // Before the Dock patch may go away with its command server.
        shutdownTilingLayer()
        shutdownDockPatch()
        LogFile.drain()
    }

    @objc private func handleExceptionsConfigurationDidChange() {
        // Ensure we're on main thread since we mutate shared state
        DispatchQueue.main.async { [weak self] in
            dispatchPrecondition(condition: .onQueue(.main))
            guard let self = self else { return }
            self.reloadConfiguration()
        }
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
        if let monitor = placeholderPassThroughMouseUpMonitor {
            NSEvent.removeMonitor(monitor)
        }
        desktopChangeWatchService.stop()
        capturePipeline.cancelAllRetries()
        hotkeyService.stop()
        zoneNavigationInterceptor.stop()
        zoneNavigationDotOverlay.hide()
        systemEventMonitor.stop()
        displayMonitor.stop()
        mouseGestureInterceptor.stop()
        externalZoneDropInterceptor.stop()
        stopDockMenus()
        launcherInstallWatchService.stop()
        pendingScreenChangeWorkItem?.cancel()
        indicatorManager.tearDown()
        floatingIndicatorManager.tearDown()
        addZoneIndicatorManager.tearDown()
        occupiedZoneTargetOverlay.hide()
        placeholderExternalDragOverlayManager.tearDown()
        menuBarManager.tearDown()
    }

    private static func displayId(for screen: NSScreen) -> CGDirectDisplayID? {
        ScreenContextStore.displayId(for: screen)
    }

    internal func activeScreenId() -> CGDirectDisplayID {
        let cursorScreenId = resolveCursorScreenId()

        let mainScreenId: CGDirectDisplayID? = {
            guard let main = NSScreen.main,
                  let id = AppController.displayId(for: main),
                  screenContexts[id] != nil else {
                return nil
            }
            return id
        }()

        if let cursor = cursorScreenId,
           let main = mainScreenId,
           cursor == main {
            return cursor
        }

        let targetedScreenId: CGDirectDisplayID? = {
            if let tiled = targetedZoneManager.targetedZoneKey?.screenId,
               screenContexts[tiled] != nil {
                return tiled
            }
            if let floating = targetedZoneManager.targetedFloatingScreenId,
               screenContexts[floating] != nil {
                return floating
            }
            return nil
        }()

        if let target = targetedScreenId {
            if let cursor = cursorScreenId, cursor == target {
                return cursor
            }
            if let main = mainScreenId, main == target {
                return main
            }
        }

        if let main = mainScreenId {
            return main
        }
        if let cursor = cursorScreenId {
            return cursor
        }
        if screenContexts[primaryScreenId] != nil {
            return primaryScreenId
        }
        return screenOrder.first ?? primaryScreenId
    }

    internal func descriptor(for screenId: CGDirectDisplayID) -> ScreenDescriptor? {
        screenContexts[screenId]?.descriptor
    }
}

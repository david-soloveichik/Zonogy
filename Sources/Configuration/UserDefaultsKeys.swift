import Foundation

/// Centralized UserDefaults keys for Zonogy preferences.
/// Using a structured enum prevents key typos and provides discoverability.
enum UserDefaultsKeys {
    // MARK: - Dock Menus
    static let dockMenusEnabled = "Zonogy.dockMenus.enabled"
    static let dockMenusTargetsZoneWithActiveWindow = "Zonogy.dockMenus.targetsZoneWithActiveWindow"

    // MARK: - CmdTab
    static let cmdTabActiveWindowTargetingMode = "Zonogy.cmdTab.activeWindowTargetingMode"
    static let cmdTabJustMinimizedSkipSeconds = "Zonogy.cmdTab.justMinimizedSkipSeconds"

    // MARK: - General
    static let stickyResizeEnabled = "Zonogy.general.stickyResize.enabled"
    static let zoneLayoutStyle = "Zonogy.general.zoneLayoutStyle"
    static let overlayHighlightColor = "Zonogy.general.overlayHighlightColor"
    static let overlayOpacityScale = "Zonogy.general.overlayOpacityScale"
    static let settleDelaySeconds = "Zonogy.general.settleDelaySeconds"

    // MARK: - Mouse Gestures
    static let mouseGestureModifiers = "Zonogy.mouseGestures.modifiers"

    // MARK: - Zone Navigation
    static let zoneNavigationModifiers = "Zonogy.zoneNavigation.modifiers"
    static let zoneNavigationKeyGroups = "Zonogy.zoneNavigation.keyGroups"
    static let zoneNavigationJumpKeys = "Zonogy.zoneNavigation.jumpKeys"

    // MARK: - Tour
    static let tourShown = "Zonogy.tour.shown"
    static let tourReopensAtPermissions = "Zonogy.tour.reopensAtPermissions"

    // MARK: - Experimental
    // The Dock patch's keys keep their names from when it was called Instant Minimize, so existing settings
    // and a patch kept through an update carry over.
    static let dockPatchEnabled = "Zonogy.experimental.instantMinimizeEnabled"
    static let keepDockPatchAfterQuit = "Zonogy.experimental.instantMinimizeKeepAfterQuit"
    static let animationsDisabled = "Zonogy.experimental.animationsDisabled"
    static let floatingOnTopEnabled = "Zonogy.experimental.floatingOnTopEnabled"
    static let dockPatchActivation = "Zonogy.experimental.instantMinimizeActivation"

    // MARK: - Debug
    static let logFileEnabled = "Zonogy.debug.logFileEnabled"
    static let privateValueLoggingEnabled = "Zonogy.debug.privateValueLoggingEnabled"
    static let dockMenusDebugOverlay = "Zonogy.dockMenus.debugOverlay"
    static let fullScreenDebugOverlay = "Zonogy.fullScreen.debugOverlay"
    static let notificationDebugOverlay = "Zonogy.notifications.debugOverlay"
    static let showPlaceholderPassThroughHoles = "Zonogy.debug.showPlaceholderPassThroughHoles"
    static let disablePrePositionBeforeUnminimize = "Zonogy.debug.disablePrePositionBeforeUnminimize"
    static let disableNativeTabHandling = "Zonogy.debug.disableNativeTabHandling"
    static let highlightImplicitFloatingTarget = "Zonogy.debug.highlightImplicitFloatingTarget"
    static let disableLauncherMatchUnderline = "Zonogy.debug.disableLauncherMatchUnderline"

    // MARK: - Launcher
    static let launcherAutoShowForEmptyZones = "Zonogy.launcher.autoShowForEmptyZones"
    static let launcherShortcutTargetsZoneWithActiveWindow = "Zonogy.launcher.shortcutTargetsZoneWithActiveWindow"

    // MARK: - WinShot
    static let winShotEnabled = "Zonogy.winShot.enabled"
    static let winShotAutoSaveMode = "Zonogy.winShot.autoSaveMode"
    static let winShotMaxSnapshotsStored = "Zonogy.winShot.maxSnapshotsStored"
}

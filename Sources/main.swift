/// Application entry point: runs guardrail tests or starts Zonogy's menu bar app.
import Foundation
import AppKit
import ApplicationServices

// Enable line-buffered output so piped output streams in real-time
setvbuf(stdout, nil, _IOLBF, 0)
setvbuf(stderr, nil, _IOLBF, 0)

// Guardrail tests run only in debug builds, so release builds can drop them. A release build still
// recognizes the flag, so it exits instead of starting a second window manager.
if CommandLine.arguments.contains("--self-test") {
    #if DEBUG
    // Tests share Zonogy's preferences; keep what they log out of the user's log file.
    LogFile.setEnabled(false)
    exit(GuardrailTests.runAll() ? 0 : 1)
    #else
    print("--self-test needs a debug build (swift build)")
    exit(1)
    #endif
}

Logger.debug("\(AppVersion.preferencesDisplayString) starting")

// Create the NSApplication
let app = NSApplication.shared

// Prevent the app from activating automatically
app.setActivationPolicy(.accessory)

// Initialize the AppController singleton
let appController = AppController.shared

// The tour's Welcome chapter, which covers granting permissions, opens on the first launch, and on its Permissions
// page after a restart while that page showed. Otherwise, if Accessibility is not granted, show Preferences
// (General tab).
if !TourWindowController.showAtLaunchIfNeeded(), !AccessibilityPermission.isGranted {
    Logger.debug("Accessibility permission not granted - showing Preferences")
    PreferencesWindowController.shared.showWindow()
}

// Run the AppKit run loop
app.run()

/// Preferences > General shows both permission banners. The tour shows Accessibility in Welcome and Screen
/// Recording in WinShot. Each says whether its permission is granted and opens its System Settings pane.
/// Setup and Preferences offer help if System Settings shows a missing permission as granted. From macOS 27.3,
/// while Accessibility is missing, another line says which button to click when System Settings asks how much
/// Zonogy may control.
/// Preferences adds a banner below them saying whether the Desktop & Dock settings that the tour recommends
/// are set. macOS posts no notification when a permission or a setting changes, so the banners poll while
/// their owner has them on screen.
import AppKit
import ApplicationServices

final class PermissionBannersView: NSView {
    enum Permission {
        case accessibility, screenRecording
    }

    /// The status of just the permissions shown here, as of the last refresh.
    private(set) var permissionsGranted = false

    /// Called when polling finds that Accessibility went from missing to granted. Zonogy restarts then, so
    /// that everything that needs the permission starts with it.
    var onAccessibilityGranted: (() -> Void)?

    /// Shows the Finish setting up page, for the Desktop & Dock banner's button. The banner shows only
    /// once this is set.
    var onShowRecommendedSettings: (() -> Void)? {
        didSet { sync() }
    }

    /// Whether Accessibility was granted when last looked at, first when the first banners are made. Shared
    /// by every set of banners, so a grant is noticed whichever of them polls next, even one made after it.
    private static var lastKnownAccessibilityState = AccessibilityPermission.isGranted

    private let accessibilityBanner: Banner?
    private let screenRecordingBanner: Banner?
    private lazy var settingsBanner = Banner(buttonTitle: "Details…") { [weak self] in
        self?.onShowRecommendedSettings?()
    }
    /// macOS can keep showing a permission as on after Zonogy is replaced (seen when installing a new
    /// version), yet not apply it until Zonogy is removed from the list and added again.
    private let reAddHint = NSTextField(labelWithString: "Already on in System Settings? Remove Zonogy with \u{2212} and add it again.")
    /// Shown while Accessibility is missing, from macOS 27.3 (see AccessibilityPermission.isRenamed).
    private let overrideHint = NSTextField(wrappingLabelWithString: "When System Settings asks, click Override System Protections. Zonogy arranges the windows of all your apps, so Choose Apps is not enough.")
    private var pollingTimer: Timer?

    init(only permission: Permission? = nil) {
        accessibilityBanner = permission == .screenRecording ? nil : Banner(privacyPane: "Privacy_Accessibility")
        screenRecordingBanner = permission == .accessibility ? nil : Banner(privacyPane: "Privacy_ScreenCapture")
        super.init(frame: .zero)
        let banners = [accessibilityBanner, screenRecordingBanner].compactMap { $0 }
        overrideHint.font = NSFont.systemFont(ofSize: 12)
        overrideHint.textColor = .secondaryLabelColor
        // Smaller and lighter than other hints, so it stays out of the way of first-time setup.
        reAddHint.font = NSFont.systemFont(ofSize: 10)
        reAddHint.textColor = .tertiaryLabelColor
        // Stacks drop hidden views: the hints while not needed, and the Desktop & Dock banner outside
        // Preferences. That banner is stacked apart, so its spacing stays the same with or without the hints.
        let permissionStack = Self.makeStack(banners + [overrideHint, reAddHint])
        permissionStack.setCustomSpacing(6, after: banners.last!)
        permissionStack.setCustomSpacing(6, after: overrideHint)
        let stack = Self.makeStack([permissionStack, settingsBanner])
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
        ] + (banners + [overrideHint, settingsBanner]).map { $0.widthAnchor.constraint(equalTo: stack.widthAnchor) })
        if accessibilityBanner != nil {
            _ = Self.lastKnownAccessibilityState  // Looked at now, so a grant from here on is noticed.
        }
        sync()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        pollingTimer?.invalidate()
    }

    private static func makeStack(_ views: [NSView]) -> NSStackView {
        let stack = NSStackView(views: views)
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 10
        return stack
    }

    func startPolling() {
        stopPolling()
        let timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.poll()
        }
        timer.tolerance = 0.5
        pollingTimer = timer
    }

    func stopPolling() {
        pollingTimer?.invalidate()
        pollingTimer = nil
    }

    private func poll() {
        if accessibilityBanner != nil {
            let hasAccessibility = AccessibilityPermission.isGranted
            let wasGranted = hasAccessibility && !Self.lastKnownAccessibilityState
            Self.lastKnownAccessibilityState = hasAccessibility
            if wasGranted {
                onAccessibilityGranted?()
                return  // App is restarting, skip UI update
            }
        }
        sync()
    }

    private func sync() {
        // Only the permissions on this page can call for a hint.
        let hasAccessibility = accessibilityBanner == nil || AccessibilityPermission.isGranted
        accessibilityBanner?.show(
            isOK: hasAccessibility,
            text: "\(AccessibilityPermission.name) permission \(hasAccessibility ? "granted" : "required")")
        let hasScreenRecording = screenRecordingBanner == nil || CGPreflightScreenCaptureAccess()
        screenRecordingBanner?.show(
            isOK: hasScreenRecording,
            text: "Screen Recording permission \(hasScreenRecording ? "granted" : "not granted") (for WinShot Snapshots)")
        overrideHint.isHidden = hasAccessibility || !AccessibilityPermission.isRenamed
        permissionsGranted = hasAccessibility && hasScreenRecording
        // WinShot offers thumbnails as an option. Keep troubleshooting in Setup and Preferences.
        reAddHint.isHidden = permissionsGranted || accessibilityBanner == nil

        settingsBanner.isHidden = onShowRecommendedSettings == nil
        if !settingsBanner.isHidden {
            let isSetUp = TourPage.isEveryRecommendedSettingSet
            settingsBanner.show(
                isOK: isSetUp,
                text: isSetUp
                    ? "Desktop & Dock settings are optimal for Zonogy"
                    : "Some Desktop & Dock settings are suboptimal for Zonogy")
        }
    }
}

/// One status line, tinted green when all is well and orange when not, with a button beside it.
private final class Banner: NSView {
    private let action: () -> Void
    private let icon = NSImageView()
    private let label = NSTextField(wrappingLabelWithString: "")

    /// A permission's banner, whose button opens the permission's pane in System Settings.
    convenience init(privacyPane: String) {
        self.init(buttonTitle: "Open Settings…") {
            NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?\(privacyPane)")!)
        }
    }

    init(buttonTitle: String, action: @escaping () -> Void) {
        self.action = action
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 6

        icon.imageScaling = .scaleProportionallyUpOrDown
        label.font = NSFont.systemFont(ofSize: 12)
        label.textColor = .labelColor
        let button = NSButton(title: buttonTitle, target: self, action: #selector(buttonPressed))
        button.bezelStyle = .recessed
        button.controlSize = .small
        for view in [icon, label, button] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }

        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 36),

            icon.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
            icon.centerYAnchor.constraint(equalTo: centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: 16),
            icon.heightAnchor.constraint(equalToConstant: 16),

            label.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 8),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.trailingAnchor.constraint(lessThanOrEqualTo: button.leadingAnchor, constant: -8),

            button.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
            button.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show(isOK: Bool, text: String) {
        let tint: NSColor = isOK ? .systemGreen : .systemOrange
        layer?.backgroundColor = tint.withAlphaComponent(0.15).cgColor
        icon.image = NSImage(
            systemSymbolName: isOK ? "checkmark.circle.fill" : "exclamationmark.triangle.fill",
            accessibilityDescription: isOK ? "OK" : "Warning")
        icon.contentTintColor = tint
        label.stringValue = text
    }

    @objc private func buttonPressed() {
        action()
    }
}

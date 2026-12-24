/// Presents experimental features, their setup requirements, and current activation status.
import AppKit

final class ExperimentalPreferencesViewController: NSViewController {
    private var patchDockCheckbox: NSButton?
    private var animationsCheckbox: NSButton?
    private var floatingOnTopCheckbox: NSButton?
    private var keepAfterQuitCheckbox: NSButton?
    private var notAnswering: NSTextField?
    private var patchStatus: PreferenceStatusBadge?
    private var patchStatusDetail: NSTextField?

    override func loadView() {
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 580, height: 540))
        let title = NSTextField(labelWithString: "Experimental Settings")
        title.font = .systemFont(ofSize: 16, weight: .semibold)

        let checkbox = NSButton(checkboxWithTitle: "Patch Dock", target: self, action: #selector(patchDockToggled(_:)))
        patchDockCheckbox = checkbox
        let description = makeHint("Turning this off restarts Dock, which unminimizes all windows.")
        let patchDockRow = NSStackView(views: [checkbox, description])
        patchDockRow.alignment = .firstBaseline
        let animations = NSButton(checkboxWithTitle: "Disable minimize and restore animations system-wide",
                                  target: self, action: #selector(animationsToggled(_:)))
        animationsCheckbox = animations
        let floatingOnTop = NSButton(checkboxWithTitle: "Keep floating zone windows always on top",
                                     target: self, action: #selector(floatingOnTopToggled(_:)))
        floatingOnTopCheckbox = floatingOnTop
        let floatingOnTopHint = makeHint("A floating zone window also won’t automatically move into an empty tiling zone "
            + "it overlaps. You can still drag it there.")
        // Indented to line up with the checkbox's title.
        let floatingOnTopHintRow = NSStackView(views: [floatingOnTopHint])
        floatingOnTopHintRow.edgeInsets = NSEdgeInsets(top: 0, left: 20, bottom: 0, right: 0)
        let keepAfterQuit = NSButton(checkboxWithTitle: "Keep Dock patched after quitting (until Dock restarts)",
                                     target: self, action: #selector(keepAfterQuitToggled(_:)))
        keepAfterQuitCheckbox = keepAfterQuit
        let notAnswering = makeHint("Dock's patch is not answering, usually because an earlier version of Zonogy "
            + "loaded it. Turn Patch Dock off and on to load the new one.")
        notAnswering.textColor = .labelColor
        self.notAnswering = notAnswering
        let status = PreferenceStatusBadge()
        patchStatus = status
        let statusDetail = makeHint("")
        patchStatusDetail = statusDetail
        let controls = NSStackView(views: [animations, floatingOnTop, floatingOnTopHintRow, keepAfterQuit,
                                           notAnswering, status, statusDetail])
        controls.orientation = .vertical
        controls.alignment = .leading
        controls.spacing = 8
        controls.edgeInsets.left = 20
        controls.setCustomSpacing(6, after: floatingOnTop)
        controls.setCustomSpacing(12, after: keepAfterQuit)
        controls.setCustomSpacing(12, after: notAnswering)

        // A section of their own, so the requirements read as covering the sub-options too.
        let requirementsTitle = NSTextField(labelWithString: "Requirements")
        requirementsTitle.font = .systemFont(ofSize: NSFont.systemFontSize, weight: .semibold)
        let requirements = makeHint("")
        requirements.attributedStringValue = .bulletList([
            "An Apple Silicon Mac running a compatible macOS 27 build",
            "System Integrity Protection (SIP) partially disabled, with the same setup as yabai",
            "Administrator approval when turning this on",
            "A “Developer Tools Access” prompt whenever Zonogy patches Dock",
        ], font: .systemFont(ofSize: NSFont.smallSystemFontSize), color: .secondaryLabelColor)
        let instructions = NSButton(title: "Setup instructions", target: self, action: #selector(openSetupInstructions))
        instructions.isBordered = false
        instructions.alignment = .left
        instructions.attributedTitle = NSAttributedString(string: instructions.title, attributes: [
            .font: NSFont.systemFont(ofSize: NSFont.smallSystemFontSize),
            .foregroundColor: NSColor.linkColor,
            .underlineStyle: NSUnderlineStyle.single.rawValue,
        ])
        instructions.toolTip = AppLinks.experimentalFeaturesSetup.absoluteString

        let page = NSStackView(views: [title, patchDockRow, controls, requirementsTitle, requirements, instructions])
        page.orientation = .vertical
        page.alignment = .leading
        page.spacing = 6
        page.setCustomSpacing(18, after: title)
        page.setCustomSpacing(8, after: patchDockRow)
        page.setCustomSpacing(26, after: controls)
        page.setCustomSpacing(8, after: requirementsTitle)
        page.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(page)
        for label in [floatingOnTopHint, notAnswering, statusDetail, requirements] {
            label.trailingAnchor.constraint(equalTo: page.trailingAnchor).isActive = true
        }
        NSLayoutConstraint.activate([
            page.topAnchor.constraint(equalTo: container.topAnchor, constant: 20),
            page.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 20),
            page.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -20),
        ])
        PaneTitleButton.place([.page(AppLinks.experimentalFeatures)], besideTitle: title, in: container)
        view = container
        NotificationCenter.default.addObserver(self, selector: #selector(syncControls),
                                               name: .dockPatchStatusChanged, object: nil)
        syncControls()
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        syncControls()
    }

    private func makeHint(_ text: String) -> NSTextField {
        let label = NSTextField(wrappingLabelWithString: text)
        label.font = .systemFont(ofSize: NSFont.smallSystemFontSize)
        label.textColor = .secondaryLabelColor
        label.translatesAutoresizingMaskIntoConstraints = false
        return label
    }

    @objc private func patchDockToggled(_ sender: NSButton) {
        AppController.shared.setDockPatchEnabledFromSettings(sender.state == .on)
        syncControls()
    }

    @objc private func animationsToggled(_ sender: NSButton) {
        AppController.shared.setAnimationsDisabledFromSettings(sender.state == .on)
        syncControls()
    }

    @objc private func floatingOnTopToggled(_ sender: NSButton) {
        AppController.shared.setFloatingOnTopEnabledFromSettings(sender.state == .on)
        syncControls()
    }

    @objc private func keepAfterQuitToggled(_ sender: NSButton) {
        AppController.shared.setKeepDockPatchAfterQuitFromSettings(sender.state == .on)
    }

    @objc private func openSetupInstructions() {
        AppLinks.open(AppLinks.experimentalFeaturesSetup)
    }

    @objc private func syncControls() {
        let controller = AppController.shared.dockPatchController
        patchDockCheckbox?.state = controller.isEnabled ? .on : .off
        animationsCheckbox?.state = ExperimentalPreferencesStore.loadAnimationsDisabled() ? .on : .off
        floatingOnTopCheckbox?.state = ExperimentalPreferencesStore.loadFloatingOnTopEnabled() ? .on : .off
        keepAfterQuitCheckbox?.state = ExperimentalPreferencesStore.loadKeepDockPatchAfterQuit() ? .on : .off
        for option in [animationsCheckbox, floatingOnTopCheckbox, keepAfterQuitCheckbox] {
            option?.isEnabled = controller.isEnabled
        }
        notAnswering?.isHidden = !controller.isActive || controller.takesCommands
        if controller.hasError {
            patchStatus?.update(title: "Needs attention", symbol: "exclamationmark.triangle.fill", color: .systemRed)
        } else if controller.isActive {
            patchStatus?.update(title: "Active", symbol: "checkmark.circle.fill", color: .systemGreen)
        } else if controller.isEnabled {
            patchStatus?.update(title: "Enabling", symbol: "hourglass", color: .controlAccentColor)
        } else {
            patchStatus?.update(title: "Off", symbol: "circle", color: .secondaryLabelColor)
        }
        patchStatusDetail?.stringValue = controller.status
        patchStatusDetail?.isHidden = !controller.hasError && (!controller.isEnabled || controller.isActive)
        patchStatusDetail?.textColor = controller.hasError ? .labelColor : .secondaryLabelColor
        // The status detail comes and goes with the feature's state.
        fitPreferredContentSizeToContent()
    }
}

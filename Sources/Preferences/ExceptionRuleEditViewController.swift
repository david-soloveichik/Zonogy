/// Edits an app's bundle identifier or pattern and its exceptions. The sheet fits the open
/// sections and saves the settings in all three.

import AppKit

final class ExceptionRuleEditViewController: NSViewController, NSTextFieldDelegate {

    private static let width: CGFloat = 492

    private let originalEntry: ExceptionsPreferencesEntry
    /// The other entries' bundle identifiers, which this entry can't take.
    private let otherBundleIdentifiers: Set<String>
    var onSave: ((ExceptionsPreferencesEntry) -> Void)?

    private var iconView: NSImageView!
    private var bundleIdField: NSTextField!
    private var duplicateWarning: ConflictWarningView!
    private var ignoreApplicationCheckbox: NSButton!
    private var sections: [ExceptionSectionView] = []
    private var optionCheckboxes: [(option: ExceptionOption, checkbox: NSButton)] = []
    private var excludedTitlesLabel: NSTextField!
    private var excludedTitlesField: NSTextField!
    private var saveButton: NSButton!

    init(entry: ExceptionsPreferencesEntry, otherBundleIdentifiers: Set<String>) {
        self.originalEntry = entry
        self.otherBundleIdentifiers = otherBundleIdentifiers
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        let form = FlippedView()
        form.translatesAutoresizingMaskIntoConstraints = false
        setupForm(in: form)

        // Fit the open sections, but let the form scroll on a short display so the buttons stay in reach.
        let scroll = NSScrollView()
        scroll.translatesAutoresizingMaskIntoConstraints = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.drawsBackground = false
        scroll.documentView = form
        let fit = scroll.heightAnchor.constraint(equalTo: form.heightAnchor)
        fit.priority = .defaultLow

        let cancelButton = NSButton(title: "Cancel", target: self, action: #selector(cancelAction))
        cancelButton.translatesAutoresizingMaskIntoConstraints = false
        cancelButton.keyEquivalent = "\u{1B}" // Escape

        saveButton = NSButton(title: "Save", target: self, action: #selector(saveAction))
        saveButton.translatesAutoresizingMaskIntoConstraints = false
        saveButton.keyEquivalent = "\r" // Enter
        saveButton.bezelColor = .controlAccentColor

        let container = NSView()
        container.addSubview(scroll)
        container.addSubview(cancelButton)
        container.addSubview(saveButton)
        NSLayoutConstraint.activate([
            container.widthAnchor.constraint(equalToConstant: Self.width),
            form.widthAnchor.constraint(equalTo: scroll.contentView.widthAnchor),
            scroll.topAnchor.constraint(equalTo: container.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            fit,
            saveButton.topAnchor.constraint(equalTo: scroll.bottomAnchor, constant: 16),
            saveButton.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -20),
            saveButton.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -20),
            cancelButton.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -20),
            cancelButton.trailingAnchor.constraint(equalTo: saveButton.leadingAnchor, constant: -12),
        ])
        view = container
        populateFields()
    }

    private func setupForm(in container: NSView) {
        // The icon follows the bundle identifier as it's edited (see updateBundleIdentifierState)
        iconView = NSImageView()
        iconView.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(iconView)

        let bundleIdLabel = NSTextField(labelWithString: "Bundle Identifier:")
        bundleIdLabel.translatesAutoresizingMaskIntoConstraints = false
        bundleIdLabel.font = NSFont.boldSystemFont(ofSize: 12)
        container.addSubview(bundleIdLabel)

        bundleIdField = NSTextField(string: originalEntry.bundleIdentifier)
        bundleIdField.font = NSFont.systemFont(ofSize: 12)
        bundleIdField.placeholderString = "e.g., com.adobe.PremierePro*"
        bundleIdField.delegate = self
        duplicateWarning = ConflictWarningView(text: "Another entry already has this bundle identifier")
        let bundleIdRow = NSStackView(views: [bundleIdField, duplicateWarning])
        bundleIdRow.translatesAutoresizingMaskIntoConstraints = false
        bundleIdRow.distribution = .fill
        bundleIdRow.spacing = 6
        container.addSubview(bundleIdRow)

        let wildcardNote = NSTextField(labelWithString: "Can end in a * wildcard.")
        wildcardNote.translatesAutoresizingMaskIntoConstraints = false
        wildcardNote.font = NSFont.systemFont(ofSize: 11)
        wildcardNote.textColor = .secondaryLabelColor
        container.addSubview(wildcardNote)

        NSLayoutConstraint.activate([
            iconView.topAnchor.constraint(equalTo: container.topAnchor, constant: 20),
            iconView.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 20),
            iconView.widthAnchor.constraint(equalToConstant: 32),
            iconView.heightAnchor.constraint(equalToConstant: 32),

            bundleIdLabel.topAnchor.constraint(equalTo: container.topAnchor, constant: 20),
            bundleIdLabel.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 12),

            bundleIdRow.topAnchor.constraint(equalTo: bundleIdLabel.bottomAnchor, constant: 4),
            bundleIdRow.leadingAnchor.constraint(equalTo: iconView.trailingAnchor, constant: 12),
            bundleIdRow.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -20),

            wildcardNote.topAnchor.constraint(equalTo: bundleIdRow.bottomAnchor, constant: 4),
            wildcardNote.leadingAnchor.constraint(equalTo: bundleIdRow.leadingAnchor),
        ])

        // Everything below the bundle identifier and its note stacks in full-width rows
        var previousBottom = wildcardNote.bottomAnchor
        func addRow(_ row: NSView, spacing: CGFloat) {
            row.translatesAutoresizingMaskIntoConstraints = false
            container.addSubview(row)
            NSLayoutConstraint.activate([
                row.topAnchor.constraint(equalTo: previousBottom, constant: spacing),
                row.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 20),
                row.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -20),
            ])
            previousBottom = row.bottomAnchor
        }

        func addSeparator() {
            let separator = NSBox()
            separator.boxType = .separator
            addRow(separator, spacing: 12)
        }
        addSeparator()

        // Hint: every checkbox's tooltip explains it in full
        let hoverHintLabel = NSTextField(labelWithString: "Hover over an exception for more information.")
        hoverHintLabel.font = NSFont.systemFont(ofSize: 11)
        hoverHintLabel.textColor = .secondaryLabelColor
        addRow(hoverHintLabel, spacing: 12)

        ignoreApplicationCheckbox = makeCheckbox(
            title: ExceptionOption.ignoredTitle,
            shortName: ExceptionOption.ignoredShortName,
            tooltip: "Windows from this app are never captured or managed by Zonogy",
            action: #selector(updateExceptionControlsEnabledState)
        )
        addRow(ignoreApplicationCheckbox, spacing: 12)

        excludedTitlesLabel = NSTextField(labelWithString: "")
        excludedTitlesField = NSTextField()
        excludedTitlesField.placeholderString = "e.g., Preferences, Settings"
        excludedTitlesField.font = NSFont.systemFont(ofSize: 12)
        excludedTitlesField.delegate = self

        for section in ExceptionOption.Section.allCases {
            var controls: [NSView] = []
            for option in section.options {
                let checkbox = makeCheckbox(
                    title: option.title, shortName: option.shortName, tooltip: option.tooltip,
                    action: #selector(updateSectionHeadings)
                )
                optionCheckboxes.append((option, checkbox))
                controls.append(checkbox)
            }
            if section == .exclusions {
                controls += [excludedTitlesLabel, excludedTitlesField]
            }
            let sectionView = ExceptionSectionView(section: section, controls: controls, rule: originalEntry.rule)
            sectionView.onToggle = { [weak self] in
                guard let self else { return }
                view.window?.setContentSize(view.fittingSize)
            }
            sections.append(sectionView)
            addSeparator()
            addRow(sectionView, spacing: 11)
        }

        container.bottomAnchor.constraint(equalTo: previousBottom, constant: 4).isActive = true
    }

    private func makeCheckbox(title: String, shortName: String, tooltip: String, action: Selector) -> NSButton {
        let checkbox = NSButton(checkboxWithTitle: title, target: self, action: action)
        checkbox.attributedTitle = Self.titleWithShortName(title, shortName)
        checkbox.toolTip = tooltip
        return checkbox
    }

    /// `title` followed by the gray `(shortName)` the Exceptions table shows for it. A disabled checkbox
    /// dims its whole title by itself; a label doesn't, so a disabled label passes `enabled: false`.
    private static func titleWithShortName(_ title: String, _ shortName: String, enabled: Bool = true) -> NSAttributedString {
        let text = NSMutableAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: 12),
            .foregroundColor: enabled ? NSColor.labelColor : .disabledControlTextColor,
        ])
        text.append(NSAttributedString(string: " (\(shortName))", attributes: [
            .font: NSFont.systemFont(ofSize: 11),
            .foregroundColor: enabled ? NSColor.secondaryLabelColor : .disabledControlTextColor,
        ]))
        return text
    }

    private func populateFields() {
        ignoreApplicationCheckbox.state = originalEntry.isIgnored ? .on : .off
        for (option, checkbox) in optionCheckboxes {
            checkbox.state = originalEntry.rule[keyPath: option.setting] == true ? .on : .off
        }

        if let titles = originalEntry.rule.excludedWindowTitles, !titles.isEmpty {
            excludedTitlesField.stringValue = titles.joined(separator: ", ")
        }

        updateExceptionControlsEnabledState()
        updateBundleIdentifierState()
    }

    func controlTextDidChange(_ obj: Notification) {
        if obj.object as? NSTextField === excludedTitlesField {
            updateSectionHeadings()
        } else {
            updateBundleIdentifierState()
        }
    }

    private var editedBundleIdentifier: String {
        bundleIdField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Shows the icon for the edited bundle identifier, and allows saving it only when it's neither
    /// empty nor another entry's.
    private func updateBundleIdentifierState() {
        let bundleIdentifier = editedBundleIdentifier
        iconView.image = ExceptionAppIcon.image(forBundleIdentifier: bundleIdentifier, size: 32)
        let isTaken = otherBundleIdentifiers.contains(bundleIdentifier)
        duplicateWarning.isHidden = !isTaken
        saveButton.isEnabled = !bundleIdentifier.isEmpty && !isTaken
    }

    @objc private func updateExceptionControlsEnabledState() {
        let exceptionsEnabled = ignoreApplicationCheckbox.state != .on
        for (_, checkbox) in optionCheckboxes {
            checkbox.isEnabled = exceptionsEnabled
        }
        excludedTitlesField.isEnabled = exceptionsEnabled
        excludedTitlesLabel.attributedStringValue = Self.titleWithShortName(
            "\(ExceptionOption.excludedTitlesTitle), comma-separated",
            "\(ExceptionOption.excludedTitlesShortName):N",
            enabled: exceptionsEnabled
        )
        updateSectionHeadings()
    }

    @objc private func updateSectionHeadings() {
        let rule = editedRule
        for section in sections {
            section.updateHeading(for: rule, enabled: ignoreApplicationCheckbox.state != .on)
        }
    }

    private var editedRule: ApplicationExceptionRule {
        // Unchecked settings are stored as nil to keep the JSON clean
        var updatedRule = originalEntry.rule
        updatedRule.bundleIdentifier = editedBundleIdentifier
        for (option, checkbox) in optionCheckboxes {
            updatedRule[keyPath: option.setting] = checkbox.state == .on ? true : nil
        }

        let excludedTitlesText = excludedTitlesField.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        updatedRule.excludedWindowTitles = excludedTitlesText.isEmpty ? nil :
            excludedTitlesText.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
        return updatedRule
    }

    @objc private func cancelAction() {
        view.window?.sheetParent?.endSheet(view.window!, returnCode: .cancel)
    }

    @objc private func saveAction() {
        onSave?(
            ExceptionsPreferencesEntry(rule: editedRule, isIgnored: ignoreApplicationCheckbox.state == .on)
        )
        view.window?.sheetParent?.endSheet(view.window!, returnCode: .OK)
    }
}

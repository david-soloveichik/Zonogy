/// View controller for the Exceptions preferences tab - manages per-app exceptions and ignored apps.

import AppKit

final class ExceptionsPreferencesViewController: NSViewController, NSTableViewDataSource, NSTableViewDelegate {

    private var tableView: NSTableView!
    private var scrollView: NSScrollView!
    private var addButton: NSButton!
    private var removeButton: NSButton!
    private var explanationLabel: NSTextField!
    private var hintLabel: NSTextField!

    /// Exception entries loaded from config.json
    private var entries: [ExceptionsPreferencesEntry] = []

    override func loadView() {
        let containerView = NSView(frame: NSRect(x: 0, y: 0, width: 580, height: 400))

        setupExplanationLabel(in: containerView)
        setupTableView(in: containerView)
        setupButtons(in: containerView)
        setupHintLabel(in: containerView)

        self.view = containerView
        self.preferredContentSize = NSSize(width: 580, height: 525)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        loadConfiguration()
        // A pattern's icon counts the installed apps the Launcher's latest scan found
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(installedApplicationsDidChange),
            name: .launcherAppCacheDidLoad,
            object: nil
        )
        // An exception added from the Inspect Frontmost Window panel shows at once, and a later save here keeps it
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(exceptionsConfigurationDidChange),
            name: .exceptionsConfigurationDidChange,
            object: nil
        )
    }

    // MARK: - Setup

    private func setupExplanationLabel(in container: NSView) {
        let explanationText = """
        Zonogy normally manages windows that have: a standard window role, a zoom button, \
        height ≥ 250px, and are movable. Exceptions for specific apps:
        """
        explanationLabel = NSTextField(wrappingLabelWithString: explanationText)
        explanationLabel.translatesAutoresizingMaskIntoConstraints = false
        explanationLabel.font = NSFont.systemFont(ofSize: 11)
        explanationLabel.textColor = .secondaryLabelColor
        container.addSubview(explanationLabel)

        NSLayoutConstraint.activate([
            explanationLabel.topAnchor.constraint(equalTo: container.topAnchor, constant: 16),
            explanationLabel.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 20),
            explanationLabel.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -20),
        ])
    }

    private func setupTableView(in container: NSView) {
        scrollView = NSScrollView()
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.hasVerticalScroller = true
        scrollView.borderType = .bezelBorder

        tableView = NSTableView()
        tableView.dataSource = self
        tableView.delegate = self
        tableView.rowHeight = 28
        tableView.usesAlternatingRowBackgroundColors = true
        tableView.allowsMultipleSelection = true

        // Bundle ID column
        let bundleColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("bundleId"))
        bundleColumn.title = "Bundle Identifier"
        bundleColumn.width = 280
        bundleColumn.minWidth = 150
        tableView.addTableColumn(bundleColumn)

        // Exceptions summary column
        let exceptionsColumn = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("exceptions"))
        exceptionsColumn.title = "Exceptions"
        exceptionsColumn.width = 160
        exceptionsColumn.minWidth = 80
        tableView.addTableColumn(exceptionsColumn)

        scrollView.documentView = tableView
        container.addSubview(scrollView)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: explanationLabel.bottomAnchor, constant: 12),
            scrollView.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 20),
            scrollView.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -20),
            scrollView.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -70),
        ])
    }

    private func setupButtons(in container: NSView) {
        // Add button
        addButton = NSButton(image: NSImage(systemSymbolName: "plus", accessibilityDescription: "Add")!, target: self, action: #selector(addException))
        addButton.translatesAutoresizingMaskIntoConstraints = false
        addButton.bezelStyle = .rounded
        addButton.toolTip = "Add exception for an app"
        container.addSubview(addButton)

        // Remove button
        removeButton = NSButton(image: NSImage(systemSymbolName: "minus", accessibilityDescription: "Remove")!, target: self, action: #selector(removeSelectedExceptions))
        removeButton.translatesAutoresizingMaskIntoConstraints = false
        removeButton.bezelStyle = .rounded
        removeButton.toolTip = "Remove selected exceptions"
        container.addSubview(removeButton)

        // Reveal config file button
        let openConfigButton = NSButton(image: NSImage(systemSymbolName: "doc.text", accessibilityDescription: "Reveal Config File")!, target: self, action: #selector(openConfigFile))
        openConfigButton.translatesAutoresizingMaskIntoConstraints = false
        openConfigButton.bezelStyle = .rounded
        openConfigButton.toolTip = "Reveal configuration file in Finder"
        container.addSubview(openConfigButton)

        NSLayoutConstraint.activate([
            addButton.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 20),
            addButton.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -20),

            removeButton.leadingAnchor.constraint(equalTo: addButton.trailingAnchor, constant: 8),
            removeButton.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -20),

            openConfigButton.leadingAnchor.constraint(equalTo: removeButton.trailingAnchor, constant: 8),
            openConfigButton.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -20),
        ])
    }

    private func setupHintLabel(in container: NSView) {
        hintLabel = NSTextField(labelWithString: "")
        hintLabel.translatesAutoresizingMaskIntoConstraints = false
        hintLabel.font = NSFont.systemFont(ofSize: 11)
        container.addSubview(hintLabel)

        NSLayoutConstraint.activate([
            hintLabel.trailingAnchor.constraint(equalTo: container.trailingAnchor, constant: -20),
            hintLabel.bottomAnchor.constraint(equalTo: container.bottomAnchor, constant: -24),
        ])
    }

    // MARK: - Data Management

    /// Shows the entries in config.json. While it can't be read, the pane shows none and can't be
    /// edited: a save would replace the exceptions the file holds once it's fixed.
    private func loadConfiguration() {
        let loaded = ExceptionsConfigurationStore.loadEntries()
        entries = loaded ?? []
        addButton.isEnabled = loaded != nil
        removeButton.isEnabled = loaded != nil
        hintLabel.stringValue = loaded != nil
            ? "Double-click an entry to edit it"
            : "Can't read config.json. Fix it, then reopen Preferences."
        hintLabel.textColor = loaded != nil ? .secondaryLabelColor : .systemRed
        tableView.reloadData()
    }

    private func saveConfiguration() {
        ExceptionsConfigurationStore.saveEntries(entries)
    }

    /// Sorts, shows, and saves the entries.
    private func commitEntries() {
        entries = ExceptionsPreferencesEntry.sortedForDisplay(entries)
        tableView.reloadData()
        saveConfiguration()
    }

    /// Selects the entry for `bundleIdentifier` and returns its row.
    @discardableResult
    private func selectEntry(withBundleIdentifier bundleIdentifier: String) -> Int? {
        guard let row = entries.firstIndex(where: { $0.bundleIdentifier == bundleIdentifier }) else { return nil }
        tableView.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        return row
    }

    @objc private func installedApplicationsDidChange() {
        tableView.reloadData()
    }

    @objc private func exceptionsConfigurationDidChange() {
        reloadFromDisk()
    }

    // MARK: - Actions

    @objc private func addException() {
        guard let window = view.window else { return }

        let addAppVC = AddAppViewController()
        addAppVC.existingBundleIds = Set(entries.map { $0.bundleIdentifier })
        addAppVC.onAdd = { [weak self] bundleId in
            self?.editEntry(for: bundleId)
        }

        let sheet = NSWindow(contentViewController: addAppVC)
        sheet.styleMask = [.titled, .closable, .resizable]
        sheet.title = "Add App Exception"
        sheet.setContentSize(NSSize(width: 400, height: 390))

        window.beginSheet(sheet) { _ in }
    }

    @objc private func removeSelectedExceptions() {
        let selectedRows = tableView.selectedRowIndexes
        guard !selectedRows.isEmpty else { return }

        // Remove in reverse order to maintain indices
        for index in selectedRows.reversed() {
            entries.remove(at: index)
        }

        tableView.reloadData()
        saveConfiguration()
    }

    @objc private func openConfigFile() {
        // Ensure config.json exists (seeded from defaults if needed)
        ExceptionsConfigurationStore.ensureConfigExists()

        let configURL = ExceptionsConfigurationStore.configurationFileURL()
        NSWorkspace.shared.activateFileViewerSelecting([configURL])
        view.window?.close()
    }

    /// Selects and opens the entry `bundleIdentifier` follows: its own, else that of the pattern
    /// covering it, else a new entry for it. Unless config.json can't be read (see
    /// `loadConfiguration`), or a sheet is open already.
    func editEntry(appliedTo bundleIdentifier: String) {
        // (`view` first: it loads the view, and with it the Add button.)
        guard let window = view.window, window.attachedSheet == nil, addButton.isEnabled else { return }
        editEntry(for: ExceptionsPreferencesEntry.entry(appliedTo: bundleIdentifier, in: entries)?.bundleIdentifier ?? bundleIdentifier)
    }

    /// Opens the entry for `pattern`, or a new one. A new entry is saved only when its sheet is:
    /// exceptions apply at once, and an empty entry for an app that a pattern covers would drop the
    /// pattern's exceptions while they're being chosen.
    private func editEntry(for pattern: String) {
        if let row = selectEntry(withBundleIdentifier: pattern) {
            editException(at: row)
        } else {
            editException(ExceptionsPreferencesEntry(rule: ApplicationExceptionRule(bundleIdentifier: pattern)))
        }
    }

    private func editException(at row: Int) {
        guard row >= 0, row < entries.count else { return }
        editException(entries[row])
    }

    /// Opens the sheet that edits `entry`, which saves it in place of any entry with its bundle
    /// identifier.
    private func editException(_ entry: ExceptionsPreferencesEntry) {
        guard let window = view.window else { return }

        let editVC = ExceptionRuleEditViewController(
            entry: entry,
            otherBundleIdentifiers: Set(entries.map(\.bundleIdentifier)).subtracting([entry.bundleIdentifier])
        )
        editVC.onSave = { [weak self] updatedEntry in
            guard let self = self else { return }
            // By bundle identifier, as the entries may have been reloaded while the sheet was open.
            self.entries.removeAll { $0.bundleIdentifier == entry.bundleIdentifier }
            self.entries.append(updatedEntry)
            self.commitEntries()
            self.selectEntry(withBundleIdentifier: updatedEntry.bundleIdentifier)
        }

        let sheet = NSWindow(contentViewController: editVC)
        sheet.styleMask = [.titled, .closable]
        sheet.title = "Edit Exception"
        if let screen = window.screen {
            let maxHeight = screen.visibleFrame.height - PreferencesWindowController.sheetToolbarAllowance
            editVC.view.heightAnchor.constraint(lessThanOrEqualToConstant: maxHeight).isActive = true
        }
        sheet.setContentSize(editVC.view.fittingSize)

        window.beginSheet(sheet) { _ in }
    }

    // MARK: - NSTableViewDataSource

    func numberOfRows(in tableView: NSTableView) -> Int {
        entries.count
    }

    // MARK: - NSTableViewDelegate

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        let entry = entries[row]

        switch tableColumn?.identifier.rawValue {
        case "bundleId":
            return makeBundleIdCell(for: entry)
        case "exceptions":
            return makeExceptionsCell(for: entry)
        default:
            return nil
        }
    }

    private func makeBundleIdCell(for entry: ExceptionsPreferencesEntry) -> NSView {
        let cell = NSTableCellView()

        let imageView = NSImageView(image: ExceptionAppIcon.image(forBundleIdentifier: entry.bundleIdentifier, size: 16))
        imageView.translatesAutoresizingMaskIntoConstraints = false

        let textField = NSTextField(labelWithString: entry.bundleIdentifier)
        textField.font = NSFont.systemFont(ofSize: 12)
        textField.lineBreakMode = .byTruncatingMiddle
        textField.translatesAutoresizingMaskIntoConstraints = false

        cell.addSubview(imageView)
        cell.addSubview(textField)
        cell.imageView = imageView
        cell.textField = textField

        NSLayoutConstraint.activate([
            imageView.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
            imageView.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            imageView.widthAnchor.constraint(equalToConstant: 16),
            imageView.heightAnchor.constraint(equalToConstant: 16),

            textField.leadingAnchor.constraint(equalTo: imageView.trailingAnchor, constant: 6),
            textField.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
            textField.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])

        return cell
    }

    private func makeExceptionsCell(for entry: ExceptionsPreferencesEntry) -> NSView {
        let cell = NSTableCellView()

        let textField = NSTextField(labelWithString: entry.summary)
        textField.font = NSFont.systemFont(ofSize: 11)
        textField.textColor = .secondaryLabelColor
        textField.lineBreakMode = .byTruncatingTail
        textField.translatesAutoresizingMaskIntoConstraints = false

        cell.addSubview(textField)
        cell.textField = textField

        NSLayoutConstraint.activate([
            textField.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 4),
            textField.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -4),
            textField.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])

        return cell
    }
    // Handle double-click
    override func viewDidAppear() {
        super.viewDidAppear()
        tableView.target = self
        tableView.doubleAction = #selector(tableViewDoubleClicked)
    }

    @objc private func tableViewDoubleClicked() {
        let row = tableView.clickedRow
        guard row >= 0 else { return }
        editException(at: row)
    }
}

extension ExceptionsPreferencesViewController: ReloadablePreferencesPane {
    /// Re-read config.json so reopening Preferences reflects external edits instead of saving
    /// stale in-memory entries back over them. No-op until the table has loaded; the initial
    /// load happens in viewDidLoad.
    func reloadFromDisk() {
        guard isViewLoaded else { return }
        loadConfiguration()
    }
}

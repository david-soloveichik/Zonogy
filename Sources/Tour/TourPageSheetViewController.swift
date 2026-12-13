/// A tour page shown in a sheet, with Done: Preferences > General shows the tour's Finish setting up page this way.
/// The page polls while the sheet is open, so its check marks and crosses follow System Settings.
import AppKit

final class TourPageSheetViewController: NSViewController {
    /// Narrower than the tour, so the sheet fits within the Preferences window.
    private static let pageWidth: CGFloat = 500
    private static let margin: CGFloat = 20

    private let page: TourPage
    private var pageView: TourPageView?

    init(page: TourPage) {
        self.page = page
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func loadView() {
        let pageView = TourPageView(page: page, width: Self.pageWidth)
        let doneButton = NSButton(title: "Done", target: self, action: #selector(done))
        doneButton.bezelStyle = .rounded
        doneButton.keyEquivalent = "\r"

        let view = NSView()
        for subview in [pageView, doneButton] {
            subview.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(subview)
        }
        NSLayoutConstraint.activate([
            pageView.topAnchor.constraint(equalTo: view.topAnchor, constant: Self.margin),
            pageView.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: Self.margin),
            pageView.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -Self.margin),
            doneButton.topAnchor.constraint(equalTo: pageView.bottomAnchor, constant: Self.margin),
            doneButton.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -Self.margin),
            doneButton.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -Self.margin),
            doneButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 90),
        ])
        self.view = view
        self.pageView = pageView
    }

    override func viewWillAppear() {
        super.viewWillAppear()
        pageView?.startPolling()
    }

    override func viewDidDisappear() {
        super.viewDidDisappear()
        pageView?.stopPolling()
    }

    @objc private func done() {
        dismiss(self)
    }
}

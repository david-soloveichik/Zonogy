/// Displays the main list's rows (launch items and windows) with selection support

import Foundation
import SwiftUI

struct LauncherRowListView: View {
    let rows: [LauncherRow]
    /// What is typed, whose matching characters each title underlines; empty underlines nothing.
    let query: String
    @Binding var selectedRowID: LauncherRow.ID?
    let onOpenSelected: () -> Void
    var windowCountsByBundleIdentifier: [String: Int] = [:]
    var runningBundleIdentifiers: Set<String> = []
    var appsWithDefaultWindowInZoneBundleIdentifiers: Set<String> = []
    /// When true, application rows replace their `[count >]` chevron with a non-interactive
    /// "+" badge; clicking such a row opens a new window of the app instead of the default action.
    var isOptionHeld: Bool = false
    /// Drills into the selected app's window list.
    var onExpandSelected: (() -> Void)?
    let onBeginDrag: (LauncherDragPayload) -> Void
    @State private var chevronHoveredID: LauncherRow.ID?
    @State private var skipNextScrollToSelected = false

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(rows) { row in
                        Group {
                            switch row {
                            case .item(let item):
                                itemRow(item, id: row.id)
                            case .window(let window, let app):
                                LauncherRowView(
                                    iconItem: app,
                                    title: window.title,
                                    query: query,
                                    detail: app.displayName,
                                    isSelected: row.id == selectedRowID,
                                    showsWindowGlyph: window.isPlacedInZone
                                )
                                // Drags its window as a row of an app's window list does.
                                .overlay(interactions(for: row.id, dragPayload: .managedWindow(window, appURL: nil)))
                            }
                        }
                        .id(row.id)
                    }
                }
                .padding(8)
                .background(OverlayScrollBars())
            }
            .scrollIndicators(.never)  // OverlayScrollBars supplies the scroll bar
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(.ultraThinMaterial)
            )
            .onChange(of: selectedRowID) { _, newValue in
                guard let newValue else { return }
                if skipNextScrollToSelected {
                    skipNextScrollToSelected = false
                    return
                }
                withAnimation(.easeOut(duration: 0.12)) {
                    proxy.scrollTo(newValue, anchor: nil)
                }
            }
        }
    }

    @ViewBuilder
    private func itemRow(_ item: LaunchItem, id: LauncherRow.ID) -> some View {
        let bundleId = ApplicationIdentity.bundleIdentifier(forApplicationURL: item.url)
        let isRunning = bundleId.map { runningBundleIdentifiers.contains($0) } ?? false
        let hasDefaultWindowInZone = bundleId.map { appsWithDefaultWindowInZoneBundleIdentifiers.contains($0) } ?? false
        let isAppRow = item.kind == .application
        let showsNewWindowAffordance = isOptionHeld && isAppRow
        LauncherRowView(
            iconItem: item,
            title: item.displayName,
            query: query,
            isSelected: id == selectedRowID,
            isRunning: isRunning,
            showsWindowGlyph: hasDefaultWindowInZone
        )
        .overlay(
            interactions(
                for: id,
                dragPayload: isAppRow ? .application(item) : .launchableItem(item),
                // In Option mode, the chevron is replaced by a non-interactive
                // badge — the whole row is clickable, including the trailing region.
                dragExclusionTrailingWidth: (isRunning && !showsNewWindowAffordance) ? 30 : 0
            )
        )
        .overlay(alignment: .trailing) {
            if showsNewWindowAffordance {
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Color.green)
                    .padding(.trailing, 10)
                    .allowsHitTesting(false)
                    .accessibilityLabel("New window")
            } else if isRunning {
                HStack(spacing: 2) {
                    if let bundleId,
                       let count = windowCountsByBundleIdentifier[bundleId],
                       count > 0 {
                        Text("\(count)")
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                    }
                    Button {
                        selectedRowID = id
                        onExpandSelected?()
                    } label: {
                        Image(systemName: "chevron.right")
                    }
                    .buttonStyle(ChevronButtonStyle(isHovered: chevronHoveredID == id))
                }
                .padding(.trailing, 6)
                .onHover { hovering in
                    if hovering {
                        chevronHoveredID = id
                        if selectedRowID != id {
                            select(id)
                        }
                    } else if chevronHoveredID == id {
                        chevronHoveredID = nil
                    }
                }
            }
        }
    }

    /// The hover, click, and drag handling laid over a row.
    private func interactions(
        for id: LauncherRow.ID,
        dragPayload: LauncherDragPayload,
        dragExclusionTrailingWidth: CGFloat = 0
    ) -> some View {
        RowInteractionCaptureView(
            onClick: {
                select(id)
                onOpenSelected()
            },
            onMouseMove: {
                guard selectedRowID != id else { return }
                select(id)
            },
            onDragStart: {
                select(id)
                onBeginDrag(dragPayload)
            },
            dragExclusionTrailingWidth: dragExclusionTrailingWidth
        )
    }

    /// Selects the row under the pointer, which is in view already.
    private func select(_ id: LauncherRow.ID) {
        skipNextScrollToSelected = true
        selectedRowID = id
    }
}

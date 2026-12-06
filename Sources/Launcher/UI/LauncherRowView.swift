/// Renders a single main-list row (icon + title) including selected state styling

import AppKit
import SwiftUI

struct LauncherRowView: View {
    /// The launch item whose icon leads the row: the row's own item, or a window's app.
    let iconItem: LaunchItem
    let title: String
    /// Shown at the trailing edge: a window's app name.
    var detail: String?
    let isSelected: Bool
    var isRunning: Bool = false
    var showsWindowGlyph: Bool = false

    @State private var loadedIcon: NSImage?

    private var displayIcon: NSImage? {
        loadedIcon ?? iconItem.icon
    }

    var body: some View {
        HStack(spacing: 8) {
            // Running indicator dot
            Circle()
                .fill(Color.secondary)
                .frame(width: 4, height: 4)
                .opacity(isRunning ? 1 : 0)

            if let icon = displayIcon {
                Image(nsImage: icon)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 22, height: 22)
                    .cornerRadius(4)
            } else {
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(.quaternary)
                    .frame(width: 22, height: 22)
            }

            Text(title)
                .font(.system(size: 14, weight: .regular))
                .lineLimit(1)
                .truncationMode(.middle)

            if showsWindowGlyph {
                WindowIndicatorGlyphView(isVisible: true)
            }

            Spacer(minLength: 0)

            if let detail {
                // A long title gives way before the detail does
                Text(detail)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .layoutPriority(1)
                    .padding(.trailing, 4)
            }
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 8)
        .background {
            if isSelected {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.accentColor.opacity(0.22))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Color.accentColor.opacity(0.28), lineWidth: 1)
                    )
            }
        }
        .onAppear {
            if loadedIcon == nil && iconItem.icon == nil {
                loadedIcon = LauncherAppCache.shared.icon(for: iconItem.url)
            }
        }
    }
}

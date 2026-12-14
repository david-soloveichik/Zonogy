/// Renders a Launcher row's title on one line, underlining the characters that match what is typed.

import SwiftUI

struct LauncherTitleView: View {
    let title: String
    /// What is typed; empty underlines nothing.
    let query: String

    var body: some View {
        Text(underlinedTitle)
            .font(.system(size: 14, weight: .regular))
            .lineLimit(1)
            .truncationMode(.middle)
    }

    private var underlinedTitle: AttributedString {
        var text = AttributedString(title)
        let matchedOffsets = SubsequenceMatcher.scoreMatch(query: query, candidate: title).matchedOffsets
        for run in matchedOffsets.rangeView {
            let start = text.characters.index(text.startIndex, offsetBy: run.lowerBound)
            let end = text.characters.index(start, offsetBy: run.count)
            text[start..<end].underlineStyle = .single
        }
        return text
    }
}

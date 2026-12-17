import AppKit

/// Parses pasteboard content from external drag-and-drop gestures into normalized URL payloads.
struct ExternalDropItem: Hashable {
    let url: URL
}

struct ExternalDropPayload {
    let items: [ExternalDropItem]

    var isEmpty: Bool { items.isEmpty }
}

enum ExternalDropParser {
    static let registeredPasteboardTypes: [NSPasteboard.PasteboardType] = [
        .fileURL,
        .URL,
        .string
    ]

    static func canAccept(_ pasteboard: NSPasteboard) -> Bool {
        canAccept(pasteboard, types: pasteboard.types ?? [])
    }

    /// Like `canAccept`, but nil while the pasteboard is still empty: a drag source can change the
    /// drag pasteboard before its content lands. Judged from a single read of the types.
    static func acceptance(of pasteboard: NSPasteboard) -> Bool? {
        guard let types = pasteboard.types, !types.isEmpty else {
            return nil
        }
        return canAccept(pasteboard, types: types)
    }

    private static func canAccept(_ pasteboard: NSPasteboard, types: [NSPasteboard.PasteboardType]) -> Bool {
        if types.contains(.fileURL) || types.contains(.URL) {
            return true
        }
        return types.contains(.string) && !textURLs(in: pasteboard).isEmpty
    }

    static func canAccept(_ draggingInfo: NSDraggingInfo) -> Bool {
        canAccept(draggingInfo.draggingPasteboard)
    }

    static func payload(from pasteboard: NSPasteboard) -> ExternalDropPayload? {
        let urls = (pasteboard.readObjects(forClasses: [NSURL.self], options: [
            .urlReadingFileURLsOnly: false
        ]) as? [URL]) ?? []

        let unique = uniqueNormalized(urls + textURLs(in: pasteboard))
        guard !unique.isEmpty else {
            return nil
        }

        let items = unique.map { ExternalDropItem(url: $0) }
        return ExternalDropPayload(items: items)
    }

    static func payload(from draggingInfo: NSDraggingInfo) -> ExternalDropPayload? {
        payload(from: draggingInfo.draggingPasteboard)
    }

    /// The launchable URLs that items without a URL carry as text, read item by item: the
    /// pasteboard's own text joins every item's, so several links would parse as one bogus URL.
    private static func textURLs(in pasteboard: NSPasteboard) -> [URL] {
        (pasteboard.pasteboardItems ?? []).compactMap { item in
            guard item.availableType(from: [.fileURL, .URL]) == nil else {
                return nil
            }
            return item.string(forType: .string).flatMap { parseLaunchableURL(from: $0) }
        }
    }

    private static func parseURL(from rawValue: String) -> URL? {
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        return URL(string: trimmed)
    }

    private static func parseLaunchableURL(from rawValue: String) -> URL? {
        guard let url = parseURL(from: rawValue) else {
            return nil
        }
        guard canOpen(url) else {
            return nil
        }
        return url
    }

    private static func canOpen(_ url: URL) -> Bool {
        if url.isFileURL {
            return true
        }
        return NSWorkspace.shared.urlForApplication(toOpen: url) != nil
    }

    private static func uniqueNormalized(_ urls: [URL]) -> [URL] {
        var seen: Set<URL> = []
        var result: [URL] = []

        for url in urls {
            if seen.insert(url).inserted {
                result.append(url)
            }
        }

        return result
    }
}

import Foundation

/// Asks the window server which window another window is attached to. AppKit child windows,
/// popovers and sheets report their parent while it is on screen. Accessibility can leave
/// popovers out of an application's window list; the window server still knows their window.
/// The private SkyLight calls are looked up by name: if a macOS release drops them, every window
/// reads as unattached and callers keep their behavior for independent windows.
enum WindowServerWindowParents {
    private typealias MainConnectionID = @convention(c) () -> Int32
    private typealias QueryWindows = @convention(c) (Int32, CFArray, UInt32) -> Unmanaged<CFTypeRef>?
    private typealias QueryResultCopyWindows = @convention(c) (CFTypeRef) -> Unmanaged<CFTypeRef>?
    private typealias IteratorAdvance = @convention(c) (CFTypeRef) -> Bool
    private typealias IteratorGetParentID = @convention(c) (CFTypeRef) -> UInt32

    private struct Symbols {
        let mainConnectionID: MainConnectionID
        let queryWindows: QueryWindows
        let queryResultCopyWindows: QueryResultCopyWindows
        let iteratorAdvance: IteratorAdvance
        let iteratorGetParentID: IteratorGetParentID
    }

    private static let symbols: Symbols? = {
        guard let skyLight = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
              let mainConnectionID = dlsym(skyLight, "SLSMainConnectionID"),
              let queryWindows = dlsym(skyLight, "SLSWindowQueryWindows"),
              let queryResultCopyWindows = dlsym(skyLight, "SLSWindowQueryResultCopyWindows"),
              let iteratorAdvance = dlsym(skyLight, "SLSWindowIteratorAdvance"),
              let iteratorGetParentID = dlsym(skyLight, "SLSWindowIteratorGetParentID") else {
            Logger.error("Window parent queries unavailable; attached windows count as independent windows")
            return nil
        }
        return Symbols(
            mainConnectionID: unsafeBitCast(mainConnectionID, to: MainConnectionID.self),
            queryWindows: unsafeBitCast(queryWindows, to: QueryWindows.self),
            queryResultCopyWindows: unsafeBitCast(queryResultCopyWindows, to: QueryResultCopyWindows.self),
            iteratorAdvance: unsafeBitCast(iteratorAdvance, to: IteratorAdvance.self),
            iteratorGetParentID: unsafeBitCast(iteratorGetParentID, to: IteratorGetParentID.self)
        )
    }()

    /// The window `windowNumber` is attached to, or nil when it has none, no longer exists, or the
    /// query is unavailable.
    static func parentWindowNumber(of windowNumber: Int) -> Int? {
        guard let symbols,
              let query = symbols.queryWindows(symbols.mainConnectionID(), [windowNumber] as CFArray, 0)?.takeRetainedValue(),
              let windows = symbols.queryResultCopyWindows(query)?.takeRetainedValue(),
              symbols.iteratorAdvance(windows) else {
            return nil
        }
        let parent = symbols.iteratorGetParentID(windows)
        return parent == 0 ? nil : Int(parent)
    }
}

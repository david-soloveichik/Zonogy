import Foundation
import ApplicationServices

/// One on-screen window as reported by the WindowServer.
struct WindowServerWindowRow {
    let windowNumber: Int
    let ownerPid: pid_t
    let layer: Int
    let alpha: CGFloat
    /// Bounds in global screen coordinates (y:0 at the primary screen's top-left).
    let frame: CGRect
}

/// Lightweight helpers for querying the WindowServer's window list.
enum WindowServerWindowList {
    /// Returns on-screen windows ordered front-to-back with the attributes needed for
    /// z-order/overlap policies (excluding desktop elements), or nil if the list cannot be read.
    static func onScreenWindowRowsFrontToBack() -> [WindowServerWindowRow]? {
        guard let windowList = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }

        var rows: [WindowServerWindowRow] = []
        rows.reserveCapacity(windowList.count)
        for windowInfo in windowList {
            guard let windowNumber = (windowInfo[kCGWindowNumber as String] as? NSNumber)?.intValue,
                  let ownerPid = pid(from: windowInfo),
                  let boundsDict = windowInfo[kCGWindowBounds as String] as? NSDictionary,
                  let frame = CGRect(dictionaryRepresentation: boundsDict) else {
                continue
            }
            let layer = (windowInfo[kCGWindowLayer as String] as? NSNumber)?.intValue ?? 0
            let alpha = (windowInfo[kCGWindowAlpha as String] as? NSNumber).map { CGFloat($0.doubleValue) } ?? 1
            rows.append(WindowServerWindowRow(
                windowNumber: windowNumber,
                ownerPid: ownerPid,
                layer: layer,
                alpha: alpha,
                frame: frame
            ))
        }

        return rows
    }

    /// Returns on-screen CG window numbers ordered front-to-back, or nil if the list cannot be read.
    static func onScreenWindowNumbersFrontToBack() -> [Int]? {
        guard let windowList = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }

        var windowNumbers: [Int] = []
        windowNumbers.reserveCapacity(windowList.count)
        for windowInfo in windowList {
            if let windowNumber = windowInfo[kCGWindowNumber as String] as? Int {
                windowNumbers.append(windowNumber)
                continue
            }
            if let windowNumber = windowInfo[kCGWindowNumber as String] as? NSNumber {
                windowNumbers.append(windowNumber.intValue)
                continue
            }
        }

        return windowNumbers
    }

    /// Returns whether a window with the given owner pid and CG window number is currently
    /// known to WindowServer, or nil when the window list itself cannot be read. Uses the same
    /// option set as destroyed-window pruning so both code paths agree on window existence.
    static func containsWindow(pid: pid_t, cgWindowId: Int) -> Bool? {
        guard let windowList = CGWindowListCopyWindowInfo([.excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }

        for windowInfo in windowList {
            guard Self.pid(from: windowInfo) == pid else {
                continue
            }
            if let number = windowInfo[kCGWindowNumber as String] as? Int, number == cgWindowId {
                return true
            }
            if let number = windowInfo[kCGWindowNumber as String] as? NSNumber, number.intValue == cgWindowId {
                return true
            }
        }

        return false
    }

    /// Returns a window's live WindowServer bounds in global screen coordinates, or nil if
    /// the window is unavailable or belongs to a different owner pid.
    static func frame(for cgWindowId: Int, ownerPid: pid_t? = nil) -> CGRect? {
        guard let first = info(for: cgWindowId) else {
            return nil
        }

        if let ownerPid {
            guard let actualOwnerPid = pid(from: first),
                  actualOwnerPid == ownerPid else {
                return nil
            }
        }

        guard let boundsDict = first[kCGWindowBounds as String] as? NSDictionary,
              let rect = CGRect(dictionaryRepresentation: boundsDict) else {
            return nil
        }

        // CGWindow bounds are already in screen/global coordinates with y:0 at top-left.
        return rect
    }

    /// Returns the pid of the application owning a window, or nil if the window is unavailable.
    static func ownerPid(of cgWindowId: Int) -> pid_t? {
        info(for: cgWindowId).flatMap(pid(from:))
    }

    private static func info(for cgWindowId: Int) -> [String: Any]? {
        (CGWindowListCopyWindowInfo([.optionIncludingWindow], CGWindowID(cgWindowId)) as? [[String: Any]])?.first
    }

    /// Returns the WindowServer sizes of the given windows, by CG window number, whether or not
    /// they are on screen: a minimized window keeps its size (while `frame(for:)` finds only a
    /// window on screen). A window the server does not know is absent.
    static func sizes(of cgWindowIds: [Int]) -> [Int: CGSize] {
        let values = cgWindowIds.map { UnsafeRawPointer(bitPattern: $0) }
        let windowList: [[String: Any]]? = values.withUnsafeBufferPointer { buffer in
            // The array holds the window numbers themselves, as pointer-sized values.
            guard let numbers = CFArrayCreate(
                kCFAllocatorDefault,
                UnsafeMutablePointer(mutating: buffer.baseAddress),
                buffer.count,
                nil
            ) else {
                return nil
            }
            return CGWindowListCreateDescriptionFromArray(numbers) as? [[String: Any]]
        }

        var sizes: [Int: CGSize] = [:]
        for windowInfo in windowList ?? [] {
            guard let number = (windowInfo[kCGWindowNumber as String] as? NSNumber)?.intValue,
                  let boundsDict = windowInfo[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDict) else {
                continue
            }
            sizes[number] = bounds.size
        }
        return sizes
    }

    private static func pid(from windowInfo: [String: Any]) -> pid_t? {
        if let ownerPID = windowInfo[kCGWindowOwnerPID as String] as? Int32 {
            return ownerPID
        }
        if let ownerPID = windowInfo[kCGWindowOwnerPID as String] as? Int {
            return pid_t(ownerPID)
        }
        if let ownerPID = windowInfo[kCGWindowOwnerPID as String] as? NSNumber {
            return ownerPID.int32Value
        }
        return nil
    }
}

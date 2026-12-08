import AppKit
import ApplicationServices
import Foundation
import OSLog

// Bridge to the private AX API that reveals a window's CGWindowID. There is no public
// Accessibility attribute that exposes this identifier, so we must rely on this symbol.
// Lives here (next to the timing wrapper) because `AXCall.getWindow` is the only intended
// caller — direct callers should use the wrapper to pick up slow-call instrumentation.
@_silgen_name("_AXUIElementGetWindow")
private func _AXUIElementGetWindow(_ element: AXUIElement, _ windowID: UnsafeMutablePointer<CGWindowID>) -> AXError

/// Times synchronous Accessibility API calls and logs anything that takes longer
/// than `thresholdSeconds`.
///
/// Each wrapped function performs IPC to the target application and runs
/// synchronously on the calling thread. When the target app is slow to respond
/// the call blocks for hundreds of milliseconds; on the main thread that surfaces
/// as a freeze, on a background queue (e.g. live-resize AX writes) it shows up as
/// stalled UI updates. We log both — the `thread=` tag distinguishes them.
///
/// Each slow call is a `Logger.keep` line in the `SlowAX` category (tagged `[SLOW-AX]`),
/// which macOS persists for days so the calls can be counted over time. It includes the
/// call name, attribute/action, duration, AX status, target pid, bundle ID, and the thread
/// the call ran on. The detail strings are built only for slow calls or active signposts,
/// keeping the per-call overhead of the wrappers to two clock readings and a pid lookup.
///
/// A call that fails slowly with `.cannotComplete` marks its application unavailable (see
/// `AXUnavailableApps`): until the application answers again, calls to it return
/// `.cannotComplete` at once instead of each waiting out the timeout
/// (`setAttributeEvenIfUnavailable` then sends its request anyway, without waiting).
///
/// `AXCall` also hosts small shared helpers: AX value decoding (e.g. element arrays), so call
/// sites pair the instrumented calls with one canonical way to interpret results, and
/// `withoutWaiting`, for requests that must not wait for the application's answer.
enum AXCall {
    /// Calls slower than this are logged. Anything below is silent.
    static var thresholdSeconds: TimeInterval = 0.1

    /// The persisted log category holding one line per slow call.
    static let slowCallCategory = "SlowAX"

    /// Runs `requests` to `element` without waiting for the application's answers: each request is
    /// sent but returns within about 1 ms, answered or not (unanswered, with `.cannotComplete`, too
    /// soon to count as slow). That is best effort: nothing confirms that the application handles
    /// the requests.
    static func withoutWaiting(for element: AXUIElement, _ requests: () -> Void) {
        AXUIElementSetMessagingTimeout(element, 0.001)
        requests()
        AXUIElementSetMessagingTimeout(element, 0)  // back to the global timeout
    }

    /// Decode an attribute value expected to hold an array of AX elements (e.g. kAXWindows,
    /// kAXChildren). Bridged NSArray and raw CFArray representations are toll-free bridged, so
    /// one CFArray walk covers both; each entry is type-checked (a Swift `as? [AXUIElement]`
    /// cast would not check CF element types) and non-element entries are skipped. Returns nil
    /// when the value is not an array at all, so callers can tell a malformed value from an
    /// empty list.
    static func elementArray(from value: CFTypeRef) -> [AXUIElement]? {
        guard CFGetTypeID(value) == CFArrayGetTypeID() else {
            return nil
        }
        let array = unsafeBitCast(value, to: CFArray.self)
        return (0..<CFArrayGetCount(array)).compactMap { index in
            let item = unsafeBitCast(CFArrayGetValueAtIndex(array, index), to: CFTypeRef.self)
            guard CFGetTypeID(item) == AXUIElementGetTypeID() else {
                return nil
            }
            return unsafeBitCast(item, to: AXUIElement.self)
        }
    }

    @discardableResult
    static func copyAttribute(
        _ element: AXUIElement,
        _ attribute: CFString,
        _ value: UnsafeMutablePointer<CFTypeRef?>
    ) -> AXError {
        guard !isUnavailable(element) else { return .cannotComplete }
        let start = DispatchTime.now()
        let interval = beginAXInterval("AXCopyAttribute", detail: attribute as String)
        let status = AXUIElementCopyAttributeValue(element, attribute, value)
        endAXInterval("AXCopyAttribute", interval, status: status)
        report(start: start, function: "AXUIElementCopyAttributeValue", detail: attribute as String, element: element, status: status)
        return status
    }

    @discardableResult
    static func copyMultipleAttributes(
        _ element: AXUIElement,
        _ attributes: CFArray,
        _ options: AXCopyMultipleAttributeOptions,
        _ values: UnsafeMutablePointer<CFArray?>
    ) -> AXError {
        guard !isUnavailable(element) else { return .cannotComplete }
        let start = DispatchTime.now()
        let interval = beginAXInterval(
            "AXCopyMultipleAttributes",
            detail: ((attributes as? [String]) ?? []).joined(separator: ",")
        )
        let status = AXUIElementCopyMultipleAttributeValues(element, attributes, options, values)
        endAXInterval("AXCopyMultipleAttributes", interval, status: status)
        report(
            start: start,
            function: "AXUIElementCopyMultipleAttributeValues",
            detail: ((attributes as? [String]) ?? []).joined(separator: ","),
            element: element,
            status: status
        )
        return status
    }

    @discardableResult
    static func setAttribute(
        _ element: AXUIElement,
        _ attribute: CFString,
        _ value: CFTypeRef
    ) -> AXError {
        guard !isUnavailable(element) else { return .cannotComplete }
        let start = DispatchTime.now()
        let interval = beginAXInterval("AXSetAttribute", detail: attribute as String)
        let status = AXUIElementSetAttributeValue(element, attribute, value)
        endAXInterval("AXSetAttribute", interval, status: status)
        report(start: start, function: "AXUIElementSetAttributeValue", detail: attribute as String, element: element, status: status)
        return status
    }

    /// `setAttribute` for a request that must reach the application even while it is marked
    /// unavailable: a request that fails with `.cannotComplete` (refused because the application is
    /// marked, or timed out) is sent again without waiting for the answer (see `withoutWaiting`),
    /// and nil is returned, since its outcome is unknown. The request may reach the application
    /// twice, so it must be one that is harmless to repeat, such as setting a state.
    @discardableResult
    static func setAttributeEvenIfUnavailable(
        _ element: AXUIElement,
        _ attribute: CFString,
        _ value: CFTypeRef
    ) -> AXError? {
        let status = setAttribute(element, attribute, value)
        guard status == .cannotComplete else {
            return status
        }
        withoutWaiting(for: element) {
            _ = AXUIElementSetAttributeValue(element, attribute, value)
        }
        return nil
    }

    @discardableResult
    static func performAction(
        _ element: AXUIElement,
        _ action: CFString
    ) -> AXError {
        guard !isUnavailable(element) else { return .cannotComplete }
        let start = DispatchTime.now()
        let interval = beginAXInterval("AXPerformAction", detail: action as String)
        let status = AXUIElementPerformAction(element, action)
        endAXInterval("AXPerformAction", interval, status: status)
        report(start: start, function: "AXUIElementPerformAction", detail: action as String, element: element, status: status)
        return status
    }

    @discardableResult
    static func copyElementAtPosition(
        _ application: AXUIElement,
        _ x: Float,
        _ y: Float,
        _ element: UnsafeMutablePointer<AXUIElement?>
    ) -> AXError {
        guard !isUnavailable(application) else { return .cannotComplete }
        let start = DispatchTime.now()
        let interval = beginAXInterval("AXElementAtPosition", detail: "(\(x), \(y))")
        let status = AXUIElementCopyElementAtPosition(application, x, y, element)
        endAXInterval("AXElementAtPosition", interval, status: status)
        // Hit-tests are commonly issued against the system-wide element, which has no
        // useful pid of its own. When the call returned an element, prefer that — it
        // identifies the actual app whose AX server we just waited on.
        let reportingElement = element.pointee ?? application
        report(start: start, function: "AXUIElementCopyElementAtPosition", detail: "(\(x), \(y))", element: reportingElement, status: status)
        return status
    }

    @discardableResult
    static func isAttributeSettable(
        _ element: AXUIElement,
        _ attribute: CFString,
        _ settable: UnsafeMutablePointer<DarwinBoolean>
    ) -> AXError {
        guard !isUnavailable(element) else { return .cannotComplete }
        let start = DispatchTime.now()
        let interval = beginAXInterval("AXIsAttributeSettable", detail: attribute as String)
        let status = AXUIElementIsAttributeSettable(element, attribute, settable)
        endAXInterval("AXIsAttributeSettable", interval, status: status)
        report(start: start, function: "AXUIElementIsAttributeSettable", detail: attribute as String, element: element, status: status)
        return status
    }

    @discardableResult
    static func getWindow(
        _ element: AXUIElement,
        _ windowID: UnsafeMutablePointer<CGWindowID>
    ) -> AXError {
        guard !isUnavailable(element) else { return .cannotComplete }
        let start = DispatchTime.now()
        let interval = beginAXInterval("AXGetWindowID", detail: nil)
        let status = _AXUIElementGetWindow(element, windowID)
        endAXInterval("AXGetWindowID", interval, status: status)
        report(start: start, function: "_AXUIElementGetWindow", detail: nil, element: element, status: status)
        return status
    }

    @discardableResult
    static func createObserver(
        _ application: pid_t,
        _ callback: AXObserverCallback,
        _ observer: UnsafeMutablePointer<AXObserver?>
    ) -> AXError {
        guard !AXUnavailableApps.contains(application) else { return .cannotComplete }
        let start = DispatchTime.now()
        let interval = beginAXInterval("AXCreateObserver", detail: "pid=\(application)")
        let status = AXObserverCreate(application, callback, observer)
        endAXInterval("AXCreateObserver", interval, status: status)
        report(start: start, function: "AXObserverCreate", detail: nil, pid: application, status: status)
        return status
    }

    @discardableResult
    static func addObserverNotification(
        _ observer: AXObserver,
        _ element: AXUIElement,
        _ notification: CFString,
        _ refcon: UnsafeMutableRawPointer?
    ) -> AXError {
        guard !isUnavailable(element) else { return .cannotComplete }
        let start = DispatchTime.now()
        let interval = beginAXInterval("AXAddObserverNotification", detail: notification as String)
        let status = AXObserverAddNotification(observer, element, notification, refcon)
        endAXInterval("AXAddObserverNotification", interval, status: status)
        report(start: start, function: "AXObserverAddNotification", detail: notification as String, element: element, status: status)
        return status
    }

    @discardableResult
    static func removeObserverNotification(
        _ observer: AXObserver,
        _ element: AXUIElement,
        _ notification: CFString
    ) -> AXError {
        guard !isUnavailable(element) else { return .cannotComplete }
        let start = DispatchTime.now()
        let interval = beginAXInterval("AXRemoveObserverNotification", detail: notification as String)
        let status = AXObserverRemoveNotification(observer, element, notification)
        endAXInterval("AXRemoveObserverNotification", interval, status: status)
        report(start: start, function: "AXObserverRemoveNotification", detail: notification as String, element: element, status: status)
        return status
    }

    /// Whether `element` belongs to an application that `AXUnavailableApps` has marked.
    private static func isUnavailable(_ element: AXUIElement) -> Bool {
        var pid: pid_t = 0
        return AXUIElementGetPid(element, &pid) == .success && AXUnavailableApps.contains(pid)
    }

    private static func beginAXInterval(_ name: StaticString, detail: @autoclosure () -> String?) -> OSSignpostIntervalState? {
        let signposter = ZonogySignposts.pointsOfInterest
        guard signposter.isEnabled else { return nil }
        let detailText = detail() ?? "none"
        return signposter.beginInterval(name, "detail=\(detailText, privacy: .public)")
    }

    private static func endAXInterval(_ name: StaticString, _ state: OSSignpostIntervalState?, status: AXError) {
        guard let state else { return }
        ZonogySignposts.pointsOfInterest.endInterval(
            name,
            state,
            "status=\(status.logDescription, privacy: .public)"
        )
    }

    private static func report(
        start: DispatchTime,
        function: String,
        detail: @autoclosure () -> String?,
        element: AXUIElement,
        status: AXError
    ) {
        let elapsedNs = DispatchTime.now().uptimeNanoseconds &- start.uptimeNanoseconds
        let durationSeconds = Double(elapsedNs) / 1_000_000_000
        guard durationSeconds >= thresholdSeconds else { return }

        var pid: pid_t = 0
        if AXUIElementGetPid(element, &pid) == .success, pid > 0 {
            reportSlowCall(function: function, detail: detail(), durationSeconds: durationSeconds, pid: pid, status: status)
        } else {
            logSlowCall(function: function, detail: detail(), durationSeconds: durationSeconds, appComponent: "pid=unknown bundle=unknown", status: status)
        }
    }

    private static func report(
        start: DispatchTime,
        function: String,
        detail: @autoclosure () -> String?,
        pid: pid_t,
        status: AXError
    ) {
        let elapsedNs = DispatchTime.now().uptimeNanoseconds &- start.uptimeNanoseconds
        let durationSeconds = Double(elapsedNs) / 1_000_000_000
        guard durationSeconds >= thresholdSeconds else { return }
        reportSlowCall(function: function, detail: detail(), durationSeconds: durationSeconds, pid: pid, status: status)
    }

    /// Logs a slow call to `pid`. A slow `.cannotComplete` also marks the application unavailable.
    private static func reportSlowCall(
        function: String,
        detail: String?,
        durationSeconds: TimeInterval,
        pid: pid_t,
        status: AXError
    ) {
        let bundle = NSRunningApplication(processIdentifier: pid)?.bundleIdentifier ?? "unknown-bundle"
        let appComponent = "pid=\(pid) bundle=\(bundle)"
        logSlowCall(
            function: function,
            detail: detail,
            durationSeconds: durationSeconds,
            appComponent: appComponent,
            status: status
        )
        if status == .cannotComplete, durationSeconds >= AXUnavailableApps.slowFailureSeconds {
            AXUnavailableApps.markTimedOut(pid, appDescription: appComponent)
        }
    }

    private static func logSlowCall(
        function: String,
        detail: String?,
        durationSeconds: TimeInterval,
        appComponent: String,
        status: AXError
    ) {
        let ms = Int((durationSeconds * 1000).rounded())
        let detailSuffix = detail.map { " \($0)" } ?? ""
        let threadTag = Thread.isMainThread ? "main" : "bg"

        Logger.keep(
            "[SLOW-AX] \(function)\(detailSuffix) took \(ms)ms (status: \(status.logDescription)) \(appComponent) thread=\(threadTag)",
            category: slowCallCategory
        )
    }
}

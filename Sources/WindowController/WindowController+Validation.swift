import Foundation
import AppKit
import ApplicationServices

/// Window eligibility: reading what the management criteria need, and CGWindowID retrieval.
extension WindowController {
    /// Ensure accessibility permissions are granted.
    internal func ensureAccessibilityPermissions() -> Bool {
        if AXIsProcessTrusted() {
            return true
        }
        if !accessibilityPermissionWarningShown {
            accessibilityPermissionWarningShown = true
            Logger.debug("Zonogy requires Accessibility access. Enable it in System Settings > Privacy & Security > Accessibility.")
        }
        return false
    }

    // MARK: - Management Criteria

    /// The outcome of checking a window against the management criteria.
    enum ManagementCriteriaResult {
        case met(isMinimized: Bool)
        case unmet
        /// The application did not answer, so a later check may succeed.
        case unanswered
    }

    /// The window attributes the management criteria need, read in one request.
    private static let criteriaAttributes = [
        kAXRoleAttribute, kAXSubroleAttribute, kAXTitleAttribute,
        kAXMinimizedAttribute, kAXSizeAttribute, kAXZoomButtonAttribute,
    ] as CFArray

    /// Checks a window against the management criteria (see `WindowManagementCriteria`) and logs
    /// every criterion's outcome in one line. One request reads six attributes; whether the
    /// position is settable takes one more, as does, for applications whose exception requires
    /// it, whether the zoom button is enabled. Stopping at the first failed criterion would save
    /// at most those, so every criterion is evaluated.
    internal func checkManagementCriteria(
        _ element: AXUIElement,
        pid: pid_t,
        cgWindowId: CGWindowID
    ) -> ManagementCriteriaResult {
        let application = NSRunningApplication(processIdentifier: pid)
        let bundleId = application?.bundleIdentifier
        let context = "Management criteria for CGWindowID \(cgWindowId), pid \(pid) (\(bundleId ?? "no bundle identifier"))"

        var valuesArray: CFArray?
        // Empty options: an attribute that cannot be read arrives as an error placeholder.
        let status = AXCall.copyMultipleAttributes(element, Self.criteriaAttributes, AXCopyMultipleAttributeOptions(), &valuesArray)
        guard status == .success, let values = valuesArray as? [AnyObject], values.count == 6 else {
            Logger.debug("\(context): unreadable (AX error \(status.logDescription))")
            return status == .cannotComplete ? .unanswered : .unmet
        }

        let rule = bundleId.flatMap { applicationExceptionPolicy.rule(forBundleIdentifier: $0) }
        var isPositionSettable: DarwinBoolean = false
        let settableStatus = AXCall.isAttributeSettable(element, kAXPositionAttribute as CFString, &isPositionSettable)
        let facts = WindowManagementCriteria.Facts(
            role: values[0] as? String,
            subrole: values[1] as? String,
            title: values[2] as? String ?? "",
            isMinimized: (values[3] as? NSNumber)?.boolValue ?? false,
            isMovable: settableStatus == .success && isPositionSettable.boolValue,
            zoomButton: zoomButtonState(values[5], requiresEnabled: rule?.requireActiveZoomButton == true),
            height: Self.size(from: values[4])?.height,
            isApplicationHidden: application?.isHidden == true
        )

        let outcomes = WindowManagementCriteria.evaluate(facts, exceptions: rule)
        let isMet = outcomes.allSatisfy(\.passes)
        Logger.debug("\(context): \(isMet ? "met" : "not met"); \(WindowManagementCriteria.logDescription(outcomes))")
        return isMet ? .met(isMinimized: facts.isMinimized) : .unmet
    }

    /// A zoom button is present unless its attribute is empty or reports an error (Adobe apps
    /// report `kAXErrorNoValue`). Whether it is enabled is read only when `requiresEnabled`.
    private func zoomButtonState(_ value: AnyObject, requiresEnabled: Bool) -> WindowManagementCriteria.ZoomButton {
        if CFGetTypeID(value) == CFNullGetTypeID() {
            return .none
        }
        if CFGetTypeID(value) == AXValueGetTypeID(), AXValueGetType(value as! AXValue) == .axError {
            return .none
        }
        guard requiresEnabled, CFGetTypeID(value) == AXUIElementGetTypeID() else {
            return .present
        }
        var enabled: CFTypeRef?
        let status = AXCall.copyAttribute(value as! AXUIElement, kAXEnabledAttribute as CFString, &enabled)
        return status == .success && (enabled as? Bool) == false ? .disabled : .present
    }

    private static func size(from value: AnyObject) -> CGSize? {
        guard CFGetTypeID(value) == AXValueGetTypeID() else {
            return nil
        }
        var size = CGSize.zero
        return AXValueGetValue(value as! AXValue, .cgSize, &size) ? size : nil
    }

    // MARK: - CGWindowID Retrieval

    /// Get the external identifier for an accessibility element.
    internal func externalIdentifier(for element: AXUIElement) -> ExternalWindowIdentifier? {
        var pid: pid_t = 0
        let pidStatus = AXUIElementGetPid(element, &pid)
        guard pidStatus == .success else {
            return nil
        }

        let result = cgWindowIdWithStatus(for: element, pid: pid, context: "externalIdentifier")
        guard let cgWindowId = result.id else {
            return nil
        }

        return ExternalWindowIdentifier(pid: pid, cgWindowId: Int(cgWindowId))
    }

    /// Get the CGWindowID for an accessibility element with status information.
    internal func cgWindowIdWithStatus(for element: AXUIElement, pid: pid_t, context: String) -> (id: CGWindowID?, axError: AXError?) {
        var cgWindowId: CGWindowID = 0
        let status = AXCall.getWindow(element, &cgWindowId)
        guard status == .success else {
            Logger.debug("cgWindowId(\(context)): _AXUIElementGetWindow failed for pid \(pid) with AXError \(status.logDescription)")
            return (nil, status)
        }
        guard cgWindowId != 0 else {
            Logger.debug("cgWindowId(\(context)): Received CGWindowID 0 for pid \(pid); treating as missing")
            return (nil, nil)
        }
        return (cgWindowId, nil)
    }
}

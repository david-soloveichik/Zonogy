import Foundation

/// Lightweight runtime assertions for the hold-to-perform-both shortcut semantics.
enum ShortcutHoldPolicyTests {
    static func run() {
        let vacated = ShortcutHoldPolicy.VacatedZone(screenId: 1, zoneIndex: 2, windowId: 42)

        check(
            ShortcutHoldPolicy.followUp(for: .clearedZones(screenId: 7)) == .resetZonesAfterClear(screenId: 7),
            "a clear press should arm a reset follow-up on the same display"
        )
        check(
            ShortcutHoldPolicy.followUp(for: .resetZones) == nil,
            "a press that already reset should arm nothing"
        )
        check(
            ShortcutHoldPolicy.followUp(for: .removedZone) == nil,
            "a press that already removed a zone should arm nothing"
        )
        check(
            ShortcutHoldPolicy.followUp(for: .minimizedWindow(vacatedZone: vacated)) == .removeVacatedZone(vacated),
            "minimizing a tiled window should arm removal of its vacated zone"
        )
        check(
            ShortcutHoldPolicy.followUp(for: .minimizedWindow(vacatedZone: nil)) == nil,
            "minimizing a floating or unzoned window should arm nothing"
        )
        check(
            ShortcutHoldPolicy.followUp(for: .noAction) == nil,
            "a press that did nothing should arm nothing"
        )

        check(
            ShortcutHoldPolicy.removeVacatedZoneAllowed(
                zoneCountOnScreen: 2,
                vacatedZoneIsEmpty: true,
                vacatedZoneOccupantWindowId: nil,
                minimizedWindowId: 42,
                occupantIsMinimized: false
            ),
            "an empty vacated zone should be removable"
        )
        check(
            !ShortcutHoldPolicy.removeVacatedZoneAllowed(
                zoneCountOnScreen: 1,
                vacatedZoneIsEmpty: true,
                vacatedZoneOccupantWindowId: nil,
                minimizedWindowId: 42,
                occupantIsMinimized: false
            ),
            "the display's only zone should never be removed"
        )
        check(
            ShortcutHoldPolicy.removeVacatedZoneAllowed(
                zoneCountOnScreen: 3,
                vacatedZoneIsEmpty: false,
                vacatedZoneOccupantWindowId: 42,
                minimizedWindowId: 42,
                occupantIsMinimized: true
            ),
            "a zone bookkept to the minimizing window that AX confirms minimized should be removable"
        )
        check(
            !ShortcutHoldPolicy.removeVacatedZoneAllowed(
                zoneCountOnScreen: 3,
                vacatedZoneIsEmpty: false,
                vacatedZoneOccupantWindowId: 42,
                minimizedWindowId: 42,
                occupantIsMinimized: false
            ),
            "a zone whose window declined or has not completed the minimize should not be removed"
        )
        check(
            !ShortcutHoldPolicy.removeVacatedZoneAllowed(
                zoneCountOnScreen: 3,
                vacatedZoneIsEmpty: false,
                vacatedZoneOccupantWindowId: 99,
                minimizedWindowId: 42,
                occupantIsMinimized: true
            ),
            "a zone re-occupied by a different window should not be removed"
        )
    }
}

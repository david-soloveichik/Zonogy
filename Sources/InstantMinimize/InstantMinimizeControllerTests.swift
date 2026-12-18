/// Guardrails for the Dock patch's preferences, animation setting, crash recovery, cancellation, and Dock cleanup.
import Foundation

enum InstantMinimizeControllerTests {
    private final class System {
        var dock: InstantMinimizeDock? = .init(pid: 100, launchedAt: Date(timeIntervalSince1970: 100))
        var activation: InstantMinimizeActivation?
        var prerequisite: String?
        var time: TimeInterval = 100
        var restartError: String?
        var restarts: [InstantMinimizeDock] = []
        var patchAnswers = true
        var animationOutcome = DockCommandSocket.Outcome.applied
        var animationCommands: [Bool] = []
        var injections: [(dock: InstantMinimizeDock, authorized: Bool, reply: (InstantMinimizeResult) -> Void)] = []
        var exits: [() -> Void] = []
        var scheduled: [() -> Void] = []
        var cancellations = 0

        var environment: InstantMinimizeController.Environment {
            .init(
                prerequisiteFailure: { self.prerequisite },
                currentDock: { self.dock },
                loadActivation: { self.activation },
                saveActivation: { self.activation = $0 },
                watchExit: { _, callback in self.exits.append(callback); return {} },
                inject: { dock, authorized, reply in
                    self.injections.append((dock, authorized, reply))
                    return { self.cancellations += 1 }
                },
                restart: { dock in self.restarts.append(dock); return self.restartError },
                patchAnswers: { self.patchAnswers },
                setAnimationsDisabled: { disabled in
                    self.animationCommands.append(disabled)
                    return self.animationOutcome
                },
                schedule: { _, callback in self.scheduled.append(callback); return {} },
                now: { self.time }
            )
        }
    }

    static func run() {
        let active = InstantMinimizeResult(status: .active, needsDockRestart: true, message: "verified")
        let denied = InstantMinimizeResult(status: .permissionDenied, needsDockRestart: false, message: "Access denied")

        // Disabling animations defaults to on: Patch Dock did only that before it had sub-options.
        let preferences: [(key: String, defaultValue: Bool, load: () -> Bool, save: (Bool) -> Void)] = [
            (UserDefaultsKeys.dockPatchEnabled, false, ExperimentalPreferencesStore.loadDockPatchEnabled,
             ExperimentalPreferencesStore.saveDockPatchEnabled),
            (UserDefaultsKeys.animationsDisabled, true, ExperimentalPreferencesStore.loadAnimationsDisabled,
             ExperimentalPreferencesStore.saveAnimationsDisabled),
            (UserDefaultsKeys.floatingOnTopEnabled, false, ExperimentalPreferencesStore.loadFloatingOnTopEnabled,
             ExperimentalPreferencesStore.saveFloatingOnTopEnabled),
            (UserDefaultsKeys.keepDockPatchAfterQuit, false, ExperimentalPreferencesStore.loadKeepDockPatchAfterQuit,
             ExperimentalPreferencesStore.saveKeepDockPatchAfterQuit),
        ]
        for preference in preferences {
            let defaults = UserDefaults.standard
            let previousValue = defaults.object(forKey: preference.key)
            defer {
                if let previousValue { defaults.set(previousValue, forKey: preference.key) }
                else { defaults.removeObject(forKey: preference.key) }
            }
            defaults.removeObject(forKey: preference.key)
            check(preference.load() == preference.defaultValue, "\(preference.key) must default to \(preference.defaultValue)")
            preference.save(!preference.defaultValue)
            check(preference.load() != preference.defaultValue, "\(preference.key) must persist a change")
            preference.save(preference.defaultValue)
            check(preference.load() == preference.defaultValue, "\(preference.key) must persist a change back")
        }
        do {
            // A throwaway key: the real one may hold a live patch's record, and a throwaway suite leaves an
            // empty plist in ~/Library/Preferences even after its domain is removed.
            let key = "Zonogy.selfTest.instantMinimizeActivation.\(UUID().uuidString)"
            defer { UserDefaults.standard.removeObject(forKey: key) }
            let activation = InstantMinimizeActivation(
                dock: .init(pid: 100, launchedAt: Date(timeIntervalSince1970: 1_791_548_400.123456)),
                verifiedAt: 4_200.12345
            )
            check(InstantMinimizeActivationStore.load(key: key) == nil,
                  "an absent activation record must not claim a patch")
            InstantMinimizeActivationStore.save(activation, key: key)
            check(InstantMinimizeActivationStore.load(key: key) == activation,
                  "activation persistence must preserve the exact Dock identity and verification time")
            InstantMinimizeActivationStore.save(nil, key: key)
            check(InstantMinimizeActivationStore.load(key: key) == nil,
                  "clearing activation must remove the saved record")
        }
        do {
            let system = System()
            let controller = InstantMinimizeController(environment: system.environment)
            controller.start(enabled: false)
            check(!controller.isEnabled && !controller.isActive && system.injections.isEmpty && system.restarts.isEmpty,
                  "startup without a preference or activation record must leave Dock alone")
        }
        for savedEnabled in [false, true] {
            let system = System()
            var previous: InstantMinimizeController? = InstantMinimizeController(environment: system.environment)
            previous?.start(enabled: true)
            check(system.activation == nil, "an unverified attempt must not be remembered as active")
            system.injections[0].reply(active)
            check(system.activation?.dock == system.dock, "verified success must remember its Dock")
            previous = nil // A crash does not call shutdown.

            let controller = InstantMinimizeController(environment: system.environment)
            system.prerequisite = "Injection tools are unavailable"
            controller.start(enabled: savedEnabled)
            check(controller.isEnabled && controller.isActive && !controller.hasError && system.exits.count == 2,
                  "a surviving verified Dock must restore enabled/active state and its exit watcher")
            check(system.injections.count == 1 && system.restarts.isEmpty,
                  "recovery must not reinject, request authorization, or restart Dock")
            if savedEnabled { controller.shutdown() }
            else { controller.setEnabled(false) }
            check(system.restarts == [system.dock!] && system.activation == nil && !controller.isActive,
                  "disable and quit must clean up a recovered patch and forget its activation")
        }
        for savedEnabled in [false, true] {
            let replacements: [InstantMinimizeDock?] = [
                .init(pid: 100, launchedAt: Date(timeIntervalSince1970: 200)),
                .init(pid: 101, launchedAt: Date(timeIntervalSince1970: 100)),
                nil,
            ]
            for replacement in replacements {
                let system = System()
                system.activation = .init(dock: system.dock!, verifiedAt: system.time)
                system.dock = replacement
                let controller = InstantMinimizeController(environment: system.environment)
                controller.start(enabled: savedEnabled)
                check(!controller.isActive && system.activation == nil && system.restarts.isEmpty,
                      "a missing Dock or different PID/start time must discard the old activation")
                check(controller.isEnabled == savedEnabled &&
                      system.injections.count == (savedEnabled && replacement != nil ? 1 : 0) &&
                      system.scheduled.count == (savedEnabled && replacement == nil ? 1 : 0),
                      "a changed Dock must follow the saved checkbox setting")
            }
        }
        for age in [2.0, 10.0] {
            let system = System()
            system.activation = .init(dock: system.dock!, verifiedAt: system.time - age)
            let controller = InstantMinimizeController(environment: system.environment)
            controller.start(enabled: true)
            system.dock = .init(pid: 101, launchedAt: Date(timeIntervalSince1970: 200))
            system.exits[0]()
            check(system.activation == nil && !controller.isActive && system.restarts.isEmpty,
                  "a recovered Dock exiting must clear its activation and leave the replacement alone")
            check(controller.hasError == (age < 5) && system.injections.count == (age < 5 ? 0 : 1),
                  "crash recovery must preserve the original activation time for the immediate-exit guard")
        }
        for keep in [false, true] {
            let system = System()
            let controller = InstantMinimizeController(environment: system.environment)
            controller.setEnabled(true)
            system.injections[0].reply(active)
            controller.shutdown(keepingActivePatch: keep)
            check(system.restarts.isEmpty == keep && (system.activation?.dock == system.dock) == keep,
                  "quit must restart Dock and forget its activation unless it keeps the verified patch")
            let relaunched = InstantMinimizeController(environment: system.environment)
            relaunched.start(enabled: true)
            check(relaunched.isActive == keep && system.injections.count == (keep ? 1 : 2),
                  "a kept patch must resume on relaunch without patching Dock again")
        }
        do {
            let system = System()
            let controller = InstantMinimizeController(environment: system.environment)
            controller.setAnimationsDisabled(false)
            controller.setEnabled(true)
            check(system.animationCommands.isEmpty, "a patch that is not active yet must not be sent the animation setting")
            system.injections[0].reply(active)
            check(system.animationCommands == [false] && controller.isActive && controller.takesCommands
                  && !controller.hasError && system.restarts.isEmpty,
                  "activation must apply the animation setting")
            controller.setAnimationsDisabled(true)
            controller.setAnimationsDisabled(true)
            check(system.animationCommands == [false, true],
                  "an active patch must follow each change of the animation setting once")
        }
        for outcome in [DockCommandSocket.Outcome.notSent, .unconfirmed, .rejected] {
            for duringActivation in [true, false] {
                let system = System()
                let controller = InstantMinimizeController(environment: system.environment)
                controller.setEnabled(true)
                if duringActivation {
                    system.animationOutcome = outcome
                    system.injections[0].reply(active)
                } else {
                    system.injections[0].reply(active)
                    system.animationOutcome = outcome
                    controller.setAnimationsDisabled(false)
                }
                check(controller.hasError && !controller.isActive && system.restarts == [system.dock!]
                      && system.activation == nil,
                      "a patch Zonogy loaded must confirm each animation change, or Dock restarts and attempts stop")
            }
        }
        do {
            let system = System()
            system.activation = .init(dock: system.dock!, verifiedAt: system.time)
            let controller = InstantMinimizeController(environment: system.environment)
            controller.setAnimationsDisabled(false)
            controller.start(enabled: true)
            check(controller.isActive && system.animationCommands == [false] && system.injections.isEmpty,
                  "a resumed patch must follow the animation setting without patching Dock again")
            system.animationOutcome = .notSent
            controller.setAnimationsDisabled(true)
            check(controller.hasError && system.restarts == [system.dock!],
                  "a resumed patch that answered must confirm each change")
        }
        do {
            let system = System()
            system.activation = .init(dock: system.dock!, verifiedAt: system.time)
            system.patchAnswers = false
            let controller = InstantMinimizeController(environment: system.environment)
            controller.start(enabled: true)
            controller.setAnimationsDisabled(false)
            check(controller.isActive && !controller.takesCommands && !controller.hasError && system.restarts.isEmpty
                  && system.animationCommands.isEmpty,
                  "a resumed patch from an earlier version, which takes no commands, must be left as it is")
        }
        do {
            let system = System()
            system.prerequisite = "Unsupported configuration"
            let controller = InstantMinimizeController(environment: system.environment)
            controller.setEnabled(true)
            check(controller.hasError && system.injections.isEmpty && system.restarts.isEmpty,
                  "unsupported configurations must fail before touching Dock")
        }
        do {
            let system = System()
            let controller = InstantMinimizeController(environment: system.environment)
            controller.setEnabled(true)
            check(!controller.isActive, "loading is not verified success")
            system.injections[0].reply(active)
            check(controller.isActive, "verified success should be active")
            controller.setEnabled(false)
            check(!controller.isActive, "disabling must clear the active state")
            system.exits[0]()
            check(system.restarts.count == 1 && system.injections.count == 1,
                  "disable must restart once without reinjecting from its exit event")
            controller.shutdown()
            check(system.restarts.count == 1, "quit after disabling must not restart Dock again")
        }
        do {
            let system = System()
            let controller = InstantMinimizeController(environment: system.environment)
            controller.setEnabled(true)
            system.injections[0].reply(denied)
            check(system.injections.count == 2 && system.injections[1].authorized,
                  "a denied ordinary attempt should offer administrator authorization")
            system.injections[1].reply(denied)
            check(controller.hasError && system.injections.count == 2 && system.restarts.isEmpty,
                  "denial after authorization must neither loop nor restart an unmodified Dock")
        }
        do {
            let system = System()
            let controller = InstantMinimizeController(environment: system.environment)
            controller.setEnabled(true)
            system.injections[0].reply(denied)
            system.injections[1].reply(.failure("Authorization cancelled", needsRestart: false))
            check(controller.hasError && system.restarts.isEmpty, "cancelled authorization must leave Dock alone")
        }
        do {
            let system = System()
            let controller = InstantMinimizeController(environment: system.environment)
            controller.setEnabled(true)
            system.injections[0].reply(.failure("Partial patch", needsRestart: true))
            system.exits[0]()
            check(controller.hasError && system.restarts.count == 1 && system.injections.count == 1 && system.activation == nil,
                  "a partial failure must be cleaned up once and stop automatic retries")
        }
        for keep in [false, true] {
            let system = System()
            let controller = InstantMinimizeController(environment: system.environment)
            controller.setEnabled(true)
            system.injections[0].reply(denied)
            let original = system.dock!
            controller.shutdown(keepingActivePatch: keep)
            system.dock = .init(pid: 101, launchedAt: Date(timeIntervalSince1970: 101))
            system.injections[1].reply(active)
            system.exits[0]()
            check(system.cancellations == 1 && system.restarts == [original] && system.injections.count == 2,
                  "quit during approval must cancel, restart only its target, and ignore late success, even when keeping")
            check(system.activation == nil, "late success after quit must not leave an activation record")
        }
        do {
            let system = System()
            let controller = InstantMinimizeController(environment: system.environment)
            controller.setEnabled(true)
            system.injections[0].reply(active)
            system.time += 10
            system.dock = .init(pid: 101, launchedAt: Date(timeIntervalSince1970: 101))
            system.exits[0]()
            check(system.injections.count == 2 && system.injections[1].dock == system.dock && system.restarts.isEmpty,
                  "a later Dock restart should apply to the new process without killing it")
            // Delivery of the old exit event again must not disturb the replacement attempt.
            system.exits[0]()
            check(system.injections.count == 2, "stale exit events must be ignored")
        }
        for verified in [false, true] {
            let system = System()
            let controller = InstantMinimizeController(environment: system.environment)
            controller.setEnabled(true)
            if verified { system.injections[0].reply(active) }
            system.exits[0]()
            check(controller.hasError && system.injections.count == 1 && system.restarts.isEmpty,
                  "Dock exiting during or just after patching must not create a crash loop")
        }
        do {
            let system = System()
            system.dock = nil
            let controller = InstantMinimizeController(environment: system.environment)
            controller.setEnabled(true)
            for _ in 0..<8 { system.scheduled.removeFirst()() }
            check(controller.hasError && system.scheduled.isEmpty && system.injections.isEmpty,
                  "Dock readiness waits must be bounded")
            controller.setEnabled(false)
            controller.setEnabled(true)
            let pending = system.scheduled.removeFirst()
            controller.setEnabled(false)
            system.dock = .init(pid: 101, launchedAt: Date(timeIntervalSince1970: 101))
            pending()
            check(system.injections.isEmpty, "a delayed readiness callback must not enable a disabled feature")
        }
        do {
            let system = System()
            let controller = InstantMinimizeController(environment: system.environment)
            controller.setEnabled(true)
            system.injections[0].reply(active)
            system.restartError = "Permission denied"
            controller.setEnabled(false)
            check(controller.hasError && system.activation?.dock == system.dock,
                  "restart failures must remain visible and retain the surviving activation")
            system.restartError = nil
            controller.shutdown()
            check(system.restarts.count == 2 && system.activation == nil,
                  "failed cleanup must retain its target for retry on quit, then clear its activation")
        }
    }
}

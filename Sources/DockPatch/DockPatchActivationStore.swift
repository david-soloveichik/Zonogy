/// Remembers verified Dock activations so Zonogy can resume a patch that survived a crash or a quit.
import Foundation

struct DockPatchActivation: Codable, Equatable {
    let dock: DockProcess
    let verifiedAt: TimeInterval
}

enum DockPatchActivationStore {
    static func load(key: String = UserDefaultsKeys.dockPatchActivation) -> DockPatchActivation? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? PropertyListDecoder().decode(DockPatchActivation.self, from: data)
    }

    static func save(_ activation: DockPatchActivation?, key: String = UserDefaultsKeys.dockPatchActivation) {
        if let activation, let data = try? PropertyListEncoder().encode(activation) {
            UserDefaults.standard.set(data, forKey: key)
        } else {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }
}

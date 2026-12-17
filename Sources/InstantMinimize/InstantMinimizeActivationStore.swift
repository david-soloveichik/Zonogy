/// Remembers verified Dock activations so Zonogy can resume a patch that survived a crash or a quit.
import Foundation

struct InstantMinimizeActivation: Codable, Equatable {
    let dock: InstantMinimizeDock
    let verifiedAt: TimeInterval
}

enum InstantMinimizeActivationStore {
    static func load(key: String = UserDefaultsKeys.instantMinimizeActivation) -> InstantMinimizeActivation? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? PropertyListDecoder().decode(InstantMinimizeActivation.self, from: data)
    }

    static func save(_ activation: InstantMinimizeActivation?, key: String = UserDefaultsKeys.instantMinimizeActivation) {
        if let activation, let data = try? PropertyListEncoder().encode(activation) {
            UserDefaults.standard.set(data, forKey: key)
        } else {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }
}

import Foundation
import Observation

enum FoilFinish: String, CaseIterable, Identifiable, Sendable {
    case ink, brushed, folded, chrome, system

    var id: String { rawValue }
    var name: String {
        switch self {
        case .ink: "Ink"
        case .brushed: "Brushed Aluminum"
        case .folded: "Folded Foil"
        case .chrome: "Black Chrome"
        case .system: "System"
        }
    }
}

/// One instance per AppState, including the test and acceptance preference stores.
@MainActor @Observable
final class FoilThemePreference {
    static let key = "appearance.finish"
    private let defaults: UserDefaults

    var finish: FoilFinish {
        didSet { defaults.set(finish.rawValue, forKey: Self.key) }
    }

    init(defaults: UserDefaults) {
        self.defaults = defaults
        let stored = defaults.object(forKey: Self.key) as? String
        finish = stored.flatMap(FoilFinish.init(rawValue:)) ?? .ink
    }
}

import Foundation
import SwiftUI
import Combine

enum AppAppearance: String, CaseIterable, Identifiable, Codable {
    case system
    case light
    case dark

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: return "System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

@MainActor
final class AppearanceStore: ObservableObject {
    @Published var mode: AppAppearance {
        didSet { defaults.set(mode.rawValue, forKey: Self.storageKey) }
    }

    private let defaults: UserDefaults
    private static let storageKey = "muso.appearance.mode"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let raw = defaults.string(forKey: Self.storageKey),
           let stored = AppAppearance(rawValue: raw) {
            self.mode = stored
        } else {
            self.mode = .system
        }
    }
}

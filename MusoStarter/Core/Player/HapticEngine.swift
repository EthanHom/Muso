import Foundation
import UIKit

@MainActor
enum MusoHaptics {
    static func trigger() {
        switch PlayerCustomizationStore.shared.hapticIntensity {
        case .off:
            return
        case .light:
            let generator = UIImpactFeedbackGenerator(style: .light)
            generator.impactOccurred()
        case .medium:
            let generator = UIImpactFeedbackGenerator(style: .medium)
            generator.impactOccurred()
        case .strong:
            let generator = UIImpactFeedbackGenerator(style: .heavy)
            generator.impactOccurred()
        }
    }
}

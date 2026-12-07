import Foundation
import SwiftUI
import AVKit
import UIKit

/// Native iOS AirPlay / Bluetooth audio output picker button styled to fit Muso's player controls.
struct AirPlayRoutePickerButton: UIViewRepresentable {
    var tintColor: UIColor = .label
    var activeTintColor: UIColor = UIColor(HomePalette.coral)

    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.prioritizesVideoDevices = false
        picker.tintColor = tintColor
        picker.activeTintColor = activeTintColor
        return picker
    }

    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {
        uiView.tintColor = tintColor
        uiView.activeTintColor = activeTintColor
    }
}

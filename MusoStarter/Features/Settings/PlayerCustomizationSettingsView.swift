import Foundation
import SwiftUI

struct PlayerCustomizationSettingsView: View {
    @ObservedObject var store: PlayerCustomizationStore = PlayerCustomizationStore.shared

    var body: some View {
        List {
            Section {
                Picker("Haptic feedback", selection: $store.hapticIntensity) {
                    ForEach(HapticIntensity.allCases) { level in
                        Text(level.title).tag(level)
                    }
                }
                .pickerStyle(.segmented)
                .onChange(of: store.hapticIntensity) { _, _ in
                    MusoHaptics.trigger()
                }
            } header: {
                Text("Haptics")
            } footer: {
                Text("Controls tactile feedback when tapping playback controls and player actions.")
            }

            Section {
                ForEach(store.actionOrder) { item in
                    Toggle(isOn: Binding(
                        get: { store.isVisible(item) },
                        set: { store.setVisible($0, for: item) }
                    )) {
                        Label(item.title, systemImage: item.symbolName)
                    }
                }
                .onMove { offsets, destination in
                    store.moveActions(fromOffsets: offsets, toOffset: destination)
                }
            } header: {
                Text("Now Playing Action Bar")
            } footer: {
                Text("Tap Edit to drag buttons into your preferred order or toggle them on/off.")
            }

            Section {
                Button("Reset to Defaults") {
                    store.resetDefaults()
                }
            }
        }
        .navigationTitle("Player Controls & Haptics")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { EditButton() }
    }
}

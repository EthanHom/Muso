import Foundation
import SwiftUI

struct SoundEffectsView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var effects: AudioEffectsStore
    let trackLoudnessDB: Double?

    private var generalPresets: [EqualizerPreset] {
        EqualizerPreset.allPresets.filter { $0.category == .general }
    }

    private var autoEQPresets: [EqualizerPreset] {
        EqualizerPreset.allPresets.filter { $0.category == .autoEQ }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("10-band Equalizer", isOn: $effects.eqEnabled)
                    if effects.eqEnabled {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 14) {
                                ForEach(0..<10, id: \.self) { index in
                                    VStack(spacing: 6) {
                                        Text(String(format: "%+.0f", effects.bandGainsDB[index]))
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(abs(effects.bandGainsDB[index]) > 0.2 ? HomePalette.coral : .secondary)
                                        VerticalEQSlider(
                                            value: Binding(
                                                get: { effects.bandGainsDB[index] },
                                                set: { effects.setBandGain($0, at: index) }
                                            ),
                                            range: -12...12
                                        )
                                        .frame(width: 30, height: 140)
                                        Text(EqualizerPreset.bandLabels[index])
                                            .font(.caption2.weight(.medium))
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                            .padding(.vertical, 8)
                        }

                        Menu {
                            Section("General Presets") {
                                ForEach(generalPresets) { preset in
                                    Button {
                                        effects.applyPreset(preset)
                                    } label: {
                                        if effects.selectedPresetID == preset.id {
                                            Label(preset.name, systemImage: "checkmark")
                                        } else {
                                            Text(preset.name)
                                        }
                                    }
                                }
                            }
                            Section("AutoEq Headphone Profiles") {
                                ForEach(autoEQPresets) { preset in
                                    Button {
                                        effects.applyPreset(preset)
                                    } label: {
                                        if effects.selectedPresetID == preset.id {
                                            Label(preset.name, systemImage: "checkmark")
                                        } else {
                                            Text(preset.name)
                                        }
                                    }
                                }
                            }
                        } label: {
                            HStack {
                                Text("Preset / AutoEq profile")
                                Spacer()
                                Text(activePresetTitle)
                                    .foregroundStyle(.secondary)
                            }
                        }

                        Button("Reset to Flat") {
                            effects.resetEqualizer()
                        }
                    }
                } header: {
                    Text("Equalizer")
                } footer: {
                    Text("Applies real-time 10-band EQ and AutoEq curves on direct and downloaded tracks.")
                }

                Section("Loudness & volume boost") {
                    Toggle("Volume normalization", isOn: $effects.loudnessNormalizationEnabled)
                    if let loudness = trackLoudnessDB {
                        LabeledContent("Current track loudness", value: String(format: "%+.1f dB", loudness))
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Volume boost")
                            Spacer()
                            Text(effects.volumeBoostDB > 0.1 ? String(format: "+%.1f dB", effects.volumeBoostDB) : "Off")
                                .font(.subheadline.monospacedDigit())
                                .foregroundStyle(effects.volumeBoostDB > 0.1 ? HomePalette.coral : .secondary)
                        }
                        Slider(value: $effects.volumeBoostDB, in: 0...9, step: 0.5)
                    }
                    Text("Normalization trims overly loud tracks toward a consistent target. Volume boost adds soft-limited gain up to +9 dB.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                Section("Spatial audio") {
                    Toggle("Spatial virtual soundstage", isOn: $effects.spatialAudioEnabled)
                    if effects.spatialAudioEnabled {
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("Stage width")
                                Spacer()
                                Text("\(Int(effects.spatialStageWidthDegrees.rounded()))°")
                                    .font(.subheadline.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            Slider(value: $effects.spatialStageWidthDegrees, in: 15...90, step: 5)
                        }
                        Toggle("Head tracking", isOn: $effects.headTrackingEnabled)
                            .disabled(!AudioEffectsEngine.shared.isHeadTrackingSupported)
                        Text(AudioEffectsEngine.shared.isHeadTrackingSupported
                             ? "Uses supported AirPods / Beats motion sensors to anchor the soundstage as you turn your head."
                             : "Head tracking requires compatible headphones with motion sensors (e.g. AirPods Pro / Max).")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Sound & Effects")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }

    private var activePresetTitle: String {
        if let id = effects.selectedPresetID,
           let preset = EqualizerPreset.allPresets.first(where: { $0.id == id }) {
            return preset.name
        }
        return "Custom"
    }
}

private struct VerticalEQSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>

    var body: some View {
        GeometryReader { geo in
            let height = max(1, geo.size.height)
            let normalized = (value - range.lowerBound) / (range.upperBound - range.lowerBound)
            let thumbY = height * (1.0 - CGFloat(normalized))
            let zeroNorm = (0 - range.lowerBound) / (range.upperBound - range.lowerBound)
            let zeroY = height * (1.0 - CGFloat(zeroNorm))

            ZStack(alignment: .top) {
                Capsule()
                    .fill(Color(.tertiarySystemFill))
                    .frame(width: 5, height: height)
                Capsule()
                    .fill(HomePalette.coral)
                    .frame(width: 5, height: abs(thumbY - zeroY))
                    .offset(y: min(thumbY, zeroY))
                Circle()
                    .fill(Color(.systemBackground))
                    .overlay(Circle().stroke(HomePalette.coral, lineWidth: 2))
                    .frame(width: 20, height: 20)
                    .offset(y: max(0, min(height - 20, thumbY - 10)))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { gesture in
                        let clampedY = min(max(0, gesture.location.y), height)
                        let fraction = 1.0 - Double(clampedY / height)
                        let raw = range.lowerBound + fraction * (range.upperBound - range.lowerBound)
                        value = (raw * 2).rounded() / 2
                    }
            )
        }
    }
}

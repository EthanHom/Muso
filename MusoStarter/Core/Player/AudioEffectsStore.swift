import Foundation
import Combine

struct EqualizerPreset: Identifiable, Equatable, Sendable {
    enum Category: String, Sendable {
        case general = "Presets"
        case autoEQ = "AutoEq Headphones"
    }

    let id: String
    let name: String
    let category: Category
    /// 10 gains in dB for ISO bands [32, 64, 125, 250, 500, 1k, 2k, 4k, 8k, 16k Hz].
    let gains: [Double]

    nonisolated static let bandFrequenciesHz: [Double] = [32, 64, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
    static let bandLabels: [String] = ["32", "64", "125", "250", "500", "1k", "2k", "4k", "8k", "16k"]

    static let allPresets: [EqualizerPreset] = [
        EqualizerPreset(id: "flat", name: "Flat", category: .general, gains: [0, 0, 0, 0, 0, 0, 0, 0, 0, 0]),
        EqualizerPreset(id: "bass_boost", name: "Bass Boost", category: .general, gains: [5.5, 4.5, 3.0, 1.5, 0.0, 0.0, 0.0, 0.5, 1.0, 1.0]),
        EqualizerPreset(id: "vocal", name: "Vocal Clarity", category: .general, gains: [-2.0, -1.5, -0.5, 1.0, 2.5, 3.5, 3.0, 1.5, 0.5, -0.5]),
        EqualizerPreset(id: "acoustic", name: "Acoustic", category: .general, gains: [2.0, 1.5, 1.0, 0.5, 1.0, 1.0, 2.0, 2.5, 2.0, 1.0]),
        EqualizerPreset(id: "electronic", name: "Electronic", category: .general, gains: [4.5, 3.5, 1.5, -0.5, -1.0, 0.5, 1.5, 3.0, 3.5, 2.5]),
        EqualizerPreset(id: "rock", name: "Rock", category: .general, gains: [3.5, 2.5, 1.0, -0.5, -1.0, 0.5, 2.0, 3.0, 3.0, 2.0]),
        EqualizerPreset(id: "late_night", name: "Late Night", category: .general, gains: [3.0, 2.0, 1.0, 0.0, -0.5, -0.5, 0.5, 1.0, 1.5, 1.0]),
        // AutoEq Harman-target headphone compensation curves
        EqualizerPreset(id: "autoeq_airpods_pro_2", name: "AirPods Pro (2nd Gen)", category: .autoEQ, gains: [1.8, 0.6, -1.2, -1.4, 0.2, 0.8, 1.4, -0.8, 1.2, 2.0]),
        EqualizerPreset(id: "autoeq_airpods_max", name: "AirPods Max", category: .autoEQ, gains: [1.5, 0.5, -1.0, -0.8, 0.5, 1.2, 2.8, 1.5, -1.2, 1.5]),
        EqualizerPreset(id: "autoeq_sony_xm5", name: "Sony WH-1000XM5", category: .autoEQ, gains: [-2.5, -3.2, -3.8, -2.0, 0.5, 1.2, 2.0, 2.6, 1.8, 2.2]),
        EqualizerPreset(id: "autoeq_hd600", name: "Sennheiser HD 600", category: .autoEQ, gains: [5.0, 3.5, 0.5, -1.2, -0.5, -0.4, 0.2, -1.0, 1.2, 2.0]),
        EqualizerPreset(id: "autoeq_bose_qc_ultra", name: "Bose QC Ultra", category: .autoEQ, gains: [-1.5, -2.2, -2.0, -0.8, 0.6, 1.0, 1.8, 1.2, -0.8, 1.0]),
        EqualizerPreset(id: "autoeq_beats_studio_pro", name: "Beats Studio Pro", category: .autoEQ, gains: [2.2, 1.0, -1.5, -1.2, 0.8, 1.4, 1.0, 1.8, 2.0, 1.5])
    ]
}

struct AudioDSPParameters: Equatable, Sendable {
    var eqEnabled: Bool = false
    var bandGainsDB: [Double] = Array(repeating: 0, count: 10)
    var loudnessNormalizationEnabled: Bool = false
    var trackLoudnessDB: Double? = nil
    var volumeBoostDB: Double = 0
    var spatialAudioEnabled: Bool = false
    var spatialStageWidthDegrees: Double = 45
    var headYawRadians: Double = 0

    nonisolated init(
        eqEnabled: Bool = false,
        bandGainsDB: [Double] = Array(repeating: 0, count: 10),
        loudnessNormalizationEnabled: Bool = false,
        trackLoudnessDB: Double? = nil,
        volumeBoostDB: Double = 0,
        spatialAudioEnabled: Bool = false,
        spatialStageWidthDegrees: Double = 45,
        headYawRadians: Double = 0
    ) {
        self.eqEnabled = eqEnabled
        self.bandGainsDB = bandGainsDB
        self.loudnessNormalizationEnabled = loudnessNormalizationEnabled
        self.trackLoudnessDB = trackLoudnessDB
        self.volumeBoostDB = volumeBoostDB
        self.spatialAudioEnabled = spatialAudioEnabled
        self.spatialStageWidthDegrees = spatialStageWidthDegrees
        self.headYawRadians = headYawRadians
    }

    /// Computes linear gain from loudness normalization (trimming tracks louder than 0 dB target) + user volume boost.
    nonisolated var linearGainMultiplier: Double {
        var totalDB = 0.0
        if loudnessNormalizationEnabled, let loudness = trackLoudnessDB, loudness.isFinite {
            // YouTube loudnessDb > 0 means louder than -14 LUFS; trim hot tracks gently without clipping.
            let compensation = min(0.0, max(-12.0, -loudness))
            totalDB += compensation
        }
        if volumeBoostDB.isFinite && volumeBoostDB > 0 {
            totalDB += min(volumeBoostDB, 9.0)
        }
        guard abs(totalDB) > 0.01 else { return 1.0 }
        return pow(10.0, totalDB / 20.0)
    }

    nonisolated var isProcessingActive: Bool {
        let hasNonZeroEQ = eqEnabled && bandGainsDB.contains { abs($0) > 0.05 }
        let hasGain = abs(linearGainMultiplier - 1.0) > 0.005
        return hasNonZeroEQ || hasGain || spatialAudioEnabled
    }
}

@MainActor
final class AudioEffectsStore: ObservableObject {
    static let shared = AudioEffectsStore()

    @Published var eqEnabled: Bool { didSet { persist() } }
    @Published var bandGainsDB: [Double] { didSet { persist() } }
    @Published var selectedPresetID: String? { didSet { persist() } }
    @Published var loudnessNormalizationEnabled: Bool { didSet { persist() } }
    @Published var volumeBoostDB: Double {
        didSet {
            let clamped = min(max(volumeBoostDB, 0), 9)
            if clamped != volumeBoostDB { volumeBoostDB = clamped; return }
            persist()
        }
    }
    @Published var spatialAudioEnabled: Bool { didSet { persist() } }
    @Published var spatialStageWidthDegrees: Double {
        didSet {
            let clamped = min(max(spatialStageWidthDegrees, 15), 90)
            if clamped != spatialStageWidthDegrees { spatialStageWidthDegrees = clamped; return }
            persist()
        }
    }
    @Published var headTrackingEnabled: Bool { didSet { persist() } }

    var onParametersChanged: ((AudioDSPParameters) -> Void)?

    private let defaults: UserDefaults
    private var isLoading = false
    private static let storageKey = "muso.audioEffects.v1"

    private struct StoredState: Codable {
        let eqEnabled: Bool
        let bandGainsDB: [Double]
        let selectedPresetID: String?
        let loudnessNormalizationEnabled: Bool
        let volumeBoostDB: Double
        let spatialAudioEnabled: Bool
        let spatialStageWidthDegrees: Double
        let headTrackingEnabled: Bool
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let stored = defaults.data(forKey: Self.storageKey)
            .flatMap { try? JSONDecoder().decode(StoredState.self, from: $0) }
        self.eqEnabled = stored?.eqEnabled ?? false
        let loadedBands = stored?.bandGainsDB ?? Array(repeating: 0, count: 10)
        self.bandGainsDB = loadedBands.count == 10 ? loadedBands : Array(repeating: 0, count: 10)
        self.selectedPresetID = stored?.selectedPresetID ?? "flat"
        self.loudnessNormalizationEnabled = stored?.loudnessNormalizationEnabled ?? false
        self.volumeBoostDB = min(max(stored?.volumeBoostDB ?? 0, 0), 9)
        self.spatialAudioEnabled = stored?.spatialAudioEnabled ?? false
        self.spatialStageWidthDegrees = min(max(stored?.spatialStageWidthDegrees ?? 45, 15), 90)
        self.headTrackingEnabled = stored?.headTrackingEnabled ?? false
    }

    func applyPreset(_ preset: EqualizerPreset) {
        isLoading = true
        bandGainsDB = preset.gains
        selectedPresetID = preset.id
        eqEnabled = preset.id != "flat"
        isLoading = false
        persist()
    }

    func setBandGain(_ gainDB: Double, at index: Int) {
        guard bandGainsDB.indices.contains(index) else { return }
        let clamped = min(max(gainDB, -12), 12)
        bandGainsDB[index] = clamped
        selectedPresetID = nil
    }

    func resetEqualizer() {
        applyPreset(EqualizerPreset.allPresets[0])
    }

    func makeParameters(trackLoudnessDB: Double?, headYawRadians: Double = 0) -> AudioDSPParameters {
        AudioDSPParameters(
            eqEnabled: eqEnabled,
            bandGainsDB: bandGainsDB,
            loudnessNormalizationEnabled: loudnessNormalizationEnabled,
            trackLoudnessDB: trackLoudnessDB,
            volumeBoostDB: volumeBoostDB,
            spatialAudioEnabled: spatialAudioEnabled,
            spatialStageWidthDegrees: spatialStageWidthDegrees,
            headYawRadians: headYawRadians
        )
    }

    private func persist() {
        guard !isLoading else { return }
        let state = StoredState(
            eqEnabled: eqEnabled,
            bandGainsDB: bandGainsDB,
            selectedPresetID: selectedPresetID,
            loudnessNormalizationEnabled: loudnessNormalizationEnabled,
            volumeBoostDB: volumeBoostDB,
            spatialAudioEnabled: spatialAudioEnabled,
            spatialStageWidthDegrees: spatialStageWidthDegrees,
            headTrackingEnabled: headTrackingEnabled
        )
        if let data = try? JSONEncoder().encode(state) {
            defaults.set(data, forKey: Self.storageKey)
        }
        onParametersChanged?(makeParameters(trackLoudnessDB: nil))
    }
}

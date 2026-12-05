import Foundation
import Combine

enum LyricsProviderID: String, CaseIterable, Identifiable, Codable, Sendable {
    case lrcmux
    case lrclib
    case youtubeCaptions
    case kugou
    case genius

    var id: String { rawValue }

    var title: String {
        switch self {
        case .lrcmux: return "Lrcmux (Synced / Word-level)"
        case .lrclib: return "LRCLIB (Synced LRC)"
        case .youtubeCaptions: return "YouTube Captions (Timed)"
        case .kugou: return "KuGou (Synced LRC)"
        case .genius: return "Genius (Static)"
        }
    }
}

/// Native CFStringTransform romanizer for Japanese, Korean, Chinese, Cyrillic, Greek, Arabic, and Thai lyrics.
@MainActor
enum LyricsRomanizer {
    nonisolated static func romanize(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, containsNonLatinScript(trimmed) else { return nil }

        let mutable = NSMutableString(string: trimmed)
        CFStringTransform(mutable, nil, kCFStringTransformToLatin, false)
        CFStringTransform(mutable, nil, kCFStringTransformStripCombiningMarks, false)
        let result = (mutable as String).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !result.isEmpty, result.caseInsensitiveCompare(trimmed) != .orderedSame else { return nil }
        return result
    }

    nonisolated static func containsNonLatinScript(_ text: String) -> Bool {
        for scalar in text.unicodeScalars {
            let v = scalar.value
            // Hiragana, Katakana, CJK Unified, Hangul, Cyrillic, Greek, Arabic, Hebrew, Devanagari, Thai
            if (0x3040...0x30FF).contains(v)
                || (0x4E00...0x9FFF).contains(v)
                || (0xAC00...0xD7AF).contains(v)
                || (0x1100...0x11FF).contains(v)
                || (0x0400...0x04FF).contains(v)
                || (0x0370...0x03FF).contains(v)
                || (0x0600...0x06FF).contains(v)
                || (0x0900...0x097F).contains(v)
                || (0x0E00...0x0E7F).contains(v) {
                return true
            }
        }
        return false
    }
}

@MainActor
final class LyricsPreferencesStore: ObservableObject {
    static let shared = LyricsPreferencesStore()

    @Published var providerOrder: [LyricsProviderID] {
        didSet { persist() }
    }
    @Published var disabledProviders: Set<LyricsProviderID> {
        didSet { persist() }
    }
    @Published var showRomanization: Bool {
        didSet { defaults.set(showRomanization, forKey: Self.romanizationKey) }
    }
    @Published private(set) var customLyricsCount: Int = 0

    private let defaults: UserDefaults
    private var customLyricsMap: [String: String] = [:]
    private let customLyricsURL: URL

    private static let orderKey = "muso.lyrics.providerOrder.v1"
    private static let disabledKey = "muso.lyrics.disabledProviders.v1"
    private static let romanizationKey = "muso.lyrics.showRomanization"

    init(defaults: UserDefaults = .standard, customLyricsURL: URL? = nil) {
        self.defaults = defaults
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        self.customLyricsURL = customLyricsURL ?? appSupport.appendingPathComponent("Muso/CustomLyrics-v1.json")

        let storedOrder = (defaults.stringArray(forKey: Self.orderKey) ?? [])
            .compactMap(LyricsProviderID.init(rawValue:))
        var merged = storedOrder
        for provider in LyricsProviderID.allCases where !merged.contains(provider) {
            merged.append(provider)
        }
        self.providerOrder = merged
        self.disabledProviders = Set((defaults.stringArray(forKey: Self.disabledKey) ?? [])
            .compactMap(LyricsProviderID.init(rawValue:)))
        self.showRomanization = defaults.object(forKey: Self.romanizationKey) as? Bool ?? true
        loadCustomLyrics()
    }

    var enabledOrderedProviders: [LyricsProviderID] {
        providerOrder.filter { !disabledProviders.contains($0) }
    }

    func isEnabled(_ provider: LyricsProviderID) -> Bool {
        !disabledProviders.contains(provider)
    }

    func setEnabled(_ enabled: Bool, for provider: LyricsProviderID) {
        if enabled {
            disabledProviders.remove(provider)
        } else {
            disabledProviders.insert(provider)
        }
    }

    func moveProviders(fromOffsets offsets: IndexSet, toOffset destination: Int) {
        let moving = offsets.sorted().compactMap { providerOrder.indices.contains($0) ? providerOrder[$0] : nil }
        guard !moving.isEmpty else { return }
        var remaining: [LyricsProviderID] = []
        var adjustedDest = destination
        for (idx, item) in providerOrder.enumerated() {
            if offsets.contains(idx) {
                if idx < destination { adjustedDest -= 1 }
            } else {
                remaining.append(item)
            }
        }
        let insertIndex = max(0, min(adjustedDest, remaining.count))
        remaining.insert(contentsOf: moving, at: insertIndex)
        providerOrder = remaining
    }

    func customLyrics(for videoID: String) -> String? {
        let value = customLyricsMap[videoID]?.trimmingCharacters(in: .whitespacesAndNewlines)
        return (value?.isEmpty == false) ? value : nil
    }

    func saveCustomLyrics(_ text: String, for videoID: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            customLyricsMap.removeValue(forKey: videoID)
        } else {
            customLyricsMap[videoID] = trimmed
        }
        saveCustomLyricsToDisk()
    }

    func deleteCustomLyrics(for videoID: String) {
        customLyricsMap.removeValue(forKey: videoID)
        saveCustomLyricsToDisk()
    }

    func allCustomLyrics() -> [String: String] {
        customLyricsMap
    }

    func importCustomLyrics(_ imported: [String: String]) {
        for (id, text) in imported {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            if !id.isEmpty && !trimmed.isEmpty {
                customLyricsMap[id] = trimmed
            }
        }
        saveCustomLyricsToDisk()
    }

    private func persist() {
        defaults.set(providerOrder.map(\.rawValue), forKey: Self.orderKey)
        defaults.set(disabledProviders.map(\.rawValue), forKey: Self.disabledKey)
    }

    private func loadCustomLyrics() {
        guard let data = try? Data(contentsOf: customLyricsURL),
              let decoded = try? JSONDecoder().decode([String: String].self, from: data) else {
            customLyricsMap = [:]
            customLyricsCount = 0
            return
        }
        customLyricsMap = decoded
        customLyricsCount = decoded.count
    }

    private func saveCustomLyricsToDisk() {
        customLyricsCount = customLyricsMap.count
        do {
            try FileManager.default.createDirectory(at: customLyricsURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(customLyricsMap)
            try data.write(to: customLyricsURL, options: .atomic)
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            var mutable = customLyricsURL
            try? mutable.setResourceValues(values)
        } catch {
            /* Keep in-memory custom lyrics if disk write fails. */
        }
    }
}

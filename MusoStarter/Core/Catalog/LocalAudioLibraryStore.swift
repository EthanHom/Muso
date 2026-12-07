import Foundation
import AVFoundation
import Combine
import UniformTypeIdentifiers

struct LocalAudioTrack: Identifiable, Codable, Equatable, Sendable {
    let id: String
    let title: String
    let artist: String
    let album: String?
    let fileName: String
    let artworkFileName: String?
    let durationSeconds: Double
    let fileSizeBytes: Int64
    let codec: String
    let container: String
    let importedAt: Date

    var asMusicVideo: MusicVideo {
        MusicVideo(
            id: id,
            title: title,
            channelTitle: artist.isEmpty ? "Local Audio" : artist,
            thumbnailURL: nil
        )
    }

    var audioInfo: AudioStreamMetadata {
        AudioStreamMetadata(
            codec: codec,
            container: container,
            bitrateKbps: durationSeconds > 1 ? Int((Double(fileSizeBytes * 8) / durationSeconds / 1000.0).rounded()) : nil,
            isOffline: true
        )
    }
}

@MainActor
final class LocalAudioLibraryStore: ObservableObject {
    static let shared = LocalAudioLibraryStore()
    static let supportedContentTypes: [UTType] = [.audio, .mp3, .mpeg4Audio, .wav, .aiff, UTType(filenameExtension: "flac") ?? .audio]

    @Published private(set) var tracks: [LocalAudioTrack] = []
    @Published private(set) var isImporting = false
    @Published var lastError: String?

    private let fileManager: FileManager
    private let baseDirectory: URL
    private let audioDirectory: URL
    private let artworkDirectory: URL
    private let metadataURL: URL

    init(fileManager: FileManager = .default) {
        self.fileManager = fileManager
        let appSupport = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fileManager.temporaryDirectory
        self.baseDirectory = appSupport.appendingPathComponent("Muso/LocalAudio", isDirectory: true)
        self.audioDirectory = baseDirectory.appendingPathComponent("Audio", isDirectory: true)
        self.artworkDirectory = baseDirectory.appendingPathComponent("Artwork", isDirectory: true)
        self.metadataURL = baseDirectory.appendingPathComponent("local-tracks.json")
        ensureDirectories()
        load()
    }

    var formattedStorageSize: String {
        let total = tracks.reduce(Int64(0)) { $0 + max(0, $1.fileSizeBytes) }
        return ByteCountFormatter.string(fromByteCount: total, countStyle: .file)
    }

    func isLocalTrackID(_ id: String) -> Bool {
        id.hasPrefix("local_")
    }

    func audioURL(for trackID: String) -> URL? {
        guard let track = tracks.first(where: { $0.id == trackID }),
              !track.fileName.contains("/"), !track.fileName.contains("..") else { return nil }
        let url = audioDirectory.appendingPathComponent(track.fileName)
        return fileManager.fileExists(atPath: url.path) ? url : nil
    }

    func artworkURL(for trackID: String) -> URL? {
        guard let track = tracks.first(where: { $0.id == trackID }),
              let artName = track.artworkFileName,
              !artName.contains("/"), !artName.contains("..") else { return nil }
        let url = artworkDirectory.appendingPathComponent(artName)
        return fileManager.fileExists(atPath: url.path) ? url : nil
    }

    func audioInfo(for trackID: String) -> AudioStreamMetadata? {
        tracks.first(where: { $0.id == trackID })?.audioInfo
    }

    func importFiles(from urls: [URL]) async -> Int {
        guard !urls.isEmpty else { return 0 }
        isImporting = true
        lastError = nil
        defer { isImporting = false }
        ensureDirectories()

        var importedCount = 0
        for sourceURL in urls {
            let scoped = sourceURL.startAccessingSecurityScopedResource()
            defer { if scoped { sourceURL.stopAccessingSecurityScopedResource() } }

            let ext = Self.sanitizedExtension(sourceURL.pathExtension)
            let id = "local_\(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(16))"
            let fileName = "\(id).\(ext)"
            let destURL = audioDirectory.appendingPathComponent(fileName)

            do {
                if fileManager.fileExists(atPath: destURL.path) {
                    try fileManager.removeItem(at: destURL)
                }
                try fileManager.copyItem(at: sourceURL, to: destURL)
                excludeFromBackup(destURL)

                let attrs = try? fileManager.attributesOfItem(atPath: destURL.path)
                let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
                let extracted = await Self.extractMetadata(from: destURL, fallbackName: sourceURL.deletingPathExtension().lastPathComponent)

                var artworkFileName: String?
                if let artData = extracted.artworkData, artData.count <= 8_000_000 {
                    let artName = "\(id).jpg"
                    let artDest = artworkDirectory.appendingPathComponent(artName)
                    if (try? artData.write(to: artDest, options: .atomic)) != nil {
                        excludeFromBackup(artDest)
                        artworkFileName = artName
                    }
                }

                let track = LocalAudioTrack(
                    id: id,
                    title: extracted.title,
                    artist: extracted.artist,
                    album: extracted.album,
                    fileName: fileName,
                    artworkFileName: artworkFileName,
                    durationSeconds: extracted.durationSeconds,
                    fileSizeBytes: size,
                    codec: Self.codecLabel(forExtension: ext),
                    container: ext.uppercased(),
                    importedAt: Date()
                )
                tracks.insert(track, at: 0)
                importedCount += 1
            } catch {
                lastError = "Could not import \(sourceURL.lastPathComponent): \(error.localizedDescription)"
            }
        }

        if importedCount > 0 {
            save()
        }
        return importedCount
    }

    func delete(trackID: String) {
        guard let index = tracks.firstIndex(where: { $0.id == trackID }) else { return }
        let removed = tracks.remove(at: index)
        try? fileManager.removeItem(at: audioDirectory.appendingPathComponent(removed.fileName))
        if let art = removed.artworkFileName {
            try? fileManager.removeItem(at: artworkDirectory.appendingPathComponent(art))
        }
        save()
    }

    private func ensureDirectories() {
        try? fileManager.createDirectory(at: audioDirectory, withIntermediateDirectories: true)
        try? fileManager.createDirectory(at: artworkDirectory, withIntermediateDirectories: true)
        excludeFromBackup(baseDirectory)
    }

    private func excludeFromBackup(_ url: URL) {
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var mutable = url
        try? mutable.setResourceValues(values)
    }

    private func load() {
        guard let data = try? Data(contentsOf: metadataURL),
              let decoded = try? JSONDecoder().decode([LocalAudioTrack].self, from: data) else {
            tracks = []
            return
        }
        tracks = decoded.filter {
            !$0.fileName.contains("/") && fileManager.fileExists(atPath: audioDirectory.appendingPathComponent($0.fileName).path)
        }
    }

    private func save() {
        ensureDirectories()
        if let data = try? JSONEncoder().encode(tracks) {
            try? data.write(to: metadataURL, options: .atomic)
            excludeFromBackup(metadataURL)
        }
    }

    private struct ExtractedMeta: Sendable {
        let title: String
        let artist: String
        let album: String?
        let durationSeconds: Double
        let artworkData: Data?
    }

    nonisolated private static func extractMetadata(from url: URL, fallbackName: String) async -> ExtractedMeta {
        let asset = AVURLAsset(url: url)
        let rawDuration = (try? await asset.load(.duration).seconds) ?? 0
        let duration = rawDuration.isFinite && rawDuration > 0 ? rawDuration : 0
        let items = (try? await asset.load(.commonMetadata)) ?? []

        var title = ""
        var artist = ""
        var album: String?
        var artworkData: Data?

        for item in items {
            guard let key = item.commonKey else { continue }
            switch key {
            case .commonKeyTitle:
                if let val = try? await item.load(.stringValue), !val.isEmpty { title = val }
            case .commonKeyArtist:
                if let val = try? await item.load(.stringValue), !val.isEmpty { artist = val }
            case .commonKeyAlbumName:
                if let val = try? await item.load(.stringValue), !val.isEmpty { album = val }
            case .commonKeyArtwork:
                if artworkData == nil, let data = try? await item.load(.dataValue), !data.isEmpty {
                    artworkData = data
                }
            default:
                break
            }
        }

        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanFallback = fallbackName.trimmingCharacters(in: .whitespacesAndNewlines)
        return ExtractedMeta(
            title: cleanTitle.isEmpty ? (cleanFallback.isEmpty ? "Audio File" : cleanFallback) : cleanTitle,
            artist: artist.trimmingCharacters(in: .whitespacesAndNewlines),
            album: album?.trimmingCharacters(in: .whitespacesAndNewlines),
            durationSeconds: duration,
            artworkData: artworkData
        )
    }

    nonisolated private static func sanitizedExtension(_ ext: String) -> String {
        let lower = ext.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        let allowed = Set(["mp3", "m4a", "flac", "wav", "aac", "aiff", "aif", "mp4", "alac", "ogg", "opus"])
        return allowed.contains(lower) ? lower : "m4a"
    }

    nonisolated private static func codecLabel(forExtension ext: String) -> String {
        switch ext.lowercased() {
        case "mp3": return "MP3"
        case "flac": return "FLAC"
        case "wav": return "PCM"
        case "aiff", "aif": return "AIFF"
        case "alac": return "ALAC"
        case "opus": return "Opus"
        default: return "AAC"
        }
    }
}

import Foundation

/// Shared now-playing snapshot persisted to Application Support (and App Group when configured in Xcode)
/// so a WidgetKit Home Screen extension can display current track state immediately.
struct NowPlayingWidgetSnapshot: Codable, Equatable, Sendable {
    let trackID: String
    let title: String
    let artist: String
    let artworkURL: URL?
    let isPlaying: Bool
    let isOffline: Bool
    let updatedAt: Date
}

@MainActor
enum WidgetSnapshotStore {
    static let appGroupIdentifier = "group.niwong.MusoStarter"

    static func write(_ snapshot: NowPlayingWidgetSnapshot?) {
        let urls = candidateURLs()
        guard !urls.isEmpty else { return }
        if let snapshot {
            guard let data = try? JSONEncoder().encode(snapshot) else { return }
            for url in urls {
                try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? data.write(to: url, options: .atomic)
            }
        } else {
            for url in urls {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }

    static func readLatest() -> NowPlayingWidgetSnapshot? {
        for url in candidateURLs() {
            if let data = try? Data(contentsOf: url),
               let snapshot = try? JSONDecoder().decode(NowPlayingWidgetSnapshot.self, from: data) {
                return snapshot
            }
        }
        return nil
    }

    private static func candidateURLs() -> [URL] {
        var result: [URL] = []
        if let groupURL = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroupIdentifier) {
            result.append(groupURL.appendingPathComponent("NowPlayingSnapshot.json"))
        }
        if let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first {
            result.append(appSupport.appendingPathComponent("Muso/NowPlayingSnapshot.json"))
        }
        return result
    }
}

import AppIntents
import Foundation

@available(iOS 16.0, *)
enum SiriMusicSource: String, AppEnum {
    case all
    case youtube
    case soundCloud

    static var typeDisplayRepresentation: TypeDisplayRepresentation { "Music Source" }
    static var caseDisplayRepresentations: [SiriMusicSource: DisplayRepresentation] {
        [
            .all: "YouTube & SoundCloud",
            .youtube: "YouTube Music",
            .soundCloud: "SoundCloud"
        ]
    }
}

@available(iOS 16.0, *)
struct LibraryPlaylistEntity: AppEntity, Identifiable, Hashable {
    static var typeDisplayRepresentation = TypeDisplayRepresentation(name: "Playlist")
    static var defaultQuery = LibraryPlaylistQuery()
    var id: String
    var name: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

@available(iOS 16.0, *)
struct LibraryPlaylistQuery: EntityStringQuery {
    private func allEntities() -> [LibraryPlaylistEntity] {
        var entities: [LibraryPlaylistEntity] = []
        let likedTracks = YouTubeSyncService.likedTracksForCurrentAccount()
        if !likedTracks.isEmpty {
            entities.append(LibraryPlaylistEntity(id: YouTubeSyncService.likedPlaylistIdentifier, name: "Liked Songs"))
        }
        let userPlaylists = LibraryStore.playlistsForCurrentAccount()
            .map { LibraryPlaylistEntity(id: $0.id.uuidString, name: $0.name) }
        entities.append(contentsOf: userPlaylists)
        return entities
    }

    func entities(for identifiers: [String]) async throws -> [LibraryPlaylistEntity] {
        let wanted = Set(identifiers)
        return allEntities().filter { wanted.contains($0.id) }
    }

    func suggestedEntities() async throws -> [LibraryPlaylistEntity] {
        allEntities()
    }

    func entities(matching string: String) async throws -> [LibraryPlaylistEntity] {
        let cleaned = MusoPlaybackHub.cleanedPlaylistQuery(string)
        let query = cleaned.isEmpty ? string.trimmingCharacters(in: .whitespacesAndNewlines) : cleaned
        guard !query.isEmpty else { return allEntities() }
        let all = allEntities()
        let exact = all.filter { $0.name.localizedCaseInsensitiveCompare(query) == .orderedSame }
        if !exact.isEmpty { return exact }
        return all.filter {
            $0.name.localizedCaseInsensitiveContains(query) || query.localizedCaseInsensitiveContains($0.name)
        }
    }
}

@available(iOS 16.0, *)
struct PlayLibraryPlaylistIntent: AppIntent {
    static var title: LocalizedStringResource = "Play Playlist"
    static var description = IntentDescription("Start playing a playlist or Liked Songs from your Muso library.")
    static var openAppWhenRun = true

    @Parameter(title: "Playlist", requestValueDialog: IntentDialog("Which playlist should Muso play?"))
    var playlist: LibraryPlaylistEntity

    func perform() async throws -> some IntentResult & OpensIntent {
        if playlist.id == YouTubeSyncService.likedPlaylistIdentifier {
            let url = URL(string: "muso://liked")!
            return .result(opensIntent: OpenURLIntent(url))
        }
        let url = URL(string: "muso://playlist/\(playlist.id)")!
        return .result(opensIntent: OpenURLIntent(url))
    }
}

@available(iOS 16.0, *)
struct PlayLikedSongsIntent: AppIntent {
    static var title: LocalizedStringResource = "Play Liked Songs"
    static var description = IntentDescription("Start playing your Liked Songs playlist in Muso.")
    static var openAppWhenRun = true

    func perform() async throws -> some IntentResult & OpensIntent {
        let url = URL(string: "muso://liked")!
        return .result(opensIntent: OpenURLIntent(url))
    }
}

@available(iOS 16.0, *)
struct PlaySongInMusoIntent: AppIntent {
    static var title: LocalizedStringResource = "Play a Song in Muso"
    static var description = IntentDescription("Search YouTube Music or SoundCloud and play a song or artist in Muso.")
    static var openAppWhenRun = true

    @Parameter(title: "Song or Artist", requestValueDialog: IntentDialog("What song or artist should Muso play?"))
    var query: String

    @Parameter(title: "Source", default: .all)
    var source: SiriMusicSource

    func perform() async throws -> some IntentResult & OpensIntent {
        var components = URLComponents()
        components.scheme = "muso"
        components.host = "play"
        components.queryItems = [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "source", value: source.rawValue)
        ]
        let url = components.url ?? URL(string: "muso://play")!
        return .result(opensIntent: OpenURLIntent(url))
    }
}

@available(iOS 16.0, *)
struct PlayDownloadsIntent: AppIntent {
    static var title: LocalizedStringResource = "Play Offline Downloads"
    static var description = IntentDescription("Shuffle and play your downloaded songs and local audio files in Muso.")
    static var openAppWhenRun = true

    func perform() async throws -> some IntentResult & OpensIntent {
        let url = URL(string: "muso://downloads")!
        return .result(opensIntent: OpenURLIntent(url))
    }
}

@available(iOS 16.0, *)
struct TogglePlaybackIntent: AppIntent {
    static var title: LocalizedStringResource = "Play or Pause Muso"
    static var description = IntentDescription("Toggle playback in Muso.")
    static var openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult {
        MusoPlaybackHub.shared.togglePlayPause()
        return .result()
    }
}

@available(iOS 16.0, *)
struct NextTrackIntent: AppIntent {
    static var title: LocalizedStringResource = "Skip to Next Song"
    static var description = IntentDescription("Skip to the next track in Muso.")
    static var openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult {
        MusoPlaybackHub.shared.next()
        return .result()
    }
}

@available(iOS 16.0, *)
struct PreviousTrackIntent: AppIntent {
    static var title: LocalizedStringResource = "Previous Song"
    static var description = IntentDescription("Return to the previous track in Muso.")
    static var openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult {
        MusoPlaybackHub.shared.previous()
        return .result()
    }
}

@available(iOS 16.0, *)
struct ToggleShuffleIntent: AppIntent {
    static var title: LocalizedStringResource = "Toggle Shuffle in Muso"
    static var description = IntentDescription("Turn shuffle on or off for the current queue in Muso.")
    static var openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult {
        MusoPlaybackHub.shared.toggleShuffle()
        return .result()
    }
}

@available(iOS 16.0, *)
struct MusoAppShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: PlayLibraryPlaylistIntent(),
            phrases: [
                "Play playlist \(\.$playlist) in \(.applicationName)",
                "Play playlist \(\.$playlist) on \(.applicationName)",
                "Play \(\.$playlist) playlist in \(.applicationName)",
                "Play \(\.$playlist) on \(.applicationName)"
            ],
            shortTitle: "Play Playlist",
            systemImageName: "music.note.list"
        )
        AppShortcut(
            intent: PlayLikedSongsIntent(),
            phrases: [
                "Play my liked songs in \(.applicationName)",
                "Play liked songs on \(.applicationName)"
            ],
            shortTitle: "Play Liked Songs",
            systemImageName: "heart.fill"
        )
        AppShortcut(
            intent: PlaySongInMusoIntent(),
            phrases: [
                "Play a song on \(.applicationName)",
                "Play music on \(.applicationName)",
                "Play from \(\.$source) on \(.applicationName)"
            ],
            shortTitle: "Play a Song",
            systemImageName: "play.circle.fill"
        )
        AppShortcut(
            intent: PlayDownloadsIntent(),
            phrases: [
                "Play my downloads on \(.applicationName)",
                "Play offline music in \(.applicationName)"
            ],
            shortTitle: "Play Downloads",
            systemImageName: "arrow.down.circle.fill"
        )
        AppShortcut(
            intent: NextTrackIntent(),
            phrases: [
                "Skip song in \(.applicationName)",
                "Next track in \(.applicationName)"
            ],
            shortTitle: "Next Song",
            systemImageName: "forward.end.fill"
        )
    }
}

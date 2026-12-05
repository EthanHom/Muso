import Foundation
import Combine

/// Central playback & catalog coordinator shared by Siri (AppIntents + INPlayMediaIntent),
/// Apple Watch (WatchConnectivity), CarPlay (CPTemplateApplicationSceneDelegate), and deep links.
@MainActor
final class MusoPlaybackHub {
    static let shared = MusoPlaybackHub()

    weak var player: AVPlayerService?
    weak var library: LibraryStore?
    weak var history: ListeningHistoryStore?
    weak var downloads: DownloadManager?
    weak var auth: GoogleAuthStore?

    /// Unified search resolver returning tracks from YouTube and/or SoundCloud.
    var searchTracks: ((String, String?) async -> [MusicVideo])?
    var onOpenPlayerRequested: (() -> Void)?

    private init() {}

    func configure(
        player: AVPlayerService,
        library: LibraryStore,
        history: ListeningHistoryStore,
        downloads: DownloadManager,
        auth: GoogleAuthStore,
        searchTracks: @escaping (String, String?) async -> [MusicVideo]
    ) {
        self.player = player
        self.library = library
        self.history = history
        self.downloads = downloads
        self.auth = auth
        self.searchTracks = searchTracks
        WatchConnectivityManager.shared.activate()
        WatchConnectivityManager.shared.publishSnapshot()
        CarPlaySceneDelegate.refreshIfConnected()
    }

    func notifyStateChanged() {
        WatchConnectivityManager.shared.publishSnapshot()
        CarPlaySceneDelegate.refreshIfConnected()
    }

    /// Searches local playlists, offline downloads, local files, and online catalogs (YouTube / SoundCloud) and starts playback.
    @discardableResult
    func playQuery(_ rawQuery: String, source: String? = nil) async -> Bool {
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty, let player else { return false }

        // 1. Check exact/close playlist name match in user's library first.
        if source == nil || source == "all",
           let playlist = library?.playlists.first(where: {
               $0.name.localizedCaseInsensitiveCompare(query) == .orderedSame
           }), !playlist.tracks.isEmpty {
            player.playVideos(playlist.tracks)
            onOpenPlayerRequested?()
            notifyStateChanged()
            return true
        }

        // 2. Check direct YouTube or SoundCloud URL.
        if let scURL = SoundCloudInput.trackURL(from: query),
           let scTrack = try? await SoundCloudService.shared.resolveTrack(from: scURL) {
            player.playVideo(scTrack)
            onOpenPlayerRequested?()
            notifyStateChanged()
            return true
        }

        // 3. Search online providers (YouTube / SoundCloud).
        if let results = await searchTracks?(query, source), !results.isEmpty {
            player.playVideos(results)
            onOpenPlayerRequested?()
            notifyStateChanged()
            return true
        }

        // 4. Offline fallback: match downloaded songs or imported local files.
        let offlinePool = (downloads?.tracks.map(\.video) ?? []) + LocalAudioLibraryStore.shared.tracks.map(\.asMusicVideo)
        let localMatches = offlinePool.filter {
            $0.title.localizedCaseInsensitiveContains(query) || $0.channelTitle.localizedCaseInsensitiveContains(query)
        }
        if !localMatches.isEmpty {
            player.playVideos(localMatches)
            onOpenPlayerRequested?()
            notifyStateChanged()
            return true
        }
        return false
    }

    @discardableResult
    func playPlaylist(id: UUID) -> Bool {
        guard let player,
              let playlist = library?.playlists.first(where: { $0.id == id }),
              !playlist.tracks.isEmpty else { return false }
        player.playVideos(playlist.tracks)
        onOpenPlayerRequested?()
        notifyStateChanged()
        return true
    }

    @discardableResult
    func playDownloads(shuffled: Bool = false) -> Bool {
        guard let player else { return false }
        var tracks = (downloads?.tracks.map(\.video) ?? []) + LocalAudioLibraryStore.shared.tracks.map(\.asMusicVideo)
        guard !tracks.isEmpty else { return false }
        if shuffled { tracks.shuffle() }
        player.playVideos(tracks)
        onOpenPlayerRequested?()
        notifyStateChanged()
        return true
    }

    func togglePlayPause() {
        guard let player else { return }
        if player.isPlaying { player.pause() } else { player.play() }
        notifyStateChanged()
    }

    func play() {
        player?.play()
        notifyStateChanged()
    }

    func pause() {
        player?.pause()
        notifyStateChanged()
    }

    func next() {
        player?.next()
        notifyStateChanged()
    }

    func previous() {
        player?.previous()
        notifyStateChanged()
    }

    func toggleShuffle() {
        player?.toggleShuffle()
        notifyStateChanged()
    }

    func cycleRepeat() {
        player?.cycleRepeatMode()
        notifyStateChanged()
    }

    func toggleLikeCurrent() {
        guard let entry = player?.queueStore.current, let auth else { return }
        let wasLiked = YouTubeSyncService.shared.isLiked(entry.video.id)
        ContentFilterAndRecsStore.shared.recordLike(entry.video, liked: !wasLiked)
        Task {
            await YouTubeSyncService.shared.toggleLike(video: entry.video, auth: auth)
            notifyStateChanged()
        }
    }

    func seek(to seconds: Double) {
        player?.seek(to: seconds)
        notifyStateChanged()
    }
}

import Foundation
import UIKit
#if canImport(CarPlay)
import CarPlay
#endif

/// Native Apple CarPlay audio interface providing Recent, Playlists, Offline Downloads, and Now Playing tabs.
#if canImport(CarPlay)
@objc(CarPlaySceneDelegate)
@MainActor
final class CarPlaySceneDelegate: UIResponder, CPTemplateApplicationSceneDelegate {
    private static weak var activeDelegate: CarPlaySceneDelegate?
    private var interfaceController: CPInterfaceController?
    private var recentTab: CPListTemplate?
    private var playlistsTab: CPListTemplate?
    private var downloadsTab: CPListTemplate?

    static func refreshIfConnected() {
        activeDelegate?.reloadAllTabs()
    }

    func templateApplicationScene(
        _ templateApplicationScene: CPTemplateApplicationScene,
        didConnect interfaceController: CPInterfaceController
    ) {
        self.interfaceController = interfaceController
        Self.activeDelegate = self
        configureNowPlayingTemplate()

        let recent = makeRecentTab()
        let playlists = makePlaylistsTab()
        let downloads = makeDownloadsTab()
        self.recentTab = recent
        self.playlistsTab = playlists
        self.downloadsTab = downloads

        let tabBar = CPTabBarTemplate(templates: [recent, playlists, downloads])
        interfaceController.setRootTemplate(tabBar, animated: true, completion: nil)
    }

    func templateApplicationScene(
        _ templateApplicationScene: CPTemplateApplicationScene,
        didDisconnectInterfaceController interfaceController: CPInterfaceController
    ) {
        if Self.activeDelegate === self {
            Self.activeDelegate = nil
        }
        self.interfaceController = nil
        self.recentTab = nil
        self.playlistsTab = nil
        self.downloadsTab = nil
    }

    // MARK: - Templates

    private func configureNowPlayingTemplate() {
        let nowPlaying = CPNowPlayingTemplate.shared
        nowPlaying.isUpNextButtonEnabled = true
        nowPlaying.isAlbumArtistButtonEnabled = false

        let shuffleButton = CPNowPlayingShuffleButton { _ in
            Task { @MainActor in
                MusoPlaybackHub.shared.toggleShuffle()
            }
        }
        let repeatButton = CPNowPlayingRepeatButton { _ in
            Task { @MainActor in
                MusoPlaybackHub.shared.cycleRepeat()
            }
        }
        let heartImage = UIImage(systemName: "heart.fill") ?? UIImage()
        let likeButton = CPNowPlayingImageButton(image: heartImage) { _ in
            Task { @MainActor in
                MusoPlaybackHub.shared.toggleLikeCurrent()
            }
        }
        nowPlaying.updateNowPlayingButtons([shuffleButton, repeatButton, likeButton])
    }

    private func reloadAllTabs() {
        recentTab?.updateSections(makeRecentSections())
        playlistsTab?.updateSections(makePlaylistSections())
        downloadsTab?.updateSections(makeDownloadSections())
    }

    private func makeRecentTab() -> CPListTemplate {
        let template = CPListTemplate(title: "Recent", sections: makeRecentSections())
        template.tabTitle = "Recent"
        template.tabImage = UIImage(systemName: "clock.fill")
        template.emptyViewTitleVariants = ["No Recent Songs"]
        template.emptyViewSubtitleVariants = ["Play music on your iPhone to see it here."]
        return template
    }

    private func makePlaylistsTab() -> CPListTemplate {
        let template = CPListTemplate(title: "Playlists", sections: makePlaylistSections())
        template.tabTitle = "Playlists"
        template.tabImage = UIImage(systemName: "music.note.list")
        template.emptyViewTitleVariants = ["No Playlists Yet"]
        template.emptyViewSubtitleVariants = ["Create playlists in Muso on iPhone."]
        return template
    }

    private func makeDownloadsTab() -> CPListTemplate {
        let template = CPListTemplate(title: "Offline", sections: makeDownloadSections())
        template.tabTitle = "Offline"
        template.tabImage = UIImage(systemName: "arrow.down.circle.fill")
        template.emptyViewTitleVariants = ["No Offline Songs"]
        template.emptyViewSubtitleVariants = ["Download songs or import local audio files in Muso."]
        return template
    }

    private func makeRecentSections() -> [CPListSection] {
        let hub = MusoPlaybackHub.shared
        var sections: [CPListSection] = []

        if let current = hub.player?.queueStore.current?.video {
            let nowItem = CPListItem(
                text: current.title,
                detailText: "Now Playing · \(VideoArtistResolver.shared.artist(for: current))"
            )
            nowItem.isPlaying = hub.player?.isPlaying ?? false
            nowItem.handler = { [weak self] _, completion in
                Task { @MainActor in
                    self?.pushNowPlaying()
                }
                completion()
            }
            sections.append(CPListSection(items: [nowItem], header: "Now Playing", sectionIndexTitle: nil))
        }

        let recentTracks = Array((hub.history?.recent ?? []).prefix(25))
        if !recentTracks.isEmpty {
            let items = recentTracks.enumerated().map { index, video -> CPListItem in
                let item = CPListItem(text: video.title, detailText: VideoArtistResolver.shared.artist(for: video))
                item.handler = { [weak self] _, completion in
                    Task { @MainActor in
                        MusoPlaybackHub.shared.player?.playVideos(recentTracks, startAt: index)
                        self?.pushNowPlaying()
                    }
                    completion()
                }
                return item
            }
            sections.append(CPListSection(items: items, header: "Recently Played", sectionIndexTitle: nil))
        }
        return sections
    }

    private func makePlaylistSections() -> [CPListSection] {
        let playlists = MusoPlaybackHub.shared.library?.playlists ?? []
        guard !playlists.isEmpty else { return [] }
        let items = playlists.map { playlist -> CPListItem in
            let item = CPListItem(
                text: playlist.name,
                detailText: "\(playlist.tracks.count) songs"
            )
            item.handler = { [weak self] _, completion in
                Task { @MainActor in
                    _ = MusoPlaybackHub.shared.playPlaylist(id: playlist.id)
                    self?.pushNowPlaying()
                }
                completion()
            }
            return item
        }
        return [CPListSection(items: items)]
    }

    private func makeDownloadSections() -> [CPListSection] {
        let downloaded = MusoPlaybackHub.shared.downloads?.tracks.map(\.video) ?? []
        let local = LocalAudioLibraryStore.shared.tracks.map(\.asMusicVideo)
        let allOffline = downloaded + local
        guard !allOffline.isEmpty else { return [] }

        var sections: [CPListSection] = []
        let shuffleAll = CPListItem(text: "Shuffle All Offline (\(allOffline.count))", detailText: "Downloads & Local Files")
        shuffleAll.handler = { [weak self] _, completion in
            Task { @MainActor in
                _ = MusoPlaybackHub.shared.playDownloads(shuffled: true)
                self?.pushNowPlaying()
            }
            completion()
        }
        sections.append(CPListSection(items: [shuffleAll]))

        let trackItems = allOffline.prefix(40).enumerated().map { index, video -> CPListItem in
            let item = CPListItem(text: video.title, detailText: VideoArtistResolver.shared.artist(for: video))
            item.handler = { [weak self] _, completion in
                Task { @MainActor in
                    MusoPlaybackHub.shared.player?.playVideos(allOffline, startAt: index)
                    self?.pushNowPlaying()
                }
                completion()
            }
            return item
        }
        sections.append(CPListSection(items: trackItems, header: "Offline Library", sectionIndexTitle: nil))
        return sections
    }

    private func pushNowPlaying() {
        guard let controller = interfaceController else { return }
        if controller.topTemplate !== CPNowPlayingTemplate.shared {
            controller.pushTemplate(CPNowPlayingTemplate.shared, animated: true, completion: nil)
        }
    }
}
#else
@MainActor
enum CarPlaySceneDelegate {
    static func refreshIfConnected() {}
}
#endif

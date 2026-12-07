import Foundation
import Intents

/// Handles native Siri media requests such as "Hey Siri, play Blinding Lights on Muso"
/// via in-app `INPlayMediaIntentHandling` without requiring a separate Intents extension target.
final class SiriMediaIntentHandler: NSObject, INPlayMediaIntentHandling, @unchecked Sendable {
    nonisolated override init() {
        super.init()
    }

    nonisolated func resolveMediaItems(for intent: INPlayMediaIntent) async -> [INPlayMediaMediaItemResolutionResult] {
        let query = Self.extractQuery(from: intent)
        guard !query.isEmpty else {
            return [.unsupported()]
        }
        let item = INMediaItem(
            identifier: query,
            title: query,
            type: .song,
            artwork: nil
        )
        return [.success(with: item)]
    }

    nonisolated func handle(intent: INPlayMediaIntent) async -> INPlayMediaIntentResponse {
        let query = Self.extractQuery(from: intent)
        let shuffle = intent.playShuffled ?? false
        guard !query.isEmpty else {
            let started = await MainActor.run {
                MusoPlaybackHub.shared.playDownloads(shuffled: shuffle)
            }
            return INPlayMediaIntentResponse(code: started ? .success : .failureUnknownMediaType, userActivity: nil)
        }

        let started = await MusoPlaybackHub.shared.playQuery(query)
        if started && shuffle {
            await MainActor.run {
                if MusoPlaybackHub.shared.player?.queueStore.isShuffled == false {
                    MusoPlaybackHub.shared.toggleShuffle()
                }
            }
        }
        return INPlayMediaIntentResponse(code: started ? .success : .failureUnknownMediaType, userActivity: nil)
    }

    nonisolated static func extractQuery(from intent: INPlayMediaIntent) -> String {
        if let mediaName = intent.mediaSearch?.mediaName?.trimmingCharacters(in: .whitespacesAndNewlines), !mediaName.isEmpty {
            if let artist = intent.mediaSearch?.artistName?.trimmingCharacters(in: .whitespacesAndNewlines), !artist.isEmpty {
                return "\(mediaName) \(artist)"
            }
            return mediaName
        }
        if let artist = intent.mediaSearch?.artistName?.trimmingCharacters(in: .whitespacesAndNewlines), !artist.isEmpty {
            return artist
        }
        if let album = intent.mediaSearch?.albumName?.trimmingCharacters(in: .whitespacesAndNewlines), !album.isEmpty {
            return album
        }
        if let firstTitle = intent.mediaItems?.first?.title?.trimmingCharacters(in: .whitespacesAndNewlines), !firstTitle.isEmpty {
            return firstTitle
        }
        return ""
    }

    @MainActor
    static func donateLibraryContext(playlistCount: Int, downloadCount: Int) {
        let context = INMediaUserContext()
        context.numberOfLibraryItems = max(playlistCount, downloadCount)
        context.subscriptionStatus = .subscribed
        context.becomeCurrent()
    }
}

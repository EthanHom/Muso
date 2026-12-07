import Foundation

struct PlayableTrack: Identifiable, Equatable {
    let id: String
    let title: String
    let artist: String
    let artworkURL: URL?
    let streamURL: URL
    let audioInfo: AudioStreamMetadata?
    let userAgent: String?

    init(
        id: String,
        title: String,
        artist: String,
        artworkURL: URL?,
        streamURL: URL,
        audioInfo: AudioStreamMetadata? = nil,
        userAgent: String? = nil
    ) {
        self.id = id
        self.title = title
        self.artist = artist
        self.artworkURL = artworkURL
        self.streamURL = streamURL
        self.audioInfo = audioInfo
        self.userAgent = userAgent
    }
}

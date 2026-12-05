import Foundation
import AVFoundation
import Combine
import ShazamKit

struct RecognizedSong: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let title: String
    let artist: String
    let artworkURL: URL?
    let appleMusicURL: URL?
    let recognizedAt: Date

    nonisolated init(
        id: UUID = UUID(),
        title: String,
        artist: String,
        artworkURL: URL? = nil,
        appleMusicURL: URL? = nil,
        recognizedAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.artist = artist
        self.artworkURL = artworkURL
        self.appleMusicURL = appleMusicURL
        self.recognizedAt = recognizedAt
    }

    var searchQuery: String {
        [title, artist].filter { !$0.isEmpty }.joined(separator: " ")
    }
}

/// Native Apple ShazamKit song recognizer using AVAudioEngine microphone input.
@MainActor
final class SongRecognitionService: ObservableObject {
    static let shared = SongRecognitionService()

    @Published private(set) var isListening = false
    @Published private(set) var latestMatch: RecognizedSong?
    @Published private(set) var history: [RecognizedSong] = []
    @Published var errorMessage: String?

    private let audioEngine = AVAudioEngine()
    private var session: SHSession?
    private var delegateProxy: ShazamDelegateProxy?
    private var timeoutTask: Task<Void, Never>?
    private let defaults: UserDefaults
    private static let historyKey = "muso.shazam.history.v1"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.historyKey),
           let decoded = try? JSONDecoder().decode([RecognizedSong].self, from: data) {
            self.history = decoded
        }
    }

    func startListening() async {
        guard !isListening else { return }
        errorMessage = nil
        latestMatch = nil

        let granted = await AVAudioApplication.requestRecordPermission()
        guard granted else {
            errorMessage = "Microphone access is required to recognize songs. Enable it in iOS Settings."
            return
        }

        // Pause Muso playback so speaker output doesn't interfere with microphone matching.
        MusoPlaybackHub.shared.pause()

        do {
            let audioSession = AVAudioSession.sharedInstance()
            try audioSession.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothA2DP])
            try audioSession.setActive(true, options: .notifyOthersOnDeactivation)

            let shSession = SHSession()
            let proxy = ShazamDelegateProxy(
                onMatch: { [weak self] song in
                    Task { @MainActor [weak self] in
                        self?.handleMatch(song)
                    }
                },
                onFailure: { [weak self] message in
                    Task { @MainActor [weak self] in
                        self?.handleFailure(message)
                    }
                }
            )
            shSession.delegate = proxy
            self.session = shSession
            self.delegateProxy = proxy

            audioEngine.stop()
            audioEngine.reset()
            let inputNode = audioEngine.inputNode
            let format = inputNode.outputFormat(forBus: 0)
            guard format.sampleRate > 0, format.channelCount > 0 else {
                stopListening()
                errorMessage = "Microphone audio input is not available right now. Please try again."
                return
            }
            inputNode.removeTap(onBus: 0)
            inputNode.installTap(onBus: 0, bufferSize: 4096, format: format) { buffer, time in
                shSession.matchStreamingBuffer(buffer, at: time)
            }
            audioEngine.prepare()
            try audioEngine.start()
            isListening = true

            timeoutTask?.cancel()
            timeoutTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(18))
                guard !Task.isCancelled, let self, self.isListening else { return }
                self.stopListening()
                if self.latestMatch == nil {
                    self.errorMessage = "No song match found. Move closer to the audio source and try again."
                }
            }
        } catch {
            stopListening()
            errorMessage = "Could not start microphone recognition: \(error.localizedDescription)"
        }
    }

    func stopListening() {
        timeoutTask?.cancel()
        timeoutTask = nil
        if audioEngine.isRunning {
            audioEngine.stop()
        }
        audioEngine.inputNode.removeTap(onBus: 0)
        session = nil
        delegateProxy = nil
        isListening = false
        AudioSessionManager.configureForPlayback()
    }

    func clearHistory() {
        history = []
        defaults.removeObject(forKey: Self.historyKey)
    }

    private func handleMatch(_ song: RecognizedSong) {
        stopListening()
        latestMatch = song
        history.removeAll { $0.title.caseInsensitiveCompare(song.title) == .orderedSame && $0.artist.caseInsensitiveCompare(song.artist) == .orderedSame }
        history.insert(song, at: 0)
        history = Array(history.prefix(50))
        if let data = try? JSONEncoder().encode(history) {
            defaults.set(data, forKey: Self.historyKey)
        }
    }

    private func handleFailure(_ message: String) {
        stopListening()
        errorMessage = message
    }
}

private final class ShazamDelegateProxy: NSObject, SHSessionDelegate, @unchecked Sendable {
    private let onMatch: @Sendable (RecognizedSong) -> Void
    private let onFailure: @Sendable (String) -> Void

    nonisolated init(
        onMatch: @escaping @Sendable (RecognizedSong) -> Void,
        onFailure: @escaping @Sendable (String) -> Void
    ) {
        self.onMatch = onMatch
        self.onFailure = onFailure
    }

    nonisolated func session(_ session: SHSession, didFind match: SHMatch) {
        guard let item = match.mediaItems.first,
              let title = item.title, !title.isEmpty else { return }
        let song = RecognizedSong(
            title: title,
            artist: item.artist ?? "",
            artworkURL: item.artworkURL,
            appleMusicURL: item.appleMusicURL
        )
        onMatch(song)
    }

    nonisolated func session(_ session: SHSession, didNotFindMatchFor signature: SHSignature, error: Error?) {
        if let error {
            if let shError = error as? SHError, shError.code == .matchAttemptFailed {
                onFailure("ShazamKit could not authenticate with Apple's Shazam catalog (error 202). Enable the ShazamKit App Service for your Bundle ID in Apple Developer (requires a paid Apple Developer Program provisioning profile) and check your internet connection.")
            } else {
                onFailure(error.localizedDescription)
            }
        }
    }
}

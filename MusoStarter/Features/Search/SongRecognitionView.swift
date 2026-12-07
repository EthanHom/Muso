import Foundation
import SwiftUI

struct SongRecognitionView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var recognizer: SongRecognitionService = SongRecognitionService.shared
    @ObservedObject var player: AVPlayerService
    @ObservedObject var library: LibraryStore
    let searchResolver: (String) async -> MusicVideo?

    @State private var isResolvingPlay = false
    @State private var resolvedForPlaylist: MusicVideo?
    @State private var statusBanner: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    VStack(spacing: 16) {
                        Button {
                            MusoHaptics.trigger()
                            if recognizer.isListening {
                                recognizer.stopListening()
                            } else {
                                Task { await recognizer.startListening() }
                            }
                        } label: {
                            ZStack {
                                Circle()
                                    .fill(HomePalette.coral.opacity(recognizer.isListening ? 0.22 : 0.12))
                                    .frame(width: 112, height: 112)
                                    .scaleEffect(recognizer.isListening ? 1.12 : 1.0)
                                    .animation(
                                        recognizer.isListening
                                            ? .easeInOut(duration: 0.9).repeatForever(autoreverses: true)
                                            : .default,
                                        value: recognizer.isListening
                                    )
                                Image(systemName: recognizer.isListening ? "waveform" : "shazam.logo.fill")
                                    .font(.system(size: 42))
                                    .foregroundStyle(.white)
                                    .frame(width: 84, height: 84)
                                    .background(HomePalette.coral, in: Circle())
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(recognizer.isListening ? "Stop listening" : "Identify song")

                        Text(recognizer.isListening ? "Listening for music…" : "Tap to identify a song playing nearby")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.secondary)

                        if let error = recognizer.errorMessage {
                            Text(error)
                                .font(.footnote)
                                .foregroundStyle(.red)
                                .multilineTextAlignment(.center)
                        }
                        if let statusBanner {
                            Text(statusBanner)
                                .font(.footnote)
                                .foregroundStyle(HomePalette.coral)
                        }
                        if isResolvingPlay {
                            ProgressView("Finding track in Muso…")
                                .font(.caption)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                }

                if let match = recognizer.latestMatch {
                    Section("Identified Track") {
                        recognizedRow(match)
                    }
                }

                if !recognizer.history.isEmpty {
                    Section {
                        ForEach(recognizer.history) { song in
                            recognizedRow(song)
                        }
                    } header: {
                        HStack {
                            Text("What You've Heard")
                            Spacer()
                            Button("Clear") { recognizer.clearHistory() }
                                .font(.caption)
                                .textCase(nil)
                        }
                    }
                }
            }
            .navigationTitle("Song Recognition")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        recognizer.stopListening()
                        dismiss()
                    }
                }
            }
            .onDisappear { recognizer.stopListening() }
            .sheet(item: $resolvedForPlaylist) { video in
                TrackPlaylistPicker(library: library, track: video)
            }
        }
    }

    private func recognizedRow(_ song: RecognizedSong) -> some View {
        HStack(spacing: 12) {
            MusicArtwork(url: song.artworkURL)
                .frame(width: 52, height: 52)
            VStack(alignment: .leading, spacing: 3) {
                Text(song.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(song.artist.isEmpty ? "Unknown Artist" : song.artist)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            Button {
                Task { await playRecognized(song) }
            } label: {
                Image(systemName: "play.fill")
                    .frame(width: 36, height: 36)
            }
            .buttonStyle(.bordered)
            .disabled(isResolvingPlay)
            .accessibilityLabel("Play \(song.title)")

            Button {
                Task { await addRecognizedToPlaylist(song) }
            } label: {
                Image(systemName: "text.badge.plus")
                    .frame(width: 36, height: 36)
            }
            .buttonStyle(.bordered)
            .disabled(isResolvingPlay)
            .accessibilityLabel("Add \(song.title) to playlist")
        }
    }

    private func playRecognized(_ song: RecognizedSong) async {
        isResolvingPlay = true
        statusBanner = nil
        defer { isResolvingPlay = false }
        if let video = await searchResolver(song.searchQuery) {
            player.playVideo(video)
            statusBanner = "Playing \"\(video.title)\"."
        } else {
            statusBanner = "Could not find \"\(song.title)\" on YouTube Music."
        }
    }

    private func addRecognizedToPlaylist(_ song: RecognizedSong) async {
        isResolvingPlay = true
        statusBanner = nil
        defer { isResolvingPlay = false }
        if let video = await searchResolver(song.searchQuery) {
            resolvedForPlaylist = video
        } else {
            statusBanner = "Could not find \"\(song.title)\" on YouTube Music."
        }
    }
}

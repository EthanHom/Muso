import Foundation
import SwiftUI
import UniformTypeIdentifiers

struct LocalFilesView: View {
    @ObservedObject var localAudio: LocalAudioLibraryStore
    @ObservedObject var player: AVPlayerService
    @ObservedObject var library: LibraryStore
    @ObservedObject var downloads: DownloadManager
    @State private var showsImporter = false
    @State private var notice: String?

    var body: some View {
        List {
            if let notice {
                Text(notice)
                    .font(.footnote)
                    .foregroundStyle(HomePalette.coral)
            }
            if let error = localAudio.lastError {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(.red)
            }

            if localAudio.tracks.isEmpty {
                ContentUnavailableView {
                    Label("No Local Audio Files", systemImage: "folder.badge.plus")
                } description: {
                    Text("Import MP3, FLAC, M4A, WAV, or AIFF files from Files or iCloud Drive to play them offline alongside YouTube Music.")
                } actions: {
                    Button("Import Audio Files") { showsImporter = true }
                        .buttonStyle(.borderedProminent)
                }
                .listRowBackground(Color.clear)
            } else {
                Section {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(localAudio.tracks.count) tracks")
                                .font(.headline)
                            Text("Storage used: \(localAudio.formattedStorageSize)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button {
                            player.playVideos(localAudio.tracks.map(\.asMusicVideo))
                        } label: {
                            Label("Play All", systemImage: "play.fill")
                                .font(.subheadline.weight(.semibold))
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }

                Section("Imported Audio") {
                    ForEach(Array(localAudio.tracks.enumerated()), id: \.element.id) { index, track in
                        HStack(spacing: 12) {
                            Button {
                                player.playVideos(localAudio.tracks.map(\.asMusicVideo), startAt: index)
                            } label: {
                                HStack(spacing: 12) {
                                    MusicArtwork(url: nil, localURL: localAudio.artworkURL(for: track.id))
                                        .frame(width: 52, height: 52)
                                    VStack(alignment: .leading, spacing: 3) {
                                        Text(track.title)
                                            .font(.subheadline.weight(.semibold))
                                            .lineLimit(1)
                                        Text([track.artist.isEmpty ? "Local File" : track.artist, track.album].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                        Text(track.audioInfo.formattedSummary)
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(.tertiary)
                                    }
                                    Spacer(minLength: 0)
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            TrackDetailsMenu(video: track.asMusicVideo, player: player, library: library, downloads: downloads)
                        }
                        .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                            Button("Delete", role: .destructive) {
                                localAudio.delete(trackID: track.id)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle("Local Files")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    showsImporter = true
                } label: {
                    if localAudio.isImporting {
                        ProgressView()
                    } else {
                        Label("Import", systemImage: "plus")
                    }
                }
                .disabled(localAudio.isImporting)
            }
        }
        .fileImporter(
            isPresented: $showsImporter,
            allowedContentTypes: LocalAudioLibraryStore.supportedContentTypes,
            allowsMultipleSelection: true
        ) { result in
            switch result {
            case .success(let urls):
                Task {
                    let count = await localAudio.importFiles(from: urls)
                    if count > 0 {
                        notice = "Imported \(count) audio file\(count == 1 ? "" : "s")."
                    }
                }
            case .failure(let error):
                notice = error.localizedDescription
            }
        }
    }
}

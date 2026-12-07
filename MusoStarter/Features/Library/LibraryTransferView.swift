import Foundation
import SwiftUI
import UniformTypeIdentifiers

struct LibraryTransferView: View {
    @ObservedObject var library: LibraryStore
    @ObservedObject var history: ListeningHistoryStore
    @ObservedObject var auth: GoogleAuthStore
    @ObservedObject var syncService: YouTubeSyncService = YouTubeSyncService.shared
    let searchResolver: (String) async -> MusicVideo?

    @State private var showsPlaylistImporter = false
    @State private var showsBackupImporter = false
    @State private var isWorking = false
    @State private var progressText: String?
    @State private var statusMessage: String?

    private static let importTypes: [UTType] = [
        .commaSeparatedText,
        .plainText,
        UTType(filenameExtension: "m3u") ?? .plainText,
        UTType(filenameExtension: "m3u8") ?? .plainText
    ]

    var body: some View {
        Form {
            if let statusMessage {
                Section {
                    Text(statusMessage)
                        .font(.footnote)
                        .foregroundStyle(HomePalette.coral)
                }
            }

            if isWorking, let progressText {
                Section {
                    HStack(spacing: 12) {
                        ProgressView()
                        Text(progressText).font(.subheadline)
                    }
                }
            }

            Section {
                Button {
                    showsPlaylistImporter = true
                } label: {
                    Label("Import M3U / CSV Playlist", systemImage: "square.and.arrow.down")
                }
                .disabled(isWorking)

                if !library.playlists.isEmpty {
                    ForEach(library.playlists) { playlist in
                        Menu {
                            if let m3uURL = exportTempFile(
                                content: PlaylistTransferService.exportM3U(playlistName: playlist.name, tracks: playlist.tracks),
                                fileName: "\(safeFileName(playlist.name)).m3u8"
                            ) {
                                ShareLink(item: m3uURL) {
                                    Label("Share as M3U8", systemImage: "doc.text")
                                }
                            }
                            if let csvURL = exportTempFile(
                                content: PlaylistTransferService.exportCSV(tracks: playlist.tracks),
                                fileName: "\(safeFileName(playlist.name)).csv"
                            ) {
                                ShareLink(item: csvURL) {
                                    Label("Share as CSV", systemImage: "tablecells")
                                }
                            }
                            if auth.isSignedIn {
                                Button {
                                    Task {
                                        isWorking = true
                                        progressText = "Uploading \"\(playlist.name)\" to YouTube…"
                                        statusMessage = await syncService.exportPlaylistToYouTube(playlist, auth: auth)
                                        isWorking = false
                                        progressText = nil
                                    }
                                } label: {
                                    Label("Upload to YouTube Music", systemImage: "arrow.up.circle")
                                }
                            }
                        } label: {
                            HStack {
                                Label(playlist.name, systemImage: "music.note.list")
                                Spacer()
                                Text("Export (\(playlist.tracks.count))")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            } header: {
                Text("Playlist Import & Export")
            } footer: {
                Text("Supports M3U/M3U8 files and CSV exports from Spotify (Exportify) or Apple Music. Tracks without a YouTube ID are automatically matched via YouTube search.")
            }

            Section {
                if auth.isSignedIn {
                    Button {
                        Task {
                            isWorking = true
                            progressText = "Importing playlists from YouTube…"
                            statusMessage = await syncService.importPlaylistsFromYouTube(into: library, auth: auth)
                            isWorking = false
                            progressText = nil
                        }
                    } label: {
                        Label("Import Playlists from YouTube", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .disabled(isWorking)

                    if !auth.hasWriteScope {
                        Button {
                            Task {
                                let granted = await auth.requestWriteAccess()
                                statusMessage = granted ? "YouTube write access enabled for Likes & playlist uploads." : "Write access not granted."
                            }
                        } label: {
                            Label("Enable Two-Way YouTube Write Sync", systemImage: "checkmark.shield")
                        }
                    }
                } else {
                    Text("Sign in with Google in Account Settings to sync likes and playlists with YouTube Music.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("Two-Way YouTube Music Sync")
            }

            Section {
                if let backupURL = buildBackupFile() {
                    ShareLink(item: backupURL) {
                        Label("Export Full Library Backup (.json)", systemImage: "externaldrive.badge.plus")
                    }
                }
                Button {
                    showsBackupImporter = true
                } label: {
                    Label("Restore from Backup", systemImage: "arrow.clockwise.circle")
                }
                .disabled(isWorking)
            } header: {
                Text("Full Library Backup & Restore")
            } footer: {
                Text("Saves all playlists, listening history events, blocked items, and custom lyrics into a portable JSON backup file.")
            }
        }
        .navigationTitle("Import, Export & Sync")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $showsPlaylistImporter, allowedContentTypes: Self.importTypes) { result in
            switch result {
            case .success(let url):
                Task { await importPlaylistFile(url) }
            case .failure(let error):
                statusMessage = error.localizedDescription
            }
        }
        .fileImporter(isPresented: $showsBackupImporter, allowedContentTypes: [.json]) { result in
            switch result {
            case .success(let url):
                restoreBackup(from: url)
            case .failure(let error):
                statusMessage = error.localizedDescription
            }
        }
    }

    private func importPlaylistFile(_ url: URL) async {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let rawData = try? Data(contentsOf: url),
              let content = String(data: rawData, encoding: .utf8) ?? String(data: rawData, encoding: .isoLatin1) else {
            statusMessage = "Could not read file."
            return
        }

        let ext = url.pathExtension.lowercased()
        let fallbackName = url.deletingPathExtension().lastPathComponent
        let playlistName: String
        let seeds: [ImportedTrackSeed]

        if ext == "csv" {
            playlistName = fallbackName
            seeds = PlaylistTransferService.parseCSV(content)
        } else {
            let parsed = PlaylistTransferService.parseM3U(content)
            playlistName = parsed.playlistName ?? fallbackName
            seeds = parsed.seeds
        }

        guard !seeds.isEmpty else {
            statusMessage = "No tracks found in \(url.lastPathComponent)."
            return
        }

        isWorking = true
        defer { isWorking = false; progressText = nil }

        var matched: [MusicVideo] = []
        let limited = Array(seeds.prefix(100))
        for (idx, seed) in limited.enumerated() {
            progressText = "Matching track \(idx + 1) of \(limited.count)…"
            if let videoID = seed.videoID {
                let thumb = URL(string: "https://i.ytimg.com/vi/\(videoID)/hqdefault.jpg")
                matched.append(MusicVideo(id: videoID, title: seed.title.isEmpty ? videoID : seed.title, channelTitle: seed.artist, thumbnailURL: thumb))
            } else if let found = await searchResolver(seed.searchQuery) {
                matched.append(found)
            }
        }

        if matched.isEmpty {
            statusMessage = "Could not match any tracks from \(url.lastPathComponent)."
        } else {
            let created = library.createOrImportPlaylist(name: playlistName, tracks: matched)
            statusMessage = "Imported \(matched.count) of \(limited.count) tracks into \"\(created.name)\"."
        }
    }

    private func buildBackupFile() -> URL? {
        let backup = MusoLibraryBackup(
            playlists: library.playlists.map {
                BackupPlaylist(id: $0.id, name: $0.name, tracks: $0.tracks, createdAt: $0.createdAt)
            },
            playEvents: history.playEvents,
            blockedTrackIDs: Array(ContentFilterAndRecsStore.shared.blockedTrackIDs),
            blockedArtists: Array(ContentFilterAndRecsStore.shared.blockedArtists),
            customLyrics: LyricsPreferencesStore.shared.allCustomLyrics()
        )
        guard let data = try? PlaylistTransferService.encodeBackup(backup) else { return nil }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("Muso-Library-Backup.json")
        guard (try? data.write(to: file, options: .atomic)) != nil else { return nil }
        return file
    }

    private func restoreBackup(from url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url),
              let backup = try? PlaylistTransferService.decodeBackup(from: data) else {
            statusMessage = "Invalid backup JSON file."
            return
        }
        let converted = backup.playlists.map {
            UserPlaylist(id: $0.id, name: $0.name, tracks: $0.tracks, createdAt: $0.createdAt)
        }
        let added = library.mergeBackupPlaylists(converted)
        history.mergeImportedEvents(backup.playEvents)
        ContentFilterAndRecsStore.shared.importBlocked(trackIDs: backup.blockedTrackIDs, artists: backup.blockedArtists)
        LyricsPreferencesStore.shared.importCustomLyrics(backup.customLyrics)
        statusMessage = "Restored \(added) new playlists, \(backup.playEvents.count) play log entries, and custom settings."
    }

    private func exportTempFile(content: String, fileName: String) -> URL? {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)
        guard let data = content.data(using: .utf8),
              (try? data.write(to: url, options: .atomic)) != nil else { return nil }
        return url
    }

    private func safeFileName(_ raw: String) -> String {
        let clean = raw.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) || $0 == "-" || $0 == "_" || $0 == " " }.map(String.init).joined()
        let trimmed = clean.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "MusoPlaylist" : trimmed
    }
}

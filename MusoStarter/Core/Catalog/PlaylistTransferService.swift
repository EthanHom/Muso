import Foundation

/// Represents a track entry parsed from M3U or CSV import files (Spotify, Apple Music, or generic).
struct ImportedTrackSeed: Equatable, Sendable {
    let title: String
    let artist: String
    let videoID: String?

    nonisolated var searchQuery: String {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let a = artist.trimmingCharacters(in: .whitespacesAndNewlines)
        if !a.isEmpty && !t.isEmpty { return "\(t) \(a)" }
        return t.isEmpty ? a : t
    }
}

struct BackupPlaylist: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    let name: String
    let tracks: [MusicVideo]
    let createdAt: Date

    nonisolated init(id: UUID = UUID(), name: String, tracks: [MusicVideo] = [], createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.tracks = tracks
        self.createdAt = createdAt
    }
}

/// Full library backup container (.musobackup JSON).
struct MusoLibraryBackup: Codable, Equatable, Sendable {
    nonisolated static let currentVersion = 1

    let version: Int
    let exportedAt: Date
    let playlists: [BackupPlaylist]
    let playEvents: [PlayEvent]
    let blockedTrackIDs: [String]
    let blockedArtists: [String]
    let customLyrics: [String: String]

    nonisolated init(
        version: Int = currentVersion,
        exportedAt: Date = Date(),
        playlists: [BackupPlaylist],
        playEvents: [PlayEvent] = [],
        blockedTrackIDs: [String] = [],
        blockedArtists: [String] = [],
        customLyrics: [String: String] = [:]
    ) {
        self.version = version
        self.exportedAt = exportedAt
        self.playlists = playlists
        self.playEvents = playEvents
        self.blockedTrackIDs = blockedTrackIDs
        self.blockedArtists = blockedArtists
        self.customLyrics = customLyrics
    }
}

/// Pure-Foundation playlist import/export (M3U8, CSV from Spotify/Apple Music) and full JSON backup/restore.
@MainActor
enum PlaylistTransferService {
    static func exportM3U(playlistName: String, tracks: [MusicVideo]) -> String {
        var lines: [String] = ["#EXTM3U", "#PLAYLIST:\(sanitizeSingleLine(playlistName))"]
        for track in tracks {
            let artist = sanitizeSingleLine(track.channelTitle)
            let title = sanitizeSingleLine(track.title)
            let label = artist.isEmpty ? title : "\(artist) - \(title)"
            lines.append("#EXTINF:-1,\(label)")
            if track.id.hasPrefix("local_") {
                lines.append("muso://local/\(track.id)")
            } else if SoundCloudInput.isSoundCloudID(track.id) {
                lines.append("muso://soundcloud/\(track.id)")
            } else {
                lines.append("https://music.youtube.com/watch?v=\(track.id)")
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    static func parseM3U(_ content: String) -> (playlistName: String?, seeds: [ImportedTrackSeed]) {
        var playlistName: String?
        var seeds: [ImportedTrackSeed] = []
        var pendingTitle = ""
        var pendingArtist = ""

        let rawLines = content.components(separatedBy: .newlines)
        for raw in rawLines {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }

            if line.uppercased().hasPrefix("#PLAYLIST:") {
                let name = String(line.dropFirst("#PLAYLIST:".count)).trimmingCharacters(in: .whitespacesAndNewlines)
                if !name.isEmpty { playlistName = name }
                continue
            }

            if line.uppercased().hasPrefix("#EXTINF:") {
                if let commaIdx = line.firstIndex(of: ",") {
                    let display = String(line[line.index(after: commaIdx)...]).trimmingCharacters(in: .whitespacesAndNewlines)
                    let split = splitArtistTitle(display)
                    pendingArtist = split.artist
                    pendingTitle = split.title
                }
                continue
            }

            if line.hasPrefix("#") { continue }

            let extractedID = extractYouTubeID(from: line)
            if !pendingTitle.isEmpty || extractedID != nil {
                let fallbackTitle = pendingTitle.isEmpty ? (extractedID ?? line) : pendingTitle
                seeds.append(ImportedTrackSeed(title: fallbackTitle, artist: pendingArtist, videoID: extractedID))
                pendingTitle = ""
                pendingArtist = ""
            } else if !line.contains("://") {
                let split = splitArtistTitle(line)
                if !split.title.isEmpty {
                    seeds.append(ImportedTrackSeed(title: split.title, artist: split.artist, videoID: nil))
                }
            }
        }
        return (playlistName, seeds)
    }

    static func exportCSV(tracks: [MusicVideo]) -> String {
        var lines: [String] = ["Title,Artist,YouTube ID,URL"]
        for track in tracks {
            let url: String
            if track.id.hasPrefix("local_") || SoundCloudInput.isSoundCloudID(track.id) {
                url = ""
            } else {
                url = "https://music.youtube.com/watch?v=\(track.id)"
            }
            lines.append([
                csvEscape(track.title),
                csvEscape(track.channelTitle),
                csvEscape(track.id),
                csvEscape(url)
            ].joined(separator: ","))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Parses Spotify Exportify, Apple Music, or generic CSV playlists.
    static func parseCSV(_ content: String) -> [ImportedTrackSeed] {
        let rows = parseCSVRows(content)
        guard rows.count >= 2 else { return [] }
        let headers = rows[0].map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }

        let titleCol = headers.firstIndex {
            $0 == "title" || $0 == "track name" || $0 == "song" || $0 == "name" || $0 == "track"
        } ?? 0
        let artistCol = headers.firstIndex {
            $0.contains("artist") || $0 == "channel" || $0 == "author"
        }
        let idCol = headers.firstIndex {
            $0.contains("youtube id") || $0 == "videoid" || $0 == "video_id"
        }
        let urlCol = headers.firstIndex {
            $0 == "url" || $0.contains("youtube url") || $0.contains("link")
        }

        var seeds: [ImportedTrackSeed] = []
        for row in rows.dropFirst() {
            guard titleCol < row.count else { continue }
            let title = row[titleCol].trimmingCharacters(in: .whitespacesAndNewlines)
            let artist = artistCol.flatMap { $0 < row.count ? row[$0] : nil }?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            var videoID: String?
            if let idCol, idCol < row.count {
                let candidate = row[idCol].trimmingCharacters(in: .whitespacesAndNewlines)
                if isValidYouTubeID(candidate) { videoID = candidate }
            }
            if videoID == nil, let urlCol, urlCol < row.count {
                videoID = extractYouTubeID(from: row[urlCol])
            }
            if !title.isEmpty || videoID != nil {
                seeds.append(ImportedTrackSeed(title: title, artist: artist, videoID: videoID))
            }
        }
        return seeds
    }

    static func encodeBackup(_ backup: MusoLibraryBackup) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(backup)
    }

    static func decodeBackup(from data: Data) throws -> MusoLibraryBackup {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(MusoLibraryBackup.self, from: data)
    }

    // MARK: - Helpers

    nonisolated private static func sanitizeSingleLine(_ text: String) -> String {
        text.replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    nonisolated private static func csvEscape(_ value: String) -> String {
        let clean = sanitizeSingleLine(value)
        if clean.contains(",") || clean.contains("\"") {
            return "\"" + clean.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return clean
    }

    nonisolated private static func splitArtistTitle(_ text: String) -> (artist: String, title: String) {
        if let range = text.range(of: " - ") {
            let left = String(text[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            let right = String(text[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !left.isEmpty && !right.isEmpty {
                return (left, right)
            }
        }
        return ("", text.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    nonisolated static func extractYouTubeID(from raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if isValidYouTubeID(trimmed) { return trimmed }
        guard let url = URL(string: trimmed),
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        if let v = components.queryItems?.first(where: { $0.name == "v" })?.value, isValidYouTubeID(v) {
            return v
        }
        let host = (components.host ?? "").lowercased()
        if host == "youtu.be" || host.hasSuffix(".youtu.be") {
            let pathID = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if isValidYouTubeID(pathID) { return pathID }
        }
        return nil
    }

    nonisolated private static func isValidYouTubeID(_ value: String) -> Bool {
        value.count == 11 && value.unicodeScalars.allSatisfy {
            CharacterSet.alphanumerics.contains($0) || $0 == "_" || $0 == "-"
        }
    }

    nonisolated private static func parseCSVRows(_ content: String) -> [[String]] {
        var rows: [[String]] = []
        var currentRow: [String] = []
        var currentField = ""
        var inQuotes = false
        let chars = Array(content)
        var i = 0

        while i < chars.count {
            let c = chars[i]
            if inQuotes {
                if c == "\"" {
                    if i + 1 < chars.count && chars[i + 1] == "\"" {
                        currentField.append("\"")
                        i += 1
                    } else {
                        inQuotes = false
                    }
                } else {
                    currentField.append(c)
                }
            } else {
                if c == "\"" {
                    inQuotes = true
                } else if c == "," {
                    currentRow.append(currentField)
                    currentField = ""
                } else if c == "\n" {
                    currentRow.append(currentField)
                    if currentRow.contains(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
                        rows.append(currentRow)
                    }
                    currentRow = []
                    currentField = ""
                } else if c != "\r" {
                    currentField.append(c)
                }
            }
            i += 1
        }
        if !currentField.isEmpty || !currentRow.isEmpty {
            currentRow.append(currentField)
            if currentRow.contains(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
                rows.append(currentRow)
            }
        }
        return rows
    }
}

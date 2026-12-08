import Foundation

/// Identifies and validates SoundCloud track IDs and HTTPS track URLs.
@MainActor
enum SoundCloudInput {
    nonisolated static let idPrefix = "sc_"
    nonisolated static let artistIDPrefix = "sc_user_"

    nonisolated static func isSoundCloudID(_ id: String) -> Bool {
        guard id.hasPrefix(idPrefix), !id.hasPrefix(artistIDPrefix) else { return false }
        let rest = id.dropFirst(idPrefix.count)
        return !rest.isEmpty && rest.count <= 20 && rest.unicodeScalars.allSatisfy(CharacterSet.decimalDigits.contains)
    }

    nonisolated static func numericTrackID(from id: String) -> String? {
        guard isSoundCloudID(id) else { return nil }
        return String(id.dropFirst(idPrefix.count))
    }

    nonisolated static func makeTrackID(numericID: Int64) -> String {
        "\(idPrefix)\(numericID)"
    }

    nonisolated static func isSoundCloudArtistID(_ id: String) -> Bool {
        guard id.hasPrefix(artistIDPrefix) else { return false }
        let rest = id.dropFirst(artistIDPrefix.count)
        return !rest.isEmpty && rest.count <= 20 && rest.unicodeScalars.allSatisfy(CharacterSet.decimalDigits.contains)
    }

    nonisolated static func numericArtistID(from id: String) -> String? {
        guard isSoundCloudArtistID(id) else { return nil }
        return String(id.dropFirst(artistIDPrefix.count))
    }

    nonisolated static func makeArtistID(numericID: Int64) -> String {
        "\(artistIDPrefix)\(numericID)"
    }

    /// Validates user-pasted SoundCloud track URLs strictly over HTTPS on official SoundCloud hosts.
    nonisolated static func trackURL(from raw: String) -> URL? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("\n"), !trimmed.contains("\r") else { return nil }
        let candidateString: String
        if trimmed.lowercased().hasPrefix("https://") {
            candidateString = trimmed
        } else if trimmed.lowercased().hasPrefix("soundcloud.com/")
                    || trimmed.lowercased().hasPrefix("www.soundcloud.com/")
                    || trimmed.lowercased().hasPrefix("m.soundcloud.com/")
                    || trimmed.lowercased().hasPrefix("on.soundcloud.com/") {
            candidateString = "https://" + trimmed
        } else {
            return nil
        }

        guard let components = URLComponents(string: candidateString),
              components.scheme?.lowercased() == "https",
              components.user == nil, components.password == nil,
              let host = components.host?.lowercased(),
              ["soundcloud.com", "www.soundcloud.com", "m.soundcloud.com", "on.soundcloud.com"].contains(host) else {
            return nil
        }
        let pathParts = components.path.split(separator: "/").filter { !$0.isEmpty }
        if host == "on.soundcloud.com" {
            guard pathParts.count >= 1 else { return nil }
        } else {
            guard pathParts.count >= 2 else { return nil }
        }
        return components.url
    }

    /// Upgrades SoundCloud's default 100x100 `-large` artwork URL to 500x500 over HTTPS.
    nonisolated static func upgradeArtworkURL(_ raw: String?) -> URL? {
        guard let raw, !raw.isEmpty else { return nil }
        let https = raw.hasPrefix("http://") ? "https://" + raw.dropFirst("http://".count) : raw
        let upgraded = https.replacingOccurrences(of: "-large.", with: "-t500x500.")
        guard let url = URL(string: upgraded), url.scheme?.lowercased() == "https" else { return nil }
        return url
    }
}

struct SoundCloudTranscoding: Equatable, Sendable {
    let url: URL
    let protocolName: String // "progressive" or "hls"
    let mimeType: String
    let quality: String // "hq" or "sq"
    let isSnipped: Bool

    nonisolated var isProgressive: Bool {
        protocolName.lowercased() == "progressive"
    }

    nonisolated var isHLS: Bool {
        protocolName.lowercased() == "hls"
    }

    nonisolated var isEncrypted: Bool {
        let p = protocolName.lowercased()
        return p.contains("encrypted") || p.contains("ctr") || p.contains("cbc")
    }

    nonisolated var isIOSCompatibleCodec: Bool {
        guard !isEncrypted else { return false }
        let mime = mimeType.lowercased()
        guard !mime.contains("ogg"), !mime.contains("opus") else { return false }
        return mime.contains("mpeg") || mime.contains("mp4") || mime.contains("aac")
    }

    nonisolated var fileExtension: String {
        let mime = mimeType.lowercased()
        if mime.contains("mp4") || mime.contains("aac") { return "m4a" }
        if mime.contains("ogg") || mime.contains("opus") { return "ogg" }
        return "mp3"
    }

    nonisolated var codecName: String {
        let mime = mimeType.lowercased()
        if mime.contains("aac") || mime.contains("mp4") { return "AAC" }
        if mime.contains("opus") { return "Opus" }
        return "MP3"
    }

    nonisolated var estimatedBitrateKbps: Int {
        if quality.lowercased() == "hq" { return 256 }
        if codecName == "AAC" { return 160 }
        return 128
    }
}

enum SoundCloudError: LocalizedError, Equatable {
    case clientIDUnavailable
    case trackNotFound
    case noStreamAvailable
    case previewOnlyTrack
    case hlsOnlyDownloadUnavailable
    case requestFailed(Int)

    var errorDescription: String? {
        switch self {
        case .clientIDUnavailable:
            return "Could not connect to SoundCloud right now. Please try again."
        case .trackNotFound:
            return "That SoundCloud track could not be found or is private."
        case .noStreamAvailable:
            return "No playable SoundCloud audio stream is available for this track."
        case .previewOnlyTrack:
            return "This track is a SoundCloud Go+ preview-only release and cannot be played in full."
        case .hlsOnlyDownloadUnavailable:
            return "This SoundCloud track only offers segmented HLS streaming and cannot be downloaded as a standalone file."
        case .requestFailed(let code):
            return "SoundCloud returned HTTP \(code). Please try again."
        }
    }
}

/// Pure-Foundation JSON parsing & stream selection helpers for SoundCloud API v2 responses.
@MainActor
enum SoundCloudParser {
    nonisolated static func selectTranscoding(
        from transcodings: [SoundCloudTranscoding],
        quality: AudioQualityPreference,
        requireProgressive: Bool
    ) -> SoundCloudTranscoding? {
        let ranked = rankedTranscodings(from: transcodings, quality: quality, forDownload: false)
        if requireProgressive {
            return ranked.first(where: \.isProgressive)
        }
        return ranked.first
    }

    /// Selects the best downloadable transcoding for SoundCloud: prefers progressive MP3/M4A,
    /// then falls back to unencrypted HLS MP3 (`audio/mpeg`) or HLS AAC (`audio/mp4`) which DownloadManager assembles natively.
    nonisolated static func selectDownloadTranscoding(
        from transcodings: [SoundCloudTranscoding],
        quality: AudioQualityPreference
    ) -> SoundCloudTranscoding? {
        rankedTranscodings(from: transcodings, quality: quality, forDownload: true).first
    }

    /// Returns all unencrypted, iOS AVPlayer-compatible (MP3/AAC/MP4) transcodings ordered from best to fallback.
    /// Excludes OGG/Opus and DRM-encrypted HLS streams that trigger AVPlayer `-1002` errors on iOS.
    nonisolated static func rankedTranscodings(
        from transcodings: [SoundCloudTranscoding],
        quality: AudioQualityPreference,
        forDownload: Bool
    ) -> [SoundCloudTranscoding] {
        let httpsOnly = transcodings.filter { $0.url.scheme?.lowercased() == "https" && !$0.isEncrypted }
        let fullStreams = httpsOnly.filter { !$0.isSnipped }
        let pool = fullStreams.isEmpty ? httpsOnly : fullStreams

        // Strictly require iOS-native codecs (MP3 / AAC / MP4) so AVPlayer never receives OGG/Opus.
        let compatible = pool.filter(\.isIOSCompatibleCodec)
        guard !compatible.isEmpty else { return [] }

        let progressive = orderByQuality(compatible.filter(\.isProgressive), quality: quality)
        let hlsAll = compatible.filter(\.isHLS)

        if forDownload {
            // For offline file assembly, prefer progressive -> HLS MP3 (direct frame concat) -> HLS AAC (fMP4 EXT-X-MAP).
            let hlsMP3 = orderByQuality(hlsAll.filter { $0.mimeType.lowercased().contains("mpeg") }, quality: quality)
            let hlsAAC = orderByQuality(hlsAll.filter { !$0.mimeType.lowercased().contains("mpeg") }, quality: quality)
            return progressive + hlsMP3 + hlsAAC
        } else {
            let hlsOrdered = orderByQuality(hlsAll, quality: quality)
            return progressive + hlsOrdered
        }
    }

    nonisolated private static func orderByQuality(
        _ list: [SoundCloudTranscoding],
        quality: AudioQualityPreference
    ) -> [SoundCloudTranscoding] {
        let ascending = list.sorted { lhs, rhs in
            if lhs.estimatedBitrateKbps != rhs.estimatedBitrateKbps {
                return lhs.estimatedBitrateKbps < rhs.estimatedBitrateKbps
            }
            return lhs.codecName != "AAC" && rhs.codecName == "AAC"
        }
        switch quality {
        case .low:
            return ascending
        case .standard:
            // Prefer ~128–160 kbps first, then higher, then lower.
            let mid = ascending.filter { $0.estimatedBitrateKbps >= 128 && $0.estimatedBitrateKbps <= 192 }
            let rest = ascending.filter { !($0.estimatedBitrateKbps >= 128 && $0.estimatedBitrateKbps <= 192) }.reversed()
            return mid + rest
        case .high:
            return Array(ascending.reversed())
        }
    }

    nonisolated static func extractTrackAuthorization(from trackObject: [String: Any]) -> String? {
        guard let token = (trackObject["track_authorization"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !token.isEmpty else { return nil }
        return token
    }

    nonisolated static func extractArtistSummary(from userObject: [String: Any]) -> ArtistSummary? {
        guard let rawID = (userObject["id"] as? NSNumber)?.int64Value, rawID > 0 else { return nil }
        guard let name = (userObject["username"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !name.isEmpty else { return nil }
        let followers = (userObject["followers_count"] as? NSNumber)?.intValue ?? 0
        let trackCount = (userObject["track_count"] as? NSNumber)?.intValue ?? 0
        var parts: [String] = ["SoundCloud"]
        if followers > 0 {
            parts.append("\(formatCompactCount(followers)) followers")
        } else if trackCount > 0 {
            parts.append("\(trackCount) tracks")
        }
        let avatar = SoundCloudInput.upgradeArtworkURL(userObject["avatar_url"] as? String)
        return ArtistSummary(
            id: SoundCloudInput.makeArtistID(numericID: rawID),
            name: name,
            subtitle: parts.joined(separator: " · "),
            thumbnailURL: avatar
        )
    }

    nonisolated private static func formatCompactCount(_ count: Int) -> String {
        if count >= 1_000_000 {
            return String(format: "%.1fM", Double(count) / 1_000_000.0)
        }
        if count >= 1_000 {
            return String(format: "%.1fK", Double(count) / 1_000.0)
        }
        return "\(count)"
    }

    nonisolated static func parseTranscodings(from trackObject: [String: Any]) -> [SoundCloudTranscoding] {
        guard let media = trackObject["media"] as? [String: Any],
              let list = media["transcodings"] as? [[String: Any]] else { return [] }
        return list.compactMap { item in
            guard let urlString = item["url"] as? String,
                  let url = URL(string: urlString),
                  url.scheme?.lowercased() == "https",
                  let format = item["format"] as? [String: Any],
                  let proto = format["protocol"] as? String,
                  let mime = format["mime_type"] as? String else { return nil }
            let quality = (item["quality"] as? String) ?? "sq"
            let snipped = (item["snipped"] as? Bool) ?? false
            return SoundCloudTranscoding(
                url: url,
                protocolName: proto,
                mimeType: mime,
                quality: quality,
                isSnipped: snipped
            )
        }
    }

    nonisolated static func extractTrackSummary(from trackObject: [String: Any]) -> (id: String, title: String, artist: String, artworkURL: URL?, isSnippedOnly: Bool)? {
        guard let rawID = (trackObject["id"] as? NSNumber)?.int64Value, rawID > 0 else { return nil }
        guard let title = trackObject["title"] as? String, !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        if let streamable = trackObject["streamable"] as? Bool, !streamable { return nil }

        let user = trackObject["user"] as? [String: Any]
        let artist = (user?["username"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "SoundCloud"
        let artworkRaw = (trackObject["artwork_url"] as? String) ?? (user?["avatar_url"] as? String)
        let artworkURL = SoundCloudInput.upgradeArtworkURL(artworkRaw)

        let transcodings = parseTranscodings(from: trackObject)
        let policy = (trackObject["policy"] as? String)?.uppercased() ?? ""
        let isSnippedOnly = policy == "SNIP" || (!transcodings.isEmpty && transcodings.allSatisfy(\.isSnipped))

        return (
            id: SoundCloudInput.makeTrackID(numericID: rawID),
            title: title,
            artist: artist.isEmpty ? "SoundCloud" : artist,
            artworkURL: artworkURL,
            isSnippedOnly: isSnippedOnly
        )
    }

    nonisolated static func extractClientID(fromScriptText text: String) -> String? {
        let patterns = [
            #"client_id\s*:\s*["']([A-Za-z0-9_-]{24,40})["']"#,
            #"["']client_id["']\s*:\s*["']([A-Za-z0-9_-]{24,40})["']"#,
            #"client_id=([A-Za-z0-9_-]{24,40})"#
        ]
        let ns = text as NSString
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
            for match in matches where match.numberOfRanges > 1 {
                let value = ns.substring(with: match.range(at: 1))
                if isPlausibleClientID(value) { return value }
            }
        }
        return nil
    }

    nonisolated static func isPlausibleClientID(_ candidate: String) -> Bool {
        guard (24...40).contains(candidate.count) else { return false }
        let hasLetter = candidate.unicodeScalars.contains(where: { CharacterSet.letters.contains($0) })
        let hasDigitOrUpper = candidate.unicodeScalars.contains(where: {
            CharacterSet.decimalDigits.contains($0) || CharacterSet.uppercaseLetters.contains($0)
        })
        return hasLetter && hasDigitOrUpper
    }

    nonisolated static func extractScriptURLs(fromHTML html: String) -> [URL] {
        guard let regex = try? NSRegularExpression(pattern: #"https://[a-z0-9-]+\.sndcdn\.com/assets/[A-Za-z0-9._/-]+\.js"#) else {
            return []
        }
        let nsHTML = html as NSString
        let matches = regex.matches(in: html, range: NSRange(location: 0, length: nsHTML.length))
        var seen = Set<String>()
        var urls: [URL] = []
        for match in matches {
            let raw = nsHTML.substring(with: match.range)
            if seen.insert(raw).inserted, let url = URL(string: raw) {
                urls.append(url)
            }
        }
        return urls
    }
}

/// Native HTTPS SoundCloud catalog search, URL resolver, related tracks, and direct ad-free audio stream resolver.
actor SoundCloudService {
    static let shared = SoundCloudService()

    private struct CachedTrackMedia: Sendable {
        let transcodings: [SoundCloudTranscoding]
        let trackAuthorization: String?
        let fetchedAt: Date
    }

    private let session: URLSession
    private var cachedClientID: String?
    private var clientIDFetchedAt: Date?
    private let clientIDTTL: TimeInterval = 12 * 3600
    private let trackMediaTTL: TimeInterval = 4 * 60
    private var cachedMedia: [String: CachedTrackMedia] = [:]
    /// Desktop browser UA ensures SoundCloud serves its desktop SPA with a-v2.sndcdn.com/assets/*.js bundles instead of m.soundcloud.com.
    private static let desktopUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36"

    init(session: URLSession = .shared) {
        self.session = session
    }

    // MARK: - Public API

    func searchTracks(query: String, limit: Int = 25) async throws -> [MusicVideo] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let data = try await apiRequest(
            path: "/search/tracks",
            queryItems: [
                URLQueryItem(name: "q", value: trimmed),
                URLQueryItem(name: "limit", value: String(min(max(1, limit), 50)))
            ]
        )
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let collection = json["collection"] as? [[String: Any]] else {
            return []
        }

        var fullTracks: [(id: String, title: String, artist: String, artworkURL: URL?)] = []
        for item in collection {
            guard let parsed = SoundCloudParser.extractTrackSummary(from: item) else { continue }
            let transcodings = SoundCloudParser.parseTranscodings(from: item)
            let compatible = SoundCloudParser.rankedTranscodings(from: transcodings, quality: .high, forDownload: false)
            guard !parsed.isSnippedOnly, !compatible.isEmpty else { continue }
            cachedMedia[parsed.id] = CachedTrackMedia(
                transcodings: transcodings,
                trackAuthorization: SoundCloudParser.extractTrackAuthorization(from: item),
                fetchedAt: Date()
            )
            fullTracks.append((parsed.id, parsed.title, parsed.artist, parsed.artworkURL))
        }

        let snapshot = fullTracks
        return await MainActor.run {
            snapshot.map {
                MusicVideo(id: $0.id, title: $0.title, channelTitle: $0.artist, thumbnailURL: $0.artworkURL)
            }
        }
    }

    func resolveTrack(from url: URL) async throws -> MusicVideo {
        let data = try await apiRequest(
            path: "/resolve",
            queryItems: [URLQueryItem(name: "url", value: url.absoluteString)]
        )
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let parsed = SoundCloudParser.extractTrackSummary(from: json) else {
            throw SoundCloudError.trackNotFound
        }
        let transcodings = SoundCloudParser.parseTranscodings(from: json)
        if !transcodings.isEmpty {
            cachedMedia[parsed.id] = CachedTrackMedia(
                transcodings: transcodings,
                trackAuthorization: SoundCloudParser.extractTrackAuthorization(from: json),
                fetchedAt: Date()
            )
        }
        return await MainActor.run {
            MusicVideo(id: parsed.id, title: parsed.title, channelTitle: parsed.artist, thumbnailURL: parsed.artworkURL)
        }
    }

    func relatedTracks(for trackID: String, limit: Int = 15) async throws -> [MusicVideo] {
        guard let numericID = SoundCloudInput.numericTrackID(from: trackID) else { return [] }
        let data = try await apiRequest(
            path: "/tracks/\(numericID)/related",
            queryItems: [URLQueryItem(name: "limit", value: String(min(max(1, limit), 30)))]
        )
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let collection = json["collection"] as? [[String: Any]] else {
            return []
        }
        var results: [(id: String, title: String, artist: String, artworkURL: URL?)] = []
        for item in collection {
            guard let parsed = SoundCloudParser.extractTrackSummary(from: item),
                  !parsed.isSnippedOnly else { continue }
            let transcodings = SoundCloudParser.parseTranscodings(from: item)
            let compatible = SoundCloudParser.rankedTranscodings(from: transcodings, quality: .high, forDownload: false)
            guard !compatible.isEmpty else { continue }
            cachedMedia[parsed.id] = CachedTrackMedia(
                transcodings: transcodings,
                trackAuthorization: SoundCloudParser.extractTrackAuthorization(from: item),
                fetchedAt: Date()
            )
            results.append((parsed.id, parsed.title, parsed.artist, parsed.artworkURL))
        }
        let snapshot = results
        return await MainActor.run {
            snapshot.map {
                MusicVideo(id: $0.id, title: $0.title, channelTitle: $0.artist, thumbnailURL: $0.artworkURL)
            }
        }
    }

    func playableTrack(for video: MusicVideo, quality: AudioQualityPreference) async throws -> PlayableTrack {
        let trackID = await MainActor.run { video.id }
        let title = await MainActor.run { video.title }
        let artist = await MainActor.run { video.channelTitle }
        let artwork = await MainActor.run { video.thumbnailURL }

        let resolved = try await resolveAudioSource(forTrackID: trackID, quality: quality, forDownload: false)
        return await MainActor.run {
            PlayableTrack(
                id: trackID,
                title: title,
                artist: artist,
                artworkURL: artwork,
                streamURL: resolved.url,
                audioInfo: resolved.audioInfo,
                userAgent: resolved.userAgent
            )
        }
    }

    func searchArtists(query: String, limit: Int = 10) async throws -> [ArtistSummary] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let data = try await apiRequest(
            path: "/search/users",
            queryItems: [
                URLQueryItem(name: "q", value: trimmed),
                URLQueryItem(name: "limit", value: String(min(max(1, limit), 20)))
            ]
        )
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let collection = json["collection"] as? [[String: Any]] else {
            return []
        }
        return collection.compactMap { SoundCloudParser.extractArtistSummary(from: $0) }
    }

    func artistProfile(for artist: ArtistSummary) async throws -> ArtistProfile {
        guard let numericID = SoundCloudInput.numericArtistID(from: artist.id) else {
            throw SoundCloudError.trackNotFound
        }
        let userData = try? await apiRequest(path: "/users/\(numericID)", queryItems: [])
        let userJSON = userData.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        let displayName = (userJSON?["username"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let description = (userJSON?["description"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let parsedSummary = userJSON.flatMap { SoundCloudParser.extractArtistSummary(from: $0) }
        let subscribers = parsedSummary?.subtitle ?? artist.subtitle
        let avatarURL = parsedSummary?.thumbnailURL ?? artist.thumbnailURL

        let tracksData = try await apiRequest(
            path: "/users/\(numericID)/tracks",
            queryItems: [URLQueryItem(name: "limit", value: "25")]
        )
        var topTrackTuples: [(id: String, title: String, artist: String, artworkURL: URL?)] = []
        if let json = try? JSONSerialization.jsonObject(with: tracksData) as? [String: Any],
           let collection = json["collection"] as? [[String: Any]] {
            for item in collection {
                guard let parsed = SoundCloudParser.extractTrackSummary(from: item),
                      !parsed.isSnippedOnly else { continue }
                let transcodings = SoundCloudParser.parseTranscodings(from: item)
                let compatible = SoundCloudParser.rankedTranscodings(from: transcodings, quality: .high, forDownload: false)
                guard !compatible.isEmpty else { continue }
                cachedMedia[parsed.id] = CachedTrackMedia(
                    transcodings: transcodings,
                    trackAuthorization: SoundCloudParser.extractTrackAuthorization(from: item),
                    fetchedAt: Date()
                )
                topTrackTuples.append((parsed.id, parsed.title, parsed.artist, parsed.artworkURL))
            }
        }
        let snapshot = topTrackTuples
        let finalName = (displayName?.isEmpty == false ? displayName! : artist.name)
        return await MainActor.run {
            let videos = snapshot.map {
                MusicVideo(id: $0.id, title: $0.title, channelTitle: $0.artist, thumbnailURL: $0.artworkURL)
            }
            return ArtistProfile(
                id: artist.id,
                name: finalName,
                description: description,
                subscribers: subscribers,
                thumbnailURL: avatarURL ?? videos.first?.thumbnailURL,
                topSongs: videos,
                albums: [],
                relatedArtists: []
            )
        }
    }

    func downloadableAudioSource(for trackID: String, quality: AudioQualityPreference) async throws -> DownloadableAudioSource {
        try await resolveAudioSource(forTrackID: trackID, quality: quality, forDownload: true)
    }

    // MARK: - Stream Resolution

    private func fetchTrackMedia(numericID: String, trackID: String) async throws -> CachedTrackMedia {
        let data = try await apiRequest(path: "/tracks/\(numericID)", queryItems: [])
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw SoundCloudError.trackNotFound
        }
        let fetched = SoundCloudParser.parseTranscodings(from: json)
        guard !fetched.isEmpty else { throw SoundCloudError.noStreamAvailable }
        let media = CachedTrackMedia(
            transcodings: fetched,
            trackAuthorization: SoundCloudParser.extractTrackAuthorization(from: json),
            fetchedAt: Date()
        )
        cachedMedia[trackID] = media
        return media
    }

    private func resolveAudioSource(
        forTrackID trackID: String,
        quality: AudioQualityPreference,
        forDownload: Bool
    ) async throws -> DownloadableAudioSource {
        guard let numericID = SoundCloudInput.numericTrackID(from: trackID) else {
            throw SoundCloudError.trackNotFound
        }

        // Prefer fresh cached media (< 4 minutes old); otherwise fetch fresh track_authorization + transcodings.
        var usedCache = false
        let initialMedia: CachedTrackMedia
        if let cached = cachedMedia[trackID],
           !cached.transcodings.isEmpty,
           Date().timeIntervalSince(cached.fetchedAt) < trackMediaTTL {
            initialMedia = cached
            usedCache = true
        } else {
            initialMedia = try await fetchTrackMedia(numericID: numericID, trackID: trackID)
        }

        if let resolved = try await resolveFromMedia(initialMedia, quality: quality, forDownload: forDownload) {
            return resolved
        }

        // If cached transcodings/track_authorization failed or expired, re-fetch fresh once and retry.
        if usedCache {
            cachedMedia.removeValue(forKey: trackID)
            let freshMedia = try await fetchTrackMedia(numericID: numericID, trackID: trackID)
            if let resolved = try await resolveFromMedia(freshMedia, quality: quality, forDownload: forDownload) {
                return resolved
            }
        }

        if initialMedia.transcodings.allSatisfy(\.isSnipped) {
            throw SoundCloudError.previewOnlyTrack
        }
        throw SoundCloudError.noStreamAvailable
    }

    private func resolveFromMedia(
        _ media: CachedTrackMedia,
        quality: AudioQualityPreference,
        forDownload: Bool
    ) async throws -> DownloadableAudioSource? {
        if media.transcodings.allSatisfy(\.isSnipped) {
            throw SoundCloudError.previewOnlyTrack
        }
        let candidates = SoundCloudParser.rankedTranscodings(
            from: media.transcodings,
            quality: quality,
            forDownload: forDownload
        )
        guard !candidates.isEmpty else { return nil }

        let clientID = try await resolveClientID()
        for selected in candidates {
            try Task.checkCancellation()
            guard var components = URLComponents(url: selected.url, resolvingAgainstBaseURL: false) else {
                continue
            }
            var items = components.queryItems ?? []
            items.removeAll { $0.name == "client_id" || $0.name == "track_authorization" }
            items.append(URLQueryItem(name: "client_id", value: clientID))
            if let auth = media.trackAuthorization, !auth.isEmpty {
                items.append(URLQueryItem(name: "track_authorization", value: auth))
            }
            components.queryItems = items
            guard let mediaEndpoint = components.url else { continue }

            var req = URLRequest(url: mediaEndpoint)
            req.timeoutInterval = 15
            req.setValue(Self.desktopUserAgent, forHTTPHeaderField: "User-Agent")
            req.setValue("https://soundcloud.com", forHTTPHeaderField: "Origin")
            req.setValue("https://soundcloud.com/", forHTTPHeaderField: "Referer")
            guard let (data, response) = try? await session.data(for: req) else { continue }
            try Task.checkCancellation()
            guard let http = response as? HTTPURLResponse else { continue }
            if http.statusCode == 401 || http.statusCode == 403 {
                cachedClientID = nil
                clientIDFetchedAt = nil
                continue
            }
            guard (200..<300).contains(http.statusCode),
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let finalURLString = json["url"] as? String,
                  let finalURL = URL(string: finalURLString),
                  finalURL.scheme?.lowercased() == "https",
                  let host = finalURL.host, !host.isEmpty else {
                continue
            }

            // Guard against DRM-encrypted HLS playlists (skd:// / SAMPLE-AES / AES-128 / CTR) that trigger AVPlayer -1002.
            if selected.isHLS {
                var probe = URLRequest(url: finalURL)
                probe.timeoutInterval = 10
                probe.setValue(Self.desktopUserAgent, forHTTPHeaderField: "User-Agent")
                if let (m3uData, m3uResp) = try? await session.data(for: probe),
                   let m3uHTTP = m3uResp as? HTTPURLResponse, (200..<300).contains(m3uHTTP.statusCode),
                   let m3uText = String(data: m3uData, encoding: .utf8) {
                    let upper = m3uText.uppercased()
                    if upper.contains("SKD://")
                        || upper.contains("SAMPLE-AES")
                        || upper.contains("METHOD=AES-128")
                        || upper.contains("METHOD=CTR") {
                        continue
                    }
                } else {
                    continue
                }
            }

            let container = selected.isHLS ? (forDownload ? selected.fileExtension.uppercased() : "HLS") : selected.fileExtension.uppercased()
            let info = AudioStreamMetadata(
                codec: selected.codecName,
                container: container,
                bitrateKbps: selected.estimatedBitrateKbps,
                sampleRateHz: 44100,
                channels: 2,
                isOffline: false
            )
            return DownloadableAudioSource(
                url: finalURL,
                fileExtension: selected.fileExtension,
                userAgent: Self.desktopUserAgent,
                audioInfo: info,
                isHLS: selected.isHLS
            )
        }
        return nil
    }

    // MARK: - API v2 Transport & Public Client ID Discovery

    private func apiRequest(path: String, queryItems: [URLQueryItem], retryOnAuthFailure: Bool = true) async throws -> Data {
        let clientID = try await resolveClientID()
        var components = URLComponents()
        components.scheme = "https"
        components.host = "api-v2.soundcloud.com"
        components.path = path
        components.queryItems = queryItems + [URLQueryItem(name: "client_id", value: clientID)]
        guard let url = components.url else { throw SoundCloudError.trackNotFound }

        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.setValue(Self.desktopUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("https://soundcloud.com", forHTTPHeaderField: "Origin")
        request.setValue("https://soundcloud.com/", forHTTPHeaderField: "Referer")
        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()

        guard let http = response as? HTTPURLResponse else {
            throw SoundCloudError.requestFailed(0)
        }
        if (http.statusCode == 401 || http.statusCode == 403), retryOnAuthFailure {
            cachedClientID = nil
            clientIDFetchedAt = nil
            return try await apiRequest(path: path, queryItems: queryItems, retryOnAuthFailure: false)
        }
        guard (200..<300).contains(http.statusCode) else {
            if http.statusCode == 404 { throw SoundCloudError.trackNotFound }
            throw SoundCloudError.requestFailed(http.statusCode)
        }
        return data
    }

    private func resolveClientID() async throws -> String {
        if let cachedClientID,
           let fetchedAt = clientIDFetchedAt,
           Date().timeIntervalSince(fetchedAt) < clientIDTTL {
            return cachedClientID
        }

        let landingPages = [
            "https://soundcloud.com",
            "https://soundcloud.com/discover"
        ]
        var scriptURLs: [URL] = []

        for page in landingPages {
            guard let pageURL = URL(string: page) else { continue }
            var req = URLRequest(url: pageURL)
            req.timeoutInterval = 15
            req.setValue(Self.desktopUserAgent, forHTTPHeaderField: "User-Agent")
            req.setValue("text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8", forHTTPHeaderField: "Accept")
            req.setValue("en-US,en;q=0.9", forHTTPHeaderField: "Accept-Language")
            guard let (htmlData, resp) = try? await session.data(for: req),
                  let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
                  let html = String(data: htmlData, encoding: .utf8) else {
                try Task.checkCancellation()
                continue
            }
            try Task.checkCancellation()

            if let inline = SoundCloudParser.extractClientID(fromScriptText: html) {
                cachedClientID = inline
                clientIDFetchedAt = Date()
                return inline
            }

            let foundScripts = SoundCloudParser.extractScriptURLs(fromHTML: html)
            if !foundScripts.isEmpty {
                scriptURLs = foundScripts
                break
            }
        }

        guard !scriptURLs.isEmpty else {
            throw SoundCloudError.clientIDUnavailable
        }

        // Scan ALL discovered desktop JS asset bundles (reversed first, since SoundCloud typically places app config late)
        // in bounded concurrent batches of 4 so we find the client_id quickly regardless of bundle reordering.
        let ordered = Array(scriptURLs.reversed())
        let batchSize = 4
        let urlSession = self.session
        let ua = Self.desktopUserAgent

        for startIndex in stride(from: 0, to: ordered.count, by: batchSize) {
            try Task.checkCancellation()
            let endIndex = min(startIndex + batchSize, ordered.count)
            let batch = Array(ordered[startIndex..<endIndex])

            let batchMatch: String? = await withTaskGroup(of: String?.self) { group in
                for scriptURL in batch {
                    group.addTask {
                        var scriptReq = URLRequest(url: scriptURL)
                        scriptReq.timeoutInterval = 12
                        scriptReq.setValue(ua, forHTTPHeaderField: "User-Agent")
                        guard let (jsData, jsResp) = try? await urlSession.data(for: scriptReq),
                              let jsHTTP = jsResp as? HTTPURLResponse, (200..<300).contains(jsHTTP.statusCode),
                              jsData.count <= 6_000_000,
                              let jsText = String(data: jsData, encoding: .utf8) else {
                            return nil
                        }
                        return SoundCloudParser.extractClientID(fromScriptText: jsText)
                    }
                }
                for await result in group {
                    if let found = result {
                        group.cancelAll()
                        return found
                    }
                }
                return nil
            }

            if let found = batchMatch {
                cachedClientID = found
                clientIDFetchedAt = Date()
                return found
            }
        }
        throw SoundCloudError.clientIDUnavailable
    }
}

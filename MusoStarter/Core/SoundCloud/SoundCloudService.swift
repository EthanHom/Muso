import Foundation

/// Identifies and validates SoundCloud track IDs and HTTPS track URLs.
@MainActor
enum SoundCloudInput {
    nonisolated static let idPrefix = "sc_"

    nonisolated static func isSoundCloudID(_ id: String) -> Bool {
        guard id.hasPrefix(idPrefix) else { return false }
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
        // Filter to HTTPS transcodings and prefer non-snipped full-length streams.
        let httpsOnly = transcodings.filter { $0.url.scheme?.lowercased() == "https" }
        let fullStreams = httpsOnly.filter { !$0.isSnipped }
        let pool = fullStreams.isEmpty ? httpsOnly : fullStreams

        // Filter to iOS AVPlayer-compatible codecs (MP3 / AAC / MP4; avoid raw OGG/Opus in progressive).
        let nativeCompatible = pool.filter { t in
            let mime = t.mimeType.lowercased()
            return mime.contains("mpeg") || mime.contains("mp4") || mime.contains("aac") || t.isHLS
        }
        let candidates = nativeCompatible.isEmpty ? pool : nativeCompatible

        if requireProgressive {
            let progressive = candidates.filter(\.isProgressive)
            guard !progressive.isEmpty else { return nil }
            return pickByQuality(from: progressive, quality: quality)
        }

        // For streaming, prefer progressive (enables full 10-band EQ/DSP tap), then fall back to HLS.
        let progressive = candidates.filter(\.isProgressive)
        if !progressive.isEmpty {
            return pickByQuality(from: progressive, quality: quality)
        }
        let hls = candidates.filter(\.isHLS)
        if !hls.isEmpty {
            return pickByQuality(from: hls, quality: quality)
        }
        return candidates.first
    }

    nonisolated private static func pickByQuality(
        from list: [SoundCloudTranscoding],
        quality: AudioQualityPreference
    ) -> SoundCloudTranscoding? {
        let sorted = list.sorted { lhs, rhs in
            if lhs.estimatedBitrateKbps != rhs.estimatedBitrateKbps {
                return lhs.estimatedBitrateKbps < rhs.estimatedBitrateKbps
            }
            return lhs.codecName == "AAC" && rhs.codecName != "AAC"
        }
        switch quality {
        case .low:
            return sorted.first
        case .standard:
            return sorted.first(where: { $0.estimatedBitrateKbps >= 128 }) ?? sorted.last
        case .high:
            return sorted.last
        }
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
            #"client_id\s*:\s*["']([A-Za-z0-9]{24,40})["']"#,
            #"client_id=([A-Za-z0-9]{24,40})"#
        ]
        let ns = text as NSString
        for pattern in patterns {
            guard let regex = try? NSRegularExpression(pattern: pattern) else { continue }
            if let match = regex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)),
               match.numberOfRanges > 1 {
                let value = ns.substring(with: match.range(at: 1))
                if !value.isEmpty { return value }
            }
        }
        return nil
    }
}

/// Native HTTPS SoundCloud catalog search, URL resolver, related tracks, and direct ad-free audio stream resolver.
actor SoundCloudService {
    static let shared = SoundCloudService()

    private let session: URLSession
    private var cachedClientID: String?
    private var clientIDFetchedAt: Date?
    private let clientIDTTL: TimeInterval = 12 * 3600
    private var cachedTranscodings: [String: [SoundCloudTranscoding]] = [:]
    private static let browserUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"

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
            guard !parsed.isSnippedOnly, !transcodings.isEmpty else { continue }
            cachedTranscodings[parsed.id] = transcodings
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
            cachedTranscodings[parsed.id] = transcodings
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
            guard !transcodings.isEmpty else { continue }
            cachedTranscodings[parsed.id] = transcodings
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

        let resolved = try await resolveAudioSource(forTrackID: trackID, quality: quality, requireProgressive: false)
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

    func downloadableAudioSource(for trackID: String, quality: AudioQualityPreference) async throws -> DownloadableAudioSource {
        try await resolveAudioSource(forTrackID: trackID, quality: quality, requireProgressive: true)
    }

    // MARK: - Stream Resolution

    private func resolveAudioSource(
        forTrackID trackID: String,
        quality: AudioQualityPreference,
        requireProgressive: Bool
    ) async throws -> DownloadableAudioSource {
        guard let numericID = SoundCloudInput.numericTrackID(from: trackID) else {
            throw SoundCloudError.trackNotFound
        }

        let transcodings: [SoundCloudTranscoding]
        if let cached = cachedTranscodings[trackID], !cached.isEmpty {
            transcodings = cached
        } else {
            let data = try await apiRequest(path: "/tracks/\(numericID)", queryItems: [])
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw SoundCloudError.trackNotFound
            }
            let fetched = SoundCloudParser.parseTranscodings(from: json)
            guard !fetched.isEmpty else { throw SoundCloudError.noStreamAvailable }
            cachedTranscodings[trackID] = fetched
            transcodings = fetched
        }

        if transcodings.allSatisfy(\.isSnipped) {
            throw SoundCloudError.previewOnlyTrack
        }

        guard let selected = SoundCloudParser.selectTranscoding(
            from: transcodings,
            quality: quality,
            requireProgressive: requireProgressive
        ) else {
            throw requireProgressive ? SoundCloudError.hlsOnlyDownloadUnavailable : SoundCloudError.noStreamAvailable
        }

        let clientID = try await resolveClientID()
        guard var components = URLComponents(url: selected.url, resolvingAgainstBaseURL: false) else {
            throw SoundCloudError.noStreamAvailable
        }
        var items = components.queryItems ?? []
        items.removeAll { $0.name == "client_id" }
        items.append(URLQueryItem(name: "client_id", value: clientID))
        components.queryItems = items
        guard let mediaEndpoint = components.url else { throw SoundCloudError.noStreamAvailable }

        var req = URLRequest(url: mediaEndpoint)
        req.timeoutInterval = 15
        req.setValue(Self.browserUserAgent, forHTTPHeaderField: "User-Agent")
        let (data, response) = try await session.data(for: req)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let finalURLString = json["url"] as? String,
              let finalURL = URL(string: finalURLString),
              finalURL.scheme?.lowercased() == "https" else {
            throw SoundCloudError.noStreamAvailable
        }

        let container = selected.isHLS ? "HLS" : selected.fileExtension.uppercased()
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
            userAgent: Self.browserUserAgent,
            audioInfo: info
        )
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
        request.setValue(Self.browserUserAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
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

        guard let homeURL = URL(string: "https://soundcloud.com") else {
            throw SoundCloudError.clientIDUnavailable
        }
        var homeReq = URLRequest(url: homeURL)
        homeReq.timeoutInterval = 15
        homeReq.setValue(Self.browserUserAgent, forHTTPHeaderField: "User-Agent")
        let (homeData, homeResp) = try await session.data(for: homeReq)
        try Task.checkCancellation()
        guard let http = homeResp as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let html = String(data: homeData, encoding: .utf8) else {
            throw SoundCloudError.clientIDUnavailable
        }

        // Extract SoundCloud's public web bundle script URLs (strictly on a-v2.sndcdn.com).
        let scriptRegex = try? NSRegularExpression(pattern: #"https://a-v2\.sndcdn\.com/assets/[A-Za-z0-9._-]+\.js"#)
        let nsHTML = html as NSString
        let matches = scriptRegex?.matches(in: html, range: NSRange(location: 0, length: nsHTML.length)) ?? []
        let scriptURLs = matches.compactMap { URL(string: nsHTML.substring(with: $0.range)) }

        // SoundCloud places the public web client_id near the end of its asset script list.
        for scriptURL in scriptURLs.reversed().prefix(8) {
            var scriptReq = URLRequest(url: scriptURL)
            scriptReq.timeoutInterval = 12
            scriptReq.setValue(Self.browserUserAgent, forHTTPHeaderField: "User-Agent")
            guard let (jsData, jsResp) = try? await session.data(for: scriptReq),
                  let jsHTTP = jsResp as? HTTPURLResponse, (200..<300).contains(jsHTTP.statusCode),
                  jsData.count <= 4_000_000,
                  let jsText = String(data: jsData, encoding: .utf8) else { continue }
            if let found = SoundCloudParser.extractClientID(fromScriptText: jsText) {
                cachedClientID = found
                clientIDFetchedAt = Date()
                return found
            }
        }
        throw SoundCloudError.clientIDUnavailable
    }
}

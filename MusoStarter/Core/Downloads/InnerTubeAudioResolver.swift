import Foundation

/// Parses YouTube InnerTube player responses and visitor data for direct, cipher-free audio streams.
@MainActor
enum InnerTubeAudioParser {
    nonisolated static func extractVisitorData(fromSwJsData data: Data) -> String? {
        guard var text = String(data: data, encoding: .utf8) else { return nil }
        if text.hasPrefix(")]}'") {
            text = String(text.dropFirst(4)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard let cleanData = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: cleanData) else {
            return nil
        }
        return findVisitorData(in: json)
    }

    nonisolated static func extractResponseVisitorData(from data: Data) -> String? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let context = json["responseContext"] as? [String: Any],
              let visitor = context["visitorData"] as? String,
              isValidVisitorData(visitor) else {
            return nil
        }
        return visitor
    }

    nonisolated static func parseDownloadableSource(
        from data: Data,
        userAgent: String,
        quality: AudioQualityPreference = .high
    ) -> DownloadableAudioSource? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        if let playability = json["playabilityStatus"] as? [String: Any],
           let status = playability["status"] as? String,
           status != "OK" {
            return nil
        }
        guard let streaming = json["streamingData"] as? [String: Any] else { return nil }

        let adaptive = streaming["adaptiveFormats"] as? [[String: Any]] ?? []
        let muxed = streaming["formats"] as? [[String: Any]] ?? []
        let allFormats = adaptive + muxed

        struct Candidate {
            let url: URL
            let mime: String
            let bitrate: Int
            let sampleRate: Int?
            let channels: Int?
            let itag: Int
            let hasAudioMetadata: Bool
            let isDefaultTrack: Bool
        }

        let directCandidates: [Candidate] = allFormats.compactMap { row in
            guard row["signatureCipher"] == nil, row["cipher"] == nil,
                  let rawURL = row["url"] as? String,
                  let url = URL(string: rawURL),
                  DownloadPathSanitizer.validateHTTPS(url),
                  let mime = (row["mimeType"] as? String)?.lowercased() else {
                return nil
            }
            let avgBitrate = (row["averageBitrate"] as? NSNumber)?.intValue
            let bitrate = avgBitrate ?? (row["bitrate"] as? NSNumber)?.intValue ?? 0
            let itag = (row["itag"] as? NSNumber)?.intValue ?? 0
            let channels = (row["audioChannels"] as? NSNumber)?.intValue
            let sampleRate: Int?
            if let num = row["audioSampleRate"] as? NSNumber {
                sampleRate = num.intValue
            } else if let str = row["audioSampleRate"] as? String {
                sampleRate = Int(str)
            } else {
                sampleRate = nil
            }
            let hasAudioMetadata = row["audioQuality"] != nil || (channels ?? 0) > 0
            let audioTrack = row["audioTrack"] as? [String: Any]
            let isDefaultTrack = (audioTrack?["audioIsDefault"] as? Bool) ?? true
            return Candidate(
                url: url,
                mime: mime,
                bitrate: bitrate,
                sampleRate: sampleRate,
                channels: channels,
                itag: itag,
                hasAudioMetadata: hasAudioMetadata,
                isDefaultTrack: isDefaultTrack
            )
        }

        let playerConfig = json["playerConfig"] as? [String: Any]
        let audioConfig = playerConfig?["audioConfig"] as? [String: Any]
        let loudnessDb = (audioConfig?["loudnessDb"] as? NSNumber)?.doubleValue

        // Prefer natively playable audio-only M4A (AAC in MP4 container), selected by quality preference.
        let m4aAudio = directCandidates.filter { $0.mime.hasPrefix("audio/mp4") }
        let defaultAudio = m4aAudio.filter(\.isDefaultTrack)
        let audioPool = defaultAudio.isEmpty ? m4aAudio : defaultAudio
        if let selected = selectAudioCandidate(from: audioPool, quality: quality, bitrate: \.bitrate) {
            let info = AudioStreamMetadata(
                codec: parseCodecName(fromMimeType: selected.mime),
                container: "M4A",
                bitrateKbps: selected.bitrate > 0 ? max(1, Int((Double(selected.bitrate) / 1000.0).rounded())) : nil,
                sampleRateHz: selected.sampleRate,
                channels: selected.channels,
                isOffline: false,
                loudnessDb: loudnessDb
            )
            return DownloadableAudioSource(url: selected.url, fileExtension: "m4a", userAgent: userAgent, audioInfo: info)
        }

        // Fallback to lowest-bitrate natively playable progressive MP4 containing audio.
        let muxedMP4 = directCandidates.filter { item in
            guard item.mime.hasPrefix("video/mp4") else { return false }
            return item.hasAudioMetadata || item.itag == 18 || item.itag == 22
        }
        if let smallestMuxed = muxedMP4.min(by: { $0.bitrate < $1.bitrate }) {
            let info = AudioStreamMetadata(
                codec: parseCodecName(fromMimeType: smallestMuxed.mime),
                container: "MP4",
                bitrateKbps: smallestMuxed.bitrate > 0 ? max(1, Int((Double(smallestMuxed.bitrate) / 1000.0).rounded())) : nil,
                sampleRateHz: smallestMuxed.sampleRate,
                channels: smallestMuxed.channels,
                isOffline: false,
                loudnessDb: loudnessDb
            )
            return DownloadableAudioSource(url: smallestMuxed.url, fileExtension: "mp4", userAgent: userAgent, audioInfo: info)
        }

        return nil
    }

    /// Extracts native Apple HLS manifest URL (`.m3u8`) and loudness metadata from an InnerTube player response.
    nonisolated static func parseHLSSource(from data: Data, userAgent: String) -> DownloadableAudioSource? {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let playability = json["playabilityStatus"] as? [String: Any],
           let status = playability["status"] as? String,
           status != "OK" {
            return nil
        }
        guard let streaming = json["streamingData"] as? [String: Any],
              let rawHLS = streaming["hlsManifestUrl"] as? String,
              let hlsURL = URL(string: rawHLS),
              DownloadPathSanitizer.validateHTTPS(hlsURL) else {
            return nil
        }
        let playerConfig = json["playerConfig"] as? [String: Any]
        let audioConfig = playerConfig?["audioConfig"] as? [String: Any]
        let loudnessDb = (audioConfig?["loudnessDb"] as? NSNumber)?.doubleValue
        let info = AudioStreamMetadata(
            codec: "AAC",
            container: "HLS",
            isOffline: false,
            loudnessDb: loudnessDb
        )
        return DownloadableAudioSource(url: hlsURL, fileExtension: "m3u8", userAgent: userAgent, audioInfo: info)
    }

    nonisolated private static func selectAudioCandidate<T>(
        from pool: [T],
        quality: AudioQualityPreference,
        bitrate: (T) -> Int
    ) -> T? {
        guard !pool.isEmpty else { return nil }
        let sorted = pool.sorted { bitrate($0) < bitrate($1) }
        switch quality {
        case .low:
            return sorted.first
        case .standard:
            let target = 128_000
            return sorted.min { abs(bitrate($0) - target) < abs(bitrate($1) - target) }
        case .high:
            return sorted.last
        }
    }

    nonisolated static func parseCodecName(fromMimeType mime: String) -> String {
        let lowered = mime.lowercased()
        if lowered.contains("mp4a.40.5") { return "HE-AAC" }
        if lowered.contains("mp4a.40.2") { return "AAC-LC" }
        if lowered.contains("mp4a") { return "AAC" }
        if lowered.contains("ec-3") || lowered.contains("ac-3") { return "Dolby Digital" }
        if lowered.contains("opus") { return "Opus" }
        if lowered.contains("flac") { return "FLAC" }
        return "AAC"
    }

    nonisolated private static func findVisitorData(in value: Any) -> String? {
        if let str = value as? String {
            return isValidVisitorData(str) ? str : nil
        }
        if let array = value as? [Any] {
            for item in array {
                if let match = findVisitorData(in: item) { return match }
            }
        } else if let dict = value as? [String: Any] {
            for key in dict.keys.sorted() {
                if let child = dict[key], let match = findVisitorData(in: child) { return match }
            }
        }
        return nil
    }

    nonisolated private static func isValidVisitorData(_ value: String) -> Bool {
        value.count >= 10 && value.range(of: "^Cg[ts]", options: .regularExpression) != nil
    }
}

/// Resolves direct progressive audio URLs using YouTube's VISIONOS InnerTube client chain,
/// with optional authenticated fallback when public requests are refused.
actor InnerTubeAudioResolver {
    static let shared = InnerTubeAudioResolver()

    private struct ClientProfile: Sendable {
        let clientName: String
        let clientId: String
        let clientVersion: String
        let osName: String
        let osVersion: String
        let deviceMake: String
        let deviceModel: String
        let userAgent: String
        let origin: String
    }

    private static let profiles: [ClientProfile] = [
        ClientProfile(
            clientName: "VISIONOS",
            clientId: "101",
            clientVersion: "1.02",
            osName: "visionOS",
            osVersion: "2.3.21O5565d",
            deviceMake: "Apple",
            deviceModel: "RealityDevice17,1",
            userAgent: "com.google.ios.youtube/1.02 (RealityDevice17,1; U; visionOS 2_3)",
            origin: "https://music.youtube.com"
        ),
        ClientProfile(
            clientName: "VISIONOS",
            clientId: "101",
            clientVersion: "1.04",
            osName: "visionOS",
            osVersion: "26.6.0.23O770",
            deviceMake: "Apple",
            deviceModel: "RealityDevice17,1",
            userAgent: "com.google.visionos.youtube/1.04(RealityDevice17,1; U; CPU visionOS 26_6_0 like Mac OS X; US)",
            origin: "https://music.youtube.com"
        ),
        ClientProfile(
            clientName: "VISIONOS",
            clientId: "101",
            clientVersion: "1.02",
            osName: "visionOS",
            osVersion: "26.5.23O471",
            deviceMake: "Apple",
            deviceModel: "RealityDevice17,1",
            userAgent: "Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15",
            origin: "https://www.youtube.com"
        ),
        ClientProfile(
            clientName: "VISIONOS",
            clientId: "101",
            clientVersion: "1.02",
            osName: "visionOS",
            osVersion: "2.3.21O5565d",
            deviceMake: "Apple",
            deviceModel: "RealityDevice17,1",
            userAgent: "com.google.ios.youtube/1.02 (RealityDevice17,1; U; visionOS 2_3)",
            origin: "https://www.youtube.com"
        )
    ]

    private let session: URLSession
    private var cachedVisitorData: String?

    init(session: URLSession = .shared) {
        self.session = session
    }

    func downloadableAudioSource(
        forVideoID videoID: String,
        quality: AudioQualityPreference = .high,
        accessToken: String? = nil
    ) async throws -> DownloadableAudioSource? {
        try await resolve(forVideoID: videoID, quality: quality, accessToken: accessToken, preferHLS: false)
    }

    func hlsAudioSource(
        forVideoID videoID: String,
        accessToken: String? = nil
    ) async throws -> DownloadableAudioSource? {
        try await resolve(forVideoID: videoID, quality: .high, accessToken: accessToken, preferHLS: true)
    }

    private func resolve(
        forVideoID videoID: String,
        quality: AudioQualityPreference,
        accessToken: String?,
        preferHLS: Bool
    ) async throws -> DownloadableAudioSource? {
        guard let safeID = DownloadPathSanitizer.sanitizedTrackID(videoID) else {
            throw DownloadError.invalidTrackID
        }
        let visitor = await fetchVisitorDataIfNeeded()
        let region = Locale.current.region?.identifier ?? "US"

        // Always try public anonymous VISIONOS requests first.
        for profile in Self.profiles {
            try Task.checkCancellation()
            if let source = try await requestStream(
                videoID: safeID,
                profile: profile,
                visitorData: visitor,
                region: region,
                quality: quality,
                accessToken: nil,
                preferHLS: preferHLS
            ) {
                return source
            }
        }

        // Optional authenticated fallback if public requests were refused (e.g., age-restricted).
        if let accessToken, !accessToken.isEmpty {
            for profile in Self.profiles.prefix(2) {
                try Task.checkCancellation()
                if let source = try await requestStream(
                    videoID: safeID,
                    profile: profile,
                    visitorData: visitor,
                    region: region,
                    quality: quality,
                    accessToken: accessToken,
                    preferHLS: preferHLS
                ) {
                    return source
                }
            }
        }
        return nil
    }

    private func fetchVisitorDataIfNeeded() async -> String? {
        if let cachedVisitorData { return cachedVisitorData }
        guard let url = URL(string: "https://music.youtube.com/sw.js_data") else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        request.setValue(
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15",
            forHTTPHeaderField: "User-Agent"
        )
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse,
                  (200...299).contains(http.statusCode),
                  let visitor = InnerTubeAudioParser.extractVisitorData(fromSwJsData: data) else {
                return nil
            }
            cachedVisitorData = visitor
            return visitor
        } catch {
            return nil
        }
    }

    private func requestStream(
        videoID: String,
        profile: ClientProfile,
        visitorData: String?,
        region: String,
        quality: AudioQualityPreference,
        accessToken: String?,
        preferHLS: Bool
    ) async throws -> DownloadableAudioSource? {
        guard let url = URL(string: "\(profile.origin)/youtubei/v1/player?prettyPrint=false"),
              DownloadPathSanitizer.validateHTTPS(url) else {
            return nil
        }

        var clientPayload: [String: Any] = [
            "clientName": profile.clientName,
            "clientVersion": profile.clientVersion,
            "osName": profile.osName,
            "osVersion": profile.osVersion,
            "deviceMake": profile.deviceMake,
            "deviceModel": profile.deviceModel,
            "hl": "en",
            "gl": region
        ]
        if let visitorData {
            clientPayload["visitorData"] = visitorData
        }

        let body: [String: Any] = [
            "context": ["client": clientPayload],
            "videoId": videoID,
            "contentCheckOk": true,
            "racyCheckOk": true
        ]

        guard let encodedBody = try? JSONSerialization.data(withJSONObject: body) else {
            return nil
        }

        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.httpBody = encodedBody
        request.timeoutInterval = 10
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(profile.userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue(profile.clientId, forHTTPHeaderField: "X-YouTube-Client-Name")
        request.setValue(profile.clientVersion, forHTTPHeaderField: "X-YouTube-Client-Version")
        request.setValue("1", forHTTPHeaderField: "X-Goog-Api-Format-Version")
        request.setValue(profile.origin, forHTTPHeaderField: "Origin")
        request.setValue(profile.origin, forHTTPHeaderField: "X-Origin")
        request.setValue("\(profile.origin)/", forHTTPHeaderField: "Referer")
        if let visitorData {
            request.setValue(visitorData, forHTTPHeaderField: "X-Goog-Visitor-Id")
        }
        if let accessToken, !accessToken.isEmpty {
            request.setValue("Bearer \(accessToken)", forHTTPHeaderField: "Authorization")
        }

        do {
            let (data, response) = try await session.data(for: request)
            try Task.checkCancellation()
            guard let http = response as? HTTPURLResponse,
                  (200...299).contains(http.statusCode) else {
                return nil
            }
            if cachedVisitorData == nil,
               let freshVisitor = InnerTubeAudioParser.extractResponseVisitorData(from: data) {
                cachedVisitorData = freshVisitor
            }
            if preferHLS {
                return InnerTubeAudioParser.parseHLSSource(from: data, userAgent: profile.userAgent)
            }
            return InnerTubeAudioParser.parseDownloadableSource(
                from: data,
                userAgent: profile.userAgent,
                quality: quality
            )
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            return nil
        }
    }
}

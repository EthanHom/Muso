import Foundation
import Combine
import CryptoKit
import Security

/// Native Keychain helper for sensitive third-party scrobbling tokens (never stored in UserDefaults).
@MainActor
enum MusoKeychain {
    nonisolated private static let service = "niwong.MusoStarter.credentials"

    nonisolated static func set(_ value: String, for account: String) {
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        delete(account)
        guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else { return }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        SecItemAdd(query as CFDictionary, nil)
    }

    nonisolated static func get(_ account: String) -> String? {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var result: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    nonisolated static func delete(_ account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }
}

/// Native HTTPS scrobbler supporting ListenBrainz and Last.fm with Keychain-stored credentials.
@MainActor
final class ScrobbleService: ObservableObject {
    static let shared = ScrobbleService()

    @Published var listenBrainzEnabled: Bool {
        didSet { defaults.set(listenBrainzEnabled, forKey: "muso.scrobble.lb.enabled") }
    }
    @Published var lastFMEnabled: Bool {
        didSet { defaults.set(lastFMEnabled, forKey: "muso.scrobble.lfm.enabled") }
    }
    @Published private(set) var hasListenBrainzToken: Bool
    @Published private(set) var hasLastFMCredentials: Bool
    @Published private(set) var lastScrobbleStatus: String?

    private let defaults: UserDefaults
    private static let lbTokenAccount = "listenbrainz.userToken"
    private static let lfmApiKeyAccount = "lastfm.apiKey"
    private static let lfmSecretAccount = "lastfm.apiSecret"
    private static let lfmSessionAccount = "lastfm.sessionKey"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.listenBrainzEnabled = defaults.bool(forKey: "muso.scrobble.lb.enabled")
        self.lastFMEnabled = defaults.bool(forKey: "muso.scrobble.lfm.enabled")
        self.hasListenBrainzToken = !(MusoKeychain.get(Self.lbTokenAccount) ?? "").isEmpty
        self.hasLastFMCredentials = !(MusoKeychain.get(Self.lfmApiKeyAccount) ?? "").isEmpty
            && !(MusoKeychain.get(Self.lfmSecretAccount) ?? "").isEmpty
            && !(MusoKeychain.get(Self.lfmSessionAccount) ?? "").isEmpty
    }

    func saveListenBrainzToken(_ token: String) {
        MusoKeychain.set(token, for: Self.lbTokenAccount)
        hasListenBrainzToken = !(MusoKeychain.get(Self.lbTokenAccount) ?? "").isEmpty
        if !hasListenBrainzToken { listenBrainzEnabled = false }
    }

    func clearListenBrainzToken() {
        MusoKeychain.delete(Self.lbTokenAccount)
        hasListenBrainzToken = false
        listenBrainzEnabled = false
    }

    func saveLastFMCredentials(apiKey: String, apiSecret: String, sessionKey: String) {
        MusoKeychain.set(apiKey, for: Self.lfmApiKeyAccount)
        MusoKeychain.set(apiSecret, for: Self.lfmSecretAccount)
        MusoKeychain.set(sessionKey, for: Self.lfmSessionAccount)
        hasLastFMCredentials = !(MusoKeychain.get(Self.lfmApiKeyAccount) ?? "").isEmpty
            && !(MusoKeychain.get(Self.lfmSecretAccount) ?? "").isEmpty
            && !(MusoKeychain.get(Self.lfmSessionAccount) ?? "").isEmpty
        if !hasLastFMCredentials { lastFMEnabled = false }
    }

    func clearLastFMCredentials() {
        MusoKeychain.delete(Self.lfmApiKeyAccount)
        MusoKeychain.delete(Self.lfmSecretAccount)
        MusoKeychain.delete(Self.lfmSessionAccount)
        hasLastFMCredentials = false
        lastFMEnabled = false
    }

    func scrobble(_ video: MusicVideo, timestamp: Date = Date()) {
        let artist = VideoArtistResolver.shared.artist(for: video)
        let title = video.title
        guard !title.isEmpty else { return }

        if listenBrainzEnabled, let token = MusoKeychain.get(Self.lbTokenAccount), !token.isEmpty {
            Task {
                let ok = await Self.submitListenBrainz(artist: artist, title: title, timestamp: timestamp, token: token)
                if ok { self.lastScrobbleStatus = "Scrobbled \"\(title)\" to ListenBrainz" }
            }
        }

        if lastFMEnabled,
           let apiKey = MusoKeychain.get(Self.lfmApiKeyAccount),
           let secret = MusoKeychain.get(Self.lfmSecretAccount),
           let sessionKey = MusoKeychain.get(Self.lfmSessionAccount),
           !apiKey.isEmpty, !secret.isEmpty, !sessionKey.isEmpty {
            Task {
                let ok = await Self.submitLastFM(
                    artist: artist,
                    title: title,
                    timestamp: timestamp,
                    apiKey: apiKey,
                    apiSecret: secret,
                    sessionKey: sessionKey
                )
                if ok { self.lastScrobbleStatus = "Scrobbled \"\(title)\" to Last.fm" }
            }
        }
    }

    nonisolated private static func submitListenBrainz(artist: String, title: String, timestamp: Date, token: String) async -> Bool {
        guard let url = URL(string: "https://api.listenbrainz.org/1/submit-listens") else { return false }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("Token \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let payload: [String: Any] = [
            "listen_type": "single",
            "payload": [[
                "listened_at": Int(timestamp.timeIntervalSince1970),
                "track_metadata": [
                    "artist_name": artist.isEmpty ? "Unknown Artist" : artist,
                    "track_name": title
                ]
            ]]
        ]
        guard let body = try? JSONSerialization.data(withJSONObject: payload) else { return false }
        request.httpBody = body
        guard let (_, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse else { return false }
        return (200...299).contains(http.statusCode)
    }

    nonisolated private static func submitLastFM(
        artist: String,
        title: String,
        timestamp: Date,
        apiKey: String,
        apiSecret: String,
        sessionKey: String
    ) async -> Bool {
        guard let url = URL(string: "https://ws.audioscrobbler.com/2.0/") else { return false }
        var params: [String: String] = [
            "method": "track.scrobble",
            "artist": artist.isEmpty ? "Unknown Artist" : artist,
            "track": title,
            "timestamp": String(Int(timestamp.timeIntervalSince1970)),
            "api_key": apiKey,
            "sk": sessionKey
        ]
        // Last.fm API signature requires MD5 over sorted key+value pairs + shared secret.
        let sigInput = params.keys.sorted().map { "\($0)\(params[$0] ?? "")" }.joined() + apiSecret
        let digest = Insecure.MD5.hash(data: Data(sigInput.utf8))
        params["api_sig"] = digest.map { String(format: "%02x", $0) }.joined()
        params["format"] = "json"

        var components = URLComponents()
        components.queryItems = params.map { URLQueryItem(name: $0.key, value: $0.value) }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = components.percentEncodedQuery?.data(using: .utf8)

        guard let (_, response) = try? await URLSession.shared.data(for: request),
              let http = response as? HTTPURLResponse else { return false }
        return (200...299).contains(http.statusCode)
    }
}

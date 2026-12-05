import Foundation
import Combine
import WatchConnectivity

struct WatchPlaylistItem: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let count: Int
}

struct WatchQueueItem: Identifiable, Equatable, Sendable {
    let id: String
    let title: String
    let artist: String
}

/// Companion watchOS WatchConnectivity client syncing with `WatchConnectivityManager` on iPhone.
@MainActor
final class WatchSessionClient: NSObject, ObservableObject {
    @Published private(set) var title = "Not Playing"
    @Published private(set) var artist = ""
    @Published private(set) var artworkURL: URL?
    @Published private(set) var isPlaying = false
    @Published private(set) var isOffline = false
    @Published private(set) var isShuffled = false
    @Published private(set) var repeatMode = "off"
    @Published private(set) var isLiked = false
    @Published private(set) var downloadCount = 0
    @Published private(set) var playlists: [WatchPlaylistItem] = []
    @Published private(set) var upcoming: [WatchQueueItem] = []
    @Published private(set) var isReachable = false

    nonisolated(unsafe) private var session: WCSession?

    override init() {
        super.init()
    }

    func activate() {
        guard WCSession.isSupported() else { return }
        let wc = WCSession.default
        wc.delegate = self
        session = wc
        if wc.activationState != .activated {
            wc.activate()
        } else {
            applyPayload(wc.receivedApplicationContext)
            sendCommand("requestSync")
        }
    }

    func sendCommand(_ command: String, extra: [String: Any] = [:]) {
        guard let session, session.activationState == .activated else { return }
        var payload = extra
        payload["command"] = command
        if session.isReachable {
            session.sendMessage(payload, replyHandler: nil, errorHandler: nil)
        } else {
            session.transferUserInfo(payload)
        }
    }

    private func applyPayload(_ payload: [String: Any]) {
        guard !payload.isEmpty else { return }
        if let t = payload["title"] as? String { title = t }
        if let a = payload["artist"] as? String { artist = a }
        if let urlStr = payload["artworkURL"] as? String, !urlStr.isEmpty {
            artworkURL = URL(string: urlStr)
        } else {
            artworkURL = nil
        }
        if let playing = payload["isPlaying"] as? Bool { isPlaying = playing }
        if let offline = payload["isOffline"] as? Bool { isOffline = offline }
        if let shuffled = payload["isShuffled"] as? Bool { isShuffled = shuffled }
        if let rep = payload["repeatMode"] as? String { repeatMode = rep }
        if let liked = payload["isLiked"] as? Bool { isLiked = liked }
        if let dl = payload["downloadCount"] as? Int { downloadCount = dl }

        if let rawPlaylists = payload["playlists"] as? [[String: Any]] {
            playlists = rawPlaylists.compactMap { dict in
                guard let id = dict["id"] as? String,
                      let name = dict["name"] as? String else { return nil }
                return WatchPlaylistItem(id: id, name: name, count: (dict["count"] as? Int) ?? 0)
            }
        }
        if let rawUpcoming = payload["upcoming"] as? [[String: Any]] {
            upcoming = rawUpcoming.compactMap { dict in
                guard let id = dict["id"] as? String,
                      let title = dict["title"] as? String else { return nil }
                return WatchQueueItem(id: id, title: title, artist: (dict["artist"] as? String) ?? "")
            }
        }
    }
}

extension WatchSessionClient: WCSessionDelegate {
    nonisolated func session(_ session: WCSession, activationDidCompleteWith activationState: WCSessionActivationState, error: Error?) {
        let reachable = session.isReachable
        let context = session.receivedApplicationContext
        let data = try? PropertyListSerialization.data(fromPropertyList: context, format: .binary, options: 0)
        Task { @MainActor in
            self.isReachable = reachable
            if let data,
               let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {
                self.applyPayload(dict)
            }
            self.sendCommand("requestSync")
        }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        let reachable = session.isReachable
        Task { @MainActor in
            self.isReachable = reachable
            if reachable { self.sendCommand("requestSync") }
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        let data = try? PropertyListSerialization.data(fromPropertyList: applicationContext, format: .binary, options: 0)
        Task { @MainActor in
            if let data,
               let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {
                self.applyPayload(dict)
            }
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any]) {
        let data = try? PropertyListSerialization.data(fromPropertyList: message, format: .binary, options: 0)
        Task { @MainActor in
            if let data,
               let dict = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any] {
                self.applyPayload(dict)
            }
        }
    }
}

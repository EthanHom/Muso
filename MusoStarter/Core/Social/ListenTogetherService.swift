import Foundation
import Combine
import MultipeerConnectivity
import UIKit

struct ListenTogetherSyncPacket: Codable, Sendable {
    let video: MusicVideo
    let isPlaying: Bool
    let elapsedTime: Double
    let sentAt: Date
}

/// Synchronized peer-to-peer listening rooms over native MultipeerConnectivity with encrypted sessions and 4-char room codes.
@MainActor
final class ListenTogetherService: ObservableObject {
    static let shared = ListenTogetherService()

    enum Role: String {
        case idle
        case hosting
        case joined
    }

    @Published private(set) var role: Role = .idle
    @Published private(set) var roomCode: String = ""
    @Published private(set) var connectedPeers: [String] = []
    @Published private(set) var statusMessage: String?

    var onReceiveSync: ((ListenTogetherSyncPacket) -> Void)?

    private static let serviceType = "muso-listen"
    private let localPeerID: MCPeerID
    private var session: MCSession?
    private var advertiser: MCNearbyServiceAdvertiser?
    private var browser: MCNearbyServiceBrowser?
    private var bridge: MultipeerBridge?
    private var targetRoomCode: String = ""

    init() {
        let name = UIDevice.current.name
        self.localPeerID = MCPeerID(displayName: name.isEmpty ? "Muso Listener" : name)
    }

    var isActive: Bool { role != .idle }

    func startHosting() {
        leaveRoom()
        let code = Self.generateRoomCode()
        roomCode = code
        targetRoomCode = code
        role = .hosting
        statusMessage = "Hosting room \(code). Share the code or QR with nearby devices."

        let mcSession = MCSession(peer: localPeerID, securityIdentity: nil, encryptionPreference: .required)
        let mcBridge = makeBridge(session: mcSession, targetCode: code, isHost: true)
        mcSession.delegate = mcBridge
        let adv = MCNearbyServiceAdvertiser(
            peer: localPeerID,
            discoveryInfo: ["room": code],
            serviceType: Self.serviceType
        )
        adv.delegate = mcBridge
        adv.startAdvertisingPeer()

        self.session = mcSession
        self.bridge = mcBridge
        self.advertiser = adv
    }

    func joinRoom(code rawCode: String) {
        let code = rawCode.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        guard code.count == 4 else {
            statusMessage = "Enter a valid 4-character room code."
            return
        }
        leaveRoom()
        roomCode = code
        targetRoomCode = code
        role = .joined
        statusMessage = "Searching for room \(code) on your local network…"

        let mcSession = MCSession(peer: localPeerID, securityIdentity: nil, encryptionPreference: .required)
        let mcBridge = makeBridge(session: mcSession, targetCode: code, isHost: false)
        mcSession.delegate = mcBridge
        let br = MCNearbyServiceBrowser(peer: localPeerID, serviceType: Self.serviceType)
        br.delegate = mcBridge
        br.startBrowsingForPeers()

        self.session = mcSession
        self.bridge = mcBridge
        self.browser = br
    }

    func leaveRoom() {
        advertiser?.stopAdvertisingPeer()
        advertiser = nil
        browser?.stopBrowsingForPeers()
        browser = nil
        session?.disconnect()
        session = nil
        bridge = nil
        role = .idle
        roomCode = ""
        targetRoomCode = ""
        connectedPeers = []
        statusMessage = nil
    }

    func broadcastPlayback(video: MusicVideo, isPlaying: Bool, elapsedTime: Double) {
        guard role == .hosting, let session, !session.connectedPeers.isEmpty else { return }
        let packet = ListenTogetherSyncPacket(
            video: video,
            isPlaying: isPlaying,
            elapsedTime: elapsedTime,
            sentAt: Date()
        )
        guard let data = try? JSONEncoder().encode(packet) else { return }
        try? session.send(data, toPeers: session.connectedPeers, with: .reliable)
    }

    private func makeBridge(session: MCSession, targetCode: String, isHost: Bool) -> MultipeerBridge {
        MultipeerBridge(
            session: session,
            targetCode: targetCode,
            isHost: isHost,
            onPeersChanged: { [weak self] names in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.connectedPeers = names
                    if !names.isEmpty {
                        self.statusMessage = "Connected with \(names.joined(separator: ", "))"
                    } else if self.role == .hosting {
                        self.statusMessage = "Hosting room \(self.roomCode). Waiting for listeners…"
                    }
                }
            },
            onDataReceived: { [weak self] data in
                Task { @MainActor [weak self] in
                    guard let self, self.role == .joined,
                          let packet = try? JSONDecoder().decode(ListenTogetherSyncPacket.self, from: data) else { return }
                    self.onReceiveSync?(packet)
                }
            }
        )
    }

    private static func generateRoomCode() -> String {
        let alphabet = Array("ABCDEFGHJKLMNPQRSTUVWXYZ23456789")
        return String((0..<4).compactMap { _ in alphabet.randomElement() })
    }
}

private final class MultipeerBridge: NSObject, MCSessionDelegate, MCNearbyServiceAdvertiserDelegate, MCNearbyServiceBrowserDelegate, @unchecked Sendable {
    nonisolated(unsafe) private weak var mcSession: MCSession?
    private let targetCode: String
    private let isHost: Bool
    private let onPeersChanged: @Sendable ([String]) -> Void
    private let onDataReceived: @Sendable (Data) -> Void

    nonisolated init(
        session: MCSession,
        targetCode: String,
        isHost: Bool,
        onPeersChanged: @escaping @Sendable ([String]) -> Void,
        onDataReceived: @escaping @Sendable (Data) -> Void
    ) {
        self.mcSession = session
        self.targetCode = targetCode
        self.isHost = isHost
        self.onPeersChanged = onPeersChanged
        self.onDataReceived = onDataReceived
    }

    nonisolated func session(_ session: MCSession, peer peerID: MCPeerID, didChange state: MCSessionState) {
        onPeersChanged(session.connectedPeers.map(\.displayName))
    }

    nonisolated func session(_ session: MCSession, didReceive data: Data, fromPeer peerID: MCPeerID) {
        onDataReceived(data)
    }

    nonisolated func session(_ session: MCSession, didReceive stream: InputStream, withName streamName: String, fromPeer peerID: MCPeerID) {}
    nonisolated func session(_ session: MCSession, didStartReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, with progress: Progress) {}
    nonisolated func session(_ session: MCSession, didFinishReceivingResourceWithName resourceName: String, fromPeer peerID: MCPeerID, at localURL: URL?, withError error: Error?) {}

    nonisolated func advertiser(_ advertiser: MCNearbyServiceAdvertiser, didReceiveInvitationFromPeer peerID: MCPeerID, withContext context: Data?, invitationHandler: @escaping (Bool, MCSession?) -> Void) {
        guard isHost, let mcSession else { invitationHandler(false, nil); return }
        let code = context.flatMap { String(data: $0, encoding: .utf8) }
        guard code == targetCode else { invitationHandler(false, nil); return }
        invitationHandler(true, mcSession)
    }

    nonisolated func browser(_ browser: MCNearbyServiceBrowser, foundPeer peerID: MCPeerID, withDiscoveryInfo info: [String: String]?) {
        guard !isHost, info?["room"] == targetCode, let mcSession else { return }
        let codeData = targetCode.data(using: .utf8)
        browser.invitePeer(peerID, to: mcSession, withContext: codeData, timeout: 15)
    }

    nonisolated func browser(_ browser: MCNearbyServiceBrowser, lostPeer peerID: MCPeerID) {}
}

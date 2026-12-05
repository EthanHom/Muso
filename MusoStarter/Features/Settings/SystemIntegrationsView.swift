import Foundation
import SwiftUI
import Intents

struct SystemIntegrationsView: View {
    @ObservedObject var watch: WatchConnectivityManager = WatchConnectivityManager.shared
    @State private var siriStatus: INSiriAuthorizationStatus = INPreferences.siriAuthorizationStatus()

    var body: some View {
        Form {
            Section {
                LabeledContent("Siri authorization", value: siriStatusLabel)
                if siriStatus != .authorized {
                    Button("Enable Siri Voice Control") {
                        INPreferences.requestSiriAuthorization { status in
                            Task { @MainActor in
                                siriStatus = status
                            }
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("Voice commands you can say:")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text("• \"Hey Siri, play Blinding Lights on Muso\"")
                    Text("• \"Hey Siri, play a song on Muso\"")
                    Text("• \"Hey Siri, play my workout playlist in Muso\"")
                    Text("• \"Hey Siri, play my downloads on Muso\"")
                    Text("• \"Hey Siri, skip song in Muso\"")
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
            } header: {
                Text("Siri & Shortcuts")
            }

            Section {
                LabeledContent("Apple Watch paired", value: watch.isPaired ? "Yes" : "No")
                LabeledContent("Muso Watch app installed", value: watch.isWatchAppInstalled ? "Yes" : "No")
                LabeledContent("Live Watch session", value: watch.isReachable ? "Connected" : "Standby")
                Button("Sync Playback & Playlists to Watch") {
                    watch.activate()
                    watch.publishSnapshot()
                }
            } header: {
                Text("Apple Watch")
            } footer: {
                Text("Standard Apple Watch Now Playing controls work automatically. Installing the companion WatchApp target adds playlist browsing, downloads, shuffle, repeat, and like sync over WatchConnectivity.")
            }

            Section {
                Label("CarPlay Audio Ready", systemImage: "car.fill")
                Text("Includes Recent, Playlists, Offline Downloads, and Now Playing CarPlay templates (`CarPlaySceneDelegate`). Enable the Apple Developer CarPlay Audio entitlement in Xcode Signing & Capabilities to run on a CarPlay head unit or CarPlay Simulator.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Apple CarPlay")
            }
        }
        .navigationTitle("Siri, Watch & CarPlay")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            siriStatus = INPreferences.siriAuthorizationStatus()
            watch.activate()
        }
    }

    private var siriStatusLabel: String {
        switch siriStatus {
        case .authorized: return "Authorized"
        case .denied: return "Denied (Check iOS Settings)"
        case .restricted: return "Restricted"
        case .notDetermined: return "Not Configured"
        @unknown default: return "Unknown"
        }
    }
}

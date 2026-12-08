import Foundation
import SwiftUI
import AppIntents

struct SystemIntegrationsView: View {
    @ObservedObject var watch: WatchConnectivityManager = WatchConnectivityManager.shared
    @State private var shortcutsRefreshed = false

    var body: some View {
        Form {
            Section {
                LabeledContent("Siri App Shortcuts", value: "Ready")
                ShortcutsLink()
                Button("Refresh Siri Phrases") {
                    MusoAppShortcuts.updateAppShortcutParameters()
                    shortcutsRefreshed = true
                }
                if shortcutsRefreshed {
                    Text("Siri voice phrases refreshed.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                VStack(alignment: .leading, spacing: 6) {
                    Text("Voice commands you can say:")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text("• \"Hey Siri, play playlist Workout in Muso\"")
                    Text("• \"Hey Siri, play my liked songs in Muso\"")
                    Text("• \"Hey Siri, play a song on Muso\"")
                    Text("• \"Hey Siri, play my downloads on Muso\"")
                    Text("• \"Hey Siri, skip song in Muso\"")
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
            } header: {
                Text("Siri & Shortcuts")
            } footer: {
                Text("Uses native iOS App Shortcuts so Siri works immediately without requiring a paid SiriKit entitlement. Enable Siri in Xcode Signing & Capabilities if you also want legacy SiriKit media requests.")
            }

            Section {
                LabeledContent("WatchConnectivity", value: watch.isSupported ? "Supported" : "Unavailable")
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
                Text("Includes Playlists (with per-song tracklists & Liked Songs), Songs, Following Artists, Offline Downloads, and Now Playing CarPlay templates. Enable Apple's CarPlay Audio entitlement in Xcode Signing & Capabilities to run on a CarPlay head unit or CarPlay Simulator.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } header: {
                Text("Apple CarPlay")
            }
        }
        .navigationTitle("Siri, Watch & CarPlay")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            watch.activate()
        }
    }
}

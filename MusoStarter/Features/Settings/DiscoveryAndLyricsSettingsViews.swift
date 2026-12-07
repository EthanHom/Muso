import Foundation
import SwiftUI

struct BlockedContentSettingsView: View {
    @ObservedObject var store: ContentFilterAndRecsStore = ContentFilterAndRecsStore.shared

    var body: some View {
        List {
            Section("Blocked Artists") {
                if store.blockedArtists.isEmpty {
                    Text("No blocked artists.").foregroundStyle(.secondary)
                } else {
                    ForEach(store.blockedArtists.sorted(), id: \.self) { artist in
                        HStack {
                            Text(artist.capitalized)
                            Spacer()
                            Button("Unblock") { store.unblockArtist(artist) }
                                .font(.caption.weight(.semibold))
                        }
                    }
                }
            }

            Section("Blocked Songs") {
                if store.blockedTrackIDs.isEmpty {
                    Text("No blocked songs.").foregroundStyle(.secondary)
                } else {
                    ForEach(store.blockedTrackIDs.sorted(), id: \.self) { id in
                        HStack {
                            Text(store.blockedTrackTitles[id] ?? id)
                                .lineLimit(1)
                            Spacer()
                            Button("Unblock") { store.unblockTrack(id) }
                                .font(.caption.weight(.semibold))
                        }
                    }
                }
            }
        }
        .navigationTitle("Blocked Content")
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct LyricsSettingsView: View {
    @ObservedObject var prefs: LyricsPreferencesStore = LyricsPreferencesStore.shared

    var body: some View {
        List {
            Section {
                Toggle("Romanization / Transliteration", isOn: $prefs.showRomanization)
                LabeledContent("Saved custom lyrics", value: "\(prefs.customLyricsCount)")
            } header: {
                Text("Display")
            } footer: {
                Text("Automatically shows Latin transliteration below Japanese, Korean, Chinese, Cyrillic, Greek, Arabic, and Thai lyrics using on-device Apple CFStringTransform.")
            }

            Section {
                ForEach(prefs.providerOrder) { provider in
                    Toggle(provider.title, isOn: Binding(
                        get: { prefs.isEnabled(provider) },
                        set: { prefs.setEnabled($0, for: provider) }
                    ))
                }
                .onMove { offsets, destination in
                    prefs.moveProviders(fromOffsets: offsets, toOffset: destination)
                }
            } header: {
                Text("Provider Priority")
            } footer: {
                Text("Tap Edit to drag providers into your preferred priority order. Saved custom lyrics always take highest priority.")
            }
        }
        .navigationTitle("Lyrics Settings")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { EditButton() }
    }
}

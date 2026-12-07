import SwiftUI

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var auth: GoogleAuthStore
    @ObservedObject var history: ListeningHistoryStore
    @ObservedObject var appearance: AppearanceStore
    @ObservedObject var downloads: DownloadManager
    @ObservedObject var trackResume: TrackResumeStore
    @ObservedObject var audioPreferences: AudioPreferencesStore = AudioPreferencesStore.shared
    @ObservedObject var audioEffects: AudioEffectsStore = AudioEffectsStore.shared
    @State private var showsSoundEffects = false

    var body: some View {
        NavigationStack {
            Form {
                Section("Appearance") {
                    Picker("Theme", selection: $appearance.mode) {
                        ForEach(AppAppearance.allCases) { option in
                            Text(option.title).tag(option)
                        }
                    }
                    .pickerStyle(.segmented)
                    Toggle("Liquid Glass controls", isOn: $appearance.liquidGlassEnabled)
                    Toggle("Pure Black dark mode", isOn: $appearance.pureBlackDarkMode)
                    Toggle("Dynamic artwork player background", isOn: $appearance.dynamicPlayerBackground)
                    NavigationLink {
                        PlayerCustomizationSettingsView()
                    } label: {
                        Label("Player Controls & Haptics", systemImage: "hand.tap")
                    }
                }

                Section("Audio & playback") {
                    Button {
                        showsSoundEffects = true
                    } label: {
                        HStack {
                            Label("Equalizer, Loudness & Spatial Audio", systemImage: "slider.vertical.3")
                            Spacer()
                            Text(audioEffectsSummary)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }

                    Picker("Streaming quality", selection: $audioPreferences.streamingQuality) {
                        ForEach(AudioQualityPreference.allCases) { quality in
                            Text(quality.title).tag(quality)
                        }
                    }
                    Text(audioPreferences.streamingQuality.detail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)

                    Picker("Track crossfade", selection: $audioPreferences.crossfadeDuration) {
                        ForEach(CrossfadeDuration.allCases) { duration in
                            Text(duration.title).tag(duration)
                        }
                    }
                    Text("Smoothly fades between songs and skips automatically within consecutive album tracks.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)

                    Toggle("Mix with other audio", isOn: $audioPreferences.mixWithOtherAudio)
                    Text("Allows Muso to keep playing alongside other apps such as videos or games.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)

                    Toggle("Use account fallback for restricted tracks", isOn: $audioPreferences.authenticatedPlaybackFallback)
                }

                Section("Offline downloads") {
                    Picker("Download quality", selection: $audioPreferences.downloadQuality) {
                        ForEach(AudioQualityPreference.allCases) { quality in
                            Text(quality.title).tag(quality)
                        }
                    }
                    Text(audioPreferences.downloadQuality.detail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)

                    Toggle("Download over Wi-Fi only", isOn: $audioPreferences.wifiOnlyDownloads)
                    Toggle("Auto-download liked songs", isOn: $audioPreferences.autoDownloadLikedSongs)
                    LabeledContent("Downloaded songs", value: "\(downloads.tracks.count)")
                    LabeledContent("Storage used", value: downloads.formattedStorageSize)
                    Text("Downloaded audio files are stored locally on this device and excluded from iCloud backup.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    if !downloads.tracks.isEmpty || !downloads.activeDownloads.isEmpty {
                        Button("Delete all downloads", role: .destructive) {
                            downloads.deleteAllDownloads()
                        }
                    }
                }

                Section("Playback resume") {
                    LabeledContent("Saved long-track positions", value: "\(trackResume.points.count)")
                    Text("Muso remembers your active queue and exact timestamp on relaunch without auto-playing, and saves resume points for tracks 10 minutes or longer.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                    if !trackResume.points.isEmpty {
                        Button("Clear saved long-track positions", role: .destructive) {
                            trackResume.clearAll()
                        }
                    }
                }

                Section("Your music, connected") {
                    if auth.isSignedIn {
                        Label(auth.displayName, systemImage: "person.crop.circle.fill")
                        Text(auth.hasWriteScope
                             ? "Two-way YouTube Music sync is active for liked songs and playlists."
                             : "Signed in with read-only access. Grant write access to like songs and upload playlists to YouTube.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        if !auth.hasWriteScope {
                            Button("Enable YouTube Write Sync") {
                                Task { _ = await auth.requestWriteAccess() }
                            }
                        }
                        Button("Sign out") { auth.signOut() }
                        Button("Disconnect Google and clear listening history", role: .destructive) {
                            history.clear()
                            Task { await auth.disconnect() }
                        }
                    } else {
                        Text("Sign in to connect your liked music, sync likes/playlists, and get personalized picks.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                        Button {
                            Task { await auth.signIn() }
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: "person.badge.key.fill")
                                    .foregroundStyle(HomePalette.coral)
                                Text(auth.isBusy ? "Signing in…" : "Sign in with Google")
                                    .font(.headline)
                                Spacer()
                                if auth.isBusy {
                                    ProgressView()
                                }
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 4)
                            .contentShape(Rectangle())
                        }
                        .disabled(auth.isBusy)
                    }
                    if auth.isBusy && auth.isSignedIn { ProgressView() }
                    if let error = auth.errorMessage { Text(error).font(.footnote).foregroundStyle(.red) }
                }

                Section("Discovery & Integrations") {
                    NavigationLink {
                        SystemIntegrationsView()
                    } label: {
                        Label("Siri, Apple Watch & CarPlay", systemImage: "waveform.circle.fill")
                    }
                    NavigationLink {
                        BlockedContentSettingsView()
                    } label: {
                        Label("Blocked Songs & Artists", systemImage: "hand.raised")
                    }
                    NavigationLink {
                        ScrobblingSettingsView()
                    } label: {
                        Label("Last.fm & ListenBrainz Scrobbling", systemImage: "dot.radiowaves.left.and.right")
                    }
                }

                Section("Lyrics") {
                    NavigationLink {
                        LyricsSettingsView()
                    } label: {
                        Label("Providers, Priority & Romanization", systemImage: "text.quote")
                    }
                    Text("Supports Lrcmux, LRCLIB, YouTube Captions, KuGou, Genius, custom saved lyrics, and automatic romanization.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                if auth.isSignedIn || !history.playEvents.isEmpty {
                    Section("Listening history") {
                        Text("Recently played and Stats play logs are saved on this device.")
                        Button("Clear listening history & stats", role: .destructive) { history.clear() }
                    }
                }
            }
            .navigationTitle("Account")
            .toolbar { Button("Done") { dismiss() } }
            .sheet(isPresented: $showsSoundEffects) {
                SoundEffectsView(effects: audioEffects, trackLoudnessDB: nil)
            }
        }
        .onAppear { appearance.applyToWindows() }
    }

    private var audioEffectsSummary: String {
        var active: [String] = []
        if audioEffects.eqEnabled { active.append("EQ") }
        if audioEffects.loudnessNormalizationEnabled { active.append("Norm") }
        if audioEffects.volumeBoostDB > 0.1 { active.append("Boost") }
        if audioEffects.spatialAudioEnabled { active.append("Spatial") }
        return active.isEmpty ? "Off" : active.joined(separator: " · ")
    }
}

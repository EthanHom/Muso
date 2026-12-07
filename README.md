# Muso

### *Disclaimer: For Personal Use Only*

Muso is a native iOS SwiftUI music player built for **iOS 26+** (`IPHONEOS_DEPLOYMENT_TARGET = 26.2`, Xcode 26.2) that unifies **YouTube Music**, **SoundCloud**, and **Local Device Audio Files** inside one native Apple-framework experience — complete with offline downloads, real-time 10-band EQ & spatial DSP, multi-provider synced & romanized lyrics, on-device stats/Recap, ShazamKit song recognition, Listen Together rooms, Siri voice playback, Apple Watch companion sync, and Apple CarPlay Audio templates.

Open `MusoStarter.xcodeproj` in Xcode and run the **MusoStarter** scheme.

---

## Complete Feature History Starting from `main`

Below is the full chronological breakdown of every feature added on top of `main`:

### Baseline (`main`)
- Native YouTube Music discovery via `YouTubeSDK` (Search, autocomplete suggestions, regional guest charts, signed-in Home & Liked songs, autoplay song radio, album/playlist browsing).
- Basic `AVPlayerService` audio playback via `YouTubeKit`, mini-player tab bar accessory, Up Next queue reordering, and Control Center controls.
- Local playlists (`LibraryStore`), Siri playlist shortcut (`PlayLibraryPlaylistIntent`), optional read-only Google Sign-In, and native lyrics from Lrcmux, LRCLIB, and Genius.

### Phase 1 — `feature/dark-mode-downloads-resume`
- **Full Dark Mode Support (`AppearanceStore`, `HomePalette`):** System / Light / Dark appearance picker in Account Settings, adaptive surfaces/gradients, and `AccentColor` light/dark variants.
- **Offline Song Downloads (`DownloadModels`, `DownloadManager`, `DownloadsView`):** Background `URLSession` audio downloading, local cover art caching, `isExcludedFromBackup = true`, strict HTTPS & path traversal sanitization (`DownloadPathSanitizer`), and local-first offline playback.
- **Playback Session & Long-Track Resume (`PlaybackResumePolicy`, `TrackResumeStore`, `PlaybackQueueStore`):** Persists the active queue and exact timestamp on pause/background/relaunch without auto-playing, plus remembers per-track resume points for tracks `>= 10 minutes`.

### Phase 2 — `2-feature/dark-mode-downloads-resume-fixes`
- **System Appearance Reset Fix (`AppearanceStore.applyToWindows`):** Directly updates `UIWindow.overrideUserInterfaceStyle` across all connected `UIWindowScene` windows so switching `Dark → Light → System` (and vice versa) immediately updates active screens and sheets.
- **Direct Audio Stream Resolver (`InnerTubeAudioResolver`):** Replaced broken `YouTubeKit` web signature decoding for downloads/playback with YouTube's `VISIONOS` InnerTube client chain + `sw.js_data` `visitorData` for cipher-free direct HTTPS audio streams.

### Phase 3 (Wave 1) — `3-feature/liquid-glass-quality-playback-queue`
- **iOS 26 Liquid Glass & Themes (`LiquidGlassSupport`):** Native `.glassEffect(_:in:)` & `GlassEffectContainer` controls respecting `accessibilityReduceTransparency`, **Pure Black (AMOLED)** dark mode toggle, and **Dynamic Artwork Player Background**.
- **Audio Quality & Bitrate Controls (`AudioPreferencesStore`):** Independent **Streaming quality** and **Download quality** (`Low ~48–64 kbps`, `Standard ~128 kbps`, `High up to 256 kbps`), **Wi-Fi-only downloads** (`NWPathMonitor` + `allowsExpensiveNetworkAccess = false`), **Mix with other audio**, and live **Codec / Bitrate / Sample Rate** readout in Now Playing (enriched via `AVAssetTrack`).
- **Playback & Queue Upgrades (`PlaybackQueueStore`, `SleepTimerController`, `PlayerControlsSheets`):**
  - Shuffle (with original-order restoration) & Repeat (`Off` / `Repeat All` / `Repeat One`).
  - Sleep Timer (countdown, clock time, end of song, end of queue, `+5`/`+15 min`, smooth fade-out).
  - Track Crossfade (`Off`, `2s`–`12s`, automatically skipped between consecutive same-album tracks).
  - Multi-Queue Management (create, rename, switch, delete saved queues), **Save Queue as Playlist**, swipe-to-remove with **Undo** toast, and **Select / Bulk Remove**.
  - Playback Speed (`0.5x`–`2.0x`) & **Varispeed** pitch/tempo toggle.
  - Mid-song **Stream Resilience** automatic recovery (up to 2 retries from current timestamp) + optional authenticated fallback for age-restricted tracks.

### Phase 4 (Waves 2–5) — `4-feature/sound-library-discovery-lyrics-extras`
- **Wave 2 — Sound & Real-Time DSP (`AudioEffectsStore`, `AudioEffectsProcessor`, `SoundEffectsView`):**
  - Lock-free real-time `MTAudioProcessingTap` **10-Band Graphic Equalizer** (`32 Hz` – `16 kHz`, `-12` to `+12 dB`).
  - 7 general presets + 6 built-in Harman-target **AutoEq Headphone Profiles** (AirPods Pro 2, AirPods Max, Sony WH-1000XM5, Sennheiser HD 600, Bose QC Ultra, Beats Studio Pro).
  - **Volume Normalization** using YouTube `loudnessDb` metadata + soft-limited (`tanhf`) **Volume Boost** up to `+9 dB`.
  - **Spatial Virtual Soundstage** (`15°`–`90°` width) + optional `CMHeadphoneMotionManager` **Head Tracking**.
- **Wave 3 — Library Power Tools, Local Files, Sync, Stats & Scrobbling:**
  - **Bulk & Auto-Downloads:** "Download All" on playlists, albums, and artist pages + **Auto-download liked songs**.
  - **Local Device Audio Files (`LocalAudioLibraryStore`, `LocalFilesView`):** Import `MP3`, `FLAC`, `M4A`, `WAV`, `AAC`, and `AIFF` via iOS Files, extract embedded tags/artwork via `AVURLAsset`, and play alongside streaming tracks.
  - **Playlist Tools (`LibraryStore`, `LibraryView`):** Custom playlist covers (`PhotosPicker`), drag-to-reorder playlists, and one-tap **Remove Duplicates**.
  - **Import / Export & Full Backup (`PlaylistTransferService`, `LibraryTransferView`):** M3U/M3U8 & Spotify/Apple Music CSV import (with automatic search matching) and export via `ShareLink`, plus full JSON library backup/restore.
  - **Two-Way YouTube Music Sync (`GoogleAuthStore`, `YouTubeSyncService`):** Expanded OAuth to `https://www.googleapis.com/auth/youtube` for liking/unliking tracks (`videos/rate`), importing YouTube playlists, and uploading local playlists to YouTube.
  - **Detailed Play History, Stats & Muso Recap (`ListeningHistoryStore`, `StatsAndRecapView`):** Timestamped play log (up to 2,000 events), `7D` / `30D` / `Year` / `All Time` stats, 24-hour activity chart, Top Songs/Artists, and swipeable **Muso Recap** story cards with "Save Recap as Playlist".
  - **Scrobbling (`ScrobbleService`, `ScrobblingSettingsView`):** Native HTTPS **ListenBrainz** and **Last.fm** scrobbling with all credentials stored strictly in the **iOS Keychain**.
- **Wave 4 — Discovery, Blocking, Artist Pages & Lyrics Upgrades:**
  - **On-Device Discovery & Blocking (`ContentFilterAndRecsStore`, `HomeView`):** Learns from completions, skips (`< 30s`), and likes; adds **Mood / Context Chips** (`All`, `Discover`, `Favorites`, `Focus`, `Chill`, `Energy`), **Familiarity Dial**, **"Discover something new"** shelf, **"Don't play this song"** / **"Block artist"** controls, and **Adaptive Live Radio** re-ranking.
  - **Artist Pages (`ArtistDetailView`, `MusicCollectionParser`):** Full artist profiles with bio, subscriber count, Top Songs, Albums & Releases discography, and Related Artists ("Fans Also Like").
  - **Lyrics Upgrades (`NativeLyricsProviders`, `LyricsPreferencesStore`, `LyricsView`):** Added **YouTube Captions** (`json3`) and **KuGou** (LRC) providers, drag-reorderable provider priority & toggles, native `CFStringTransform` **Romanization / Transliteration** (Japanese, Korean, Chinese, Cyrillic, Greek, Arabic, Devanagari, Thai), **Manual Lyrics Search**, and built-in plain/LRC **Custom Lyrics Editor**.
- **Wave 5 — UI, System & Native Apple Extras:**
  - **Landscape & iPad Split-View Player (`NowPlayingView`):** Side-by-side player deck + Up Next queue when `width > height && width >= 640`.
  - **Song Recognition (`SongRecognitionService`, `SongRecognitionView`):** Native Apple **ShazamKit** microphone recognition + local "What You've Heard" history + one-tap play/add-to-playlist.
  - **Listen Together (`ListenTogetherService`, `ListenTogetherView`):** Encrypted peer-to-peer listening rooms over native `MultipeerConnectivity` via 4-character room codes or QR codes (`muso://listen/<CODE>`).
  - **Customizable Player Controls, Haptics & AirPlay (`PlayerCustomizationStore`, `MusoHaptics`, `AirPlayRoutePickerButton`):** Reorder/toggle Now Playing action buttons, set haptic intensity (`Off`/`Light`/`Medium`/`Strong`), and switch outputs via native `AVRoutePickerView`.
  - **WidgetKit Shared Snapshot (`WidgetSnapshotStore`):** Publishes `NowPlayingSnapshot.json` for Home Screen Widget extensions.

### Phase 5 (Wave 6) — `5-feature/soundcloud-siri-watch-carplay`
- **SoundCloud Ad-Free Streaming & Offline Downloading (`SoundCloudService`):**
  - Search SoundCloud's catalog directly via the **All / YouTube / SoundCloud** segmented picker in [SearchView](MusoStarter/Features/Search/SearchView.swift), or paste any `https://soundcloud.com/...` or `on.soundcloud.com/...` track link directly in Search.
  - Dynamically discovers SoundCloud's public web `client_id` over HTTPS using desktop SPA asset scanning across all `*.sndcdn.com/assets/*.js` bundles (zero hardcoded secrets) and selects full-length non-snipped **progressive MP3/AAC** streams for ad-free playback and direct background offline downloads via `DownloadManager`, falling back to HLS streaming when only HLS is offered.
  - Includes SoundCloud **related-track autoplay radio** (`/tracks/<id>/related`), upgraded `-t500x500` artwork, and compact orange **SC** badges on SoundCloud rows.
- **Siri Voice Control (`PlaylistIntents`, `SiriMediaIntentHandler`, `MusoPlaybackHub`):**
  - **App Shortcuts (`AppIntents` — zero entitlements required):** *"Play a song in Muso"*, *"Play from SoundCloud in Muso"*, *"Play [Playlist] in Muso"*, *"Play my downloads in Muso"*, *"Pause Muso"*, *"Next song in Muso"*, *"Previous song in Muso"*, and *"Shuffle Muso"* — works out of the box on both free and paid Apple Developer accounts.
  - **Direct SiriKit Media Requests (`INPlayMediaIntent`):** Optional in-app `SiriMediaIntentHandler` handles *"Hey Siri, play Blinding Lights on Muso"* when the Siri capability is enabled in Xcode.
- **Apple Watch Companion (`WatchConnectivityManager` + `WatchApp/`):**
  - Built-in Apple Watch **Now Playing** remote controls work automatically via `MPNowPlayingInfoCenter` / `MPRemoteCommandCenter`.
  - Added full bidirectional **`WatchConnectivity`** sync (`WatchConnectivityManager`) pushing live Now Playing state, artwork URL, shuffle/repeat/like flags, Up Next queue, playlists, and offline download counts, and receiving watch commands.
  - Included ready-to-add watchOS SwiftUI companion app source files in [`WatchApp/`](WatchApp/) (`MusoWatchApp.swift`, `WatchSessionClient.swift`, `WatchNowPlayingView.swift`, `WatchPlaylistsView.swift`).
- **Apple CarPlay Audio (`CarPlaySceneDelegate`):**
  - Full native `CPTemplateApplicationSceneDelegate` wired via `Info.plist` with **Recent**, **Playlists**, **Offline (Downloads & Local Files)**, and **Now Playing** (`CPNowPlayingTemplate` with Shuffle, Repeat, Like, and Up Next) tabs.
- **Siri, Watch & CarPlay Settings Hub (`SystemIntegrationsView`):** Native `ShortcutsLink` for Siri voice phrases (no entitlement crashes), live Apple Watch connection status + manual sync button, voice phrase cheatsheet, and CarPlay status under **Account → Discovery & Integrations**.
- **Playback Reliability, 5-Song Queue Preloading & Smooth Scrubbing (`AVPlayerService`, `YouTubeService`, `NowPlayingView`):**
  - **HLS-First Streaming & `-11800 / -12190` Fix:** Uses native Apple HLS AAC (`preferredPeakBitRate` capped per quality setting) by default for instantaneous start & zero `googlevideo` fMP4 throttling, switching to direct M4A when EQ/DSP is actively enabled (with conditional `MTAudioProcessingTap` attachment and an 8-second readiness watchdog that auto-recovers via HLS).
  - **5-Song Queue Lookahead Preloader:** Automatically resolves the next **5** upcoming online tracks in the queue in the background and pre-warms `AVPlayerItem` buffers for the next **2** tracks so skipping or auto-advancing starts near-instantly.
  - **Lag-Free Time Scrubber (`PlaybackScrubberView`):** Isolates the timeline observer into a lightweight child view and commits `AVPlayer.seek` once on finger release (instead of every drag frame), paired with a 4 Hz periodic tick that avoids redundant `NowPlayingView` and `MPNowPlayingInfoCenter` updates.

---

## Architecture & Dependencies

### Swift Packages (3 Existing — Zero New Third-Party Dependencies Added)
- [YouTubeSDK](https://github.com/atpugvaraa/YouTubeSDK) (`fa9bd98bafe98cd8d0918d22382001d10cdbe375`) — YouTube Music catalog search, suggestions, charts, collections, artist pages, and radio.
- [GoogleSignIn-iOS](https://github.com/google/GoogleSignIn-iOS) (`9.2.0`) — optional OAuth sign-in & token refresh.
- [YouTubeKit](https://github.com/alexeichhorn/YouTubeKit) (`e5b7d0396ce12bf3444f0d209e8436c83373b7af`) — playback metadata & fallback stream resolver.

### Native Apple Frameworks Used
`SwiftUI`, `UIKit`, `AVFoundation`, `AVKit`, `MediaPlayer`, `MediaToolbox`, `CoreMedia`, `CoreAudioTypes`, `CoreMotion`, `Network`, `PhotosUI`, `UniformTypeIdentifiers`, `ShazamKit`, `MultipeerConnectivity`, `CoreImage`, `CryptoKit`, `Security` (Keychain), `AppIntents`, `Intents`, `WatchConnectivity`, `CarPlay`.

### On-Device Storage Locations
| Data | Location | Backup Policy |
| --- | --- | --- |
| Offline downloads (YouTube & SoundCloud audio + artwork) | `Application Support/Muso/Downloads/` | Excluded from iCloud backup |
| Imported local audio files & extracted artwork | `Application Support/Muso/LocalAudio/` | Excluded from iCloud backup |
| Custom playlist covers | `Application Support/Muso/PlaylistCovers/` | Excluded from iCloud backup |
| Timestamped listening play log (up to 2,000 events) | `Application Support/Muso/PlayLog-<account>.json` | Excluded from iCloud backup |
| Cached online lyrics (up to 200 tracks) | `Application Support/Muso/Lyrics-v1.json` | Local cache |
| User-edited custom lyrics | `Application Support/Muso/CustomLyrics-v1.json` | Excluded from iCloud backup |
| WidgetKit Now Playing snapshot | `Application Support/Muso/NowPlayingSnapshot.json` (+ App Group if enabled) | Ephemeral |
| ListenBrainz & Last.fm tokens/keys | iOS Keychain (`niwong.MusoStarter.credentials`) | Device-only Keychain |
| Queues, resume points, EQ, preferences, playlists, blocked items | `UserDefaults` (`muso.*`, account-scoped where applicable) | Standard app prefs |

---

## Xcode Setup & Optional Capabilities

1. **Signing & Capabilities (Required for Physical iPhone):**
   - Open `MusoStarter.xcodeproj` → **MusoStarter** target → **Signing & Capabilities** → select your own Apple Developer **Team** (and unique Bundle Identifier if deploying to a personal device).
2. **Optional Google Sign-In & Two-Way YouTube Sync:**
   - See [GOOGLE_SETUP.md](GOOGLE_SETUP.md) to configure `Config/Google.local.xcconfig` and enable `https://www.googleapis.com/auth/youtube` in Google Cloud Console.
3. **Optional Capabilities in Xcode Signing & Capabilities:**
   - **Siri:** Click **+ Capability → Siri** to enable `"Hey Siri, play <song> on Muso"` on a physical device.
   - **ShazamKit:** Enable the **ShazamKit** capability under your App ID to run Song Recognition on device.
   - **CarPlay Audio:** Request/enable Apple's `com.apple.developer.carplay-audio` entitlement (`CarPlay Audio App`) in your Apple Developer account & provisioning profile to launch [CarPlaySceneDelegate](MusoStarter/Core/CarPlay/CarPlaySceneDelegate.swift) on a CarPlay head unit or Xcode's CarPlay Simulator (`I/O → External Displays → CarPlay`).
4. **Optional Apple Watch Companion Target (`WatchApp/`):**
   - Built-in Apple Watch Now Playing works automatically with zero extra setup.
   - To install the dedicated **Muso Watch App** (playlists, offline shuffle, Up Next, shuffle/repeat/like):
     1. In Xcode, choose **File → New → Target → watchOS → App**, name it `MusoWatch`, and set it as a companion to `MusoStarter`.
     2. Delete the template `ContentView.swift` / `*App.swift` inside the new Watch target.
     3. Add the 4 Swift files in [`WatchApp/`](WatchApp/) to the `MusoWatch` target and run.

---

## Verification & Testing

### Offline Unit Tests (macOS Terminal)
Run from the repository root:

```sh
sh Tests/run.sh
```

Compiles and runs all deterministic pure-Foundation suites with **zero warnings**:
- YouTube URL/ID validation, search ranking, suggestions, and metadata entity decoding (`YouTubeLinkTests`, `YouTubeSearchTests`, `PersonalizationTests`)
- Offline download path sanitization, HTTPS enforcement, queue session persistence, and long-track resume (`DownloadAndResumeTests`)
- Quality preferences, codec readout, shuffle/repeat, sleep timer, multi-queue, undo/bulk queue removal (`Wave1FeatureTests`)
- 10-band EQ & AutoEq DSP math, M3U/CSV/Backup round-trip parsing, Stats analytics, track/artist blocking & adaptive radio, Lyrics priority/romanization, Player customization, and SoundCloud URL/transcoding/search (`Wave2To5FeatureTests`)
- Lyrics provider matching, LRC parsing, Genius HTML extraction, caching, upgrades, and cancellation (`LyricaTests`; run `sh Tests/run.sh --live` for an additional live provider check)

### Secret Scanning
Verify zero hardcoded credentials or API keys:

```sh
python3 scripts/check_secrets.py
```

Attribution for adapted Lyrica fetching/parsing logic ships in `MusoStarter/Resources/ThirdPartyNotices.txt`.

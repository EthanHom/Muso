# Muso

### *Disclaimer: For Personal Use Only*

Muso is a native iOS SwiftUI music player built for **iOS 26+** (`IPHONEOS_DEPLOYMENT_TARGET = 26.2`, Xcode 26.2) that combines YouTube Music discovery and streaming with local audio files, offline downloads, real-time DSP sound effects, synced multi-provider lyrics, on-device listening analytics, ShazamKit song recognition, and peer-to-peer Listen Together rooms — all using **native Apple frameworks** with zero custom backend servers.

Open `MusoStarter.xcodeproj` in Xcode and run the **MusoStarter** scheme.

---

## Feature Overview

### 1. Appearance, Liquid Glass & Adaptive Layouts
- **System / Light / Dark Theme Switching** (`AppearanceStore`): Applies `UIWindow.overrideUserInterfaceStyle` across all connected `UIWindowScene` windows so switching `Dark → Light → System` resets cleanly immediately without stale sheets.
- **iOS 26 Liquid Glass Controls** (`LiquidGlassSupport`): Native `.glassEffect(_:in:)` and `GlassEffectContainer` styling across transport buttons, action pills, search bars, and undo toasts, automatically respecting `accessibilityReduceTransparency` and offering a toggle in Settings.
- **Pure Black (AMOLED) Dark Theme** (`HomePalette`): Optional true `#000000` dark background across Home, Search, Now Playing, and Lyrics.
- **Dynamic Artwork Player Background** (`DynamicArtworkBackground`): Blurred, tinted backdrop derived from the active song's remote or offline cover art.
- **Landscape & iPad Split-View Player** (`NowPlayingView`): Automatically renders the artwork/controls deck on the left and the interactive Up Next queue side-by-side on the right when `width > height && width >= 640`.
- **Customizable Player Controls & Haptics** (`PlayerCustomizationStore`, `MusoHaptics`): Reorder or toggle buttons in the Now Playing action bar and choose haptic intensity (`Off`, `Light`, `Medium`, `Strong`).

### 2. Streaming Quality, Playback & Queue Management
- **Quality & Bitrate Preferences** (`AudioPreferencesStore`, `InnerTubeAudioResolver`):
  - Separate **Streaming quality** and **Download quality** selectors (`Low ~48–64 kbps`, `Standard ~128 kbps`, `High up to 256 kbps`).
  - Direct cipher-free audio resolution using YouTube's `VISIONOS` InnerTube client chain + `sw.js_data` `visitorData` (with automatic `YouTubeKit` fallback).
  - Live **Audio Codec / Bitrate / Sample Rate** readout in Now Playing (e.g. `Offline · M4A · AAC · 128 kbps · 44.1 kHz`), enriched via `AVAssetTrack` format inspection.
- **Shuffle & Repeat Modes** (`PlaybackQueueStore`): Full Shuffle (preserving original order when un-shuffling) and Repeat (`Off`, `Repeat All`, `Repeat One`).
- **Track Crossfade** (`AVPlayerService`): Configurable `Off` / `2s`–`12s` smooth fade-out/fade-in between songs, automatically skipped between consecutive tracks from the same album (`albumID`).
- **Sleep Timer** (`SleepTimerController`): Stop after preset or custom minutes, at a specific clock time, at the end of the current song, or at the end of the queue, with `+5 min` / `+15 min` extensions and optional smooth fade-out.
- **Multi-Queue Management** (`MultiQueueSheet`, `PlaybackQueueStore`): Create, rename, switch between, and delete multiple saved queues; save the active queue as a Library playlist; swipe-to-remove with an **Undo** banner; drag-to-reorder; and multi-select bulk removal.
- **Playback Speed, Pitch & Audio Focus** (`PlaybackSpeedSheet`, `AudioSessionManager`): `0.5x`–`2.0x` playback speed with optional **Varispeed** (coupled pitch + tempo) and **Mix with other audio** (`AVAudioSession.CategoryOptions.mixWithOthers`).
- **Playback Session & Long-Track Resume** (`PlaybackResumePolicy`, `TrackResumeStore`): Restores the active queue and exact timestamp on relaunch without auto-playing, and remembers per-track resume points for tracks `>= 10 minutes`.
- **Stream Resilience** (`AVPlayerService`): Automatically detects mid-song stream failures/expiring URLs and re-resolves up to 2 times from the current timestamp, plus optional authenticated fallback for age-restricted tracks.

### 3. Sound & Real-Time DSP Effects (`AVFoundation` + `MediaToolbox` + `CoreMotion`)
- **10-Band Graphic Equalizer** (`AudioEffectsStore`, `AudioEffectsProcessor`, `SoundEffectsView`): Real-time lock-free `MTAudioProcessingTap` with 10 ISO peaking biquad filters (`32 Hz` – `16 kHz`, `-12 dB` to `+12 dB`).
- **Presets & AutoEq Headphone Profiles**: 7 general presets (`Flat`, `Bass Boost`, `Vocal Clarity`, `Acoustic`, `Electronic`, `Rock`, `Late Night`) plus 6 built-in Harman-target **AutoEq** compensation profiles (`AirPods Pro 2`, `AirPods Max`, `Sony WH-1000XM5`, `Sennheiser HD 600`, `Bose QC Ultra`, `Beats Studio Pro`).
- **Volume Normalization & Soft-Limited Boost**: Uses YouTube `loudnessDb` metadata to gently trim hot tracks toward a consistent level, plus `0` to `+9 dB` soft-clipped (`tanhf`) volume boost.
- **Spatial Virtual Soundstage & Head Tracking**: Adjustable virtual stage width (`15°`–`90°`) with subtle crossfeed and optional `CMHeadphoneMotionManager` yaw head tracking on compatible AirPods / Beats.

### 4. Library, Offline Downloads, Local Files, Sync & Analytics
- **Offline Song Downloads** (`DownloadManager`, `DownloadsView`):
  - Background `URLSession` downloads with progress indicators, local artwork caching, and local-first offline playback.
  - **Bulk downloads** ("Download All" on playlists, albums, and artist pages), **Auto-download liked songs**, and **Wi-Fi-only downloads** (`NWPathMonitor` + `allowsExpensiveNetworkAccess = false`).
  - All audio/artwork files are stored in `Application Support/Muso/Downloads/` with `isExcludedFromBackup = true`.
- **Local Device Audio Files** (`LocalAudioLibraryStore`, `LocalFilesView`): Import user-owned `MP3`, `FLAC`, `M4A`, `WAV`, `AAC`, and `AIFF` files via the native iOS Files picker, automatically extract embedded metadata/artwork via `AVURLAsset`, and queue/play them alongside YouTube Music tracks.
- **Playlist Power Tools** (`LibraryStore`, `LibraryView`):
  - Custom playlist covers via native `PhotosUI` (`PhotosPicker`).
  - Drag-to-reorder playlists and tracks (`EditButton`).
  - One-tap **Remove Duplicates** inside any playlist using normalized track identity matching.
- **Playlist Import / Export & Full Backup** (`PlaylistTransferService`, `LibraryTransferView`):
  - Import and export **M3U / M3U8** playlists.
  - Import and export **CSV** playlists (compatible with Spotify Exportify, Apple Music, and generic CSVs) with automatic YouTube search matching for entries without a video ID.
  - Full portable JSON **Backup & Restore** covering playlists, play history logs, blocked tracks/artists, and custom lyrics.
- **Two-Way YouTube Music Sync** (`GoogleAuthStore`, `YouTubeSyncService`):
  - Uses the official YouTube Data API v3 over HTTPS (`https://www.googleapis.com/auth/youtube` scope).
  - Like/Unlike songs directly from Now Playing (`videos/rate`), import your YouTube playlists into Muso, and upload local Muso playlists to your YouTube account.
  - Existing users signed in with `youtube.readonly` remain signed in and can upgrade to write sync on demand from Account Settings.
- **Detailed Play History, On-Device Stats & Muso Recap** (`ListeningHistoryStore`, `StatsAndRecapView`):
  - Timestamped play log (up to 2,000 events persisted on-device).
  - Timeframe filters (`7D`, `30D`, `Year`, `All Time`), listening minutes, 24-hour listening activity bar chart, peak hour, Top Songs, Top Artists, and swipeable **Muso Recap** story cards with one-tap "Save Recap as Playlist".
- **Scrobbling to ListenBrainz & Last.fm** (`ScrobbleService`, `ScrobblingSettingsView`):
  - Native HTTPS scrobbling with all user tokens/API keys stored exclusively in the **iOS Keychain** (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`) — zero hardcoded keys.

### 5. Discovery, Blocking & Artist Pages
- **On-Device Recommendation Engine** (`ContentFilterAndRecsStore`, `HomeView`):
  - Learns locally from song completions, early skips (`< 30s`), and likes.
  - **Mood / Context Chips** (`All`, `Discover`, `Favorites`, `Focus`, `Chill`, `Energy`), **Familiarity Dial** (`Deep Discovery` ↔ `Comfort Favorites`), and a **"Discover something new"** shelf.
- **Track & Artist Blocking** (`ContentFilterAndRecsStore`, `BlockedContentSettingsView`):
  - "Don't play this song" and "Block artist" actions from Home, Search, Artist pages, and track menus permanently exclude blocked tracks/artists from Home shelves and live radio, with an unblock manager in Settings.
- **Adaptive Live Radio** (`AVPlayerService`, `PlaybackQueueStore`): Re-ranks upcoming autoplay radio tracks in real time as you skip or like songs.
- **Artist & Album Pages** (`ArtistDetailView`, `MusicCollectionView`, `MusicCollectionParser`): Full artist profiles parsed from YouTube Music InnerTube `browse` with bio, subscriber count, Top Songs, Albums & Releases discography, Related Artists ("Fans Also Like"), artist radio, and block toggle.

### 6. Multi-Provider Synced Lyrics & Romanization
- **5 Native HTTPS Providers** (`NativeLyricsProviders`, `NativeLyricsService`):
  - **Lrcmux** (word-level & line-level synced)
  - **LRCLIB** (synced LRC & plain)
  - **YouTube Captions** (InnerTube `captionTracks` `json3` timed captions)
  - **KuGou** (synced LRC)
  - **Genius** (static HTML extraction fallback)
- **Custom Provider Priority & Toggles** (`LyricsPreferencesStore`, `LyricsSettingsView`): Enable/disable any provider and drag-reorder priority.
- **Romanization / Transliteration** (`LyricsRomanizer`): Automatically renders Latin transliteration underneath Japanese, Korean, Chinese, Cyrillic, Greek, Arabic, Devanagari, and Thai lyrics using native on-device `CFStringTransform` (toggleable in Lyrics or Settings).
- **Manual Search & Custom Lyrics Editor** (`LyricsView`): Override artist/song search queries or write/edit and save custom plain or LRC-timed lyrics per track (custom lyrics always take highest priority).
- **Offline Disk Cache** (`LyricsDiskCache`): Caches up to 200 tracks in `Application Support/Muso/Lyrics-v1.json`.

### 7. Native Apple System & Social Extras
- **Song Recognition (`ShazamKit`)** (`SongRecognitionService`, `SongRecognitionView`): Tap the Shazam icon in Search to identify music playing nearby using `SHSession` + `AVAudioEngine`, play matches directly in Muso, add them to playlists, and browse your local "What You've Heard" history.
- **Listen Together (`MultipeerConnectivity`)** (`ListenTogetherService`, `ListenTogetherView`): Create or join encrypted peer-to-peer listening rooms over local Wi-Fi/Bluetooth via a 4-character room code or QR code (`muso://listen/<CODE>`), automatically synchronizing track selection, play/pause, and seek position across devices.
- **Native AirPlay Output Picker** (`AirPlayRoutePickerButton`): Embedded `AVKit.AVRoutePickerView` in the Now Playing action bar alongside Control Center / Lock Screen controls.
- **WidgetKit Shared Snapshot Prep** (`WidgetSnapshotStore`): Automatically writes `NowPlayingSnapshot.json` to `Application Support/Muso/` (and App Group `group.niwong.MusoStarter` when configured in Xcode) so a WidgetKit extension target can render live playback state immediately.

> **Notes on Optional Apple Extension Targets & Third-Party Cast Protocols:**
> - **Home Screen Widgets (WidgetKit)** and **CarPlay (`CarPlay` Audio entitlement)** require adding separate Xcode extension targets / Apple Developer entitlements (`com.apple.developer.playable-content`) in Xcode; `WidgetSnapshotStore` is already wired in the main app to feed a WidgetKit extension once added.
> - **AirPlay** is supported natively via `AVRoutePickerView` and `AVAudioSession`. Chromecast / DLNA / FCast require third-party SDKs or custom local cast protocols and are not bundled so Muso remains 100% native Apple frameworks + its 3 existing Swift packages.

---

## Architecture & On-Device Storage

### Swift Packages & Native Frameworks
- **Swift Packages (unchanged):**
  - [YouTubeSDK](https://github.com/atpugvaraa/YouTubeSDK) (`fa9bd98bafe98cd8d0918d22382001d10cdbe375`) — YouTube Music search, suggestions, charts, collections, artists, and radio.
  - [GoogleSignIn-iOS](https://github.com/google/GoogleSignIn-iOS) (`9.2.0`) — optional OAuth sign-in & token refresh.
  - [YouTubeKit](https://github.com/alexeichhorn/YouTubeKit) (`e5b7d0396ce12bf3444f0d209e8436c83373b7af`) — playback metadata & fallback stream resolver.
- **Native Apple Frameworks:** `SwiftUI`, `UIKit`, `AVFoundation`, `AVKit`, `MediaPlayer`, `MediaToolbox`, `CoreMedia`, `CoreAudioTypes`, `CoreMotion`, `Network`, `PhotosUI`, `UniformTypeIdentifiers`, `ShazamKit`, `MultipeerConnectivity`, `CoreImage`, `CryptoKit`, `Security` (Keychain), `AppIntents`.

### On-Device Storage Locations
| Data | Location | Backup Policy |
| --- | --- | --- |
| Offline downloaded audio & artwork | `Application Support/Muso/Downloads/` | Excluded from iCloud backup |
| Imported local audio files & artwork | `Application Support/Muso/LocalAudio/` | Excluded from iCloud backup |
| Custom playlist covers | `Application Support/Muso/PlaylistCovers/` | Excluded from iCloud backup |
| Timestamped listening play log | `Application Support/Muso/PlayLog-<account>.json` | Excluded from iCloud backup |
| Cached online lyrics (up to 200) | `Application Support/Muso/Lyrics-v1.json` | Local cache |
| User-edited custom lyrics | `Application Support/Muso/CustomLyrics-v1.json` | Excluded from iCloud backup |
| WidgetKit Now Playing snapshot | `Application Support/Muso/NowPlayingSnapshot.json` (and App Group if enabled) | Ephemeral |
| ListenBrainz & Last.fm tokens/keys | iOS Keychain (`niwong.MusoStarter.credentials`) | Device-only Keychain |
| Queues, resume points, EQ, preferences, playlists, blocked items | `UserDefaults` (`muso.*` keys, account-scoped where applicable) | Standard app prefs |

---

## Setup & Xcode Configuration

1. **Clone and open** `MusoStarter.xcodeproj` in Xcode 26.2+.
2. **Optional Google Sign-In & Two-Way YouTube Sync:** See [GOOGLE_SETUP.md](GOOGLE_SETUP.md) for configuring `Config/Google.local.xcconfig` and enabling the `https://www.googleapis.com/auth/youtube` scope in Google Cloud Console.
3. **Permissions already configured in `MusoStarter/Info.plist`:**
   - `UIBackgroundModes` (`audio`) — background audio playback
   - `NSMicrophoneUsageDescription` — ShazamKit song recognition
   - `NSMotionUsageDescription` — Spatial Audio headphone head tracking
   - `NSLocalNetworkUsageDescription` & `NSBonjourServices` (`_muso-listen._tcp`) — Listen Together peer-to-peer rooms
4. **ShazamKit Capability (for device testing):** Enable the **ShazamKit** capability under your Apple Developer App ID / Xcode Signing & Capabilities if running Song Recognition on a physical device.

---

## Verification & Testing

### Offline Unit Tests (macOS Terminal)
Run from the repository root:

```sh
sh Tests/run.sh
```

This compiles and executes two pure-Foundation test suites covering:
- YouTube URL/ID validation, search ranking, suggestions, and metadata entity decoding (`YouTubeLinkTests`, `YouTubeSearchTests`, `PersonalizationTests`)
- Offline download path sanitization, HTTPS enforcement, queue session persistence, and long-track resume policy (`DownloadAndResumeTests`)
- Quality preferences, shuffle/repeat, sleep timer, multi-queue, undo/bulk queue removal, and codec readout (`Wave1FeatureTests`)
- 10-band EQ & AutoEq DSP gain math, M3U/CSV/Backup round-trip parsing, Stats analytics, track/artist blocking & adaptive radio ranking, Lyrics priority/romanization, and Player customization (`Wave2To5FeatureTests`)
- Lyrics provider matching, LRC parsing, Genius HTML extraction, caching, upgrades, and cancellation (`LyricaTests`; pass `--live` for a live provider check: `sh Tests/run.sh --live`)

### Secret Scanning
Before committing or pushing, verify no credentials or API keys were introduced:

```sh
python3 scripts/check_secrets.py
```

### Physical Device Checklist
1. **Appearance & Liquid Glass:** Switch `System ↔ Light ↔ Dark`, enable Pure Black dark mode and Dynamic artwork background, rotate to landscape / iPad split-view.
2. **Playback & Sound:** Play a song, verify codec/bitrate readout, adjust 10-band EQ / AutoEq profile / Loudness / Spatial Audio, test Crossfade, Speed/Varispeed, Sleep Timer, Shuffle/Repeat, and Multi-Queue switching.
3. **Offline & Local:** Download individual songs and "Download All" on a playlist, toggle Airplane Mode, verify offline playback + relaunch resume; import an MP3/FLAC/M4A file in Local Files.
4. **Library & Sync:** Test custom playlist covers, drag-reordering, Remove Duplicates, M3U/CSV import & export, full JSON backup/restore, Google Sign-In two-way Like & Playlist sync, Stats & Muso Recap, and ListenBrainz/Last.fm scrobbling.
5. **Discovery & Lyrics:** Use Home mood chips & Familiarity dial, block/unblock a song or artist, browse an Artist page, inspect synced + romanized lyrics, test Manual Search and Custom Lyrics editor.
6. **Extras:** Test ShazamKit Song Recognition in Search, AirPlay output picker, and a two-device Listen Together room.

Attribution for adapted Lyrica fetching/parsing logic ships in `MusoStarter/Resources/ThirdPartyNotices.txt`.

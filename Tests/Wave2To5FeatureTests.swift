import Foundation

@MainActor
func testWave2To5Features() async {
    let suiteName = "muso.tests.wave2to5.\(UUID().uuidString)"
    let defaults = UserDefaults(suiteName: suiteName)!
    defer { defaults.removePersistentDomain(forName: suiteName) }

    // 1. AudioEffectsStore & AudioDSPParameters (Wave 2)
    let effects = AudioEffectsStore(defaults: defaults)
    precondition(!effects.eqEnabled && effects.bandGainsDB.count == 10)
    if let airpods = EqualizerPreset.allPresets.first(where: { $0.id == "autoeq_airpods_pro_2" }) {
        effects.applyPreset(airpods)
        precondition(effects.eqEnabled && effects.selectedPresetID == airpods.id)
        precondition(effects.bandGainsDB == airpods.gains)
    }
    effects.loudnessNormalizationEnabled = true
    effects.volumeBoostDB = 15 // clamps to 9 dB
    precondition(effects.volumeBoostDB == 9)
    let hotTrackParams = effects.makeParameters(trackLoudnessDB: 6.0)
    // -6 dB loudness trim + 9 dB boost = +3 dB (~1.4125x linear)
    precondition(hotTrackParams.isProcessingActive)
    precondition(abs(hotTrackParams.linearGainMultiplier - pow(10.0, 3.0 / 20.0)) < 0.01)

    let restoredEffects = AudioEffectsStore(defaults: defaults)
    precondition(restoredEffects.eqEnabled && restoredEffects.volumeBoostDB == 9)

    // 2. PlaylistTransferService: M3U, CSV & Full Backup (Wave 3)
    let trackA = MusicVideo(id: "dQw4w9WgXcQ", title: "Never Gonna Give You Up", channelTitle: "Rick Astley", thumbnailURL: nil)
    let trackB = MusicVideo(id: "9bZkp7q19f0", title: "Gangnam Style, Live", channelTitle: "PSY", thumbnailURL: nil)

    let m3u = PlaylistTransferService.exportM3U(playlistName: "Road Trip", tracks: [trackA, trackB])
    let parsedM3U = PlaylistTransferService.parseM3U(m3u)
    precondition(parsedM3U.playlistName == "Road Trip")
    precondition(parsedM3U.seeds.count == 2)
    precondition(parsedM3U.seeds[0].videoID == trackA.id)
    precondition(parsedM3U.seeds[1].videoID == trackB.id)

    let csv = """
    Track Name,Artist Name(s),Album Name
    "Hello, World","Adele","25"
    Blinding Lights,The Weeknd,After Hours
    """
    let parsedCSV = PlaylistTransferService.parseCSV(csv)
    precondition(parsedCSV.count == 2)
    precondition(parsedCSV[0].title == "Hello, World" && parsedCSV[0].artist == "Adele")
    precondition(parsedCSV[1].searchQuery == "Blinding Lights The Weeknd")

    let backup = MusoLibraryBackup(
        playlists: [BackupPlaylist(name: "Favorites", tracks: [trackA])],
        playEvents: [PlayEvent(video: trackA, playedAt: Date(), durationSeconds: 213)],
        blockedTrackIDs: ["blocked1234"],
        blockedArtists: ["Spam Artist"],
        customLyrics: [trackA.id: "[00:01.00] Custom test line"]
    )
    let encodedBackup = try! PlaylistTransferService.encodeBackup(backup)
    let decodedBackup = try! PlaylistTransferService.decodeBackup(from: encodedBackup)
    precondition(decodedBackup.playlists.count == 1 && decodedBackup.playlists[0].name == "Favorites")
    precondition(decodedBackup.customLyrics[trackA.id] == "[00:01.00] Custom test line")

    // 3. ListeningStatsSummary (Wave 3)
    let now = Date()
    let oldDate = Calendar.current.date(byAdding: .day, value: -60, to: now)!
    let events = [
        PlayEvent(video: trackA, playedAt: now, durationSeconds: 240),
        PlayEvent(video: trackA, playedAt: now, durationSeconds: 240),
        PlayEvent(video: trackB, playedAt: oldDate, durationSeconds: 180)
    ]
    let stats30 = ListeningStatsSummary.compute(from: events, range: .thirtyDays, now: now)
    precondition(stats30.totalPlays == 2 && stats30.totalMinutes == 8 && stats30.topSongs.first?.video.id == trackA.id)
    let statsAll = ListeningStatsSummary.compute(from: events, range: .allTime, now: now)
    precondition(statsAll.totalPlays == 3 && statsAll.uniqueArtists == 2)

    // 4. ContentFilterAndRecsStore (Wave 4)
    let recs = ContentFilterAndRecsStore(defaults: defaults)
    recs.blockArtist("PSY - Topic")
    precondition(recs.isBlocked(trackB) && !recs.isBlocked(trackA))
    recs.unblockArtist("PSY")
    precondition(!recs.isBlocked(trackB))

    recs.recordCompletion(trackB)
    recs.recordLike(trackB, liked: true)
    recs.recordSkip(trackA)
    let rankedRadio = recs.rankRadioTracks([trackA, trackB])
    precondition(rankedRadio.first?.id == trackB.id)

    let discover = recs.discoverShelf(from: [trackA, trackB], recentIDs: [trackA.id], likedIDs: [])
    precondition(discover.first?.id == trackB.id)

    // 5. LyricsPreferencesStore & LyricsRomanizer (Wave 4)
    let tempCustomURL = FileManager.default.temporaryDirectory.appendingPathComponent("custom-lyrics-\(UUID().uuidString).json")
    defer { try? FileManager.default.removeItem(at: tempCustomURL) }
    let lyricsPrefs = LyricsPreferencesStore(defaults: defaults, customLyricsURL: tempCustomURL)
    lyricsPrefs.saveCustomLyrics("[00:05.00] Test custom line", for: trackA.id)
    precondition(lyricsPrefs.customLyrics(for: trackA.id) == "[00:05.00] Test custom line")
    lyricsPrefs.setEnabled(false, for: .genius)
    precondition(!lyricsPrefs.enabledOrderedProviders.contains(.genius))
    lyricsPrefs.moveProviders(fromOffsets: IndexSet(integer: 1), toOffset: 0)
    precondition(lyricsPrefs.providerOrder.first == .lrclib)

    let jpRom = LyricsRomanizer.romanize("こんにちは世界")
    precondition(jpRom != nil && !(jpRom ?? "").isEmpty)
    precondition(LyricsRomanizer.romanize("Plain English line") == nil)

    // 6. PlayerCustomizationStore (Wave 5)
    let custom = PlayerCustomizationStore(defaults: defaults)
    custom.hapticIntensity = .strong
    custom.setVisible(false, for: .airPlay)
    precondition(!custom.visibleOrderedActions.contains(.airPlay))
    custom.moveActions(fromOffsets: IndexSet(integer: 2), toOffset: 0)
    precondition(custom.actionOrder.first == .download)
    custom.resetDefaults()
    precondition(custom.hapticIntensity == .medium && custom.visibleOrderedActions.count == PlayerActionItem.allCases.count)

    // 7. SoundCloudInput, SoundCloudParser & Multi-Source Search (Wave 6)
    precondition(SoundCloudInput.isSoundCloudID("sc_123456789"))
    precondition(!SoundCloudInput.isSoundCloudID("dQw4w9WgXcQ"))
    precondition(SoundCloudInput.numericTrackID(from: "sc_98765") == "98765")
    precondition(DownloadPathSanitizer.sanitizedTrackID("sc_98765") == "sc_98765")

    precondition(SoundCloudInput.trackURL(from: "https://soundcloud.com/artist/track-name") != nil)
    precondition(SoundCloudInput.trackURL(from: "on.soundcloud.com/AbCdE") != nil)
    precondition(SoundCloudInput.trackURL(from: "https://soundcloud.com.evil.com/artist/track") == nil)
    precondition(SoundCloudInput.trackURL(from: "http://soundcloud.com/artist/track") == nil)
    precondition(SoundCloudInput.upgradeArtworkURL("https://i1.sndcdn.com/artworks-123-large.jpg")?.absoluteString == "https://i1.sndcdn.com/artworks-123-t500x500.jpg")

    let scMP3 = SoundCloudTranscoding(url: URL(string: "https://api-v2.soundcloud.com/media/1/stream/progressive")!, protocolName: "progressive", mimeType: "audio/mpeg", quality: "sq", isSnipped: false)
    let scHQ = SoundCloudTranscoding(url: URL(string: "https://api-v2.soundcloud.com/media/2/stream/progressive")!, protocolName: "progressive", mimeType: "audio/mp4; codecs=\"mp4a.40.2\"", quality: "hq", isSnipped: false)
    let scHLS = SoundCloudTranscoding(url: URL(string: "https://api-v2.soundcloud.com/media/3/stream/hls")!, protocolName: "hls", mimeType: "audio/mpeg", quality: "sq", isSnipped: false)
    let scSnip = SoundCloudTranscoding(url: URL(string: "https://api-v2.soundcloud.com/media/4/stream/progressive")!, protocolName: "progressive", mimeType: "audio/mpeg", quality: "hq", isSnipped: true)

    let chosenHigh = SoundCloudParser.selectTranscoding(from: [scMP3, scHQ, scHLS, scSnip], quality: .high, requireProgressive: true)
    precondition(chosenHigh == scHQ)
    let chosenLow = SoundCloudParser.selectTranscoding(from: [scMP3, scHQ, scHLS], quality: .low, requireProgressive: true)
    precondition(chosenLow == scMP3)
    let hlsOnlyDownload = SoundCloudParser.selectTranscoding(from: [scHLS], quality: .high, requireProgressive: true)
    precondition(hlsOnlyDownload == nil)
    let hlsOnlyStream = SoundCloudParser.selectTranscoding(from: [scHLS], quality: .high, requireProgressive: false)
    precondition(hlsOnlyStream == scHLS)
    precondition(SoundCloudParser.extractClientID(fromScriptText: #"var cfg={client_id:"AbCdEfGhIjKlMnOpQrStUvWxYz123456"};"#) == "AbCdEfGhIjKlMnOpQrStUvWxYz123456")
    precondition(SoundCloudParser.extractClientID(fromScriptText: #"{"client_id":"TestClientId1234567890AbCdEfGhIj"}"#) == "TestClientId1234567890AbCdEfGhIj")
    precondition(SoundCloudParser.extractClientID(fromScriptText: #"client_id:"abcdefghijklmnopqrstuvwxyz12""#) == "abcdefghijklmnopqrstuvwxyz12")
    precondition(SoundCloudParser.extractClientID(fromScriptText: #"client_id:"alllowercaseplaceholderwordonly""#) == nil)
    let htmlScripts = SoundCloudParser.extractScriptURLs(fromHTML: #"<script src="https://a-v2.sndcdn.com/assets/0-abc123.js"></script><script src="https://a-v2.sndcdn.com/assets/1-def456.js"></script><script src="https://a-v2.sndcdn.com/assets/0-abc123.js"></script>"#)
    precondition(htmlScripts.count == 2 && htmlScripts.last?.absoluteString == "https://a-v2.sndcdn.com/assets/1-def456.js")

    let scTrack = MusicVideo(id: "sc_424242", title: "Midnight Mix", channelTitle: "DJ Test", thumbnailURL: nil)
    let scModel = SearchViewModel(
        service: StubYouTubeService(),
        searchService: nil,
        soundCloudSearch: { _ in [scTrack] }
    )
    scModel.source = .soundCloud
    scModel.query = "midnight"
    await scModel.search()
    precondition(scModel.results.count == 1 && scModel.results.first?.id == "sc_424242")

    print("Passed: Wave 2–6 EQ/DSP, M3U/CSV/Backup, Stats, Blocking/Recs, Lyrics Romanization/Priority, Player Customization, and SoundCloud checks.")
}

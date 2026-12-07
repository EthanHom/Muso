import Foundation

@MainActor func testWave1Features() async {
    let suite = "MusoWave1Tests." + UUID().uuidString
    let defaults = UserDefaults(suiteName: suite)!
    defer { defaults.removePersistentDomain(forName: suite) }

    // 1. AudioPreferencesStore persistence & clamping
    let prefs = AudioPreferencesStore(defaults: defaults)
    prefs.streamingQuality = .low
    prefs.downloadQuality = .standard
    prefs.wifiOnlyDownloads = true
    prefs.crossfadeDuration = .s6
    prefs.mixWithOtherAudio = true
    prefs.authenticatedPlaybackFallback = false
    prefs.playbackRate = 3.5
    precondition(prefs.playbackRate == 2.0)
    prefs.playbackRate = 1.25
    prefs.varispeedEnabled = true

    let restoredPrefs = AudioPreferencesStore(defaults: defaults)
    precondition(restoredPrefs.streamingQuality == .low)
    precondition(restoredPrefs.downloadQuality == .standard)
    precondition(restoredPrefs.wifiOnlyDownloads == true)
    precondition(restoredPrefs.crossfadeDuration == .s6)
    precondition(restoredPrefs.mixWithOtherAudio == true)
    precondition(restoredPrefs.authenticatedPlaybackFallback == false)
    precondition(abs(restoredPrefs.playbackRate - 1.25) < 0.001)
    precondition(restoredPrefs.varispeedEnabled == true)

    // 2. Quality-aware InnerTube audio parsing + codec/sample-rate metadata
    let multiBitrateJSON = """
    {
      "playabilityStatus": { "status": "OK" },
      "streamingData": {
        "adaptiveFormats": [
          { "itag": 139, "url": "https://cdn.example/low48.m4a", "mimeType": "audio/mp4; codecs=\\"mp4a.40.5\\"", "averageBitrate": 48000, "audioSampleRate": "22050", "audioChannels": 2 },
          { "itag": 140, "url": "https://cdn.example/std128.m4a", "mimeType": "audio/mp4; codecs=\\"mp4a.40.2\\"", "averageBitrate": 128000, "audioSampleRate": "44100", "audioChannels": 2 },
          { "itag": 141, "url": "https://cdn.example/hi256.m4a", "mimeType": "audio/mp4; codecs=\\"mp4a.40.2\\"", "averageBitrate": 256000, "audioSampleRate": "48000", "audioChannels": 2 }
        ]
      }
    }
    """
    let multiData = Data(multiBitrateJSON.utf8)
    let low = InnerTubeAudioParser.parseDownloadableSource(from: multiData, userAgent: "UA", quality: .low)
    let std = InnerTubeAudioParser.parseDownloadableSource(from: multiData, userAgent: "UA", quality: .standard)
    let high = InnerTubeAudioParser.parseDownloadableSource(from: multiData, userAgent: "UA", quality: .high)
    precondition(low?.url.absoluteString == "https://cdn.example/low48.m4a" && low?.audioInfo?.codec == "HE-AAC")
    precondition(std?.url.absoluteString == "https://cdn.example/std128.m4a" && std?.audioInfo?.bitrateKbps == 128 && std?.audioInfo?.sampleRateHz == 44100)
    precondition(high?.url.absoluteString == "https://cdn.example/hi256.m4a" && high?.audioInfo?.bitrateKbps == 256 && high?.audioInfo?.sampleRateHz == 48000)
    precondition(std?.audioInfo?.formattedSummary == "M4A · AAC-LC · 128 kbps · 44.1 kHz")
    precondition(high?.audioInfo?.withOffline(true).formattedSummary == "Offline · M4A · AAC-LC · 256 kbps · 48 kHz")

    // 3. Shuffle, Repeat, Album grouping, Undo remove, Bulk remove, Multi-queue
    let v1 = MusicVideo(id: "aaaaaaaaaaa", title: "One", channelTitle: "Artist", thumbnailURL: nil)
    let v2 = MusicVideo(id: "bbbbbbbbbbb", title: "Two", channelTitle: "Artist", thumbnailURL: nil)
    let v3 = MusicVideo(id: "ccccccccccc", title: "Three", channelTitle: "Artist", thumbnailURL: nil)
    let v4 = MusicVideo(id: "ddddddddddd", title: "Four", channelTitle: "Artist", thumbnailURL: nil)

    let queue = PlaybackQueueStore(defaults: defaults)
    queue.replaceCollection([v1, v2, v3, v4], startingAt: 0, albumID: "MPRE_ALBUM_1")
    precondition(queue.nextEntryIsSameAlbum == true)
    let originalIDs = queue.entries.map(\.id)

    // Toggle shuffle on & off preserves current track and restores exact original order
    queue.toggleShuffle()
    precondition(queue.isShuffled == true && queue.current?.video == v1 && queue.entries.count == 4)
    queue.toggleShuffle()
    precondition(queue.isShuffled == false && queue.entries.map(\.id) == originalIDs)

    // Repeat All wraps from end to index 0
    queue.repeatMode = .all
    precondition(queue.advance(respectingRepeat: true)) // index 1
    precondition(queue.advance(respectingRepeat: true)) // index 2
    precondition(queue.advance(respectingRepeat: true)) // index 3
    precondition(queue.advance(respectingRepeat: true)) // wraps to 0
    precondition(queue.index == 0 && queue.current?.video == v1)

    // Swipe-to-remove + Undo restores at exact position
    let removedID = queue.entries[2].id
    queue.remove(removedID)
    precondition(queue.entries.count == 3 && queue.lastRemoved?.entry.id == removedID)
    precondition(queue.undoLastRemove() == true)
    precondition(queue.entries.count == 4 && queue.entries[2].id == removedID && queue.lastRemoved == nil)

    // Bulk remove skips current playing entry
    let currentPlayingID = queue.current!.id
    queue.remove(ids: [currentPlayingID, queue.entries[1].id, queue.entries[3].id])
    precondition(queue.entries.count == 2 && queue.current?.id == currentPlayingID)

    // Multi-queue create, switch, preserve position, and restore
    queue.updatePlaybackPosition(55.0, duration: 200.0, forTrackID: v1.id)
    let mainQueueID = queue.activeQueueID
    let workout = queue.createQueue(named: "Workout")
    precondition(queue.activeQueueID == workout.id && queue.entries.isEmpty && queue.savedQueues.count == 2)
    queue.replace([QueueEntry(video: v4)], startAt: 0)
    precondition(queue.switchQueue(to: mainQueueID) == true)
    precondition(queue.current?.video == v1 && abs(queue.restoredPlaybackPosition().elapsed - 55.0) < 0.01)

    let reloadedQueues = PlaybackQueueStore(defaults: defaults)
    precondition(reloadedQueues.savedQueues.count == 2 && reloadedQueues.activeQueueID == mainQueueID)

    // 4. SleepTimerController countdown, fade-out volume curve, and end-of-track/queue
    let timer = SleepTimerController()
    let t0 = Date(timeIntervalSince1970: 1_000_000)
    var fired = false
    var lastScale: Float = 1.0
    timer.onTimerFired = { fired = true }
    timer.onVolumeScaleChange = { lastScale = $0 }
    timer.start(minutes: 1, now: t0)
    timer.tick(now: t0.addingTimeInterval(55)) // 5s remaining -> 0.5 volume
    precondition(abs(lastScale - 0.5) < 0.01 && !fired)
    timer.tick(now: t0.addingTimeInterval(61)) // expired
    precondition(fired && !timer.isActive)

    timer.startEndOfTrack()
    precondition(timer.shouldStopOnTrackEnd(hasMoreTracksInQueue: true) == true && !timer.isActive)
    timer.startEndOfQueue()
    precondition(timer.shouldStopOnTrackEnd(hasMoreTracksInQueue: true) == false && timer.isActive)
    precondition(timer.shouldStopOnTrackEnd(hasMoreTracksInQueue: false) == true && !timer.isActive)

    print("Passed: Wave 1 audio quality, codec metadata, shuffle/repeat, undo/bulk remove, multi-queue, and sleep timer.")
}

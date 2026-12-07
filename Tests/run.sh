#!/bin/sh
set -eu
cd "$(dirname "$0")/.."
test_dir=$(mktemp -d /private/tmp/muso-link-tests.XXXXXX)
swiftc -module-cache-path "$test_dir/cache" -o "$test_dir/tests" \
  MusoStarter/Core/YouTubeVideoInput.swift \
  MusoStarter/Core/MusicCollection.swift \
  MusoStarter/Core/AudioPreferencesStore.swift \
  MusoStarter/Core/Downloads/DownloadModels.swift \
  MusoStarter/Core/Downloads/InnerTubeAudioResolver.swift \
  MusoStarter/Core/SoundCloud/SoundCloudService.swift \
  MusoStarter/Core/YouTubeModels.swift \
  MusoStarter/Core/YouTubeSearchService.swift \
  MusoStarter/Core/YouTubeMusicProvider.swift \
  MusoStarter/Core/YouTubeDiscoveryService.swift \
  MusoStarter/Core/Catalog/ListeningHistoryStore.swift \
  MusoStarter/Core/Catalog/PlaylistTransferService.swift \
  MusoStarter/Core/Catalog/ContentFilterAndRecsStore.swift \
  MusoStarter/Core/LyricsPreferencesStore.swift \
  MusoStarter/Core/PlayerCustomizationStore.swift \
  MusoStarter/Core/Player/AudioEffectsStore.swift \
  MusoStarter/Core/Player/PlaybackResumePolicy.swift \
  MusoStarter/Core/Player/SleepTimerController.swift \
  MusoStarter/Core/Player/PlaybackQueueStore.swift \
  MusoStarter/Features/Home/HomeViewModel.swift \
  MusoStarter/Core/Player/PlayerModels.swift \
  MusoStarter/Features/Search/SearchViewModel.swift \
  Tests/YouTubeLinkTests.swift Tests/YouTubeSearchTests.swift Tests/PersonalizationTests.swift Tests/DownloadAndResumeTests.swift Tests/Wave1FeatureTests.swift Tests/Wave2To5FeatureTests.swift
"$test_dir/tests"
swiftc -module-cache-path "$test_dir/cache" -o "$test_dir/lyrics-tests" \
  MusoStarter/Core/AudioPreferencesStore.swift \
  MusoStarter/Core/Downloads/DownloadModels.swift \
  MusoStarter/Core/YouTubeModels.swift MusoStarter/Core/Player/PlayerModels.swift \
  MusoStarter/Core/LyricsPreferencesStore.swift \
  MusoStarter/Core/LyricsModels.swift MusoStarter/Core/NativeLyricsProviders.swift MusoStarter/Core/NativeLyricsService.swift MusoStarter/Core/VideoArtistResolver.swift Tests/LyricaTests.swift
"$test_dir/lyrics-tests" "$@"

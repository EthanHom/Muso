import Foundation
import SwiftUI

struct SleepTimerSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var sleepTimer: SleepTimerController
    @State private var clockDate = Date().addingTimeInterval(30 * 60)

    private let presets = [5, 15, 30, 45, 60]

    var body: some View {
        NavigationStack {
            Form {
                if sleepTimer.isActive, let label = sleepTimer.statusLabel {
                    Section("Active timer") {
                        HStack {
                            Label(label, systemImage: "moon.zzz.fill")
                                .font(.headline.monospacedDigit())
                                .foregroundStyle(HomePalette.coral)
                            Spacer()
                        }
                        if case .countdown = sleepTimer.mode {
                            HStack(spacing: 12) {
                                Button("+5 min") { sleepTimer.addMinutes(5) }
                                    .buttonStyle(.bordered)
                                Button("+15 min") { sleepTimer.addMinutes(15) }
                                    .buttonStyle(.bordered)
                            }
                        }
                        Button("Cancel timer", role: .destructive) {
                            sleepTimer.cancel()
                        }
                    }
                }

                Section("Fade-out") {
                    Toggle("Fade out smoothly before stopping", isOn: $sleepTimer.fadeOutEnabled)
                }

                Section("Stop after") {
                    ForEach(presets, id: \.self) { minutes in
                        Button("\(minutes) minutes") {
                            sleepTimer.start(minutes: minutes)
                            dismiss()
                        }
                    }
                    Button("End of current song") {
                        sleepTimer.startEndOfTrack()
                        dismiss()
                    }
                    Button("End of queue") {
                        sleepTimer.startEndOfQueue()
                        dismiss()
                    }
                }

                Section("Stop at clock time") {
                    DatePicker("Time", selection: $clockDate, displayedComponents: .hourAndMinute)
                    Button("Set clock timer") {
                        sleepTimer.start(until: clockDate)
                        dismiss()
                    }
                }
            }
            .navigationTitle("Sleep Timer")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

struct PlaybackSpeedSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var preferences: AudioPreferencesStore
    let activeAudioInfo: AudioStreamMetadata?

    private let presets: [Float] = [0.75, 0.9, 1.0, 1.1, 1.25, 1.5, 2.0]

    var body: some View {
        NavigationStack {
            Form {
                Section("Playback speed") {
                    VStack(alignment: .leading, spacing: 12) {
                        HStack {
                            Text("Speed")
                            Spacer()
                            Text(String(format: "%.2fx", preferences.playbackRate))
                                .font(.headline.monospacedDigit())
                                .foregroundStyle(HomePalette.coral)
                        }
                        Slider(
                            value: Binding(
                                get: { Double(preferences.playbackRate) },
                                set: { preferences.playbackRate = Float(($0 * 20).rounded() / 20) }
                            ),
                            in: 0.5...2.0,
                            step: 0.05
                        )
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(presets, id: \.self) { preset in
                                    Button(String(format: "%.2gx", preset)) {
                                        preferences.playbackRate = preset
                                    }
                                    .buttonStyle(.bordered)
                                    .tint(abs(preferences.playbackRate - preset) < 0.01 ? HomePalette.coral : .secondary)
                                }
                            }
                        }
                    }
                    .padding(.vertical, 4)

                    if abs(preferences.playbackRate - 1.0) > 0.005 {
                        Button("Reset to 1.0x") {
                            preferences.playbackRate = 1.0
                        }
                    }
                }

                Section("Pitch & tempo") {
                    Toggle("Varispeed (pitch follows speed)", isOn: $preferences.varispeedEnabled)
                    Text(preferences.varispeedEnabled
                         ? "Pitch rises and falls with playback speed, like a vinyl record."
                         : "Tempo changes independently while preserving the original musical pitch.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                if let info = activeAudioInfo, !info.formattedSummary.isEmpty {
                    Section("Current stream") {
                        LabeledContent("Format", value: info.formattedSummary)
                        LabeledContent("Streaming quality", value: preferences.streamingQuality.title)
                    }
                }
            }
            .navigationTitle("Speed & Pitch")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}

struct MultiQueueSheet: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var player: AVPlayerService
    @ObservedObject var library: LibraryStore
    @State private var newQueueName = ""
    @State private var playlistName = ""
    @State private var showsSaveAsPlaylist = false
    @State private var notice: String?

    var body: some View {
        NavigationStack {
            List {
                if let notice {
                    Text(notice)
                        .font(.footnote)
                        .foregroundStyle(HomePalette.coral)
                }

                Section("Saved queues") {
                    ForEach(player.queueStore.savedQueues) { queue in
                        let isActive = queue.id == player.queueStore.activeQueueID
                        Button {
                            player.switchQueue(to: queue.id)
                            dismiss()
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: isActive ? "checkmark.circle.fill" : "music.note.list")
                                    .foregroundStyle(isActive ? HomePalette.coral : .secondary)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(queue.name)
                                        .font(.headline)
                                        .foregroundStyle(.primary)
                                    let currentTitle = queue.entries.indices.contains(queue.index)
                                        ? queue.entries[queue.index].video.title
                                        : "Empty"
                                    Text("\(queue.entries.count) songs · \(currentTitle)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                            }
                        }
                        .swipeActions(edge: .trailing) {
                            if player.queueStore.savedQueues.count > 1 {
                                Button("Delete", role: .destructive) {
                                    player.deleteQueue(queue.id)
                                }
                            }
                        }
                    }
                }

                Section("New queue") {
                    HStack {
                        TextField("Queue name (e.g. Workout)", text: $newQueueName)
                        Button("Create") {
                            let created = player.createQueue(named: newQueueName)
                            newQueueName = ""
                            notice = "Switched to \(created.name)."
                        }
                        .disabled(newQueueName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }

                Section("Current queue actions") {
                    Button("Save current queue as playlist", systemImage: "text.badge.plus") {
                        playlistName = player.queueStore.activeQueueName
                        showsSaveAsPlaylist = true
                    }
                    .disabled(player.queueStore.entries.isEmpty)
                }
            }
            .navigationTitle("Queues")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .alert("Save Queue as Playlist", isPresented: $showsSaveAsPlaylist) {
                TextField("Playlist name", text: $playlistName)
                Button("Save") {
                    saveCurrentQueueAsPlaylist()
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Creates a new library playlist with all \(player.queueStore.entries.count) songs in this queue.")
            }
        }
    }

    private func saveCurrentQueueAsPlaylist() {
        let baseName = playlistName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !baseName.isEmpty else { return }
        var candidate = baseName
        var suffix = 2
        var created = library.createPlaylist(candidate)
        while created == nil && suffix < 50 {
            candidate = "\(baseName) \(suffix)"
            created = library.createPlaylist(candidate)
            suffix += 1
        }
        guard let playlist = created else { return }
        library.setTracks(player.queueStore.entries.map(\.video), for: playlist.id)
        notice = "Saved \(player.queueStore.entries.count) songs to \"\(playlist.name)\"."
    }
}

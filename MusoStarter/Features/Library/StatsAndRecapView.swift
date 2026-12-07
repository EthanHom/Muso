import Foundation
import SwiftUI

struct StatsAndRecapView: View {
    @ObservedObject var history: ListeningHistoryStore
    @ObservedObject var player: AVPlayerService
    @ObservedObject var library: LibraryStore
    @ObservedObject var downloads: DownloadManager
    @State private var range: StatsTimeRange = .thirtyDays
    @State private var showsRecap = false
    @State private var savedRecapNotice: String?

    private var stats: ListeningStatsSummary {
        history.summary(for: range)
    }

    var body: some View {
        List {
            Section {
                Picker("Timeframe", selection: $range) {
                    ForEach(StatsTimeRange.allCases) { item in
                        Text(item.rawValue).tag(item)
                    }
                }
                .pickerStyle(.segmented)

                if stats.totalPlays > 0 {
                    Button {
                        showsRecap = true
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: "sparkles")
                                .font(.title2)
                                .foregroundStyle(.white)
                                .frame(width: 44, height: 44)
                                .background(
                                    LinearGradient(colors: [HomePalette.coral, Color.purple], startPoint: .topLeading, endPoint: .bottomTrailing),
                                    in: RoundedRectangle(cornerRadius: 12)
                                )
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Open Muso Recap")
                                    .font(.headline)
                                    .foregroundStyle(.primary)
                                Text("\(range.title) highlights & top tracks")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                    }
                }
            }

            if let savedRecapNotice {
                Text(savedRecapNotice)
                    .font(.footnote)
                    .foregroundStyle(HomePalette.coral)
            }

            if stats.totalPlays == 0 {
                ContentUnavailableView(
                    "No Listening Stats Yet",
                    systemImage: "chart.bar",
                    description: Text("Play songs in Muso to build your on-device stats, top artists, and Recap.")
                )
                .listRowBackground(Color.clear)
            } else {
                Section("Overview · \(range.title)") {
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                        StatCard(title: "Listening Time", value: formatDuration(minutes: stats.totalMinutes), symbol: "clock.fill")
                        StatCard(title: "Total Plays", value: "\(stats.totalPlays)", symbol: "play.circle.fill")
                        StatCard(title: "Unique Songs", value: "\(stats.uniqueSongs)", symbol: "music.note")
                        StatCard(title: "Unique Artists", value: "\(stats.uniqueArtists)", symbol: "person.2.fill")
                    }
                    .padding(.vertical, 4)
                }

                Section("Listening by Hour") {
                    HourlyActivityChart(counts: stats.hourlyCounts)
                        .frame(height: 110)
                        .padding(.vertical, 6)
                    if let peak = stats.peakHour {
                        Text("Peak listening hour: \(formatHour(peak))")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                if !stats.topSongs.isEmpty {
                    Section {
                        ForEach(Array(stats.topSongs.prefix(10).enumerated()), id: \.element.id) { index, item in
                            Button {
                                player.playVideos(stats.topSongs.map(\.video), startAt: index)
                            } label: {
                                HStack(spacing: 10) {
                                    Text("\(index + 1)")
                                        .font(.headline.monospacedDigit())
                                        .foregroundStyle(index < 3 ? HomePalette.coral : .secondary)
                                        .frame(width: 24)
                                    MusicVideoRow(
                                        video: item.video,
                                        localArtworkURL: downloads.localArtworkURL(for: item.video.id),
                                        isDownloaded: downloads.isDownloaded(item.video.id)
                                    )
                                    Text("\(item.playCount)×")
                                        .font(.caption.weight(.semibold).monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    } header: {
                        HStack {
                            Text("Top Songs")
                            Spacer()
                            Button("Save as Playlist") {
                                let name = "Top Songs · \(range.title)"
                                let playlist = library.createOrImportPlaylist(name: name, tracks: stats.topSongs.map(\.video))
                                savedRecapNotice = "Saved \(playlist.tracks.count) top songs to \"\(playlist.name)\"."
                            }
                            .font(.caption.weight(.semibold))
                            .textCase(nil)
                        }
                    }
                }

                if !stats.topArtists.isEmpty {
                    Section("Top Artists") {
                        ForEach(Array(stats.topArtists.prefix(8).enumerated()), id: \.element.id) { index, artist in
                            HStack(spacing: 12) {
                                Text("\(index + 1)")
                                    .font(.headline.monospacedDigit())
                                    .foregroundStyle(index < 3 ? HomePalette.coral : .secondary)
                                    .frame(width: 24)
                                MusicArtwork(url: artist.sampleThumbnailURL)
                                    .frame(width: 44, height: 44)
                                    .clipShape(Circle())
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(artist.name)
                                        .font(.subheadline.weight(.semibold))
                                        .lineLimit(1)
                                    Text("\(artist.playCount) plays · \(artist.totalMinutes) min")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                            }
                        }
                    }
                }

                Section("Recent Play Log") {
                    ForEach(history.playEvents.prefix(40)) { event in
                        Button {
                            player.playVideo(event.video)
                        } label: {
                            HStack(spacing: 10) {
                                MusicVideoRow(
                                    video: event.video,
                                    localArtworkURL: downloads.localArtworkURL(for: event.video.id),
                                    isDownloaded: downloads.isDownloaded(event.video.id)
                                )
                                Text(event.playedAt, style: .relative)
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .navigationTitle("Stats & Recap")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showsRecap) {
            MusoRecapStoryView(
                summary: stats,
                rangeTitle: range.title,
                onSavePlaylist: {
                    let playlist = library.createOrImportPlaylist(name: "Muso Recap · \(range.title)", tracks: stats.topSongs.map(\.video))
                    savedRecapNotice = "Saved Recap playlist \"\(playlist.name)\"."
                }
            )
        }
    }

    private func formatDuration(minutes: Int) -> String {
        if minutes < 60 { return "\(minutes) min" }
        let hours = minutes / 60
        let rem = minutes % 60
        return rem > 0 ? "\(hours)h \(rem)m" : "\(hours)h"
    }

    private func formatHour(_ hour: Int) -> String {
        let clamped = max(0, min(23, hour))
        let h12 = clamped % 12 == 0 ? 12 : clamped % 12
        return "\(h12) \(clamped < 12 ? "AM" : "PM")"
    }
}

private struct StatCard: View {
    let title: String
    let value: String
    let symbol: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Image(systemName: symbol)
                .font(.subheadline)
                .foregroundStyle(HomePalette.coral)
            Text(value)
                .font(.title2.bold().monospacedDigit())
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color(.tertiarySystemFill), in: RoundedRectangle(cornerRadius: 14))
    }
}

private struct HourlyActivityChart: View {
    let counts: [Int]

    var body: some View {
        let peak = max(1, counts.max() ?? 1)
        VStack(spacing: 6) {
            HStack(alignment: .bottom, spacing: 3) {
                ForEach(0..<min(24, counts.count), id: \.self) { hour in
                    let heightRatio = CGFloat(counts[hour]) / CGFloat(peak)
                    RoundedRectangle(cornerRadius: 3)
                        .fill(counts[hour] == peak && peak > 0 ? HomePalette.coral : HomePalette.coral.opacity(0.45))
                        .frame(maxWidth: .infinity)
                        .frame(height: max(4, heightRatio * 74))
                }
            }
            .frame(maxHeight: 78, alignment: .bottom)

            HStack {
                Text("12 AM")
                Spacer()
                Text("6 AM")
                Spacer()
                Text("12 PM")
                Spacer()
                Text("6 PM")
                Spacer()
                Text("11 PM")
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
    }
}

private struct MusoRecapStoryView: View {
    @Environment(\.dismiss) private var dismiss
    let summary: ListeningStatsSummary
    let rangeTitle: String
    let onSavePlaylist: () -> Void

    var body: some View {
        NavigationStack {
            TabView {
                // Slide 1: Total listening time
                recapCard(colors: [HomePalette.coral, Color.orange.opacity(0.85)]) {
                    Text("YOUR MUSO RECAP")
                        .font(.caption.weight(.bold))
                        .tracking(1.6)
                        .opacity(0.85)
                    Text(rangeTitle)
                        .font(.title.bold())
                    Spacer()
                    Text("\(summary.totalMinutes)")
                        .font(.system(size: 68, weight: .black, design: .rounded).monospacedDigit())
                    Text("minutes listened across \(summary.totalPlays) plays")
                        .font(.title3.weight(.medium))
                        .multilineTextAlignment(.center)
                    Spacer()
                    Text("\(summary.uniqueSongs) unique tracks · \(summary.uniqueArtists) artists")
                        .font(.subheadline)
                        .opacity(0.9)
                }

                // Slide 2: Top Track
                if let topSong = summary.topSongs.first {
                    recapCard(colors: [Color.indigo, Color.purple]) {
                        Text("#1 TOP SONG")
                            .font(.caption.weight(.bold))
                            .tracking(1.6)
                            .opacity(0.85)
                        Spacer()
                        MusicArtwork(url: topSong.video.thumbnailURL)
                            .frame(width: 210, height: 210)
                            .clipShape(RoundedRectangle(cornerRadius: 22))
                            .shadow(radius: 16)
                        Text(topSong.video.title)
                            .font(.title2.bold())
                            .multilineTextAlignment(.center)
                            .padding(.top, 12)
                        Text(topSong.video.channelTitle)
                            .font(.headline)
                            .opacity(0.85)
                        Text("Played \(topSong.playCount) times")
                            .font(.subheadline.weight(.semibold))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                            .background(.white.opacity(0.2), in: Capsule())
                            .padding(.top, 6)
                        Spacer()
                    }
                }

                // Slide 3: Top Artists + Save Playlist
                recapCard(colors: [Color.teal, Color.blue]) {
                    Text("TOP ARTISTS")
                        .font(.caption.weight(.bold))
                        .tracking(1.6)
                        .opacity(0.85)
                    Spacer()
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(Array(summary.topArtists.prefix(5).enumerated()), id: \.element.id) { idx, artist in
                            HStack {
                                Text("#\(idx + 1)")
                                    .font(.title3.bold().monospacedDigit())
                                    .frame(width: 36, alignment: .leading)
                                Text(artist.name)
                                    .font(.title3.weight(.semibold))
                                    .lineLimit(1)
                                Spacer()
                                Text("\(artist.playCount)×")
                                    .font(.subheadline.monospacedDigit())
                                    .opacity(0.85)
                            }
                        }
                    }
                    .padding(20)
                    .background(.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 20))
                    Spacer()
                    Button {
                        onSavePlaylist()
                        dismiss()
                    } label: {
                        Label("Save Recap as Playlist", systemImage: "text.badge.plus")
                            .font(.headline)
                            .foregroundStyle(.black)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 14)
                            .background(.white, in: Capsule())
                    }
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .always))
            .background(Color.black.ignoresSafeArea())
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { dismiss() }
                        .foregroundStyle(.white)
                }
            }
        }
    }

    private func recapCard<Content: View>(colors: [Color], @ViewBuilder content: () -> Content) -> some View {
        VStack(spacing: 12) {
            content()
        }
        .foregroundStyle(.white)
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(LinearGradient(colors: colors, startPoint: .topLeading, endPoint: .bottomTrailing))
        .clipShape(RoundedRectangle(cornerRadius: 28))
        .padding(.horizontal, 16)
        .padding(.vertical, 24)
    }
}

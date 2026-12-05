import Foundation
import SwiftUI

struct LyricsView: View {
    @Environment(\.dismiss) private var dismiss
    let video: MusicVideo
    let timeline: PlaybackTimeline
    var pureBlackDarkMode = false
    @ObservedObject private var lyricsPrefs = LyricsPreferencesStore.shared
    @State private var result: LyricsDocument?
    @State private var message: String?
    @State private var loading = true
    @State private var retry = 0
    @State private var manualArtist = ""
    @State private var manualSong = ""
    @State private var useManualQuery = false
    @State private var showsManualSearch = false
    @State private var showsEditor = false
    @State private var editorText = ""

    private struct RequestID: Equatable {
        let query: LyricsQuery
        let retry: Int
        let useManual: Bool
    }

    private var activeRequestQuery: LyricsQuery {
        if useManualQuery {
            let synthetic = MusicVideo(
                id: video.id,
                title: manualSong.trimmingCharacters(in: .whitespacesAndNewlines),
                channelTitle: manualArtist.trimmingCharacters(in: .whitespacesAndNewlines),
                thumbnailURL: video.thumbnailURL
            )
            return LyricsQuery(video: synthetic, duration: timeline.duration)
        }
        return LyricsQuery(video: video)
    }

    var body: some View {
        NavigationStack {
            Group {
                if let result, !loading, !result.timedLines.isEmpty {
                    SyncedLyricsView(
                        video: video,
                        lyrics: result,
                        timeline: timeline,
                        showRomanization: lyricsPrefs.showRomanization
                    )
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 20) {
                            Text(video.title).font(.title3.bold())
                            ArtistName(video: video).font(.subheadline).foregroundStyle(.secondary)
                            if loading {
                                ProgressView("Finding lyrics…")
                            } else if let result {
                                if result.timedLines.isEmpty {
                                    VStack(alignment: .leading, spacing: 10) {
                                        ForEach(Array(result.staticText.components(separatedBy: .newlines).enumerated()), id: \.offset) { _, line in
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(line.isEmpty ? " " : line)
                                                    .font(.body)
                                                    .textSelection(.enabled)
                                                if lyricsPrefs.showRomanization, let rom = LyricsRomanizer.romanize(line) {
                                                    Text(rom)
                                                        .font(.caption)
                                                        .foregroundStyle(.secondary)
                                                }
                                            }
                                        }
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                }
                                Text("\(result.artist) · \(result.title)\nSource: \(result.source)")
                                    .font(.caption).foregroundStyle(.secondary)
                            } else {
                                Text(message ?? "No lyrics found for this track.")
                                    .foregroundStyle(.secondary)
                                HStack(spacing: 12) {
                                    Button("Retry lyrics") { retry += 1 }
                                        .buttonStyle(.bordered)
                                    Button("Manual Search") { openManualSearch() }
                                        .buttonStyle(.bordered)
                                    Button("Add Custom") { openEditor() }
                                        .buttonStyle(.borderedProminent)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(24)
                    }
                }
            }
            .background(HomePalette.playerBackground(pureBlack: pureBlackDarkMode))
            .navigationTitle("Lyrics")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Menu {
                        Toggle("Romanization / Transliteration", isOn: $lyricsPrefs.showRomanization)
                        Divider()
                        Button("Manual Lyrics Search…", systemImage: "magnifyingglass") {
                            openManualSearch()
                        }
                        Button("Edit / Save Custom Lyrics…", systemImage: "square.and.pencil") {
                            openEditor()
                        }
                        if lyricsPrefs.customLyrics(for: video.id) != nil {
                            Button("Delete Custom Lyrics", systemImage: "trash", role: .destructive) {
                                lyricsPrefs.deleteCustomLyrics(for: video.id)
                                useManualQuery = false
                                retry += 1
                            }
                        }
                        Divider()
                        Button("Refresh from Providers", systemImage: "arrow.clockwise") {
                            retry += 1
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                    .accessibilityLabel("Lyrics options")
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(isPresented: $showsManualSearch) {
                NavigationStack {
                    Form {
                        Section("Search Query Override") {
                            TextField("Song title", text: $manualSong)
                            TextField("Artist name", text: $manualArtist)
                        }
                    }
                    .navigationTitle("Manual Lyrics Search")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { showsManualSearch = false } }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Search") {
                                useManualQuery = true
                                retry += 1
                                showsManualSearch = false
                            }
                            .disabled(manualSong.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                    }
                }
                .presentationDetents([.medium])
            }
            .sheet(isPresented: $showsEditor) {
                NavigationStack {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Enter plain lyrics or LRC timestamps (e.g. [00:15.20] Line text).")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal)
                            .padding(.top, 8)
                        TextEditor(text: $editorText)
                            .font(.body.monospaced())
                            .padding(.horizontal, 12)
                    }
                    .navigationTitle("Custom Lyrics")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) { Button("Cancel") { showsEditor = false } }
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Save") {
                                lyricsPrefs.saveCustomLyrics(editorText, for: video.id)
                                useManualQuery = false
                                retry += 1
                                showsEditor = false
                            }
                        }
                    }
                }
                .presentationDetents([.large])
            }
        }
        .task(id: RequestID(query: activeRequestQuery, retry: retry, useManual: useManualQuery)) {
            loading = true
            result = nil
            message = nil
            do {
                let query: LyricsQuery
                if useManualQuery {
                    query = activeRequestQuery
                } else {
                    let resolved: MusicVideo
                    if VideoArtistResolver.needsArtist(video) {
                        do { resolved = try await VideoArtistResolver.shared.resolve(video) }
                        catch {
                            try Task.checkCancellation()
                            guard !LyricsQuery(video: video).artist.isEmpty else { throw LyricsError.missingTrack }
                            resolved = video
                        }
                    } else {
                        resolved = video
                    }
                    query = LyricsQuery(video: resolved, duration: timeline.duration)
                }
                for try await lyrics in NativeLyricsService.shared.updates(
                    for: query,
                    refresh: retry > 0 || useManualQuery,
                    allowCustom: !useManualQuery
                ) {
                    try Task.checkCancellation()
                    result = lyrics
                    loading = false
                }
            } catch {
                guard !Task.isCancelled else { return }
                if let error = error as? LyricsError {
                    message = error.localizedDescription
                } else {
                    message = "Couldn’t load lyrics. Check your internet connection and try again. Previously loaded lyrics are available offline."
                }
                loading = false
            }
        }
    }

    private func openManualSearch() {
        let parsed = LyricsQuery(video: video)
        if manualSong.isEmpty { manualSong = parsed.song }
        if manualArtist.isEmpty { manualArtist = parsed.artist }
        showsManualSearch = true
    }

    private func openEditor() {
        if let existing = lyricsPrefs.customLyrics(for: video.id) {
            editorText = existing
        } else if let result {
            editorText = result.staticText
        } else {
            editorText = ""
        }
        showsEditor = true
    }
}

private struct SyncedLyricsView: View {
    let video: MusicVideo
    let lyrics: LyricsDocument
    @ObservedObject var timeline: PlaybackTimeline
    let showRomanization: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var activeLine: Int? { lyrics.activeLine(at: timeline.elapsedTime) }

    var body: some View {
        GeometryReader { geometry in
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 24) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(video.title).font(.title3.bold())
                            ArtistName(video: video).font(.subheadline).foregroundStyle(.secondary)
                        }
                        VStack(alignment: .leading, spacing: 22) {
                            ForEach(lyrics.timedLines.indices, id: \.self) { index in
                                let line = lyrics.timedLines[index]
                                let active = activeLine == index
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(styled(line, active: active))
                                        .font(.title3.weight(.semibold))
                                        .foregroundStyle(active ? HomePalette.coral : Color.secondary)
                                    if showRomanization, let rom = LyricsRomanizer.romanize(line.text) {
                                        Text(rom)
                                            .font(.subheadline)
                                            .foregroundStyle(active ? Color.primary.opacity(0.85) : Color.secondary.opacity(0.75))
                                    }
                                }
                                .opacity(active ? 1 : 0.65)
                                .scaleEffect(active && !reduceMotion ? 1.025 : 1, anchor: .leading)
                                .contentTransition(.opacity)
                                .animation(reduceMotion ? nil : .easeInOut(duration: 0.25), value: active)
                                .animation(reduceMotion ? nil : .easeInOut(duration: 0.15), value: activeWord(in: line))
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, 6)
                                .id(index)
                                .accessibilityAddTraits(active ? .isSelected : [])
                            }
                        }
                        // Room at both ends allows even the first/last line to reach center.
                        .padding(.vertical, geometry.size.height / 2)
                        Text("\(lyrics.artist) · \(lyrics.title)\nSource: \(lyrics.source)")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 24)
                    .padding(.vertical, 24)
                }
                .onChange(of: activeLine, initial: true) { _, _ in
                    centerActiveLine(proxy)
                }
                .onChange(of: geometry.size) { _, _ in
                    centerActiveLine(proxy)
                }
                .onScrollPhaseChange { oldPhase, newPhase in
                    // Resume following after a manual scroll ends; ignore our own animation.
                    if newPhase == .idle && (oldPhase == .interacting || oldPhase == .decelerating) {
                        centerActiveLine(proxy)
                    }
                }
                .task(id: lyrics.source) {
                    // Center after the initial layout when opening mid-song.
                    await Task.yield()
                    centerActiveLine(proxy, animated: false)
                }
            }
        }
    }

    private func centerActiveLine(_ proxy: ScrollViewProxy, animated: Bool = true) {
        guard let activeLine else { return }
        withAnimation(animated && !reduceMotion ? .easeInOut(duration: 0.45) : nil) {
            proxy.scrollTo(activeLine, anchor: .center)
        }
    }

    private func activeWord(in line: TimedLyricLine) -> Int? {
        guard let words = line.words else { return nil }
        let milliseconds = timeline.elapsedTime * 1000
        return words.firstIndex { $0.start <= milliseconds && milliseconds < $0.end }
    }

    private func styled(_ line: TimedLyricLine, active: Bool) -> AttributedString {
        var text = AttributedString(line.text)
        guard active, let words = line.words else { return text }
        // Match in order so repeated words highlight their own occurrence.
        var cursor = text.startIndex
        let milliseconds = timeline.elapsedTime * 1000
        for word in words {
            guard !word.word.isEmpty,
                  let range = text[cursor...].range(of: word.word) else { continue }
            if word.start <= milliseconds && milliseconds < word.end {
                text[range].foregroundColor = Color.primary
                text[range].backgroundColor = HomePalette.coral.opacity(0.26)
            }
            cursor = range.upperBound
        }
        return text
    }
}

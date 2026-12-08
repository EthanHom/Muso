import Foundation
import Combine

@MainActor
final class SearchViewModel: ObservableObject {
    enum SearchSource: String, CaseIterable, Identifiable {
        case all = "All"
        case youtube = "YouTube"
        case soundCloud = "SoundCloud"
        var id: String { rawValue }
    }

    enum ResultFilter: String, CaseIterable, Identifiable {
        case all = "All"
        case songs = "Songs"
        case artists = "Artists"
        case playlists = "Playlists"
        var id: String { rawValue }
    }

    @Published var query = ""
    @Published var source: SearchSource = .all
    @Published var filter: ResultFilter = .all
    @Published private(set) var video: MusicVideo?
    @Published private(set) var isLoading = false
    @Published private(set) var isResolvingPlayback = false
    @Published private(set) var errorMessage: String?
    @Published private(set) var collections: [MusicCollection] = []
    @Published private(set) var artists: [ArtistSummary] = []
    @Published private(set) var results: [MusicVideo] = []
    @Published private(set) var nextPageToken: String?
    @Published private(set) var hasSearched = false
    private var searchedQuery = ""
    private var accountSignals: [MusicVideo] = []
    private let searchService: YouTubeSearching?
    private let soundCloudSearch: ((String) async throws -> [MusicVideo])?
    private let soundCloudArtistSearch: ((String) async throws -> [ArtistSummary])?
    private let service: YouTubeServing

    init(
        service: YouTubeServing,
        searchService: YouTubeSearching? = nil,
        soundCloudSearch: ((String) async throws -> [MusicVideo])? = nil,
        soundCloudArtistSearch: ((String) async throws -> [ArtistSummary])? = nil
    ) {
        self.service = service
        self.searchService = searchService
        self.soundCloudSearch = soundCloudSearch
        self.soundCloudArtistSearch = soundCloudArtistSearch
    }

    func setPersonalization(_ signals: [MusicVideo]) {
        accountSignals = signals
    }

    enum Result: Identifiable {
        case artist(ArtistSummary)
        case track(MusicVideo)
        case collection(MusicCollection)

        var id: String {
            switch self {
            case .artist(let artist): return "artist:" + artist.id
            case .track(let video): return "track:" + video.id
            case .collection(let collection): return "collection:" + collection.id
            }
        }
    }

    var filteredRankedResults: [Result] {
        switch filter {
        case .all:
            return rankedResults
        case .songs:
            return rankedResults.filter { if case .track = $0 { return true }; return false }
        case .artists:
            return rankedResults.filter { if case .artist = $0 { return true }; return false }
        case .playlists:
            return rankedResults.filter { if case .collection = $0 { return true }; return false }
        }
    }

    var rankedResults: [Result] {
        let signals = accountSignals.filter { !artistKey($0).isEmpty }
        let listenedArtists = signals.map { artistKey($0) }
        let titles = signals.map { titleWords($0.title) }
        let items = artists.map(Result.artist) + results.map(Result.track) + collections.map(Result.collection)
        let scored = items.enumerated().map { index, item -> (item: Result, score: Double, index: Int) in
            let score: Double
            switch item {
            case .artist(let artist):
                score = relevance(title: artist.name, subtitle: artist.subtitle) + 6
            case .track(let video):
                score = relevance(title: video.title, subtitle: video.channelTitle)
                    + min(3, affinity(video, artists: listenedArtists, titles: titles))
            case .collection(let collection):
                score = relevance(title: collection.title, subtitle: collection.subtitle)
            }
            return (item, score, index)
        }
        return scored.sorted {
            $0.score == $1.score ? $0.index < $1.index : $0.score > $1.score
        }.map(\.item)
    }

    private func relevance(title: String, subtitle: String) -> Double {
        func words(_ text: String) -> [String] {
            text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
                .components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
        }
        let queryWords = words(searchedQuery)
        guard !queryWords.isEmpty else { return 0 }
        let queryTokens = Set(queryWords)
        let titleWords = words(title)
        let titleTokens = Set(titleWords)
        let combined = titleTokens.union(words(subtitle))
        let titleMatches = Double(queryTokens.intersection(titleTokens).count)
        let coverage = Double(queryTokens.intersection(combined).count) / Double(queryTokens.count)
        let phrase = queryWords.joined(separator: " ")
        let normalizedTitle = titleWords.joined(separator: " ")
        let exact = normalizedTitle == phrase
        let containsPhrase = (" " + normalizedTitle + " ").contains(" " + phrase + " ")
        // Query coverage dominates; concise title matches beat broad playlist titles.
        return 60 * coverage + 25 * titleMatches / Double(queryTokens.count)
            + 10 * titleMatches / Double(max(titleTokens.count, 1))
            + (exact ? 30 : containsPhrase ? 12 : 0)
    }

    private func affinity(_ video: MusicVideo, artists: [String], titles: [Set<String>]) -> Double {
        let artist = artistKey(video)
        let artistTokens = Set(artist.split(separator: " ").map(String.init))
        let title = titleWords(video.title)
        var score = 0.0
        for (index, listenedArtist) in artists.enumerated() {
            let recency = 1.0 / Double(index + 1).squareRoot()
            if artist == listenedArtist { score += 8 * recency }
            else {
                let tokens = Set(listenedArtist.split(separator: " ").map(String.init))
                if tokens.count > 1 { score += 2 * recency * Double(artistTokens.intersection(tokens).count) / Double(tokens.count) }
            }
            let overlap = title.intersection(titles[index]).count
            if overlap > 1 { score += recency * Double(overlap) / Double(max(title.count, titles[index].count)) }
        }
        return score
    }

    private func artistKey(_ video: MusicVideo) -> String {
        let identity = video.songIdentity
        return String(identity.split(separator: "|", maxSplits: 1).first ?? "")
    }

    private func titleWords(_ title: String) -> Set<String> {
        let normalized = title.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .replacingOccurrences(of: #"(?i)[\(\[]\s*(?:official|music video|audio|lyrics?|visualizer|hd|4k)[^\)\]]*[\)\]]"#, with: "", options: .regularExpression)
        return Set(normalized.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { $0.count > 2 })
    }

    private var generation = UUID()
    func reset() {
        generation = UUID(); collections = []; artists = []; results = []; accountSignals = []; video = nil; nextPageToken = nil; errorMessage = nil; hasSearched = false
    }

    func search(loadMore: Bool = false) async {
        guard !isLoading, !isResolvingPlayback else { return }
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let request = generation
        if !loadMore, (YouTubeVideoInput.videoID(from: text) != nil || SoundCloudInput.trackURL(from: text) != nil) {
            collections = []
            artists = []
            results = []
            nextPageToken = nil
            await openVideo()
            guard !Task.isCancelled, request == generation else { return }
            if let video { results = [video] }
            hasSearched = true
            return
        }
        let activeSource = source
        if activeSource == .youtube && searchService == nil { return }
        if activeSource == .soundCloud && soundCloudSearch == nil { return }
        if activeSource == .all && searchService == nil && soundCloudSearch == nil { return }
        if loadMore && nextPageToken == nil { return }

        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        if !loadMore {
            collections = []
            artists = []
            results = []
            video = nil
            nextPageToken = nil
            searchedQuery = text
        }

        do {
            switch activeSource {
            case .youtube:
                guard let searchService else { return }
                let page = try await searchService.search(query: searchedQuery, pageToken: loadMore ? nextPageToken : nil)
                try Task.checkCancellation()
                guard request == generation else { return }
                mergeYouTubePage(page)

            case .soundCloud:
                guard soundCloudSearch != nil || soundCloudArtistSearch != nil else { return }
                let term = searchedQuery
                let scTrackFn = soundCloudSearch
                let scArtistFn = soundCloudArtistSearch
                async let tracksTask: Swift.Result<[MusicVideo], Error>? = {
                    guard let scTrackFn else { return nil }
                    do { return .success(try await scTrackFn(term)) }
                    catch { return .failure(error) }
                }()
                async let artistsTask: [ArtistSummary] = {
                    guard let scArtistFn else { return [] }
                    return (try? await scArtistFn(term)) ?? []
                }()
                let tracksResult = await tracksTask
                let scArtists = await artistsTask
                try Task.checkCancellation()
                guard request == generation else { return }
                if !scArtists.isEmpty {
                    artists += scArtists.filter { item in !artists.contains { $0.id == item.id } }
                }
                if case .success(let scTracks) = tracksResult {
                    var ids = Set(results.map(\.id))
                    results += scTracks.filter { ids.insert($0.id).inserted }
                } else if case .failure(let err) = tracksResult, artists.isEmpty {
                    throw err
                }
                nextPageToken = nil
                hasSearched = true

            case .all:
                if loadMore {
                    guard let searchService else { return }
                    let page = try await searchService.search(query: searchedQuery, pageToken: nextPageToken)
                    try Task.checkCancellation()
                    guard request == generation else { return }
                    mergeYouTubePage(page)
                } else {
                    let ytService = searchService
                    let scSearch = soundCloudSearch
                    let scArtistsSearch = soundCloudArtistSearch
                    let term = searchedQuery
                    async let ytTask: Swift.Result<YouTubeSearchPage, Error>? = {
                        guard let ytService else { return nil }
                        do { return .success(try await ytService.search(query: term, pageToken: nil)) }
                        catch { return .failure(error) }
                    }()
                    async let scTask: Swift.Result<[MusicVideo], Error>? = {
                        guard let scSearch else { return nil }
                        do { return .success(try await scSearch(term)) }
                        catch { return .failure(error) }
                    }()
                    async let scArtistTask: [ArtistSummary] = {
                        guard let scArtistsSearch else { return [] }
                        return (try? await scArtistsSearch(term)) ?? []
                    }()

                    let ytResult = await ytTask
                    let scResult = await scTask
                    let scArtists = await scArtistTask
                    try Task.checkCancellation()
                    guard request == generation else { return }

                    var firstError: Error?
                    if case .success(let page) = ytResult {
                        mergeYouTubePage(page)
                    } else if case .failure(let err) = ytResult {
                        if err is CancellationError { throw err }
                        firstError = err
                    }
                    if !scArtists.isEmpty {
                        artists += scArtists.filter { item in !artists.contains { $0.id == item.id } }
                        hasSearched = true
                    }
                    if case .success(let scTracks) = scResult {
                        var ids = Set(results.map(\.id))
                        results += scTracks.filter { ids.insert($0.id).inserted }
                        hasSearched = true
                    } else if case .failure(let err) = scResult {
                        if err is CancellationError { throw err }
                        if firstError == nil { firstError = err }
                    }
                    if results.isEmpty && collections.isEmpty && artists.isEmpty, let firstError {
                        throw firstError
                    }
                }
            }
        } catch is CancellationError {
        } catch { if request == generation { errorMessage = error.localizedDescription } }
    }

    private func mergeYouTubePage(_ page: YouTubeSearchPage) {
        var ids = Set(results.map(\.id))
        let merged = results + page.videos.filter { ids.insert($0.id).inserted }
        results = merged
        collections += page.collections.filter { item in !collections.contains { $0.id == item.id } }
        artists += page.artists.filter { item in !artists.contains { $0.id == item.id } }
        nextPageToken = page.nextPageToken
        hasSearched = true
    }

    func tracks(in collection: MusicCollection) async throws -> [MusicVideo] {
        guard let searchService else { throw MusicDiscoveryError.invalidResponse }
        return try await searchService.tracks(in: collection)
    }

    func artistProfile(for artist: ArtistSummary) async throws -> ArtistProfile {
        if SoundCloudInput.isSoundCloudArtistID(artist.id) {
            return try await SoundCloudService.shared.artistProfile(for: artist)
        }
        guard let searchService else { throw MusicDiscoveryError.invalidResponse }
        return try await searchService.artistProfile(for: artist)
    }

    func suggestions(for query: String) async throws -> [String] {
        guard let searchService else { return [] }
        let suggestions = try await searchService.suggestions(query: query)
        try Task.checkCancellation()
        return suggestions
    }

    func preparePlayback(for selected: MusicVideo) async -> PlayableTrack? {
        guard !isLoading, !isResolvingPlayback else { return nil }
        video = selected
        return await preparePlayback()
    }

    func openVideo() async {
        guard !isLoading, !isResolvingPlayback else { return }
        let request = generation
        isLoading = true
        errorMessage = nil
        video = nil
        defer { isLoading = false }
        do {
            let result = try await service.video(for: query)
            try Task.checkCancellation()
            guard request == generation else { return }
            video = result
        } catch is CancellationError {
        } catch { if request == generation { errorMessage = error.localizedDescription } }
    }

    func preparePlayback() async -> PlayableTrack? {
        guard let video, !isLoading, !isResolvingPlayback else { return nil }
        isResolvingPlayback = true
        errorMessage = nil
        defer { isResolvingPlayback = false }
        do {
            let track = try await service.playableTrack(for: video)
            try Task.checkCancellation()
            return track
        } catch is CancellationError {
            return nil
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }
}

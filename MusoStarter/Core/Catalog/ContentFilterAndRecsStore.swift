import Foundation
import Combine

enum MoodFilter: String, CaseIterable, Identifiable, Codable, Sendable {
    case all = "All"
    case discover = "Discover"
    case favorites = "Favorites"
    case focus = "Focus"
    case chill = "Chill"
    case party = "Energy"

    var id: String { rawValue }

    var symbolName: String {
        switch self {
        case .all: return "sparkles"
        case .discover: return "safari"
        case .favorites: return "heart.fill"
        case .focus: return "brain.head.profile"
        case .chill: return "moon.stars"
        case .party: return "flame.fill"
        }
    }
}

struct TrackAffinity: Codable, Equatable, Sendable {
    var completions: Int = 0
    var skips: Int = 0
    var likes: Int = 0
    var lastUpdated: Date = Date()

    nonisolated var score: Double {
        Double(completions) * 2.0 + Double(likes) * 4.0 - Double(skips) * 2.5
    }
}

/// Manages blocked tracks/artists, on-device recommendation scoring, mood filters, and adaptive live radio re-ranking.
@MainActor
final class ContentFilterAndRecsStore: ObservableObject {
    static let shared = ContentFilterAndRecsStore()

    @Published private(set) var blockedTrackIDs: Set<String> = []
    @Published private(set) var blockedTrackTitles: [String: String] = [:]
    @Published private(set) var blockedArtists: Set<String> = []
    @Published var selectedMood: MoodFilter = .all
    /// 0.0 = maximize unfamiliar discovery, 1.0 = favor familiar artists & favorites.
    @Published var familiarityLevel: Double {
        didSet {
            let clamped = min(max(familiarityLevel, 0), 1)
            if clamped != familiarityLevel { familiarityLevel = clamped; return }
            defaults.set(clamped, forKey: familiarityKey)
        }
    }

    private var trackAffinities: [String: TrackAffinity] = [:]
    private var artistAffinities: [String: TrackAffinity] = [:]
    private let defaults: UserDefaults
    private var accountID: String?

    private var blockedTracksKey: String { "muso.blocked.tracks.\(accountID ?? "guest")" }
    private var blockedTitlesKey: String { "muso.blocked.titles.\(accountID ?? "guest")" }
    private var blockedArtistsKey: String { "muso.blocked.artists.\(accountID ?? "guest")" }
    private var affinityKey: String { "muso.recs.affinity.\(accountID ?? "guest")" }
    private var artistAffinityKey: String { "muso.recs.artistAffinity.\(accountID ?? "guest")" }
    private var familiarityKey: String { "muso.recs.familiarity.\(accountID ?? "guest")" }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let storedFam = defaults.object(forKey: "muso.recs.familiarity.guest") as? Double ?? 0.5
        self.familiarityLevel = min(max(storedFam, 0), 1)
        restore()
    }

    func switchAccount(_ userID: String?) {
        accountID = userID
        let storedFam = defaults.object(forKey: familiarityKey) as? Double ?? 0.5
        familiarityLevel = min(max(storedFam, 0), 1)
        restore()
    }

    // MARK: - Blocking

    func blockTrack(_ video: MusicVideo) {
        blockedTrackIDs.insert(video.id)
        blockedTrackTitles[video.id] = video.title
        persistBlocked()
    }

    func unblockTrack(_ trackID: String) {
        blockedTrackIDs.remove(trackID)
        blockedTrackTitles.removeValue(forKey: trackID)
        persistBlocked()
    }

    func blockArtist(_ artistName: String) {
        let cleaned = Self.normalizeArtist(artistName)
        guard !cleaned.isEmpty else { return }
        blockedArtists.insert(cleaned)
        persistBlocked()
    }

    func unblockArtist(_ artistName: String) {
        blockedArtists.remove(Self.normalizeArtist(artistName))
        persistBlocked()
    }

    func importBlocked(trackIDs: [String], artists: [String]) {
        for id in trackIDs where !id.isEmpty {
            blockedTrackIDs.insert(id)
        }
        for artist in artists {
            let clean = Self.normalizeArtist(artist)
            if !clean.isEmpty { blockedArtists.insert(clean) }
        }
        persistBlocked()
    }

    func isBlocked(_ video: MusicVideo) -> Bool {
        if blockedTrackIDs.contains(video.id) { return true }
        let normalized = Self.normalizeArtist(video.channelTitle)
        if !normalized.isEmpty && blockedArtists.contains(normalized) { return true }
        return false
    }

    func filterBlocked(_ videos: [MusicVideo]) -> [MusicVideo] {
        videos.filter { !isBlocked($0) }
    }

    // MARK: - On-Device Learning Signals

    func recordCompletion(_ video: MusicVideo) {
        var entry = trackAffinities[video.id] ?? TrackAffinity()
        entry.completions += 1
        entry.lastUpdated = Date()
        trackAffinities[video.id] = entry

        let artistKey = Self.normalizeArtist(video.channelTitle)
        if !artistKey.isEmpty {
            var aEntry = artistAffinities[artistKey] ?? TrackAffinity()
            aEntry.completions += 1
            aEntry.lastUpdated = Date()
            artistAffinities[artistKey] = aEntry
        }
        persistAffinities()
    }

    func recordSkip(_ video: MusicVideo) {
        var entry = trackAffinities[video.id] ?? TrackAffinity()
        entry.skips += 1
        entry.lastUpdated = Date()
        trackAffinities[video.id] = entry

        let artistKey = Self.normalizeArtist(video.channelTitle)
        if !artistKey.isEmpty {
            var aEntry = artistAffinities[artistKey] ?? TrackAffinity()
            aEntry.skips += 1
            aEntry.lastUpdated = Date()
            artistAffinities[artistKey] = aEntry
        }
        persistAffinities()
    }

    func recordLike(_ video: MusicVideo, liked: Bool) {
        var entry = trackAffinities[video.id] ?? TrackAffinity()
        entry.likes = max(0, entry.likes + (liked ? 1 : -1))
        entry.lastUpdated = Date()
        trackAffinities[video.id] = entry

        let artistKey = Self.normalizeArtist(video.channelTitle)
        if !artistKey.isEmpty {
            var aEntry = artistAffinities[artistKey] ?? TrackAffinity()
            aEntry.likes = max(0, aEntry.likes + (liked ? 1 : -1))
            aEntry.lastUpdated = Date()
            artistAffinities[artistKey] = aEntry
        }
        persistAffinities()
    }

    func affinityScore(for video: MusicVideo) -> Double {
        let trackScore = trackAffinities[video.id]?.score ?? 0
        let artistScore = artistAffinities[Self.normalizeArtist(video.channelTitle)]?.score ?? 0
        return trackScore + artistScore * 0.65
    }

    // MARK: - Adaptive Radio & Discovery Shelves

    /// Filters blocked tracks and re-ranks upcoming radio tracks based on learned skips, completions, and likes.
    func rankRadioTracks(_ candidates: [MusicVideo]) -> [MusicVideo] {
        let allowed = filterBlocked(candidates)
        return allowed.enumerated().sorted { lhs, rhs in
            let lScore = affinityScore(for: lhs.element) - Double(lhs.offset) * 0.15
            let rScore = affinityScore(for: rhs.element) - Double(rhs.offset) * 0.15
            if abs(lScore - rScore) > 0.01 { return lScore > rScore }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }

    /// Builds the "Discover Something New" shelf using familiarity dial and listening history.
    func discoverShelf(
        from pool: [MusicVideo],
        recentIDs: Set<String>,
        likedIDs: Set<String>
    ) -> [MusicVideo] {
        var seen = Set<String>()
        let unique = filterBlocked(pool).filter { seen.insert($0.id).inserted }

        let scored = unique.map { video -> (MusicVideo, Double) in
            let isUnheard = !recentIDs.contains(video.id) && !likedIDs.contains(video.id)
            let affinity = affinityScore(for: video)
            let noveltyWeight = (1.0 - familiarityLevel) * 5.0
            let familiarityWeight = familiarityLevel * 3.0
            let score = (isUnheard ? noveltyWeight : -1.0)
                + (affinity * (0.4 + familiarityWeight * 0.25))
            return (video, score)
        }
        return scored.sorted { $0.1 > $1.1 }.map(\.0)
    }

    func filterByMood(
        _ videos: [MusicVideo],
        mood: MoodFilter,
        likedIDs: Set<String>,
        recentIDs: Set<String>
    ) -> [MusicVideo] {
        let clean = filterBlocked(videos)
        switch mood {
        case .all:
            return clean
        case .discover:
            return discoverShelf(from: clean, recentIDs: recentIDs, likedIDs: likedIDs)
        case .favorites:
            let favs = clean.filter { likedIDs.contains($0.id) || affinityScore(for: $0) > 1.5 }
            return favs.isEmpty ? clean : favs
        case .focus:
            return keywordFilter(clean, keywords: ["lofi", "lo-fi", "ambient", "instrumental", "piano", "study", "focus", "classical", "acoustic", "soundtrack", "score"])
        case .chill:
            return keywordFilter(clean, keywords: ["chill", "relax", "acoustic", "jazz", "soul", "r&b", "slow", "night", "sunset", "dream", "soft", "indie"])
        case .party:
            return keywordFilter(clean, keywords: ["remix", "dance", "club", "party", "workout", "hype", "pop", "rap", "hip hop", "edm", "rock", "live", "energy"])
        }
    }

    private func keywordFilter(_ videos: [MusicVideo], keywords: [String]) -> [MusicVideo] {
        let matched = videos.filter { video in
            let hay = "\(video.title) \(video.channelTitle)".lowercased()
            return keywords.contains { hay.contains($0) }
        }
        return matched.isEmpty ? videos : matched
    }

    // MARK: - Persistence

    private func restore() {
        blockedTrackIDs = Set(defaults.stringArray(forKey: blockedTracksKey) ?? [])
        blockedTrackTitles = defaults.dictionary(forKey: blockedTitlesKey) as? [String: String] ?? [:]
        blockedArtists = Set(defaults.stringArray(forKey: blockedArtistsKey) ?? [])
        trackAffinities = defaults.data(forKey: affinityKey)
            .flatMap { try? JSONDecoder().decode([String: TrackAffinity].self, from: $0) } ?? [:]
        artistAffinities = defaults.data(forKey: artistAffinityKey)
            .flatMap { try? JSONDecoder().decode([String: TrackAffinity].self, from: $0) } ?? [:]
    }

    private func persistBlocked() {
        defaults.set(Array(blockedTrackIDs), forKey: blockedTracksKey)
        defaults.set(blockedTrackTitles, forKey: blockedTitlesKey)
        defaults.set(Array(blockedArtists), forKey: blockedArtistsKey)
    }

    private func persistAffinities() {
        if trackAffinities.count > 500 {
            let trimmed = trackAffinities.sorted { $0.value.lastUpdated > $1.value.lastUpdated }.prefix(400)
            trackAffinities = Dictionary(uniqueKeysWithValues: trimmed.map { ($0.key, $0.value) })
        }
        if let data = try? JSONEncoder().encode(trackAffinities) {
            defaults.set(data, forKey: affinityKey)
        }
        if let data = try? JSONEncoder().encode(artistAffinities) {
            defaults.set(data, forKey: artistAffinityKey)
        }
    }

    nonisolated static func normalizeArtist(_ raw: String) -> String {
        raw.replacingOccurrences(of: #"(?i)(\s*-\s*topic|\s+vevo|\s+official)$"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
    }
}

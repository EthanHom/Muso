import Foundation

@MainActor
final class LyricsDiskCache {
    struct Entry: Codable { let key: LyricsQuery; let result: LyricsDocument; let savedAt: Date }
    private let url: URL?
    private var entries: [Entry]
    init(url: URL? = LyricsDiskCache.defaultURL) {
        self.url = url
        entries = url.flatMap { try? Data(contentsOf: $0) }.flatMap { try? JSONDecoder().decode([Entry].self, from: $0) } ?? []
    }
    nonisolated static var defaultURL: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Muso/Lyrics-v1.json")
    }
    func entry(for query: LyricsQuery) -> Entry? { entries.first { $0.key == query } }
    func save(_ result: LyricsDocument, for query: LyricsQuery) {
        guard !result.staticText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        entries.removeAll { $0.key == query }
        entries.insert(Entry(key: query, result: result, savedAt: Date()), at: 0)
        entries = Array(entries.prefix(200))
        guard let url else { return }
        do {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(entries).write(to: url, options: .atomic)
        } catch { /* Keep the in-memory result if the device cannot persist it. */ }
    }
}

@MainActor
final class NativeLyricsService {
    static let shared = NativeLyricsService()
    private let providers: [any LyricsProvider]
    private let cache: LyricsDiskCache
    private struct Flight {
        let generation: UUID
        let task: Task<Void, Never>
        var listeners: [UUID: AsyncThrowingStream<LyricsDocument, Error>.Continuation]
        var latest: LyricsDocument?
    }
    private var flights: [LyricsQuery: Flight] = [:]

    init(providers: [any LyricsProvider]? = nil, cache: LyricsDiskCache? = nil, session: URLSession = .shared) {
        let http = LyricsHTTP(session: session)
        self.providers = providers ?? [LrcmuxProvider(http: http), LRCLIBProvider(http: http), GeniusProvider(http: http)]
        self.cache = cache ?? LyricsDiskCache()
    }

    func updates(for query: LyricsQuery, refresh: Bool = false) -> AsyncThrowingStream<LyricsDocument, Error> {
        let listener = UUID()
        return AsyncThrowingStream { continuation in
            guard !query.artist.isEmpty, !query.song.isEmpty else {
                continuation.finish(throwing: LyricsError.missingTrack); return
            }
            let cached = cache.entry(for: query)
            if let cached {
                continuation.yield(cached.result)
                // Static results are rechecked sooner so newly available timing can replace them.
                let ttl: TimeInterval = cached.result.quality == 0 ? 86400 : 7 * 86400
                if !refresh && Date().timeIntervalSince(cached.savedAt) < ttl {
                    continuation.finish(); return
                }
            }
            if var flight = flights[query] {
                flight.listeners[listener] = continuation
                flights[query] = flight
                if let latest = flight.latest { continuation.yield(latest) }
            } else {
                let generation = UUID()
                let task = Task { await self.run(query, generation: generation, initial: cached?.result) }
                flights[query] = Flight(generation: generation, task: task, listeners: [listener: continuation], latest: cached?.result)
            }
            continuation.onTermination = { _ in
                Task { @MainActor [weak self] in self?.unsubscribe(listener, query: query) }
            }
        }
    }

    private func unsubscribe(_ listener: UUID, query: LyricsQuery) {
        guard var flight = flights[query] else { return }
        flight.listeners[listener] = nil
        if flight.listeners.isEmpty {
            flight.task.cancel()
            flights[query] = nil
        } else { flights[query] = flight }
    }

    private func run(_ query: LyricsQuery, generation: UUID, initial: LyricsDocument?) async {
        var best = initial
        await withTaskGroup(of: LyricsDocument?.self) { group in
            for provider in providers {
                group.addTask {
                    do { return try await provider.fetch(query) }
                    catch { return nil }
                }
            }
            for await result in group {
                guard !Task.isCancelled, flights[query]?.generation == generation else { group.cancelAll(); break }
                guard let result, !result.staticText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
                if best == nil || result.quality > best!.quality {
                    best = result
                    cache.save(result, for: query)
                    flights[query]?.latest = result
                    for continuation in flights[query]?.listeners.values ?? [:].values { continuation.yield(result) }
                }
                if result.quality == 2 { group.cancelAll(); break }
            }
        }
        guard flights[query]?.generation == generation else { return }
        let listeners = flights.removeValue(forKey: query)?.listeners ?? [:]
        for continuation in listeners.values {
            if Task.isCancelled { continuation.finish(throwing: CancellationError()) }
            else if best == nil { continuation.finish(throwing: LyricsError.unavailable) }
            else { continuation.finish() }
        }
    }
}

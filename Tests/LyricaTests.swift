import Foundation

final class LyricsURLProtocol: URLProtocol, @unchecked Sendable {
    static var requests: [URL] = []
    static var handler: (URL) -> (Int, String) = { _ in (404, "{}") }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        Self.requests.append(url)
        let (status, body) = Self.handler(url)
        client?.urlProtocol(self, didReceive: HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)!, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@MainActor
final class FixtureProvider: LyricsProvider {
    let name = "fixture"
    let document: LyricsDocument?
    let delay: UInt64
    var calls = 0
    var cancelled = false
    init(_ document: LyricsDocument?, delay: UInt64 = 0) { self.document = document; self.delay = delay }
    func fetch(_ query: LyricsQuery) async throws -> LyricsDocument? {
        calls += 1
        do {
            if delay > 0 { try await Task.sleep(nanoseconds: delay) }
            try Task.checkCancellation()
            return document
        } catch { cancelled = true; throw error }
    }
}

@main
struct LyricsTests {
    @MainActor static func main() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [LyricsURLProtocol.self]
        let session = URLSession(configuration: config)
        let http = LyricsHTTP(session: session)
        let video = MusicVideo(id: "aaaaaaaaaaa", title: "Zach Bryan - Heading South (Official Video)", channelTitle: "YouTube", thumbnailURL: nil)
        let query = LyricsQuery(video: video, duration: 180)
        precondition(query.artist == "Zach Bryan" && query.song == "Heading South")
        precondition(LyricsMatching.score(artist: "Zach Bryan", title: "Something Else", duration: nil, query: query) == nil)
        precondition(LyricsMatching.score(artist: "Someone Else", title: "Heading South", duration: nil, query: query) == nil)
        precondition(LyricsMatching.score(artist: "Zach Bryan", title: "Heading South (Live)", duration: nil, query: query) == nil)
        precondition(LyricsMatching.score(artist: "Zach Bryan", title: "Heading South", duration: 300, query: query) == nil)
        let lrc = "[offset:+100]\n[00:01.20][00:04.200]First line\n[00:02.500]Second line"
        let lines = LRCParser.parse(lrc, duration: 10)
        precondition(lines.map(\.startTime) == [1300, 2600, 4300])
        precondition(lines[0].endTime == 2600 && lines[2].endTime == 10000)
        let timed = LyricsDocument(source: "lrclib", artist: query.artist, title: query.song, lyrics: "", timedLines: lines)
        precondition(timed.activeLine(at: 0) == nil && timed.activeLine(at: 1.3) == 0)
        precondition(timed.activeLine(at: 2.6) == 1 && timed.activeLine(at: 5) == 2)
        precondition(timed.activeLine(at: 1.5) == 0 && timed.activeLine(at: 10) == nil)
        precondition(timed.staticText.contains("First line"))
        LyricsURLProtocol.handler = { url in
            precondition(url.scheme == "https" && url.host == "lrclib.net")
            return (200, #"[{"trackName":"Wrong Song","artistName":"Zach Bryan","duration":180,"plainLyrics":"wrong"},{"trackName":"Heading South","artistName":"Zach Bryan","duration":180,"plainLyrics":"Right lyrics","syncedLyrics":"[00:01.00]Right lyrics"}]"#)
        }
        let lrclib = try await LRCLIBProvider(http: http).fetch(query)
        precondition(lrclib?.lyrics == "Right lyrics" && lrclib?.quality == 1)
        LyricsURLProtocol.handler = { _ in
            (200, #"{"track":{"artist":"Zach Bryan","title":"Heading South","duration":180},"lines":[{"text":"Right lyrics","start":1000,"end":2000,"words":[{"text":"Right","start":1000,"end":1500}]}]}"#)
        }
        let word = try await LrcmuxProvider(http: http).fetch(query)
        precondition(word?.quality == 2 && word?.timedLines[0].words?[0].end == 1500)
        let html = #"<div data-lyrics-container="true">[Verse]<br/>Hello <a href="/x">world</a><div> nested</div><span data-exclude-from-selection="true">Ignore</span><br/>Second &amp; third</div><div>Not lyrics</div>"#
        let extracted = GeniusHTML.lyrics(in: html)
        precondition(extracted == "[Verse]\nHello world nested\nSecond & third")
        LyricsURLProtocol.handler = { url in
            if url.path == "/api/search/multi" {
                return (200, #"{"response":{"sections":[{"type":"song","hits":[{"result":{"title":"Heading South","primary_artist":{"name":"Zach Bryan"},"url":"https://genius.com/zach-bryan-heading-south-lyrics"}}]}]}}"#)
            }
            return (200, html)
        }
        let genius = try await GeniusProvider(http: http).fetch(query)
        precondition(genius?.lyrics == extracted && genius?.quality == 0)
        LyricsURLProtocol.handler = { _ in (403, "Blocked") }
        do { _ = try await GeniusProvider(http: http).fetch(query); preconditionFailure("403 must fail") }
        catch {}

        let suite = "muso.artist.native-tests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let unknown = MusicVideo(id: video.id, title: "Heading South", channelTitle: "YouTube Music", thumbnailURL: nil)
        LyricsURLProtocol.handler = { _ in (200, #"{"author_name":"Zach Bryan"}"#) }
        let resolver = VideoArtistResolver(session: session, defaults: defaults)
        let recovered = try await resolver.resolve(unknown)
        precondition(recovered.channelTitle == "Zach Bryan")
        let restoredResolver = VideoArtistResolver(session: session, defaults: defaults)
        precondition(restoredResolver.artist(for: unknown) == "Zach Bryan")
        precondition(LyricsQuery(video: recovered).artist == "Zach Bryan")
        let withoutDuration = LyricsQuery(video: video)
        precondition(withoutDuration == query && Set([withoutDuration, query]).count == 1)

        let cacheURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
        defer { try? FileManager.default.removeItem(at: cacheURL) }
        let plain = LyricsDocument(source: "genius", artist: query.artist, title: query.song, lyrics: "Static")
        let fast = FixtureProvider(plain)
        let slow = FixtureProvider(timed, delay: 20_000_000)
        let coordinator = NativeLyricsService(providers: [fast, slow], cache: LyricsDiskCache(url: cacheURL))
        var qualities: [Int] = []
        for try await result in coordinator.updates(for: query) { qualities.append(result.quality) }
        precondition(qualities == [0, 1])
        let unreachable = FixtureProvider(nil)
        let offline = NativeLyricsService(providers: [unreachable], cache: LyricsDiskCache(url: cacheURL))
        var restored: LyricsDocument?
        for try await result in offline.updates(for: query) { restored = result }
        precondition(restored?.quality == 1 && unreachable.calls == 0)
        // Refresh failing providers retains cached lyrics.
        for try await result in offline.updates(for: query, refresh: true) { restored = result }
        precondition(restored?.quality == 1 && unreachable.calls == 1)
        // Concurrent listeners share one set of provider calls.
        let sharedProvider = FixtureProvider(plain, delay: 20_000_000)
        let shared = NativeLyricsService(providers: [sharedProvider], cache: LyricsDiskCache(url: nil))
        let first = shared.updates(for: query), second = shared.updates(for: query)
        async let one: Void = consume(first)
        async let two: Void = consume(second)
        _ = try await (one, two)
        precondition(sharedProvider.calls == 1)
        let waiting = FixtureProvider(nil, delay: 10_000_000_000)
        let cancellable = NativeLyricsService(providers: [waiting], cache: LyricsDiskCache(url: nil))
        let consumer = Task { try await consume(cancellable.updates(for: query)) }
        try await Task.sleep(nanoseconds: 20_000_000)
        consumer.cancel()
        _ = try? await consumer.value
        try await Task.sleep(nanoseconds: 20_000_000)
        precondition(waiting.cancelled)
        if CommandLine.arguments.contains("--live") {
            let liveURL = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".json")
            defer { try? FileManager.default.removeItem(at: liveURL) }
            let live = NativeLyricsService(cache: LyricsDiskCache(url: liveURL))
            let liveQuery = LyricsQuery(video: video, duration: 172)
            var received = false
            for try await result in live.updates(for: liveQuery) {
                received = true
                print("Live native provider: \(result.source), artist: \(result.artist), title: \(result.title), sync quality: \(result.quality), lines: \(result.timedLines.count)")
            }
            precondition(received)
            let offlineLive = NativeLyricsService(providers: [], cache: LyricsDiskCache(url: liveURL))
            for try await result in offlineLive.updates(for: liveQuery) {
                precondition(!result.staticText.isEmpty)
                print("Live result reloaded from disk with all providers disabled")
            }
        }
        print("Passed: direct provider fixtures, matching, LRC timing, Genius HTML, 403 handling, static-to-timed upgrades, offline relaunch, refresh fallback, request sharing and cancellation.")
    }
    @MainActor static func consume(_ stream: AsyncThrowingStream<LyricsDocument, Error>) async throws {
        for try await _ in stream {}
    }
}

import Foundation

@MainActor
protocol LyricsProvider {
    var name: String { get }
    func fetch(_ query: LyricsQuery) async throws -> LyricsDocument?
}

@MainActor
struct LyricsHTTP {
    let session: URLSession
    func get(_ endpoint: String, parameters: [String: String] = [:], html: Bool = false) async throws -> Data {
        guard var url = URLComponents(string: endpoint), url.scheme == "https" else { throw LyricsError.unavailable }
        if !parameters.isEmpty { url.queryItems = parameters.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) } }
        var request = URLRequest(url: url.url!)
        request.timeoutInterval = 12
        request.setValue("Muso/1.0 (https://github.com/NiWong03/Muso)", forHTTPHeaderField: "User-Agent")
        request.setValue(html ? "text/html" : "application/json", forHTTPHeaderField: "Accept")
        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        guard let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode) else { throw LyricsError.unavailable }
        guard data.count <= 4_000_000 else { throw LyricsError.unavailable }
        return data
    }
}

enum LyricsMatching {
    static func normalized(_ value: String) -> String {
        value.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .replacingOccurrences(of: "[^\\p{L}\\p{N}]+", with: " ", options: .regularExpression)
            .split(separator: " ").joined(separator: " ")
    }
    static func score(artist: String, title: String, duration: Double?, query: LyricsQuery) -> Double? {
        let a = normalized(artist), b = normalized(query.artist)
        let t = normalized(title), u = normalized(query.song)
        guard !a.isEmpty, !b.isEmpty, !t.isEmpty, !u.isEmpty else { return nil }
        let artistWords = Set(a.split(separator: " ")), queryWords = Set(b.split(separator: " "))
        guard a == b || artistWords.isSubset(of: queryWords) || queryWords.isSubset(of: artistWords) else { return nil }
        let versions = Set(["live", "remix", "acoustic", "instrumental", "karaoke", "cover", "slowed", "sped"])
        guard Set(t.split(separator: " ").map(String.init)).intersection(versions) == Set(u.split(separator: " ").map(String.init)).intersection(versions) else { return nil }
        let left = Set(t.split(separator: " ")), right = Set(u.split(separator: " "))
        let similarity = Double(left.intersection(right).count) / Double(max(left.count, right.count))
        guard t == u || (min(left.count, right.count) >= 3 && similarity >= 0.8) else { return nil }
        var score = (a == b ? 10.0 : 7.0) + (t == u ? 10 : similarity * 8)
        if let expected = query.duration, let duration, duration > 0 {
            let delta = abs(expected - duration)
            guard delta <= max(12, expected * 0.08) else { return nil }
            score += max(0, 5 - delta)
        }
        return score
    }
}

enum LRCParser {
    static func parse(_ text: String, duration: Double? = nil) -> [TimedLyricLine] {
        let stamp = try! NSRegularExpression(pattern: #"\[(\d+):(\d{1,2})(?:[.:](\d{1,3}))?\]"#)
        let offsetRegex = try! NSRegularExpression(pattern: #"(?i)\[offset:([+-]?\d+)\]"#)
        let ns = text as NSString
        let offset = offsetRegex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length))
            .flatMap { Double(ns.substring(with: $0.range(at: 1))) } ?? 0
        var rows: [(Double, String)] = []
        for raw in text.components(separatedBy: .newlines) {
            let line = raw as NSString
            let matches = stamp.matches(in: raw, range: NSRange(location: 0, length: line.length))
            guard let last = matches.last else { continue }
            let content = line.substring(from: NSMaxRange(last.range)).trimmingCharacters(in: .whitespaces)
            for match in matches {
                let minutes = Double(line.substring(with: match.range(at: 1))) ?? 0
                let seconds = Double(line.substring(with: match.range(at: 2))) ?? 0
                let fraction = match.range(at: 3).location == NSNotFound ? "" : line.substring(with: match.range(at: 3))
                let milliseconds = (minutes * 60 + seconds) * 1000 + (Double("0." + fraction) ?? 0) * 1000 + offset
                rows.append((max(0, milliseconds), content))
            }
        }
        rows.sort { $0.0 < $1.0 }
        return rows.enumerated().map { index, row in
            let end = rows.dropFirst(index + 1).first(where: { $0.0 > row.0 })?.0 ?? duration.map { $0 * 1000 }
            return TimedLyricLine(text: row.1, startTime: row.0, endTime: end, words: nil)
        }
    }
}

@MainActor
struct LRCLIBProvider: LyricsProvider {
    let name = "lrclib"
    let http: LyricsHTTP
    struct Track: Decodable {
        let trackName: String
        let artistName: String
        let duration: Double?
        let plainLyrics: String?
        let syncedLyrics: String?
        let instrumental: Bool?
    }
    func fetch(_ query: LyricsQuery) async throws -> LyricsDocument? {
        let data = try await http.get("https://lrclib.net/api/search", parameters: ["track_name": query.song, "artist_name": query.artist])
        let candidates = try JSONDecoder().decode([Track].self, from: data)
        let ranked = candidates.compactMap { track -> (Track, Double)? in
            guard track.instrumental != true, (!((track.plainLyrics ?? "").isEmpty) || !((track.syncedLyrics ?? "").isEmpty)),
                  let score = LyricsMatching.score(artist: track.artistName, title: track.trackName, duration: track.duration, query: query) else { return nil }
            return (track, score + ((track.syncedLyrics ?? "").isEmpty ? 0 : 0.1))
        }
        guard let track = ranked.max(by: { $0.1 < $1.1 })?.0 else { return nil }
        let lines = LRCParser.parse(track.syncedLyrics ?? "", duration: track.duration ?? query.duration)
        return LyricsDocument(source: name, artist: track.artistName, title: track.trackName,
                              lyrics: (track.plainLyrics ?? "").isEmpty ? lines.map(\.text).joined(separator: "\n") : track.plainLyrics!, timedLines: lines)
    }
}

@MainActor
struct LrcmuxProvider: LyricsProvider {
    let name = "lrcmux"
    let http: LyricsHTTP
    private struct Response: Decodable {
        struct Track: Decodable { let artist: String?; let title: String?; let duration: Double? }
        struct Line: Decodable { let text: String; let start: Double?; let end: Double?; let words: [TimedLyricWord]? }
        let track: Track?
        let lines: [Line]
    }
    func fetch(_ query: LyricsQuery) async throws -> LyricsDocument? {
        // Retry at line-level when a track has no word-level result.
        for level in ["word", "line"] {
            try Task.checkCancellation()
            do {
                var parameters = ["artist": query.artist, "title": query.song, "format": "json", "level": level]
                if let duration = query.duration { parameters["duration"] = String(Int(duration.rounded())) }
                let data = try await http.get("https://api.lrcmux.dev/get", parameters: parameters)
                let result = try JSONDecoder().decode(Response.self, from: data)
                let artist = result.track?.artist ?? query.artist, title = result.track?.title ?? query.song
                guard LyricsMatching.score(artist: artist, title: title, duration: result.track?.duration, query: query) != nil else { continue }
                let text = result.lines.map(\.text).joined(separator: "\n")
                guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
                let lines = result.lines.compactMap { line -> TimedLyricLine? in
                    guard let start = line.start, start.isFinite, start >= 0 else { return nil }
                    return TimedLyricLine(text: line.text, startTime: start, endTime: line.end,
                                          words: line.words?.filter { $0.start.isFinite && $0.end.isFinite && $0.end > $0.start })
                }
                return LyricsDocument(source: name, artist: artist, title: title, lyrics: text, timedLines: lines)
            } catch { try Task.checkCancellation() }
        }
        return nil
    }
}

/// The public Genius search and HTML extraction approach used by Lyrica.
@MainActor
struct GeniusProvider: LyricsProvider {
    let name = "genius"
    let http: LyricsHTTP
    func fetch(_ query: LyricsQuery) async throws -> LyricsDocument? {
        let data = try await http.get("https://genius.com/api/search/multi", parameters: ["q": query.song + " " + query.artist])
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let response = json?["response"] as? [String: Any]
        let sections = response?["sections"] as? [[String: Any]] ?? []
        let hits = sections.filter { $0["type"] as? String == "song" }.flatMap { $0["hits"] as? [[String: Any]] ?? [] }
        let ranked = hits.compactMap { hit -> (String, String, String, Double)? in
            guard let result = hit["result"] as? [String: Any], let title = result["title"] as? String,
                  let artist = (result["primary_artist"] as? [String: Any])?["name"] as? String,
                  let address = result["url"] as? String, let url = URL(string: address),
                  url.scheme == "https", ["genius.com", "www.genius.com"].contains(url.host?.lowercased() ?? ""),
                  let score = LyricsMatching.score(artist: artist, title: title, duration: nil, query: query) else { return nil }
            return (address, artist, title, score)
        }
        guard let best = ranked.max(by: { $0.3 < $1.3 }) else { return nil }
        let page = try await http.get(best.0, html: true)
        guard let html = String(data: page, encoding: .utf8) else { return nil }
        let text = GeniusHTML.lyrics(in: html)
        guard !text.isEmpty else { return nil }
        return LyricsDocument(source: name, artist: best.1, title: best.2, lyrics: text)
    }
}

/// Tokenize tags rather than stopping at the first nested closing div.
enum GeniusHTML {
    static func lyrics(in html: String) -> String {
        let regex = try! NSRegularExpression(pattern: #"(?is)<[^>]+>|[^<]+"#)
        let ns = html as NSString
        var depth = 0, excludedDepth = 0
        var parts: [String] = []
        for match in regex.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
            let token = ns.substring(with: match.range)
            if token.hasPrefix("<") {
                let tag = token.lowercased()
                if tag.hasPrefix("<div"), tag.range(of: #"data-lyrics-container\s*=\s*["']true["']"#, options: .regularExpression) != nil {
                    if depth == 0 { parts.append("\n") }; depth += 1
                } else if depth > 0 {
                    let closing = tag.hasPrefix("</")
                    let void = tag.range(of: #"^<(?:area|base|br|col|embed|hr|img|input|link|meta|param|source|track|wbr)(?:\s|/|>)"#, options: .regularExpression) != nil || tag.hasSuffix("/>")
                    if !closing && !void {
                        depth += 1
                        if excludedDepth == 0 && (tag.contains("data-exclude-from-selection") || tag.hasPrefix("<script") || tag.hasPrefix("<style")) { excludedDepth = depth }
                    }
                    if tag.hasPrefix("<br") && excludedDepth == 0 { parts.append("\n") }
                    if closing {
                        if excludedDepth == depth { excludedDepth = 0 }
                        depth -= 1
                    }
                }
            } else if depth > 0 && excludedDepth == 0 {
                parts.append(token.decodingHTMLEntities)
            }
        }
        return parts.joined().trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

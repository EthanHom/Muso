import Foundation

struct LyricsQuery: Hashable, Codable {
    let artist: String
    let song: String
    let duration: Double?
    let videoID: String

    init(video: MusicVideo, duration: Double? = nil) {
        self.videoID = video.id
        self.duration = duration.flatMap { $0.isFinite && $0 > 0 ? $0 : nil }
        var title = video.title.replacingOccurrences(
            of: #"(?i)[\(\[]\s*(?:official\s*(?:music\s*)?(?:video|audio)?|lyrics?(?:\s+video)?|visualizer|hd|4k)\s*[\)\]]"#,
            with: "", options: .regularExpression)
        var credit = video.channelTitle.replacingOccurrences(of: #"(?i)(\s*-\s*topic|vevo|\s+official)$"#, with: "", options: .regularExpression)
        if let separator = title.range(of: " - ") ?? title.range(of: " – ") {
            credit = String(title[..<separator.lowerBound])
            title = String(title[separator.upperBound...])
        }
        title = title.replacingOccurrences(of: #"(?i)\s*[-–]\s*(?:official\s+)?(?:music\s+video|video|audio|lyrics?)$"#, with: "", options: .regularExpression)
        let cleanedArtist = credit.trimmingCharacters(in: .whitespacesAndNewlines)
        artist = ["youtube", "youtube music", "unknown", "unknown artist"].contains(cleanedArtist.lowercased()) ? "" : cleanedArtist
        song = title.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.videoID == rhs.videoID && lhs.artist == rhs.artist && lhs.song == rhs.song
    }
    func hash(into hasher: inout Hasher) {
        hasher.combine(videoID); hasher.combine(artist); hasher.combine(song)
    }

}

struct TimedLyricWord: Codable {
    let word: String
    let start: Double
    let end: Double
    enum CodingKeys: String, CodingKey { case word, text, start, end }
    init(word: String, start: Double, end: Double) { self.word = word; self.start = start; self.end = end }
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        word = try values.decodeIfPresent(String.self, forKey: .word) ?? values.decode(String.self, forKey: .text)
        start = try values.decode(Double.self, forKey: .start)
        end = try values.decode(Double.self, forKey: .end)
    }
    func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(word, forKey: .word)
        try values.encode(start, forKey: .start)
        try values.encode(end, forKey: .end)
    }
}

struct TimedLyricLine: Codable {
    let text: String
    let startTime: Double
    let endTime: Double?
    let words: [TimedLyricWord]?
    enum CodingKeys: String, CodingKey {
        case text, words
        case startTime = "start_time", endTime = "end_time"
    }
}

struct LyricsDocument: Codable {
    let source: String
    let artist: String
    let title: String
    let lyrics: String
    let hasTimestamps: Bool
    let timedLines: [TimedLyricLine]
    enum CodingKeys: String, CodingKey {
        case source, artist, title, lyrics, hasTimestamps
        case timedLines = "timed_lyrics"
    }
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        source = try values.decode(String.self, forKey: .source)
        artist = try values.decode(String.self, forKey: .artist)
        title = try values.decode(String.self, forKey: .title)
        lyrics = try values.decodeIfPresent(String.self, forKey: .lyrics) ?? ""
        hasTimestamps = try values.decodeIfPresent(Bool.self, forKey: .hasTimestamps) ?? false
        let lines = (try? values.decode([TimedLyricLine].self, forKey: .timedLines)) ?? []
        timedLines = hasTimestamps ? lines.filter { $0.startTime.isFinite && $0.startTime >= 0 }
            .sorted { $0.startTime < $1.startTime } : []
    }
    init(source: String, artist: String, title: String, lyrics: String, timedLines: [TimedLyricLine] = []) {
        self.source = source; self.artist = artist; self.title = title; self.lyrics = lyrics
        self.timedLines = timedLines.sorted { $0.startTime < $1.startTime }
        hasTimestamps = !timedLines.isEmpty
    }
    var quality: Int {
        timedLines.contains { !($0.words ?? []).isEmpty } ? 2 : (timedLines.isEmpty ? 0 : 1)
    }
    var staticText: String { lyrics.isEmpty ? timedLines.map(\.text).joined(separator: "\n") : lyrics }

    func activeLine(at seconds: Double) -> Int? {
        guard seconds.isFinite else { return nil }
        let milliseconds = seconds * 1000
        guard let index = timedLines.lastIndex(where: { $0.startTime <= milliseconds }) else { return nil }
        if let end = timedLines[index].endTime, end > timedLines[index].startTime, milliseconds >= end { return nil }
        return index
    }
}

enum LyricsError: LocalizedError {
    case missingTrack, unavailable, server(Int)
    var errorDescription: String? {
        switch self {
        case .missingTrack: return "This track is missing its artist or title."
        case .unavailable: return "No lyrics found for this track."
        case .server(let code): return "The lyrics provider returned an error (\(code))."
        }
    }
}

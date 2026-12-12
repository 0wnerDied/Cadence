// Adapted from Lyricify Lyrics Helper's LRCLIB search workflow. Cadence
// keeps title and artist separate and checks duration before decoding.
import Foundation
import Yams

enum LRCLIB {
  private struct Match: Decodable {
    let trackName: String
    let artistName: String
    let albumName: String?
    let duration: Double
    let syncedLyrics: String?
    let hasWordSync: Bool?
    let lyricsfile: String?
  }

  static func request(for track: Track) -> URLRequest? {
    let artist = track.artistLink?.title ?? track.artist
    guard !artist.isEmpty, !track.title.isEmpty,
      var parts = URLComponents(string: "https://lrclib.net/api/search")
    else { return nil }
    parts.queryItems = [
      URLQueryItem(name: "track_name", value: track.title),
      URLQueryItem(name: "artist_name", value: artist),
    ]
    parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(
      of: "+", with: "%2B")
    guard let url = parts.url else { return nil }
    var request = URLRequest(url: url, timeoutInterval: 8)
    request.setValue(
      "Cadence (https://github.com/0wnerDied/Cadence)", forHTTPHeaderField: "User-Agent")
    return request
  }

  static func match(_ data: Data, track: Track, duration: Double) throws -> TimedLyrics? {
    let matches = try JSONDecoder().decode([Match].self, from: data)
    let artist = track.artistLink?.title ?? track.artist
    let candidates = matches.prefix(32).filter {
      $0.trackName.caseInsensitiveCompare(track.title) == .orderedSame
        && ($0.artistName.caseInsensitiveCompare(track.artist) == .orderedSame
          || $0.artistName.caseInsensitiveCompare(artist) == .orderedSame)
        && abs($0.duration - duration) <= 2
    }.sorted { lhs, rhs in
      if let album = track.album, (lhs.albumName == album) != (rhs.albumName == album) {
        return lhs.albumName == album
      }
      if (lhs.hasWordSync == true) != (rhs.hasWordSync == true) { return lhs.hasWordSync == true }
      return abs(lhs.duration - duration) < abs(rhs.duration - duration)
    }
    for match in candidates {
      try Task.checkCancellation()
      if match.hasWordSync == true, let raw = match.lyricsfile, raw.utf8.count <= 512 * 1024,
        let file = try? YAMLDecoder().decode(LyricsFile.self, from: raw),
        let timed = TimedLyrics(file.lines.compactMap(\.cue))
      {
        return timed
      }
      if let lrc = match.syncedLyrics, let lyrics = TimedLyrics.parse(lrc) { return lyrics }
    }
    return nil
  }
}

private struct LyricsFile: Decodable {
  struct Segment: Decodable {
    enum CodingKeys: String, CodingKey {
      case text
      case startMS = "start_ms"
    }

    let text: String
    let startMS: Int?
  }

  struct Row: Decodable {
    enum CodingKeys: String, CodingKey {
      case text, words
      case startMS = "start_ms"
      case endMS = "end_ms"
    }

    let text: String
    let startMS: Int?
    let endMS: Int?
    let words: [Segment]?

    var cue: TimedLyrics.Line? {
      guard let startMS, !text.isEmpty, text.utf8.count <= 4096 else { return nil }
      var line = TimedLyrics.Line(
        start: Double(startMS) / 1000,
        end: endMS.map { Double($0) / 1000 }, text: text)
      guard let words, !words.isEmpty, words.count <= 512 else { return line }
      // Reuse the original spacing and punctuation. Fall back to the
      // complete line when the transcription and word ranges disagree.
      var pending = text[...]
      var parts: [TimedLyrics.Word] = []
      for word in words {
        guard let ms = word.startMS, !word.text.isEmpty,
          let range = pending.range(of: word.text),
          Double(ms) / 1000 >= (parts.last?.start ?? line.start),
          Double(ms) / 1000 <= (line.end ?? .infinity)
        else { return line }
        parts.append(.init(start: Double(ms) / 1000, text: String(pending[..<range.upperBound])))
        pending = pending[range.upperBound...]
      }
      if let last = parts.popLast() {
        parts.append(.init(start: last.start, text: last.text + pending))
      }
      line.words = parts
      return line
    }
  }
  let lines: [Row]
}

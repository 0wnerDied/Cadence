import Foundation

public enum Lyrics: Sendable {
  case plain(String)
  case synced(TimedLyrics)
}

public struct TimedLyrics: Sendable {
  public struct Word: Sendable {
    public let start: Double
    public let text: String
  }

  public struct Line: Sendable {
    public let start: Double
    public let end: Double?
    public let text: String
    public internal(set) var words: [Word] = []
  }

  public let lines: [Line]

  init?(_ lines: [Line]) {
    guard !lines.isEmpty, lines.count <= 4096 else { return nil }
    let valid = lines.filter {
      !$0.text.isEmpty && $0.text.utf8.count <= 4096 && (0...86400).contains($0.start)
        && ($0.end ?? .infinity) > $0.start
    }
    guard !valid.isEmpty else { return nil }
    self.lines = valid.sorted { $0.start < $1.start }
  }

  // Keep the nearest line on screen during instrumental breaks.
  public struct Position: Equatable, Sendable {
    public let anchor: Int
    public let active: Int?
    public let nextChange: Double
  }

  public func position(at seconds: Double) -> Position {
    var low = 0
    var high = lines.count
    while low < high {
      let middle = low + (high - low) / 2
      if lines[middle].start <= seconds { low = middle + 1 } else { high = middle }
    }
    let anchor = max(0, low - 1)
    let active = low > 0 && seconds < (lines[anchor].end ?? .infinity)
    let next = low < lines.count ? lines[low].start : .infinity
    let end = active ? lines[anchor].end : nil
    return Position(
      anchor: anchor, active: active ? anchor : nil, nextChange: min(end ?? next, next))
  }

  static func youtube(_ response: Node) -> TimedLyrics? {
    let model = response["contents"]["elementRenderer"]["newElement"]["type"]["componentType"][
      "model"]
    let rows = model["timedLyricsModel"]["lyricsData"]["timedLyricsData"].items
    let lines = rows.compactMap { row -> Line? in
      guard let text = row["lyricLine"].string,
        let start = row["cueRange"]["startTimeMilliseconds"].string.flatMap(Int.init)
      else { return nil }
      let end = row["cueRange"]["endTimeMilliseconds"].string.flatMap(Int.init)
      return Line(start: Double(start) / 1000, end: end.map { Double($0) / 1000 }, text: text)
    }
    return lines.count == rows.count ? TimedLyrics(lines) : nil
  }
}

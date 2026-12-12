// Swift adaptation of Lyricify Lyrics Helper's Lines, Syllable and LRC
// parsers by XY Wang. See Resources/Licenses for changes and licensing.
import Foundation

extension TimedLyrics {
  public static func readFile(at url: URL) async throws -> TimedLyrics {
    let file = try FileHandle(forReadingFrom: url)
    defer { try? file.close() }
    guard let data = try file.read(upToCount: 1_048_577), data.count <= 1_048_576,
      let raw = String(data: data, encoding: .utf8), let lyrics = parse(raw)
    else { throw MusicError.unavailable(String(localized: "No valid lyric timestamps.")) }
    return lyrics
  }

  static func parse(_ raw: String) -> TimedLyrics? {
    guard raw.utf8.count <= 1_048_576 else { return nil }
    let rows = raw.trimmingCharacters(in: CharacterSet(charactersIn: "\u{feff}"))
      .split(whereSeparator: \.isNewline)
    let offset =
      rows.first { $0.hasPrefix("[offset:") && $0.last == "]" }
      .flatMap { Int($0.dropFirst(8).dropLast()) } ?? 0
    let shift = Double(offset) / 1000
    var result: [Line] = []
    for rawLine in rows {
      guard result.count <= 4096 else { return nil }
      guard rawLine.utf8.count <= 4096 else { continue }
      var row = rawLine[...]
      var stamps: [Double] = []
      var lineFormat = false
      while row.first == "[", let close = row.firstIndex(of: "]") {
        let tag = row[..<close].dropFirst()
        row = row[row.index(after: close)...]
        if let pair = milliseconds(tag) {
          lineFormat = true
          result.append(Line(start: max(0, pair.0 - shift), end: pair.1 - shift, text: String(row)))
          break
        }
        if let property = Int(tag), (0...8).contains(property) { break }
        guard let stamp = timestamp(tag), stamps.count < 32 else { break }
        stamps.append(max(0, stamp - shift))
      }
      if lineFormat { continue }
      if !stamps.isEmpty {
        let text = row.trimmingCharacters(in: .whitespaces)
        if !text.isEmpty {
          for stamp in stamps { result.append(Line(start: stamp, end: nil, text: text)) }
        }
      } else if row.last == ")", let line = syllables(row, shift: shift) {
        result.append(line)
      }
    }
    return TimedLyrics(result)
  }

  private static func timestamp(_ value: Substring) -> Double? {
    let fields = value.split(separator: ":", omittingEmptySubsequences: false)
    guard fields.count == 2, let minute = Int(fields[0]), (0...1440).contains(minute),
      let second = Double(fields[1]), (0..<60).contains(second)
    else { return nil }
    return Double(minute * 60) + second
  }

  private static func milliseconds(_ value: Substring) -> (Double, Double)? {
    let pair = value.split(separator: ",", omittingEmptySubsequences: false)
    guard pair.count == 2, let a = Int(pair[0]), let b = Int(pair[1]),
      (0...86_400_000).contains(a), (0...86_400_000).contains(b)
    else { return nil }
    return (Double(a) / 1000, Double(b) / 1000)
  }

  private static func syllables(_ row: Substring, shift: Double) -> Line? {
    var words: [Word] = []
    var start = row.startIndex
    var end = 0.0
    for i in row.indices where row[i] == ")" {
      guard let open = row[start..<i].lastIndex(of: "("),
        let (time, length) = milliseconds(row[row.index(after: open)..<i])
      else { continue }
      let text = String(row[start..<open])
      let position = max(0, time - shift)
      guard words.count < 512, position >= (words.last?.start ?? 0) else { return nil }
      words.append(Word(start: position, text: text))
      start = row.index(after: i)
      end = time + length - shift
    }
    guard let first = words.first, start == row.endIndex else { return nil }
    return Line(start: first.start, end: end, text: words.map(\.text).joined(), words: words)
  }
}

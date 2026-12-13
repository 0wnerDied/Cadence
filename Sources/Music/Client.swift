import Foundation

public final class MusicClient: Sendable {
  private let session: URLSession
  private let language: String?
  private static let music = "https://music.youtube.com"

  public init() {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.timeoutIntervalForRequest = 18
    configuration.timeoutIntervalForResource = 40
    configuration.httpCookieStorage = nil
    session = URLSession(configuration: configuration)
    let locale = Locale(identifier: Locale.preferredLanguages.first ?? Locale.current.identifier)
    let code = locale.language.languageCode?.identifier
    if code == "zh" {
      language = locale.language.script?.identifier == "Hant" ? "zh-TW" : "zh-CN"
    } else {
      language = code
    }
  }

  public func load(_ request: Request, continuation: Cursor? = nil) async throws -> Page {
    let operation: String
    var body: [String: String] = [:]
    var parent: CollectionLink?
    switch request {
    case .radio(let track):
      let fields =
        continuation.map { ["continuation": $0.token] } ?? [
          "videoId": track.id, "playlistId": "RDAMVM" + track.id,
        ]
      let root = try await post("next", fields: fields, visitor: continuation?.visitor)
      return try WatchNext.radio(root, cursor: continuation)
    case .related(let track):
      operation = "browse"
      if continuation == nil {
        guard let id = try await tab(for: track, prefix: "MPTR") else {
          throw MusicError.unavailable(String(interface: "No related music available."))
        }
        body["browseId"] = id
      }
    case .browse(let browse):
      operation = "browse"
      body["browseId"] = browse.id
      body["params"] = browse.params
    case .collection(let link):
      operation = "browse"
      parent = link
      body["browseId"] = link.browse.id
      body["params"] = link.browse.params
    case .search(let query, let filter):
      operation = "search"
      body = ["query": query, "params": filter.params]
    }
    if let continuation {
      body = ["continuation": continuation.token]
    }
    let root = try await post(operation, fields: body, visitor: continuation?.visitor)
    return try Catalog.page(root, parent: parent, cursor: continuation)
  }

  public func suggestions(for input: String) async throws -> [String] {
    let input = input.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !input.isEmpty, input.utf8.count <= 512 else { return [] }
    let root = try await post("music/get_search_suggestions", fields: ["input": input])
    var result: [String] = []
    for section in root["contents"].items {
      let shelves = section["sectionListRenderer"]["contents"].items
      for shelf in shelves.isEmpty ? [section] : shelves {
        for row in shelf.first("musicShelfRenderer", "searchSuggestionsSectionRenderer")["contents"]
          .items
        {
          let item = row["searchSuggestionRenderer"]
          guard
            let text = item["navigationEndpoint"]["searchEndpoint"]["query"].string
              ?? item["suggestion"].text,
            text.utf8.count <= 512, !result.contains(text)
          else { continue }
          result.append(text)
          if result.count == 7 { return result }
        }
      }
    }
    return result
  }

  private func tab(for track: Track, prefix: String) async throws -> String? {
    let root = try await post("next", fields: ["videoId": track.id])
    let tabs = WatchNext.tabs(root)
    let ids = tabs.items.compactMap {
      $0["tabRenderer"]["endpoint"]["browseEndpoint"]["browseId"].string
    }
    return ids.first(where: { $0.hasPrefix(prefix) })
  }

  public func lyrics(for track: Track) async throws -> Lyrics? {
    guard let id = try await tab(for: track, prefix: "MPLY") else { return nil }
    let lyrics = try await post("browse", fields: ["browseId": id])
    if let synced = TimedLyrics.youtube(lyrics) { return .synced(synced) }
    let sections = lyrics["contents"]["sectionListRenderer"]["contents"]
    return sections.items.compactMap {
      $0["musicDescriptionShelfRenderer"]["description"].text
    }.first.map(Lyrics.plain)
  }

  public func matchedLyrics(for track: Track, duration: Double) async throws -> TimedLyrics? {
    guard duration.isFinite, duration > 0, let request = LRCLIB.request(for: track)
    else { return nil }
    let data = try await download(request, limit: 4 * 1024 * 1024)
    return try LRCLIB.match(data, track: track, duration: duration)
  }

  private func post(_ operation: String, fields: [String: String], visitor: String? = nil)
    async throws -> Node
  {
    try Task.checkCancellation()
    let origin = Self.music
    guard let url = URL(string: "\(origin)/youtubei/v1/\(operation)?prettyPrint=false")
    else { throw MusicError.invalidResponse }
    var client = ["clientName": "WEB_REMIX", "clientVersion": "1.20260707.12.00"]
    client["hl"] = language
    client["visitorData"] = visitor
    var body: [String: Any] = fields
    body["context"] = ["client": client]
    var request = URLRequest(url: url)
    request.httpMethod = "POST"
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.setValue(origin, forHTTPHeaderField: "Origin")
    request.httpBody = try JSONSerialization.data(withJSONObject: body)
    let root = try Node(data: await download(request, limit: 16 * 1024 * 1024))
    try Task.checkCancellation()
    return root
  }

  private func download(_ request: URLRequest, limit: Int) async throws -> Data {
    let (file, response) = try await session.download(for: request)
    defer { try? FileManager.default.removeItem(at: file) }
    try Task.checkCancellation()
    guard let http = response as? HTTPURLResponse else { throw MusicError.invalidResponse }
    guard (200..<300).contains(http.statusCode) else { throw MusicError.http(http.statusCode) }
    let size = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize
    guard let size, size <= limit else { throw MusicError.tooLarge }
    return try Data(contentsOf: file, options: .mappedIfSafe)
  }
}

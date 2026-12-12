import Foundation

enum WatchNext {
  static func tabs(_ root: Node) -> Node {
    root["contents"]["singleColumnMusicWatchNextResultsRenderer"]["tabbedRenderer"][
      "watchNextTabbedResultsRenderer"]["tabs"]
  }

  static func radio(_ root: Node, cursor: Cursor?) throws -> Page {
    let panel =
      cursor == nil
      ? tabs(root)[0]["tabRenderer"]["content"]["musicQueueRenderer"]["content"][
        "playlistPanelRenderer"]
      : root["continuationContents"]["playlistPanelContinuation"]
    guard panel.exists else { throw MusicError.invalidResponse }
    var ids = Set<String>()
    let tracks = panel["contents"].items.compactMap { row -> Track? in
      let video = row["playlistPanelVideoRenderer"]
      guard let song = track(video), ids.insert(song.id).inserted else { return nil }
      return song
    }
    let token = panel["continuations"][0]["nextRadioContinuationData"]["continuation"].string
    let visitor = cursor?.visitor ?? root["responseContext"]["visitorData"].string
    let next = token.flatMap { $0 == cursor?.token ? nil : Cursor(token: $0, visitor: visitor) }
    let shelf = Shelf(title: "", content: .tracks(tracks), more: nil, songList: true)
    return Page(
      moods: [], shelves: tracks.isEmpty ? [] : [shelf], continuation: tracks.isEmpty ? nil : next,
      artwork: nil, subtitle: nil)
  }

  private static func track(_ row: Node) -> Track? {
    guard let id = row["videoId"].string, id.utf8.count == 11,
      id.utf8.allSatisfy({ $0.isVideoIDByte }),
      let title = row["title"].text
    else { return nil }
    let artwork = row["thumbnail"]["thumbnails"].items.reversed().lazy.compactMap {
      $0["url"].string.flatMap(CollectionLink.artworkURL)
    }.first
    let byline = row["shortBylineText"].text ?? ""
    let runs = row["longBylineText"]["runs"].items
    func link(_ prefix: String) -> CollectionLink? {
      guard let run = runs.first(where: { $0.endpoint?.id.hasPrefix(prefix) == true }),
        let target = run.endpoint, let name = run["text"].string
      else { return nil }
      let album = prefix == "MPRE"
      return CollectionLink(
        browse: target, title: name, subtitle: album ? byline : "", artwork: album ? artwork : nil)
    }
    let album = link("MPRE")
    return Track(
      id: id, title: title, artist: byline, album: album?.title, artwork: artwork,
      duration: row["lengthText"].text.flatMap(Catalog.seconds), artistLink: link("UC"),
      albumLink: album)
  }
}

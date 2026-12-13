import Foundation

// Keep renderer-specific fields local to the request that decoded them.
struct Node {
  // Keep Foundation containers intact when walking deeply nested renderers.
  private let value: Any?

  private init(_ value: Any?) { self.value = value }

  init(string: String) { value = string }

  init(data: Data) throws {
    guard let json = try? JSONSerialization.jsonObject(with: data) as? NSDictionary else {
      throw MusicError.invalidResponse
    }
    value = json
  }

  subscript(key: String) -> Node { Node((value as? NSDictionary)?[key]) }
  subscript(index: Int) -> Node {
    guard let array = value as? NSArray, index >= 0, index < array.count else { return Node(nil) }
    return Node(array[index])
  }

  var exists: Bool { value != nil && !(value is NSNull) }
  var items: [Node] { (value as? NSArray)?.map(Node.init) ?? [] }
  var string: String? {
    guard let string = value as? String, !string.isEmpty else { return nil }
    return string
  }
  var text: String? {
    let text = self["runs"].items.compactMap { $0["text"].string }.joined()
    return text.isEmpty ? self["simpleText"].string : text
  }

  func httpsURL(domains: [String]) -> URL? {
    guard let string, let url = URL(string: string), url.scheme == "https",
      let host = url.host()?.lowercased(), url.user == nil, url.password == nil,
      url.port == nil || url.port == 443,
      domains.contains(where: { host == $0 || host.hasSuffix("." + $0) })
    else { return nil }
    return url
  }

  func first(_ keys: String...) -> Node {
    for key in keys {
      let child = self[key]
      if child.exists { return child }
    }
    return Node(nil)
  }
}

extension Node {
  fileprivate var image: URL? {
    let renderer = first("thumbnailRenderer", "thumbnail")
    let image = renderer.first("musicThumbnailRenderer", "croppedSquareThumbnailRenderer")
    for size in image["thumbnail"]["thumbnails"].items.reversed() {
      if let url = size["url"].string.flatMap(CollectionLink.artworkURL) {
        return url
      }
    }
    return nil
  }

  var endpoint: Browse? {
    self["navigationEndpoint"].browse
  }

  fileprivate var browse: Browse? {
    let node = self["browseEndpoint"]
    guard let id = node["browseId"].string, !id.hasPrefix("FEmusic_library") else { return nil }
    return Browse(id, params: node["params"].string)
  }

  fileprivate var cursor: String? {
    self["continuations"][0]["nextContinuationData"]["continuation"].string
      ?? first("contents", "items", "continuationItems").items.last?["continuationItemRenderer"][
        "continuationEndpoint"][
        "continuationCommand"]["token"].string
  }

  fileprivate func column(_ index: Int) -> Node {
    self["flexColumns"][index]["musicResponsiveListItemFlexColumnRenderer"]["text"]
  }

  fileprivate var link: CollectionLink? {
    let titleNode = self["title"].exists ? self["title"] : column(0)
    guard let target = endpoint ?? titleNode["runs"][0].endpoint,
      let title = titleNode.text, !target.id.hasPrefix("FE")
    else { return nil }
    return CollectionLink(
      browse: target, title: title,
      subtitle: self["subtitle"].text ?? column(1).text ?? "", artwork: image)
  }
}

enum Catalog {
  static func page(_ root: Node, parent: CollectionLink? = nil, cursor: Cursor? = nil) throws
    -> Page
  {
    let continuation = cursor != nil
    let body = root["contents"].first(
      "twoColumnBrowseResultsRenderer", "singleColumnBrowseResultsRenderer",
      "tabbedSearchResultsRenderer")
    let tab = body["tabs"][0]["tabRenderer"]["content"]["sectionListRenderer"]
    let primary = tab.exists ? tab : root["contents"]["sectionListRenderer"]
    let secondary = body["secondaryContents"]["sectionListRenderer"]
    let header = primary["contents"][0]["musicResponsiveHeaderRenderer"]
    let artist = root["header"].first("musicImmersiveHeaderRenderer", "musicVisualHeaderRenderer")
    let artwork = header.image ?? parent?.artwork ?? artist.image
    let subtitle =
      header["straplineTextOne"].text ?? header["subtitle"].text
      ?? artist["monthlyListenerCount"].text
    let list = secondary.exists ? secondary : primary
    let more = root["continuationContents"]
    let nextList = more["sectionListContinuation"]
    let nextShelf = more.first(
      "musicShelfContinuation", "musicPlaylistShelfContinuation", "gridContinuation")
    var sections = (continuation ? nextList : list)["contents"].items
    if continuation && nextShelf.exists {
      sections = [more]
    }
    if continuation && sections.isEmpty {
      let action = root["onResponseReceivedActions"][0]["appendContinuationItemsAction"]
      if action.exists { sections = [root["onResponseReceivedActions"][0]] }
    }
    guard !sections.isEmpty || list.exists else { throw MusicError.invalidResponse }
    var shelves: [Shelf] = []
    var token = (continuation ? nextList : list).cursor
    for section in sections {
      let shelf = section.first(
        "musicCarouselShelfRenderer", "musicShelfRenderer", "musicPlaylistShelfRenderer",
        "musicShelfContinuation", "musicPlaylistShelfContinuation", "appendContinuationItemsAction",
        "gridRenderer", "gridContinuation")
      guard shelf.exists else { continue }
      let banner = shelf["header"]["musicCarouselShelfBasicHeaderRenderer"]
      let heading = banner["title"]
      if heading["runs"][0]["navigationEndpoint"]["browseEndpoint"]["browseId"].string?.hasPrefix(
        "FEmusic_library") == true
      {
        continue
      }
      let title =
        heading.text ?? shelf["title"].text ?? shelf["header"]["gridHeaderRenderer"]["title"].text
        ?? ""
      let target =
        shelf["bottomEndpoint"].browse ?? shelf["title"]["runs"][0].endpoint
        ?? heading["runs"][0].endpoint ?? banner["moreContentButton"]["buttonRenderer"].endpoint
      if sections.count == 1 { token = shelf.cursor ?? token }
      var tracks: [Track] = []
      var links: [CollectionLink] = []
      var navigation: [CollectionLink] = []
      for item in shelf.first("contents", "continuationItems", "items").items {
        let button = item["musicNavigationButtonRenderer"]
        if let browse = button["clickCommand"].browse, let name = button["buttonText"].text {
          navigation.append(CollectionLink(browse: browse, title: name, subtitle: "", artwork: nil))
          continue
        }
        if let next = item["continuationItemRenderer"]["continuationEndpoint"][
          "continuationCommand"]["token"].string
        {
          token = next
          continue
        }
        let row = item.first("musicResponsiveListItemRenderer", "musicTwoRowItemRenderer")
        if let track = track(row, parent: parent, artwork: artwork, artist: subtitle) {
          tracks.append(track)
        } else if let link = row.link {
          links.append(link)
        }
      }
      if !navigation.isEmpty {
        shelves.append(
          Shelf(title: title, content: .navigation(navigation), more: target, songList: false))
      }
      if !tracks.isEmpty {
        shelves.append(
          Shelf(
            title: title, content: .tracks(tracks), more: target,
            songList: section["musicShelfRenderer"].exists
              || section["musicPlaylistShelfRenderer"].exists))
      }
      if !links.isEmpty {
        shelves.append(
          Shelf(title: title, content: .collections(links), more: target, songList: false))
      }
    }
    let moods = list["header"]["chipCloudRenderer"]["chips"].items.compactMap {
      item -> CollectionLink? in
      let chip = item["chipCloudChipRenderer"]
      guard let browse = chip.endpoint, browse.params != nil, let name = chip["text"].text else {
        return nil
      }
      return CollectionLink(browse: browse, title: name, subtitle: "", artwork: nil)
    }
    let visitor = cursor?.visitor ?? root["responseContext"]["visitorData"].string
    let next = token.flatMap { $0 == cursor?.token ? nil : Cursor(token: $0, visitor: visitor) }
    return Page(
      moods: moods, shelves: shelves, continuation: next, artwork: artwork, subtitle: subtitle)
  }

  private static func track(_ row: Node, parent: CollectionLink?, artwork: URL?, artist: String?)
    -> Track?
  {
    let titleNode = row["title"].exists ? row["title"] : row.column(0)
    let watch = row["navigationEndpoint"]["watchEndpoint"]
    guard
      let id = row["playlistItemData"]["videoId"].string ?? watch["videoId"].string
        ?? titleNode["runs"][0]["navigationEndpoint"]["watchEndpoint"]["videoId"].string,
      id.utf8.count == 11, id.utf8.allSatisfy({ $0.isVideoIDByte }),
      let title = titleNode.text
    else { return nil }
    let detail = row["subtitle"].exists ? row["subtitle"] : row.column(1)
    let runs = detail["runs"].items
    let artists = runs.compactMap { run -> CollectionLink? in
      guard let target = run.endpoint, target.id.hasPrefix("UC"), let name = run["text"].string
      else { return nil }
      return CollectionLink(browse: target, title: name, subtitle: "", artwork: nil)
    }
    let byline = artists.map(\.title).joined(separator: ", ")
    let performer =
      byline.isEmpty ? runs.first?["text"].string ?? artist ?? parent?.title ?? "" : byline
    let cover = row.image ?? artwork
    let albumRun = (runs + row.column(2)["runs"].items + row.column(3)["runs"].items).first {
      $0.endpoint?.id.hasPrefix("MPRE") == true
    }
    var album: CollectionLink?
    if let browse = albumRun?.endpoint, let name = albumRun?["text"].string {
      album = CollectionLink(browse: browse, title: name, subtitle: performer, artwork: cover)
    } else if let parent, parent.browse.id.hasPrefix("MPRE") {
      album = parent
    }
    let time =
      row["fixedColumns"][0]["musicResponsiveListItemFixedColumnRenderer"]["text"].text
      ?? runs.last?["text"].string
    return Track(
      id: id, title: title, artist: performer, album: album?.title, artwork: cover,
      duration: time.flatMap(seconds), artistLink: artists.first, albumLink: album)
  }

  static func seconds(_ value: String) -> Int? {
    let parts = value.split(separator: ":", omittingEmptySubsequences: false)
    guard (2...3).contains(parts.count) else { return nil }
    var seconds = 0
    for (offset, part) in parts.enumerated() {
      guard part.count <= 3, let number = Int(part), number >= 0,
        offset == 0 || number < 60
      else { return nil }
      seconds = seconds * 60 + number
    }
    return seconds
  }
}

extension UInt8 {
  var isVideoIDByte: Bool {
    (48...57).contains(self) || (65...90).contains(self) || (97...122).contains(self) || self == 45
      || self == 95
  }
}

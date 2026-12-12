import Foundation

extension Shelf {
  // The home carousel may mix playable songs with links to collections.
  package static func recommendations(title: String, rows: [[String: String]]) -> [Shelf] {
    guard !title.isEmpty, title.utf8.count <= 2048 else { return [] }
    var songs: [Track] = []
    var collections: [CollectionLink] = []
    var tracks = Set<String>()
    var destinations = Set<Browse>()
    for row in rows.prefix(80) {
      guard let href = row["href"], href.utf8.count <= 4096,
        let url = URLComponents(string: href), url.scheme == "https",
        url.host == "music.youtube.com",
        url.user == nil, url.password == nil, url.port == nil,
        let name = row["title"], !name.isEmpty
      else { continue }
      let subtitle = row["subtitle"] ?? ""
      let image = row["image"]
      let path = url.path.split(separator: "/")
      let link: CollectionLink?
      switch url.path {
      case "/watch":
        guard let id = url.queryItems?.first(where: { $0.name == "v" })?.value,
          let track = Track.fromMusicPage(
            id: id, title: name, artist: subtitle, image: image,
            time: row["time"]), tracks.insert(id).inserted
        else { continue }
        songs.append(track)
        continue
      case "/playlist":
        guard let list = url.queryItems?.first(where: { $0.name == "list" })?.value, list != "LM"
        else { continue }
        link = CollectionLink.playlist(id: list, title: name, image: image)
      default:
        guard path.count == 2, path[0] == "channel" || path[0] == "browse" else { continue }
        link = CollectionLink.libraryItem(
          id: String(path[1]), title: name, subtitle: subtitle, image: image)
      }
      if let link, destinations.insert(link.browse).inserted { collections.append(link) }
    }
    var shelves: [Shelf] = []
    if !collections.isEmpty {
      shelves.append(
        Shelf(title: title, content: .collections(collections), more: nil, songList: false))
    }
    if !songs.isEmpty {
      shelves.append(Shelf(title: title, content: .tracks(songs), more: nil, songList: false))
    }
    return shelves
  }
}

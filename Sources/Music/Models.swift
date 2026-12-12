import Foundation

public struct Browse: Hashable, Codable, Sendable {
  public let id: String
  public let params: String?

  public init(_ id: String, params: String? = nil) {
    self.id = id
    self.params = params
  }
}

public struct CollectionLink: Hashable, Codable, Sendable {
  public let browse: Browse
  public let title: String
  public let subtitle: String
  public let artwork: URL?
  public var isArtist: Bool { browse.id.hasPrefix("UC") }
}

public struct Track: Identifiable, Hashable, Codable, Sendable {
  public let id: String
  public let title: String
  public let artist: String
  public let album: String?
  public let artwork: URL?
  public let duration: Int?
  public let artistLink: CollectionLink?
  public let albumLink: CollectionLink?

  public static func fromMusicPage(
    id: String, title: String, artist: String, image: String?, album: String? = nil,
    time: String? = nil
  ) -> Track? {
    guard id.utf8.count == 11, id.utf8.allSatisfy({ $0.isVideoIDByte }),
      !title.isEmpty, title.utf8.count <= 2048, artist.utf8.count <= 2048,
      (album?.utf8.count ?? 0) <= 2048
    else { return nil }
    return Track(
      id: id, title: title, artist: artist, album: album?.isEmpty == true ? nil : album,
      artwork: image.flatMap(CollectionLink.artworkURL), duration: time.flatMap(Catalog.seconds),
      artistLink: nil, albumLink: nil)
  }

  public var shareURL: URL? {
    var url = URLComponents(string: "https://music.youtube.com/watch")
    url?.queryItems = [URLQueryItem(name: "v", value: id)]
    return url?.url
  }
}

public enum Filter: CaseIterable, Sendable {
  case songs, albums, artists, playlists, videos, community

  var params: String {
    switch self {
    case .songs: "EgWKAQIIAWoKEAkQBRAKEAMQBA%3D%3D"
    case .albums: "EgWKAQIYAWoKEAkQChAFEAMQBA%3D%3D"
    case .artists: "EgWKAQIgAWoKEAkQChAFEAMQBA%3D%3D"
    case .playlists: "EgeKAQQoADgBagwQDhAKEAMQBBAJEAU%3D"
    case .videos: "EgWKAQIQAWoKEAkQChAFEAMQBA%3D%3D"
    case .community: "EgeKAQQoAEABagoQCRAKEAUQAxAE"
    }
  }
}

public enum Request: Hashable, Sendable {
  case browse(Browse)
  case collection(CollectionLink)
  case search(String, Filter)
  case radio(Track)
  case related(Track)

  public static let home = Self.browse(Browse("FEmusic_home"))
  public static let explore = Self.browse(Browse("FEmusic_explore"))
}

public struct Shelf: Sendable {
  public enum Content: Sendable {
    case tracks([Track])
    case collections([CollectionLink])
    case navigation([CollectionLink])
  }

  public let title: String
  public var content: Content
  public let more: Browse?
  public let songList: Bool

  public var destination: CollectionLink? {
    guard let more, !title.isEmpty else { return nil }
    return CollectionLink(browse: more, title: title, subtitle: "", artwork: nil)
  }
}

public struct Cursor: Hashable, Sendable {
  let token: String
  let visitor: String?
}

public struct Page: Sendable {
  public let moods: [CollectionLink]
  public var shelves: [Shelf]
  public var continuation: Cursor?
  public let artwork: URL?
  public let subtitle: String?
}

public struct Stream: Sendable {
  public let url: URL
  public let userAgent: String
  public let audioOnly: Bool
  public let duration: Int?
}

public enum MusicError: LocalizedError {
  case http(Int)
  case invalidResponse
  case unavailable(String?)
  case verification
  case noStream
  case tooLarge

  public var errorDescription: String? {
    switch self {
    case .http(let status):
      String(localized: "YouTube returned HTTP \(status).")
    case .invalidResponse:
      String(localized: "YouTube Music returned an unreadable response.")
    case .unavailable(let reason):
      reason ?? String(localized: "This track is unavailable.")
    case .verification:
      String(localized: "YouTube requires verification. Open this song in YouTube Music here.")
    case .noStream:
      String(localized: "YouTube did not offer a compatible audio stream.")
    case .tooLarge:
      String(localized: "The response exceeded the size limit.")
    }
  }
}

extension CollectionLink {
  public static func libraryItem(id: String, title: String, subtitle: String, image: String?)
    -> CollectionLink?
  {
    guard id.hasPrefix("UC") || id.hasPrefix("MPRE"), (3...128).contains(id.utf8.count),
      id.utf8.allSatisfy({ $0.isVideoIDByte }), !title.isEmpty, title.utf8.count <= 2048,
      subtitle.utf8.count <= 2048
    else { return nil }
    return CollectionLink(
      browse: Browse(id), title: title, subtitle: subtitle, artwork: image.flatMap(artworkURL))
  }

  public var playlistURL: URL? {
    guard browse.id.hasPrefix("VL"), browse.id.count > 2 else { return nil }
    var url = URLComponents(string: "https://music.youtube.com/playlist")
    url?.queryItems = [URLQueryItem(name: "list", value: String(browse.id.dropFirst(2)))]
    return url?.url
  }

  public static func artworkURL(_ value: String) -> URL? {
    let source = Node(string: value)
    if let cdn = source.httpsURL(domains: ["ytimg.com", "ggpht.com", "googleusercontent.com"]) {
      return cdn
    }
    guard let mix = source.httpsURL(domains: ["music.youtube.com"]),
      mix.host() == "music.youtube.com", mix.path(percentEncoded: true) == "/image/mixart"
    else { return nil }
    return mix
  }

  public static func playlist(id: String, title: String, image: String?) -> CollectionLink? {
    guard (2...128).contains(id.utf8.count), !title.isEmpty, title.utf8.count <= 2048,
      id.utf8.allSatisfy({ $0.isVideoIDByte })
    else { return nil }
    let artwork = image.flatMap(artworkURL)
    return CollectionLink(browse: Browse("VL" + id), title: title, subtitle: "", artwork: artwork)
  }
}

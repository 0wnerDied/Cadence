import Foundation
import Testing

@testable import Music
@testable import Playback

@Test func validatesMediaByteRanges() throws {
  let header = try #require(MediaRange("bytes 4194304-4713997/4713998"))
  #expect(header.start == 4_194_304)
  #expect(header.end == 4_713_998)
  #expect(header.size == 4_713_998)
  for invalid in [
    "bytes */100", "bytes 1-0/8", "bytes -1-2/8", "bytes 0-8/8", "bytes 0-1/*",
    "bytes 1-9223372036854775807/9223372036854775808", "items 0-1/3",
  ] {
    #expect(MediaRange(invalid) == nil)
  }
}

@Test func playlistPreservesOccurrencesAndFixedDurations() throws {
  let row = """
    {"musicResponsiveListItemRenderer":{
      "playlistItemData":{"videoId":"YhiQDARUJ7Y"},
      "flexColumns":[
        {"musicResponsiveListItemFlexColumnRenderer":{"text":{"runs":[{"text":"甲乙丙丁Strangers"}]}}},
        {"musicResponsiveListItemFlexColumnRenderer":{"text":{"runs":[{"text":"李佳薇"}]}}}
      ],
      "fixedColumns":[{"musicResponsiveListItemFixedColumnRenderer":{"text":{"runs":[{"text":"1:05:03"}]}}}]
    }}
    """
  let json = """
    {"contents":{"twoColumnBrowseResultsRenderer":{"secondaryContents":{"sectionListRenderer":{
      "contents":[{"musicPlaylistShelfRenderer":{"contents":[\(row),\(row)]}}]
    }}}}}
    """
  let page = try Catalog.page(Node(data: Data(json.utf8)))
  guard case .tracks(let tracks) = page.shelves.first?.content else {
    Issue.record("Missing playlist tracks")
    return
  }
  #expect(tracks.map(\.title) == ["甲乙丙丁Strangers", "甲乙丙丁Strangers"])
  #expect(tracks.first?.duration == 3903)
  #expect(tracks.first?.artist == "李佳薇")
}

@Test func renderedPlaylistTrackValidatesLinksAndDuration() throws {
  let track = try #require(
    Track.fromMusicPage(
      id: "YhiQDARUJ7Y", title: "甲乙丙丁Strangers", artist: "李佳薇",
      image: "https://i.ytimg.com.example.org/cover.jpg", album: "专辑", time: "1:05:03"))
  #expect(track.duration == 3903)
  #expect(track.album == "专辑")
  #expect(track.artwork == nil)
  #expect(Track.fromMusicPage(id: "abc&list=12", title: "歌曲", artist: "", image: nil) == nil)
}

@Test func rejectsUntrustedMediaURLs() throws {
  let data = Data(
    """
    {"one":"https://test.googlevideo.com.example.org/play",
     "two":"http://test.googlevideo.com/play",
     "three":"https://test.googlevideo.com/play"}
    """.utf8)
  let node = try Node(data: data)
  let domains = ["googlevideo.com"]
  #expect(node["one"].httpsURL(domains: domains) == nil)
  #expect(node["two"].httpsURL(domains: domains) == nil)
  #expect(node["three"].httpsURL(domains: domains) != nil)
}

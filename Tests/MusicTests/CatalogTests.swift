import Foundation
import Testing

@testable import Music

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

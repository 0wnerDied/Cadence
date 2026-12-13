import Foundation
import Testing

@testable import Music
@testable import Playback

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

@Test func artistRankingStaysSeparateFromReleases() throws {
  func page(_ shelf: String) throws -> Page {
    let json = """
      {"contents":{"singleColumnBrowseResultsRenderer":{"tabs":[{"tabRenderer":{"content":{
        "sectionListRenderer":{"contents":[\(shelf)]}
      }}}]}}}
      """
    return try Catalog.page(Node(data: Data(json.utf8)))
  }
  func song(_ id: String) -> String {
    """
    {"musicResponsiveListItemRenderer":{"playlistItemData":{"videoId":"\(id)"},
       "flexColumns":[{"musicResponsiveListItemFlexColumnRenderer":{"text":{"runs":[{"text":"\(id)"}]}}}]}}
    """
  }
  let artist = try page(
    """
    {"musicShelfRenderer":{"contents":[\(song("aaaaaaaaaaa"))],
      "bottomEndpoint":{"browseEndpoint":{"browseId":"VLsongs","params":"ranking"}}}},
    {"musicCarouselShelfRenderer":{
      "header":{"musicCarouselShelfBasicHeaderRenderer":{"title":{"runs":[{"text":"专辑",
      "navigationEndpoint":{"browseEndpoint":{"browseId":"MPADartist","params":"albums"}}}]}}},
      "contents":[{"musicTwoRowItemRenderer":{"title":{"runs":[{"text":"首张"}]},
        "navigationEndpoint":{"browseEndpoint":{"browseId":"MPRE1"}}}}]}},
    {"musicCarouselShelfRenderer":{"contents":[\(song("vvvvvvvvvvv"))]}}
    """)
  #expect(artist.shelves.first?.more == Browse("VLsongs", params: "ranking"))
  var list = ArtistSongs(page: artist)
  let ranking = try page(
    """
    {"musicPlaylistShelfRenderer":{"contents":[\(song("bbbbbbbbbbb")),\(song("aaaaaaaaaaa")),
      {"continuationItemRenderer":{"continuationEndpoint":{"continuationCommand":{"token":"second"}}}}]}}
    """)
  list.consume(ranking)
  #expect(list.hasMoreRanked)
  list.consume(
    try page(
      """
      {"musicPlaylistShelfRenderer":{"contents":[\(song("bbbbbbbbbbb")),\(song("ccccccccccc"))]}}
      """))
  #expect(!list.hasMoreRanked)
  list.consume(
    try page(
      """
      {"gridRenderer":{"items":[{"musicTwoRowItemRenderer":{"title":{"runs":[{"text":"新专辑"}]},
         "navigationEndpoint":{"browseEndpoint":{"browseId":"MPRE2"}}}}]}}
      """))
  list.consume(
    try page(
      """
      {"musicShelfRenderer":{"contents":[\(song("aaaaaaaaaaa")),\(song("ddddddddddd"))]}},
      {"musicCarouselShelfRenderer":{"contents":[\(song("vvvvvvvvvvv"))]}}
      """))
  #expect(list.hasMore)
  list.consume(
    try page(
      """
      {"musicShelfRenderer":{"contents":[\(song("eeeeeeeeeee"))]}}
      """))
  #expect(!list.hasMore)
  #expect(list.rankedCount == 3)
  #expect(
    list.tracks.map(\.id) == [
      "bbbbbbbbbbb", "aaaaaaaaaaa", "ccccccccccc", "ddddddddddd", "eeeeeeeeeee",
    ])
}

@Test func radioContinuationRetainsSongLinksAndDropsRepeats() throws {
  let row = """
    {"playlistPanelVideoRenderer":{
      "videoId":"YhiQDARUJ7Y","title":{"runs":[{"text":"甲乙丙丁Strangers"}]},
      "shortBylineText":{"runs":[{"text":"李佳薇"}]},
      "longBylineText":{"runs":[
        {"text":"李佳薇","navigationEndpoint":{"browseEndpoint":{"browseId":"UCartist"}}},
        {"text":"专辑","navigationEndpoint":{"browseEndpoint":{"browseId":"MPREalbum"}}}]},
      "lengthText":{"runs":[{"text":"4:08"}]}}}
    """
  let data = """
    {"continuationContents":{"playlistPanelContinuation":{
      "contents":[\(row),\(row),{"playlistPanelVideoRenderer":{"videoId":"bad"}}],
      "continuations":[{"nextRadioContinuationData":{"continuation":"batch"}}]}}}
    """
  let page = try WatchNext.radio(
    Node(data: Data(data.utf8)), cursor: Cursor(token: "batch", visitor: nil))
  guard case .tracks(let tracks) = page.shelves.first?.content else {
    Issue.record("Missing radio queue")
    return
  }
  #expect(tracks.map(\.duration) == [248])
  #expect(tracks.first?.artistLink?.browse.id == "UCartist")
  #expect(tracks.first?.albumLink?.browse.id == "MPREalbum")
  #expect(page.continuation == nil)
}

@Test func parsesMixedMusicHomeCarousel() throws {
  let root = "https://music.youtube.com"
  let rows = [
    ["title": "专辑", "href": root + "/browse/MPREalbum"],
    [
      "title": "歌单", "href": root + "/playlist?list=PLmix",
      "image": root + "/image/mixart?size=300",
    ],
    ["title": "艺人", "href": root + "/channel/UCartist"],
    ["title": "歌曲", "href": root + "/watch?v=YhiQDARUJ7Y&list=RDmix", "subtitle": "李佳薇"],
    ["title": "同一歌曲", "href": root + "/watch?v=YhiQDARUJ7Y"],
    ["title": "外部链接", "href": "https://music.youtube.com.example.org/playlist?list=PLother"],
    ["title": "资料库", "href": root + "/browse/FEmusic_library"],
  ]
  let sections = Shelf.recommendations(title: "推荐", rows: rows)
  guard case .collections(let links) = sections.first?.content,
    case .tracks(let songs) = sections.last?.content
  else {
    Issue.record("Missing recommendations")
    return
  }
  #expect(links.map(\.browse.id) == ["MPREalbum", "VLPLmix", "UCartist"])
  #expect(songs.map(\.id) == ["YhiQDARUJ7Y"])
  #expect(songs.first?.artist == "李佳薇")
  #expect(links.first(where: { $0.browse.id == "VLPLmix" })?.artwork?.path == "/image/mixart")
  #expect(CollectionLink.artworkURL(root + "/watch?v=YhiQDARUJ7Y") == nil)
  #expect(CollectionLink.artworkURL("https://cdn.music.youtube.com/image/mixart") == nil)
}

@Test @MainActor func migratesLocalFavoritesAndHistoryIndependently() throws {
  let suite = "CadenceTests-" + UUID().uuidString
  let defaults = try #require(UserDefaults(suiteName: suite))
  defer { defaults.removePersistentDomain(forName: suite) }
  let saved = Data(
    """
    {"likes":[{"id":"YhiQDARUJ7Y","title":"甲乙丙丁","artist":"李佳薇"}],
     "history":[{"id":"yKNxeF4KMsY","title":"Yellow","artist":"Coldplay"}]}
    """.utf8)
  defaults.set(saved, forKey: "listeningLibrary")
  let library = Library(defaults: defaults)
  let favorite = try #require(library.likes.first)
  let played = try #require(library.history.first)
  #expect(favorite.title == "甲乙丙丁")
  #expect(played.title == "Yellow")
  #expect(library.likes(favorite))
  library.heard(favorite)
  library.toggle(played)
  library.flush()
  let restored = Library(defaults: defaults)
  #expect(restored.history == [favorite, played])
  #expect(restored.likes == [played, favorite])
  restored.toggle(favorite)
  restored.clearHistory()
  restored.flush()
  let cleared = Library(defaults: defaults)
  #expect(cleared.history.isEmpty)
  #expect(cleared.likes == [played])
  #expect(!cleared.likes(favorite))
}

@Test @MainActor func preservesUnreadableLibraryDuringMigration() throws {
  let suite = "CadenceTests-" + UUID().uuidString
  let defaults = try #require(UserDefaults(suiteName: suite))
  defer { defaults.removePersistentDomain(forName: suite) }
  let truncated = Data(#"{"likes":["#.utf8)
  defaults.set(truncated, forKey: "listeningLibrary")
  let library = Library(defaults: defaults)
  library.clearHistory()
  #expect(library.storageError != nil)
  #expect(defaults.data(forKey: "listeningLibrary") == truncated)

  defaults.removeObject(forKey: "listeningLibrary")
  defaults.set(truncated, forKey: "likedTracks")
  let restored = Library(defaults: defaults)
  let track = try #require(
    Track.fromMusicPage(id: "yKNxeF4KMsY", title: "Yellow", artist: "Coldplay", image: nil))
  restored.toggle(track)
  restored.flush()
  #expect(restored.storageError != nil)
  #expect(defaults.data(forKey: "likedTracks") == truncated)
}

@Test @MainActor func preparesAndConsumesTheNextTrackBeforeAnyTimeSample() throws {
  final class Output: AccountPlayback {
    var event: (@MainActor (AccountEvent) -> Void)?
    var prepared: Track?
    var reused: Track?

    func start(
      _ track: Track, position: Double, volume: Double,
      notify: @escaping @MainActor (AccountEvent) -> Void
    ) {
      reused = prepared == track ? track : nil
      prepared = nil
      event = notify
      notify(.playing)
    }

    func prepare(_ track: Track?) { prepared = track }
    func stop(keeping track: Track?) {
      if prepared != track { prepared = nil }
      event = nil
    }
    func play() { event?(.playing) }
    func pause() { event?(.paused) }
    func seek(to seconds: Double) {}
    func setVolume(_ volume: Double) {}
  }

  let suite = "CadenceTests-" + UUID().uuidString
  let defaults = try #require(UserDefaults(suiteName: suite))
  defer { defaults.removePersistentDomain(forName: suite) }
  let output = Output()
  let player = Player(client: MusicClient(), library: Library(defaults: defaults), account: output)
  defer { player.shutdown() }
  let songs = try ["yKNxeF4KMsY", "YhiQDARUJ7Y", "dvgZkm1xWPE"].map { id in
    try #require(Track.fromMusicPage(id: id, title: id, artist: "", image: nil))
  }

  player.play(songs)
  #expect(output.prepared == songs[1])
  output.event?(.position(seconds: 235, duration: 240, seekable: true))
  player.seek(to: 5)
  player.toggle()
  #expect(output.prepared == songs[1])
  player.move(2, .up)
  #expect(output.prepared == songs[2])
  player.next()
  #expect(output.reused == songs[2])
  player.loop = .track
  output.event?(.ended)
  #expect(output.reused == songs[2])

  player.loop = .queue
  player.shuffle = true
  for _ in 1..<songs.count { player.next() }
  let first = try #require(output.prepared)
  #expect(first != player.current)
  player.preloadingSuspended = true
  #expect(output.prepared == nil)
  #expect(player.phase == .playing)
  player.preloadingSuspended = false
  #expect(output.prepared == first)
  player.toggle()
  player.toggle()
  output.event?(.ended)
  #expect(output.reused == first)
  player.clearQueue()
  #expect(output.prepared == nil)
}

@Test @MainActor func restoresBatchEditsInShuffledPlaybackOrder() throws {
  final class PausedOutput: AccountPlayback {
    func start(
      _ track: Track, position: Double, volume: Double,
      notify: @escaping @MainActor (AccountEvent) -> Void
    ) {
      Issue.record("Editing a paused queue started playback")
    }
    func play() { Issue.record("Editing a paused queue resumed playback") }
    func pause() {}
    func seek(to seconds: Double) {}
    func setVolume(_ volume: Double) {}
    func prepare(_ track: Track?) {}
    func stop(keeping track: Track?) {}
  }

  let suite = "CadenceTests-" + UUID().uuidString
  let defaults = try #require(UserDefaults(suiteName: suite))
  defer { defaults.removePersistentDomain(forName: suite) }
  let saved = """
    {"queue":[
      {"id":"yKNxeF4KMsY","title":"Yellow","artist":"Coldplay"},
      {"id":"YhiQDARUJ7Y","title":"甲乙丙丁","artist":"李佳薇"},
      {"id":"dvgZkm1xWPE","title":"Viva la Vida","artist":"Coldplay"}
    ],"order":[2,0,1],"index":0,"shuffle":true,"loop":"track",
    "volume":0.5,"elapsed":41,"duration":260}
    """
  defaults.set(Data(saved.utf8), forKey: "lastPlayback")
  func open() -> Player {
    Player(client: MusicClient(), library: Library(defaults: defaults), account: PausedOutput())
  }

  let player = open()
  let original = player.queue
  try #require(original.count == 3)
  player.enqueue([original[0], original[2]])
  player.enqueue([original[2], original[1]], at: .next)
  player.shutdown()

  let restored = open()
  let titles = restored.playOrder.map { restored.queue[$0].title }
  #expect(
    titles == ["Viva la Vida", "Yellow", "Viva la Vida", "甲乙丙丁", "甲乙丙丁", "Yellow", "Viva la Vida"])
  #expect(restored.current == original[0])
  #expect(restored.timeline.elapsed == 41)
  #expect(restored.shuffle && restored.loop == .track)
}

@Test @MainActor func persistsSearchesIndependentlyOfListeningHistory() throws {
  let suite = "CadenceTests-" + UUID().uuidString
  let defaults = try #require(UserDefaults(suiteName: suite))
  defer { defaults.removePersistentDomain(forName: suite) }
  let library = Library(defaults: defaults)
  let played = try #require(
    Track.fromMusicPage(
      id: "yKNxeF4KMsY", title: "Yellow", artist: "Coldplay", image: nil))
  library.heard(played)
  library.flush()
  for query in ["piano", "  ", "陈奕迅", " Piano\n"] { library.rememberSearch(query) }
  let restored = Library(defaults: defaults)
  #expect(restored.recentSearches == ["Piano", "陈奕迅"])
  restored.removeSearch("Piano")
  #expect(Library(defaults: defaults).recentSearches == ["陈奕迅"])
  restored.clearSearches()
  let cleared = Library(defaults: defaults)
  #expect(cleared.recentSearches.isEmpty)
  #expect(cleared.history == [played])
}

@Test func interpretsLyricifyAndRepeatedLRCStamps() throws {
  let lines = try #require(TimedLyrics.parse("[offset:250]\r\n[1250,2500]first\r\n[3000,3700]next"))
  #expect(lines.position(at: 0.99).active == nil)
  #expect(lines.position(at: 0.99).nextChange == 1)
  #expect(lines.position(at: 1).active == 0)
  #expect(lines.position(at: 1).nextChange == 2.25)
  #expect(lines.position(at: 2.25).active == nil)
  #expect(lines.position(at: 2.25).nextChange == 2.75)
  #expect(lines.position(at: 2.9).active == 1)
  #expect(lines.position(at: 8).anchor == 1)
  #expect(lines.position(at: 1.5).active == 0)
  let syllables = try #require(TimedLyrics.parse("[1]放(1200,500)晴(1700,850)"))
  #expect(syllables.lines.first?.text == "放晴")
  #expect(syllables.lines.first?.words.map(\.start) == [1.2, 1.7])
  let lrc = try #require(TimedLyrics.parse("[00:10.25][00:01.5]repeat\n[00:04.300]verse"))
  #expect(lrc.lines.map(\.start) == [1.5, 4.3, 10.25])
  #expect(lrc.position(at: 4.3).nextChange == 10.25)
  #expect(lrc.position(at: 10.25).active == 2)
  #expect(lrc.position(at: 10.25).nextChange == .infinity)
  #expect(TimedLyrics.parse("[1]a(9223372036854775807,10)\n[00:nan]bad") == nil)
}

@Test func matchesWordTimingAndRejectsOtherRecordings() throws {
  let song = try #require(
    Track.fromMusicPage(
      id: "yKNxeF4KMsY", title: "Demo", artist: "A+B", image: nil))
  let data = Data(
    #"""
    [{"trackName":"Demo","artistName":"A+B","duration":180,"hasWordSync":true,
      "lyricsfile":"lines:\n- text: 'blue sky!'\n  start_ms: 1000\n  end_ms: 4000\n  words:\n  - text: blue\n    start_ms: 1000\n  - text: sky\n    start_ms: 2500\n",
      "syncedLyrics":"[00:01.00]blue sky!"},
    {"trackName":"Demo","artistName":"Different","duration":210,"syncedLyrics":"[00:01]wrong"}]
    """#.utf8)
  let lyrics = try #require(try LRCLIB.match(data, track: song, duration: 181))
  #expect(lyrics.lines.first?.words.map(\.start) == [1.0, 2.5])
  #expect(lyrics.lines.first?.words.map(\.text).joined() == "blue sky!")
  #expect(try LRCLIB.match(data, track: song, duration: 210) == nil)
}

@Test func readsYouTubeTimedLyrics() throws {
  let data = Data(
    #"""
    {"contents":{"elementRenderer":{"newElement":{"type":{"componentType":{"model":{
      "timedLyricsModel":{"lyricsData":{"timedLyricsData":[{"lyricLine":"测试","cueRange":{
        "startTimeMilliseconds":"4500","endTimeMilliseconds":"6130"}}]}}
    }}}}}}}
    """#.utf8)
  let sheet = try #require(TimedLyrics.youtube(try Node(data: data)))
  #expect(sheet.lines.first?.start == 4.5)
  #expect(sheet.position(at: 6.13).active == nil)
}

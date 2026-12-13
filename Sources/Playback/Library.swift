import Foundation
import Music
import Observation

@MainActor @Observable public final class Library {
  private struct Legacy: Decodable {
    let likes: [Track]
    let history: [Track]
  }

  private let playbackKey = "lastPlayback"
  private let likesKey = "likedTracks"
  private let historyKey = "listeningHistory"
  private let searchKey = "recentMusicSearches"
  private static let searchLimit = 20
  private let defaults: UserDefaults
  private var canSave = true
  @ObservationIgnored private var pending: [String: (tracks: [Track], task: Task<Void, Never>)] =
    [:]
  public private(set) var storageError: String?
  public private(set) var history: [Track] = []
  public private(set) var recentSearches: [String]

  // Keep the large index out of startup and history-only updates.
  @MainActor @Observable fileprivate final class Favorites {
    var tracks: [Track]
    var ids: Set<String>
    init(_ tracks: [Track]) {
      self.tracks = tracks
      ids = Set(tracks.lazy.map(\.id))
    }
  }

  @ObservationIgnored private lazy var favorites = Favorites(read(likesKey))
  public var likes: [Track] { favorites.tracks }

  public init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    recentSearches = Array(
      (defaults.stringArray(forKey: searchKey) ?? [])
        .prefix(Self.searchLimit).filter { !$0.isEmpty && $0.utf8.count <= 512 })
    let legacy = "listeningLibrary"
    guard let data = defaults.data(forKey: legacy) else {
      history = read(historyKey)
      return
    }
    do {
      let saved = try JSONDecoder().decode(Legacy.self, from: data)
      // Complete both encodings before replacing the combined record.
      let likesData = try JSONEncoder().encode(saved.likes)
      let historyData = try JSONEncoder().encode(saved.history)
      defaults.set(likesData, forKey: likesKey)
      defaults.set(historyData, forKey: historyKey)
      defaults.removeObject(forKey: legacy)
      history = saved.history
      favorites = Favorites(saved.likes)
    } catch {
      canSave = false
      storageError = error.localizedDescription
    }
  }

  public func likes(_ track: Track) -> Bool { favorites.ids.contains(track.id) }

  public func toggle(_ track: Track) {
    let favorites = self.favorites
    guard canSave else { return }
    if favorites.ids.remove(track.id) != nil {
      favorites.tracks.removeAll { $0.id == track.id }
    } else {
      favorites.tracks.insert(track, at: 0)
      favorites.ids.insert(track.id)
    }
    save(favorites.tracks, key: likesKey)
  }

  func heard(_ track: Track) {
    guard canSave, history.first?.id != track.id else { return }
    var updated = history
    updated.removeAll { $0.id == track.id }
    updated.insert(track, at: 0)
    if updated.count > 150 { updated.removeSubrange(150...) }
    history = updated
    save(updated, key: historyKey)
  }

  public func clearHistory() {
    guard canSave else { return }
    history = []
    save([], key: historyKey)
  }

  public func rememberSearch(_ query: String) {
    let value = query.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !value.isEmpty, value.utf8.count <= 512, recentSearches.first != value else { return }
    var updated = recentSearches.filter { $0.caseInsensitiveCompare(value) != .orderedSame }
    updated.insert(value, at: 0)
    recentSearches = Array(updated.prefix(Self.searchLimit))
    defaults.set(recentSearches, forKey: searchKey)
  }

  public func removeSearch(_ query: String) {
    recentSearches.removeAll { $0 == query }
    defaults.set(recentSearches, forKey: searchKey)
  }

  public func clearSearches() {
    recentSearches = []
    defaults.removeObject(forKey: searchKey)
  }

  private func read(_ key: String) -> [Track] {
    guard let data = defaults.data(forKey: key) else { return [] }
    do {
      return try JSONDecoder().decode([Track].self, from: data)
    } catch {
      canSave = false
      storageError = error.localizedDescription
      return []
    }
  }

  private func save(_ tracks: [Track], key: String) {
    pending[key]?.task.cancel()
    let task = Task {
      guard !Task.isCancelled else { return }
      let data = await Self.encode(tracks)
      guard !Task.isCancelled else { return }
      persist(data, key: key)
      pending[key] = nil
    }
    pending[key] = (tracks, task)
  }

  private nonisolated static func encode(_ tracks: [Track]) async -> Result<Data, Error> {
    Result { try JSONEncoder().encode(tracks) }
  }

  private func persist(_ data: Result<Data, Error>, key: String) {
    switch data {
    case .success(let value): defaults.set(value, forKey: key)
    case .failure(let error): storageError = error.localizedDescription
    }
  }

  // AppKit's termination notification cannot await a pending encoding.
  func flush() {
    for (key, write) in pending {
      write.task.cancel()
      persist(Result { try JSONEncoder().encode(write.tracks) }, key: key)
    }
    pending.removeAll()
  }

  func lastPlayback() -> PlaybackSnapshot? {
    guard let data = defaults.data(forKey: playbackKey) else { return nil }
    do {
      let snapshot = try JSONDecoder().decode(PlaybackSnapshot.self, from: data)
      guard snapshot.valid else { throw CocoaError(.fileReadCorruptFile) }
      return snapshot
    } catch {
      storageError = error.localizedDescription
      return nil
    }
  }

  func savePlayback(_ snapshot: PlaybackSnapshot?) {
    guard let snapshot, snapshot.valid else {
      defaults.removeObject(forKey: playbackKey)
      return
    }
    do {
      defaults.set(try JSONEncoder().encode(snapshot), forKey: playbackKey)
    } catch {
      storageError = error.localizedDescription
    }
  }
}

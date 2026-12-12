import Foundation
import Music
import Observation

@MainActor @Observable public final class Library {
  private struct Contents: Codable {
    var likes: [Track] = []
    var history: [Track] = []
  }

  private let key = "listeningLibrary"
  private let playbackKey = "lastPlayback"
  private let defaults: UserDefaults
  private var contents = Contents()
  private var canSave = true
  public private(set) var storageError: String?
  public var likes: [Track] { contents.likes }
  public var history: [Track] { contents.history }

  public init(defaults: UserDefaults = .standard) {
    self.defaults = defaults
    guard let data = defaults.data(forKey: key) else { return }
    do {
      contents = try JSONDecoder().decode(Contents.self, from: data)
    } catch {
      canSave = false
      storageError = error.localizedDescription
    }
  }

  public func likes(_ track: Track) -> Bool { likes.contains { $0.id == track.id } }

  public func toggle(_ track: Track) {
    var updated = contents
    if likes(track) {
      updated.likes.removeAll { $0.id == track.id }
    } else {
      updated.likes.insert(track, at: 0)
    }
    save(updated)
  }

  func heard(_ track: Track) {
    guard history.first?.id != track.id else { return }
    var updated = contents
    updated.history.removeAll { $0.id == track.id }
    updated.history.insert(track, at: 0)
    updated.history = Array(updated.history.prefix(150))
    save(updated)
  }

  public func clearHistory() {
    var updated = contents
    updated.history.removeAll()
    save(updated)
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

  private func save(_ updated: Contents) {
    guard canSave else { return }
    do {
      let data = try JSONEncoder().encode(updated)
      defaults.set(data, forKey: key)
      contents = updated
      storageError = nil
    } catch {
      storageError = error.localizedDescription
    }
  }
}

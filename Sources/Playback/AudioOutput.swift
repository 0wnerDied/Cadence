import Foundation
import Music

/// Only the selected track may produce sound. An unfinished lookup never
/// delays a selection, including a manual skip to the next track.
@MainActor public final class AudioOutput: PlaybackOutput {
  private let website: any PlaybackOutput
  private let signedIn: () -> Bool
  private var active: NativeAudio?
  private var prepared: NativeAudio?
  private var scheduledID: String?
  private static let retryDelay = Duration.seconds(300)
  private var retryAfter: ContinuousClock.Instant?
  var nativeReady: Bool { prepared != nil }
  private var preparation: Task<Void, Never>?
  private var volume: Double = 1
  private let load: @Sendable (String) async -> Data?

  public convenience init(website: any PlaybackOutput, signedIn: @escaping @MainActor () -> Bool) {
    self.init(website: website, signedIn: signedIn, load: TrackBuffer.load)
  }

  init(
    website: any PlaybackOutput, signedIn: @escaping @MainActor () -> Bool,
    load: @escaping @Sendable (String) async -> Data?
  ) {
    self.load = load
    self.website = website
    self.signedIn = signedIn
  }

  public func prepare(_ track: Track?) {
    guard scheduledID != track?.id else { return }
    discardPreparation()
    website.prepare(nil)
    scheduledID = track?.id
    guard let track, active?.track.id != track.id else { return }
    guard signedIn(), let duration = track.duration, duration > 0,
      retryAfter.map({ $0 <= .now }) ?? true
    else { return website.prepare(track) }

    preparation = Task { [weak self, load] in
      // Avoid creating a helper for every track while the user is skipping.
      try? await Task.sleep(for: .milliseconds(500))
      guard !Task.isCancelled else { return }
      if let data = await load(track.id),
        let player = await NativeAudio.prime(data, duration: duration)
      {
        guard !Task.isCancelled, let self, signedIn(), scheduledID == track.id else { return }
        prepared = NativeAudio(track, player: player)
        retryAfter = nil
      } else {
        guard !Task.isCancelled, let self, scheduledID == track.id else { return }
        // Avoid running the resolver for every track on a slow network.
        retryAfter = .now.advanced(by: Self.retryDelay)
        website.prepare(track)
      }
      self?.preparation = nil
    }
  }

  private func discardPreparation() {
    preparation?.cancel()
    preparation = nil
    scheduledID = nil
    prepared?.stop()
    prepared = nil
  }

  public func start(
    _ track: Track, position: Double, volume: Double,
    notify: @escaping @MainActor (PlaybackEvent) -> Void
  ) {
    self.volume = volume
    guard let item = prepared, item.track.id == track.id, signedIn() else {
      discardPreparation()
      return website.start(track, position: position, volume: volume, notify: notify)
    }
    prepared = nil
    scheduledID = nil
    active = item
    item.start(at: position, volume: volume) { [weak self, weak item] event in
      guard let self, let item, active === item else { return }
      guard case .failed = event, item.requested, signedIn() else { return notify(event) }
      let offset = item.position
      item.stop()
      active = nil
      retryAfter = .now.advanced(by: Self.retryDelay)
      discardPreparation()
      website.prepare(nil)
      website.start(track, position: offset, volume: self.volume, notify: notify)
    }
  }

  public func play() { active?.play() ?? website.play() }
  public func pause() { active?.pause() ?? website.pause() }
  public func seek(to seconds: Double) { active?.seek(to: seconds) ?? website.seek(to: seconds) }

  public func setVolume(_ volume: Double) {
    self.volume = volume
    active?.setVolume(volume) ?? website.setVolume(volume)
  }

  public func stop(keeping track: Track?) {
    if let item = active, item.track.id == track?.id, signedIn() {
      discardPreparation()
      item.rewind()
      prepared = item
      scheduledID = item.track.id
    } else {
      active?.stop()
      if scheduledID != track?.id { discardPreparation() }
    }
    active = nil
    website.stop(keeping: track)
  }
}

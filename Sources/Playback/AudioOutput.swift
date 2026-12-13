import Foundation
import Music

/// The player needs only a sign-in decision. Account pages and website data
/// stay in the app and never enter the audio pipeline.
@MainActor public protocol PlaybackAccount: AnyObject {
  var connected: Bool { get }
  func requireSignIn(_ ready: @escaping @MainActor (Result<Void, Error>) -> Void)
  func cancelPendingPlayback()
}

@MainActor public final class AudioOutput: PlaybackOutput {
  typealias Receiver = @Sendable (Data, Double) async throws -> Void
  typealias Loader = @Sendable (String, @escaping Receiver) async throws -> Void

  private let account: any PlaybackAccount
  private let load: Loader
  private var active: AudioTrack?
  private var pending: AudioTrack?
  private var volume = 1.0
  var nativeReady: Bool { pending?.complete == true }

  public static func warmConnections() {
    Task { await PublicAudio.shared.warm() }
  }

  public static func releaseConnections() {
    Task { await PublicAudio.shared.release() }
  }

  public convenience init(account: any PlaybackAccount) {
    self.init(account: account, load: TrackBuffer.load)
  }

  init(account: any PlaybackAccount, load: @escaping Loader) {
    self.account = account
    self.load = load
  }

  public func prepare(_ track: Track?) {
    guard pending?.selection == nil, pending?.track.id != track?.id else { return }
    discard()
    guard let track, account.connected, active?.track.id != track.id,
      !ProcessInfo.processInfo.isLowPowerModeEnabled
    else { return }
    let next = AudioTrack(track)
    pending = next
    begin(next)
  }

  public func start(
    _ track: Track, position: Double, volume: Double,
    notify: @escaping @MainActor (PlaybackEvent) -> Void
  ) {
    self.volume = volume
    if pending?.track.id != track.id || !account.connected { discard() }
    let next = pending ?? AudioTrack(track)
    pending = next
    account.requireSignIn { [weak self, weak next] result in
      guard let self, let next, pending === next else { return }
      switch result {
      case .failure(let error):
        discard()
        notify(error is CancellationError ? .cancelled : .failed(error))
      case .success:
        next.selection = (position, notify)
        if next.ready {
          playIfSelected(next)
        } else {
          notify(next.phase)
          if next.transfer == nil { begin(next) }
        }
      }
    }
  }

  private func begin(_ next: AudioTrack) {
    let id = next.track.id
    next.transfer = Task { [weak self, weak next, load, audio = next.audio] in
      do {
        if next?.selection == nil { try await Task.sleep(for: .milliseconds(500)) }
        try Task.checkCancellation()
        try await load(id) { [weak self, weak next] chunk, fraction in
          try Task.checkCancellation()
          let ready = chunk.isEmpty ? false : try await audio.append(chunk, fraction: fraction)
          try Task.checkCancellation()
          await self?.received(next, ready: ready, fraction: fraction)
        }
        guard next?.complete == true else { throw AudioFailure.incomplete }
        next?.transfer = nil
      } catch {
        guard !Task.isCancelled, let self, let next else { return }
        if pending === next { pending = nil }
        let notify = next.selection?.notify
        next.stop()
        notify?(.failed(error))
      }
    }
  }

  private func received(_ next: AudioTrack?, ready: Bool, fraction: Double) {
    guard let next, active === next || pending === next else { return }
    next.ready = ready
    next.complete = fraction == 1
    guard pending === next else { return }
    next.phase = .buffering(fraction: fraction)
    if ready { playIfSelected(next) } else { next.selection?.notify(next.phase) }
  }

  private func playIfSelected(_ next: AudioTrack) {
    guard let selection = next.selection, next.ready else { return }
    pending = nil
    guard account.connected else {
      next.stop()
      return selection.notify(.cancelled)
    }
    active = next
    next.start(volume: volume)
  }

  private func discard() {
    pending?.stop()
    pending = nil
  }

  public func play() { active?.play() }
  public func pause() { active?.pause() }
  public func seek(to seconds: Double) { active?.seek(to: seconds) }

  public func setVolume(_ volume: Double) {
    self.volume = volume
    active?.setVolume(volume)
  }

  public func stop(keeping track: Track?) {
    account.cancelPendingPlayback()
    if track == nil { Self.releaseConnections() }
    if let item = active, item.track.id == track?.id, account.connected {
      discard()
      item.deselect()
      pending = item
    } else {
      active?.stop()
      if pending?.track.id != track?.id || !account.connected { discard() }
      pending?.selection = nil
    }
    active = nil
  }
}

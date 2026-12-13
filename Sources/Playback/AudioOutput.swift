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
  typealias Loader =
    @Sendable (String, @escaping @MainActor @Sendable (Double) -> Void) async throws -> Data
  private typealias Notify = @MainActor (PlaybackEvent) -> Void

  /// A selection can take over the exact lookup or decoder being prepared.
  /// Only an explicit selection installs a playback callback.
  private final class Load {
    let track: Track
    var task: Task<Void, Never>?
    var ready: NativeAudio?
    var phase: PlaybackEvent = .connecting
    var selection: (offset: Double, notify: Notify)?

    init(_ track: Track) { self.track = track }
    deinit { task?.cancel() }
  }

  private let account: any PlaybackAccount
  private let load: Loader
  private var active: NativeAudio?
  private var pending: Load?
  private var volume = 1.0
  var nativeReady: Bool { pending?.ready != nil }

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
    let next = Load(track)
    pending = next
    begin(next)
  }

  public func start(
    _ track: Track, position: Double, volume: Double,
    notify: @escaping @MainActor (PlaybackEvent) -> Void
  ) {
    self.volume = volume
    if pending?.track.id != track.id || !account.connected { discard() }
    let next = pending ?? Load(track)
    pending = next
    account.requireSignIn { [weak self, weak next] result in
      guard let self, let next, pending === next else { return }
      switch result {
      case .failure(let error):
        discard()
        notify(error is CancellationError ? .cancelled : .failed(error))
      case .success:
        next.selection = (position, notify)
        if next.ready != nil {
          playIfSelected(next)
        } else {
          notify(next.phase)
          if next.task == nil { begin(next) }
        }
      }
    }
  }

  private func begin(_ next: Load) {
    let track = next.track
    next.task = Task { [weak self, weak next, load] in
      do {
        if next?.selection == nil {
          try await Task.sleep(for: .milliseconds(500))
        }
        try Task.checkCancellation()
        let data = try await load(track.id) { [weak self, weak next] fraction in
          guard let self, let next, pending === next else { return }
          next.phase = .buffering(fraction: fraction)
          next.selection?.notify(next.phase)
        }
        guard let player = await AudioDecoder.shared.prime(data, duration: track.duration)
        else { throw AudioFailure.invalidAudio }
        guard !Task.isCancelled, let self, let next, pending === next else { return }
        next.task = nil
        next.ready = NativeAudio(track, player: player)
        playIfSelected(next)
      } catch {
        guard !Task.isCancelled, let self, let next, pending === next else { return }
        pending = nil
        next.selection?.notify(.failed(error))
      }
    }
  }

  private func playIfSelected(_ next: Load) {
    guard let selection = next.selection, let audio = next.ready else { return }
    pending = nil
    guard account.connected else {
      audio.stop()
      return selection.notify(.cancelled)
    }
    active = audio
    audio.start(at: selection.offset, volume: volume, notify: selection.notify)
  }

  private func discard() {
    pending?.task?.cancel()
    pending?.ready?.stop()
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
      item.rewind()
      pending = Load(item.track)
      pending?.ready = item
    } else {
      active?.stop()
      if pending?.track.id != track?.id || !account.connected { discard() }
      pending?.selection = nil
    }
    active = nil
  }
}

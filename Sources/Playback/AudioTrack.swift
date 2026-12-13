import Foundation
import Music

/// One track can move from speculative loading to active playback while
/// its network request continues. The load and playback clocks end separately.
@MainActor final class AudioTrack {
  typealias Notify = @MainActor (PlaybackEvent) -> Void
  let track: Track
  let audio: NativeAudio
  var transfer: Task<Void, Never>?
  var ready = false
  var complete = false
  var phase: PlaybackEvent = .connecting
  var selection: (offset: Double, notify: Notify)?
  private var controls = NativeAudio.Controls()
  private var monitor: Task<Void, Never>?
  private var reset: Task<Void, Never>?
  private var announced = false
  private var waitingProgress: Double?
  private var lastSample = -1.0

  init(_ track: Track) {
    self.track = track
    audio = NativeAudio(duration: track.duration)
  }

  deinit {
    transfer?.cancel()
    monitor?.cancel()
  }

  func start(volume: Double) {
    controls.volume = volume
    controls.seek = selection?.offset ?? 0
    play()
  }

  func play() {
    controls.playing = true
    announced = false
    selection?.notify(.buffering(fraction: nil))
    schedule()
  }

  func pause() {
    controls.playing = false
    announced = false
    schedule()
    selection?.notify(.paused)
  }

  func seek(to seconds: Double) {
    guard seconds.isFinite else { return }
    controls.seek = seconds
    schedule()
  }

  func setVolume(_ volume: Double) {
    controls.volume = volume
    schedule()
  }

  private func schedule() {
    monitor?.cancel()
    monitor = Task { [weak self, audio, reset] in
      await reset?.value
      do {
        while !Task.isCancelled, let state = self?.controls {
          let result = try await audio.sample(state)
          try Task.checkCancellation()
          self?.controls.seek = nil
          self?.receive(result, force: state.seek != nil)
          guard self?.controls.playing == true else { return }
          try await Task.sleep(for: .milliseconds(120))
        }
      } catch {
        if !Task.isCancelled { self?.selection?.notify(.failed(error)) }
      }
    }
  }

  private func receive(_ sample: NativeAudio.Sample, force: Bool) {
    guard let notify = selection?.notify else { return }
    switch sample {
    case .waiting(let progress):
      if announced || waitingProgress != progress {
        announced = false
        waitingProgress = progress
        phase = .buffering(fraction: progress)
        notify(phase)
      }
    case .position(let time, let duration):
      if controls.playing && !announced {
        announced = true
        notify(.playing)
      }
      if force || abs(time - lastSample) >= 0.32 || !controls.playing {
        lastSample = time
        notify(.position(seconds: time, duration: duration, seekable: true))
      }
    case .ended(let duration):
      controls.playing = false
      notify(.position(seconds: duration, duration: duration, seekable: true))
      notify(.ended)
    }
  }

  func deselect() {
    selection = nil
    monitor?.cancel()
    controls = NativeAudio.Controls()
    announced = false
    waitingProgress = nil
    lastSample = -1
    reset = Task { [audio] in await audio.stop() }
  }

  func stop() {
    transfer?.cancel()
    deselect()
  }
}

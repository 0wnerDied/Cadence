import AVFoundation
import Music

/// Compression, the device clock and the renderer share one serial executor.
/// An unselected track owns compressed packets but never opens an output device.
actor NativeAudio {
  struct Controls: Sendable {
    var playing = false
    var volume = 0.0
    var seek: Double?
  }

  enum Sample: Sendable {
    case waiting(Double)
    case position(Double, Double)
    case ended(Double)
  }

  private let packets = AudioPackets()
  private let expected: Double?
  private var renderer: AVSampleBufferAudioRenderer?
  private var clock: AVSampleBufferRenderSynchronizer?
  private var cursor = 0
  private var fraction = 0.0
  private var target = 0.0
  private var running = false
  private var complete: Bool { fraction == 1 }

  init(duration: Int?) {
    expected = duration.flatMap { $0 > 0 ? Double($0) : nil }
  }

  func append(_ chunk: Data, fraction: Double) throws -> Bool {
    try Task.checkCancellation()
    guard fraction > self.fraction, fraction <= 1 else { throw AudioFailure.incomplete }
    try packets.parse(chunk)
    self.fraction = fraction
    if let expected, packets.duration > expected + 3 { throw AudioFailure.invalidAudio }
    if complete {
      guard packets.duration > 0, expected.map({ abs($0 - packets.duration) <= 3 }) ?? true
      else { throw AudioFailure.invalidAudio }
    }
    return complete || packets.duration >= 1
  }

  func sample(_ controls: Controls) throws -> Sample {
    try Task.checkCancellation()
    if clock == nil {
      let output = AVSampleBufferAudioRenderer()
      output.volume = 0
      let sync = AVSampleBufferRenderSynchronizer()
      sync.addRenderer(output)
      sync.delaysRateChangeUntilHasSufficientMediaData = false
      renderer = output
      clock = sync
    }
    guard let renderer, let clock, renderer.status != .failed else {
      throw AudioFailure.invalidAudio
    }
    try Task.checkCancellation()
    let duration =
      complete ? packets.duration : max(packets.duration, expected ?? packets.duration / fraction)
    if let seek = controls.seek {
      target = min(duration, max(0, seek))
      clock.setRate(0, time: CMTime(seconds: target, preferredTimescale: 60000))
      renderer.flush()
      cursor = packets.index(at: target)
      running = false
    }
    let level = Float(min(1, max(0, controls.volume)))
    if renderer.volume != level { renderer.volume = level }
    if running {
      let time = clock.currentTime().seconds
      if time.isFinite { target = max(0, time) }
    }
    if running && (!controls.playing || target >= packets.duration) {
      target = min(target, packets.duration)
      clock.setRate(0, time: CMTime(seconds: target, preferredTimescale: 60000))
      running = false
    }
    if !controls.playing { return .position(min(target, duration), duration) }
    if complete && target >= duration { return .ended(duration) }
    if !complete && !running && packets.duration - target < 0.4 {
      return .waiting(fraction)
    }
    while cursor < packets.buffers.count && renderer.isReadyForMoreMediaData {
      let buffer = packets.buffers[cursor]
      let end =
        cursor + 1 < packets.buffers.count
        ? packets.buffers[cursor + 1].presentationTimeStamp.seconds : packets.duration
      if end > target { renderer.enqueue(buffer) }
      cursor += 1
    }
    guard renderer.status != .failed else { throw AudioFailure.invalidAudio }
    if renderer.status == .unknown { return .waiting(fraction) }
    if !running {
      try Task.checkCancellation()
      clock.setRate(1, time: CMTime(seconds: target, preferredTimescale: 60000))
      running = true
    }
    return .position(target, duration)
  }

  func stop() {
    renderer?.volume = 0
    clock?.rate = 0
    renderer?.flush()
    clock = nil
    renderer = nil
    running = false
  }
}

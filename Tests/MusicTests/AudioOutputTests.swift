import AVFoundation
import Foundation
import Testing

@testable import Music
@testable import Playback

@MainActor private final class Website: PlaybackOutput {
  var signedIn = true
  var prepared: Track?
  var started: Track?
  var volume = 0.0
  var seconds = 0.0

  func prepare(_ track: Track?) { prepared = track }

  func start(
    _ track: Track, position: Double, volume: Double,
    notify: @escaping @MainActor (PlaybackEvent) -> Void
  ) {
    started = track
    seconds = position
    self.volume = volume
    prepared = nil
    notify(.connecting)
  }

  func play() {}
  func pause() {}
  func seek(to seconds: Double) { self.seconds = seconds }
  func setVolume(_ volume: Double) { self.volume = volume }
  func stop(keeping track: Track?) {
    started = nil
    if track != prepared { prepared = nil }
  }
}

private func song(_ id: String = "ALsvdSA9tOU", time: String? = "0:05") throws -> Track {
  try #require(Track.fromMusicPage(id: id, title: id, artist: "", image: nil, time: time))
}

private func writeSilence() throws -> URL {
  let url = FileManager.default.temporaryDirectory.appendingPathComponent(
    UUID().uuidString + ".m4a")
  let format = try #require(AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1))
  let file = try AVAudioFile(
    forWriting: url,
    settings: [
      AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100, AVNumberOfChannelsKey: 1,
    ])
  let buffer = try #require(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 220500))
  buffer.frameLength = buffer.frameCapacity
  let channel = try #require(buffer.floatChannelData?[0])
  channel.update(repeating: 0, count: Int(buffer.frameLength))
  try file.write(from: buffer)
  return url
}

private func silence() throws -> Data {
  let url = try writeSilence()
  defer { try? FileManager.default.removeItem(at: url) }
  return try Data(contentsOf: url)
}

@MainActor private func eventually(_ condition: () -> Bool) async throws {
  let deadline = ContinuousClock.now.advanced(by: .seconds(6))
  while !condition() && ContinuousClock.now < deadline {
    try await Task.sleep(for: .milliseconds(25))
  }
  try #require(condition())
}

@Test @MainActor func earlySelectionCancelsSpeculationWithoutWaiting() async throws {
  let website = Website()
  let output = AudioOutput(
    website: website, signedIn: { true },
    load: { _ in
      Issue.record("A cancelled selection started a lookup")
      return nil
    })
  defer { output.stop(keeping: nil) }
  let track = try song()
  output.prepare(track)
  output.stop(keeping: track)
  output.start(track, position: 2, volume: 0.25) { _ in }
  #expect(website.started == track)
  #expect(website.volume == 0.25)
  #expect(website.seconds == 2)
  let next = try song("dvgZkm1xWPE", time: nil)
  output.prepare(next)
  #expect(website.prepared == next)
  output.prepare(track)
  output.prepare(nil)
  try await Task.sleep(for: .milliseconds(580))
  #expect(website.prepared == nil)
  #expect(website.started == track)
}

@Test @MainActor func mismatchedAudioKeepsTheQueueOnYouTubeMusic() async throws {
  let audio = try silence()
  let website = Website()
  let output = AudioOutput(website: website, signedIn: { true }, load: { _ in audio })
  defer { output.stop(keeping: nil) }
  let track = try song(time: "4:02")
  output.prepare(track)
  try await eventually { website.prepared == track }
  #expect(!output.nativeReady)
  output.stop(keeping: track)
  output.start(track, position: 12, volume: 0) { _ in }
  #expect(website.started == track)
  let next = try song("dvgZkm1xWPE")
  output.prepare(next)
  #expect(website.prepared == next)
}

@Test @MainActor func nativePlaybackConsumesOnlyThePreparedTrack() async throws {
  let audio = try silence()
  let website = Website()
  let output = AudioOutput(website: website, signedIn: { true }, load: { _ in audio })
  defer { output.stop(keeping: nil) }
  let track = try song()
  output.prepare(track)
  try await eventually { output.nativeReady }
  #expect(website.prepared == nil)
  output.stop(keeping: track)
  var elapsed = 0.0
  var ended = false
  var paused = false
  output.start(track, position: 0, volume: 0) { event in
    switch event {
    case .position(let position, _, _): elapsed = position
    case .paused: paused = true
    case .ended: ended = true
    case .failed: Issue.record("Failed to play a silent local audio file")
    default: break
    }
  }
  try await eventually { elapsed > 0 }
  output.pause()
  #expect(paused)
  for offset in 0...400 { output.seek(to: Double(offset) / 100) }
  try await eventually { elapsed >= 3.99 }
  output.play()
  try await eventually { ended }
  output.prepare(track)
  output.stop(keeping: track)
  #expect(output.nativeReady)
  elapsed = 0
  output.start(track, position: 0, volume: 0) { event in
    if case .position(let position, _, _) = event { elapsed = position }
  }
  try await eventually { elapsed > 0.1 }
  #expect(elapsed < 2)
  #expect(website.started == nil)
}

@Test @MainActor func signingOutInvalidatesPreparedAudio() async throws {
  let audio = try silence()
  let website = Website()
  let output = AudioOutput(website: website, signedIn: { website.signedIn }, load: { _ in audio })
  defer { output.stop(keeping: nil) }
  let track = try song()
  output.prepare(track)
  try await eventually { output.nativeReady }
  website.signedIn = false
  output.stop(keeping: track)
  output.start(track, position: 0, volume: 0) { _ in }
  #expect(website.started == track)
  #expect(!output.nativeReady)
}

@Test func onlyCompleteBoundedAudioEntersMemory() throws {
  let url = try #require(URL(string: "https://example.org/audio"))
  func accepted(
    size: Int, status: Int = 206, range: String? = nil, type: String = "audio/mp4"
  ) throws -> Int? {
    var fields = ["Content-Type": type, "Content-Length": String(size)]
    fields["Content-Range"] = range
    let response = try #require(
      HTTPURLResponse(url: url, statusCode: status, httpVersion: "HTTP/1.1", headerFields: fields))
    return TrackBuffer.completeLength(response)
  }
  #expect(try accepted(size: 150, range: "bytes 0-149/150") == 150)
  #expect(try accepted(size: 150, range: "bytes 0-149/500") == nil)
  #expect(try accepted(size: 150, range: "bytes 12-161/162") == nil)
  #expect(try accepted(size: 150) == nil)
  #expect(try accepted(size: 150, status: 200, type: "video/mp4") == nil)
  #expect(try accepted(size: 0, status: 200) == nil)
  #expect(try accepted(size: TrackBuffer.limit, status: 200) == TrackBuffer.limit)
  #expect(try accepted(size: TrackBuffer.limit + 1, status: 200) == nil)
}

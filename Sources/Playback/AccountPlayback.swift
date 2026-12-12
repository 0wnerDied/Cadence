import Foundation
import Music

public enum AccountEvent {
  case connecting
  case buffering
  case playing
  case changed(Track)
  case paused
  case position(seconds: Double, duration: Double, seekable: Bool)
  case ended
  case cancelled
  case failed(Error)
}

@MainActor public protocol AccountPlayback: AnyObject {
  func start(
    _ track: Track, position: Double, volume: Double,
    notify: @escaping @MainActor (AccountEvent) -> Void)
  func play()
  func pause()
  func seek(to seconds: Double)
  func setVolume(_ volume: Double)
  func prepare(_ track: Track?)
  func stop(keeping track: Track?)
}

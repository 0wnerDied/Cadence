import Foundation
import Music

enum AudioFailure: LocalizedError {
  case unavailable, invalidAudio, incomplete, tooLarge

  var errorDescription: String? {
    switch self {
    case .unavailable: String(interface: "Could not get a public audio stream for this track.")
    case .invalidAudio:
      String(interface: "The audio could not be decoded or its duration did not match.")
    case .incomplete: String(interface: "The audio response was incomplete. Try again.")
    case .tooLarge: String(interface: "This track exceeds the audio buffer limit.")
    }
  }
}

enum TrackBuffer {
  static let limit = 16 * 1024 * 1024

  static func load(_ id: String, buffering: @escaping @MainActor @Sendable (Double) -> Void)
    async throws
    -> Data
  {
    guard let url = await PublicAudio.shared.resolve(id) else { throw AudioFailure.unavailable }
    try Task.checkCancellation()
    await buffering(0)
    let config = URLSessionConfiguration.ephemeral
    config.urlCache = nil
    config.httpCookieStorage = nil
    config.urlCredentialStorage = nil
    config.timeoutIntervalForResource = 45
    let session = URLSession(configuration: config)
    defer { session.invalidateAndCancel() }
    var request = URLRequest(url: url)
    request.setValue("bytes=0-\(limit - 1)", forHTTPHeaderField: "Range")
    let (bytes, response) = try await session.bytes(for: request)
    guard let http = response as? HTTPURLResponse, http.mimeType == "audio/mp4"
    else { throw AudioFailure.unavailable }
    if http.expectedContentLength > limit
      || (http.statusCode == 206 && http.expectedContentLength == limit
        && completeLength(http) == nil)
    {
      throw AudioFailure.tooLarge
    }
    guard let count = completeLength(http) else { throw AudioFailure.incomplete }
    var data = Data(capacity: count)
    let step = max(1, count / 20)
    var checkpoint = step
    for try await byte in bytes {
      guard data.count < count else { throw AudioFailure.incomplete }
      data.append(byte)
      if data.count == checkpoint {
        try Task.checkCancellation()
        await buffering(Double(checkpoint) / Double(count))
        checkpoint += step
      }
    }
    try Task.checkCancellation()
    guard data.count == count else { throw AudioFailure.incomplete }
    return data
  }

  // A range ending at our budget may contain only the start of a long track.
  static func completeLength(_ response: HTTPURLResponse) -> Int? {
    let size = response.expectedContentLength
    guard (1...Int64(limit)).contains(size), response.mimeType == "audio/mp4" else { return nil }
    switch response.statusCode {
    case 200: break
    case 206:
      guard response.value(forHTTPHeaderField: "Content-Range") == "bytes 0-\(size - 1)/\(size)"
      else { return nil }
    default: return nil
    }
    return Int(size)
  }
}

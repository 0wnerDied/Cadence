import Foundation

enum TrackBuffer {
  static let limit = 16 * 1024 * 1024

  static func load(_ id: String) async -> Data? {
    guard !ProcessInfo.processInfo.isLowPowerModeEnabled,
      let url = await PublicAudio.resolve(id), !Task.isCancelled
    else { return nil }
    let config = URLSessionConfiguration.ephemeral
    config.urlCache = nil
    config.httpCookieStorage = nil
    config.urlCredentialStorage = nil
    config.timeoutIntervalForResource = 45
    config.allowsConstrainedNetworkAccess = false
    let session = URLSession(configuration: config)
    defer { session.invalidateAndCancel() }
    var request = URLRequest(url: url)
    request.setValue("bytes=0-\(limit - 1)", forHTTPHeaderField: "Range")
    do {
      let (bytes, response) = try await session.bytes(for: request)
      guard let http = response as? HTTPURLResponse, let count = completeLength(http) else {
        return nil
      }
      var data = Data(capacity: count)
      for try await byte in bytes {
        guard data.count < count else { return nil }
        data.append(byte)
      }
      return data.count == count && !Task.isCancelled ? data : nil
    } catch {
      return nil
    }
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

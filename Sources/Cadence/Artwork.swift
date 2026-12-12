import ImageIO
import SwiftUI

@MainActor private final class CoverCache {
  static let shared = CoverCache()
  private let images = NSCache<NSString, CGImage>()
  private let session: URLSession
  private var pending: [Cover: Task<CGImage?, Never>] = [:]

  init() {
    images.totalCostLimit = 64 * 1024 * 1024
    let config = URLSessionConfiguration.ephemeral
    config.httpMaximumConnectionsPerHost = 6
    config.timeoutIntervalForRequest = 15
    config.httpCookieStorage = nil
    session = URLSession(configuration: config)
  }

  func cached(_ cover: Cover) -> CGImage? {
    images.object(forKey: cover.key)
  }

  func image(at cover: Cover) async -> CGImage? {
    if let image = cached(cover) { return image }
    if let task = pending[cover] { return await task.value }
    let task = Task { await Self.fetch(cover, using: session) }
    pending[cover] = task
    let image = await task.value
    pending[cover] = nil
    if let image {
      images.setObject(image, forKey: cover.key, cost: image.height * image.bytesPerRow)
    }
    return image
  }

  private nonisolated static func fetch(_ cover: Cover, using session: URLSession) async -> CGImage?
  {
    guard let (file, response) = try? await session.download(from: cover.url) else { return nil }
    defer { try? FileManager.default.removeItem(at: file) }
    guard (response as? HTTPURLResponse)?.statusCode == 200,
      let size = try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize,
      size <= 8 * 1024 * 1024,
      let source = CGImageSourceCreateWithURL(file as CFURL, nil)
    else { return nil }
    let options: [CFString: Any] = [
      kCGImageSourceCreateThumbnailFromImageAlways: true,
      kCGImageSourceCreateThumbnailWithTransform: true,
      kCGImageSourceShouldCacheImmediately: true,
      kCGImageSourceThumbnailMaxPixelSize: cover.pixels,
    ]
    return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
  }
}

private struct Cover: Hashable, Sendable {
  let url: URL
  let pixels: Int
  var key: NSString { "\(pixels):\(url.absoluteString)" as NSString }
}

struct Artwork: View {
  @Environment(\.palette) private var palette
  let url: URL?
  let size: CGFloat
  var round = false
  var showNote = true
  @State private var loaded: (Cover, CGImage)?

  var body: some View {
    let cover = url.map { Cover(url: $0, pixels: size <= 60 ? 128 : 512) }
    let cached = cover.flatMap { key in
      loaded?.0 == key ? loaded?.1 : CoverCache.shared.cached(key)
    }
    ZStack {
      if let image = cached {
        Image(decorative: image, scale: 1).resizable().scaledToFill()
      } else {
        Color.secondary.opacity(0.09)
          .task(id: cover) {
            guard let cover, !Task.isCancelled else { return }
            if let image = await CoverCache.shared.image(at: cover), !Task.isCancelled {
              loaded = (cover, image)
            }
          }
        if showNote {
          Image(systemName: "music.note").font(.system(size: size * 0.33)).foregroundStyle(
            .tertiary)
        }
      }
    }
    .frame(width: size, height: size)
    .clipShape(
      RoundedRectangle(
        cornerRadius: round ? size / 2 : min(palette.theme.radius, size * 0.19), style: .continuous)
    )
    .accessibilityHidden(true)
  }
}

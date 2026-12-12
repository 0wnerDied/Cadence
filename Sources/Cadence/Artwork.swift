import ImageIO
import SwiftUI

private actor CoverCache {
  static let shared = CoverCache()
  private let images = NSCache<NSURL, CGImage>()
  private let session: URLSession
  private var pending: [URL: Task<CGImage?, Never>] = [:]

  init() {
    images.totalCostLimit = 64 * 1024 * 1024
    let config = URLSessionConfiguration.ephemeral
    config.httpMaximumConnectionsPerHost = 6
    config.timeoutIntervalForRequest = 15
    config.httpCookieStorage = nil
    session = URLSession(configuration: config)
  }

  func image(at url: URL) async -> CGImage? {
    if let image = images.object(forKey: url as NSURL) { return image }
    if let task = pending[url] { return await task.value }
    let task = Task { await fetch(url) }
    pending[url] = task
    let image = await task.value
    pending[url] = nil
    if let image {
      images.setObject(image, forKey: url as NSURL, cost: image.height * image.bytesPerRow)
    }
    return image
  }

  private func fetch(_ url: URL) async -> CGImage? {
    guard let (file, response) = try? await session.download(from: url) else { return nil }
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
      kCGImageSourceThumbnailMaxPixelSize: 600,
    ]
    return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
  }
}

struct Artwork: View {
  @Environment(\.palette) private var palette
  let url: URL?
  let size: CGFloat
  var round = false
  @State private var image: CGImage?

  var body: some View {
    ZStack {
      if let image {
        Image(decorative: image, scale: 1).resizable().scaledToFill()
      } else {
        Color.secondary.opacity(0.09)
        Image(systemName: "music.note").font(.system(size: size * 0.33)).foregroundStyle(.tertiary)
      }
    }
    .frame(width: size, height: size)
    .clipShape(
      RoundedRectangle(
        cornerRadius: round ? size / 2 : min(palette.theme.radius, size * 0.19), style: .continuous)
    )
    .accessibilityHidden(true)
    .task(id: url) {
      image = nil
      guard let url, !Task.isCancelled else { return }
      let loaded = await CoverCache.shared.image(at: url)
      if !Task.isCancelled { image = loaded }
    }
  }
}

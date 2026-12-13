import Music
import Playback
import SwiftUI

struct RollingLyrics: View {
  @Environment(Player.self) private var player
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @State private var position: TimedLyrics.Position?
  @State private var browsing = false
  let lyrics: TimedLyrics
  let expanded: Bool
  let offset: Double

  var body: some View {
    GeometryReader { proxy in
      ScrollViewReader { reader in
        ScrollView {
          LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(lyrics.lines.indices, id: \.self) { index in
              let line = lyrics.lines[index]
              Button {
                player.seek(to: line.start - offset)
                if browsing && position?.anchor == index { follow(index, reader) }
                browsing = false
              } label: {
                LyricLabel(
                  line: line, active: position?.active == index, expanded: expanded, offset: offset
                )
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, expanded ? 13 : 9)
                .contentShape(Rectangle())
              }
              .buttonStyle(.plain).disabled(!player.canSeek)
              .accessibilityLabel(Text(verbatim: line.text))
              .accessibilityAddTraits(position?.active == index ? .isSelected : [])
              .id(index)
            }
          }
          .padding(.horizontal, expanded ? 26 : 16)
          .padding(.vertical, max(0, proxy.size.height * 0.43))
        }
        .scrollIndicators(.hidden)
        .mask(
          LinearGradient(
            colors: [.clear, .black, .black, .black, .black, .black, .clear],
            startPoint: .top, endPoint: .bottom)
        )
        .onLyricScroll { browsing = true }
        .background {
          PlaybackClock(offset: offset, next: { lyrics.position(at: $0).nextChange }) { time in
            Color.clear.onChange(of: lyrics.position(at: time), initial: true) { _, value in
              let initial = position == nil
              let needsScroll = position?.anchor != value.anchor
              position = value
              if needsScroll && !browsing { follow(value.anchor, reader, animated: !initial) }
            }
          }
        }
        .overlay(alignment: .bottom) {
          if browsing {
            Button("Follow Playback", systemImage: "arrow.uturn.backward") {
              browsing = false
              follow(position?.anchor ?? 0, reader)
            }.actionButton().padding(.bottom, 12)
          }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: browsing)
      }
    }
  }

  private func follow(_ index: Int, _ reader: ScrollViewProxy, animated: Bool = true) {
    withAnimation(animated && !reduceMotion ? .smooth(duration: 0.32) : nil) {
      reader.scrollTo(index, anchor: .center)
    }
  }
}

extension View {
  @ViewBuilder fileprivate func onLyricScroll(_ action: @escaping () -> Void) -> some View {
    if #available(macOS 15, *) {
      onScrollPhaseChange { _, phase in
        if phase == .interacting { action() }
      }
    } else {
      self
    }
  }
}

private struct LyricLabel: View {
  @Environment(\.palette) private var palette
  let line: TimedLyrics.Line
  let active: Bool
  let expanded: Bool
  let offset: Double

  var body: some View {
    Group {
      if active && !line.words.isEmpty {
        PlaybackClock(
          offset: offset,
          next: { time in
            line.words.first { $0.start > time }?.start ?? .infinity
          }
        ) { time in
          let count = line.words.prefix { $0.start <= time }.count
          HighlightedWords(line: line, count: count, tint: palette.accent).equatable()
        }
      } else {
        Text(verbatim: line.text)
          .foregroundStyle(active ? Color.primary : Color.primary.opacity(0.46))
      }
    }
    .font(.system(size: expanded ? 25 : 17, weight: .bold, design: .rounded))
    .lineSpacing(expanded ? 6 : 4)
    .fixedSize(horizontal: false, vertical: true)
  }
}

private struct HighlightedWords: View, Equatable {
  let line: TimedLyrics.Line
  let count: Int
  let tint: Color

  nonisolated static func == (lhs: Self, rhs: Self) -> Bool {
    lhs.count == rhs.count && lhs.tint == rhs.tint && lhs.line.start == rhs.line.start
      && lhs.line.text == rhs.line.text
  }

  var body: some View {
    var text = AttributedString(line.words.prefix(count).map(\.text).joined())
    text.foregroundColor = tint
    text += AttributedString(line.words.dropFirst(count).map(\.text).joined())
    return Text(text)
  }
}

// Stop extrapolating if media samples stall. A new sample, pause or seek
// replaces the pending boundary without running a display clock.
private struct PlaybackClock<Content: View>: View {
  @Environment(Player.self) private var player
  @State private var tick = Date.now
  let offset: Double
  let next: (Double) -> Double
  @ViewBuilder let content: (Double) -> Content

  var body: some View {
    let playing = player.phase == .playing
    let base = player.timeline.elapsed + offset
    let sampled = player.timeline.sampledAt
    let time = base + (playing ? min(0.6, max(0, tick.timeIntervalSince(sampled))) : 0)
    let delay = playing ? next(time) - base : .infinity
    let deadline = delay <= 0.6 ? sampled.addingTimeInterval(delay) : nil
    content(time).task(id: deadline) {
      guard let deadline else { return }
      try? await Task.sleep(for: .seconds(max(0, deadline.timeIntervalSinceNow)))
      if !Task.isCancelled { tick = .now }
    }
  }
}

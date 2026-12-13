import QuartzCore
import SwiftUI

// Crossfade the existing backing layer so the table, text editor and
// playback surface stay mounted and only lay out the new style once.
struct ThemeTransition: NSViewRepresentable {
  let palette: Palette
  @Environment(\.accessibilityReduceMotion) private var reduceMotion

  final class Anchor: NSView {
    var previous: Palette?
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
  }

  func makeNSView(context: Context) -> Anchor { Anchor() }

  func updateNSView(_ view: Anchor, context: Context) {
    let previous = view.previous
    view.previous = palette
    guard !reduceMotion, let previous, previous != palette,
      let layer = view.window?.contentView?.layer
    else { return }
    let fade = CATransition()
    fade.type = .fade
    fade.duration = previous.theme == palette.theme ? 0.25 : 0.32
    fade.timingFunction = CAMediaTimingFunction(controlPoints: 0.22, 0.68, 0.28, 1)
    layer.add(fade, forKey: kCATransition)
  }
}

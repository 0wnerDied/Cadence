import SwiftUI

struct PlaybackSlider: View {
  @Binding var value: Double
  var limit: Double = 1
  var onEditingChanged: (Bool) -> Void = { _ in }

  @Environment(\.palette) private var palette
  @Environment(\.isEnabled) private var enabled
  @Environment(\.layoutDirection) private var direction
  @State private var editing = false
  @State private var hovering = false
  @GestureState private var dragging = false
  @FocusState private var focused: Bool

  var body: some View {
    if palette.theme == .apple {
      Slider(value: $value, in: 0...limit, onEditingChanged: onEditingChanged)
        .controlSize(.small)
    } else {
      GeometryReader { proxy in
        let width = max(1, proxy.size.width)
        let fraction = min(1, max(0, value / limit))
        track(width: width, fraction: fraction)
          .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
          .contentShape(Rectangle())
          .gesture(
            DragGesture(minimumDistance: 0)
              .updating($dragging) { _, active, _ in active = true }
              .onChanged { event in
                if !editing {
                  focused = true
                  editing = true
                  onEditingChanged(true)
                }
                let x = min(1, max(0, event.location.x / width))
                value = limit * (direction == .rightToLeft ? 1 - x : x)
              }
              .onEnded { _ in finish() }
          )
      }
      .frame(height: 20)
      .onChange(of: dragging) { _, active in if !active { finish() } }
      .onDisappear { finish() }
      .onHover { hovering = $0 }
      .opacity(enabled ? 1 : 0.4)
      .focusable()
      .focused($focused)
      .onKeyPress(keys: [.leftArrow, .rightArrow], phases: [.down, .repeat]) { key in
        guard key.modifiers.subtracting(.numericPad).isEmpty else { return .ignored }
        let forward = (key.key == .rightArrow) == (direction == .leftToRight)
        adjust(value + (forward ? 1 : -1) * min(5, limit * 0.05))
        return .handled
      }
      .accessibilityRepresentation {
        Slider(value: Binding(get: { value }, set: adjust), in: 0...limit)
      }
    }
  }

  private func adjust(_ next: Double) {
    guard enabled else { return }
    onEditingChanged(true)
    value = min(limit, max(0, next))
    onEditingChanged(false)
  }

  private func finish() {
    guard editing else { return }
    editing = false
    onEditingChanged(false)
  }

  @ViewBuilder private func track(width: CGFloat, fraction: CGFloat) -> some View {
    let active = enabled && (hovering || editing)
    if palette.theme == .material {
      let x = max(0, width - 4) * fraction
      HStack(spacing: 0) {
        Capsule().fill(palette.accent).frame(width: max(0, x - 3), height: 7)
        Spacer(minLength: 0)
        Capsule().fill(palette.accent.opacity(0.21))
          .frame(width: max(0, width - x - 7), height: 7)
      }
      .overlay(alignment: .leading) {
        Capsule().fill(palette.accent).frame(width: 4, height: active ? 20 : 17)
          .padding(.leading, x)
      }
    } else {
      Capsule().fill(.primary.opacity(0.24)).frame(height: 4)
        .overlay(alignment: .leading) {
          Capsule().fill(active ? palette.accent : Color.primary)
            .frame(width: width * fraction)
        }
        .overlay(alignment: .leading) {
          if active {
            Circle().fill(.primary).frame(width: 11, height: 11)
              .padding(.leading, max(0, width - 11) * fraction)
          }
        }
    }
  }
}

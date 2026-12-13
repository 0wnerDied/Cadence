import SwiftUI

struct NavigationTabs<Value: Hashable, Content: View>: View {
  let title: LocalizedStringKey
  @Binding var selection: Value
  let options: [Value]
  let label: (Value) -> Content

  @Namespace private var highlight
  @FocusState private var focused: Value?
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.palette) private var palette
  @Environment(\.layoutDirection) private var direction

  var body: some View {
    ViewThatFits(in: .horizontal) {
      bar.fixedSize()
      Menu {
        Picker(title, selection: $selection) {
          ForEach(options, id: \.self) { value in label(value).tag(value) }
        }.pickerStyle(.inline)
      } label: {
        HStack(spacing: 8) {
          label(selection)
          Image(systemName: "chevron.down").imageScale(.small)
        }.padding(.horizontal, 12).frame(height: 32)
      }
      .menuStyle(.borderlessButton).menuIndicator(.hidden)
      .tint(.primary).fixedSize().controlSurface().accessibilityLabel(title)
    }
  }

  private func foreground(selected: Bool) -> Color {
    guard selected else { return .primary.opacity(0.78) }
    switch palette.theme {
    case .apple: return .primary
    case .spotify: return palette.onSelected
    case .material: return palette.accent
    }
  }

  @ViewBuilder private func indicator(selected: Bool) -> some View {
    if palette.theme == .spotify { Capsule().fill(palette.container) }
    if selected {
      Group {
        switch palette.theme {
        case .apple: Capsule().fill(Color.primary.opacity(0.14))
        case .spotify: Capsule().fill(palette.selected)
        case .material:
          Capsule().fill(palette.accent).frame(height: 3)
            .padding(.horizontal, 12).frame(maxHeight: .infinity, alignment: .bottom)
        }
      }
      .matchedGeometryEffect(id: "selection", in: highlight)
    }
  }

  @ViewBuilder private var bar: some View {
    let row = HStack(spacing: palette.theme == .spotify ? 7 : 0) {
      ForEach(options, id: \.self) { value in
        let selected = selection == value
        Button {
          if !selected { selection = value }
        } label: {
          label(value)
            .font(.body.weight(.medium))
            .lineLimit(1)
            .foregroundStyle(foreground(selected: selected))
            .padding(.horizontal, 14)
            .frame(minWidth: 60, minHeight: palette.theme == .material ? 40 : 30)
            .background { indicator(selected: selected) }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .contentShape(.focusEffect, Capsule())
        .focused($focused, equals: value)
        .accessibilityAddTraits(selected ? .isSelected : [])
      }
    }
    .padding(palette.theme == .apple ? 3 : 0)
    .tint(nil)
    .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: selection)
    .accessibilityElement(children: .contain)
    .accessibilityLabel(title)
    .onKeyPress(keys: [.leftArrow, .rightArrow]) { key in
      guard key.modifiers.subtracting(.numericPad).isEmpty,
        let focused, let index = options.firstIndex(of: focused)
      else { return .ignored }
      let next = (key.key == .rightArrow) == (direction == .leftToRight) ? index + 1 : index - 1
      guard options.indices.contains(next) else { return .handled }
      self.focused = options[next]
      selection = options[next]
      return .handled
    }

    row.controlSurface(.tabs)
  }
}

extension View {
  func controlSurface(_ role: ControlSurface = .secondary) -> some View {
    background { SurfaceBackground(role: role).allowsHitTesting(false) }
  }

  func actionButton(prominent: Bool = false) -> some View {
    buttonStyle(ActionStyle(prominent: prominent, iconOnly: false))
  }

  func iconButton(prominent: Bool = false) -> some View {
    labelStyle(.iconOnly).buttonStyle(ActionStyle(prominent: prominent, iconOnly: true))
  }
}

private struct ActionStyle: ButtonStyle {
  @Environment(\.palette) private var palette
  @Environment(\.isEnabled) private var enabled
  let prominent: Bool
  let iconOnly: Bool

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(.body.weight(palette.theme == .spotify ? .bold : .medium)).lineLimit(1)
      .foregroundStyle(prominent ? palette.onAction : Color.primary)
      .padding(.horizontal, iconOnly ? 0 : (palette.theme == .apple ? 15 : 18))
      .frame(minWidth: iconOnly ? 34 : 32, minHeight: palette.theme == .apple ? 32 : 36)
      .contentShape(Capsule())
      .controlSurface(prominent ? .prominent : .secondary)
      .contentShape(.focusEffect, Capsule())
      .opacity(enabled ? (configuration.isPressed ? 0.76 : 1) : 0.45)
  }
}

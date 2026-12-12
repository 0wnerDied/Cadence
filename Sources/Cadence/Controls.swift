import SwiftUI

struct NavigationTabs<Value: Hashable, Content: View>: View {
  let title: LocalizedStringKey
  @Binding var selection: Value
  let options: [Value]
  let label: (Value) -> Content

  @Namespace private var highlight
  @FocusState private var focused: Value?
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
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
      .tint(.primary).fixedSize().controlGlass().accessibilityLabel(title)
    }
  }

  // Only the container owns a material. The selection is a flat moving highlight.
  @ViewBuilder private var bar: some View {
    let row = HStack(spacing: 0) {
      ForEach(options, id: \.self) { value in
        let selected = selection == value
        Button {
          if !selected { selection = value }
        } label: {
          label(value)
            .font(.body.weight(.medium))
            .lineLimit(1)
            .foregroundStyle(.primary.opacity(selected ? 1 : 0.78))
            .padding(.horizontal, 14)
            .frame(minWidth: 60, minHeight: 30)
            .background {
              if selected {
                Capsule().fill(Color.primary.opacity(0.14))
                  .matchedGeometryEffect(id: "selection", in: highlight)
              }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .contentShape(.focusEffect, Capsule())
        .focused($focused, equals: value)
        .accessibilityAddTraits(selected ? .isSelected : [])
      }
    }
    .padding(3)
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

    row.controlGlass()
  }
}

extension View {
  func controlGlass(tint: Color? = nil, interactive: Bool = false) -> some View {
    controlGlass(in: Capsule(), tint: tint, interactive: interactive)
  }

  @ViewBuilder func controlGlass<S: Shape>(
    in shape: S, tint: Color? = nil, interactive: Bool = false
  ) -> some View {
    #if compiler(>=6.2)
      if #available(macOS 26, *) {
        glassEffect(.regular.tint(tint).interactive(interactive), in: shape)
      } else {
        background(.regularMaterial, in: shape).background(tint ?? .clear, in: shape)
      }
    #else
      background(.regularMaterial, in: shape).background(tint ?? .clear, in: shape)
    #endif
  }

  func actionButton(prominent: Bool = false) -> some View {
    buttonStyle(GlassAction(prominent: prominent, iconOnly: false))
  }

  func iconButton(prominent: Bool = false) -> some View {
    labelStyle(.iconOnly).buttonStyle(GlassAction(prominent: prominent, iconOnly: true))
  }
}

private struct GlassAction: ButtonStyle {
  @Environment(\.palette) private var palette
  @Environment(\.appearsActive) private var active
  @Environment(\.isEnabled) private var enabled
  let prominent: Bool
  let iconOnly: Bool

  func makeBody(configuration: Configuration) -> some View {
    configuration.label
      .font(.body.weight(.medium)).lineLimit(1)
      .foregroundStyle(prominent && active && enabled ? palette.onAccent : Color.primary)
      .padding(.horizontal, iconOnly ? 0 : 15)
      .frame(minWidth: 32, minHeight: 32)
      .contentShape(Capsule())
      .controlGlass(
        tint: prominent && active && enabled ? palette.accent : nil, interactive: enabled
      )
      .contentShape(.focusEffect, Capsule())
      .opacity(enabled ? (configuration.isPressed ? 0.76 : 1) : 0.45)
  }
}

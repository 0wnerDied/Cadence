import SwiftUI

struct NavigationTabs<Value: Hashable>: View {
  let title: LocalizedStringKey
  @Binding var selection: Value
  let options: [Value]
  let label: (Value) -> Text

  @Namespace private var highlight
  @FocusState private var focused: Value?
  @Environment(\.accessibilityReduceMotion) private var reduceMotion
  @Environment(\.layoutDirection) private var direction

  var body: some View {
    ViewThatFits(in: .horizontal) {
      bar.fixedSize()
      Picker(title, selection: $selection) {
        ForEach(options, id: \.self) { value in label(value).tag(value) }
      }
      .labelsHidden().pickerStyle(.menu).controlSize(.large).tint(nil).fixedSize()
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

    #if compiler(>=6.2)
      if #available(macOS 26, *) {
        row.glassEffect(.regular, in: .capsule)
      } else {
        row.background(.regularMaterial, in: Capsule())
      }
    #else
      row.background(.regularMaterial, in: Capsule())
    #endif
  }
}

extension View {
  func actionButton(prominent: Bool = false) -> some View {
    actionStyle(prominent: prominent).buttonBorderShape(.capsule).controlSize(.large)
  }

  @ViewBuilder private func actionStyle(prominent: Bool) -> some View {
    #if compiler(>=6.2)
      if #available(macOS 26, *) {
        if prominent {
          buttonStyle(.glassProminent)
        } else {
          buttonStyle(.glass).tint(nil)
        }
      } else {
        borderedAction(prominent: prominent)
      }
    #else
      borderedAction(prominent: prominent)
    #endif
  }

  @ViewBuilder private func borderedAction(prominent: Bool) -> some View {
    if prominent {
      buttonStyle(.borderedProminent)
    } else {
      buttonStyle(.bordered)
    }
  }
}

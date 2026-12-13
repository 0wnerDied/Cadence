import SwiftUI

enum ControlSurface {
  case toolbar, transport, tabs, selection, field, secondary, prominent, popup, floating, inspector
}

struct SurfaceBackground: View {
  @Environment(\.palette) private var palette
  @Environment(\.accessibilityReduceTransparency) private var opaque
  @Environment(\.colorSchemeContrast) private var contrast
  let role: ControlSurface

  private var fill: Color {
    switch role {
    case .selection: palette.selected
    case .prominent: palette.action
    case .popup, .floating: palette.theme == .material ? palette.container : palette.surface
    case .inspector: palette.surface
    case .secondary: palette.theme == .material ? palette.selected : palette.container
    default: palette.container
    }
  }

  private var grouped: Bool {
    role == .toolbar || role == .transport || role == .tabs
  }

  private var radius: CGFloat {
    switch role {
    case .popup: palette.theme == .spotify ? 10 : 20
    case .inspector: palette.theme.radius + 8
    default: 0
    }
  }

  var body: some View {
    if !grouped || palette.theme == .apple {
      if radius > 0 {
        surface(in: RoundedRectangle(cornerRadius: radius, style: .continuous))
      } else {
        surface(in: Capsule())
      }
    }
  }

  @ViewBuilder private func surface<S: InsettableShape>(in shape: S) -> some View {
    let floating = role == .popup || role == .floating
    let highContrast = contrast == .increased
    Group {
      if palette.theme != .apple || opaque || highContrast {
        shape.fill(fill)
      } else if floating || role == .inspector {
        // Frost the content behind text once, then lift its contrast.
        shape.fill(.regularMaterial)
          .overlay(shape.fill(fill.opacity(floating ? 0.60 : 0.32)))
      } else {
        glass(in: shape)
      }
    }
    .overlay {
      if highContrast || floating {
        shape.strokeBorder(.primary.opacity(highContrast ? 0.52 : 0.10), lineWidth: 1)
      }
    }
    .shadow(
      color: .black.opacity(floating ? (palette.mode == .dark ? 0.28 : 0.10) : 0),
      radius: floating ? 12 : 0, y: floating ? 5 : 0)
  }

  @ViewBuilder private func glass<S: Shape>(in shape: S) -> some View {
    let tint: Color? =
      switch role {
      case .prominent: palette.action
      case .selection: palette.accent.opacity(0.16)
      default: nil
      }
    #if compiler(>=6.2)
      if #available(macOS 26, *) {
        Color.clear.glassEffect(.regular.tint(tint), in: shape)
      } else {
        shape.fill(.regularMaterial).overlay(shape.fill(tint ?? .clear))
      }
    #else
      shape.fill(.regularMaterial).overlay(shape.fill(tint ?? .clear))
    #endif
  }
}

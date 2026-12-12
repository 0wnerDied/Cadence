import Music
import SwiftUI

enum Appearance: String, CaseIterable {
  case system, light, dark

  var title: LocalizedStringKey {
    switch self {
    case .system: "System"
    case .light: "Light"
    case .dark: "Dark"
    }
  }

  var scheme: ColorScheme? {
    switch self {
    case .system: nil
    case .light: .light
    case .dark: .dark
    }
  }

  var icon: String {
    switch self {
    case .system: "circle.lefthalf.filled"
    case .light: "sun.max"
    case .dark: "moon"
    }
  }
}

enum Theme: String, CaseIterable {
  case apple, spotify, material

  var name: String {
    switch self {
    case .apple: "Apple Music"
    case .spotify: "Spotify"
    case .material: "Material Design"
    }
  }

  var radius: CGFloat {
    switch self {
    case .apple: 11
    case .spotify: 6
    case .material: 22
    }
  }

  var railWidth: CGFloat {
    switch self {
    case .apple: 74
    case .spotify: 68
    case .material: 86
    }
  }

  var spacing: CGFloat {
    switch self {
    case .apple: 20
    case .spotify: 16
    case .material: 18
    }
  }

  var title: Font {
    switch self {
    case .apple: .system(size: 22, weight: .bold)
    case .spotify: .system(size: 23, weight: .heavy)
    case .material: .system(size: 23, weight: .semibold, design: .rounded)
    }
  }
}

struct Palette: Equatable {
  let theme: Theme
  let mode: ColorScheme

  private func color(light: Int, dark: Int) -> Color {
    let value = mode == .dark ? dark : light
    return Color(
      red: Double((value >> 16) & 0xff) / 255,
      green: Double((value >> 8) & 0xff) / 255,
      blue: Double(value & 0xff) / 255)
  }

  var base: Color {
    switch theme {
    case .apple: color(light: 0xf5f5f7, dark: 0x1d1d20)
    case .spotify: color(light: 0xeff1ef, dark: 0x080a09)
    case .material: color(light: 0xedeaf6, dark: 0x201e28)
    }
  }

  var surface: Color {
    switch theme {
    case .apple: color(light: 0xffffff, dark: 0x151517)
    case .spotify: color(light: 0xffffff, dark: 0x141514)
    case .material: color(light: 0xfaf8ff, dark: 0x15141d)
    }
  }

  var accent: Color {
    switch theme {
    case .apple: color(light: 0xd92342, dark: 0xff526b)
    case .spotify: color(light: 0x087d3e, dark: 0x1ed760)
    case .material: color(light: 0x625195, dark: 0xcbbcff)
    }
  }

  var onAccent: Color {
    if theme == .apple || mode == .light { return .white }
    return surface
  }

  var backdrop: LinearGradient {
    let opacity: Double
    switch theme {
    case .apple: opacity = 0
    case .spotify: opacity = 0.12
    case .material: opacity = 0.09
    }
    return LinearGradient(
      colors: [accent.opacity(opacity), .clear, .clear],
      startPoint: .topLeading, endPoint: .bottomTrailing)
  }
}

extension EnvironmentValues {
  @Entry var palette = Palette(theme: .apple, mode: .light)
}

struct InterfaceLanguageMenu: View {
  @AppStorage(InterfaceLanguage.key) private var language = InterfaceLanguage.system

  var body: some View {
    Menu {
      Picker("Interface Language", selection: $language) {
        Text("System").tag(InterfaceLanguage.system)
        Text(verbatim: "简体中文").tag(InterfaceLanguage.simplifiedChinese)
        Text(verbatim: "English").tag(InterfaceLanguage.english)
      }.pickerStyle(.inline)
    } label: {
      Label("Interface Language", systemImage: "globe")
    }
  }
}

struct AppearanceMenus: View {
  @AppStorage("theme") private var theme = Theme.apple
  @AppStorage("appearance") private var appearance = Appearance.system
  var body: some View {
    Menu {
      Picker("Theme", selection: $theme) {
        ForEach(Theme.allCases, id: \.self) { option in
          Text(verbatim: option.name).tag(option)
        }
      }.pickerStyle(.inline)
    } label: {
      Label("Theme", systemImage: "paintpalette")
    }
    .help("Theme")
    Menu {
      Picker("Appearance", selection: $appearance) {
        ForEach(Appearance.allCases, id: \.self) { option in
          Label(option.title, systemImage: option.icon).tag(option)
        }
      }.pickerStyle(.inline)
      Divider()
      InterfaceLanguageMenu()
    } label: {
      Label("Appearance", systemImage: appearance.icon)
    }
    .help("Appearance")
  }
}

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

  private func value<T>(apple: T, spotify: T, material: T) -> T {
    switch self {
    case .apple: apple
    case .spotify: spotify
    case .material: material
    }
  }

  var name: String { value(apple: "Apple Music", spotify: "Spotify", material: "Material Design") }
  var radius: CGFloat { value(apple: 11, spotify: 8, material: 24) }
  var railWidth: CGFloat { value(apple: 74, spotify: 88, material: 76) }
  var spacing: CGFloat { value(apple: 20, spotify: 16, material: 18) }

  var heading: Font {
    switch self {
    case .apple: .largeTitle.bold()
    case .spotify: .system(size: 29, weight: .heavy)
    case .material: .system(size: 28, weight: .medium, design: .rounded)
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

final class Palette: Equatable, Sendable {
  static let standard = Palette(theme: .apple, mode: .light)

  static func == (lhs: Palette, rhs: Palette) -> Bool {
    lhs.theme == rhs.theme && lhs.mode == rhs.mode
  }

  let theme: Theme
  let mode: ColorScheme

  let base, surface, accent, container, selected, onSelected, action: Color

  init(theme: Theme, mode: ColorScheme) {
    self.theme = theme
    self.mode = mode
    func color(_ light: Int, _ dark: Int) -> Color {
      let value = mode == .dark ? dark : light
      return Color(
        red: Double((value >> 16) & 0xff) / 255,
        green: Double((value >> 8) & 0xff) / 255,
        blue: Double(value & 0xff) / 255)
    }
    switch theme {
    case .apple:
      base = color(0xf5f5f7, 0x1d1d20)
      surface = color(0xffffff, 0x151517)
      accent = color(0xd92342, 0xff526b)
      container = color(0xe6e6eb, 0x35353a)
      selected = color(0xfbe0e6, 0x4c2530)
      onSelected = accent
    case .spotify:
      base = color(0xf0f1f2, 0x000000)
      surface = color(0xffffff, 0x121212)
      accent = color(0x087d3e, 0x1ed760)
      container = color(0xe1e3e5, 0x292929)
      selected = color(0x171717, 0xffffff)
      onSelected = color(0xffffff, 0x111111)
    case .material:
      base = color(0xf3eef9, 0x16141c)
      surface = color(0xfffbff, 0x211e27)
      accent = color(0x6447a5, 0xd0bcff)
      container = color(0xe9e2f1, 0x35313e)
      selected = color(0xe7dcff, 0x503c74)
      onSelected = color(0x412875, 0xf3ebff)
    }
    action = theme == .spotify ? Color(red: 0.12, green: 0.84, blue: 0.38) : accent
  }

  var onAccent: Color { theme == .apple || mode == .light ? .white : surface }
  var onAction: Color { theme == .spotify ? .black : onAccent }

  var backdrop: LinearGradient {
    let opacity = theme == .spotify ? 0.09 : 0
    return LinearGradient(
      colors: [accent.opacity(opacity), .clear, .clear],
      startPoint: .topLeading, endPoint: .bottomTrailing)
  }
}

extension EnvironmentValues {
  @Entry var palette = Palette.standard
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

import Foundation

package enum InterfaceLanguage: String, Sendable {
  case system
  case simplifiedChinese = "zh-Hans"
  case english = "en"

  package static let key = "interfaceLanguage"

  package var locale: Locale {
    self == .system ? .autoupdatingCurrent : Locale(identifier: rawValue)
  }
}

extension String {
  // Errors and notifications can be created outside the SwiftUI environment.
  package init(interface resource: LocalizedStringResource) {
    var message = resource
    if let raw = UserDefaults.standard.string(forKey: InterfaceLanguage.key),
      let language = InterfaceLanguage(rawValue: raw)
    {
      message.locale = language.locale
    }
    self.init(localized: message)
  }
}

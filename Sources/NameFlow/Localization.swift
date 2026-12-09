import Foundation
import RenameCore

/// Match the core's resolved app language, including explicit macOS per-app languages.
func L(_ key: String) -> String {
    let language = CoreLocalization.language
    guard let path = Bundle.module.path(forResource: language, ofType: "lproj"), let bundle = Bundle(path: path) else { return key }
    return bundle.localizedString(forKey: key, value: key, table: nil)
}
func LF(_ key: String, _ arguments: CVarArg...) -> String {
    String(format: L(key), locale: Locale.current, arguments: arguments)
}

import Foundation
import RenameCore

/// The app interface is always Korean, independent of macOS language settings.
func L(_ key: String) -> String {
    guard let path = Bundle.module.path(forResource: "ko", ofType: "lproj"), let bundle = Bundle(path: path) else { return key }
    return bundle.localizedString(forKey: key, value: key, table: nil)
}
func LF(_ key: String, _ arguments: CVarArg...) -> String {
    String(format: L(key), locale: Locale(identifier: "ko_KR"), arguments: arguments)
}

import Foundation

/// nameflow presents its own interface and validation errors in Korean.
public enum CoreLocalization {
    public static let language = "ko"
    // Preserve the existing API for clients; language no longer changes messages.
    static func message(_ source: String, language: String = CoreLocalization.language) -> String { source }
}

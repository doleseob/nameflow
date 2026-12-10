import Foundation

/// Shared character-position semantics for native text selections and grouped drafts.
public enum FilenameSelection {
    public static func graphemeRanges(in text: String, utf16Ranges: [NSRange]) throws -> [Range<Int>] {
        var offsets: [Int: Int] = [:]
        for (position, index) in text.indices.enumerated() { offsets[index.utf16Offset(in: text)] = position }
        offsets[text.utf16.count] = text.count
        let selected = utf16Ranges.count == 1 ? utf16Ranges : utf16Ranges.filter { $0.length > 0 }
        let ranges = try selected.map { range -> Range<Int> in
            guard range.location != NSNotFound, range.location >= 0, range.length <= Int.max - range.location,
                  let start = offsets[range.location], let end = offsets[range.location + range.length] else {
                throw RenameError("선택 범위가 겹치거나 올바르지 않습니다: \(text)")
            }
            return start..<end
        }
        return try validated(ranges, count: text.count, text: text)
    }
    public static func replacing(_ text: String, ranges: [Range<Int>], with replacement: String) throws -> String {
        let sorted = try validated(ranges, count: text.count, text: text)
        if sorted.count == 1, sorted[0].isEmpty, replacement.isEmpty { return text }
        var characters = Array(text)
        for range in sorted.reversed() { characters.replaceSubrange(range, with: Array(replacement)) }
        return String(characters).precomposedStringWithCanonicalMapping
    }
    private static func validated(_ ranges: [Range<Int>], count: Int, text: String) throws -> [Range<Int>] {
        guard !ranges.isEmpty else { throw RenameError("선택 범위가 겹치거나 올바르지 않습니다: \(text)") }
        let sorted = ranges.sorted { $0.lowerBound < $1.lowerBound }
        if sorted.count == 1, let caret = sorted.first, caret.isEmpty {
            guard caret.lowerBound >= 0, caret.upperBound <= count else { throw RenameError("선택 범위가 겹치거나 올바르지 않습니다: \(text)") }
            return sorted
        }
        var previousEnd = 0
        for range in sorted {
            guard !range.isEmpty, range.lowerBound >= previousEnd, range.lowerBound >= 0, range.upperBound <= count else {
                throw RenameError("선택 범위가 겹치거나 올바르지 않습니다: \(text)")
            }
            previousEnd = range.upperBound
        }
        return sorted
    }
}

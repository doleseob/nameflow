import Foundation
import Darwin

public enum RenameMode: String, CaseIterable, Sendable { case numbered, replace, selection, normalize }
public struct RenameOptions: Sendable {
    public var baseName: String
    public var separator: String
    public var start: Int
    public var digits: Int
    public var mode: RenameMode
    public var find: String
    public var replacement: String
    public var selections: [String: [Range<Int>]]
    public var normalizeOnly: Bool {
        get { mode == .normalize }
        set { mode = newValue ? .normalize : .numbered }
    }
    public init(baseName: String = "", separator: String = "_", start: Int = 1, digits: Int = 3, normalizeOnly: Bool = false, mode: RenameMode = .numbered, find: String = "", replacement: String = "", selections: [String: [Range<Int>]] = [:]) {
        self.baseName = baseName; self.separator = separator; self.start = start; self.digits = digits
        self.mode = normalizeOnly ? .normalize : mode; self.find = find; self.replacement = replacement; self.selections = selections
    }
}
public struct RenameEntry: Identifiable, Sendable {
    public let id: UUID
    public let source: URL
    public let destination: URL
    fileprivate let snapshot: Identity?
    func retargetedBaseline() -> RenameEntry {
        if let snapshot { return RenameEntry(source: destination, destination: destination, snapshot: snapshot) }
        return RenameEntry(source: destination, destination: destination)
    }
    public var originalName: String { source.lastPathComponent }
    public var newName: String { destination.lastPathComponent }
    public init(source: URL, destination: URL) { self.id = UUID(); self.source = source; self.destination = destination; self.snapshot = nil }
    fileprivate init(source: URL, destination: URL, snapshot: Identity) { self.id = UUID(); self.source = source; self.destination = destination; self.snapshot = snapshot }
}
public struct RenameError: LocalizedError, Sendable {
    public let message: String
    public var errorDescription: String? { message }
    public init(_ message: String) { self.message = CoreLocalization.message(message) }
}
fileprivate struct Identity: Equatable, Sendable {
    let device: Int32
    let inode: UInt64
    let size: Int64
    let seconds: Int
    let nanos: Int
}
private func identity(_ url: URL) throws -> Identity {
    var info = stat()
    guard url.path.withCString({ lstat($0, &info) }) == 0 else { throw RenameError("파일을 읽을 수 없습니다: \(url.path)") }
    guard (info.st_mode & S_IFMT) == S_IFREG else { throw RenameError("일반 파일만 지원합니다: \(url.lastPathComponent)") }
    return Identity(device: info.st_dev, inode: info.st_ino, size: info.st_size, seconds: info.st_mtimespec.tv_sec, nanos: info.st_mtimespec.tv_nsec)
}
// Foundation fileURL/appendingPathComponent uses decomposed filesystem spelling on macOS.
// A percent-encoded file URL retains the intended UTF-8 bytes for the POSIX rename.
private func preservingURL(parent: URL, name: String) -> URL {
    let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
    let encoded = name.addingPercentEncoding(withAllowedCharacters: allowed)!
    let prefix = parent.absoluteString.hasSuffix("/") ? parent.absoluteString : parent.absoluteString + "/"
    return URL(string: prefix + encoded)!
}
private func key(_ name: String) -> String { name.precomposedStringWithCanonicalMapping.lowercased() }
private func sameSpelling(_ a: URL, _ b: URL) -> Bool { Array(a.path.utf8) == Array(b.path.utf8) }
private func moveExclusive(_ source: URL, _ destination: URL) throws {
    let result = source.path.withCString { s in destination.path.withCString { d in renamex_np(s, d, UInt32(RENAME_EXCL)) } }
    guard result == 0 else { throw RenameError("이름 변경 실패: \(source.lastPathComponent) → \(destination.lastPathComponent) (\(String(cString: strerror(errno))))") }
}

public final class RenameEngine {
    private var previous: [(entry: RenameEntry, identity: Identity)] = []
    public var canUndo: Bool { !previous.isEmpty }
    public init() {}
    // Internal fault injection verifies rollback without touching user files.
    var beforeMove: ((Int) throws -> Void)?
    public func preview(urls: [URL], options: RenameOptions) throws -> [RenameEntry] {
        if options.mode == .numbered {
            guard options.start >= 0, (1...12).contains(options.digits), urls.count <= Int.max - options.start else { throw RenameError("시작 번호와 자릿수를 확인해 주세요.") }
            guard !options.baseName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw RenameError("기본 이름을 입력해 주세요.") }
            guard !(options.baseName + options.separator).contains(where: { $0 == "/" || $0 == ":" || $0 == "\0" }) else { throw RenameError("이름에 /, :, 빈 문자를 사용할 수 없습니다.") }
        }
        if options.mode == .replace, options.find.isEmpty { throw RenameError("찾을 문자열을 입력해 주세요.") }
        let entries = try capture(urls: urls).enumerated().map { index, baseline -> RenameEntry in
            let source = baseline.source
            let suppliedIdentity = baseline.snapshot!
            let name: String
            switch options.mode {
            case .normalize:
                name = source.lastPathComponent.precomposedStringWithCanonicalMapping
            case .selection:
                let ext = source.pathExtension
                let stem = ext.isEmpty ? source.lastPathComponent : String(source.lastPathComponent.dropLast(ext.count + 1))
                let ranges = (options.selections[source.path] ?? []).sorted { $0.lowerBound < $1.lowerBound }
                if ranges.isEmpty { name = source.lastPathComponent }
                else {
                    let count = stem.count
                    var lastEnd = 0
                    for range in ranges {
                        guard range.lowerBound >= lastEnd, range.lowerBound >= 0, range.upperBound <= count, !range.isEmpty else { throw RenameError("선택 범위가 겹치거나 올바르지 않습니다: \(source.lastPathComponent)") }
                        lastEnd = range.upperBound
                    }
                    var characters = Array(stem)
                    for range in ranges.reversed() { characters.replaceSubrange(range, with: Array(options.replacement)) }
                    let replaced = String(characters).precomposedStringWithCanonicalMapping
                    guard !replaced.isEmpty else { throw RenameError("교체 후 파일 이름이 비어 있습니다: \(source.lastPathComponent)") }
                    name = replaced + (ext.isEmpty ? "" : "." + ext)
                }
            case .replace:
                let ext = source.pathExtension
                let stem = ext.isEmpty ? source.lastPathComponent : String(source.lastPathComponent.dropLast(ext.count + 1))
                let normalizedStem = stem.precomposedStringWithCanonicalMapping
                let search = options.find.precomposedStringWithCanonicalMapping
                if normalizedStem.range(of: search, options: .literal) == nil {
                    name = source.lastPathComponent
                } else {
                    let replaced = normalizedStem.replacingOccurrences(of: search, with: options.replacement.precomposedStringWithCanonicalMapping, options: .literal).precomposedStringWithCanonicalMapping
                    guard !replaced.isEmpty else { throw RenameError("교체 후 파일 이름이 비어 있습니다: \(source.lastPathComponent)") }
                    name = replaced + (ext.isEmpty ? "" : "." + ext)
                }
            case .numbered:
                let number = String(options.start + index)
                let extensionPart = source.pathExtension.isEmpty ? "" : "." + source.pathExtension
                name = (options.baseName + options.separator + String(repeating: "0", count: max(0, options.digits - number.count)) + number + extensionPart).precomposedStringWithCanonicalMapping
            }
            return RenameEntry(source: source, destination: preservingURL(parent: source.deletingLastPathComponent(), name: name), snapshot: suppliedIdentity)
        }
        try validate(entries)
        return entries
    }
    func capture(urls: [URL]) throws -> [RenameEntry] {
        var originalNames: [String: [String]] = [:]
        var seen = Set<String>()
        return try urls.map { original in
            let supplied = original.standardizedFileURL
            let parent = supplied.deletingLastPathComponent()
            let names: [String]
            if let cached = originalNames[parent.path] { names = cached }
            else { names = try FileManager.default.contentsOfDirectory(atPath: parent.path); originalNames[parent.path] = names }
            let suppliedIdentity = try identity(supplied)
            let actualName = names.first { name in
                guard key(name) == key(supplied.lastPathComponent) else { return false }
                return (try? identity(preservingURL(parent: parent, name: name))) == suppliedIdentity
            }
            guard let actualName else { throw RenameError("파일을 찾을 수 없습니다: \(supplied.lastPathComponent)") }
            let source = preservingURL(parent: parent, name: actualName)
            guard seen.insert("\(suppliedIdentity.device):\(suppliedIdentity.inode)").inserted else { throw RenameError("같은 파일이 두 번 포함되어 있습니다: \(source.lastPathComponent)") }
            return RenameEntry(source: source, destination: source, snapshot: suppliedIdentity)
        }
    }
    func prepare(baselines: [RenameEntry], filenames: [String]) throws -> [RenameEntry] {
        guard baselines.count == filenames.count else { throw RenameError("파일 목록과 이름 개수가 일치하지 않습니다.") }
        let entries = zip(baselines, filenames).map { baseline, name in
            if let snapshot = baseline.snapshot {
                return RenameEntry(source: baseline.source, destination: preservingURL(parent: baseline.source.deletingLastPathComponent(), name: name), snapshot: snapshot)
            }
            return RenameEntry(source: baseline.source, destination: preservingURL(parent: baseline.source.deletingLastPathComponent(), name: name))
        }
        try validate(entries)
        return entries
    }
    private func validate(_ entries: [RenameEntry]) throws {
        var ids = Set<String>()
        var destinations = Set<String>()
        var allowed: [String: Set<String>] = [:]
        for entry in entries {
            let info = try identity(entry.source)
            guard ids.insert("\(info.device):\(info.inode)").inserted else { throw RenameError("같은 파일이 두 번 포함되어 있습니다: \(entry.originalName)") }
            let parent = entry.source.deletingLastPathComponent().standardizedFileURL.path
            guard entry.destination.deletingLastPathComponent().standardizedFileURL.path == parent else { throw RenameError("파일은 원래 폴더 안에서만 이름을 변경할 수 있습니다.") }
            let name = entry.newName
            guard !name.isEmpty, name != ".", name != "..", name.utf8.count <= 255, !name.contains(where: { $0 == "/" || $0 == ":" || $0 == "\0" }) else { throw RenameError("사용할 수 없는 파일명입니다: \(name)") }
            guard destinations.insert(parent + "/" + key(name)).inserted else { throw RenameError("변경할 이름이 중복됩니다: \(name)") }
            allowed[parent, default: []].insert(key(entry.originalName))
        }
        var directoryContents: [String: [String]] = [:]
        for entry in entries {
            let parent = entry.source.deletingLastPathComponent()
            let existing: [String]
            if let cached = directoryContents[parent.path] { existing = cached }
            else { existing = try FileManager.default.contentsOfDirectory(atPath: parent.path); directoryContents[parent.path] = existing }
            for name in existing where key(name) == key(entry.newName) {
                guard allowed[parent.path, default: []].contains(key(name)), let existingIdentity = try? identity(parent.appendingPathComponent(name)), ids.contains("\(existingIdentity.device):\(existingIdentity.inode)") else { throw RenameError("이미 같은 이름의 파일이 있습니다: \(entry.newName)") }
            }
        }
    }
    @discardableResult public func apply(_ entries: [RenameEntry]) throws -> [URL] {
        try validate(entries)
        for entry in entries {
            if let snapshot = entry.snapshot, try identity(entry.source) != snapshot { throw RenameError("미리보기 후 파일이 수정되거나 교체되었습니다: \(entry.originalName)") }
        }
        let changed = entries.filter { !sameSpelling($0.source, $0.destination) }
        guard !changed.isEmpty else { return entries.map(\.destination) }
        let identities = try changed.map { try identity($0.source) }
        try transact(changed)
        previous = zip(changed, identities).map { ($0.0, $0.1) }
        return entries.map(\.destination)
    }
    @discardableResult public func undo() throws -> [URL] {
        guard !previous.isEmpty else { throw RenameError("되돌릴 변경이 없습니다.") }
        for record in previous {
            guard try identity(record.entry.destination) == record.identity else { throw RenameError("변경 후 수정되거나 교체된 파일이 있어 되돌릴 수 없습니다: \(record.entry.newName)") }
        }
        let reversed = previous.map { RenameEntry(source: $0.entry.destination, destination: $0.entry.source) }
        try validate(reversed)
        try transact(reversed)
        previous = []
        return reversed.map(\.destination)
    }
    private func transact(_ entries: [RenameEntry]) throws {
        let temps = entries.map { $0.source.deletingLastPathComponent().appendingPathComponent(".nameflow-\(UUID().uuidString)") }
        var current = entries.map(\.source)
        do {
            for i in entries.indices { try beforeMove?(i); try moveExclusive(current[i], temps[i]); current[i] = temps[i] }
            for i in entries.indices { try beforeMove?(entries.count + i); try moveExclusive(current[i], entries[i].destination); current[i] = entries[i].destination }
        } catch {
            let originalError = error.localizedDescription
            // Stage every moved file again before restoring; this also handles swaps.
            for i in entries.indices where !sameSpelling(current[i], entries[i].source) {
                let recovery = entries[i].source.deletingLastPathComponent().appendingPathComponent(".nameflow-recovery-\(UUID().uuidString)")
                if (try? moveExclusive(current[i], recovery)) != nil { current[i] = recovery }
            }
            for i in entries.indices where !sameSpelling(current[i], entries[i].source) {
                if (try? moveExclusive(current[i], entries[i].source)) != nil { current[i] = entries[i].source }
            }
            let unresolved = entries.indices.filter { !sameSpelling(current[$0], entries[$0].source) }
            if unresolved.isEmpty { throw RenameError(originalError + "\n" + CoreLocalization.message("변경을 원래대로 복구했습니다.")) }
            let mapping = unresolved.map { "\(current[$0].path) → \(entries[$0].source.path)" }.joined(separator: "\n")
            throw RenameError(originalError + "\n" + CoreLocalization.message("일부 파일은 수동 복구가 필요합니다:") + "\n" + mapping)
        }
    }
}

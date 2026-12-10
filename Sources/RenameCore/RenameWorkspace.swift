import Foundation

public enum AffixPosition: Hashable, Sendable { case prefix, suffix }
public enum DraftOperation: Sendable {
    case setName(String)
    case number(position: AffixPosition, start: Int, digits: Int, separator: String)
    case replace(find: String, replacement: String)
    case selection(ranges: [Range<Int>], replacement: String)
    case normalize
    case affix(position: AffixPosition, text: String)
}
public struct RenameDraft: Identifiable, Sendable {
    public let id: UUID
    public private(set) var source: URL
    public fileprivate(set) var stem: String
    public let fileExtension: String
    fileprivate var baseline: RenameEntry
    public var originalName: String { source.lastPathComponent }
    public var newName: String { stem + (fileExtension.isEmpty ? "" : "." + fileExtension) }
    public var isChanged: Bool { Array(originalName.utf8) != Array(newName.utf8) }
    fileprivate init(baseline: RenameEntry) {
        self.id = UUID(); self.source = baseline.source; self.baseline = baseline
        self.fileExtension = baseline.source.pathExtension
        self.stem = fileExtension.isEmpty ? baseline.originalName : String(baseline.originalName.dropLast(fileExtension.count + 1))
    }
    fileprivate mutating func retarget(_ baseline: RenameEntry) { self.source = baseline.source; self.baseline = baseline }
}

/// A cumulative, in-memory draft. Only save/undoSaved change files on disk.
public final class RenameWorkspace {
    public private(set) var rows: [RenameDraft] = []
    private var history: [[RenameDraft]] = []
    private let engine: RenameEngine
    private struct SavedRow { let id: UUID; let oldBaseline: RenameEntry; let savedURL: URL; let oldStem: String; let savedStem: String }
    private var saved: [SavedRow] = []
    public var canUndoDraft: Bool { !history.isEmpty }
    public var canUndoSaved: Bool { engine.canUndo }
    public init(engine: RenameEngine = RenameEngine()) { self.engine = engine }
    private func remember() { history.append(rows); if history.count > 100 { history.removeFirst() } }
    public func add(urls: [URL]) throws {
        let existing = Set(rows.map { $0.source.path })
        let incoming = urls.filter { !existing.contains($0.standardizedFileURL.path) }
        guard !incoming.isEmpty else { return }
        // Validate the combined source list to reject aliases and duplicate hard links.
        _ = try engine.capture(urls: rows.map(\.source) + incoming)
        let baselines = try engine.capture(urls: incoming)
        remember(); rows += baselines.map(RenameDraft.init)
    }
    public func editStem(id: UUID, stem: String) throws {
        guard let i = rows.firstIndex(where: { $0.id == id }) else { throw RenameError("선택한 파일을 찾을 수 없습니다.") }
        guard Array(rows[i].stem.utf8) != Array(stem.utf8) else { return }
        remember(); rows[i].stem = stem
    }
    public func preview(_ operation: DraftOperation, to ids: Set<UUID>? = nil) throws -> [RenameDraft] {
        let indices = try scopedIndices(ids)
        guard !indices.isEmpty else { return rows }
        var updated = rows
        for (offset, i) in indices.enumerated() {
            let current = rows[i].stem
            let stem: String
            switch operation {
            case .selection(let ranges, let replacement): stem = try FilenameSelection.replacing(current, ranges: ranges, with: replacement)
            case .setName(let name): stem = name.precomposedStringWithCanonicalMapping
            case .normalize: stem = current.precomposedStringWithCanonicalMapping
            case .affix(let position, let text):
                stem = (position == .prefix ? text + current : current + text).precomposedStringWithCanonicalMapping
            case .number(let position, let start, let digits, let separator):
                guard start >= 0, (1...12).contains(digits), indices.count <= Int.max - start else { throw RenameError("시작 번호와 자릿수를 확인해 주세요.") }
                let value = String(start + offset)
                let number = String(repeating: "0", count: max(0, digits - value.count)) + value
                stem = (position == .prefix ? number + separator + current : current + separator + number).precomposedStringWithCanonicalMapping
            case .replace(let find, let replacement):
                guard !find.isEmpty else { throw RenameError("찾을 문자열을 입력해 주세요.") }
                let normalized = current.precomposedStringWithCanonicalMapping
                let search = find.precomposedStringWithCanonicalMapping
                stem = normalized.range(of: search, options: .literal) == nil ? current : normalized.replacingOccurrences(of: search, with: replacement, options: .literal).precomposedStringWithCanonicalMapping
            }
            try checkStem(stem, fileExtension: rows[i].fileExtension)
            updated[i].stem = stem
        }
        return updated
    }
    public func apply(_ operation: DraftOperation, to ids: Set<UUID>? = nil) throws {
        let updated = try preview(operation, to: ids)
        guard !equivalent(updated, rows) else { return }
        remember(); rows = updated
    }
    public func remove(ids: Set<UUID>) { guard rows.contains(where: { ids.contains($0.id) }) else { return }; remember(); rows.removeAll { ids.contains($0.id) } }
    public func clear() { guard !rows.isEmpty else { return }; remember(); rows = [] }
    public func reorder(ids: [UUID]) throws {
        guard ids.count == rows.count, Set(ids).count == rows.count, Set(ids) == Set(rows.map(\.id)) else { throw RenameError("파일 순서가 올바르지 않습니다.") }
        guard ids != rows.map(\.id) else { return }
        let lookup = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })
        remember(); rows = ids.compactMap { lookup[$0] }
    }
    @discardableResult public func undoDraft() -> Bool { guard let snapshot = history.popLast() else { return false }; rows = snapshot; return true }
    /// Validates the selected save against every file already on disk, including unsaved rows.
    public func previewSave(ids: Set<UUID>? = nil) throws -> [RenameEntry] {
        let selected = try scopedIndices(ids).map { rows[$0] }.filter(\.isChanged)
        for row in selected { try checkStem(row.stem, fileExtension: row.fileExtension) }
        return try engine.prepare(baselines: selected.map(\.baseline), filenames: selected.map { $0.stem.precomposedStringWithCanonicalMapping + ($0.fileExtension.isEmpty ? "" : "." + $0.fileExtension) })
    }
    @discardableResult public func save(ids: Set<UUID>? = nil) throws -> [URL] {
        let indices = try scopedIndices(ids).filter { rows[$0].isChanged }
        guard !indices.isEmpty else { return [] }
        let entries = try previewSave(ids: ids)
        let changedOffsets = entries.indices.filter { Array(entries[$0].source.path.utf8) != Array(entries[$0].destination.path.utf8) }
        let records = changedOffsets.map { offset -> SavedRow in
            let i = indices[offset]
            let old = RenameDraft(baseline: rows[i].baseline)
            return SavedRow(id: rows[i].id, oldBaseline: rows[i].baseline, savedURL: entries[offset].destination, oldStem: old.stem, savedStem: rows[i].stem.precomposedStringWithCanonicalMapping)
        }
        let results = try engine.apply(entries)
        for (offset, i) in indices.enumerated() {
            rows[i].retarget(entries[offset].retargetedBaseline())
            rows[i].stem = rows[i].stem.precomposedStringWithCanonicalMapping
        }
        if !records.isEmpty {
            saved = records
            if rows.contains(where: \.isChanged) { rebaseHistory(committed: Set(records.map(\.id))) }
            else { history = [] }
        }
        return results
    }
    public func undoSaved() throws {
        _ = try engine.undo()
        for record in saved {
            guard let i = rows.firstIndex(where: { $0.id == record.id || $0.source.path == record.savedURL.path }) else { continue }
            let baseline = record.oldBaseline
            let wasUnedited = Array(rows[i].stem.utf8) == Array(record.savedStem.utf8)
            rows[i].retarget(baseline)
            if wasUnedited { rows[i].stem = record.oldStem }
        }
        saved = []; history = []
    }
    private func rebaseHistory(committed: Set<UUID>) {
        let currentIDs = Set(rows.map(\.id))
        // Retain history only since the last membership change. This prevents a
        // snapshot from resurrecting an old path or removing an already saved row.
        let cutoff = history.lastIndex { Set($0.map(\.id)) != currentIDs }.map { $0 + 1 } ?? 0
        let committedRows = Dictionary(uniqueKeysWithValues: rows.filter { committed.contains($0.id) }.map { ($0.id, $0) })
        var rebased: [[RenameDraft]] = []
        for snapshot in history.dropFirst(cutoff) {
            let updated = snapshot.map { committedRows[$0.id] ?? $0 }
            if rebased.last.map({ equivalent($0, updated) }) != true { rebased.append(updated) }
        }
        while let last = rebased.last, equivalent(last, rows) { rebased.removeLast() }
        history = rebased
    }
    private func equivalent(_ lhs: [RenameDraft], _ rhs: [RenameDraft]) -> Bool {
        guard lhs.count == rhs.count else { return false }
        return zip(lhs, rhs).allSatisfy { a, b in
            a.id == b.id && Array(a.source.path.utf8) == Array(b.source.path.utf8) && Array(a.stem.utf8) == Array(b.stem.utf8)
        }
    }
    private func scopedIndices(_ ids: Set<UUID>?) throws -> [Int] {
        if let ids, !ids.isSubset(of: Set(rows.map(\.id))) { throw RenameError("선택한 파일을 찾을 수 없습니다.") }
        return rows.indices.filter { ids == nil || ids!.contains(rows[$0].id) }
    }
    private func checkStem(_ stem: String, fileExtension: String) throws {
        guard !stem.isEmpty, stem != ".", stem != "..", !stem.contains(where: { $0 == "/" || $0 == ":" || $0 == "\0" }), (stem + (fileExtension.isEmpty ? "" : "." + fileExtension)).utf8.count <= 255 else { throw RenameError("사용할 수 없는 파일명입니다: \(stem)") }
    }
}

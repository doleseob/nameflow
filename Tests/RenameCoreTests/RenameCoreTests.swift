import XCTest
@testable import RenameCore
final class RenameCoreTests: XCTestCase {
    func folder() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }
    func file(_ dir: URL, _ name: String, _ content: String = "data") throws -> URL {
        let url = dir.appendingPathComponent(name)
        try Data(content.utf8).write(to: url)
        return url
    }
    func testSequenceAndUndoPreservesContents() throws {
        let dir = try folder(), a = try file(dir, "IMG_1962 2-scan.png", "first"), b = try file(dir, "a.JPG", "second")
        let engine = RenameEngine()
        let plan = try engine.preview(urls: [a,b], options: RenameOptions(baseName: "숙제"))
        XCTAssertEqual(plan.map(\.newName), ["숙제_001.png", "숙제_002.JPG"])
        let renamed = try engine.apply(plan)
        XCTAssertEqual(try String(contentsOf: renamed[0], encoding: .utf8), "first")
        XCTAssertTrue(engine.canUndo)
        _ = try engine.undo()
        XCTAssertEqual(try String(contentsOf: b, encoding: .utf8), "second")
        XCTAssertFalse(engine.canUndo)
    }
    func testCollisionAndDuplicateRejectBeforeMutation() throws {
        let dir = try folder(), a = try file(dir, "a.png")
        _ = try file(dir, "숙제_001.PNG")
        let engine = RenameEngine()
        XCTAssertThrowsError(try engine.preview(urls: [a], options: RenameOptions(baseName: "숙제")))
        XCTAssertThrowsError(try engine.preview(urls: [a,a], options: RenameOptions(baseName: "x")))
        XCTAssertTrue(FileManager.default.fileExists(atPath: a.path))
    }
    func testSwap() throws {
        let dir = try folder(), a = try file(dir, "a.png", "a"), b = try file(dir, "b.png", "b")
        let engine = RenameEngine()
        _ = try engine.apply([RenameEntry(source:a, destination:b), RenameEntry(source:b, destination:a)])
        XCTAssertEqual(try String(contentsOf: a, encoding: .utf8), "b")
        _ = try engine.undo()
        XCTAssertEqual(try String(contentsOf: a, encoding: .utf8), "a")
    }
    func testNormalizationOnly() throws {
        let dir = try folder(), decomposed = "한글.png".decomposedStringWithCanonicalMapping
        let a = try file(dir, decomposed)
        let engine = RenameEngine()
        let plan = try engine.preview(urls: [a], options: RenameOptions(normalizeOnly: true))
        XCTAssertEqual(Array(plan[0].newName.utf8), Array("한글.png".utf8))
        _ = try engine.apply(plan)
        let actual = try FileManager.default.contentsOfDirectory(atPath: dir.path)
        XCTAssertEqual(actual.count, 1)
        XCTAssertEqual(Array(actual[0].utf8), Array("한글.png".utf8))
        if engine.canUndo { _ = try engine.undo() }
    }
    func testUndoRejectsReplacementAndModification() throws {
        let dir = try folder(), a = try file(dir, "a.png")
        let engine = RenameEngine()
        let renamed = try engine.apply(engine.preview(urls:[a], options:RenameOptions(baseName: "숙제")))[0]
        try Data("new content".utf8).write(to: renamed)
        XCTAssertThrowsError(try engine.undo())
        XCTAssertEqual(try String(contentsOf: renamed, encoding: .utf8), "new content")
    }
    func testRejectDirectoriesAndSymlinks() throws {
        let dir = try folder(), a = try file(dir, "a")
        let link = dir.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: a)
        let engine = RenameEngine()
        XCTAssertThrowsError(try engine.preview(urls:[link], options:RenameOptions(baseName: "숙제")))
        XCTAssertThrowsError(try engine.preview(urls:[dir], options:RenameOptions(baseName: "숙제")))
    }
    func testStalePreviewCollisionAndMissingSource() throws {
        let dir = try folder(), a = try file(dir, "a.png")
        let engine = RenameEngine(), plan = try engine.preview(urls:[a], options:RenameOptions(baseName: "숙제"))
        let collision = try file(dir, "숙제_001.png", "existing")
        XCTAssertThrowsError(try engine.apply(plan))
        XCTAssertEqual(try String(contentsOf: collision, encoding:.utf8), "existing")
        try FileManager.default.removeItem(at:a)
        XCTAssertThrowsError(try engine.apply(plan))
    }
    func testMidTransactionFailureRollsBackSwap() throws {
        let dir = try folder(), a = try file(dir, "a.png", "a"), b = try file(dir, "b.png", "b")
        let engine = RenameEngine()
        engine.beforeMove = { step in if step == 3 { throw RenameError("Injected failure") } }
        XCTAssertThrowsError(try engine.apply([RenameEntry(source:a, destination:b), RenameEntry(source:b, destination:a)]))
        XCTAssertEqual(try String(contentsOf:a, encoding:.utf8), "a")
        XCTAssertEqual(try String(contentsOf:b, encoding:.utf8), "b")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath:dir.path).count, 2)
        XCTAssertFalse(engine.canUndo)
    }

    func testReplaceHangulAcrossNormalization() throws {
        let dir = try folder(), a = try file(dir, "숙제-숙제.png".decomposedStringWithCanonicalMapping)
        let plan = try RenameEngine().preview(urls:[a], options:RenameOptions(mode:.replace, find:"숙제".decomposedStringWithCanonicalMapping, replacement:"이미지".decomposedStringWithCanonicalMapping))
        XCTAssertEqual(Array(plan[0].newName.utf8), Array("이미지-이미지.png".utf8))
    }
    func testReplacementDeletionAndEmptyFindRejected() throws {
        let dir = try folder(), a = try file(dir, "IMG_1962 2-scan.png")
        let engine = RenameEngine()
        let plan = try engine.preview(urls:[a], options:RenameOptions(mode:.replace, find:" 2-scan", replacement:""))
        XCTAssertEqual(plan[0].newName, "IMG_1962.png")
        XCTAssertThrowsError(try engine.preview(urls:[a], options:RenameOptions(mode:.replace, find:"", replacement:"x")))
        XCTAssertThrowsError(try engine.preview(urls:[a], options:RenameOptions(mode:.replace, find:"IMG_1962 2-scan", replacement:"")))
    }
    func testReplaceCollisionAndCaseSensitivity() throws {
        let dir = try folder(), a = try file(dir, "Old.png")
        _ = try file(dir, "New.png")
        let engine = RenameEngine()
        XCTAssertThrowsError(try engine.preview(urls:[a], options:RenameOptions(mode:.replace, find:"Old", replacement:"New")))
        let plan = try engine.preview(urls:[a], options:RenameOptions(mode:.replace, find:"old", replacement:"new"))
        XCTAssertEqual(Array(plan[0].source.path.utf8), Array(plan[0].destination.path.utf8))
    }

    func testSelectionReplacesDisjointRangesAndUndo() throws {
        let dir = try folder(), a = try file(dir, "ABC-middle-XYZ.PNG", "data"), b = try file(dir, "한글.png".decomposedStringWithCanonicalMapping)
        let engine = RenameEngine()
        let plan = try engine.preview(urls:[a,b], options:RenameOptions(mode:.selection, replacement:"숙제", selections:[a.path:[0..<3, 11..<14]]))
        XCTAssertEqual(plan[0].newName, "숙제-middle-숙제.PNG")
        XCTAssertEqual(Array(plan[1].source.path.utf8), Array(plan[1].destination.path.utf8))
        let renamed = try engine.apply(plan)
        XCTAssertEqual(try String(contentsOf:renamed[0], encoding:.utf8), "data")
        _ = try engine.undo()
        XCTAssertTrue(FileManager.default.fileExists(atPath:a.path))
    }
    func testSelectionGraphemesAndNormalization() throws {
        let dir = try folder(), a = try file(dir, "숙제👨‍👩‍👧‍👦완료.png".decomposedStringWithCanonicalMapping)
        let engine = RenameEngine()
        let plan = try engine.preview(urls:[a], options:RenameOptions(mode:.selection, replacement:"이미지".decomposedStringWithCanonicalMapping, selections:[a.path:[2..<3]]))
        XCTAssertEqual(Array(plan[0].newName.utf8), Array("숙제이미지완료.png".utf8))
    }
    func testSelectionDeletionBoundsOverlapAndEmptyStem() throws {
        let dir = try folder(), a = try file(dir, "abc-def.png")
        let engine = RenameEngine()
        let deletion = try engine.preview(urls:[a], options:RenameOptions(mode:.selection, replacement:"", selections:[a.path:[0..<3]]))
        XCTAssertEqual(deletion[0].newName, "-def.png")
        for ranges in [[0..<3, 2..<4], [0..<8], [1..<1], [-1..<2], [0..<7]] {
            XCTAssertThrowsError(try engine.preview(urls:[a], options:RenameOptions(mode:.selection, replacement:"", selections:[a.path:ranges])))
        }
    }
    func testSelectionCollisionAndUnsortedAdjacentRanges() throws {
        let dir = try folder(), a = try file(dir, "abcd.png")
        _ = try file(dir, "xx.png")
        let engine = RenameEngine()
        XCTAssertThrowsError(try engine.preview(urls:[a], options:RenameOptions(mode:.selection, replacement:"x", selections:[a.path:[2..<4,0..<2]])))
        let plan = try engine.preview(urls:[a], options:RenameOptions(mode:.selection, replacement:"y", selections:[a.path:[2..<4,0..<2]]))
        XCTAssertEqual(plan[0].newName, "yy.png")
    }
    func testCoreErrorsHaveEnglishJapaneseAndPreserveFilename() {
        let original = "파일을 읽을 수 없습니다: /tmp/기본 이름을 입력해 주세요..png"
        XCTAssertEqual(CoreLocalization.message(original, language:"en"), "Cannot read file: /tmp/기본 이름을 입력해 주세요..png")
        XCTAssertEqual(CoreLocalization.message(original, language:"ja"), "ファイルを読み込めません: /tmp/기본 이름을 입력해 주세요..png")
        XCTAssertEqual(CoreLocalization.message(original, language:"ko"), original)
        XCTAssertEqual(CoreLocalization.message("선택 범위가 겹치거나 올바르지 않습니다: abc.png", language:"en"), "Selection ranges overlap or are invalid: abc.png")
    }

    func testSelectionRejectsReplacedFileAfterPreview() throws {
        let dir = try folder(), a = try file(dir, "abcd.png", "original")
        let engine = RenameEngine()
        let plan = try engine.preview(urls:[a], options:RenameOptions(mode:.selection, replacement:"x", selections:[a.path:[0..<2]]))
        let replacement = try file(dir, "replacement.png", "new")
        try FileManager.default.removeItem(at:a)
        try FileManager.default.moveItem(at:replacement, to:a)
        XCTAssertThrowsError(try engine.apply(plan))
        XCTAssertEqual(try String(contentsOf:a, encoding:.utf8), "new")
        XCTAssertFalse(engine.canUndo)
    }

}

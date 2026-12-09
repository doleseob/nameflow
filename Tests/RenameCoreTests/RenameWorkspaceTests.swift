import XCTest
@testable import RenameCore
final class RenameWorkspaceTests: XCTestCase {
    func files(_ names: [String]) throws -> [URL] {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return try names.map { name in let url = dir.appendingPathComponent(name); try Data(name.utf8).write(to: url); return url }
    }
    func testCumulativeScopedOperationsAndStableIDs() throws {
        let urls = try files(["a.PNG", "b.jpg"]), workspace = RenameWorkspace()
        try workspace.add(urls: urls)
        let ids = workspace.rows.map(\.id)
        try workspace.apply(.setName("숙제"))
        try workspace.apply(.number(position:.suffix, start:1, digits:3, separator:"_"))
        try workspace.apply(.affix(position:.prefix, text:"완료_"), to:[ids[1]])
        XCTAssertEqual(workspace.rows.map(\.newName), ["숙제_001.PNG", "완료_숙제_002.jpg"])
        XCTAssertEqual(workspace.rows.map(\.id), ids)
        XCTAssertTrue(workspace.undoDraft())
        XCTAssertEqual(workspace.rows[1].newName, "숙제_002.jpg")
        try workspace.apply(.replace(find:"숙제", replacement:"이미지"), to:[ids[0]])
        XCTAssertEqual(workspace.rows[0].newName, "이미지_001.PNG")
        XCTAssertEqual(try String(contentsOf:urls[0],encoding:.utf8), "a.PNG")
    }
    func testUndoListAndDirectEdit() throws {
        let workspace = RenameWorkspace(); try workspace.add(urls:files(["a.png","b.png"]))
        let ids = workspace.rows.map(\.id)
        try workspace.editStem(id:ids[0],stem:"edited")
        try workspace.reorder(ids:ids.reversed())
        workspace.clear(); XCTAssertTrue(workspace.rows.isEmpty)
        XCTAssertTrue(workspace.undoDraft()); XCTAssertEqual(workspace.rows.map(\.id),ids.reversed())
        XCTAssertTrue(workspace.undoDraft()); XCTAssertEqual(workspace.rows.map(\.id),ids)
        workspace.remove(ids:[ids[0]]); XCTAssertEqual(workspace.rows.count,1)
        XCTAssertTrue(workspace.undoDraft()); XCTAssertEqual(workspace.rows[0].stem,"edited")
        XCTAssertTrue(workspace.undoDraft()); XCTAssertEqual(workspace.rows[0].stem,"a")
    }
    func testPartialSavePreservesOtherDraftAndUndoRebases() throws {
        let urls = try files(["a.png","b.png"]), workspace = RenameWorkspace()
        try workspace.add(urls:urls)
        let ids = workspace.rows.map(\.id)
        try workspace.editStem(id:ids[0],stem:"saved")
        try workspace.editStem(id:ids[1],stem:"unsaved")
        _ = try workspace.save(ids:[ids[0]])
        XCTAssertEqual(workspace.rows.map(\.newName),["saved.png","unsaved.png"])
        XCTAssertFalse(workspace.rows[0].isChanged)
        XCTAssertTrue(workspace.rows[1].isChanged)
        XCTAssertTrue(workspace.canUndoDraft)
        XCTAssertTrue(FileManager.default.fileExists(atPath:urls[1].path))
        try workspace.editStem(id:ids[0],stem:"later-edit")
        try workspace.undoSaved()
        XCTAssertEqual(workspace.rows.map(\.newName),["later-edit.png","unsaved.png"])
        XCTAssertEqual(workspace.rows[0].source,urls[0])
        XCTAssertFalse(workspace.canUndoDraft)
        XCTAssertFalse(workspace.canUndoSaved)
    }
    func testDiskUndoCleanRowsRestoresOldStemAndPreservesUnrelated() throws {
        let urls = try files(["a.png","b.png"]), workspace = RenameWorkspace()
        try workspace.add(urls:urls); let ids=workspace.rows.map(\.id)
        try workspace.editStem(id:ids[0],stem:"new")
        _ = try workspace.save(ids:[ids[0]])
        try workspace.editStem(id:ids[1],stem:"draft")
        try workspace.undoSaved()
        XCTAssertEqual(workspace.rows.map(\.newName),["a.png","draft.png"])
        XCTAssertFalse(workspace.rows[0].isChanged)
    }
    func testPartialSaveRejectsUnselectedFileCollisionButWholeSaveSwaps() throws {
        let urls = try files(["a.png","b.png"]), workspace = RenameWorkspace()
        try workspace.add(urls:urls); let ids=workspace.rows.map(\.id)
        try workspace.editStem(id:ids[0],stem:"b"); try workspace.editStem(id:ids[1],stem:"a")
        XCTAssertThrowsError(try workspace.previewSave(ids:[ids[0]]))
        XCTAssertThrowsError(try workspace.save(ids:[ids[0]]))
        XCTAssertTrue(workspace.canUndoDraft)
        _ = try workspace.save()
        XCTAssertEqual(workspace.rows.map(\.originalName),["b.png","a.png"])
        XCTAssertEqual(try String(contentsOf:urls[0],encoding:.utf8),"b.png")
        try workspace.undoSaved()
        XCTAssertEqual(try String(contentsOf:urls[0],encoding:.utf8),"a.png")
    }
    func testWorkspaceRejectsStaleIdentityAndInvalidEdits() throws {
        let urls = try files(["a.png"]), workspace = RenameWorkspace()
        try workspace.add(urls:urls); let id=workspace.rows[0].id
        try workspace.editStem(id:id,stem:"")
        XCTAssertThrowsError(try workspace.previewSave())
        XCTAssertThrowsError(try workspace.apply(.replace(find:"",replacement:"x")))
        try workspace.editStem(id:id,stem:"new")
        try Data("changed content".utf8).write(to:urls[0])
        XCTAssertThrowsError(try workspace.save())
        XCTAssertEqual(workspace.rows[0].stem,"new")
        XCTAssertTrue(workspace.canUndoDraft)
    }
    func testUndoSavedRetargetsRemovedAndReaddedRows() throws {
        let urls = try files(["a.png"]), workspace = RenameWorkspace()
        try workspace.add(urls:urls); let id=workspace.rows[0].id
        try workspace.editStem(id:id,stem:"new")
        let renamed = try workspace.save()
        workspace.remove(ids:[id]); try workspace.add(urls:renamed)
        let newID = workspace.rows[0].id
        try workspace.editStem(id:newID,stem:"draft")
        try workspace.undoSaved()
        XCTAssertEqual(workspace.rows[0].id,newID)
        XCTAssertEqual(workspace.rows[0].source,urls[0])
        XCTAssertEqual(workspace.rows[0].stem,"draft")
        _ = try workspace.save()
    }

    func testPartialSaveRebasesUnsavedHistoryWithoutOldSavedPaths() throws {
        let urls = try files(["a.png","b.png"]), workspace = RenameWorkspace()
        try workspace.add(urls:urls); let ids=workspace.rows.map(\.id)
        try workspace.editStem(id:ids[0],stem:"committed")
        try workspace.editStem(id:ids[1],stem:"draft-one")
        try workspace.editStem(id:ids[1],stem:"draft-two")
        _ = try workspace.save(ids:[ids[0]])
        XCTAssertTrue(workspace.undoDraft())
        XCTAssertEqual(workspace.rows.map(\.newName),["committed.png","draft-one.png"])
        XCTAssertEqual(workspace.rows[0].originalName,"committed.png")
        XCTAssertFalse(workspace.rows[0].isChanged)
        XCTAssertTrue(workspace.undoDraft())
        XCTAssertEqual(workspace.rows.map(\.newName),["committed.png","b.png"])
        XCTAssertFalse(workspace.undoDraft())
        XCTAssertTrue(workspace.canUndoSaved)
        try workspace.undoSaved()
        XCTAssertEqual(workspace.rows.map(\.newName),["a.png","b.png"])
    }

}

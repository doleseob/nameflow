import XCTest
@testable import RenameCore
final class FilenameSelectionTests: XCTestCase {
    func testUTF16ConvertsWholeGraphemesAndRejectsSplitEmoji() throws {
        let text = "A👨‍👩‍👧‍👦한B".decomposedStringWithCanonicalMapping
        let ns = text as NSString
        let emoji = ns.range(of:"👨‍👩‍👧‍👦"), hangul = ns.range(of:"한".decomposedStringWithCanonicalMapping)
        XCTAssertEqual(try FilenameSelection.graphemeRanges(in:text,utf16Ranges:[emoji,hangul]), [1..<2,2..<3])
        XCTAssertThrowsError(try FilenameSelection.graphemeRanges(in:text,utf16Ranges:[NSRange(location:2,length:1)]))
        XCTAssertThrowsError(try FilenameSelection.graphemeRanges(in:text,utf16Ranges:[NSRange(location:NSNotFound,length:1)]))
        XCTAssertEqual(try FilenameSelection.replacing(text,ranges:[1..<2,2..<3],with:" "),"A  B")
    }
    func testGroupDifferentTextPositionsPreviewAndOneUndo() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:dir) }
        let urls = ["ABC-mid-XYZ.png","123-tail-456.JPG","untouched.png"].map { dir.appendingPathComponent($0) }
        for url in urls { try Data("data".utf8).write(to:url) }
        let workspace = RenameWorkspace(); try workspace.add(urls:urls)
        let ids = Set(workspace.rows.prefix(2).map(\.id))
        let operation = DraftOperation.selection(ranges:[0..<3,8..<11],replacement:"x")
        let preview = try workspace.preview(operation,to:ids)
        XCTAssertEqual(preview.map(\.newName),["x-mid-x.png","x-tailx6.JPG","untouched.png"])
        XCTAssertEqual(workspace.rows.map(\.newName),urls.map(\.lastPathComponent))
        try workspace.apply(operation,to:ids)
        XCTAssertTrue(workspace.undoDraft())
        XCTAssertEqual(workspace.rows.map(\.newName),urls.map(\.lastPathComponent))
        XCTAssertTrue(FileManager.default.fileExists(atPath:urls[0].path))
    }
    func testGroupShortTargetAndEmptyNameRejectAtomically() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at:dir,withIntermediateDirectories:true)
        defer { try? FileManager.default.removeItem(at:dir) }
        let urls = ["abcdef.png","ab.jpg"].map { dir.appendingPathComponent($0) }
        for url in urls { try Data().write(to:url) }
        let workspace = RenameWorkspace(); try workspace.add(urls:urls)
        XCTAssertThrowsError(try workspace.apply(.selection(ranges:[3..<6],replacement:"x")))
        XCTAssertEqual(workspace.rows.map(\.newName),urls.map(\.lastPathComponent))
        XCTAssertThrowsError(try workspace.apply(.selection(ranges:[0..<2],replacement:"")))
        XCTAssertEqual(workspace.rows.map(\.newName),urls.map(\.lastPathComponent))
        try workspace.apply(.selection(ranges:[0..<1],replacement:" "))
        XCTAssertEqual(workspace.rows.map(\.newName),[" bcdef.png"," b.jpg"])
    }
}

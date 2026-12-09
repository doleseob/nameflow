import SwiftUI
import AppKit
import UniformTypeIdentifiers
import RenameCore

@main
struct NameFlowApp: App {
    var body: some Scene {
        WindowGroup("nameflow") { ContentView() }
            .defaultSize(width: 1040, height: 700)
    }
}

private struct FileRow: Identifiable {
    let url: URL
    var id: URL { url }
}

// Access is exclusive: the UI disables controls before transferring work to the worker.
private struct EngineTransfer: @unchecked Sendable { let engine: RenameEngine }

private final class DropBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var urls: [URL] = []
    func append(_ url: URL) { lock.lock(); defer { lock.unlock() }; urls.append(url) }
    func snapshot() -> [URL] { lock.lock(); defer { lock.unlock() }; return urls }
}

struct ContentView: View {
    @State private var urls: [URL] = []
    @State private var selected = Set<URL>()
    @State private var baseName = ""
    @State private var separator = "_"
    @State private var start = 1
    @State private var digits = 3
    @State private var mode: RenameMode = .numbered
    @State private var find = ""
    @State private var replacement = ""
    @State private var selections: [String: [Range<Int>]] = [:]
    @State private var entries: [RenameEntry] = []
    @State private var previewError: String?
    @State private var message = L("파일을 추가하고 바뀔 이름을 확인하세요.")
    @State private var busy = false
    @State private var loadingDrop = false
    @State private var canUndo = false
    @State private var undoMapping: [String: URL] = [:]
    @State private var showingError = false
    @State private var errorText = ""
    @State private var engine = RenameEngine()
    @State private var targeted = false

    private var options: RenameOptions {
        RenameOptions(baseName: baseName, separator: separator, start: start, digits: digits, mode: mode, find: find, replacement: replacement, selections: selections)
    }
    private var changeCount: Int { entries.filter { $0.originalName.utf8.elementsEqual($0.newName.utf8) == false }.count }

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 260)
            Divider()
            mainPanel
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .frame(minWidth: 900, minHeight: 600)
        .disabled(busy || loadingDrop)
        .onChange(of: baseName) { refresh() }
        .onChange(of: separator) { refresh() }
        .onChange(of: start) { refresh() }
        .onChange(of: digits) { refresh() }
        .onChange(of: mode) { refresh() }
        .onChange(of: find) { refresh() }
        .onChange(of: replacement) { refresh() }
        .onChange(of: selections) { refresh() }
        .onDrop(of: [.fileURL], isTargeted: $targeted, perform: receiveDrop)
        .alert(L("작업을 완료하지 못했습니다"), isPresented: $showingError) { Button(L("확인"), role: .cancel) {} } message: { Text(errorText) }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 23) {
            HStack(spacing: 12) {
                Image(systemName: "character.cursor.ibeam").font(.system(size: 25, weight: .semibold)).foregroundStyle(.teal)
                VStack(alignment: .leading, spacing: 3) {
                    Text("nameflow").font(.title2.bold())
                    Text(L("파일 이름을 가지런하게")).font(.caption).foregroundStyle(.secondary)
                }
            }.padding(.bottom, 7)
            Picker(L("변경 방식"), selection: $mode) {
                Text(L("새 이름 + 번호")).tag(RenameMode.numbered)
                Text(L("문자 찾아 바꾸기")).tag(RenameMode.replace)
                Text(L("이름에서 직접 선택")).tag(RenameMode.selection)
                Text(L("한글 이름 정리")).tag(RenameMode.normalize)
            }.pickerStyle(.radioGroup)
            if mode == .numbered {
                VStack(alignment: .leading, spacing: 14) {
                    fieldLabel(L("기본 이름")) { TextField(L("원하는 이름 입력"), text: $baseName) }
                    fieldLabel(L("이름과 번호 사이")) { TextField("_", text: $separator) }
                    HStack(alignment: .top, spacing: 12) {
                        fieldLabel(L("시작 번호")) { TextField("1", value: $start, format: .number.grouping(.never)) }
                        fieldLabel(L("번호 자릿수")) {
                            Picker(L("번호 자릿수"), selection: $digits) { ForEach(1...8, id: \.self) { Text("\($0)").tag($0) } }.labelsHidden()
                        }
                    }
                }.textFieldStyle(.roundedBorder)
            } else if mode == .selection {
                VStack(alignment: .leading, spacing: 14) {
                    fieldLabel(L("선택 부분을 바꿀 문자")) { TextField(L("비워 두면 삭제"), text: $replacement) }
                    Text(L("목록에서 파일을 고른 뒤 이름의 일부를 선택하세요. 여러 구간은 각각 같은 문자로 바뀝니다.")).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }.textFieldStyle(.roundedBorder)
            } else if mode == .replace {
                VStack(alignment: .leading, spacing: 14) {
                    fieldLabel(L("찾을 문자")) { TextField(L("찾을 문자 입력"), text: $find) }
                    fieldLabel(L("바꿀 문자")) { TextField(L("비워 두면 삭제"), text: $replacement) }
                    Text(L("파일 이름에서 일치하는 문자를 모두 바꿉니다. 확장자는 유지합니다.")).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Text(L("영문 대소문자를 구분합니다.")).font(.caption).foregroundStyle(.secondary)
                }.textFieldStyle(.roundedBorder)
            }
            VStack(alignment: .leading, spacing: 8) {
                Label(L("한글 자소분리 정리"), systemImage: "checkmark.circle.fill").font(.callout.weight(.medium)).foregroundStyle(.teal)
                Text(mode == .normalize ? L("기존 이름을 유지하며 분리된 한글을 합칩니다.") : L("변경한 이름의 한글을 합치고 기존 확장자는 유지합니다.")).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }.padding(14).frame(maxWidth: .infinity, alignment: .leading).background(.teal.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
            Spacer()
            Text(mode == .numbered ? L("번호는 오른쪽 목록 순서대로 붙습니다. 파일은 원래 폴더에 그대로 둡니다.") : L("파일은 원래 폴더에 그대로 둡니다.")).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }.padding(24)
    }
    private func fieldLabel<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 7) { Text(title).font(.caption.weight(.medium)).foregroundStyle(.secondary); content() }
    }
    private var mainPanel: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                VStack(alignment: .leading, spacing: 5) {
                    Text(L("변경 미리보기")).font(.title2.bold())
                    Text(LF("%d개 파일 · %d개 변경 예정", urls.count, changeCount)).font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                Button(action: chooseFiles) { Label(L("파일 추가"), systemImage: "plus") }.keyboardShortcut("o")
            }
            HStack(spacing: 8) {
                Button(L("이름순 정렬"), systemImage: "arrow.up.arrow.down") { urls.sort { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }; refresh() }
                Button { move(-1) } label: { Image(systemName: "arrow.up") }.help(L("선택 파일 위로")).disabled(selected.isEmpty)
                Button { move(1) } label: { Image(systemName: "arrow.down") }.help(L("선택 파일 아래로")).disabled(selected.isEmpty)
                Spacer()
                Button(L("선택 제거"), systemImage: "minus") { for url in urls where selected.contains(url) { selections.removeValue(forKey: url.path) }; urls.removeAll { selected.contains($0) }; selected.removeAll(); refresh() }.disabled(selected.isEmpty)
                Button(L("비우기")) { urls.removeAll(); selected.removeAll(); selections.removeAll(); refresh() }.disabled(urls.isEmpty)
            }.controlSize(.small)
            if urls.isEmpty {
                VStack(spacing: 16) {
                    Image(systemName: "doc.on.doc").font(.system(size: 48, weight: .light)).foregroundStyle(.teal)
                    Text(L("파일을 여기에 놓으세요")).font(.title3.weight(.semibold))
                    Text(L("파일이나 폴더를 드래그하거나 ‘파일 추가’를 누르세요.\n폴더에서는 바로 안에 있는 파일만 가져옵니다.")).multilineTextAlignment(.center).foregroundStyle(.secondary).font(.callout)
                }.frame(maxWidth: .infinity, maxHeight: .infinity).background(targeted ? Color.teal.opacity(0.12) : Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 14))
            } else {
                Table(urls.map { FileRow(url: $0) }, selection: $selected) {
                    TableColumn(L("현재 이름")) { row in
                        let url = row.url
                        HStack(spacing: 7) { Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 18, height: 18); Text(url.lastPathComponent).lineLimit(1) }.help(url.path)
                    }
                    TableColumn(L("바뀔 이름")) { row in
                        let url = row.url
                        Text(entries.first(where: { $0.source.path == url.path })?.newName ?? "—").foregroundStyle(previewError == nil ? Color.teal : Color.secondary).lineLimit(1)
                    }
                }.background(targeted ? Color.teal.opacity(0.12) : Color.clear)
            }
            if mode == .selection && !urls.isEmpty { selectionPanel }
            if let previewError { Label(previewError, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).font(.callout).fixedSize(horizontal: false, vertical: true) }
            Divider()
            HStack {
                if busy || loadingDrop { ProgressView().controlSize(.small) }
                Text(message).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button(L("되돌리기"), systemImage: "arrow.uturn.backward") { perform(undo: true) }.disabled(!canUndo)
                Button(LF("%d개 이름 변경", changeCount)) { perform(undo: false) }.buttonStyle(.borderedProminent).tint(.teal).disabled(urls.isEmpty || changeCount == 0 || previewError != nil)
            }
            Text(L("USB·NAS 등의 파일 시스템이나 복사 과정에서 한글이 다시 분리될 수 있습니다.")).font(.caption2).foregroundStyle(.tertiary)
        }.padding(24)
    }
    private var editingURL: URL? { urls.first { selected.contains($0) } }
    private func stem(of url: URL) -> String {
        let ext = url.pathExtension
        return ext.isEmpty ? url.lastPathComponent : String(url.lastPathComponent.dropLast(ext.count + 1))
    }
    private var selectionPanel: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text(L("이름에서 직접 선택")).font(.callout.weight(.semibold))
                Spacer()
                if let url = editingURL {
                    Button(L("선택 해제")) { selections[url.path] = [] }.controlSize(.small)
                }
            }
            if let url = editingURL {
                HStack(spacing: 5) {
                    GraphemeSelector(text: stem(of: url), ranges: Binding(get: { selections[url.path] ?? [] }, set: { selections[url.path] = $0 }))
                        .id(url.path)
                        .frame(height: 52)
                    if !url.pathExtension.isEmpty { Text("." + url.pathExtension).foregroundStyle(.secondary).font(.system(.body, design: .monospaced)).help(L("확장자는 변경하지 않습니다.")) }
                }
                HStack {
                    Text(L("드래그 · Shift로 확장 · ⌘로 여러 구간 선택")).font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button(L("선택 문자를 목록 전체에서 찾기")) { useSelectionAsFind(url) }
                        .controlSize(.small).disabled((selections[url.path] ?? []).count != 1)
                }
                if selected.count > 1 { Text(L("선택한 파일 중 목록에서 가장 위에 있는 파일을 편집합니다. 파일을 하나씩 골라 각각 다른 구간을 선택할 수 있습니다.")).font(.caption2).foregroundStyle(.secondary) }
            } else {
                Text(L("목록에서 파일을 선택하세요. 확장자를 제외한 이름을 드래그할 수 있습니다.")).font(.callout).foregroundStyle(.secondary).padding(.vertical, 14)
            }
        }.padding(14).background(.teal.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
    }
    private func useSelectionAsFind(_ url: URL) {
        guard let ranges = selections[url.path], ranges.count == 1 else { return }
        let characters = Array(stem(of: url))
        guard let range = ranges.first, range.lowerBound >= 0, range.upperBound <= characters.count else { return }
        find = String(characters[range]); mode = .replace
    }
    private func chooseFiles() {
        let panel = NSOpenPanel(); panel.allowsMultipleSelection = true; panel.canChooseDirectories = true; panel.canChooseFiles = true
        if panel.runModal() == .OK { add(panel.urls) }
    }
    private func add(_ incoming: [URL]) {
        var files: [URL] = []
        for url in incoming {
            guard let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isRegularFileKey]), values.isSymbolicLink != true else { continue }
            if values.isDirectory == true {
                let children = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles])) ?? []
                files += children.filter { child in guard let v = try? child.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]) else { return false }; return v.isRegularFile == true && v.isSymbolicLink != true }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            } else if values.isRegularFile == true { files.append(url) }
        }
        for url in files.map({ $0.standardizedFileURL }) where !urls.contains(where: { $0.path == url.path }) { urls.append(url) }
        refresh()
    }
    private func receiveDrop(_ providers: [NSItemProvider]) -> Bool {
        guard !busy && !loadingDrop else { return false }
        loadingDrop = true
        let group = DispatchGroup(); let dropped = DropBuffer()
        for provider in providers {
            group.enter()
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { value, _ in
                let url = (value as? URL) ?? (value as? Data).flatMap { URL(dataRepresentation: $0, relativeTo: nil) }
                if let url { dropped.append(url) }; group.leave()
            }
        }
        group.notify(queue: .main) { loadingDrop = false; add(dropped.snapshot().sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }) }
        return true
    }
    private func refresh() {
        guard !urls.isEmpty else { entries = []; previewError = nil; return }
        do { entries = try engine.preview(urls: urls, options: options); previewError = nil }
        catch { entries = []; previewError = error.localizedDescription }
    }
    private func move(_ direction: Int) {
        if direction < 0 {
            for i in urls.indices.dropFirst() where selected.contains(urls[i]) && !selected.contains(urls[i - 1]) { urls.swapAt(i, i - 1) }
        } else if urls.count > 1 {
            for i in stride(from: urls.count - 2, through: 0, by: -1) where selected.contains(urls[i]) && !selected.contains(urls[i + 1]) { urls.swapAt(i, i + 1) }
        }
        refresh()
    }
    private func perform(undo: Bool) {
        guard !busy && !loadingDrop else { return }
        busy = true; message = undo ? L("원래 이름으로 되돌리는 중…") : L("파일 이름을 변경하는 중…")
        let planned = entries
        let transactionEngine = EngineTransfer(engine: engine)
        let currentURLs = urls
        let restoreMap = undoMapping
        DispatchQueue.global(qos: .userInitiated).async {
            do {
                let result = try undo ? transactionEngine.engine.undo() : transactionEngine.engine.apply(planned)
                DispatchQueue.main.async { urls = undo ? currentURLs.map { restoreMap[$0.path] ?? $0 } : result; if undo { undoMapping = [:] } else { undoMapping = Dictionary(uniqueKeysWithValues: planned.map { ($0.destination.path, $0.source) }) }; selected.removeAll(); selections.removeAll(); canUndo = engine.canUndo; busy = false; message = undo ? L("원래 파일명으로 되돌렸습니다.") : L("파일 이름을 변경했습니다."); refresh() }
            } catch {
                DispatchQueue.main.async { busy = false; canUndo = engine.canUndo; errorText = error.localizedDescription; showingError = true; message = L("오류를 확인한 뒤 다시 시도하세요."); refresh() }
            }
        }
    }
}

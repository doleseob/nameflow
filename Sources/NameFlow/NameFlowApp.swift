import SwiftUI
import AppKit
import UniformTypeIdentifiers
import RenameCore

@main
struct NameFlowApp: App {
    @StateObject private var model = WorkspaceModel()
    @StateObject private var appearance = AppAppearance()
    @StateObject private var updater = AppUpdater()
    init() { AppTypography.registerFonts() }
    var body: some Scene {
        WindowGroup("nameflow") {
            ContentView(model: model)
                .environmentObject(appearance)
                .environmentObject(updater)
                .onAppear { updater.showInstalledNotice() }
                .font(AppTypography.font())
                .preferredColorScheme(appearance.theme.colorScheme)
                .tint(Color(nsColor: appearance.theme.accent))
        }.defaultSize(width: 1120, height: 740)
            .commands {
                CommandGroup(replacing: .appInfo) {
                    Button(A("About nameflow")) { showNameflowAbout() }
                    Button(U("Check for Updates…")) { checkForUpdates() }
                        .disabled(updater.busy || model.busy)
                }
                CommandGroup(replacing: .undoRedo) {
                    Button(L("편집 되돌리기")) { model.undo() }.keyboardShortcut("z").disabled(!model.canUndoDraft || model.busy)
                }
                CommandGroup(replacing: .saveItem) {
                    Button(L("파일 이름 저장")) { model.save() }.keyboardShortcut("s").disabled(!model.canSave)
                }
            }
        Settings {
            AppearanceSettings()
                .environmentObject(appearance)
                .background(SettingsCloseShortcut())
        }
    }
    private func checkForUpdates() {
        updater.check {
            model.commitEditing()
            return model.pendingCount > 0 || model.busy || model.loadingDrop
        }
    }
}
private struct WorkspaceTransfer: @unchecked Sendable { let workspace: RenameWorkspace }
private final class DropBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var urls: [URL] = []
    func append(_ url: URL) { lock.lock(); defer { lock.unlock() }; urls.append(url) }
    func snapshot() -> [URL] { lock.lock(); defer { lock.unlock() }; return urls }
}

@MainActor
final class WorkspaceModel: ObservableObject {
    private let workspace = RenameWorkspace()
    private let fileIcons = NSCache<NSString, NSImage>()

    func icon(for url: URL) -> NSImage {
        let key = url.path as NSString
        if let icon = fileIcons.object(forKey: key) { return icon }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        fileIcons.setObject(icon, forKey: key)
        return icon
    }
    @Published var rows: [RenameDraft] = []
    @Published var selected = Set<UUID>() { didSet { if selectedScope && oldValue != selected { validate() } } }
    @Published var selectedScope = false { didSet { validate() } }
    @Published private(set) var canUndoDraft = false
    @Published private(set) var canUndoSaved = false
    @Published var busy = false
    @Published var loadingDrop = false
    @Published var previewError: String?
    @Published var error: String?
    @Published var message = L("편집 내용은 미리보기에만 반영됩니다. 저장을 누르면 실제 파일명이 바뀝니다.")
    var scope: Set<UUID>? { selectedScope ? selected : nil }
    var pendingCount: Int { rows.filter(\.isChanged).count }
    var scopedCount: Int { rows.filter { $0.isChanged && (!selectedScope || selected.contains($0.id)) }.count }
    var canSave: Bool { !busy && !loadingDrop && scopedCount > 0 && previewError == nil }
    func commitEditing() { NSApp.keyWindow?.makeFirstResponder(nil) }
    private func sync() { canUndoDraft = workspace.canUndoDraft; canUndoSaved = workspace.canUndoSaved; rows = workspace.rows; selected.formIntersection(Set(rows.map(\.id))); validate() }
    private func validate() {
        guard !busy else { return }
        do { _ = try workspace.previewSave(ids: scope); previewError = nil }
        catch { previewError = error.localizedDescription }
    }
    func edit(_ id: UUID, stem: String) {
        guard !busy && !loadingDrop else { return }
        do { try workspace.editStem(id: id, stem: stem); sync() }
        catch { self.error = error.localizedDescription }
    }
    func apply(_ operation: DraftOperation) {
        guard !busy && !loadingDrop else { return }
        commitEditing()
        guard !selectedScope || !selected.isEmpty else { return }
        do { try workspace.apply(operation, to: scope); sync(); message = L("미리보기에 적용했습니다. 저장 전에는 파일이 바뀌지 않습니다.") }
        catch { self.error = error.localizedDescription }
    }
    func previewGroup(ranges: [Range<Int>], replacement: String, ids: Set<UUID>) throws -> [RenameDraft] {
        try workspace.preview(.selection(ranges: ranges, replacement: replacement), to: ids)
    }
    func applyGroup(ranges: [Range<Int>], replacement: String, ids: Set<UUID>) -> Bool {
        guard !busy && !loadingDrop else { return false }
        do { try workspace.apply(.selection(ranges: ranges, replacement: replacement), to: ids); sync(); message = L("미리보기에 적용했습니다. 저장 전에는 파일이 바뀌지 않습니다."); return true }
        catch { self.error = error.localizedDescription; return false }
    }
    func undo() {
        commitEditing()
        guard !busy else { return }
        _ = workspace.undoDraft(); sync()
        message = L("마지막 편집을 되돌렸습니다.")
    }
    func removeSelected() {
        guard !busy && !loadingDrop else { return }
        commitEditing(); workspace.remove(ids: selected); selected.removeAll(); sync()
    }
    func clear() { guard !busy && !loadingDrop else { return }; commitEditing(); workspace.clear(); selected.removeAll(); sync() }
    func sort() {
        guard !busy && !loadingDrop else { return }
        commitEditing()
        do { try workspace.reorder(ids: rows.sorted { $0.originalName.localizedStandardCompare($1.originalName) == .orderedAscending }.map(\.id)); sync() }
        catch { self.error = error.localizedDescription }
    }
    func moveSelected(up: Bool) {
        guard !busy && !loadingDrop else { return }
        commitEditing()
        var order = rows.map(\.id)
        guard order.count > 1 else { return }
        if up {
            for index in 1..<order.count where selected.contains(order[index]) && !selected.contains(order[index - 1]) {
                order.swapAt(index, index - 1)
            }
        } else {
            for index in stride(from: order.count - 2, through: 0, by: -1)
            where selected.contains(order[index]) && !selected.contains(order[index + 1]) {
                order.swapAt(index, index + 1)
            }
        }
        do { try workspace.reorder(ids: order); sync() }
        catch { self.error = error.localizedDescription }
    }
    func add(_ incoming: [URL]) {
        guard !busy else { return }
        var files: [URL] = []
        for url in incoming {
            guard let v = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey, .isRegularFileKey]), v.isSymbolicLink != true else { continue }
            if v.isDirectory == true {
                let children = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: [.isRegularFileKey, .isSymbolicLinkKey], options: [.skipsHiddenFiles])) ?? []
                files += children.filter { child in guard let value = try? child.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey]) else { return false }; return value.isRegularFile == true && value.isSymbolicLink != true }.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            } else if v.isRegularFile == true { files.append(url) }
        }
        do { try workspace.add(urls: files); sync() }
        catch { self.error = error.localizedDescription }
    }
    func chooseFiles() {
        guard !busy && !loadingDrop else { return }
        commitEditing()
        let panel = NSOpenPanel(); panel.allowsMultipleSelection = true; panel.canChooseDirectories = true; panel.canChooseFiles = true
        if panel.runModal() == .OK { add(panel.urls) }
    }
    func save(undoSaved: Bool = false) {
        commitEditing()
        guard !busy && !loadingDrop && (undoSaved ? canUndoSaved : canSave) else { return }
        busy = true
        message = undoSaved ? L("저장한 파일명을 되돌리는 중…") : L("파일 이름을 저장하는 중…")
        let transfer = WorkspaceTransfer(workspace: workspace), ids = scope
        DispatchQueue.global(qos: .userInitiated).async {
            let failure: String?
            do { if undoSaved { try transfer.workspace.undoSaved() } else { _ = try transfer.workspace.save(ids: ids) }; failure = nil }
            catch { failure = error.localizedDescription }
            DispatchQueue.main.async {
                self.busy = false; self.sync()
                if let failure { self.error = failure; self.message = L("오류를 확인한 뒤 다시 시도하세요.") }
                else { self.message = undoSaved ? L("저장 전 파일명으로 되돌렸습니다.") : L("파일명을 저장했습니다.") }
            }
        }
    }
}

private enum InspectorOperation: String, CaseIterable { case rename, number, affix, replace, normalize }
struct ContentView: View {
    @EnvironmentObject private var updater: AppUpdater
    @EnvironmentObject private var appearance: AppAppearance
    @ObservedObject var model: WorkspaceModel
    @State private var operation: InspectorOperation = .rename
    @State private var baseName = ""
    @State private var separator = "_"
    @State private var start = 1
    @State private var digits = 3
    @State private var position: AffixPosition = .prefix
    @State private var affix = ""
    @State private var find = ""
    @State private var replacement = ""
    @State private var targeted = false
    @State private var groupSelection: GroupSelectionRequest?
    @State private var referenceID: UUID?
    @State private var referenceRanges: [Range<Int>] = []
    @State private var selectionAnchor: UUID?
    @State private var dragSelectionBase = Set<UUID>()
    @State private var dragSelectionAnchor: UUID?

    private func clearPositions() {
        referenceID = nil
        referenceRanges = []
        NameTextView.clearReference()
    }

    private func selectRow(_ id: UUID, flags explicitFlags: NSEvent.ModifierFlags? = nil) {
        clearPositions()
        let flags = explicitFlags ?? NSApp.currentEvent?.modifierFlags ?? []
        let order = model.rows.map(\.id)
        if flags.contains(.shift), let anchor = selectionAnchor,
           let first = order.firstIndex(of: anchor), let last = order.firstIndex(of: id) {
            let range = Set(order[min(first, last)...max(first, last)])
            model.selected = flags.contains(.command) ? model.selected.union(range) : range
        } else if flags.contains(.command) {
            if !model.selected.insert(id).inserted { model.selected.remove(id) }
            selectionAnchor = id
        } else {
            model.selected = [id]
            selectionAnchor = id
        }
    }

    private func openPositionEdit(_ row: RenameDraft, ranges: [Range<Int>]) {
        let ids = model.scope ?? Set(model.rows.map(\.id))
        guard !ids.isEmpty else {
            model.error = G("먼저 적용할 파일과 기준 파일을 선택하세요.")
            return
        }
        groupSelection = GroupSelectionRequest(referenceName: row.newName, ids: ids, ranges: ranges,
                                               scopeLabel: model.selectedScope ? L("선택한 파일") : L("전체 파일"))
    }

    private var canEditPositions: Bool {
        guard let id = referenceID, !referenceRanges.isEmpty,
              model.rows.contains(where: { $0.id == id }) else { return false }
        return model.scope?.isEmpty != true
    }
    private var locked: Bool { model.busy || model.loadingDrop }
    var body: some View {
        HStack(spacing: 0) {
            inspector.frame(width: 250)
            Divider()
            mainPanel
        }.frame(minWidth: 960, minHeight: 620)
            .background(Color(nsColor: appearance.theme.sidebar))
            .disabled(locked)
            .onChange(of: model.rows.map(\.newName)) {
                clearPositions()
            }
            .onChange(of: model.rows.map(\.id)) { _, ids in
                if let id = referenceID, !ids.contains(id) { referenceID = nil; referenceRanges = []; NameTextView.clearReference() }
            }
            .sheet(item: $groupSelection, onDismiss: clearPositions) { request in GroupSelectionSheet(model: model, request: request) }
            .onDrop(of: [.fileURL], isTargeted: $targeted, perform: receiveDrop)
            .alert(L("작업을 완료하지 못했습니다"), isPresented: Binding(get: { model.error != nil }, set: { if !$0 { model.error = nil } })) { Button(L("확인"), role: .cancel) { model.error = nil } } message: { Text(model.error ?? "") }
    }
    private var inspector: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Text("nameflow").font(AppTypography.font(size: 22, weight: .semibold))
                    Spacer()
                    SettingsLink { Image(systemName: "gearshape").symbolRenderingMode(.monochrome) }
                        .buttonStyle(.plain).focusEffectDisabled().help(A("Settings…")).accessibilityLabel(A("Settings…"))
                }
                HStack {
                    Text(AppVersion.label)
                    Spacer()
                    Button(U("Check for Updates…")) {
                        updater.check {
                            model.commitEditing()
                            return model.pendingCount > 0 || model.busy || model.loadingDrop
                        }
                    }.buttonStyle(.link).disabled(updater.busy || model.busy)
                }.font(AppTypography.font(size: 11))
                    .foregroundStyle(Color(nsColor: appearance.theme.secondaryText))
                Text("여러 파일 이름을 빠르고 쉽게").font(AppTypography.font(size: 11)).foregroundStyle(Color(nsColor: appearance.theme.secondaryText))
            }.padding(.bottom, 6)
            field(L("적용 범위")) {
                Picker(L("적용 범위"), selection: $model.selectedScope) {
                    Text(L("전체 파일")).tag(false)
                    Text(L("선택한 파일")).tag(true)
                }.pickerStyle(.segmented).labelsHidden()
            }
            Divider()
            field(L("이름 작업")) {
                Picker(L("이름 작업"), selection: $operation) {
                    Text(L("기본 이름 바꾸기")).tag(InspectorOperation.rename)
                    Text(L("번호 붙이기")).tag(InspectorOperation.number)
                    Text(L("앞뒤에 문자 추가")).tag(InspectorOperation.affix)
                    Text(L("문자 찾아 바꾸기")).tag(InspectorOperation.replace)
                    Text(L("한글 이름 정리")).tag(InspectorOperation.normalize)
                }.labelsHidden().frame(maxWidth: .infinity)
            }
            operationControls
            Button(L("미리보기에 적용")) { stageOperation() }.frame(maxWidth: .infinity).disabled(model.rows.isEmpty || (model.selectedScope && model.selected.isEmpty) || !operationValid)
            Text(L("작업은 현재 미리보기 이름에 차례로 쌓입니다. 확장자는 유지합니다.")).font(AppTypography.font(size: 11)).foregroundStyle(Color(nsColor: appearance.theme.secondaryText)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Divider()
            Text(G("오른쪽 이름에서 드래그하면 교체할 범위가, 클릭하면 삽입할 위치가 정해집니다. 표 위의 위치 편집을 누르세요.")).font(AppTypography.font(size: 11)).foregroundStyle(Color(nsColor: appearance.theme.secondaryText)).fixedSize(horizontal: false, vertical: true)
        }.padding(22).background(Color(nsColor: appearance.theme.sidebar))
    }
    @ViewBuilder private var operationControls: some View {
        VStack(alignment: .leading, spacing: 14) {
            switch operation {
            case .rename:
                field(L("기본 이름")) { TextField(L("원하는 이름 입력"), text: $baseName) }
            case .number:
                positionPicker
                HStack(alignment: .top, spacing: 12) {
                    field(L("시작 번호")) { TextField("1", value: $start, format: .number.grouping(.never)) }
                    field(L("번호 자릿수")) { Picker(L("번호 자릿수"), selection: $digits) { ForEach(1...8, id: \.self) { Text("\($0)").tag($0) } }.labelsHidden() }
                }
                field(L("구분자")) { TextField("_", text: $separator) }
                Text(L("현재 이름을 유지하며 번호를 붙입니다. 번호는 목록 순서대로 붙습니다.")).font(AppTypography.font(size: 11)).foregroundStyle(Color(nsColor: appearance.theme.secondaryText))
            case .affix:
                positionPicker
                field(L("추가할 문자")) { TextField(L("문자 입력"), text: $affix) }
            case .replace:
                field(L("찾을 문자")) { TextField(L("찾을 문자 입력"), text: $find) }
                field(L("바꿀 문자")) { TextField(L("비워 두면 삭제"), text: $replacement) }
                Text(L("영문 대소문자를 구분합니다.")).font(AppTypography.font(size: 11)).foregroundStyle(Color(nsColor: appearance.theme.secondaryText))
            case .normalize:
                Text(L("현재 이름의 분리된 한글을 합칩니다. USB·NAS 등에서는 다시 분리될 수 있습니다.")).font(AppTypography.font(size: 12)).foregroundStyle(Color(nsColor: appearance.theme.secondaryText))
            }
        }.textFieldStyle(.roundedBorder)
    }
    private var positionPicker: some View {
        field(L("붙일 위치")) {
            Picker(L("붙일 위치"), selection: $position) { Text(L("앞에")).tag(AffixPosition.prefix); Text(L("뒤에")).tag(AffixPosition.suffix) }.pickerStyle(.segmented).labelsHidden()
        }
    }
    private var operationValid: Bool {
        switch operation { case .rename: !baseName.isEmpty; case .number: start >= 0; case .affix: !affix.isEmpty; case .replace: !find.isEmpty; case .normalize: true }
    }
    private func stageOperation() {
        switch operation {
        case .rename: model.apply(.setName(baseName))
        case .number: model.apply(.number(position: position, start: start, digits: digits, separator: separator))
        case .affix: model.apply(.affix(position: position, text: affix))
        case .replace: model.apply(.replace(find: find, replacement: replacement))
        case .normalize: model.apply(.normalize)
        }
    }
    private func field<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 7) { Text(title).font(AppTypography.font(size: 11, weight: .medium)).foregroundStyle(Color(nsColor: appearance.theme.secondaryText)); content() }
    }
    private var mainPanel: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Button(action: model.chooseFiles) { Label(L("파일 추가"), systemImage: "plus") }.keyboardShortcut("o")
                Button(L("선택 제거"), systemImage: "minus") { model.removeSelected() }.disabled(model.selected.isEmpty)
                Button(L("비우기")) { model.clear() }.disabled(model.rows.isEmpty)
                Divider().frame(height: 18)
                Button(L("이름순 정렬"), systemImage: "arrow.up.arrow.down") { model.sort() }.disabled(model.rows.isEmpty)
                Button { model.moveSelected(up: true) } label: { Image(systemName: "arrow.up") }
                    .help(L("선택 파일 위로")).disabled(model.selected.isEmpty)
                Button { model.moveSelected(up: false) } label: { Image(systemName: "arrow.down") }
                    .help(L("선택 파일 아래로")).disabled(model.selected.isEmpty)
                Spacer(minLength: 4)
                Button(L("선택 해제"), action: clearPositions)
                    .keyboardShortcut(.escape, modifiers: [])
                    .disabled(referenceID == nil)
                Button(G("위치 편집…"), systemImage: "text.cursor") {
                    if let row = model.rows.first(where: { $0.id == referenceID }) {
                        openPositionEdit(row, ranges: referenceRanges)
                    }
                }.disabled(!canEditPositions)
                Button(action: model.undo) { Image(systemName: "arrow.uturn.backward") }.help(L("편집 되돌리기") + " ⌘Z").disabled(!model.canUndoDraft)
            }.controlSize(.small).padding(.horizontal, 20).padding(.vertical, 16)
            Divider()
            if model.rows.isEmpty { emptyState }
            else {
                HStack(spacing: 10) {
                    Text(L("현재 이름")).frame(maxWidth: .infinity, alignment: .leading)
                    Text(L("바뀔 이름")).frame(maxWidth: .infinity, alignment: .leading)
                }.font(AppTypography.font(size: 12, weight: .semibold)).padding(.horizontal, 20).padding(.vertical, 9)
                    .overlay { Rectangle().fill(Color(nsColor: appearance.theme.secondaryText).opacity(0.28)).frame(width: 1).allowsHitTesting(false).accessibilityHidden(true) }
                Divider()
                GeometryReader { viewport in
                ScrollView {
                    VStack(spacing: 0) {
                    LazyVStack(spacing: 1) {
                        ForEach(Array(model.rows.enumerated()), id: \.element.id) { index, row in
                            let selected = model.selected.contains(row.id)
                            let foreground = selected ? appearance.theme.selectionText : appearance.theme.text
                            HStack(spacing: 10) {
                                HStack(spacing: 8) {
                                    Image(nsImage: model.icon(for: row.source)).resizable().frame(width: 18, height: 18)
                                    Text(row.originalName).lineLimit(1).truncationMode(.middle)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading).frame(height: 31)
                                .overlay {
                                    NativeRowSelection(rowIndex: index, rowCount: model.rows.count, rowStride: 32,
                                                       enabled: !locked, selected: selected, name: row.originalName,
                                                       onBegin: { flags in
                                                           model.commitEditing()
                                                           dragSelectionBase = model.selected
                                                           dragSelectionAnchor = flags.contains(.shift) ? (selectionAnchor ?? row.id) : row.id
                                                           selectRow(row.id, flags: flags)
                                                       }, onDrag: { endIndex, flags in
                                                           let order = model.rows.map(\.id)
                                                           guard let anchor = dragSelectionAnchor,
                                                                 let first = order.firstIndex(of: anchor), order.indices.contains(endIndex) else { return }
                                                           let range = Set(order[min(first, endIndex)...max(first, endIndex)])
                                                           let next = flags.contains(.command) ? dragSelectionBase.union(range) : range
                                                           if model.selected != next { model.selected = next }
                                                       }, onAccessibleSelect: { selectRow(row.id, flags: []) })
                                }
                                .accessibilityAddTraits(selected ? .isSelected : [])
                                .accessibilityAction { selectRow(row.id) }
                                .help(row.source.path)
                                HStack(spacing: 4) {
                                    InlineNameEditor(stem: row.stem, enabled: !locked, rowColor: foreground,
                                                     onActivate: {
                                                         if referenceID != row.id { referenceID = row.id; referenceRanges = [] }
                                                     }, onChange: { _ in }, onUndo: model.undo,
                                                     onFind: { text in find = text; operation = .replace },
                                                     onGroupSelection: { openPositionEdit(row, ranges: $0) },
                                                     onPositionChange: { ranges in
                                                         referenceID = row.id
                                                         referenceRanges = ranges
                                                     }, positionRanges: row.id == referenceID ? referenceRanges : [],
                                                     onDeactivate: {
                                                         if referenceID == row.id { referenceID = nil; referenceRanges = [] }
                                                     })
                                        .id(row.id).frame(height: 28)
                                    if !row.fileExtension.isEmpty { Text("." + row.fileExtension) }
                                    if row.isChanged { Image(systemName: "circle.fill").font(.system(size: 5)).accessibilityLabel(L("변경됨")) }
                                }.frame(maxWidth: .infinity)
                            }
                            .foregroundStyle(Color(nsColor: foreground))
                            .padding(.horizontal, 10)
                            .background(selected ? Color(nsColor: appearance.theme.selectionBackground) : .clear, in: RoundedRectangle(cornerRadius: 5))
                        }
                    }.padding(.horizontal, 10).padding(.top, 4).padding(.bottom, 1)
                    HStack(spacing: 0) {
                        NativeRowSelection(rowIndex: model.rows.count, rowCount: model.rows.count, rowStride: 32,
                                           blankArea: true, enabled: !locked, selected: false, name: "",
                                           onBegin: { flags in
                                               model.commitEditing(); clearPositions()
                                               dragSelectionBase = model.selected
                                               dragSelectionAnchor = flags.contains(.shift) ? (selectionAnchor ?? model.rows.last?.id) : model.rows.last?.id
                                               if !flags.contains(.command) && !flags.contains(.shift) { model.selected.removeAll() }
                                           }, onDrag: { endIndex, flags in
                                               let order = model.rows.map(\.id)
                                               guard let anchor = dragSelectionAnchor, let first = order.firstIndex(of: anchor), order.indices.contains(endIndex) else { return }
                                               let range = Set(order[min(first, endIndex)...max(first, endIndex)])
                                               model.selected = flags.contains(.command) ? dragSelectionBase.union(range) : range
                                               selectionAnchor = anchor
                                           }, onAccessibleSelect: {})
                            .frame(maxWidth: .infinity).accessibilityHidden(true)
                        Color.clear.frame(maxWidth: .infinity).allowsHitTesting(false)
                    }.frame(height: max(0, viewport.size.height - CGFloat(model.rows.count * 32 + 4)))
                    }
                }
                .overlay(alignment: .center) {
                    Rectangle().fill(Color(nsColor: appearance.theme.secondaryText).opacity(0.28)).frame(width: 1).allowsHitTesting(false).accessibilityHidden(true)
                }
                }

            }
            Divider()
            VStack(alignment: .leading, spacing: 10) {
                if let error = model.previewError { Label(error, systemImage: "exclamationmark.triangle").font(AppTypography.font(size: 11)).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(LF("%d개 파일 · 전체 %d개 변경 · 범위 내 %d개 변경", model.rows.count, model.pendingCount, model.scopedCount)).font(AppTypography.font(size: 11, weight: .medium))
                        Text(model.message).font(AppTypography.font(size: 11)).foregroundStyle(Color(nsColor: appearance.theme.secondaryText)).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    if locked { ProgressView().controlSize(.small) }
                    Button(L("저장 되돌리기")) { model.save(undoSaved: true) }.disabled(!model.canUndoSaved).help(L("마지막으로 저장한 실제 파일명을 되돌립니다."))
                    Button(LF("%d개 이름 저장", model.scopedCount)) { model.save() }.buttonStyle(.borderedProminent).tint(Color(nsColor: appearance.theme.saveAccent)).disabled(!model.canSave)
                }
            }.padding(18)
        }.background(targeted ? Color(nsColor: appearance.theme.accent).opacity(0.08) : Color(nsColor: appearance.theme.canvas))
            .foregroundStyle(Color(nsColor: appearance.theme.text))
    }
    private var emptyState: some View {
        VStack(spacing: 15) {
            Image(systemName: "doc.on.doc").font(.system(size: 42, weight: .ultraLight)).foregroundStyle(Color(nsColor: appearance.theme.secondaryText))
            Text(L("파일을 여기에 놓으세요")).font(AppTypography.font(size: 18, weight: .medium))
            Text(L("파일이나 폴더를 드래그하거나 ‘파일 추가’를 누르세요.\n폴더에서는 바로 안에 있는 파일만 가져옵니다.")).font(AppTypography.font(size: 12)).foregroundStyle(Color(nsColor: appearance.theme.secondaryText)).multilineTextAlignment(.center)
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
    private func receiveDrop(_ providers: [NSItemProvider]) -> Bool {
        guard !locked else { return false }
        model.commitEditing(); model.loadingDrop = true
        let group = DispatchGroup(), buffer = DropBuffer()
        for provider in providers {
            group.enter()
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { value, _ in
                if let url = (value as? URL) ?? (value as? Data).flatMap({ URL(dataRepresentation: $0, relativeTo: nil) }) { buffer.append(url) }
                group.leave()
            }
        }
        group.notify(queue: .main) { model.loadingDrop = false; model.add(buffer.snapshot().sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }) }
        return true
    }
}

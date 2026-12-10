import SwiftUI
import AppKit
import RenameCore

struct GroupSelectionRequest: Identifiable {
    let id = UUID()
    let referenceName: String
    let ids: Set<UUID>
    let ranges: [Range<Int>]
    let scopeLabel: String
    init(referenceName: String, ids: Set<UUID>, ranges: [Range<Int>], scopeLabel: String = "선택 파일") {
        self.referenceName = referenceName; self.ids = ids; self.ranges = ranges; self.scopeLabel = scopeLabel
    }
}
struct GroupSelectionSheet: View {
    @ObservedObject var model: WorkspaceModel
    let request: GroupSelectionRequest
    @EnvironmentObject private var appearance: AppAppearance
    @Environment(\.dismiss) private var dismiss
    @State private var replacement = ""
    private var preview: Result<[RenameDraft], Error> { Result { try model.previewGroup(ranges: request.ranges, replacement: replacement, ids: request.ids) } }
    private var isInsertion: Bool { request.ranges.count == 1 && request.ranges[0].isEmpty }
    private var currentRows: [RenameDraft] { model.rows.filter { request.ids.contains($0.id) } }
    private var theme: AppTheme { appearance.theme }
    var body: some View {
        let result = preview
        let updatedRows = Dictionary(uniqueKeysWithValues: ((try? result.get()) ?? []).map { ($0.id, $0) })
        let issue: String? = { if case .failure(let error) = result { return error.localizedDescription }; return nil }()
        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: isInsertion ? "text.insert" : "selection.pin.in.out")
                        .font(.system(size: 20, weight: .medium))
                        .foregroundStyle(Color(nsColor: theme.accent))
                        .frame(width: 44, height: 44)
                        .background(Color(nsColor: theme.selectionBackground), in: RoundedRectangle(cornerRadius: 12))
                    VStack(alignment: .leading, spacing: 5) {
                        Text(G(isInsertion ? "커서 위치 일괄 삽입" : "선택 위치 일괄 편집")).font(AppTypography.font(size: 21, weight: .semibold))
                        Text(G(isInsertion ? "같은 위치에 새 문자를 넣습니다." : "선택한 문자 위치를 같은 내용으로 바꿉니다.")).foregroundStyle(Color(nsColor: theme.secondaryText))
                    }
                    Spacer(minLength: 8)
                    Text(G(request.scopeLabel) + " · " + String(request.ids.count))
                        .font(AppTypography.font(size: 11, weight: .medium)).padding(.horizontal, 10).padding(.vertical, 6)
                        .background(Color(nsColor: theme.canvas), in: Capsule())
                }
                VStack(alignment: .leading, spacing: 7) {
                    Text(G(isInsertion ? "넣을 문자" : "바꿀 문자")).font(AppTypography.font(size: 12, weight: .medium))
                    TextField(G(isInsertion ? "넣을 문자" : "비워 두면 선택 부분을 삭제합니다."), text: $replacement)
                        .textFieldStyle(.roundedBorder).controlSize(.large)
                    Text(G("공백 문자도 입력할 수 있습니다. 확장자는 유지합니다.")).font(AppTypography.font(size: 11)).foregroundStyle(Color(nsColor: theme.secondaryText))
                }
            }.padding(24)
            Divider()
            HStack(spacing: 18) {
                legend("변경 전", color: theme.selectionBackground)
                legend("변경 후", color: theme.insertionHighlight)
            }.padding(.horizontal, 24).padding(.top, 16).padding(.bottom, 9)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(currentRows.enumerated()), id: \.element.id) { index, row in
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 7) {
                                Text(String(format: "%02d", index + 1)).foregroundStyle(Color(nsColor: theme.secondaryText))
                                if row.newName == request.referenceName {
                                    Text(G("기준 파일")).foregroundStyle(Color(nsColor: theme.accent))
                                }
                            }.font(AppTypography.font(size: 10, weight: .medium))
                            HStack(alignment: .top, spacing: 18) {
                                highlightedName(row: row, after: false).frame(maxWidth: .infinity, alignment: .leading)
                                Image(systemName: "arrow.right").font(.system(size: 11)).foregroundStyle(Color(nsColor: theme.secondaryText)).padding(.top, 2).accessibilityHidden(true)
                                Group {
                                    if let updated = updatedRows[row.id] { highlightedName(row: updated, after: true) }
                                    else { Text(G("수정 필요")).foregroundStyle(Color(nsColor: theme.secondaryText)) }
                                }.frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color(nsColor: theme.canvas), in: RoundedRectangle(cornerRadius: 10))
                            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color(nsColor: theme.secondaryText).opacity(0.12), lineWidth: 1))
                    }
                }.padding(.horizontal, 24).padding(.bottom, 16)
            }.frame(minHeight: 160, maxHeight: .infinity)
            Divider()
            VStack(alignment: .leading, spacing: 12) {
                if let issue {
                    Label(issue, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                } else {
                    Label(G("아직 파일은 바뀌지 않습니다. 미리보기에 적용한 뒤 저장하세요."), systemImage: "checkmark.shield")
                        .font(AppTypography.font(size: 11)).foregroundStyle(Color(nsColor: theme.secondaryText))
                }
                HStack {
                    Text(G("짧은 파일명이나 빈 이름이 생기면 전체 작업을 멈춥니다.")).font(AppTypography.font(size: 10)).foregroundStyle(Color(nsColor: theme.secondaryText)).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 16)
                    Button(G("취소")) { dismiss() }.keyboardShortcut(.cancelAction)
                    Button(G("미리보기에 적용")) { if model.applyGroup(ranges: request.ranges, replacement: replacement, ids: request.ids) { dismiss() } }
                        .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                        .tint(Color(nsColor: theme.saveAccent)).disabled(issue != nil || model.busy || (isInsertion && replacement.isEmpty))
                }
            }.padding(.horizontal, 24).padding(.vertical, 18)
        }.frame(minWidth: 680, idealWidth: 760, maxWidth: 860, minHeight: 500, idealHeight: 600, maxHeight: 760)
            .font(AppTypography.font()).foregroundStyle(Color(nsColor: theme.text))
            .background(Color(nsColor: theme.sidebar)).preferredColorScheme(theme.colorScheme)
    }
    private func legend(_ title: String, color: NSColor) -> some View {
        HStack(spacing: 7) { RoundedRectangle(cornerRadius: 3).fill(Color(nsColor: color)).frame(width: 14, height: 10); Text(G(title)).font(AppTypography.font(size: 11, weight: .medium)) }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private func highlightedName(row: RenameDraft, after: Bool) -> some View {
        let characters = Array(row.stem)
        let sorted = request.ranges.sorted { $0.lowerBound < $1.lowerBound }
        var spans: [Range<Int>] = []
        var offset = 0
        for range in sorted {
            let lower = after ? range.lowerBound + offset : range.lowerBound
            let length = after ? replacement.count : range.count
            spans.append(lower..<(lower + length))
            if after { offset += replacement.count - range.count }
        }
        var output = AttributedString()
        for position in 0...characters.count {
            if spans.contains(where: { $0.isEmpty && $0.lowerBound == position }) {
                var marker = AttributedString("│")
                marker.foregroundColor = Color(nsColor: theme.accent)
                marker.backgroundColor = Color(nsColor: after ? theme.insertionHighlight : theme.selectionBackground)
                output.append(marker)
            }
            if position < characters.count {
                var character = AttributedString(String(characters[position]))
                if spans.contains(where: { $0.contains(position) }) {
                    character.backgroundColor = Color(nsColor: after ? theme.insertionHighlight : theme.selectionBackground)
                    character.foregroundColor = Color(nsColor: after ? theme.insertionText : theme.selectionText)
                }
                output.append(character)
            }
        }
        if !row.fileExtension.isEmpty {
            var ext = AttributedString("." + row.fileExtension)
            ext.foregroundColor = Color(nsColor: theme.secondaryText)
            output.append(ext)
        }
        return Text(output).font(AppTypography.font(size: 14)).fixedSize(horizontal: false, vertical: true)
    }
}

func G(_ key: String) -> String {
    let translations: [String: (String, String)] = [
        "같은 위치에 새 문자를 넣습니다.": ("Insert new text at the same position.", "同じ位置に新しい文字を入れます。"),
        "선택한 문자 위치를 같은 내용으로 바꿉니다.": ("Replace the chosen positions with the same text.", "選択した位置を同じ文字列に置き換えます。"),
        "바꿀 문자": ("Replacement text", "置換する文字"),
        "비워 두면 선택 부분을 삭제합니다.": ("Leave empty to delete selected text.", "空欄にすると選択部分を削除します。"),
        "공백 문자도 입력할 수 있습니다. 확장자는 유지합니다.": ("Spaces are allowed. Extensions stay unchanged.", "空白も入力できます。拡張子は保持します。"),
        "변경 전": ("Before", "変更前"),
        "변경 후": ("After", "変更後"),
        "수정 필요": ("Needs attention", "修正が必要"),
        "아직 파일은 바뀌지 않습니다. 미리보기에 적용한 뒤 저장하세요.": ("Files stay unchanged. Apply to the preview, then save.", "実際のファイルはまだ変わりません。プレビューに適用してから保存してください。"),
        "짧은 파일명이나 빈 이름이 생기면 전체 작업을 멈춥니다.": ("If a name is too short or becomes empty, nothing is applied.", "名前が短すぎるか空になる場合、全体に適用しません。"),

        "위치 편집…": ("Edit positions…", "位置を編集…"),
        "먼저 적용할 파일과 기준 파일을 선택하세요.": ("Select the target files and include the reference file.", "対象ファイルと基準ファイルを選択してください。"),
        "오른쪽 이름에서 드래그하면 교체할 범위가, 클릭하면 삽입할 위치가 정해집니다. 표 위의 위치 편집을 누르세요.": ("Drag to choose a range or click to set an insertion point. Then choose Edit positions above the list.", "右欄をドラッグして範囲を選ぶか、クリックして挿入位置を指定し、一覧上部の「位置を編集」を押してください。"),
        "선택 위치를 선택 파일에 적용…": ("Apply selected positions to selected files…", "選択位置を選択ファイルに適用…"),
        "전체 파일": ("All files", "すべてのファイル"),
        "선택 파일": ("Selected files", "選択ファイル"),
        "커서 위치 일괄 삽입": ("Insert at the same caret position", "同じカーソル位置に一括挿入"),
        "%d개 파일에 같은 문자 위치를 적용합니다.": ("Apply the same character positions to %d files.", "%d個のファイルの同じ文字位置に適用します。"),
        "각 파일의 같은 커서 위치에 문자를 넣습니다. 공백 문자도 입력할 수 있습니다.": ("Insert text at the same caret position in each file. Spaces are allowed.", "各ファイルの同じカーソル位置に文字を入れます。空白文字も入力できます。"),
        "넣을 문자": ("Text to insert", "挿入する文字"),
        "선택 위치 일괄 편집": ("Edit selected positions together", "選択位置を一括編集"),
        "선택한 %d개 파일에 같은 문자 위치를 적용합니다.": ("Apply the same character positions to %d selected files.", "選択した%d個のファイルの同じ文字位置に適用します。"),
        "기준 파일": ("Reference file", "基準ファイル"),
        "문자 내용이 달라도 선택한 위치를 바꿉니다. 각 선택 영역에 같은 문자를 넣습니다. 빈칸은 삭제이며 공백 문자도 입력할 수 있습니다.": ("Replace the selected positions even when their text differs. Each selected range gets the same replacement. Empty text deletes; spaces are allowed.", "文字が異なっていても同じ位置を置換します。各選択範囲に同じ文字を入れます。空欄は削除となり、空白文字も入力できます。"),
        "넣을 문자 · 비우면 삭제": ("Replacement · leave empty to delete", "置換する文字・空欄で削除"),
        "길이가 짧거나 이름이 비게 되는 파일이 있으면 전체 작업을 적용하지 않습니다. 실제 파일은 저장할 때 바뀝니다.": ("If a filename is too short or would become empty, nothing is applied. Files change only when you save.", "名前が短すぎる、または空になるファイルがある場合、全体に適用しません。実際のファイルは保存時に変更されます。"),
        "기준 파일을 포함해 두 개 이상의 파일을 선택하세요.": ("Select at least two files, including the reference file.", "基準ファイルを含む2個以上のファイルを選択してください。"),
        "바뀔 이름 · 편집 가능": ("New name · editable", "変更後の名前・編集可能"),
        "오른쪽 입력 칸에서 드래그한 뒤 입력하세요. Shift로 범위를 늘리고 ⌘로 구간을 추가합니다.": ("Drag in the right-hand field and type. Use Shift to extend or ⌘ to add a range.", "右側の入力欄でドラッグして入力します。Shift で範囲を広げ、⌘ で範囲を追加します。"),
        "취소": ("Cancel", "キャンセル"), "미리보기에 적용": ("Apply to preview", "プレビューに適用")
    ]
    guard CoreLocalization.language != "ko", let value = translations[key] else { return key }
    return CoreLocalization.language == "ja" ? value.1 : value.0
}

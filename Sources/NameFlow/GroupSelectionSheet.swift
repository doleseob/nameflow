import SwiftUI
import RenameCore

struct GroupSelectionRequest: Identifiable {
    let id = UUID()
    let referenceName: String
    let ids: Set<UUID>
    let ranges: [Range<Int>]
}
struct GroupSelectionSheet: View {
    @ObservedObject var model: WorkspaceModel
    let request: GroupSelectionRequest
    @Environment(\.dismiss) private var dismiss
    @State private var replacement = ""
    private var preview: Result<[RenameDraft], Error> { Result { try model.previewGroup(ranges: request.ranges, replacement: replacement, ids: request.ids) } }
    private var currentRows: [RenameDraft] { model.rows.filter { request.ids.contains($0.id) } }
    var body: some View {
        let result = preview
        let updatedRows = Dictionary(uniqueKeysWithValues: ((try? result.get()) ?? []).map { ($0.id, $0) })
        let issue: String? = { if case .failure(let error) = result { return error.localizedDescription }; return nil }()
        return VStack(alignment: .leading, spacing: 16) {
            Text(G("선택 위치 일괄 편집")).font(.title2.weight(.semibold))
            Text(String(format: G("선택한 %d개 파일에 같은 문자 위치를 적용합니다."), request.ids.count)).font(.callout)
            Text(G("기준 파일") + ": " + request.referenceName).font(.caption).foregroundStyle(.secondary)
            Text(G("문자 내용이 달라도 선택한 위치를 바꿉니다. 각 선택 영역에 같은 문자를 넣습니다. 빈칸은 삭제이며 공백 문자도 입력할 수 있습니다.")).font(.callout).fixedSize(horizontal: false, vertical: true)
            TextField(G("넣을 문자 · 비우면 삭제"), text: $replacement).textFieldStyle(.roundedBorder)
            if let issue { Label(issue, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.orange) }
            ScrollView {
                VStack(alignment: .leading, spacing: 9) {
                    ForEach(currentRows) { row in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(row.newName).foregroundStyle(.secondary)
                            if let updated = updatedRows[row.id] { Text("→ " + updated.newName) }
                        }.font(.system(.callout, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
                        Divider()
                    }
                }
            }.frame(minHeight: 130, maxHeight: 300)
            Text(G("길이가 짧거나 이름이 비게 되는 파일이 있으면 전체 작업을 적용하지 않습니다. 실제 파일은 저장할 때 바뀝니다.")).font(.caption).foregroundStyle(.secondary)
            HStack { Spacer(); Button(G("취소")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(G("미리보기에 적용")) { if model.applyGroup(ranges: request.ranges, replacement: replacement, ids: request.ids) { dismiss() } }.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent).disabled(issue != nil || model.busy)
            }
        }.padding(24).frame(width: 660)
    }
}
func G(_ key: String) -> String {
    let translations: [String: (String, String)] = [
        "선택 위치를 선택 파일에 적용…": ("Apply selected positions to selected files…", "選択位置を選択ファイルに適用…"),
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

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

func G(_ key: String) -> String { key }

import Foundation

/// Core errors follow the app's preferred localization, with English as fallback.
public enum CoreLocalization {
    public static var language: String {
        let requested = Bundle.main.preferredLocalizations.first ?? Locale.preferredLanguages.first ?? "en"
        return requested.hasPrefix("ko") ? "ko" : requested.hasPrefix("ja") ? "ja" : "en"
    }
    static func message(_ source: String, language: String = CoreLocalization.language) -> String {
        guard language != "ko" else { return source }
        // Match only the leading error template, leaving filenames and paths untouched.
        let templates: [(String, String, String)] = [
            ("파일 목록과 이름 개수가 일치하지 않습니다.", "File and filename counts do not match.", "ファイルと名前の数が一致しません。"),
            ("선택한 파일을 찾을 수 없습니다.", "The selected file cannot be found.", "選択したファイルが見つかりません。"),
            ("파일 순서가 올바르지 않습니다.", "The file order is invalid.", "ファイルの順序が無効です。"),
            ("파일을 읽을 수 없습니다:", "Cannot read file:", "ファイルを読み込めません:"),
            ("일반 파일만 지원합니다:", "Only regular files are supported:", "通常のファイルのみ対応しています:"),
            ("이름 변경 실패:", "Rename failed:", "名前の変更に失敗しました:"),
            ("시작 번호와 자릿수를 확인해 주세요.", "Check the starting number and digit count.", "開始番号と桁数を確認してください。"),
            ("기본 이름을 입력해 주세요.", "Enter a base name.", "基本名を入力してください。"),
            ("이름에 /, :, 빈 문자를 사용할 수 없습니다.", "Names cannot contain /, : or a null character.", "名前に /、:、ヌル文字は使用できません。"),
            ("찾을 문자열을 입력해 주세요.", "Enter the text to find.", "検索する文字列を入力してください。"),
            ("파일을 찾을 수 없습니다:", "File not found:", "ファイルが見つかりません:"),
            ("선택 범위가 겹치거나 올바르지 않습니다:", "Selection ranges overlap or are invalid:", "選択範囲が重複しているか無効です:"),
            ("교체 후 파일 이름이 비어 있습니다:", "The replacement leaves an empty filename:", "置換後のファイル名が空になります:"),
            ("같은 파일이 두 번 포함되어 있습니다:", "The same file was added twice:", "同じファイルが重複しています:"),
            ("파일은 원래 폴더 안에서만 이름을 변경할 수 있습니다.", "Files can only be renamed in their original folder.", "ファイル名は元のフォルダ内でのみ変更できます。"),
            ("사용할 수 없는 파일명입니다:", "Invalid filename:", "使用できないファイル名です:"),
            ("변경할 이름이 중복됩니다:", "Duplicate destination filename:", "変更後のファイル名が重複しています:"),
            ("이미 같은 이름의 파일이 있습니다:", "A file with this name already exists:", "同じ名前のファイルが既に存在します:"),
            ("미리보기 후 파일이 수정되거나 교체되었습니다:", "The file was modified or replaced after preview:", "プレビュー後にファイルが編集または置き換えられました:"),
            ("되돌릴 변경이 없습니다.", "There is no rename to undo.", "元に戻せる変更はありません。"),
            ("변경 후 수정되거나 교체된 파일이 있어 되돌릴 수 없습니다:", "Cannot undo because a file was modified or replaced:", "変更後に編集または置き換えられたファイルがあるため元に戻せません:"),
            ("변경을 원래대로 복구했습니다.", "The changes were rolled back.", "変更を元に戻しました。"),
            ("일부 파일은 수동 복구가 필요합니다:", "Some files need manual recovery:", "一部のファイルは手動での復元が必要です:")
        ]
        for (korean, english, japanese) in templates where source.hasPrefix(korean) {
            return (language == "ja" ? japanese : english) + source.dropFirst(korean.count)
        }
        return source
    }
}

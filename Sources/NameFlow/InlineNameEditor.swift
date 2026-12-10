import AppKit
import SwiftUI
import RenameCore

/// A native text editor keeps macOS selection, input methods and text shortcuts intact.
struct InlineNameEditor: NSViewRepresentable {
    @EnvironmentObject private var appearance: AppAppearance
    let stem: String
    let enabled: Bool
    let rowColor: NSColor
    let onActivate: () -> Void
    let onChange: (String) -> Void
    let onUndo: () -> Void
    let onFind: (String) -> Void
    var onGroupSelection: (([Range<Int>]) -> Void)? = nil
    var onPositionChange: (([Range<Int>]) -> Void)? = nil
    var positionRanges: [Range<Int>] = []
    var onDeactivate: (() -> Void)? = nil

    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeNSView(context: Context) -> NameEditorScrollView {
        let scroll = NameEditorScrollView()
        scroll.contentView = FilenameClipView()
        scroll.drawsBackground = false
        scroll.borderType = .noBorder
        scroll.hasVerticalScroller = false
        scroll.hasHorizontalScroller = false
        let editor = NameTextView(frame: NSRect(x: 0, y: 0, width: 600, height: 27))
        editor.isRichText = false
        editor.importsGraphics = false
        editor.allowsUndo = false
        editor.isAutomaticQuoteSubstitutionEnabled = false
        editor.isAutomaticDashSubstitutionEnabled = false
        editor.isAutomaticTextReplacementEnabled = false
        editor.isAutomaticSpellingCorrectionEnabled = false
        editor.isContinuousSpellCheckingEnabled = false
        editor.drawsBackground = false
        editor.font = AppTypography.nsFont(size: 13)
        editor.textColor = appearance.theme.text
        editor.textContainerInset = NSSize(width: 0, height: 4)
        editor.isVerticallyResizable = false
        editor.isHorizontallyResizable = true
        editor.autoresizingMask = [.height]
        editor.textContainer?.widthTracksTextView = false
        editor.textContainer?.containerSize = NSSize(width: 100_000, height: 27)
        editor.textContainer?.lineBreakMode = .byClipping
        editor.delegate = context.coordinator
        editor.string = stem
        editor.setAccessibilityLabel(L("바뀔 이름"))
        scroll.documentView = editor
        update(scroll, context: context)
        return scroll
    }
    func updateNSView(_ scroll: NameEditorScrollView, context: Context) { update(scroll, context: context) }
    private func update(_ scroll: NameEditorScrollView, context: Context) {
        context.coordinator.parent = self
        scroll.editingEnabled = enabled
        guard let editor = scroll.documentView as? NameTextView else { return }
        editor.onActivate = onActivate
        editor.onDeactivate = onDeactivate
        editor.onUndo = onUndo
        editor.onFind = onFind
        editor.onGroupSelection = onGroupSelection
        editor.onSelectionFinished = { [weak editor, weak coordinator = context.coordinator] in if let editor { coordinator?.publishSelection(editor) } }
        editor.onCommit = { [weak editor, weak coordinator = context.coordinator] in if let editor { coordinator?.commit(editor) } }
        editor.isEditable = false
        editor.isSelectable = enabled
        let font = AppTypography.nsFont(size: 13)
        if editor.font != font { editor.font = font }
        let color = rowColor
        if editor.textColor != color { editor.textColor = color }
        editor.insertionPointColor = .clear
        // Never interrupt a marked Hangul/Japanese composition or reset a live selection.
        editor.synchronizeText(stem)
        editor.showPositions(positionRanges, background: appearance.theme.text, foreground: appearance.theme.canvas, caret: appearance.theme.accent)
    }
    @MainActor final class Coordinator: NSObject, NSTextViewDelegate {
        private var lastPublishedRanges: [Range<Int>]?
        private var lastPublishedGeneration = -1
        func textViewDidChangeSelection(_ notification: Notification) {
            guard let editor = notification.object as? NameTextView else { return }
            publishSelection(editor)
        }
        func publishSelection(_ editor: NameTextView) {
            guard !editor.suppressesPositionNotifications, NameTextView.activeReference === editor,
                  editor.window?.firstResponder === editor,
                  let ranges = try? FilenameSelection.graphemeRanges(in: editor.string, utf16Ranges: editor.selectedRanges.map(\.rangeValue)) else { return }
            guard ranges != lastPublishedRanges || editor.referenceGeneration != lastPublishedGeneration else { return }
            lastPublishedRanges = ranges
            lastPublishedGeneration = editor.referenceGeneration
            parent.onPositionChange?(ranges)
        }
        var parent: InlineNameEditor
        init(_ parent: InlineNameEditor) { self.parent = parent }
        func textDidChange(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            commit(view)
        }
        func textDidEndEditing(_ notification: Notification) {
            guard let view = notification.object as? NSTextView else { return }
            commit(view)
        }
        func commit(_ view: NSTextView) {
            guard !view.hasMarkedText(), view.string != parent.stem else { return }
            parent.onChange(view.string)
        }
        func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.insertNewline(_:)) || commandSelector == #selector(NSResponder.insertTab(_:)) {
                textView.unmarkText(); commit(textView)
                textView.window?.makeFirstResponder(nil)
                return true
            }
            return false
        }
    }
}

final class FilenameClipView: NSClipView {
    override func constrainBoundsRect(_ proposedBounds: NSRect) -> NSRect {
        var bounds = super.constrainBoundsRect(proposedBounds)
        bounds.origin.y = 0
        return bounds
    }
}

final class NameEditorScrollView: NSScrollView {
    override func scrollWheel(with event: NSEvent) {
        if abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX) {
            nextResponder?.scrollWheel(with: event)
        } else {
            super.scrollWheel(with: event)
        }
    }

    var editingEnabled = true
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard editingEnabled, let hit = super.hitTest(point) else { return nil }
        if hit === self || hit === contentView { return documentView }
        return hit
    }

    override func layout() {
        super.layout()
        guard let editor = documentView as? NSTextView else { return }
        let width = contentView.bounds.width
        if editor.frame.width < width {
            editor.setFrameSize(NSSize(width: width, height: editor.frame.height))
        }
    }
}

final class NameTextView: NSTextView {
    private(set) static weak var activeReference: NameTextView?
    private(set) var suppressesPositionNotifications = false
    private var visiblePositionRanges: [NSRange] = []
    private(set) var referenceGeneration = 0
    private var renderedPositionText: String?
    private var selectionBackground: NSColor?
    private var selectionForeground: NSColor?
    private var removedLegacyHighlights = false
    private var positionCaretColor = NSColor.controlAccentColor
    static func clearReference() {
        activeReference?.clearNativeReference()
        activeReference?.onDeactivate?()
        activeReference = nil
    }
    private func clearNativeReference() {
        suppressesPositionNotifications = true
        setSelectedRange(NSRange(location: 0, length: 0))
        suppressesPositionNotifications = false
        needsDisplay = true
    }
    private func activateReference() {
        guard Self.activeReference !== self else { return }
        Self.activeReference?.clearNativeReference()
        Self.activeReference?.onDeactivate?()
        clearNativeReference()
        Self.activeReference = self
        referenceGeneration += 1
        onActivate?()
    }
    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { activateReference() }
        return accepted
    }
    func synchronizeText(_ text: String) {
        guard !hasMarkedText(), string != text else { return }
        let previous = selectedRanges
        suppressesPositionNotifications = true
        string = text
        let length = (text as NSString).length
        selectedRanges = previous.map {
            let range = $0.rangeValue
            let location = min(range.location, length)
            return NSValue(range: NSRange(location: location, length: min(range.length, length - location)))
        }
        suppressesPositionNotifications = false
    }
    func showPositions(_ ranges: [Range<Int>], background: NSColor, foreground: NSColor, caret: NSColor) {
        let count = string.count
        var native: [NSRange] = []
        for range in ranges {
            guard range.lowerBound >= 0, range.upperBound <= count else { continue }
            let start = string.index(string.startIndex, offsetBy: range.lowerBound)
            let end = string.index(string.startIndex, offsetBy: range.upperBound)
            native.append(NSRange(start..<end, in: string))
        }
        if selectionBackground != background || selectionForeground != foreground {
            // Let NSTextView render the glyphs and their opaque inverse background
            // together. Temporary foreground/background attributes compete with
            // native selectedTextAttributes and can turn the selection into a block.
            selectedTextAttributes = [.backgroundColor: background, .foregroundColor: foreground]
            selectionBackground = background
            selectionForeground = foreground
        }
        if !removedLegacyHighlights, let layoutManager {
            let all = NSRange(location: 0, length: (string as NSString).length)
            if all.length > 0 {
                layoutManager.removeTemporaryAttribute(.backgroundColor, forCharacterRange: all)
                layoutManager.removeTemporaryAttribute(.foregroundColor, forCharacterRange: all)
            }
            removedLegacyHighlights = true
        }
        let changed = visiblePositionRanges != native || renderedPositionText != string || positionCaretColor != caret
        guard changed else { return }
        visiblePositionRanges = native
        renderedPositionText = string
        positionCaretColor = caret
        needsDisplay = true
    }
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        guard let window, visiblePositionRanges.count == 1, let caret = visiblePositionRanges.first, caret.length == 0 else { return }
        let screenRect = firstRect(forCharacterRange: caret, actualRange: nil)
        guard screenRect.height > 0, screenRect.minX.isFinite, screenRect.minY.isFinite else { return }
        let local = convert(window.convertFromScreen(screenRect), from: nil)
        let marker = NSRect(x: local.minX, y: local.minY, width: 2, height: local.height)
        positionCaretColor.withAlphaComponent(0.72).setFill()
        NSBezierPath(roundedRect: marker, xRadius: 1, yRadius: 1).fill()
    }
    var onActivate: (() -> Void)?
    var onDeactivate: (() -> Void)?
    var onUndo: (() -> Void)?
    var onFind: ((String) -> Void)?
    var onCommit: (() -> Void)?
    var onGroupSelection: (([Range<Int>]) -> Void)?
    var onSelectionFinished: (() -> Void)?
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if window?.firstResponder === self, event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command, event.charactersIgnoringModifiers == "z" {
            unmarkText(); onCommit?(); onUndo?(); return true
        }
        return super.performKeyEquivalent(with: event)
    }
    override func keyDown(with event: NSEvent) {
        if event.modifierFlags.contains(.command), !event.modifierFlags.contains(.shift), event.charactersIgnoringModifiers == "z" {
            unmarkText(); onCommit?(); onUndo?(); return
        }
        super.keyDown(with: event)
    }
    // NSTextView can expose several selected ranges. Replace all of them explicitly
    // for ordinary typing/deletion; marked IME composition stays on the native path.
    override func insertText(_ insertString: Any, replacementRange: NSRange) {
        let text = (insertString as? NSAttributedString)?.string ?? (insertString as? String)
        if replacementRange.location == NSNotFound, !hasMarkedText(), let text, replaceMultipleSelections(with: text) { return }
        super.insertText(insertString, replacementRange: replacementRange)
    }
    override func deleteBackward(_ sender: Any?) {
        if !hasMarkedText(), replaceMultipleSelections(with: "") { return }
        super.deleteBackward(sender)
    }
    override func deleteForward(_ sender: Any?) {
        if !hasMarkedText(), replaceMultipleSelections(with: "") { return }
        super.deleteForward(sender)
    }
    private func replaceMultipleSelections(with replacement: String) -> Bool {
        let ranges = selectedRanges.map(\.rangeValue).filter { $0.length > 0 }.sorted { $0.location < $1.location }
        guard isEditable, ranges.count > 1,
              (try? FilenameSelection.graphemeRanges(in: string, utf16Ranges: ranges)) != nil else { return false }
        guard shouldChangeText(inRanges: ranges.map { NSValue(range: $0) }, replacementStrings: Array(repeating: replacement, count: ranges.count)) else { return true }
        let result = NSMutableString(string: string)
        for range in ranges.reversed() { result.replaceCharacters(in: range, with: replacement) }
        let first = ranges[0].location
        string = result as String
        setSelectedRange(NSRange(location: first + (replacement as NSString).length, length: 0))
        didChangeText()
        return true
    }
    override func resignFirstResponder() -> Bool {
        unmarkText(); onCommit?()
        return super.resignFirstResponder()
    }
    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event) ?? NSMenu()
        menu.addItem(.separator())
        let item = NSMenuItem(title: L("선택 문자를 목록 전체에서 찾기"), action: #selector(useSelectedAsFind(_:)), keyEquivalent: "")
        item.target = self
        menu.addItem(item)
        let group = NSMenuItem(title: G("선택 위치를 선택 파일에 적용…"), action: #selector(useSelectedPositions(_:)), keyEquivalent: "")
        group.target = self
        menu.addItem(group)
        return menu
    }
    @objc private func useSelectedAsFind(_ sender: Any?) {
        guard selectedRanges.count == 1, let range = selectedRanges.first?.rangeValue, range.length > 0, NSMaxRange(range) <= (string as NSString).length else { return }
        unmarkText(); onCommit?()
        onFind?((string as NSString).substring(with: range))
    }
    @objc private func useSelectedPositions(_ sender: Any?) {
        guard !hasMarkedText(), let ranges = try? FilenameSelection.graphemeRanges(in: string, utf16Ranges: selectedRanges.map(\.rangeValue)) else { return }
        onCommit?(); onGroupSelection?(ranges)
    }
    override func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        if menuItem.action == #selector(useSelectedPositions(_:)) { return onGroupSelection != nil && !hasMarkedText() && (try? FilenameSelection.graphemeRanges(in: string, utf16Ranges: selectedRanges.map(\.rangeValue))) != nil }
        if menuItem.action == #selector(useSelectedAsFind(_:)) { return selectedRanges.count == 1 && (selectedRanges.first?.rangeValue.length ?? 0) > 0 }
        return super.validateMenuItem(menuItem)
    }
    override func mouseDown(with event: NSEvent) {
        guard isSelectable else { return }
        window?.makeFirstResponder(self)
        activateReference()
        defer { onSelectionFinished?() }
        guard event.modifierFlags.contains(.command), isSelectable else { super.mouseDown(with: event); return }
        let previous = selectedRanges.map(\.rangeValue).filter { $0.length > 0 }
        guard let normal = NSEvent.mouseEvent(with: event.type, location: event.locationInWindow, modifierFlags: event.modifierFlags.subtracting(.command), timestamp: event.timestamp, windowNumber: event.windowNumber, context: nil, eventNumber: event.eventNumber, clickCount: event.clickCount, pressure: event.pressure) else { return }
        super.mouseDown(with: normal)
        var added = selectedRanges.map(\.rangeValue).filter { $0.length > 0 }
        if added.isEmpty, !string.isEmpty {
            let offset = min(selectedRange().location, (string as NSString).length - 1)
            added = [(string as NSString).rangeOfComposedCharacterSequence(at: offset)]
        }
        let next = previous + added
        var merged: [NSRange] = []
        for range in next.sorted(by: { $0.location < $1.location }) {
            if let last = merged.last, NSMaxRange(last) >= range.location { merged[merged.count - 1] = NSUnionRange(last, range) }
            else { merged.append(range) }
        }
        if !merged.isEmpty { selectedRanges = merged.map { NSValue(range: $0) } }
    }
}

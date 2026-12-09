import AppKit
import SwiftUI

/// Selects complete user-perceived characters; the extension is rendered outside this view.
struct GraphemeSelector: NSViewRepresentable {
    let text: String
    @Binding var ranges: [Range<Int>]

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasHorizontalScroller = true
        scroll.hasVerticalScroller = false
        scroll.drawsBackground = false
        let view = CharacterSelectionView()
        scroll.documentView = view
        update(view)
        return scroll
    }
    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? CharacterSelectionView else { return }
        update(view)
        view.frame.size.height = max(44, scroll.contentSize.height)
    }
    private func update(_ view: CharacterSelectionView) {
        view.setContent(text, ranges: ranges)
        view.onSelection = { ranges = $0 }
    }
}

private final class CharacterSelectionView: NSView {
    private var characters: [String] = []
    private var rects: [NSRect] = []
    private var ranges: [Range<Int>] = []
    private var anchor = 0
    private var cursor = 0
    private var dragBase = IndexSet()
    private var dragging = false
    var onSelection: (([Range<Int>]) -> Void)?
    override var acceptsFirstResponder: Bool { true }
    override var isFlipped: Bool { true }
    private let font = NSFont.monospacedSystemFont(ofSize: 16, weight: .medium)

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setAccessibilityElement(true)
        setAccessibilityRole(.textArea)
        setAccessibilityLabel(L("파일 이름에서 바꿀 부분 선택"))
        setAccessibilityHelp(L("드래그로 선택, Shift로 확장, Command로 여러 구간을 선택하세요. 방향키와 Shift도 사용할 수 있습니다."))
    }
    required init?(coder: NSCoder) { fatalError() }
    func setContent(_ text: String, ranges nextRanges: [Range<Int>]) {
        let next = text.map(String.init)
        if characters != next {
            characters = next
            anchor = 0; cursor = 0; dragBase = IndexSet()
            var x: CGFloat = 8
            rects = characters.map { char in
                let width = max(13, (char as NSString).size(withAttributes: [.font: font]).width) + 5
                defer { x += width }
                return NSRect(x: x, y: 7, width: width, height: 30)
            }
            frame.size = NSSize(width: max(100, x + 8), height: 48)
        }
        ranges = nextRanges.filter { $0.lowerBound >= 0 && $0.upperBound <= characters.count && !$0.isEmpty }
        setAccessibilityValue(characters.joined())
        setAccessibilitySelectedText(selectedText)
        needsDisplay = true
    }
    private var selectedText: String { ranges.map { characters[$0].joined() }.joined(separator: " · ") }
    override func draw(_ dirtyRect: NSRect) {
        for (index, rect) in rects.enumerated() {
            let highlighted = ranges.contains { $0.contains(index) }
            if highlighted {
                NSColor.controlAccentColor.withAlphaComponent(window?.firstResponder === self ? 0.28 : 0.16).setFill()
                NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0), xRadius: 4, yRadius: 4).fill()
            }
            let char = characters[index]
            let size = (char as NSString).size(withAttributes: [.font: font])
            (char as NSString).draw(at: NSPoint(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2), withAttributes: [.font: font, .foregroundColor: NSColor.labelColor])
        }
        if window?.firstResponder === self {
            NSColor.keyboardFocusIndicatorColor.setStroke()
            let border = NSBezierPath(roundedRect: bounds.insetBy(dx: 1, dy: 1), xRadius: 5, yRadius: 5)
            border.lineWidth = 1; border.stroke()
        }
    }
    private func index(at point: NSPoint) -> Int {
        guard !rects.isEmpty else { return 0 }
        return rects.firstIndex { point.x < $0.maxX } ?? (rects.count - 1)
    }
    private func currentIndices() -> IndexSet {
        var result = IndexSet()
        for range in ranges { result.insert(integersIn: range) }
        return result
    }
    private func publish(_ indices: IndexSet) {
        ranges = indices.rangeView.map { $0 }
        setAccessibilitySelectedText(selectedText)
        needsDisplay = true
        onSelection?(ranges)
    }
    override func mouseDown(with event: NSEvent) {
        guard !characters.isEmpty else { return }
        window?.makeFirstResponder(self)
        let hit = index(at: convert(event.locationInWindow, from: nil))
        if event.modifierFlags.contains(.shift) {
            if event.modifierFlags.contains(.command) { dragBase = currentIndices() }
        } else {
            anchor = hit
            dragBase = event.modifierFlags.contains(.command) ? currentIndices() : IndexSet()
        }
        cursor = hit; dragging = true
        extend(to: hit)
    }
    override func mouseDragged(with event: NSEvent) {
        guard dragging else { return }
        let point = convert(event.locationInWindow, from: nil)
        extend(to: index(at: point))
        scrollToVisible(NSRect(x: point.x, y: 0, width: 12, height: 44))
    }
    override func mouseUp(with event: NSEvent) { dragging = false }
    private func extend(to index: Int) {
        cursor = index
        var indices = dragBase
        indices.insert(integersIn: min(anchor, index)..<(max(anchor, index) + 1))
        publish(indices)
    }
    override func keyDown(with event: NSEvent) {
        guard !characters.isEmpty else { return }
        if event.modifierFlags.contains(.command), event.charactersIgnoringModifiers == "a" {
            anchor = 0; cursor = characters.count - 1
            publish(IndexSet(integersIn: 0..<characters.count)); return
        }
        if event.keyCode == 53 { publish(IndexSet()); return }
        if event.keyCode == 123 || event.keyCode == 124 {
            cursor = min(characters.count - 1, max(0, cursor + (event.keyCode == 123 ? -1 : 1)))
            if !event.modifierFlags.contains(.shift) {
                anchor = cursor
                dragBase = event.modifierFlags.contains(.command) ? currentIndices() : IndexSet()
            } else if event.modifierFlags.contains(.command) { dragBase = currentIndices() }
            extend(to: cursor)
            scrollToVisible(rects[cursor]); return
        }
        super.keyDown(with: event)
    }
    override func becomeFirstResponder() -> Bool { needsDisplay = true; return true }
    override func resignFirstResponder() -> Bool { needsDisplay = true; return true }
}

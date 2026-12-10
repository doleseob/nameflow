import AppKit
import SwiftUI

/// Own the mouse stream natively so the surrounding SwiftUI scroll view cannot
/// turn a filename selection drag into scrolling before the selection begins.
struct NativeRowSelection: NSViewRepresentable {
    let rowIndex: Int
    let rowCount: Int
    let rowStride: CGFloat
    var blankArea: Bool = false
    let enabled: Bool
    let selected: Bool
    let name: String
    let onBegin: (NSEvent.ModifierFlags) -> Void
    let onDrag: (Int, NSEvent.ModifierFlags) -> Void
    let onAccessibleSelect: () -> Void

    func makeNSView(context: Context) -> RowSelectionTrackingView { RowSelectionTrackingView() }
    func updateNSView(_ view: RowSelectionTrackingView, context: Context) {
        view.rowIndex = rowIndex; view.rowCount = rowCount; view.rowStride = rowStride; view.blankArea = blankArea
        view.setAccessibilityElement(!blankArea)
        view.selectionEnabled = enabled; view.onBegin = onBegin; view.onDrag = onDrag
        view.onAccessibleSelect = onAccessibleSelect
        view.setAccessibilityLabel(name)
        view.setAccessibilitySelected(selected)
    }
}

final class RowSelectionTrackingView: NSView {
    var rowIndex = 0
    var rowCount = 0
    var rowStride: CGFloat = 32
    var blankArea = false
    var selectionEnabled = true
    var onBegin: ((NSEvent.ModifierFlags) -> Void)?
    var onDrag: ((Int, NSEvent.ModifierFlags) -> Void)?
    var onAccessibleSelect: (() -> Void)?
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { selectionEnabled ? super.hitTest(point) : nil }
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func accessibilityPerformPress() -> Bool {
        guard selectionEnabled else { return false }
        onAccessibleSelect?(); return true
    }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .arrow) }
    override func mouseDown(with event: NSEvent) {
        guard selectionEnabled, rowCount > 0 else { return }
        window?.makeFirstResponder(self)
        let flags = event.modifierFlags
        let initial = convert(event.locationInWindow, from: nil)
        let document = enclosingScrollView?.documentView
        let documentRowOrigin = document.map { convert(.zero, to: $0).y }
        let direction: CGFloat = document?.isFlipped == false ? -1 : 1
        onBegin?(flags)
        var dragged = false
        var periodic = false
        var lastPointerEvent = event
        var previousIndex = rowIndex
        defer { if periodic { NSEvent.stopPeriodicEvents() } }
        while let next = NSApp.nextEvent(matching: [.leftMouseDragged, .leftMouseUp, .periodic], until: .distantFuture, inMode: .eventTracking, dequeue: true) {
            if next.type == .leftMouseUp { break }
            if next.type == .leftMouseDragged { lastPointerEvent = next }
            let point = convert(lastPointerEvent.locationInWindow, from: nil)
            if !dragged {
                guard hypot(point.x - initial.x, point.y - initial.y) >= 3 else { continue }
                dragged = true
                NSEvent.startPeriodicEvents(afterDelay: 0.15, withPeriod: 0.05)
                periodic = true
            }
            // AppKit autoscrolls the enclosing clip view while the pointer is near
            // an edge; convert again afterwards because this row may have moved.
            if let document { _ = document.autoscroll(with: lastPointerEvent) }
            else { _ = autoscroll(with: lastPointerEvent) }
            let relativeY: CGFloat
            if let document, let origin = documentRowOrigin {
                relativeY = (document.convert(lastPointerEvent.locationInWindow, from: nil).y - origin) * direction
            } else { relativeY = convert(lastPointerEvent.locationInWindow, from: nil).y }
            if blankArea && relativeY >= 0 { continue }
            let index = min(rowCount - 1, max(0, rowIndex + Int(floor(relativeY / max(1, rowStride)))))
            if index != previousIndex || next.type == .leftMouseDragged {
                onDrag?(index, flags)
                previousIndex = index
            }
        }
    }
}

import AppKit
import SwiftUI

struct GrowingTextInput: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let label: String
    let color: NSColor
    let placeholderColor: NSColor
    let onFocusChange: (Bool) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> GrowingTextScrollView {
        let scroll = GrowingTextScrollView()
        scroll.editor.delegate = context.coordinator
        scroll.editor.focusChanged = { focused in context.coordinator.parent.onFocusChange(focused) }
        return scroll
    }

    func updateNSView(_ scroll: GrowingTextScrollView, context: Context) {
        context.coordinator.parent = self
        let editor = scroll.editor
        editor.synchronizeText(text)
        editor.placeholder = placeholder
        editor.textColor = color
        editor.insertionPointColor = color
        editor.placeholderColor = placeholderColor
        editor.typingAttributes[.foregroundColor] = color
        editor.setAccessibilityLabel(label)
        editor.needsDisplay = true
        scroll.needsLayout = true
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: GrowingTextScrollView, context: Context) -> CGSize? {
        guard let width = proposal.width, width > 0 else { return nil }
        return CGSize(width: width, height: min(90, GrowingTextMetrics.height(text.isEmpty ? placeholder : text, width: width)))
    }

    static func dismantleNSView(_ nsView: GrowingTextScrollView, coordinator: Coordinator) {
        nsView.editor.stopObservingFocus()
        nsView.editor.focusChanged = nil
        nsView.editor.delegate = nil
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: GrowingTextInput
        init(_ parent: GrowingTextInput) { self.parent = parent }

        func textDidChange(_ notification: Notification) {
            guard let editor = notification.object as? NSTextView else { return }
            parent.text = editor.string
            editor.enclosingScrollView?.needsLayout = true
        }

        func textView(_ textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.insertTab(_:)) {
                textView.window?.selectNextKeyView(textView)
                return true
            }
            if commandSelector == #selector(NSResponder.insertBacktab(_:)) {
                textView.window?.selectPreviousKeyView(textView)
                return true
            }
            if commandSelector == #selector(NSResponder.cancelOperation(_:)) {
                textView.window?.makeFirstResponder(nil)
                return true
            }
            return false
        }
    }
}

enum GrowingTextMetrics {
    static var attributes: [NSAttributedString.Key: Any] {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .right
        paragraph.minimumLineHeight = 18
        paragraph.maximumLineHeight = 18
        paragraph.lineBreakMode = .byWordWrapping
        return [.font: NSFont.systemFont(ofSize: 13, weight: .medium), .paragraphStyle: paragraph]
    }

    static func height(_ text: String, width: CGFloat) -> CGFloat {
        // Include the empty final line when a newline ends the string.
        let measured = (text + "\u{200B}") as NSString
        let bounds = measured.boundingRect(with: CGSize(width: max(1, width), height: .greatestFiniteMagnitude),
                                          options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attributes)
        return max(18, ceil(bounds.height / 18) * 18)
    }
}

final class GrowingTextScrollView: NSScrollView {
    let editor = GrowingTextView()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        focusRingType = .none
        editor.focusRingType = .none
        drawsBackground = false
        borderType = .noBorder
        hasVerticalScroller = true
        autohidesScrollers = true
        scrollerStyle = .overlay
        verticalScrollElasticity = .none
        horizontalScrollElasticity = .none
        editor.drawsBackground = false
        editor.isRichText = false
        editor.importsGraphics = false
        editor.allowsUndo = true
        editor.textContainerInset = .zero
        editor.textContainer?.lineFragmentPadding = 0
        editor.textContainer?.widthTracksTextView = true
        editor.isHorizontallyResizable = false
        editor.isVerticallyResizable = true
        editor.minSize = .zero
        editor.maxSize = CGSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        editor.font = NSFont.systemFont(ofSize: 13, weight: .medium)
        editor.defaultParagraphStyle = GrowingTextMetrics.attributes[.paragraphStyle] as? NSParagraphStyle
        editor.typingAttributes = GrowingTextMetrics.attributes
        documentView = editor
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        let width = contentSize.width
        let height = GrowingTextMetrics.height(editor.string, width: width)
        editor.setFrameSize(CGSize(width: width, height: max(contentSize.height, height)))
        editor.textContainer?.containerSize = CGSize(width: width, height: .greatestFiniteMagnitude)
        scroll(to: contentView.bounds.minY)
    }

    override func scrollWheel(with event: NSEvent) {
        // Keep wheel and momentum events inside the input, including at its edges.
        let delta = event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 1 : 20)
        scroll(to: contentView.bounds.minY - delta)
    }

    private func scroll(to y: CGFloat) {
        let limit = max(0, editor.frame.height - contentView.bounds.height)
        contentView.scroll(to: CGPoint(x: 0, y: min(limit, max(0, y))))
        reflectScrolledClipView(contentView)
    }
}

final class GrowingTextView: NSTextView {
    private let textUndoManager = UndoManager()
    override var undoManager: UndoManager? { textUndoManager }

    func synchronizeText(_ text: String) {
        guard string != text else { return }
        // A model replacement is not a local typing edit. Old undo ranges refer
        // to the previous text and must never be replayed against this value.
        breakUndoCoalescing()
        textUndoManager.removeAllActions()
        string = text
    }

    var placeholder = ""
    var placeholderColor = NSColor.placeholderTextColor
    var focusChanged: ((Bool) -> Void)?
    private var clickAwayMonitor: Any?
    private var windowBlurObserver: NSObjectProtocol?

    deinit { stopObservingFocus() }

    override func becomeFirstResponder() -> Bool {
        let result = super.becomeFirstResponder()
        if result {
            observeFocus()
            focusChanged?(true)
        }
        return result
    }

    override func resignFirstResponder() -> Bool {
        let result = super.resignFirstResponder()
        if result {
            stopObservingFocus()
            focusChanged?(false)
        }
        return result
    }

    private func observeFocus() {
        stopObservingFocus()
        clickAwayMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] event in
            self?.handleClickAway(event)
            return event
        }
        if let window {
            windowBlurObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification,
                                                                        object: window, queue: .main) { [weak self] _ in
                self?.blur()
            }
        }
    }

    func stopObservingFocus() {
        if let clickAwayMonitor { NSEvent.removeMonitor(clickAwayMonitor) }
        if let windowBlurObserver { NotificationCenter.default.removeObserver(windowBlurObserver) }
        clickAwayMonitor = nil
        windowBlurObserver = nil
    }

    func handleClickAway(_ event: NSEvent) {
        guard let window, window.firstResponder === self else { return }
        // Include the input's scrollbar, but not the surrounding row or label.
        // Return the original event so the clicked control still receives it.
        let input = enclosingScrollView ?? self
        if event.window === window,
           input.bounds.contains(input.convert(event.locationInWindow, from: nil)) { return }
        blur()
    }

    private func blur() {
        guard let window, window.firstResponder === self else { return }
        window.makeFirstResponder(nil)
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        if string.isEmpty {
            var attributes = GrowingTextMetrics.attributes
            attributes[.foregroundColor] = placeholderColor
            (placeholder as NSString).draw(in: bounds, withAttributes: attributes)
        }
    }
}

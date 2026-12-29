import AppKit
import SwiftUI

/// Keep horizontal trackpad and mouse wheel gestures inside the version strip.
struct ContainedVersionScrollView<Content: View>: NSViewRepresentable {
    let documentWidth: CGFloat
    let selectedID: String
    let selectedRect: CGRect
    let content: Content

    init(documentWidth: CGFloat, selectedID: String, selectedRect: CGRect,
         @ViewBuilder content: () -> Content) {
        self.documentWidth = documentWidth
        self.selectedID = selectedID
        self.selectedRect = selectedRect
        self.content = content()
    }

    func makeNSView(context: Context) -> VersionStripScrollView {
        let scroll = VersionStripScrollView()
        let host = NSHostingView(rootView: content)
        host.sizingOptions = []
        scroll.documentView = host
        return scroll
    }

    func updateNSView(_ scroll: VersionStripScrollView, context: Context) {
        (scroll.documentView as? NSHostingView<Content>)?.rootView = content
        scroll.update(documentWidth: documentWidth, selectedID: selectedID, selectedRect: selectedRect)
    }
}

final class VersionStripScrollView: NSScrollView {
    private var stripWidth: CGFloat = 0
    private var selectedID: String?
    private var selectedRect: CGRect?
    private var viewportWidth: CGFloat = 0
    private var pendingReveal: CGRect?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        drawsBackground = false
        borderType = .noBorder
        hasVerticalScroller = false
        hasHorizontalScroller = false
        verticalScrollElasticity = .none
        horizontalScrollElasticity = .none
        contentView.postsBoundsChangedNotifications = true
        setAccessibilityLabel("Versions")
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func update(documentWidth: CGFloat, selectedID: String, selectedRect: CGRect) {
        stripWidth = max(0, documentWidth)
        if self.selectedID != selectedID || self.selectedRect != selectedRect {
            self.selectedRect = selectedRect
            self.selectedID = selectedID
            pendingReveal = selectedRect
        }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        guard let documentView else { return }
        documentView.setFrameSize(NSSize(width: max(stripWidth, contentSize.width), height: contentSize.height))
        if viewportWidth != contentSize.width {
            viewportWidth = contentSize.width
            pendingReveal = selectedRect
        }
        var x = contentView.bounds.minX
        if let rect = pendingReveal, viewportWidth > 0 {
            if rect.maxX > x + viewportWidth { x = rect.maxX - viewportWidth }
            if rect.minX < x { x = rect.minX }
            pendingReveal = nil
        }
        scroll(to: x)
    }

    override func scrollWheel(with event: NSEvent) {
        let dx = event.scrollingDeltaX, dy = event.scrollingDeltaY
        let delta = abs(dx) > abs(dy) ? dx : dy
        scroll(to: contentView.bounds.minX - delta * (event.hasPreciseScrollingDeltas ? 1 : 20))
    }

    private func scroll(to proposedX: CGFloat) {
        guard proposedX.isFinite else { return }
        let limit = max(0, stripWidth - contentView.bounds.width)
        contentView.scroll(to: NSPoint(x: min(limit, max(0, proposedX)), y: 0))
        reflectScrolledClipView(contentView)
    }
}

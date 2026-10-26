import AppKit
import SwiftUI

/// An independent scroll region for the thumbnail grid. SwiftUI's nested
/// vertical ScrollViews can hand wheel events to the enclosing inspector.
struct ContainedVersionScrollView<Content: View>: NSViewRepresentable {
    let documentHeight: CGFloat
    let selectedID: String
    let selectedRect: CGRect
    let content: Content

    init(documentHeight: CGFloat, selectedID: String, selectedRect: CGRect,
         @ViewBuilder content: () -> Content) {
        self.documentHeight = documentHeight
        self.selectedID = selectedID
        self.selectedRect = selectedRect
        self.content = content()
    }

    func makeNSView(context: Context) -> VersionGridScrollView {
        let scroll = VersionGridScrollView()
        let host = NSHostingView(rootView: content)
        host.sizingOptions = []
        scroll.documentView = host
        return scroll
    }

    func updateNSView(_ scroll: VersionGridScrollView, context: Context) {
        (scroll.documentView as? NSHostingView<Content>)?.rootView = content
        scroll.update(documentHeight: documentHeight, selectedID: selectedID, selectedRect: selectedRect)
    }
}

final class VersionGridScrollView: NSScrollView {
    private var gridHeight: CGFloat = 0
    private var selectedID: String?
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

    func update(documentHeight: CGFloat, selectedID: String, selectedRect: CGRect) {
        gridHeight = max(0, documentHeight)
        if self.selectedID != selectedID {
            self.selectedID = selectedID
            pendingReveal = selectedRect
        }
        needsLayout = true
    }

    override func layout() {
        super.layout()
        guard let documentView else { return }
        documentView.setFrameSize(NSSize(width: contentSize.width, height: max(gridHeight, contentSize.height)))
        var origin = contentView.bounds.origin
        if let rect = pendingReveal, contentSize.height > 0 {
            if rect.maxY > origin.y + contentSize.height { origin.y = rect.maxY - contentSize.height }
            if rect.minY < origin.y { origin.y = rect.minY }
            pendingReveal = nil
        }
        scroll(to: origin.y)
    }

    override func scrollWheel(with event: NSEvent) {
        // Consume the whole gesture, including momentum and edge events. Calling
        // super here lets AppKit chain an exhausted scroll to the outer panel.
        let delta = event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 1 : 20)
        let direction: CGFloat = documentView?.isFlipped == false ? 1 : -1
        scroll(to: contentView.bounds.minY + direction * delta)
    }

    private func scroll(to proposedY: CGFloat) {
        guard proposedY.isFinite else { return }
        let limit = max(0, (documentView?.frame.height ?? 0) - contentView.bounds.height)
        contentView.scroll(to: NSPoint(x: 0, y: min(limit, max(0, proposedY))))
        reflectScrolledClipView(contentView)
    }
}

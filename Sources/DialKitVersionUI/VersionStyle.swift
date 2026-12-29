import SwiftUI

/// Shared timing and layout for the inspector thumbnails and app overview.
package enum VersionStyle {
    package static let duration = 0.4681
    package static let animation = Animation(VersionSpring())
    package static func columns(width: CGFloat, count: Int) -> Int {
        max(1, min(width >= 1100 ? 3 : width >= 680 ? 2 : 1, max(count, 2)))
    }
    package static func gutter(width: CGFloat) -> CGFloat { min(96, max(32, width * 0.06)) }
    package static func topInset(width: CGFloat) -> CGFloat { min(128, max(72, width * 0.08)) }
    package static func zoom(frame: CGRect, viewport: CGSize) -> (scale: CGFloat, offset: CGSize) {
        guard frame.width > 0 else { return (1, .zero) }
        let scale = viewport.width / frame.width
        return (scale, CGSize(width: -frame.minX * scale, height: -frame.minY * scale))
    }
    package static func progress(at time: Double) -> Double {
        let stops: [(Double, Double)] = [
            (0, 0), (0.00915, 0.0043), (0.0183, 0.0162), (0.0456, 0.0853),
            (0.1552, 0.5106), (0.2099, 0.6846), (0.2373, 0.7529), (0.2738, 0.8258),
            (0.3012, 0.8684), (0.3377, 0.9118), (0.3742, 0.9428), (0.41985, 0.9686),
            (0.4655, 0.9842), (0.52025, 0.9944), (0.575, 0.9992), (0.648, 1.0013),
            (0.9948, 1.0002), (1, 1)
        ]
        let t = min(1, max(0, time / duration))
        for i in 1..<stops.count where t <= stops[i].0 {
            let a = stops[i - 1], b = stops[i]
            return a.1 + (b.1 - a.1) * (t - a.0) / (b.0 - a.0)
        }
        return 1
    }
}

private struct VersionSpring: CustomAnimation {
    func animate<V: VectorArithmetic>(value: V, time: TimeInterval, context: inout AnimationContext<V>) -> V? {
        guard time < VersionStyle.duration else { return nil }
        return value.scaled(by: VersionStyle.progress(at: time))
    }
}

package struct VersionNameField: View {
    let name: String
    let selected: Bool
    let large: Bool
    let rename: (String) -> Void
    var onEditing: (Bool) -> Void
    let renameRequest: Int
    @State private var editing = false
    @State private var draft = ""
    @FocusState private var focused: Bool

    package init(name: String, selected: Bool = false, large: Bool = false, renameRequest: Int = 0, onEditing: @escaping (Bool) -> Void = { _ in }, rename: @escaping (String) -> Void) {
        self.renameRequest = renameRequest
        self.name = name; self.selected = selected; self.large = large; self.rename = rename; self.onEditing = onEditing
    }

    package var body: some View {
        Group {
            if editing {
                TextField("Version name", text: $draft)
                    .textFieldStyle(.plain)
                    .padding(.horizontal, 3)
                    .background(large ? AnyShapeStyle(.primary.opacity(0.08)) : AnyShapeStyle(.background), in: RoundedRectangle(cornerRadius: large ? 6 : 3))
                    .overlay(RoundedRectangle(cornerRadius: large ? 6 : 3).strokeBorder(.primary.opacity(0.7)))
                    .focused($focused)
                    .onSubmit { finish(true) }
                    .onKeyPress(.escape) { finish(false); return .handled }
                    .onChange(of: focused) { _, value in if !value && editing { finish(true) } }
                    .task { await Task.yield(); focused = true }
            } else {
                Text(name)
                    .lineLimit(1)
                    .foregroundStyle(large ? (selected ? Color.primary : Color.primary.opacity(0.45)) : Color.white)
                    .shadow(color: .black.opacity(large ? 0 : 0.6), radius: 1, y: 1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture(count: 2, perform: begin)
                    .accessibilityAction(named: "Rename", begin)
                    .contextMenu { Button("Rename", action: begin) }
                    .help("Double-click to rename")
            }
        }
        .allowsHitTesting(large || editing)
        .font(.system(size: large ? 14 : 10, weight: large ? .medium : .semibold))
        .monospacedDigit()
        .frame(height: large ? 22 : editing ? 28 : 12)
        .onChange(of: renameRequest) { _, _ in if !editing { begin() } }
    }

    private func begin() { draft = name; editing = true; onEditing(true) }
    private func finish(_ save: Bool) {
        editing = false; focused = false; onEditing(false)
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        if save && !text.isEmpty && text != name { rename(text) }
    }
}

package struct VersionImage: View {
    let data: Data?
    #if canImport(AppKit)
    @State private var image: NSImage?
    #else
    @State private var image: UIImage?
    #endif

    let alignment: Alignment
    package init(data: Data?, alignment: Alignment = .top) { self.data = data; self.alignment = alignment }
    package var body: some View {
        GeometryReader { geo in
            Group {
                if let image {
                    #if canImport(AppKit)
                    Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
                    #else
                    Image(uiImage: image).resizable().aspectRatio(contentMode: .fill)
                    #endif
                } else {
                    Color.primary.opacity(0.04)
                        .overlay { Image(systemName: "photo").foregroundStyle(.tertiary) }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: alignment)
            .clipped()
        }
        .task(id: data) {
            #if canImport(AppKit)
            image = VersionPreviewDecoder.image(data).map { NSImage(cgImage: $0, size: .zero) }
            #else
            image = VersionPreviewDecoder.image(data).map { UIImage(cgImage: $0) }
            #endif
        }
    }
}

import SwiftUI

package struct VersionOverviewItem: Identifiable, Equatable {
    package let id: String
    package let name: String
    package let image: Data?
    package init(id: String, name: String, image: Data?) {
        self.id = id; self.name = name; self.image = image
    }
}

@MainActor
package final class VersionOverviewModel: ObservableObject {
    @Published package var items: [VersionOverviewItem]
    @Published package var destination: String?
    @Published package var activeID: String
    package let dark: Bool
    package var onSelect: (String) -> Void
    package var onRename: (String, String) -> Void
    package var onClose: () -> Void

    package init(items: [VersionOverviewItem], activeID: String, dark: Bool,
                 onSelect: @escaping (String) -> Void, onRename: @escaping (String, String) -> Void,
                 onClose: @escaping () -> Void) {
        self.items = items; self.activeID = activeID; self.dark = dark
        self.onSelect = onSelect; self.onRename = onRename; self.onClose = onClose
    }
    package func select(_ id: String) {
        guard destination == nil, items.contains(where: { $0.id == id }) else { return }
        onSelect(id)
        destination = id
    }
    package func dismiss() { select(activeID) }
}

private struct OverviewFrames: PreferenceKey {
    static var defaultValue: [String: CGRect] = [:]
    static func reduce(value: inout [String: CGRect], nextValue: () -> [String: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

package struct VersionOverview: View {
    @ObservedObject var model: VersionOverviewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var frames: [String: CGRect] = [:]
    @State private var scale: CGFloat = 1
    @State private var offset: CGSize = .zero
    @State private var scene = 0.0
    @State private var ready = false
    @State private var moving = true
    @State private var opacity = 1.0
    @State private var focusedID: String?
    @FocusState private var keyboardFocus: Bool
    @State private var editingName = false

    package init(model: VersionOverviewModel) { self.model = model }

    package var body: some View {
        GeometryReader { viewport in
            let columns = VersionStyle.columns(width: viewport.size.width, count: model.items.count)
            let aspect = max(0.1, viewport.size.width / max(1, viewport.size.height))
            ZStack(alignment: .topLeading) {
                Color(white: model.dark ? 12 / 255 : 244 / 255)
                ScrollViewReader { proxy in
                    ScrollView(.vertical, showsIndicators: false) {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 28), count: columns),
                                  alignment: .leading, spacing: 56) {
                            ForEach(model.items) { item in
                                VStack(alignment: .leading, spacing: 14) {
                                    OverviewCard(item: item, aspect: aspect, radius: 14 * scene / max(1, scale),
                                                 dark: model.dark, moving: moving, focused: focusedID == item.id,
                                                 onFocus: { focusedID = item.id }, action: { model.select(item.id) })
                                        .background(GeometryReader { geometry in
                                            Color.clear.preference(key: OverviewFrames.self,
                                                value: [item.id: geometry.frame(in: .named("versionViewport"))])
                                        })
                                    VersionNameField(name: item.name, large: true, onEditing: { editingName = $0; if !$0 { keyboardFocus = true } }) { model.onRename(item.id, $0) }
                                        .opacity(scene)
                                }
                                .id(item.id)
                                .accessibilityElement(children: .contain)
                            }
                        }
                        .frame(maxWidth: 1656)
                        .padding(.horizontal, VersionStyle.gutter(width: viewport.size.width))
                        .padding(.top, VersionStyle.topInset(width: viewport.size.width))
                        .padding(.bottom, 96)
                    }
                    .scrollDisabled(moving)
                    .coordinateSpace(name: "versionViewport")
                    .onPreferenceChange(OverviewFrames.self) { frames = $0 }
                    .scaleEffect(scale, anchor: .topLeading)
                    .offset(offset)
                    .opacity(ready ? 1 : 0)
                    .task {
                        // Place the active card before computing the camera transform.
                        await Task.yield()
                        proxy.scrollTo(model.activeID, anchor: .center)
                        try? await Task.sleep(for: .milliseconds(40))
                        if !reduceMotion, let frame = frames[model.activeID] {
                            let zoom = VersionStyle.zoom(frame: frame, viewport: viewport.size)
                            scale = zoom.scale; offset = zoom.offset
                        }
                        ready = true
                        await Task.yield()
                        withAnimation(reduceMotion ? nil : VersionStyle.animation) {
                            scale = 1; offset = .zero; scene = 1
                        }
                        try? await Task.sleep(for: .milliseconds(reduceMotion ? 0 : 470))
                        guard !Task.isCancelled, model.destination == nil else { return }
                        moving = false
                        focusedID = model.activeID
                        keyboardFocus = true
                    }
                    .task(id: model.destination) {
                        guard let id = model.destination else { return }
                        if frames[id] == nil { proxy.scrollTo(id, anchor: .center); await Task.yield() }
                        moving = true
                        if let frame = frames[id] {
                            let zoom = VersionStyle.zoom(frame: frame, viewport: viewport.size)
                            withAnimation(reduceMotion ? nil : VersionStyle.animation) {
                                scale = zoom.scale; offset = zoom.offset; scene = 0
                            }
                        }
                        try? await Task.sleep(for: .milliseconds(reduceMotion ? 0 : 350))
                        guard !Task.isCancelled else { return }
                        withAnimation(reduceMotion ? nil : .linear(duration: 0.14)) { opacity = 0 }
                        try? await Task.sleep(for: .milliseconds(reduceMotion ? 0 : 140))
                        guard !Task.isCancelled else { return }
                        model.onClose()
                    }
                    .onChange(of: viewport.size) { _, _ in
                        if model.destination == nil { scale = 1; offset = .zero; scene = 1; moving = false }
                    }
                    .focusable()
                    .focusEffectDisabled()
                    .focused($keyboardFocus)
                    .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
                        guard !editingName else { return .ignored }
                        guard !moving else { return .handled }
                        let delta = press.key == .leftArrow ? -1 : press.key == .rightArrow ? 1 : press.key == .upArrow ? -columns : columns
                        let current = model.items.firstIndex { $0.id == focusedID } ?? 0
                        let next = min(max(0, current + delta), model.items.count - 1)
                        guard next >= 0 else { return .handled }
                        focusedID = model.items[next].id
                        proxy.scrollTo(model.items[next].id, anchor: .center)
                        return .handled
                    }
                }
                Button { model.dismiss() } label: {
                    Image(systemName: "xmark").font(.system(size: 14, weight: .medium))
                        .frame(width: 32, height: 32)
                        .background(Color(white: model.dark ? 26 / 255 : 1), in: Circle())
                        .shadow(color: .black.opacity(model.dark ? 0.5 : 0.08), radius: 20, y: 10)
                }
                .buttonStyle(.plain)
                .padding(20)
                .opacity(scene)
                .accessibilityLabel("Close versions")
            }
            .clipped()
            .opacity(opacity)
            .onKeyPress(.escape) {
                guard !editingName else { return .ignored }
                model.dismiss(); return .handled
            }
            .onKeyPress(keys: [.return, .space]) { _ in
                guard !editingName, !moving else { return .ignored }
                model.select(focusedID ?? model.activeID); return .handled
            }
        }
        .environment(\.colorScheme, model.dark ? .dark : .light)
        #if os(macOS)
        .focusEffectDisabled()
        #endif
    }
}

private struct OverviewCard: View {
    let item: VersionOverviewItem
    let aspect: CGFloat
    let radius: CGFloat
    let dark: Bool
    let moving: Bool
    let focused: Bool
    let onFocus: () -> Void
    let action: () -> Void
    @FocusState private var buttonFocused: Bool
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            VersionImage(data: item.image)
                .aspectRatio(aspect, contentMode: .fit)
                .background(Color(white: dark ? 26 / 255 : 1))
                .clipShape(RoundedRectangle(cornerRadius: radius))
                .overlay(RoundedRectangle(cornerRadius: radius).strokeBorder(.primary.opacity(focused && !moving ? 0.9 : 0), lineWidth: 3))
                .shadow(color: .black.opacity(dark ? 0.5 : 0.08), radius: 20, y: 10)
                .scaleEffect(hovered && !moving ? 1.02 : 1)
        }
        .buttonStyle(.plain)
        .focusable()
        .focusEffectDisabled()
        .focused($buttonFocused)
        .onChange(of: buttonFocused) { _, value in if value { onFocus() } }
        .onHover { hovered = $0 }
        .animation(VersionStyle.animation, value: hovered)
        .accessibilityLabel("Load \(item.name)")
    }
}

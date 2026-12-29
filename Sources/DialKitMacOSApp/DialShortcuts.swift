import DialkitmacOSProtocol
import SwiftUI

extension DialShortcut {
    var flags: NSEvent.ModifierFlags {
        switch modifier {
        case .option: .option
        case .shift: .shift
        case .command: .command
        case nil: []
        }
    }

    func matches(_ modifiers: NSEvent.ModifierFlags) -> Bool {
        modifiers.intersection([.command, .control, .option, .shift]) == flags
    }

    func increment(span: Double, step: Double) -> Double {
        switch mode {
        case .normal: step > 0 ? step : span / 100
        case .fine: max(step, span / 100)
        case .coarse: max(step, span / 10)
        }
    }

    var badge: String {
        let prefix: String
        switch modifier {
        case .option: prefix = "⌥"
        case .command: prefix = "⌘"
        case .shift: prefix = "⇧"
        case nil: prefix = ""
        }
        return prefix + (interaction == .scrollOnly ? "" : key.uppercased())
    }
}

extension DialKitPanelSnapshot {
    func shortcut(for path: String) -> DialShortcut? {
        shortcutOptions?[path] ?? shortcuts?[path].map { DialShortcut($0) }
    }

    func shortcutTarget(key: String?, flags: NSEvent.ModifierFlags) -> DialKitControlSnapshot? {
        func find(_ items: [DialKitControlSnapshot]) -> DialKitControlSnapshot? {
            for item in items {
                if case let .group(_, children) = item.kind, let child = find(children) { return child }
                guard let spec = shortcut(for: item.path), spec.matches(flags) else { continue }
                if spec.interaction == .scrollOnly {
                    if key == nil, case .slider = item.kind { return item }
                } else if let key, key.count == 1, key.lowercased() == spec.key {
                    switch item.kind {
                    case .slider, .toggle, .action: return item
                    default: continue
                    }
                }
            }
            return nil
        }
        return find(controls)
    }
}

private enum ShortcutBadgeKey: EnvironmentKey {
    static let defaultValue: DialShortcutBadge? = nil
}

extension EnvironmentValues {
    var dialShortcutBadge: DialShortcutBadge? {
        get { self[ShortcutBadgeKey.self] }
        set { self[ShortcutBadgeKey.self] = newValue }
    }
}

final class ShortcutHighlight: ObservableObject {
    @Published var path: String?
}

struct DialShortcutBadge: View {
    @EnvironmentObject private var highlight: ShortcutHighlight
    let path: String
    let spec: DialShortcut
    let slider: Bool

    var body: some View {
        let active = highlight.path == path
        HStack(spacing: 2) {
            if !spec.badge.isEmpty { Text(spec.badge) }
            if slider {
                Image(systemName: spec.interaction == .drag ? "hand.draw" :
                    spec.interaction == .move ? "cursorarrow" : "arrow.up.and.down")
            }
        }
        .font(.system(size: 10, weight: .medium))
        .foregroundStyle(active ? DialTheme.panelBackground : DialTheme.textLabel)
        .padding(.horizontal, 5).frame(height: 16)
        .background(active ? DialTheme.ink : DialTheme.surfaceHover, in: .rect(cornerRadius: 4))
        .fixedSize()
        .help(spec.interaction.rawValue + " · " + spec.mode.rawValue)
    }
}

struct DialShortcutLabel: View {
    @Environment(\.dialShortcutBadge) private var badge
    let title: String

    var body: some View {
        HStack(spacing: 6) { Text(title).lineLimit(1); badge }
    }
}

/// Scoped to the inspector window. Keep fractional trackpad movement between events.
struct DialShortcuts: NSViewRepresentable {
    @EnvironmentObject private var service: DialKitInspectorService
    let panel: DialKitPanelSnapshot
    let highlight: ShortcutHighlight

    func makeNSView(context: Context) -> ShortcutView { ShortcutView() }

    func updateNSView(_ view: ShortcutView, context: Context) {
        if view.panel?.id != panel.id || view.panel?.activePresetID != panel.activePresetID { view.clear() }
        view.highlight = highlight
        view.panel = panel
        view.service = service
    }

    final class ShortcutView: NSView {
        weak var service: DialKitInspectorService?
        var panel: DialKitPanelSnapshot?
        private var monitor: Any?
        weak var highlight: ShortcutHighlight?
        private var fade: Task<Void, Never>?
        private var held: UInt16?
        private var active: DialKitControlSnapshot?
        private var dragging = false
        private var delta = 0.0
        private var lastScroll = 0.0

        func clear() {
            fade?.cancel()
            if highlight?.path != nil {
                Task { @MainActor [weak self] in
                    guard let self, self.held == nil, self.active == nil else { return }
                    self.highlight?.path = nil
                }
            }
            held = nil
            active = nil
            dragging = false
            delta = 0
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            NotificationCenter.default.removeObserver(self)
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
            clear()
            guard let window else { return }
            NotificationCenter.default.addObserver(self, selector: #selector(resigned),
                name: NSWindow.didResignKeyNotification, object: window)
            monitor = NSEvent.addLocalMonitorForEvents(matching: [
                .keyDown, .keyUp, .scrollWheel, .leftMouseDown, .leftMouseDragged, .leftMouseUp, .mouseMoved
            ]) { [weak self] event in
                self?.handle(event) == true ? nil : event
            }
        }

        @objc private func resigned() { clear() }

        private func handle(_ event: NSEvent) -> Bool {
            guard let window, event.window == window, window.isKeyWindow,
                  !(window.firstResponder is NSTextView), let panel, let service else {
                clear()
                return false
            }
            if event.type == .keyUp {
                if event.keyCode == held { clear() }
                return false
            }
            if event.type == .keyDown {
                if held != nil, [123, 124, 125, 126].contains(event.keyCode) {
                    return adjust([123, 125].contains(event.keyCode) ? -1 : 1, flags: event.modifierFlags)
                }
                guard let key = event.charactersIgnoringModifiers, !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      let target = panel.shortcutTarget(key: key, flags: event.modifierFlags),
                      panel.lockedPaths?.contains(target.path) != true else { return false }
                if event.isARepeat { return true }
                clear()
                held = event.keyCode
                highlight?.path = target.path
                switch target.kind {
                case .slider:
                    active = target
                case let .toggle(value):
                    service.setControlValue(panelID: panel.id, path: target.path, value: .bool(!value))
                case .action: service.triggerAction(panelID: panel.id, path: target.path)
                default: return false
                }
                return true
            }
            if event.type == .scrollWheel, held == nil {
                guard let target = panel.shortcutTarget(key: nil, flags: event.modifierFlags) else { return false }
                if active?.path != target.path || event.timestamp - lastScroll > 0.25 {
                    clear()
                    active = target
                }
                lastScroll = event.timestamp
                highlight?.path = target.path
                fade?.cancel()
                fade = Task { @MainActor [weak self] in
                    do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
                    self?.clear()
                }
            }
            guard let active, let spec = panel.shortcut(for: active.path), spec.matches(event.modifierFlags),
                  panel.lockedPaths?.contains(active.path) != true else { return false }
            switch (event.type, spec.interaction) {
            case (.scrollWheel, .scroll), (.scrollWheel, .scrollOnly):
                return adjust(event.scrollingDeltaY / (event.hasPreciseScrollingDeltas ? 8 : 1), flags: event.modifierFlags)
            case (.leftMouseDown, .drag): dragging = true; return true
            case (.leftMouseUp, .drag): dragging = false; return true
            case (.leftMouseDragged, .drag) where dragging, (.mouseMoved, .move):
                return adjust(event.deltaX / 4, flags: event.modifierFlags)
            case (.leftMouseDown, _): clear(); return false
            default: return false
            }
        }

        private func adjust(_ amount: Double, flags: NSEvent.ModifierFlags) -> Bool {
            guard let panel, let active, let spec = panel.shortcut(for: active.path), spec.matches(flags),
                  panel.lockedPaths?.contains(active.path) != true,
                  case let .slider(value, lower, upper, step, unit) = active.kind else { return false }
            delta += amount
            let ticks = delta.rounded(.towardZero)
            delta -= ticks
            if ticks != 0 {
                let raw = value + ticks * spec.increment(span: upper - lower, step: step)
                let next = DialNumber.round(raw, step: step, within: lower...upper)
                self.active?.kind = .slider(value: next, lowerBound: lower, upperBound: upper, step: step, unit: unit)
                service?.setControlValue(panelID: panel.id, path: active.path, value: .number(next))
            }
            return true
        }
    }
}

import SwiftUI
import DialkitmacOSCore
import DialkitmacOSVersionUI
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif

/// Hosts the gallery over the tuned app, leaving the inspector available beside it.
@MainActor
final class DialVersionOverviewPresenter {
    let panelID: UUID
    let model: VersionOverviewModel
    #if canImport(UIKit)
    private var host: UIHostingController<VersionOverview>?
    #else
    private var host: NSHostingView<VersionOverview>?
    private weak var previousResponder: NSResponder?
    #endif

    init(panel: AnyDialPanelBox, dark: Bool, onSelect: @escaping (String) -> Void,
         onRename: @escaping (String, String) -> Void, onClose: @escaping () -> Void) {
        panelID = panel.id
        model = VersionOverviewModel(items: Self.items(panel), activeID: panel.activePresetID?.uuidString ?? "base",
                                     dark: dark, onSelect: onSelect, onRename: onRename, onClose: onClose)
    }

    func refresh(_ panel: AnyDialPanelBox) {
        model.items = Self.items(panel)
        if !model.items.contains(where: { $0.id == model.activeID }) {
            model.activeID = panel.activePresetID?.uuidString ?? "base"
        }
    }

    func present() -> Bool {
        #if canImport(UIKit)
        guard let window = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
            .flatMap(\.windows).first(where: { $0.isKeyWindow }),
              let parent = window.rootViewController else { return false }
        let host = UIHostingController(rootView: VersionOverview(model: model))
        host.view.backgroundColor = .clear
        parent.addChild(host)
        window.addSubview(host.view)
        host.view.frame = window.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        host.didMove(toParent: parent)
        self.host = host
        #else
        guard let app = NSApp,
              let window = app.keyWindow ?? app.mainWindow ?? app.windows.first(where: { $0.isVisible && $0.canBecomeMain }),
              let parent = window.contentView, let container = parent.superview else { return false }
        previousResponder = window.firstResponder
        let host = NSHostingView(rootView: VersionOverview(model: model))
        host.appearance = NSAppearance(named: model.dark ? .darkAqua : .aqua)
        host.frame = parent.frame
        host.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(host, positioned: .above, relativeTo: parent)
        NSLayoutConstraint.activate([
            host.leadingAnchor.constraint(equalTo: parent.leadingAnchor),
            host.trailingAnchor.constraint(equalTo: parent.trailingAnchor),
            host.topAnchor.constraint(equalTo: parent.topAnchor),
            host.bottomAnchor.constraint(equalTo: parent.bottomAnchor)
        ])
        self.host = host
        window.makeKeyAndOrderFront(nil)
        app.activate(ignoringOtherApps: true)
        window.makeFirstResponder(host)
        #endif
        return true
    }

    func close() {
        #if canImport(UIKit)
        host?.willMove(toParent: nil)
        host?.view.removeFromSuperview()
        host?.removeFromParent()
        #else
        let window = host?.window
        host?.removeFromSuperview()
        if let previousResponder { window?.makeFirstResponder(previousResponder) }
        #endif
        host = nil
    }

    func withoutOverlay<T>(_ action: () -> T) -> T {
        #if canImport(UIKit)
        host?.view.isHidden = true
        defer { host?.view.isHidden = false }
        #else
        host?.isHidden = true
        defer { host?.isHidden = false }
        #endif
        return action()
    }

    private static func items(_ panel: AnyDialPanelBox) -> [VersionOverviewItem] {
        [.init(id: "base", name: panel.baseVersionName, image: panel.thumbnail(for: nil))]
        + panel.presets.map { .init(id: $0.id.uuidString, name: $0.name, image: panel.thumbnail(for: $0.id)) }
    }
}

import SwiftUI

#if DEBUG
import DialkitmacOSAgent
#endif

@main
struct DialKitDemoApp: App {
    #if os(macOS)
    @NSApplicationDelegateAdaptor(DemoAppDelegate.self) private var delegate
    #endif

    init() {
        #if DEBUG
        DialKitAgent.shared.start(appName: "Dialkit Demo")
        #endif
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                #if os(macOS)
                .frame(minWidth: 460, minHeight: 560)
                #endif
        }
    }
}

#if os(macOS)
private final class DemoAppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }
}
#endif

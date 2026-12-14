# Dialkit macOS

Tune your iOS or Mac interface live from the Dialkit panel on your Mac. Sliders, colors, text, and springs update your app in the iOS Simulator or an Xcode Preview as you drag them. When you're happy, one click writes the new values back into your Swift code.

![The Dialkit panel alongside an iOS app in Xcode Preview](media/dialkit-macos.png)

## Try it with your coding agent

The fastest way to get started is to hand this prompt to Claude Code, Codex, Cursor, or another coding agent opened in your app's project. Replace the placeholder with what you want to tweak:

```text
Connect Dialkit macOS (https://github.com/mikelikesdesign/dialkit-macos) to my Xcode project
so I can tune [the screen and values you want to tweak] live.

Follow the repository README:
1. Add the package and link the DialkitmacOS and DialkitmacOSAgent products to my app target.
2. Start DialKitAgent in DEBUG builds only, in my app's startup code and in the #Preview for that screen.
3. Move those values into a Codable, Equatable model, create a DialPanelState for it,
   and read them from dial.values in the view so every control changes something visible.
4. Build the app, then tell me how to run the Dialkit panel and what to try first.
```

Then run the Dialkit panel (see [Run the Dialkit panel](#4-run-the-dialkit-panel)) and launch your app or resume the preview.

## Credit

This Swift package is based on the original [DialKit repository](https://github.com/joshpuckett/dialkit) by [Josh Puckett](https://github.com/joshpuckett).

## Why a panel on your Mac

Tuning values inside a phone-sized screen means the controls cover the thing you are tuning. Moving them to a Mac window gives you a full-size Dialkit panel with proper sliders, a real color picker, and text fields you can actually type in, while you keep an unobstructed view of your app.

How the pieces fit together:

1. Your app links this package and starts a small debug-only agent.
2. You describe the values to tune with a `DialPanelState` and render from `dial.values`.
3. The Dialkit panel, a Mac app you run from this repository, receives your control groups over localhost and sends your edits back instantly.
4. **Save changes** writes the values you want to keep into your Swift source, or **Copy parameters** copies them for your coding agent.

The Dialkit panel cannot discover tunable values in an arbitrary app; your app exposes them through this integration. If you would rather have the dials in a drawer inside your app, use the companion package [dialkit-ios](https://github.com/mikelikesdesign/dialkit-ios). Both describe controls the same way, so you can move between them easily.

## Requirements

- A Mac running macOS 14 or later
- Xcode 15.3 or later (Swift 5.10 or later)
- An iOS 17 or later app running in the Simulator or Xcode Previews, or a local macOS 14 or later app
- Swift app code using SwiftUI, UIKit, or AppKit; Objective-C apps need a Swift bridge
- A model type for your tunable values that conforms to `Codable` and `Equatable`

Physical iPhones and iPads are not supported: the app and the Dialkit panel talk over loopback, so both must run on the same Mac.

## Try the demo first

To see it working before touching your own project, clone this repository and run the Dialkit panel and the native Mac demo in two Terminal windows:

```sh
git clone https://github.com/mikelikesdesign/dialkit-macos.git
cd dialkit-macos
swift run dialkit-macos   # terminal 1: the Dialkit panel
swift run dialkit-demo    # terminal 2: the demo app
```

The first run compiles everything, so give it a minute. Edit the **Card** control group and watch the demo update. Then try versions: press **Save version**, change **Appearance → Fill** or **Layout → Corner Radius**, save again, and use the thumbnails or **All versions** to compare. Double-click a version name to rename it. The demo keeps its versions across relaunches.

To try it with an iOS app instead, use the [demo project](Examples/DialKitDemo/DialKitDemo/ContentView.swift). It references this checkout as a local package, so there is nothing else to set up:

1. Run `open Examples/DialKitDemo/DialKitDemo.xcodeproj` from the repository root.
2. Select the **DialKitDemo** scheme and an iOS Simulator, then run the app (**Command-R**).
3. In Terminal, run `swift run dialkit-macos` from the repository root.
4. Edit the **Card** control group. Try **Title**, **Layout → Corner Radius**, **Appearance → Fill**, and **Motion → Bounce**.

The demo also has an agent-enabled `#Preview` for tuning in Xcode's canvas. The Dialkit panel keeps its current app connection if both are running; stop the app to switch to the preview.

## Add it to your app

### 1. Add the package

In Xcode, open your app project, choose **File → Add Package Dependencies…**, and enter:

```text
https://github.com/mikelikesdesign/dialkit-macos
```

Select your app target for both products:

- `DialkitmacOS`: the tuning API
- `DialkitmacOSAgent`: the bridge to the Dialkit panel, which you start only in debug builds

Module and product names are case-sensitive. This workflow needs no in-app drawer or `DialRoot`.

### 2. Start the agent

For SwiftUI, add this startup code to your existing `App` type. Replace `MyApp` and `ContentView` with your app's names, and keep only one `@main` entry point:

```swift
import SwiftUI

#if DEBUG
import DialkitmacOSAgent
#endif

@main
struct MyApp: App {
    init() {
        #if DEBUG
        DialKitAgent.shared.start(appName: "MyApp")
        #endif
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}
```

`DialKitAgent` runs on the main actor, so call it from your app's main-thread startup or a `@MainActor` context. Calling `start()` again is safe. For Xcode Previews, also see [Xcode Previews](#xcode-previews) below. For UIKit or AppKit, see [UIKit and AppKit](#uikit-and-appkit).

### 3. Describe a control group

Put the values you want to tune in a model, create a control group with `DialPanelState`, and render from `dial.values`. Present `CardPreview()` in your `WindowGroup` or a `#Preview`:

```swift
import DialkitmacOS
import Foundation
import SwiftUI

struct CardModel: Codable, Equatable {
    var title = "Card"
    var cornerRadius = 24.0
    var opacity = 1.0
    var isEnabled = true
    var fill = "#F97316"
}

struct CardPreview: View {
    @StateObject private var dial = DialPanelState(
        name: "Card",
        initial: CardModel(),
        controls: [
            .text("title", keyPath: \.title),
            .slider("cornerRadius", keyPath: \.cornerRadius, range: 0...48, step: 1, unit: "pt"),
            .slider("opacity", keyPath: \.opacity, range: 0...1, step: 0.05),
            .toggle("isEnabled", keyPath: \.isEnabled),
            .color("fill", keyPath: \.fill)
        ]
    )

    var body: some View {
        RoundedRectangle(cornerRadius: dial.values.cornerRadius)
            .fill(dial.values.isEnabled ? cardColor(dial.values.fill) : Color.gray)
            .opacity(dial.values.opacity)
            .overlay {
                Text(dial.values.title)
                    .foregroundStyle(.white)
            }
            .padding(40)
    }
}
```

Color controls store hex strings. Add this helper alongside `CardPreview` to convert the supported formats to SwiftUI colors (`#RRGGBBAA` has alpha in the last two digits):

```swift
private func cardColor(_ hex: String) -> Color {
    var digits = hex.hasPrefix("#") ? String(hex.dropFirst()) : hex
    if digits.count == 3 {
        digits = digits.map { "\($0)\($0)" }.joined()
    }
    guard (digits.count == 6 || digits.count == 8),
          let value = UInt64(digits, radix: 16) else {
        return .orange
    }

    let hasAlpha = digits.count == 8
    let rgb = hasAlpha ? value >> 8 : value
    return Color(
        .sRGB,
        red: Double((rgb >> 16) & 0xFF) / 255,
        green: Double((rgb >> 8) & 0xFF) / 255,
        blue: Double(rgb & 0xFF) / 255,
        opacity: hasAlpha ? Double(value & 0xFF) / 255 : 1
    )
}
```

### 4. Run the Dialkit panel

From your clone of this repository, run:

```sh
swift run dialkit-macos
```

Keep it running while you tune, then launch your app or resume the preview. A **Card** control group should appear. Change **Corner Radius**, **Title**, or **Fill** and the card updates. Values you hard-code in the view instead of reading from `dial.values` will not respond. If nothing shows up, check the status line in the Dialkit panel's empty state and the [troubleshooting table](#troubleshooting).

When you like what you see, press **Save changes** to write the values into your code. See [Save changes](#save-changes).

### Xcode Previews

An isolated preview may not run your app's startup code, so start the agent in the preview's `.task` too. Keep the guarded `DialkitmacOSAgent` import in that file:

```swift
#Preview {
    ContentView()
        .task {
            #if DEBUG
            DialKitAgent.shared.start(appName: "ContentView Preview")
            #endif
        }
}
```

Xcode can keep old view instances alive within one preview process. Give each logical control group a fixed `id` (a UUID literal, not a freshly generated UUID), and tie its registration to the view that owns it:

```swift
@StateObject private var dial = DialPanelState(
    id: UUID(uuidString: "A580459D-924C-4296-963A-3F032C0AB38A")!,
    name: "Card",
    initial: CardModel(),
    controls: [.slider("cornerRadius", keyPath: \.cornerRadius, range: 0...48)]
)

// On the view that owns this control group:
// .onAppear { dial.activate() }
// .onDisappear { dial.deactivate() }
```

Use distinct IDs for control groups that should be edited independently. `activate()` makes the visible instance the target for its ID, and cleanup from an older instance cannot unregister its replacement. This preserves the edit target, not unsaved values across rebuilds. If your app's `WindowGroup` creates the same root view as `#Preview`, skip creating that hidden app view when `ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1"`; the canvas creates its own root.

How reconnection works:

- Each explicit `start()` in a preview identifies a new activation. A newly started or resumed preview of the same app can take over from an older connection after a rebuild, pause, or device change. Ordinary responsive app connections stay selected.
- The Dialkit panel checks for app responses every two seconds. If a connected app stops responding for eight seconds, the Dialkit panel releases it, and the agent retries automatically when execution resumes. Short pauses keep the existing connection.
- While the app is paused it cannot process edits, and restarting its process resets values to the app's defaults unless you use [versions](#versions-and-copy) with a `persistKey`.

### UIKit and AppKit

In your existing app delegate, start the agent during launch. Add the guarded import at the top of the file and merge this into `application(_:didFinishLaunchingWithOptions:)`:

```swift
#if DEBUG
import DialkitmacOSAgent
#endif

func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
) -> Bool {
    #if DEBUG
    DialKitAgent.shared.start(appName: "MyApp")
    #endif
    return true
}
```

Keep the control group in a view controller or model object, observe `dial.$values`, and apply the changes to your views. This example uses the `CardModel` defined above:

```swift
import Combine
import DialkitmacOS
import UIKit

final class CardViewController: UIViewController {
    private var cancellables: Set<AnyCancellable> = []
    private let titleLabel = UILabel()

    private let dial = DialPanelState(
        name: "Card",
        initial: CardModel(),
        controls: [
            .text("title", keyPath: \.title),
            .slider("cornerRadius", keyPath: \.cornerRadius, range: 0...48, step: 1)
        ]
    )

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemOrange
        view.clipsToBounds = true
        titleLabel.frame = CGRect(x: 24, y: 40, width: 240, height: 40)
        titleLabel.autoresizingMask = [.flexibleWidth]
        view.addSubview(titleLabel)

        dial.$values
            .receive(on: DispatchQueue.main)
            .sink { [weak self] values in
                self?.apply(values)
            }
            .store(in: &cancellables)
    }

    private func apply(_ values: CardModel) {
        titleLabel.text = values.title
        view.layer.cornerRadius = CGFloat(values.cornerRadius)
    }
}
```

Present this controller through your existing scene or navigation setup. AppKit apps can use the same observation pattern with `NSView` updates and start the agent from `applicationDidFinishLaunching(_:)`.

## Dialkit panel tips

- **Make a clickable app.** Run `bash Scripts/package-app.sh` to build a local app bundle with its Finder icon at `.build/package-app/Dialkit macOS.app`. No separate download is needed.
- **Start and stop.** The first `swift run dialkit-macos` compiles the Dialkit panel; later runs reuse the build. Stop it with **Control-C** in Terminal. `swift run dialkit run` does the same thing.
- **Light or dark.** The Dialkit panel starts in dark mode. Scroll to the last control and use **Dark Mode → Off / On**. Your choice is remembered and changes only the Dialkit panel, not the app you are tuning.
- **Sliders.** Click the track to jump there with a quick spring, or drag to scrub relative to the current value. Click the numeric readout to type an exact value. The click animation respects Reduce Motion.
- **One at a time.** The Dialkit panel listens on `127.0.0.1:44777`. Run only one copy at a time.
- **After updating the package**, rebuild both the Dialkit panel and your app so their message formats match. Invalid numeric controls are omitted with a status log while other controls keep updating.

## Save changes

**Save changes** writes the values you tuned straight into your Swift code, so you don't need to paste a prompt into an AI agent. Your next build starts with the new values. It works like Save changes in [dialkit-ios](https://github.com/mikelikesdesign/dialkit-ios) and DialKit web, but needs no helper: the Dialkit panel already runs on the Mac that holds your code, so it edits the file itself.

When the connected app was built in Debug, the Dialkit panel shows a wide **Save changes** button next to an icon-only **Copy parameters** button. Save changes is dimmed when every value already matches your code. Press it and it reads **Saving…**, then **Saved**. The footer says what was written, such as `Saved 2 values to Sources/CardView.swift`.

There's nothing to set up and no prompt. The Dialkit panel finds the project that holds the control group's file (the nearest git checkout, or else the folder with your `.xcodeproj`, `.xcworkspace` or `Package.swift`) and only writes inside it.

### What gets written

`DialPanelState` records the file and line that create it (`#filePath` in Debug builds; Release builds record only `#fileID`, so they never show Save changes). For each value that differs from your code, the Dialkit panel looks, in order, at:

1. a labeled argument in the control group's `initial:` value, such as `initial: CardModel(cornerRadius: 24)`;
2. the property's default in the model's declaration, such as `var cornerRadius = 24.0`, in any Swift file in the project.

It replaces number, Bool and string literals, and `DialSpring` and `DialTransition` values, and leaves the rest of the file untouched. Nested model structs work the same way. Anything else, such as a value computed in code or a property without a default, is skipped: the button reads **Saved 3 of 4** (or **Couldn't save**), the footer lists what was skipped and why, and for the next 10 seconds the filled Copy button copies just the values that weren't written.

The Dialkit panel only edits `.swift` files inside that project folder, skips build output and dependency folders (`.build`, `DerivedData`, `SourcePackages`, `Pods` and similar), only changes the model type of a real `DialPanelState` call, and leaves a file alone if it changed on disk while saving. Both the app and the Dialkit panel need this version of the package; with an older agent the Dialkit panel shows only Copy parameters.

## Controls

Controls point at writable key paths in your model. The path string identifies the control and supplies its default label: `cornerRadius` shows up as **Corner Radius**. Every control accepts an optional `label:` for custom text. Use unique resolved paths within each control group.

This complete declaration demonstrates all control types:

```swift
struct ControlsModel: Codable, Equatable {
    var cornerRadius = 24.0
    var isEnabled = true
    var title = "Card"
    var fill = "#F97316"
    var style = "solid"
    var spring: DialSpring = .default
    var transition: DialTransition = .default

    static var controls: [DialControl<ControlsModel>] {
        [
            .slider("cornerRadius", keyPath: \.cornerRadius, range: 0...48, step: 1),
            .toggle("isEnabled", keyPath: \.isEnabled),
            .text("title", keyPath: \.title, placeholder: "Card title"),
            .color("fill", keyPath: \.fill),
            .select("style", keyPath: \.style, options: [
                DialOption("glass", label: "Glass"),
                DialOption("solid", label: "Solid")
            ]),
            .group("motion", children: [
                .spring("spring", keyPath: \.spring),
                .transition("transition", keyPath: \.transition)
            ]),
            .action("shuffle", label: "Shuffle Card")
        ]
    }
}
```

| Control | Value type | Notes |
| --- | --- | --- |
| `slider` | `Double`, `Float`, `CGFloat`, `Int` | Optional `step` and `unit` |
| `toggle` | `Bool` | |
| `text` | `String` | Optional placeholder |
| `color` | `String` | `#RGB`, `#RRGGBB`, or `#RRGGBBAA`; opens the macOS color panel |
| `select` | `String` | Pass `[String]` or `[DialOption]` for custom labels |
| `spring` | `DialSpring` | Time-based or physics-based, with a live curve preview |
| `transition` | `DialTransition` | Easing curve or spring |
| `group` | – | Collapsible folder; optional `collapsed: true` |
| `action` | – | A button that calls your `onAction` closure |

Groups organize controls and prefix their paths (for example, `motion.spring`); they do not change key paths, which still refer to the root model. A path already containing a dot is treated as an explicit path. Slider edits are clamped to the range and snapped to the step; set `step: 1` for integer controls.

Slider values travel as `Double`, so very large integers may not have single-unit precision.

### Actions

Action controls let the Dialkit panel trigger app logic that is not a simple value change. Nested action paths are dot-separated, so `action("shuffle")` inside `group("actions")` arrives as `actions.shuffle`. In this example, provide your own `shuffleCard()` and `resetLayout()` functions. Keep the resulting control group alive, and use a weak capture if its action closure refers back to its owner.

```swift
let dial = DialPanelState(
    name: "Card",
    initial: CardModel(),
    controls: [
        .group("actions", children: [
            .action("shuffle"),
            .action("resetLayout")
        ])
    ],
    onAction: { path in
        switch path {
        case "actions.shuffle": shuffleCard()
        case "actions.resetLayout": resetLayout()
        default: break
        }
    }
)
```

### Springs and transitions

`DialSpring` can be time-based (`duration` in seconds and `bounce`) or physics-based (`stiffness`, `damping`, `mass`). `DialTransition` describes either a cubic Bézier easing curve or a spring. The Dialkit panel draws the curve as you edit it. Switching modes uses defaults for parameters the new mode cannot represent.

Invalid spring or transition values are normalized by `DialPanelState`: initialization uses `.default` when needed, and later assignments restore the previous valid value. This keeps the control visible and consistent in both UIs.

These are model values: convert them to your UI framework’s animation API. For SwiftUI, add these helpers:

```swift
private func cardAnimation(_ spring: DialSpring) -> Animation {
    switch spring {
    case let .time(duration, bounce):
        return .spring(duration: duration, bounce: bounce)
    case let .physics(stiffness, damping, mass):
        return .interpolatingSpring(mass: mass, stiffness: stiffness, damping: damping)
    }
}

private func cardAnimation(_ transition: DialTransition) -> Animation {
    switch transition {
    case let .easing(duration, bezier):
        return .timingCurve(bezier.x1, bezier.y1, bezier.x2, bezier.y2, duration: duration)
    case let .spring(spring):
        return cardAnimation(spring)
    }
}
```

For a control group using `ControlsModel`, apply `.animation(cardAnimation(dial.values.spring), value: dial.values.cornerRadius)` to the view whose corner radius changes. To use the transition control instead, pass `dial.values.transition` to `cardAnimation`. `DialTransition` supplies animation timing; choose the visual effect (such as `.opacity` or `.scale`) with SwiftUI’s `.transition(...)` modifier.

## Multiple control groups

Every `DialPanelState` registers itself while it is alive, so you can have as many control groups as you like. Keep them in `@StateObject` for SwiftUI views, or in a longer-lived object for app-wide values. When more than one control group is active, the Dialkit panel shows a picker at the top.

Struct models are recommended. Models containing reference objects are copied through `Codable`, which must preserve their tuning state. For class models, use the controls or assign `values` to publish changes.

## Versions and copy

The Dialkit panel shows visual versions by default:

- **Save version** captures the connected app and creates a new editable version, named **V2**, **V3**, and so on. **V1** is the editable base.
- Click a thumbnail to restore its values. Edits update the selected version, and its preview refreshes before you leave it or open the overview.
- **All versions** zooms the connected app into a preview grid. Choose a card or a thumbnail in the Dialkit panel to zoom back into that version. Arrow keys move between cards; Return selects; Escape returns to the current version. Save and Copy are unavailable for the control group shown in the grid; other control groups can still save versions.
- Double-click a name to rename any version, including the base. Enter commits; Escape cancels. Rename and Delete are also available in each card’s context menu.
- Delete a saved version with its hover button or context menu. Deleting the selected version restores the base. The base cannot be deleted.
- Right-click the version toolbar for **Classic version menu** if you prefer a compact list.

The Dialkit panel uses a three-column thumbnail grid with up to two and a half rows visible. Captures retain the app’s aspect ratio, and native Mac captures fly from the app window into the saved thumbnail. In Simulator, the save flight starts at a preview near the Dialkit panel because the app cannot provide desktop window coordinates. Both peers must be rebuilt for the app-hosted overview.

Captures happen inside the connected app, so no screen-recording permission is required. Both iOS Simulator and native Mac app windows are supported. In apps with multiple windows, set `DialKitAgent.shared.versionThumbnailProvider` to a main-actor closure returning JPEG or PNG data for the desired view. Captures are limited to 256 KiB and 4096 pixels per dimension, and displayed at up to 720 pixels. Unsupported or unavailable captures use a placeholder; versions still save and load. Protected or GPU-rendered surfaces may require a custom provider.

Versions live in the app’s `DialPanelState`. Restarting only the Dialkit panel retains them. To keep values, names, selected version, and thumbnails across app launches, pass a stable, unique `persistKey`:

```swift
let dial = DialPanelState(
    name: "Card",
    initial: CardModel(),
    controls: [.slider("cornerRadius", keyPath: \.cornerRadius, range: 0...48)],
    persistKey: "card-editor"
)
```

Persistence uses the connected app’s local preferences. Omit `persistKey` for in-memory versions. Reuse a key only for the same model schema; incompatible stored data falls back to the initial model. To write tuned values back into your code, use [Save changes](#save-changes).

The **Copy parameters** button copies the current version’s model values as JSON, followed by an instruction to apply them as Swift source defaults. Paste this into your coding assistant to update the model or initial value passed to `DialPanelState`. Copying does not modify source files. The button briefly shows **Copied**, and is disabled while the overview is open. The Dialkit panel requests the full model only when Copy is clicked, using bounded chunks with a 16 MiB total limit. Failed transfers leave the clipboard unchanged and show an error; large exports do not prevent the Dialkit panel from connecting.

App code can manage versions with `savePreset(named:)`, `loadPreset(id:)`, `clearActivePreset()`, `deletePreset(id:)`, and `renameVersion(id:name:)` (pass `nil` to rename the base). `dial.copyInstructionText()` produces the same export as the Dialkit panel and the in-app drawer. Older agents that do not send the model export fall back to JSON keyed by control paths; actions and display-only metadata are omitted.

For Combine input, use `publisher.assign(to: &dial.$values)` and deliver UI updates on the main queue. These assignments validate motion values and update the selected preset; the subscription is cancelled when the control group is released. The `$values` projection supports normal Combine operators and has the concrete type `DialPanelValues<Model>.Publisher`. Prefer type inference or `eraseToAnyPublisher()` when storing it, rather than an explicit `Published<Model>.Publisher` annotation.

## Debug and release builds

Guard the agent import and every `start()` call with `#if DEBUG`, as shown above. This prevents those calls from starting a connection in Release configurations where `DEBUG` is not defined. The package itself does not enforce debug-only use.

These guards do not remove all DialKit code: the examples still link package products and use `DialPanelState` in the view. If you require a release app with no DialKit dependency, use separate debug-only tuning code and ordinary production values, and configure your target dependencies accordingly.

## Security

The localhost protocol trusts other processes on your Mac; it does not authenticate peers. Use it only with trusted development apps, keep the agent disabled in production builds, and avoid including secrets in tuning models or captured views. Copy exports include all Codable model properties, including properties without controls. Opt-in version persistence stores those models and previews in local preferences, without encryption.

## Helper CLI

Run helper commands from this repository’s checkout. The `install` command checks for an Xcode project and matching target text, then prints the setup instructions; it does not modify your project or install the Dialkit panel:

```sh
swift run dialkit --help
swift run dialkit install --project /path/to/MyApp.xcodeproj --target MyApp
```

Use `--app-name "My App"` to customize the name in the generated startup snippet. Paths are relative to your current directory unless absolute; quote paths or target names containing spaces. You still need to link the products and add startup code in Xcode yourself.

## Troubleshooting

| Issue | What to check |
| --- | --- |
| `No such module 'DialkitmacOS'` or `'DialkitmacOSAgent'` | Add the package products to the target compiling that file, and check the exact import spelling. |
| The Dialkit panel says **Waiting for app** or **Listening on 127.0.0.1:44777** | Run a Debug build on the same Mac, confirm the startup code calls `DialKitAgent.shared.start()`, and keep the app or preview running. |
| Preview connects only when running the full app | Add the guarded agent startup to the isolated preview’s `.task` and resume the canvas. |
| The Dialkit panel is connected but no control group appears | Create a `DialPanelState` in the visible view or a retained owner. Use `@StateObject` in SwiftUI; a temporary local control group disappears when deallocated. |
| A control changes but the interface does not | Read that property from `dial.values`, or observe `dial.$values` in UIKit/AppKit. Convert hex strings and motion values to framework types before applying them. |
| Another app or Preview cannot connect | The Dialkit panel keeps the current session until it disconnects. Stop the connected app; the other agent reconnects automatically. |
| **Could not listen** or **Listener failed** | Check for another Dialkit panel or process using port `44777`, close it, and restart the Dialkit panel. |
| Values disappear after rebuilding or relaunching | Set a stable `persistKey` on the control group to keep versions locally, or copy chosen values into your source defaults. |
| SwiftPM reports a tools-version or SDK error | Confirm Xcode 15.3 or later is installed and selected with `xcode-select -p`; check `swift --version`. |

To see which process is listening on the Dialkit panel's port:

```sh
lsof -nP -iTCP:44777 -sTCP:LISTEN
```

## Package products

- `DialkitmacOS` – public tuning API: `DialPanelState`, `DialControl`, presets, actions, colors, springs, transitions
- `DialkitmacOSAgent` – agent that talks to the Dialkit panel; start it only in debug builds
- `dialkit-macos` – the Dialkit panel Mac app
- `dialkit` – small helper CLI

Lower-level products (`DialkitmacOSCore`, `DialkitmacOSProtocol`) exist for internal use and tests. The legacy in-app drawer lives in the opt-in `DialkitmacOSInAppUI` product; new in-app integrations should use [dialkit-ios](https://github.com/mikelikesdesign/dialkit-ios) instead.

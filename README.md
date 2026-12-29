# Dialkit macOS

Tune your iOS or Mac interface live from the Dialkit panel on your Mac. Sliders, colors, text, and springs update your app in the iOS Simulator or an Xcode Preview as you drag them. When you're happy, one click writes the new values back into your Swift code.

![The Dialkit panel alongside an iOS app in Xcode Preview](media/dialkit-macos.png)

## Try it with your coding agent

The fastest way to get started is to hand this prompt to a coding agent opened in your app's project. Replace the placeholder with what you want to tweak:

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
4. Use **Copy parameters** to copy your values for a coding agent, or [enable Save changes](#save-changes) to write them into Swift.

The Dialkit panel cannot discover tunable values in an arbitrary app; your app exposes them through this integration. If you would rather have the dials in a drawer inside your app, use the companion package [dialkit-ios](https://github.com/mikelikesdesign/dialkit-ios). Both describe controls the same way, so you can move between them easily.

## Requirements

- A Mac running macOS 14 or later
- Xcode 15.3 or later (Swift 5.10 or later)
- An iOS 17 or later app running in the Simulator or Xcode Previews, or a local macOS 14 or later app
- Swift app code using SwiftUI, UIKit, or AppKit; Objective-C apps need a Swift bridge
- A model type for your tunable values that conforms to `Codable` and `Equatable`

Physical iPhones and iPads are not supported: the app and the Dialkit panel talk over loopback, so both must run on the same Mac.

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

Clone the repository and run the Dialkit panel from the checkout.

```sh
git clone https://github.com/mikelikesdesign/dialkit-macos.git
cd dialkit-macos
swift run dialkit-macos
```

Keep it running while you tune, then launch your app or resume the preview. A **Card** control group should appear. Change **Corner Radius**, **Title**, or **Fill** and the card updates. Values you hard-code in the view instead of reading from `dial.values` will not respond. If nothing shows up, check the status line in the Dialkit panel's empty state and the [troubleshooting table](#troubleshooting).

To write tuned values into your code, [enable Save changes](#save-changes) and rebuild your app in Debug.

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
- **Theme.** The Dialkit panel starts in dark mode. Choose **Light**, **Dark**, or **System** in the Theme row. Your choice persists across launches and applies to the inspector and its timeline dock. The connected app keeps its own appearance.
- **Sliders.** Click the track to jump there with a quick spring, or drag to scrub relative to the current value. Click the numeric readout to type an exact value. The click animation respects Reduce Motion.
- **One at a time.** The Dialkit panel listens on `127.0.0.1:44777`. Run only one copy at a time.
- **After updating the package**, rebuild both the Dialkit panel and your app so their message formats match. Invalid numeric controls are omitted with a status log while other controls keep updating.

## Controls

Controls point at writable key paths in your model. The path string identifies the control and supplies its default label: `cornerRadius` shows up as **Corner Radius**. Every control accepts an optional `label:` for custom text. Use unique resolved paths within each panel.

This example shows the basic controls and motion editors.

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
| `color` | `String` | Solid, linear, radial, or angular fill. Use `allowGradient: false` for solids only. |
| `image` | `String` | Choose an option or drop an image file up to 10 MiB. Uploads become data URLs and stay available in the menu while the control is connected. |
| `range` | `[Double]` | Two endpoints. Drag either handle or the band. |
| `angle` | `Double` | Degrees modulo 360. Hold Shift to snap to 15°. |
| `vector` | `[Double]` | Two to four axes. Pass `linked: true` or `false` to show the link button. |
| `anchor` | `String` | Nine positions from `"top left"` to `"bottom right"`. |
| `pad` | `CGPoint` | Set X and Y with `DialAxis`. Shift locks one axis. Double-click to reset. |
| `stepper`, `seed` | `Int` | Step through whole numbers or roll a random seed. |
| `progress` | `Double` | Scrub or play from 0 to 1. Set `duration` in seconds and optional `loop`. |
| `monitor` | Read-only closure | Plot samples from the app while the graph is visible. The interval is in milliseconds. |
| `path` | `String` | Edit or draw an absolute SVG move followed by cubic Bézier segments (`M`, `C`). |
| `select` | `String` | Pass `[String]` or `[DialOption]` for custom labels |
| `spring` | `DialSpring` | Time-based or physics-based, with a live curve preview |
| `transition` | `DialTransition` | Easing curve or spring |
| `group` | – | Collapsible folder; optional `collapsed: true` |
| `action` | – | A button that calls your `onAction` closure |

Groups organize controls and prefix their paths (for example, `motion.spring`); they do not change key paths, which still refer to the root model. A path already containing a dot is treated as an explicit path. Slider edits are clamped to the range and snapped to the step; set `step: 1` for integer controls.

Slider values travel as `Double`, so very large integers may not have single-unit precision.

In the Mac inspector, click the slider track to move to that position with a quick spring animation, or drag to scrub immediately relative to the current value. Click the numeric readout to type an exact value. The handle appears on hover and fades near text. Dragging past an edge stretches the track slightly while the value stays clamped. The animations respect Reduce Motion.

### Editing controls

Omit a slider’s range to infer it from its default value. Focus a slider and use the arrow keys to adjust it, Shift or Page Up/Down for larger steps, Home/End for the bounds, and Return to type. Pass `shortcuts: ["lineWidth": "w", "darkPaper": "d"]` to `DialPanelState` to hold W and scroll over the inspector or press D to toggle. Shortcuts use resolved paths and stay inactive while editing text.

For more control, supply `shortcutOptions` to `DialPanelState`. These examples assume the corresponding slider paths exist.

```swift
shortcutOptions: [
    "lineWidth": .init("w", interaction: .drag, mode: .fine),
    "shadow.blur": .init("b", modifier: .option, interaction: .move),
    "radius": .init(modifier: .shift, interaction: .scrollOnly, mode: .coarse)
]
```

Hold the assigned key and scroll, drag horizontally, move the pointer, or use arrow keys. A scroll-only shortcut needs no key. The modifiers are Option, Shift, or Command and must match exactly. Normal uses the slider step. Fine and coarse use 1% and 10% of the range respectively, with the slider step as the minimum. If shortcuts conflict, the first control in panel order wins.

Shortcut badges sit beside control labels and light up while active. Hover over a folder or move keyboard focus into it to reveal its dice and reset buttons. Use the arrow keys on range handles, numeric readouts and the anchor grid. Shift makes numeric adjustments ten times larger. Hover over a control to lock it, or use its context menu. Individual motion sliders also have locks. Unlock those fields before switching motion modes. The dice and reset buttons act on a whole panel or folder, skip locked values, and keep the selected version. In code use `dial.randomize(in: "layout")`, `dial.reset()`, or `dial.setLocked(true, for: "layout.scale")`. Explicit calls to `dial.setValue("layout.scale", [1.2, 1.2])` and `dial.setValues(["rings": 20, "twist": 90])` bypass locks and validate the new values together.

The color editor accepts hex, RGB, HSL, OKLCH, Display P3, transparent, and linear, radial, or conic gradients. Click the gradient ramp to insert a stop. Paste a CSS color to edit one stop or a gradient to replace the whole fill. Render it with `DialFillPreview(css: dial.values.ink)` or `DialFill(...).style(in: size)`.

### Drawing on the app preview

Add `.dialPathCanvas("layout.trail", panel: dial)` to the SwiftUI view that displays a path control named `layout.trail`. The view’s bounds map to the width and height of the path. The inspector shows Edit and Draw buttons while the view is mounted. Without the modifier, it shows an inline editor.

Draw a stroke to replace the curve. Drag square anchors or round tangent handles to adjust it. On Mac, hold Option to move one tangent independently. Click a segment to insert a point, or double-click an anchor to remove it. With the canvas focused, use arrows to move the selected point, Shift for larger steps, Return to split the segment, and Delete to remove an anchor. Escape cancels a drag or dismisses the overlay. Escape also cancels drags on the anchor grid, pad, or easing handles.

### Timeline

Each `DialTimelineState` appears in the dock at the bottom of the Mac inspector. Keep it alive in your app and read the sampled values when drawing.

```swift
@StateObject private var motion = DialTimelineState(name: "Card motion", clips: [
    "Enter": DialClip(at: 0, duration: 0.7, from: ["y": 24], to: ["y": 0],
                      transition: .spring(.time(duration: 0.7, bounce: 0.2)))
], autoplay: false)

// Apply to the card
// .offset(y: motion["Enter"]?.current["y"] ?? 0)
```

Drag the playhead to scrub, drag a clip to move it, or drag an edge to resize it. Click a clip to edit timing, endpoints, looping, and transitions. For a sequence, click the step you want or focus the bar, move with Left and Right and press Return. The popover edits that step. Choose **Edit clip** for shared settings. Faint bars preview repeats when looping is enabled. Use `steps: [DialStep]` for a sequence or `props: [String: DialTrack]` for independently delayed properties. Group clips with dotted names such as `card.enter`. Set `loopFrom: 0` on the timeline to repeat from the start. From code, call `play()`, `pause()`, `replay()`, or `seek(_:)`. The inspector speed button cycles through 100%, 25%, and 5% for progress and timelines without changing stored durations.

When a timeline is available, the dock starts open. Click the tray icon in the inspector header to hide or show the dock. The icon fills when the dock is visible. Hiding the dock leaves playback running. Drag its top handle to resize it, or focus the handle and press Up or Down. Collapse an individual timeline to keep its toolbar and scrubber. The toolbar includes play, rewind, the version menu, Copy, Reset, and Save when authorized. Reset restores the selected version’s clips to their source defaults. The version menu also offers speed and zoom controls. Option-drag the ruler or Command/Control-scroll to zoom around the pointer. Scroll horizontally to pan. Shift-drag the ruler to reset zoom and seek.

Click a composite clip to expand its property tracks. A tilde marks a bar whose length depends on spring physics. Tune stiffness, damping, and mass to change its settling time. For a single time spring or easing, the sample’s `transition` uses the bar’s duration. The sample also exposes `loop`, `started`, `active`, `done`, `progress`, `step`, `from`, `to`, and `animate`.

### Actions

Action controls let the inspector trigger app logic that is not a simple value change. Nested action paths are dot-separated, so `action("shuffle")` inside `group("actions")` arrives as `actions.shuffle`. In this example, provide your own `shuffleCard()` and `resetLayout()` functions. Keep the resulting panel alive, and use a weak capture if its action closure refers back to its owner.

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

`DialSpring` can be time-based (`duration` in seconds and `bounce`) or physics-based (`stiffness`, `damping`, `mass`). `DialTransition` describes either a cubic Bézier easing curve or a spring. The inspector draws the curve as you edit it. The editor remembers each mode’s last settings while the control stays mounted. Focus an easing handle and use the arrow keys to move it by 0.01, or Shift and the arrow keys for 0.1.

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

For a panel using `ControlsModel`, apply `.animation(cardAnimation(dial.values.spring), value: dial.values.cornerRadius)` to the view whose corner radius changes. To use the transition control instead, pass `dial.values.transition` to `cardAnimation`. `DialTransition` supplies animation timing; choose the visual effect (such as `.opacity` or `.scale`) with SwiftUI’s `.transition(...)` modifier.

## Multiple control groups

Every `DialPanelState` registers itself while it is alive, so you can have as many panels as you like. Keep them in `@StateObject` for SwiftUI views, or in a longer-lived object for app-wide values.

The macOS inspector always shows the top-level controls. You can collapse individual groups. A single control panel shows its name as a plain title. With multiple control panels, the title becomes a picker. Timelines stay in the [timeline dock](#timeline).

Struct models are recommended. Models containing reference objects are copied through `Codable`, which must preserve their tuning state. For class models, use the controls or assign `values` to publish changes.

## Versions and copy

The inspector shows visual versions by default:

- **V1** is the editable base. Edit it and click **New version** to move those edits and their preview into **V2**. V1 keeps its earlier values and preview. The same rule applies when creating a version from any other thumbnail.
- Switching to a different thumbnail or opening **All versions** keeps your edits on the current version and refreshes its preview. Clicking the selected thumbnail leaves your draft alone. **Save changes** keeps the values written to source on the selected version.
- **All versions** zooms the connected app into a preview grid. Choose a card or an inspector thumbnail to zoom back into that version. Arrow keys move between cards; Return selects; Escape returns to the current version. Save and Copy are unavailable for the panel shown in the grid; other panels can still save versions.
- Double-click a thumbnail or its name to rename any version, including the base. With a thumbnail focused, arrows and Home/End move focus, Return selects, and F2 renames. Enter commits; Escape cancels. Rename and Delete are also available in each card’s context menu.
- Deleting the selected version selects the preceding thumbnail. Deleting a different version leaves your selection and edits intact. The base cannot be deleted.
- Right-click the version toolbar for **Classic version menu** if you prefer a compact list.

The inspector shows a horizontal thumbnail strip. Scroll with a trackpad or mouse wheel to see more versions. Captures retain the app’s aspect ratio, and native Mac captures fly from the app window into the saved thumbnail. In Simulator, the save flight starts at a preview near the inspector because the app cannot provide desktop window coordinates. Both peers must be rebuilt for the app-hosted overview.

Captures happen inside the connected app, so no screen-recording permission is required. Both iOS Simulator and native Mac app windows are supported. In apps with multiple windows, set `DialKitAgent.shared.versionThumbnailProvider` to a main-actor closure returning JPEG or PNG data for the desired view. Captures are limited to 256 KiB and 4096 pixels per dimension, and displayed at up to 720 pixels. Unsupported or unavailable captures use a placeholder; versions still save and load. Protected or GPU-rendered surfaces may require a custom provider.

Versions live in the app’s `DialPanelState`. Restarting only the inspector retains them. A stable, unique `persistKey` keeps values, names, the selected version, thumbnails, and unfinished edits across app launches.

```swift
let dial = DialPanelState(
    name: "Card",
    initial: CardModel(),
    controls: [.slider("cornerRadius", keyPath: \.cornerRadius, range: 0...48)],
    persistKey: "card-editor"
)
```

Persistence uses the connected app’s local preferences. Pass `storage:` to choose a UserDefaults suite or `persistPresets: false` to restore only the current values. **Save changes** preserves other versions across rebuilds. When you manually change a control’s default in code, untouched values in saved versions and drafts follow the new default. Tuned values stay in place. Timeline defaults reconcile per clip. Archives created before defaults were recorded retain their values. Omit `persistKey` for in-memory versions. Reuse a key only for the same model schema; incompatible stored data falls back to the initial model. To write tuned values back into your code, use [Save changes](#save-changes).

The **Copy parameters** button copies the current version’s model values as JSON, followed by an instruction to apply them as Swift source defaults. Paste this into your coding assistant to update the model or initial value passed to `DialPanelState`. Copying does not modify source files. The button briefly shows **Copied**, and is disabled while the overview is open. The inspector requests the full model only when Copy is clicked, using bounded chunks with a 16 MiB total limit. Failed transfers leave the clipboard unchanged and show an error; large exports do not prevent the inspector from connecting.

Use `newVersion(named:)` to move edits into a variation, or `keepEdits()` to keep them with the current version. The original `savePreset(named:)` duplicates the current state. App code can also call `loadPreset(id:)`, `clearActivePreset()`, `deletePreset(id:)`, and `renameVersion(id:name:)` (pass `nil` to rename the base). `dial.copyInstructionText()` produces the same export as the inspector and in-app panel.

Avoid including secrets in tuning models or captured views. Copy exports include all Codable model properties, including properties without controls. Opt-in version persistence stores those models and previews in local preferences, without encryption.

For Combine input, use `publisher.assign(to: &dial.$values)` and deliver UI updates on the main queue. These assignments validate motion values and update the selected preset; the subscription is cancelled when the panel is released. The `$values` projection supports normal Combine operators and has the concrete type `DialPanelValues<Model>.Publisher`. Prefer type inference or `eraseToAnyPublisher()` when storing it, rather than an explicit `Published<Model>.Publisher` annotation.

## Save changes

**Save changes** writes tuned values to Swift source. Enable it once per Mac, checkout and Xcode app target. From the DialKit repository, run the following command and rebuild your app in Debug.

```sh
swift run dialkit install --project /path/to/MyApp.xcodeproj --target MyApp --enable-save
```

The installer adds a **DialKit Debug Save** build phase to that target. Review and share the project change with your team. Each developer's authorization and key stay in `~/Library/Application Support/DialKit/Save`. The phase includes the key in local Debug builds only. Keep those builds private. Unconfigured teammates and CI can still build without a key.

The folder containing the `.xcodeproj` is the default write boundary. If a panel or model lives elsewhere, include each extra source folder explicitly. Rerunning setup replaces the target's previous grants and rotates its key.

```sh
swift run dialkit install --project /path/to/MyApp.xcodeproj --target MyApp --enable-save --source-root /path/to/Shared/Sources
```

Once connected, press **Save changes** beside **Copy parameters**. The button is dimmed when every value matches your code. The footer reports the files changed. Rebuilds, reconnects and Preview handoffs authenticate automatically without prompts. Without a valid grant, the inspector offers **Copy parameters** alone. This includes standalone SwiftPM apps launched outside the Xcode build integration.

To revoke all targets in this checkout, run the following command. It invalidates existing builds on this Mac and leaves the shared build phase in place. Run setup again after moving or replacing an authorized folder.

```sh
swift run dialkit uninstall-save --project /path/to/MyApp.xcodeproj
```

The inspector issues a fresh challenge for each connection or Preview activation. It verifies the response and the proposed edits, including the panel, source location and request ID. It takes the allowed folders from the local registration and checks their identities before replacing each file. Disconnecting or revoking access stops pending writes. Files already replaced stay saved. Someone with access to your local credentials or authorized Debug build could act as that target.

### What gets written

`DialPanelState` records the file and line that create it (`#filePath` in Debug builds; Release builds record only `#fileID`, so they never show Save changes). For each value that differs from your code, the inspector looks, in order, at:

1. a labeled argument in the panel's `initial:` value, such as `initial: CardModel(cornerRadius: 24)`;
2. the property's default in the model's declaration, such as `var cornerRadius = 24.0`, in a Swift file in the authorized folders.

It replaces number, Bool and string literals, numeric arrays of two to four values, explicit `CGPoint(x:y:)` coordinates, and `DialSpring` and `DialTransition` values. For timelines it follows explicit clip, step and track literals in `DialTimelineState(clips:)`. Save can add missing start times, delays, durations, loop flags, and inherited transitions. It also understands the single-step `DialTrack(from:to:duration:)` initializer. Uploaded image bytes stay out of source. They can be included in version storage and Copy exports. Nested model structs work the same way. Anything else, such as a value computed in code or a property without a default, is skipped: the button reads **Saved 3 of 4** (or **Couldn't save**), the footer lists what was skipped and why, and for the next 10 seconds the filled Copy button copies just the values that weren't written.

DialKit skips conflicting literals if you edited the source after launching the app. If two panel declarations share a line, put each on its own line and rebuild. A partial save updates only the values that were written.

The inspector edits regular, single-link `.swift` files inside the authorized folders. It rejects symbolic links, skips build output and dependency folders (`.build`, `DerivedData`, `SourcePackages`, `Pods` and similar), only changes the model of a real `DialPanelState` call or literals in a `DialTimelineState` call, and leaves a file alone if it changed on disk while saving.

## Local connection security

Update the inspector and rebuild your app together. Older versions that use plaintext TCP cannot connect. No pairing or manual key setup is needed for live tuning.

The inspector creates a random 256-bit key after it binds each loopback port. Both sides authenticate with that key using TLS before exchanging panels, edits, previews or copy requests. The agent rereads the key on each reconnect, so either process can restart first. Custom ports still work. The agent maps `localhost` and `::1` to `127.0.0.1` and refuses remote hosts.

The key lives in an owner-only file under `/private/tmp` for the current Mac user and port. The inspector locks it while running. The agent rejects unlocked files, symbolic links, and files accessible to other users. **Use DialKit only with trusted apps under your Mac account.** Another process with access to that key can act as either peer.

If App Sandbox blocks access to the shared file, the agent stays disconnected and reports the problem in the debug console. There is no unauthenticated fallback. This affects sandboxed macOS apps even when they can make outgoing network connections.

## Debug and release builds

Guard the agent import and every `start()` call with `#if DEBUG`, as shown above. The agent also enforces this internally. Its `start()` method is inactive when the agent is built without `DEBUG` or for a physical iOS device. A Release build of the standalone inspector can still connect to Debug agents.

Guarding agent startup still leaves any linked DialKit products and `DialPanelState` code in your app. If you require a release app with no DialKit dependency, use separate debug-only tuning code and ordinary production values, and configure your target dependencies accordingly.

## Helper CLI

Run helper commands from this repository’s checkout. By default, `install` validates the Xcode project and app target and prints setup instructions. Only [the explicit `--enable-save` option](#save-changes) modifies your project.

```sh
swift run dialkit --help
swift run dialkit install --project /path/to/MyApp.xcodeproj --target MyApp
```

Use `--app-name "My App"` to customize the name in the generated startup snippet. Paths are relative to your current directory unless absolute; quote paths or target names containing spaces. You still need to link the products and add startup code in Xcode yourself.

## Troubleshooting

| Issue | What to check |
| --- | --- |
| `No such module 'DialkitmacOS'` or `'DialkitmacOSAgent'` | Add the package products to the target compiling that file, and check the exact import spelling. |
| Inspector says **Waiting for app** or **Listening on 127.0.0.1:44777** | Run a Debug build on the same Mac, confirm the startup code calls `DialKitAgent.shared.start()`, and keep the app or preview running. |
| Only **Copy parameters** appears | Run [setup](#save-changes) for this checkout and target, rebuild in Debug, and restart the app or Preview. |
| Preview connects only when running the full app | Add the guarded agent startup to the isolated preview’s `.task` and resume the canvas. |
| Inspector is connected but no panel appears | Create a `DialPanelState` in the visible view or a retained owner. Use `@StateObject` in SwiftUI; a temporary local panel disappears when deallocated. |
| A control changes but the interface does not | Read that property from `dial.values`, or observe `dial.$values` in UIKit/AppKit. Convert hex strings and motion values to framework types before applying them. |
| Another app or Preview cannot connect | The inspector keeps the current session until it disconnects. Stop the connected app; the other agent reconnects automatically. |
| **Could not listen** or **Listener failed** | Check for another inspector or process using port `44777`, close it, and restart the inspector. |
| Values disappear after rebuilding or relaunching | Set a stable `persistKey` on the panel to keep versions locally, or copy chosen values into your source defaults. |
| SwiftPM reports a tools-version or SDK error | Confirm Xcode 15.3 or later is installed and selected with `xcode-select -p`; check `swift --version`. |

To see which process is listening on the inspector port:

```sh
lsof -nP -iTCP:44777 -sTCP:LISTEN
```

## Package products

- `DialkitmacOS` – public tuning API: `DialPanelState`, `DialControl`, presets, actions, colors, springs, transitions
- `DialkitmacOSAgent` – agent that talks to the inspector; start it only in debug builds
- `dialkit-macos` – the Mac inspector executable
- `dialkit` – small helper CLI

Lower-level products (`DialkitmacOSCore`, `DialkitmacOSProtocol`) exist for internal use and tests. The legacy in-app drawer lives in the opt-in `DialkitmacOSInAppUI` product; new in-app integrations should use [dialkit-ios](https://github.com/mikelikesdesign/dialkit-ios) instead.

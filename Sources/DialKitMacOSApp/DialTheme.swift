import AppKit
import SwiftUI

/// DialKit Web 3.0.2, src/styles/theme.css. Connected rows share one outline.
enum DialMetrics {
    static let panelInset: CGFloat = 11
    static let panelRadius: CGFloat = 15
    static let titleHeight: CGFloat = 40
    static let rowHeight: CGFloat = 36
    static let rowInset: CGFloat = 10
    static let rowRadius: CGFloat = 8
    static let rowGap: CGFloat = 6
    static let folderGap: CGFloat = 5
    static let fieldHeight: CGFloat = 26
    static let fieldInset = (rowHeight - fieldHeight) / 2
    static let thumbnailRadius: CGFloat = 5
    static let readout = Font.system(size: 12, weight: .medium).monospacedDigit()
}

enum DialTheme {
    static let ink = adaptive(light: .black, dark: .white)
    static let panelBackground = adaptive(light: rgb(0xf0f0f1), dark: rgb(0x202021))
    static let border = tint(light: 0.10, dark: 27 / 255)
    static let rowLine = border.opacity(0.45)
    static let borderHover = ink.opacity(0.15)
    static let surface = tint(light: 0.075, dark: 14 / 255)
    static let surfaceHover = ink.opacity(0.10)
    static let surfaceActive = tint(light: 0.12, dark: 0.11)
    static let quiet = tint(light: 0.08, dark: 0.07)
    static let quietHover = tint(light: 0.16, dark: 0.14)
    static let textRoot = ink
    static let textPrimary = adaptive(light: .black.withAlphaComponent(0.90), dark: rgb(0xf7f7f7))
    static let textSection = tint(light: 0.65, dark: 0.70)
    static let textLabel = tint(light: 0.60, dark: 0.70)
    static let textMuted = adaptive(light: .black.withAlphaComponent(0.55), dark: rgb(0xaaa9ac))
    static let icon = adaptive(light: rgb(0x262626), dark: rgb(0xd9d9d9))
    static let textInputIdle = textLabel
    static let textInputPlaceholder = tint(light: 0.35, dark: 0.40)
    static let textInputFocusRing = tint(light: 0.55, dark: 0.60)
    static let clip = Color(nsColor: rgb(0xc5bddb))
    static let alternateClip = Color(nsColor: rgb(0xefb39e))
    static let clipLabel = Color(nsColor: rgb(0x17121b)).opacity(201 / 255)

    private static func rgb(_ value: Int) -> NSColor {
        NSColor(srgbRed: CGFloat(value >> 16) / 255, green: CGFloat(value >> 8 & 255) / 255,
                blue: CGFloat(value & 255) / 255, alpha: 1)
    }

    private static func tint(light: CGFloat, dark: CGFloat) -> Color {
        adaptive(light: .black.withAlphaComponent(light), dark: .white.withAlphaComponent(dark))
    }

    private static func adaptive(light: NSColor, dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
        })
    }
}

private enum JoinedRowKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var joinedDialRows: Bool {
        get { self[JoinedRowKey.self] }
        set { self[JoinedRowKey.self] = newValue }
    }
}

struct DialRowBackground: View {
    @Environment(\.joinedDialRows) private var joined
    var cornerRadius: CGFloat? = nil

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius ?? (joined ? 0 : DialMetrics.rowRadius))
            .fill(DialTheme.surface)
    }
}

extension View {
    func joinedDialRows() -> some View {
        environment(\.joinedDialRows, true)
            .clipShape(.rect(cornerRadius: DialMetrics.rowRadius))
    }

    func dialRowSeparator() -> some View {
        overlay(alignment: .top) {
            Rectangle().fill(DialTheme.rowLine).frame(height: 1).allowsHitTesting(false)
        }
    }
}

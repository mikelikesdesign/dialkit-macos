import DialkitmacOS
import SwiftUI

struct DialCheckerboard: View {
    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.white))
            for row in 0..<Int(ceil(size.height / 6)) {
                for col in stride(from: row % 2, to: Int(ceil(size.width / 6)), by: 2) {
                    let tile = CGRect(x: col * 6, y: row * 6, width: 6, height: 6)
                    context.fill(Path(tile), with: .color(Color(white: 0.76)))
                }
            }
        }.allowsHitTesting(false)
    }
}

private extension DialOKLCH {
    func swatch(wide: Bool) -> Color {
        let rgb = rgb(wide: wide)
        return Color(wide ? .displayP3 : .sRGB, red: rgb.x, green: rgb.y, blue: rgb.z)
    }
}

/// The right edge follows the gamut boundary at each lightness. Render only
/// when the hue or gamut changes, independently of the moving selection.
private struct ColorPlane: View, Equatable {
    let hue: Double
    let wide: Bool

    var body: some View {
        if let image = raster() {
            Image(decorative: image, scale: 1).resizable()
        }
    }

    private func raster() -> CGImage? {
        let width = 144, height = 160
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        func byte(_ x: Double) -> UInt8 { UInt8((min(1, max(0, x)) * 255).rounded()) }
        for row in 0..<height {
            let l = 1 - Double(row) / Double(height - 1)
            var sample = DialOKLCH(lightness: l, chroma: 0, hue: hue)
            let step = sample.maxChroma(wide: wide) / Double(width - 1)
            for col in 0..<width {
                sample.chroma = Double(col) * step
                let rgb = sample.rgb(wide: wide)
                let i = (row * width + col) * 4
                pixels[i] = byte(rgb.x)
                pixels[i + 1] = byte(rgb.y)
                pixels[i + 2] = byte(rgb.z)
            }
        }
        guard let space = CGColorSpace(name: wide ? CGColorSpace.displayP3 : CGColorSpace.sRGB),
              let provider = CGDataProvider(data: Data(pixels) as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                       space: space, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
}

struct DialColorField: View {
    @Binding var selection: DialFillSelection
    private var color: DialOKLCH { selection.color }
    private var wide: Bool { selection.format.wide }
    private var opaque: Color { color.swatch(wide: wide) }

    var body: some View {
        GeometryReader { proxy in
            let width = max(1, proxy.size.width), height = max(1, proxy.size.height)
            ZStack {
                ColorPlane(hue: color.hue, wide: wide).equatable()
                    .clipShape(.rect(cornerRadius: 10))
                marker(opaque)
                    .position(x: selection.saturation * width, y: (1 - color.lightness) * height)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                selection.setField(saturation: drag.location.x / width, lightness: 1 - drag.location.y / height)
            })
        }
        .frame(height: 164)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Color field")
        .accessibilityValue("Saturation \(percent(selection.saturation)), lightness \(percent(color.lightness))")
        .accessibilityAdjustableAction {
            selection.setField(saturation: selection.saturation, lightness: color.lightness + ($0 == .increment ? 0.01 : -0.01))
        }
        .accessibilityAction(named: "Increase saturation") {
            selection.setField(saturation: selection.saturation + 0.01, lightness: color.lightness)
        }
        .accessibilityAction(named: "Decrease saturation") {
            selection.setField(saturation: selection.saturation - 0.01, lightness: color.lightness)
        }
        .focusable()
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
            let step = press.modifiers.contains(.shift) ? 0.1 : 0.01
            let x = press.key == .leftArrow ? -step : press.key == .rightArrow ? step : 0
            let y = press.key == .downArrow ? -step : press.key == .upArrow ? step : 0
            selection.setField(saturation: selection.saturation + x, lightness: color.lightness + y)
            return .handled
        }
    }
}

private func percent(_ v: Double) -> String { "\(Int((v * 100).rounded()))%" }

private func marker(_ color: Color) -> some View {
    Circle().fill(color).frame(width: 20, height: 20)
        .overlay(Circle().stroke(.white, lineWidth: 2.5))
        .shadow(color: .black.opacity(0.5), radius: 2, y: 1)
        .allowsHitTesting(false)
}

struct DialColorTracks: View {
    @Binding var selection: DialFillSelection

    var body: some View {
        let color = selection.color
        let wide = selection.format.wide
        let opaque = color.swatch(wide: wide)
        VStack(spacing: 0) {
            track("Hue", value: color.hue / 360, label: "\(Int(color.hue.rounded()))°",
                  thumb: opaque, increment: 1 / 360, set: { selection.setHue(($0 * 3600).rounded() / 10) }) {
                HueStrip(lightness: color.lightness, saturation: selection.saturation, wide: wide).equatable()
            }
            track("Opacity", value: color.alpha, label: percent(color.alpha),
                  thumb: opaque.opacity(color.alpha), increment: 0.01, set: { selection.setOpacity(($0 * 100).rounded() / 100) }) {
                ZStack {
                    DialCheckerboard()
                    LinearGradient(colors: [opaque.opacity(0), opaque], startPoint: .leading, endPoint: .trailing)
                }
            }
        }
    }

    private func track<Strip: View>(_ title: String, value: Double, label: String, thumb: Color,
                                    increment: Double, set: @escaping (Double) -> Void,
                                    @ViewBuilder strip: @escaping () -> Strip) -> some View {
        HStack(spacing: 10) {
            Text(title).foregroundStyle(DialTheme.textLabel).frame(width: 54, alignment: .leading)
            GeometryReader { proxy in
                let width = max(1, proxy.size.width - 20)
                ZStack {
                    strip().frame(height: 14).clipShape(Capsule())
                    marker(thumb).background(DialCheckerboard().clipShape(Circle()))
                        .offset(x: (value - 0.5) * width)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                    set(min(1, max(0, (drag.location.x - 10) / width)))
                })
            }
            Text(label).monospacedDigit().frame(width: 42, alignment: .trailing)
        }
        .frame(height: 40)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title).accessibilityValue(label)
        .accessibilityAdjustableAction { set(value + ($0 == .increment ? increment : -increment)) }
        .focusable()
        .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
            let sign = press.key == .leftArrow || press.key == .downArrow ? -1.0 : 1.0
            set(value + sign * increment * (press.modifiers.contains(.shift) ? 10 : 1))
            return .handled
        }
    }
}

private struct HueStrip: View, Equatable {
    let lightness: Double
    let saturation: Double
    let wide: Bool

    var body: some View {
        let colors = (0...72).map { i -> Color in
            var sample = DialOKLCH(lightness: lightness, chroma: 0, hue: Double(i * 5))
            sample.chroma = saturation * sample.maxChroma(wide: wide)
            return sample.swatch(wide: wide)
        }
        LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing)
    }
}

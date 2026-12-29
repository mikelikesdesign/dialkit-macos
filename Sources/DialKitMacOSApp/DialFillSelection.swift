import DialkitmacOS
import Foundation

/// One editing session. Keep unrounded components while dragging and preserve
/// the author's CSS when the picker returns to the original gradient.
struct DialFillSelection {
    private(set) var fill: DialFill
    private(set) var selected = 0
    private(set) var format = DialOKLCH.Format.hex
    private(set) var color = DialOKLCH(lightness: 0, chroma: 0, hue: 0)
    private(set) var saturation = 0.0
    private var original: (canonical: String, source: String)

    init(_ source: String) {
        let initial = DialFill(source) ?? DialFill("#FFFFFF")!
        fill = initial
        original = (initial.css, source)
        readColor()
    }

    var current: String { fill.stops[selected].color }
    var css: String {
        if fill.mode == .solid { return current }
        let css = fill.css
        return css == original.canonical ? original.source : css
    }

    var angle: Double {
        get { fill.angle }
        set {
            let wrapped = newValue.truncatingRemainder(dividingBy: 360)
            fill.angle = wrapped < 0 ? wrapped + 360 : wrapped
        }
    }

    var center: [Double] {
        get { [fill.center.x * 100, fill.center.y * 100] }
        set {
            guard newValue.count == 2 else { return }
            fill.center = CGPoint(x: min(100, max(0, newValue[0])) / 100, y: min(100, max(0, newValue[1])) / 100)
        }
    }

    mutating func switchMode(_ mode: DialFill.Mode) {
        guard mode != fill.mode else { return }
        // Retaining all stops in solid mode lets a round trip restore the
        // gradient with any edits to the chosen color, angle and center.
        if fill.stops.count == 1 {
            var fade = color
            fade.alpha = color.alpha == 0 ? 1 : 0
            fill.stops.append(.init(fade.css(format), 1))
            fill.angle = mode == .angular ? 0 : 90
        }
        fill.mode = mode
    }

    mutating func select(_ index: Int) {
        guard fill.stops.indices.contains(index), index != selected else { return }
        selected = index
        readColor()
    }

    mutating func insert(at position: Double? = nil) {
        guard fill.mode != .solid else { return }
        let gaps = [0] + fill.stops.map(\.position) + [1]
        var widest = 0
        for i in 1..<(gaps.count - 1) where gaps[i + 1] - gaps[i] > gaps[widest + 1] - gaps[widest] {
            widest = i
        }
        let p = min(1, max(0, position ?? (gaps[widest] + gaps[widest + 1]) / 2))
        selected = fill.stops.firstIndex { $0.position > p } ?? fill.stops.count
        let sample = fill.color(at: p)
        fill.stops.insert(.init(sample, p), at: selected)
        readColor()
    }

    mutating func remove() {
        guard fill.mode != .solid, fill.stops.count > 2 else { return }
        fill.stops.remove(at: selected)
        selected = min(selected, fill.stops.count - 1)
        readColor()
    }

    mutating func move(to position: Double) {
        let low = selected == 0 ? 0 : fill.stops[selected - 1].position
        let high = selected == fill.stops.count - 1 ? 1 : fill.stops[selected + 1].position
        fill.stops[selected].position = min(high, max(low, position))
    }

    @discardableResult
    mutating func accept(_ text: String, allowGradient: Bool) -> Bool {
        var text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if dialIsValidHexColor("#" + text) { text = "#" + text }
        guard let parsed = DialFill(text), allowGradient || parsed.mode == .solid else { return false }
        if parsed.mode == .solid {
            fill.stops[selected].color = text
        } else {
            fill = parsed
            selected = 0
            original = (parsed.css, text)
        }
        readColor()
        return true
    }

    mutating func setFormat(_ next: DialOKLCH.Format) {
        guard next != format else { return }
        format = next
        if format != .oklch { color = color.fitted(wide: format.wide) }
        updateSaturation()
        writeColor()
    }

    mutating func setField(saturation: Double, lightness: Double) {
        self.saturation = min(1, max(0, saturation))
        color.lightness = min(1, max(0, lightness))
        color.chroma = self.saturation * color.maxChroma(wide: format.wide)
        writeColor()
    }

    mutating func setHue(_ hue: Double) {
        color.hue = min(360, max(0, hue))
        setField(saturation: saturation, lightness: color.lightness)
    }

    mutating func setOpacity(_ alpha: Double) {
        color.alpha = min(1, max(0, alpha))
        writeColor()
    }

    private mutating func readColor() {
        guard let rgba = DialRGBA(current) else { return }
        var next = DialOKLCH(rgba)
        if next.chroma < 1e-7 { next.hue = color.hue }
        color = next
        format = rgba.oklch != nil ? .oklch : rgba.p3 ? .p3 : .hex
        updateSaturation()
    }

    private mutating func updateSaturation() {
        let maxC = color.maxChroma(wide: format.wide)
        if maxC > 0 { saturation = min(1, color.chroma / maxC) }
    }

    private mutating func writeColor() {
        fill.stops[selected].color = color.css(format)
    }
}

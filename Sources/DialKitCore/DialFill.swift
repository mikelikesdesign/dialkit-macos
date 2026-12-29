import CoreGraphics
import Foundation

private func scalar(_ text: String, percent: Double = 1) -> Double? {
    let value = text.hasSuffix("%") ? Double(text.dropLast()).map { $0 * percent / 100 } : Double(text)
    guard let value, value.isFinite else { return nil }
    return value
}

private func degrees(_ text: String) -> Double? {
    if Double(text) == 0 { return 0 }
    for (unit, factor) in [("deg", 1.0), ("grad", 0.9), ("turn", 360), ("rad", 180 / Double.pi)] where text.hasSuffix(unit) {
        if let angle = Double(text.dropLast(unit.count)), (angle * factor).isFinite { return angle * factor }
    }
    return nil
}

package struct DialRGBA: Equatable {
    package let red, green, blue, alpha: Double
    package let p3: Bool
    package private(set) var oklch: DialOKLCH?

    package init?(_ input: String) {
        let value = input.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        func clamp(_ x: Double) -> Double { min(1, max(0, x)) }
        let isP3 = value.hasPrefix("color(display-p3 ")
        p3 = isP3 || value.hasPrefix("oklch(")
        if value == "transparent" {
            (red, green, blue, alpha) = (0, 0, 0, 0)
            return
        }
        if dialIsValidHexColor(value) {
            var digits = String(value.dropFirst())
            if digits.count <= 4 { digits = digits.map { "\($0)\($0)" }.joined() }
            if digits.count == 6 { digits += "FF" }
            guard let bits = UInt32(digits, radix: 16) else { return nil }
            func component(_ shift: Int) -> Double { Double((bits >> shift) & 255) / 255 }
            (red, green, blue, alpha) = (component(24), component(16), component(8), component(0))
            return
        }
        guard let open = value.firstIndex(of: "("), value.last == ")" else { return nil }
        let function = value[..<open]
        let body = value[value.index(after: open)...].dropLast()
        let args: [String]
        let opacityText: String
        if body.contains(",") {
            guard !p3, !body.contains("/") else { return nil }
            let fields = body.split(separator: ",", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            guard fields.count == 3 || fields.count == 4 else { return nil }
            args = Array(fields.prefix(3))
            if function.hasPrefix("rgb") && Set(args.map { $0.hasSuffix("%") }).count > 1 { return nil }
            opacityText = fields.count == 4 ? fields[3] : "1"
        } else {
            let fields = body.split(separator: "/", omittingEmptySubsequences: false)
            guard fields.count <= 2 else { return nil }
            args = fields[0].split(whereSeparator: \.isWhitespace).dropFirst(isP3 ? 1 : 0).map(String.init)
            guard args.count == 3 else { return nil }
            opacityText = fields.count == 2 ? fields[1].trimmingCharacters(in: .whitespacesAndNewlines) : "1"
        }
        guard let opacity = scalar(opacityText) else { return nil }
        alpha = clamp(opacity)
        switch function {
        case "rgb", "rgba", "color":
            guard function != "color" || p3 else { return nil }
            let scale = p3 ? 1.0 : 255
            guard let r = scalar(args[0], percent: scale), let g = scalar(args[1], percent: scale),
                let b = scalar(args[2], percent: scale)
            else { return nil }
            (red, green, blue) = (clamp(r / scale), clamp(g / scale), clamp(b / scale))
        case "hsl", "hsla":
            guard !args[0].hasSuffix("%"), args[1].hasSuffix("%"), args[2].hasSuffix("%"),
                  let h = degrees(args[0]) ?? scalar(args[0]), let s = scalar(args[1]), let l = scalar(args[2]) else {
                return nil
            }
            let hue = h.truncatingRemainder(dividingBy: 360) + 360
            func channel(_ n: Double) -> Double {
                let k = (n + hue / 30).truncatingRemainder(dividingBy: 12)
                return clamp(l) - clamp(s) * min(clamp(l), 1 - clamp(l)) * max(-1, min(k - 3, 9 - k, 1))
            }
            (red, green, blue) = (channel(0), channel(8), channel(4))
        case "oklch":
            guard let l = scalar(args[0]), let c = scalar(args[1], percent: 0.4),
                !args[2].hasSuffix("%"), let h = degrees(args[2]) ?? scalar(args[2])
            else { return nil }
            let angle = h.truncatingRemainder(dividingBy: 360)
            let color = DialOKLCH(lightness: clamp(l), chroma: max(0, c), hue: angle < 0 ? angle + 360 : angle, alpha: alpha)
            oklch = color
            let rgb = color.fitted(wide: true).rgb(wide: true)
            (red, green, blue) = (clamp(rgb.x), clamp(rgb.y), clamp(rgb.z))
        default: return nil
        }
    }
}

public struct DialFill: Equatable {
    public enum Mode: String, CaseIterable { case solid, linear, radial, angular }
    public struct Stop: Equatable {
        public var color: String
        public var position: Double
        package init(_ color: String, _ position: Double) { self.color = color; self.position = position }
    }
    public package(set) var mode: Mode = .solid
    public package(set) var stops: [Stop] = []
    public package(set) var angle = 180.0
    public package(set) var center = CGPoint(x: 0.5, y: 0.5)
    public package(set) var ellipse = true

    public init?(_ input: String) {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if DialRGBA(value) != nil { stops = [Stop(value, 0)]; return }
        guard let open = value.firstIndex(of: "("), value.last == ")" else { return nil }
        switch value[..<open].lowercased() {
        case "linear-gradient": mode = .linear
        case "radial-gradient": mode = .radial; angle = 0
        case "conic-gradient": mode = .angular; angle = 0
        default: return nil
        }
        var depth = 0, parts = [""]
        for character in value[value.index(after: open)...].dropLast() {
            if character == "(" { depth += 1 }
            if character == ")" { depth -= 1 }
            guard depth >= 0 else { return nil }
            if character == "," && depth == 0 { parts.append("") } else { parts[parts.count - 1].append(character) }
        }
        guard depth == 0 else { return nil }
        parts = parts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        if parseHeader(parts[0].lowercased()) { parts.removeFirst() }
        if angle < 0 || angle > 360 {
            angle = angle.truncatingRemainder(dividingBy: 360)
            if angle < 0 { angle += 360 }
        }
        guard parts.count >= 2 else { return nil }
        var fixed = 0
        for (i, part) in parts.enumerated() {
            var color = part
            var position: Double?
            if let space = part.lastIndex(where: \.isWhitespace) {
                let token = String(part[part.index(after: space)...])
                if token.hasSuffix("%") {
                    position = scalar(token)
                } else if mode == .angular {
                    position = degrees(token).map { $0 / 360 }
                }
                if position != nil { color = String(part[..<space]).trimmingCharacters(in: .whitespaces) }
            }
            guard DialRGBA(color) != nil else { return nil }
            if i == 0 { position = position ?? 0 }
            if i == parts.count - 1 { position = position ?? 1 }
            stops.append(.init(color, position ?? 0))
            if let end = position {
                let start = stops[fixed].position
                guard (0...1).contains(end), end >= start else { return nil }
                for j in (fixed + 1)..<max(fixed + 1, i) {
                    stops[j].position = start + (end - start) * Double(j - fixed) / Double(i - fixed)
                }
                fixed = i
            }
        }
    }

    private mutating func parseHeader(_ header: String) -> Bool {
        if mode == .linear {
            let directions = [
                "to top": 0.0, "to right": 90, "to bottom": 180, "to left": 270,
                "to top right": 45, "to bottom right": 135, "to bottom left": 225, "to top left": 315,
            ]
            guard let value = directions[header] ?? degrees(header) else { return false }
            angle = value
            return true
        }
        var words = header.split(separator: " ").map(String.init)
        if mode == .angular, words.first == "from", words.count >= 2, let d = degrees(words[1]) {
            angle = d
            words.removeFirst(2)
        } else if mode == .radial, words.first == "circle" || words.first == "ellipse" {
            ellipse = words.removeFirst() == "ellipse"
        }
        if words.isEmpty { return !header.isEmpty }
        guard words.removeFirst() == "at", (1...2).contains(words.count) else { return false }
        if words.count == 1 { words.append("center") }
        if ["top", "bottom"].contains(words[0]) || ["left", "right"].contains(words[1]) { words.reverse() }
        func coordinate(_ token: String, _ lower: String, _ upper: String) -> Double? {
            if token == lower { return 0 }
            if token == upper { return 1 }
            if token == "center" { return 0.5 }
            guard token.hasSuffix("%"), let v = scalar(token), (0...1).contains(v) else { return nil }
            return v
        }
        guard let x = coordinate(words[0], "left", "right"), let y = coordinate(words[1], "top", "bottom") else {
            return false
        }
        center = CGPoint(x: x, y: y)
        return true
    }

    public var css: String {
        func format(_ number: Double) -> String {
            number.formatted(
                .number.locale(Locale(identifier: "en_US_POSIX")).grouping(.never).precision(.fractionLength(0...4)))
        }
        let location = "at \(format(center.x * 100))% \(format(center.y * 100))%"
        let start: String
        switch mode {
        case .solid: return stops[0].color
        case .linear: start = "linear-gradient(\(format(angle))deg"
        case .radial: start = "radial-gradient(\(ellipse ? "ellipse" : "circle") \(location)"
        case .angular: start = "conic-gradient(from \(format(angle))deg \(location)"
        }
        return start + stops.map { ", \($0.color) \(format($0.position * 100))%" }.joined() + ")"
    }

    /// Sample the ramp in premultiplied sRGB. At a hard edge use the stop to its right.
    package func color(at position: Double) -> String {
        guard let i = stops.firstIndex(where: { $0.position > position }) else { return stops[stops.count - 1].color }
        if i == 0 { return stops[0].color }
        let left = stops[i - 1], right = stops[i]
        guard position != left.position, let a = DialRGBA(left.color), let b = DialRGBA(right.color) else {
            return left.color
        }
        let t = (position - left.position) / (right.position - left.position)
        let x = DialOKLCH(a).rgb(wide: false), y = DialOKLCH(b).rgb(wide: false)
        let alpha = a.alpha * (1 - t) + b.alpha * t
        let mix = alpha == 0 ? SIMD3<Double>.zero : (x * (a.alpha * (1 - t)) + y * (b.alpha * t)) / alpha
        return DialOKLCH.hex([mix.x, mix.y, mix.z], alpha: alpha)
    }

    func randomized() -> String {
        var result = self
        let colors = ["#FFB19A", "#7AD8EC", "#BDB0FB", "#FBC165", "#283568", "#DA6979"].shuffled()
        for i in stops.indices { result.stops[i].color = colors[i % colors.count] }
        result.angle = .random(in: 0...360)
        return result.css
    }
}

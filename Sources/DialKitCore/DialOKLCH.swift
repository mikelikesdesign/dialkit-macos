import Foundation

/// Keep the working color in OKLCH, including colors outside the output gamut.
/// The matrices combine the linear RGB ↔ XYZ ↔ LMS steps for each display space.
package struct DialOKLCH: Equatable {
    package enum Format: String, CaseIterable {
        case hex = "Hex", oklch = "OKLCH", p3 = "Display P3"
        package var wide: Bool { self != .hex }
    }

    package var lightness: Double
    package var chroma: Double
    package var hue: Double
    package var alpha: Double

    package init(lightness: Double, chroma: Double, hue: Double, alpha: Double = 1) {
        self.lightness = lightness
        self.chroma = chroma
        self.hue = hue
        self.alpha = alpha
    }

    package init(_ rgba: DialRGBA) {
        if let original = rgba.oklch {
            self = original
            return
        }
        func linear(_ v: Double) -> Double {
            v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
        }
        let r = linear(rgba.red), g = linear(rgba.green), b = linear(rgba.blue)
        let x, y, z: Double
        if rgba.p3 {
            x = cbrt(0.4813798527 * r + 0.4621183711 * g + 0.0565017762 * b)
            y = cbrt(0.2288319418 * r + 0.6532168194 * g + 0.1179512389 * b)
            z = cbrt(0.0839457524 * r + 0.2241652710 * g + 0.6918889767 * b)
        } else {
            x = cbrt(0.4122214695 * r + 0.5363325373 * g + 0.0514459933 * b)
            y = cbrt(0.2119034958 * r + 0.6806995507 * g + 0.1073969536 * b)
            z = cbrt(0.0883024592 * r + 0.2817188392 * g + 0.6299787017 * b)
        }
        let a = 1.9779984951 * x - 2.428592205 * y + 0.4505937099 * z
        let b2 = 0.0259040371 * x + 0.7827717662 * y - 0.808675766 * z
        let c = hypot(a, b2)
        let h = atan2(b2, a) * 180 / .pi
        self.init(lightness: 0.2104542553 * x + 0.793617785 * y - 0.0040720468 * z,
                  chroma: c < 1e-7 ? 0 : c, hue: c < 1e-7 ? 0 : (h < 0 ? h + 360 : h), alpha: rgba.alpha)
    }

    private func linearRGB(wide: Bool) -> SIMD3<Double> {
        let radians = hue * .pi / 180
        let a = chroma * cos(radians), b = chroma * sin(radians)
        func cube(_ x: Double) -> Double { x * x * x }
        let x = cube(lightness + 0.3963377774 * a + 0.2158037573 * b)
        let y = cube(lightness - 0.1055613458 * a - 0.0638541728 * b)
        let z = cube(lightness - 0.0894841775 * a - 1.291485548 * b)
        if wide {
            return SIMD3(
                3.1277689867 * x - 2.2571357956 * y + 0.1293668086 * z,
                -1.0910090474 * x + 2.4133317583 * y - 0.3223227108 * z,
                -0.0260108132 * x - 0.5080413257 * y + 1.5340521388 * z)
        }
        return SIMD3(
            4.0767416614 * x - 3.3077115906 * y + 0.2309699289 * z,
            -1.2684380041 * x + 2.6097574007 * y - 0.3413193964 * z,
            -0.0041960865 * x - 0.7034186145 * y + 1.7076147008 * z)
    }

    /// Reduce chroma only. Clamping RGB channels independently would shift hue.
    package func fitted(wide: Bool) -> Self {
        func fits(_ color: Self) -> Bool {
            let rgb = color.linearRGB(wide: wide)
            return rgb.min() >= -0.000001 && rgb.max() <= 1.000001
        }
        if chroma <= 0.5 && fits(self) { return self }
        var result = self
        var low = 0.0, high = min(chroma, 0.5)
        for _ in 0..<20 {
            result.chroma = (low + high) / 2
            if fits(result) { low = result.chroma } else { high = result.chroma }
        }
        result.chroma = low
        return result
    }

    package func maxChroma(wide: Bool) -> Double {
        guard lightness > 0, lightness < 1 else { return 0 }
        var sample = self
        sample.chroma = 0.5
        return sample.fitted(wide: wide).chroma
    }

    package func rgb(wide: Bool) -> SIMD3<Double> {
        func gamma(_ v: Double) -> Double {
            let n = abs(v)
            let channel = n <= 0.0031308 ? 12.92 * n : 1.055 * pow(n, 1 / 2.4) - 0.055
            return v < 0 ? -channel : channel
        }
        let v = linearRGB(wide: wide)
        return SIMD3(gamma(v.x), gamma(v.y), gamma(v.z))
    }

    package func css(_ format: Format) -> String {
        func number(_ n: Double, _ digits: Int = 4) -> String {
            n.formatted(.number.locale(Locale(identifier: "en_US_POSIX")).grouping(.never)
                .precision(.fractionLength(0...digits)))
        }
        let suffix = alpha < 1 ? " / \(number(alpha))" : ""
        if format == .oklch {
            return "oklch(\(number(lightness)) \(number(chroma)) \(number(hue, 2))\(suffix))"
        }
        let rgb = fitted(wide: format.wide).rgb(wide: format.wide)
        let channels = [rgb.x, rgb.y, rgb.z].map { min(1, max(0, $0)) }
        if format == .p3 {
            let components = channels.map { number($0, 5) }.joined(separator: " ")
            return "color(display-p3 \(components)\(suffix))"
        }
        return Self.hex(channels, alpha: alpha)
    }

    static func hex(_ channels: [Double], alpha: Double) -> String {
        let bytes = channels + (alpha < 1 ? [alpha] : [])
        return "#" + bytes.map { String(format: "%02X", Int((min(1, max(0, $0)) * 255).rounded())) }.joined()
    }
}

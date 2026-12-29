import DialkitmacOSCore
import SwiftUI

public extension DialFill {
    /// Render the CSS value in a SwiftUI frame or as a shape's fill.
    func style(in size: CGSize) -> AnyShapeStyle {
        let gradient = Gradient(
            stops: stops.map { .init(color: dialColor(from: $0.color) ?? .clear, location: $0.position) })
        let origin = UnitPoint(x: center.x, y: center.y)
        let w = max(1, size.width), h = max(1, size.height)
        switch mode {
        case .solid: return AnyShapeStyle(dialColor(from: stops[0].color) ?? .clear)
        case .linear:
            let radians = angle * .pi / 180
            let x = sin(radians), y = -cos(radians)
            let extent = (abs(x) * w + abs(y) * h) / 2
            return AnyShapeStyle(
                LinearGradient(
                    gradient: gradient,
                    startPoint: .init(x: 0.5 - x * extent / w, y: 0.5 - y * extent / h),
                    endPoint: .init(x: 0.5 + x * extent / w, y: 0.5 + y * extent / h)))
        case .radial:
            let x = max(center.x, 1 - center.x), y = max(center.y, 1 - center.y)
            if ellipse {
                return AnyShapeStyle(EllipticalGradient(gradient: gradient, center: origin, endRadiusFraction: hypot(x, y)))
            }
            return AnyShapeStyle(
                RadialGradient(gradient: gradient, center: origin, startRadius: 0, endRadius: hypot(w * x, h * y)))
        case .angular:
            return AnyShapeStyle(AngularGradient(gradient: gradient, center: origin, angle: .degrees(angle - 90)))
        }
    }
}

public struct DialFillPreview: View {
    private let css: String
    public init(css: String) { self.css = css }
    public var body: some View {
        GeometryReader { proxy in
            if let fill = DialFill(css) { Rectangle().fill(fill.style(in: proxy.size)) }
        }
    }
}

package func dialColor(from hex: String) -> Color? {
    guard let color = DialRGBA(hex) else { return nil }
    return Color(color.p3 ? .displayP3 : .sRGB, red: color.red, green: color.green, blue: color.blue, opacity: color.alpha)
}

import SwiftUI

struct CopyParametersIcon: View {
    var copied: Bool

    var body: some View {
        ClipboardGlyph(copied: copied)
            .stroke(style: StrokeStyle(lineWidth: 16 / 12, lineCap: .round, lineJoin: .round))
            .frame(width: 16, height: 16)
            .accessibilityHidden(true)
    }
}

private struct ClipboardGlyph: Shape {
    let copied: Bool

    func path(in rect: CGRect) -> Path {
        var path = Path()
        if copied {
            path.move(to: CGPoint(x: 5, y: 12.75))
            path.addLine(to: CGPoint(x: 10, y: 19))
            path.addLine(to: CGPoint(x: 19, y: 5))
        } else {
            path.move(to: CGPoint(x: 8, y: 6))
            path.addCurve(to: CGPoint(x: 11, y: 3), control1: CGPoint(x: 8, y: 4.34315), control2: CGPoint(x: 9.34315, y: 3))
            path.addLine(to: CGPoint(x: 13, y: 3))
            path.addCurve(to: CGPoint(x: 16, y: 6), control1: CGPoint(x: 14.6569, y: 3), control2: CGPoint(x: 16, y: 4.34315))
            path.addLine(to: CGPoint(x: 16, y: 7))
            path.addLine(to: CGPoint(x: 8, y: 7))
            path.addLine(to: CGPoint(x: 8, y: 6))
            path.closeSubpath()

            path.move(to: CGPoint(x: 16, y: 5))
            path.addLine(to: CGPoint(x: 17, y: 5))
            path.addCurve(to: CGPoint(x: 20, y: 8), control1: CGPoint(x: 18.6569, y: 5), control2: CGPoint(x: 20, y: 6.34315))
            path.addLine(to: CGPoint(x: 20, y: 18))
            path.addCurve(to: CGPoint(x: 17, y: 21), control1: CGPoint(x: 20, y: 19.6569), control2: CGPoint(x: 18.6569, y: 21))
            path.addLine(to: CGPoint(x: 7, y: 21))
            path.addCurve(to: CGPoint(x: 4, y: 18), control1: CGPoint(x: 5.34315, y: 21), control2: CGPoint(x: 4, y: 19.6569))
            path.addLine(to: CGPoint(x: 4, y: 8))
            path.addCurve(to: CGPoint(x: 7, y: 5), control1: CGPoint(x: 4, y: 6.34315), control2: CGPoint(x: 5.34315, y: 5))
            path.addLine(to: CGPoint(x: 8, y: 5))
        }
        return path.applying(CGAffineTransform(scaleX: rect.width / 24, y: rect.height / 24)
            .concatenating(CGAffineTransform(translationX: rect.minX, y: rect.minY)))
    }
}

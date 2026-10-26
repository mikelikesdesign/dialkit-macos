import Foundation
import DialkitmacOSProtocol
#if canImport(UIKit)
import UIKit
#elseif canImport(AppKit)
import AppKit
#endif

/// Captures only the connected application's content, without screen-recording permission.
@MainActor
enum DialVersionCapture {
    static var desktopFrame: DialKitCaptureFrame? {
        #if canImport(AppKit)
        guard let app = NSApp,
              let window = app.keyWindow ?? app.mainWindow ?? app.windows.first(where: { $0.isVisible && $0.canBecomeMain }),
              let view = window.contentView else { return nil }
        let rect = window.convertToScreen(view.convert(view.bounds, to: nil))
        return .init(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height)
        #else
        return nil
        #endif
    }

    static func capture() -> Data? {
        #if canImport(UIKit)
        let windows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .filter { $0.activationState == .foregroundActive }
            .flatMap(\.windows)
        guard let window = windows.first(where: { $0.isKeyWindow }) ?? windows.first(where: { !$0.isHidden }),
              window.bounds.width > 0, window.bounds.height > 0 else { return nil }
        window.layoutIfNeeded()
        let scale = min(1, 720 / max(window.bounds.width, window.bounds.height))
        let size = CGSize(width: window.bounds.width * scale, height: window.bounds.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { context in
            context.cgContext.scaleBy(x: scale, y: scale)
            window.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
        }
        return image.jpegData(compressionQuality: 0.72).flatMap { $0.count <= 256 * 1024 ? $0 : nil }
        #elseif canImport(AppKit)
        guard let app = NSApp,
              let window = app.keyWindow ?? app.mainWindow ?? app.windows.first(where: { $0.isVisible && $0.canBecomeMain }),
              let view = window.contentView, view.bounds.width > 0, view.bounds.height > 0,
              let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.layoutSubtreeIfNeeded()
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let scale = min(1, 720 / max(view.bounds.width, view.bounds.height))
        let size = NSSize(width: view.bounds.width * scale, height: view.bounds.height * scale)
        guard let resized = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width),
            pixelsHigh: Int(size.height), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
            isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: resized) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        NSColor.windowBackgroundColor.setFill()
        NSRect(origin: .zero, size: size).fill()
        bitmap.draw(in: NSRect(origin: .zero, size: size))
        NSGraphicsContext.restoreGraphicsState()
        return resized.representation(using: .jpeg, properties: [.compressionFactor: 0.72])
            .flatMap { $0.count <= 256 * 1024 ? $0 : nil }
        #else
        return nil
        #endif
    }
}

import AppKit
import ScreenCaptureKit

enum HandsScreenCapture {
    static func capturePNG(maxWidth: Int = 1440) async -> Data? {
        guard CGPreflightScreenCaptureAccess(), maxWidth > 0 else { return nil }
        if #available(macOS 14.0, *) {
            if let data = await captureWithScreenshotManager(maxWidth: maxWidth) { return data }
        }
        return captureScreenPNG(maxWidth: maxWidth)
    }

    @available(macOS 14.0, *)
    private static func captureWithScreenshotManager(maxWidth: Int) async -> Data? {
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
            guard let display = content.displays.first else { return nil }
            let filter = SCContentFilter(display: display, excludingWindows: [])
            let config = SCStreamConfiguration()
            let scale = Double(display.width) > Double(maxWidth) ? Double(maxWidth) / Double(display.width) : 1
            config.width = max(1, Int(Double(display.width) * scale))
            config.height = max(1, Int(Double(display.height) * scale))
            config.showsCursor = true
            let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            let rep = NSBitmapImageRep(cgImage: image)
            return rep.representation(using: .png, properties: [:])
        } catch {
            return nil
        }
    }
}

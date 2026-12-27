import AppKit

enum ScreenRecordingAccess {
    static let deniedMessage = "Enable Screen Recording for Ghostbar in System Settings → Privacy & Security, then try again"

    @discardableResult
    static func requestIfNeeded() -> Bool {
        if CGPreflightScreenCaptureAccess() { return true }
        CGRequestScreenCaptureAccess()
        return CGPreflightScreenCaptureAccess()
    }
}

func captureScreenBase64(maxWidth: Int = 1440) -> String? {
    captureScreenPNG(maxWidth: maxWidth)?.base64EncodedString()
}

func captureScreenPNG(maxWidth: Int = 1440) -> Data? {
    // macOS can return wallpaper without permission, rather than a nil image.
    guard CGPreflightScreenCaptureAccess(), maxWidth > 0 else { return nil }
    let cg = CGWindowListCreateImage(.infinite, .optionOnScreenOnly, kCGNullWindowID, .bestResolution)
    guard let cg = cg else { return nil }
    let w = cg.width, h = cg.height
    let scale = w > maxWidth ? Double(maxWidth) / Double(w) : 1.0
    let tw = max(1, Int(Double(w) * scale)), th = max(1, Int(Double(h) * scale))
    guard let ctx = CGContext(data: nil, width: tw, height: th, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
    ctx.draw(cg, in: CGRect(x: 0, y: 0, width: tw, height: th))
    guard let resized = ctx.makeImage() else { return nil }
    let rep = NSBitmapImageRep(cgImage: resized)
    guard let png = rep.representation(using: .png, properties: [:]) else { return nil }
    return png
}

import Foundation

enum NotchHoverLayout {
    static let idleWidth = 28.0
    static let lineHeight = 3.0
    static let hoverPadding = 12.0

    static func lineWidth(hovering: Bool, notchWidth: Double) -> Double {
        hovering ? max(notchWidth, 168) : idleWidth
    }

    static func isNearNotch(mouseX: Double, mouseY: Double, screen: RectD, notchWidth: Double, proximity: Double) -> Bool {
        let centerX = screen.midX
        let top = screen.maxY
        let half = max(notchWidth, 160) / 2 + proximity
        return abs(mouseX - centerX) <= half && mouseY >= top - proximity && mouseY <= top + 8
    }
}

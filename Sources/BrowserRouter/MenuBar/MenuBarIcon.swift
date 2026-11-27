import AppKit

/// The menu-bar icon: the app icon's branch glyph, without its coloured square, as a template
/// image. macOS tints it for light and dark menu bars and highlights it while the menu is open.
enum MenuBarIcon {
    @MainActor static let image: NSImage = {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
            let path = glyph()
            // The glyph's extent on the 1024 canvas, including the stroke's round caps.
            let bounds = CGRect(x: 325, y: 250, width: 375, height: 530)
                .insetBy(dx: -glyphLineWidth / 2, dy: -glyphLineWidth / 2)
            let scale = min(rect.width / bounds.width, rect.height / bounds.height)
            var transform = AffineTransform(translationByX: rect.midX, byY: rect.midY)
            transform.scale(scale)
            transform.translate(x: -bounds.midX, y: -bounds.midY)
            path.transform(using: transform)
            path.lineWidth = glyphLineWidth * scale
            NSColor.black.setStroke()
            path.stroke()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Browser Router"
        return image
    }()

    private static let glyphLineWidth: CGFloat = 64

    /// The same path as `branchGlyph()` in scripts/make-icon.swift (1024 × 1024 canvas, origin
    /// bottom-left). Keep the two in sync.
    private static func glyph() -> NSBezierPath {
        let path = NSBezierPath()
        path.lineCapStyle = .round
        path.lineJoinStyle = .round
        // Stem rising from the bottom centre, continuing straight up to the first arrowhead.
        path.move(to: NSPoint(x: 420, y: 250))
        path.line(to: NSPoint(x: 420, y: 780))
        // Up arrowhead.
        path.move(to: NSPoint(x: 325, y: 685))
        path.line(to: NSPoint(x: 420, y: 780))
        path.line(to: NSPoint(x: 515, y: 685))
        // Branch splitting off the stem and curving up-right (ends at 45°).
        path.move(to: NSPoint(x: 420, y: 380))
        path.curve(to: NSPoint(x: 700, y: 600), controlPoint1: NSPoint(x: 420, y: 490), controlPoint2: NSPoint(x: 600, y: 500))
        // Up-right arrowhead.
        path.move(to: NSPoint(x: 580, y: 600))
        path.line(to: NSPoint(x: 700, y: 600))
        path.line(to: NSPoint(x: 700, y: 480))
        return path
    }
}

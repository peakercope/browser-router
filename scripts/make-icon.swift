// Renders the Browser Router app icon as a macOS .iconset.
// Development-time only; not part of any target. Deterministic: no randomness, no dates.
//
// Usage: swift scripts/make-icon.swift build/AppIcon.iconset
//        iconutil -c icns build/AppIcon.iconset -o Resources/AppIcon.icns
//
// Design: an 824 × 824 rounded square (continuous-corner approximation, radius ≈ 185) centred
// on a 1024 × 1024 canvas with a soft drop shadow, filled with a vertical blue-to-teal gradient
// (#2F6BFF → #14B8A6). On top, a white branch glyph drawn as an original path: one stroke rising
// from the bottom centre that splits into two arrowheads, one going up and one up-right.
// The SF Symbol is not used (its license doesn't allow symbols in app icons).
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let canvas = 1024
let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

func color(_ hex: UInt32, alpha: CGFloat = 1) -> CGColor {
    CGColor(
        colorSpace: sRGB,
        components: [CGFloat((hex >> 16) & 0xFF) / 255, CGFloat((hex >> 8) & 0xFF) / 255, CGFloat(hex & 0xFF) / 255, alpha])!
}

/// A rounded square whose corners are single cubic curves that start `1.528 × radius` from each
/// corner, an approximation of Apple's continuous ("squircle") corners. The control distance
/// makes each corner's midpoint match a circular corner of the same radius.
func continuousRoundedSquare(_ rect: CGRect, radius r: CGFloat) -> CGPath {
    let a = 1.528 * r
    let c = (8 * r * (1 - 1 / 2.0.squareRoot()) - a) / 3
    let (minX, minY, maxX, maxY) = (rect.minX, rect.minY, rect.maxX, rect.maxY)
    let path = CGMutablePath()
    path.move(to: CGPoint(x: minX + a, y: minY))
    path.addLine(to: CGPoint(x: maxX - a, y: minY))
    path.addCurve(to: CGPoint(x: maxX, y: minY + a),
                  control1: CGPoint(x: maxX - c, y: minY), control2: CGPoint(x: maxX, y: minY + c))
    path.addLine(to: CGPoint(x: maxX, y: maxY - a))
    path.addCurve(to: CGPoint(x: maxX - a, y: maxY),
                  control1: CGPoint(x: maxX, y: maxY - c), control2: CGPoint(x: maxX - c, y: maxY))
    path.addLine(to: CGPoint(x: minX + a, y: maxY))
    path.addCurve(to: CGPoint(x: minX, y: maxY - a),
                  control1: CGPoint(x: minX + c, y: maxY), control2: CGPoint(x: minX, y: maxY - c))
    path.addLine(to: CGPoint(x: minX, y: minY + a))
    path.addCurve(to: CGPoint(x: minX + a, y: minY),
                  control1: CGPoint(x: minX, y: minY + c), control2: CGPoint(x: minX + c, y: minY))
    path.closeSubpath()
    return path
}

/// The branch glyph, in canvas coordinates (origin bottom-left). The menu-bar icon draws the
/// same path (Sources/BrowserRouter/MenuBar/MenuBarIcon.swift); keep the two in sync.
func branchGlyph() -> CGPath {
    let path = CGMutablePath()
    // Stem rising from the bottom centre, continuing straight up to the first arrowhead.
    path.move(to: CGPoint(x: 420, y: 250))
    path.addLine(to: CGPoint(x: 420, y: 780))
    // Up arrowhead.
    path.move(to: CGPoint(x: 325, y: 685))
    path.addLine(to: CGPoint(x: 420, y: 780))
    path.addLine(to: CGPoint(x: 515, y: 685))
    // Branch splitting off the stem and curving up-right (ends at 45°).
    path.move(to: CGPoint(x: 420, y: 380))
    path.addCurve(to: CGPoint(x: 700, y: 600), control1: CGPoint(x: 420, y: 490), control2: CGPoint(x: 600, y: 500))
    // Up-right arrowhead.
    path.move(to: CGPoint(x: 580, y: 600))
    path.addLine(to: CGPoint(x: 700, y: 600))
    path.addLine(to: CGPoint(x: 700, y: 480))
    return path
}

func renderMaster() -> CGImage {
    let context = CGContext(
        data: nil, width: canvas, height: canvas, bitsPerComponent: 8, bytesPerRow: 0, space: sRGB,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let square = CGRect(x: 100, y: 100, width: 824, height: 824)
    let shape = continuousRoundedSquare(square, radius: 185)

    // Soft drop shadow under the shape.
    context.saveGState()
    context.setShadow(offset: CGSize(width: 0, height: -10), blur: 20, color: color(0x000000, alpha: 0.3))
    context.addPath(shape)
    context.setFillColor(color(0x2F6BFF))
    context.fillPath()
    context.restoreGState()

    // Vertical gradient: blue at the top, teal at the bottom.
    context.saveGState()
    context.addPath(shape)
    context.clip()
    let gradient = CGGradient(colorsSpace: sRGB, colors: [color(0x2F6BFF), color(0x14B8A6)] as CFArray, locations: [0, 1])!
    context.drawLinearGradient(
        gradient, start: CGPoint(x: 512, y: square.maxY), end: CGPoint(x: 512, y: square.minY), options: [])
    context.restoreGState()

    // White glyph.
    context.addPath(branchGlyph())
    context.setStrokeColor(color(0xFFFFFF))
    context.setLineWidth(64)
    context.setLineCap(.round)
    context.setLineJoin(.round)
    context.strokePath()

    return context.makeImage()!
}

func scaled(_ image: CGImage, to pixels: Int) -> CGImage {
    let context = CGContext(
        data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: sRGB,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.interpolationQuality = .high
    context.draw(image, in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
    return context.makeImage()!
}

func writePNG(_ image: CGImage, to url: URL) {
    guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else {
        fatalError("Can't create \(url.path)")
    }
    CGImageDestinationAddImage(destination, image, nil)
    guard CGImageDestinationFinalize(destination) else { fatalError("Can't write \(url.path)") }
}

guard CommandLine.arguments.count == 2 else {
    FileHandle.standardError.write(Data("Usage: swift scripts/make-icon.swift <out.iconset>\n".utf8))
    exit(2)
}
let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try? FileManager.default.removeItem(at: output)
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

let master = renderMaster()
// The 10 standard iconset entries: 16, 32, 128, 256 and 512 pt at @1x and @2x.
for points in [16, 32, 128, 256, 512] {
    writePNG(scaled(master, to: points), to: output.appendingPathComponent("icon_\(points)x\(points).png"))
    writePNG(scaled(master, to: points * 2), to: output.appendingPathComponent("icon_\(points)x\(points)@2x.png"))
}
print("Wrote \(output.path)")

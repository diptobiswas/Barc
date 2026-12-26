import AppKit
import CoreText

// Finder draws the two draggable icons and their labels over this artwork.
let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
let build = CommandLine.arguments[2]
let ink = 0x161511, paper = 0xFAF8EF, vermilion = 0xF33417, blue = 0x2221CB
func color(_ h: Int) -> CGColor {
    CGColor(srgbRed: CGFloat(h >> 16)/255, green: CGFloat(h >> 8 & 255)/255,
            blue: CGFloat(h & 255)/255, alpha: 1)
}

for scale in [1, 2] {
    let c = CGContext(data: nil, width: 680 * scale, height: 428 * scale,
                      bitsPerComponent: 8, bytesPerRow: 0,
                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.scaleBy(x: CGFloat(scale), y: CGFloat(scale))
    func label(_ s: String, _ x: CGFloat, _ baseline: CGFloat, _ font: NSFont,
               _ hex: Int, _ tracking: CGFloat = 0) {
        let str = NSAttributedString(string: s, attributes: [
            .font: font, .foregroundColor: NSColor(cgColor: color(hex))!, .kern: tracking
        ])
        c.textMatrix = .identity
        c.textPosition = CGPoint(x: x, y: 428 - baseline)
        CTLineDraw(CTLineCreateWithAttributedString(str), c)
    }

    c.setFillColor(color(paper))
    c.fill(CGRect(x: 0, y: 0, width: 680, height: 428))
    c.saveGState()
    c.translateBy(x: 598, y: 376)
    c.setStrokeColor(color(vermilion))
    c.setLineWidth(1.6)
    for i in 0..<48 {
        let a = Double(i) * .pi / 24
        c.saveGState()
        c.rotate(by: a)
        c.translateBy(x: 13, y: 0)
        c.rotate(by: -0.37 * a)
        c.strokeEllipse(in: CGRect(x: -72, y: -30, width: 144, height: 60))
        c.restoreGState()
    }
    c.setFillColor(color(ink))
    c.fillEllipse(in: CGRect(x: -13, y: -13, width: 26, height: 26))
    c.restoreGState()
    label("Barc", 32, 70, .systemFont(ofSize: 58, weight: .bold), ink, -2.5)
    label("PRE-ALPHA  /  BUILD " + build, 180, 65,
          .monospacedSystemFont(ofSize: 13, weight: .medium), blue)
    label("Drag Barc to Applications.", 35, 109,
          .systemFont(ofSize: 22, weight: .medium), ink, -0.6)

    c.setStrokeColor(color(ink))
    c.setLineWidth(4)
    c.setLineCap(.round)
    c.setLineJoin(.round)
    c.move(to: CGPoint(x: 298, y: 211))
    c.addLine(to: CGPoint(x: 381, y: 211))
    c.move(to: CGPoint(x: 367, y: 225))
    c.addLine(to: CGPoint(x: 381, y: 211))
    c.addLine(to: CGPoint(x: 367, y: 197))
    c.strokePath()

    c.setFillColor(color(ink))
    c.fill(CGRect(x: 0, y: 0, width: 680, height: 84))
    label("Use trusted test pages only.", 36, 379,
          .systemFont(ofSize: 18, weight: .semibold), paper, -0.35)
    label("This preview is unnotarized and has no renderer sandbox. Avoid logins.", 36, 404,
          .systemFont(ofSize: 15, weight: .medium), paper, -0.18)
    let name = scale == 1 ? "Backdrop.png" : "Backdrop@2x.png"
    let rep = NSBitmapImageRep(cgImage: c.makeImage()!)
    rep.size = NSSize(width: 680, height: 428)
    try rep.representation(using: .png, properties: [:])!.write(to: output.appendingPathComponent(name))
}

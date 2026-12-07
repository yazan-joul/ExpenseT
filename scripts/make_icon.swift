import AppKit
import CoreGraphics
import CoreText

// Renders ExpenseT's 1024×1024 app icon. Usage: swift scripts/make_icon.swift App/Assets.xcassets/AppIcon.appiconset/icon-1024.png
let size: CGFloat = 1024
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "icon-1024.png"

func rgb(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}

let cs = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8, bytesPerRow: 0,
                    space: cs, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
// Flip so y grows downward like a design tool.
ctx.translateBy(x: 0, y: size)
ctx.scaleBy(x: 1, y: -1)

// 1. Background: indigo → violet → peach diagonal.
let bg = CGGradient(colorsSpace: cs, colors: [rgb(0x3B2A8F), rgb(0x7C4DFF), rgb(0xFF8A65)] as CFArray,
                    locations: [0, 0.55, 1])!
ctx.drawLinearGradient(bg, start: CGPoint(x: 0, y: 0), end: CGPoint(x: size, y: size), options: [])

// 2. Soft glows (like the app background).
func glow(_ c: CGPoint, _ r: CGFloat, _ color: UInt32, _ a: CGFloat) {
    let g = CGGradient(colorsSpace: cs, colors: [rgb(color, a), rgb(color, 0)] as CFArray, locations: [0, 1])!
    ctx.drawRadialGradient(g, startCenter: c, startRadius: 0, endCenter: c, endRadius: r, options: [])
}
glow(CGPoint(x: 230, y: 180), 520, 0xFFFFFF, 0.28)
glow(CGPoint(x: 900, y: 880), 480, 0xFFC38A, 0.45)
glow(CGPoint(x: 120, y: 930), 420, 0x2DD4BF, 0.30)

let center = CGPoint(x: size / 2, y: size / 2 + 8)

// 3. Frosted disc with a soft shadow and a light rim.
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: 26), blur: 60, color: rgb(0x1E1250, 0.45))
ctx.setFillColor(rgb(0xFFFFFF, 0.20))
ctx.fillEllipse(in: CGRect(x: center.x - 352, y: center.y - 352, width: 704, height: 704))
ctx.restoreGState()
let rim = CGGradient(colorsSpace: cs, colors: [rgb(0xFFFFFF, 0.75), rgb(0xFFFFFF, 0.10)] as CFArray, locations: [0, 1])!
ctx.saveGState()
ctx.addEllipse(in: CGRect(x: center.x - 352, y: center.y - 352, width: 704, height: 704))
ctx.setLineWidth(5)
ctx.replacePathWithStrokedPath()
ctx.clip()
ctx.drawLinearGradient(rim, start: CGPoint(x: 200, y: 160), end: CGPoint(x: 820, y: 860), options: [])
ctx.restoreGState()

// 4. Category ring: rounded segments with small gaps, starting at 12 o'clock.
let ringR: CGFloat = 262, ringW: CGFloat = 86
let segments: [(Double, UInt32)] = [(0.34, 0x2DD4BF), (0.24, 0xFFD166), (0.18, 0xFF6FB5), (0.24, 0xFFFFFF)]
// Each round cap reaches ringW/2 past the arc's end, so trim that angle plus a visible gap.
let gap = Double(ringW / 2 / ringR) + 0.03
var start = -Double.pi / 2
for (fraction, color) in segments {
    let sweep = fraction * 2 * .pi
    let a0 = start + gap, a1 = start + sweep - gap
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: 22, color: rgb(color, 0.55))
    ctx.setStrokeColor(rgb(color))
    ctx.setLineWidth(ringW)
    ctx.setLineCap(.round)
    ctx.addArc(center: center, radius: ringR, startAngle: CGFloat(a0), endAngle: CGFloat(a1), clockwise: false)
    ctx.strokePath()
    ctx.restoreGState()
    start += sweep
}

// 5. ₪ in the middle, rounded heavy type.
let base = NSFont.systemFont(ofSize: 300, weight: .heavy)
let rounded = base.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: 300) } ?? base
let attr = NSAttributedString(string: "₪", attributes: [.font: rounded, .foregroundColor: NSColor.white])
let line = CTLineCreateWithAttributedString(attr)
let bounds = CTLineGetImageBounds(line, ctx)
ctx.saveGState()
ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1) // undo the flip for text
ctx.setShadow(offset: CGSize(width: 0, height: 10), blur: 24, color: rgb(0x24135F, 0.40))
ctx.textPosition = CGPoint(x: center.x - bounds.midX, y: center.y + bounds.midY)
CTLineDraw(line, ctx)
ctx.restoreGState()

// Save.
let image = ctx.makeImage()!
let rep = NSBitmapImageRep(cgImage: image)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
print("wrote \(out)")

import AppKit
import CoreGraphics

let size = 1024
let colorSpace = CGColorSpaceCreateDeviceRGB()
guard let ctx = CGContext(
    data: nil,
    width: size,
    height: size,
    bitsPerComponent: 8,
    bytesPerRow: size * 4,
    space: colorSpace,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
) else { fatalError("Could not create CGContext") }

// Clear to 100% transparent
ctx.clear(CGRect(x: 0, y: 0, width: size, height: size))

// Flip coordinate system to top-left origin so drawing matches SVG coordinates
ctx.translateBy(x: 0, y: CGFloat(size))
ctx.scaleBy(x: 1, y: -1)

func color(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(colorSpace: colorSpace, components: [r/255.0, g/255.0, b/255.0, a])!
}

// 1. macOS squircle background (inset 100px per Apple HIG macOS icon grid)
let squircleRect = CGRect(x: 100, y: 100, width: 824, height: 824)
let squirclePath = CGPath(roundedRect: squircleRect, cornerWidth: 185, cornerHeight: 185, transform: nil)

ctx.saveGState()
ctx.addPath(squirclePath)
ctx.clip()
let bgGrad = CGGradient(
    colorsSpace: colorSpace,
    colors: [color(34, 122, 184), color(14, 74, 123), color(7, 38, 72)] as CFArray,
    locations: [0.0, 0.55, 1.0]
)!
ctx.drawLinearGradient(bgGrad, start: CGPoint(x: 100, y: 100), end: CGPoint(x: 924, y: 924), options: [])
ctx.restoreGState()

// Subtle inner rim highlight
ctx.saveGState()
ctx.addPath(squirclePath)
ctx.setStrokeColor(color(255, 255, 255, 0.16))
ctx.setLineWidth(5)
ctx.strokePath()
ctx.restoreGState()

// 2. Bookmark ribbon with soft drop shadow
let ribbon = CGMutablePath()
ribbon.move(to: CGPoint(x: 344, y: 236))
ribbon.addLine(to: CGPoint(x: 680, y: 236))
ribbon.addQuadCurve(to: CGPoint(x: 720, y: 276), control: CGPoint(x: 720, y: 236))
ribbon.addLine(to: CGPoint(x: 720, y: 758))
ribbon.addQuadCurve(to: CGPoint(x: 686, y: 778), control: CGPoint(x: 720, y: 786))
ribbon.addLine(to: CGPoint(x: 512, y: 662))
ribbon.addLine(to: CGPoint(x: 338, y: 778))
ribbon.addQuadCurve(to: CGPoint(x: 304, y: 758), control: CGPoint(x: 304, y: 786))
ribbon.addLine(to: CGPoint(x: 304, y: 276))
ribbon.addQuadCurve(to: CGPoint(x: 344, y: 236), control: CGPoint(x: 304, y: 236))
ribbon.closeSubpath()

ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -18), blur: 32, color: color(2, 18, 36, 0.42))
ctx.addPath(ribbon)
ctx.setFillColor(color(255, 255, 255, 1))
ctx.fillPath()
ctx.restoreGState()

// Subtle gradient inside ribbon
ctx.saveGState()
ctx.addPath(ribbon)
ctx.clip()
let ribGrad = CGGradient(
    colorsSpace: colorSpace,
    colors: [color(255, 255, 255), color(226, 241, 255)] as CFArray,
    locations: [0.0, 1.0]
)!
ctx.drawLinearGradient(ribGrad, start: CGPoint(x: 512, y: 236), end: CGPoint(x: 512, y: 780), options: [])

// 3. Twin tide waves inside ribbon
let wave1 = CGMutablePath()
wave1.move(to: CGPoint(x: 348, y: 458))
wave1.addCurve(to: CGPoint(x: 512, y: 458), control1: CGPoint(x: 404, y: 408), control2: CGPoint(x: 456, y: 408))
wave1.addCurve(to: CGPoint(x: 676, y: 458), control1: CGPoint(x: 568, y: 508), control2: CGPoint(x: 620, y: 508))
ctx.addPath(wave1)
ctx.setStrokeColor(color(34, 166, 201, 0.95))
ctx.setLineWidth(42)
ctx.setLineCap(.round)
ctx.strokePath()

let wave2 = CGMutablePath()
wave2.move(to: CGPoint(x: 348, y: 552))
wave2.addCurve(to: CGPoint(x: 512, y: 552), control1: CGPoint(x: 404, y: 502), control2: CGPoint(x: 456, y: 502))
wave2.addCurve(to: CGPoint(x: 676, y: 552), control1: CGPoint(x: 568, y: 602), control2: CGPoint(x: 620, y: 602))
ctx.addPath(wave2)
ctx.setStrokeColor(color(14, 74, 123, 0.28))
ctx.setLineWidth(30)
ctx.setLineCap(.round)
ctx.strokePath()
ctx.restoreGState()

guard let cgImg = ctx.makeImage() else { fatalError("Could not make CGImage") }
let rep = NSBitmapImageRep(cgImage: cgImg)
guard let pngData = rep.representation(using: .png, properties: [:]) else { fatalError("PNG failed") }
let outPath = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "tidemarks_1024.png"
try pngData.write(to: URL(fileURLWithPath: outPath))
print("Rendered transparent icon -> \(outPath)")

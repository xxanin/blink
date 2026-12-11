// Usage: swift scripts/make-icon.swift Resources/AppIcon.icns [preview.png]
import AppKit

let args = CommandLine.arguments
let out = args.count > 1 ? args[1] : "Resources/AppIcon.icns"
let preview = args.count > 2 ? args[2] : nil

struct CurveSegment {
    let to: CGPoint
    var control1: CGPoint? = nil
    var control2: CGPoint? = nil
}

struct GradientStop {
    let location: CGFloat
    let color: CGColor

    init(_ location: CGFloat, _ color: CGColor) {
        self.location = location
        self.color = color
    }
}

let bezierSteps = 64
let squircleRadiusFraction: CGFloat = 0.225

// Apple's continuous corner: one quarter from the UIKit corner curve, mirrored into the other three.
func squircle(in rect: CGRect, radiusFraction: CGFloat = squircleRadiusFraction) -> CGPath {
    let quarter = squircleQuarter(halfWidth: rect.width / 2, halfHeight: rect.height / 2,
                                  radius: rect.width * radiusFraction)
    let bottomRight = quarter.reversed().map { CGPoint(x: $0.x, y: -$0.y) }
    let bottomLeft = quarter.map { CGPoint(x: -$0.x, y: -$0.y) }
    let topLeft = quarter.reversed().map { CGPoint(x: -$0.x, y: $0.y) }
    let path = CGMutablePath()
    path.addLines(between: (quarter + bottomRight + bottomLeft + topLeft)
        .map { CGPoint(x: rect.midX + $0.x, y: rect.midY + $0.y) })
    path.closeSubpath()
    return path
}

func squircleQuarter(halfWidth a: CGFloat, halfHeight b: CGFloat, radius k: CGFloat) -> [CGPoint] {
    let segments = [
        CurveSegment(to: CGPoint(x: a - 1.52866471 * k, y: b)),
        CurveSegment(to: CGPoint(x: a - 0.66993427 * k, y: b - 0.0644019 * k),
                     control1: CGPoint(x: a - 1.08849323 * k, y: b), control2: CGPoint(x: a - 0.86840689 * k, y: b)),
        CurveSegment(to: CGPoint(x: a - 0.63149399 * k, y: b - 0.07491139 * k)),
        CurveSegment(to: CGPoint(x: a - 0.07491139 * k, y: b - 0.63149399 * k),
                     control1: CGPoint(x: a - 0.37282383 * k, y: b - 0.16905956 * k),
                     control2: CGPoint(x: a - 0.16905956 * k, y: b - 0.37282383 * k)),
        CurveSegment(to: CGPoint(x: a - 0.0644019 * k, y: b - 0.66993427 * k)),
        CurveSegment(to: CGPoint(x: a, y: b - 1.52866471 * k),
                     control1: CGPoint(x: a, y: b - 0.86840689 * k), control2: CGPoint(x: a, y: b - 1.08849323 * k)),
        CurveSegment(to: CGPoint(x: a, y: 0)),
    ]
    var points = [CGPoint(x: 0, y: b)]
    for segment in segments {
        let start = points.last!
        if let c1 = segment.control1, let c2 = segment.control2 {
            points += cubicPoints(from: start, c1, c2, to: segment.to)
        } else {
            points.append(segment.to)
        }
    }
    return points
}

func cubicPoints(from p0: CGPoint, _ c1: CGPoint, _ c2: CGPoint, to p3: CGPoint) -> [CGPoint] {
    (1...bezierSteps).map { i in
        let t = CGFloat(i) / CGFloat(bezierSteps), u = 1 - t
        let x = u*u*u*p0.x + 3*u*u*t*c1.x + 3*u*t*t*c2.x + t*t*t*p3.x
        let y = u*u*u*p0.y + 3*u*u*t*c1.y + 3*u*t*t*c2.y + t*t*t*p3.y
        return CGPoint(x: x, y: y)
    }
}

func lens(center c: CGPoint, width w: CGFloat, height h: CGFloat) -> CGPath {
    let p = CGMutablePath()
    let left = CGPoint(x: c.x - w / 2, y: c.y), right = CGPoint(x: c.x + w / 2, y: c.y)
    p.move(to: left)
    p.addQuadCurve(to: right, control: CGPoint(x: c.x, y: c.y + h))
    p.addQuadCurve(to: left, control: CGPoint(x: c.x, y: c.y - h))
    p.closeSubpath()
    return p
}

// Seeded so the grain, and so the .icns, is identical on every build.
struct SplitMix64: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

func gradient(_ stops: [GradientStop]) -> CGGradient {
    CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
               colors: stops.map(\.color) as CFArray, locations: stops.map(\.location))!
}

func linear(_ ctx: CGContext, _ stops: [GradientStop], from: CGPoint, to: CGPoint) {
    ctx.drawLinearGradient(gradient(stops), start: from, end: to,
                           options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
}

func radial(_ ctx: CGContext, _ stops: [GradientStop], center: CGPoint, radius: CGFloat) {
    ctx.drawRadialGradient(gradient(stops), startCenter: center, startRadius: 0, endCenter: center,
                           endRadius: radius, options: [])
}

let minGrainSize = 128
let minHorizonSize = 64
let grainDensityDivisor = 14

// macOS icon grid: an 824/1024 body leaves room for the drop shadow.
func iconBody(size s: CGFloat) -> CGRect {
    CGRect(x: s * 0.0977, y: s * 0.0977 + s * 0.008, width: s * 0.8047, height: s * 0.8047)
}

// A thicker slit at small sizes so it still reads in Finder lists and the menu bar.
func smallSizeSlitHeight(_ s: CGFloat) -> CGFloat {
    if s <= 32 { return s * 0.11 }
    if s <= 64 { return s * 0.075 }
    if s <= 128 { return s * 0.055 }
    return 0
}

func drawDropShadow(_ ctx: CGContext, _ shape: CGPath, size s: CGFloat) {
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.012), blur: s * 0.03, color: color(0x000000, 0.45))
    ctx.addPath(shape)
    ctx.setFillColor(color(0x0B0C0E))
    ctx.fillPath()
    ctx.restoreGState()
}

func drawGraphite(_ ctx: CGContext, _ body: CGRect) {
    linear(ctx, [GradientStop(0, color(0x2A2C31)), GradientStop(0.55, color(0x17181C)), GradientStop(1, color(0x0C0D10))],
           from: CGPoint(x: body.midX, y: body.maxY), to: CGPoint(x: body.midX, y: body.minY))
}

func drawGrain(_ ctx: CGContext, _ body: CGRect, pixels px: Int) {
    var rng = SplitMix64(state: UInt64(px))
    let dot = max(1, CGFloat(px) / 512)
    for _ in 0..<(px * px / grainDensityDivisor) {
        let x = CGFloat.random(in: body.minX...body.maxX, using: &rng)
        let y = CGFloat.random(in: body.minY...body.maxY, using: &rng)
        ctx.setFillColor(Bool.random(using: &rng) ? color(0xFFFFFF, 0.018) : color(0x000000, 0.035))
        ctx.fill(CGRect(x: x, y: y, width: dot, height: dot))
    }
}

func drawBloom(_ ctx: CGContext, center c: CGPoint, slitWidth w: CGFloat) {
    ctx.saveGState()
    ctx.translateBy(x: c.x, y: c.y)
    ctx.scaleBy(x: 1, y: 0.32)
    radial(ctx, [GradientStop(0, color(0xFFB65C, 0.42)), GradientStop(0.45, color(0xFF8A3D, 0.12)),
                 GradientStop(1, color(0xFF7A30, 0))],
           center: .zero, radius: w * 0.62)
    ctx.restoreGState()
}

func drawHorizon(_ ctx: CGContext, _ body: CGRect, center c: CGPoint, slitWidth w: CGFloat, size s: CGFloat) {
    ctx.saveGState()
    let lineHeight = max(1, s * 0.0028)
    ctx.clip(to: CGRect(x: body.minX, y: c.y - lineHeight / 2, width: body.width, height: lineHeight))
    linear(ctx, [GradientStop(0, color(0xFFD9A8, 0)), GradientStop(0.5, color(0xFFE3BD, 0.55)),
                 GradientStop(1, color(0xFFD9A8, 0))],
           from: CGPoint(x: c.x - w * 0.78, y: c.y), to: CGPoint(x: c.x + w * 0.78, y: c.y))
    ctx.restoreGState()
}

func drawSlit(_ ctx: CGContext, _ slit: CGPath, center c: CGPoint, slitWidth w: CGFloat, size s: CGFloat) {
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: s * 0.035, color: color(0xFFA24A, 0.9))
    ctx.addPath(slit)
    ctx.setFillColor(color(0xFFC27A))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(slit)
    ctx.clip()
    linear(ctx, [GradientStop(0, color(0xFF9A3C)), GradientStop(0.3, color(0xFFD7A0)), GradientStop(0.5, color(0xFFF8EE)),
                 GradientStop(0.7, color(0xFFD7A0)), GradientStop(1, color(0xFF9A3C))],
           from: CGPoint(x: c.x - w / 2, y: c.y), to: CGPoint(x: c.x + w / 2, y: c.y))
    ctx.restoreGState()
}

func drawRim(_ ctx: CGContext, _ shape: CGPath, _ body: CGRect, size s: CGFloat) {
    ctx.addPath(shape)
    ctx.setLineWidth(max(1, s * 0.006))
    ctx.replacePathWithStrokedPath()
    ctx.clip()
    linear(ctx, [GradientStop(0, color(0xFFFFFF, 0.22)), GradientStop(0.35, color(0xFFFFFF, 0.04)),
                 GradientStop(1, color(0x000000, 0.4))],
           from: CGPoint(x: body.midX, y: body.maxY), to: CGPoint(x: body.midX, y: body.minY))
}

func render(_ px: Int) -> Data {
    let s = CGFloat(px)
    let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.interpolationQuality = .high

    let body = iconBody(size: s)
    let shape = squircle(in: body)
    drawDropShadow(ctx, shape, size: s)

    ctx.saveGState()
    ctx.addPath(shape)
    ctx.clip()
    drawGraphite(ctx, body)
    if px >= minGrainSize { drawGrain(ctx, body, pixels: px) }

    let center = CGPoint(x: body.midX, y: body.midY - body.height * 0.01)
    let slitWidth = body.width * 0.62
    let slitHeight = max(body.height * 0.06, smallSizeSlitHeight(s))
    drawBloom(ctx, center: center, slitWidth: slitWidth)
    if px >= minHorizonSize { drawHorizon(ctx, body, center: center, slitWidth: slitWidth, size: s) }
    drawSlit(ctx, lens(center: center, width: slitWidth, height: slitHeight), center: center, slitWidth: slitWidth, size: s)
    drawRim(ctx, shape, body, size: s)
    ctx.restoreGState()

    let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
    return rep.representation(using: .png, properties: [:])!
}

if let preview {
    try! render(1024).write(to: URL(fileURLWithPath: preview))
    for px in [128, 32, 16] {
        try! render(px).write(to: URL(fileURLWithPath: preview.replacingOccurrences(of: ".png", with: "-\(px).png")))
    }
    print("Wrote previews next to \(preview)")
    exit(0)
}

let iconset = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("Blink.iconset")
try? FileManager.default.removeItem(at: iconset)
try! FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)
for base in [16, 32, 128, 256, 512] {
    try! render(base).write(to: iconset.appendingPathComponent("icon_\(base)x\(base).png"))
    try! render(base * 2).write(to: iconset.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}

let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", iconset.path, "-o", out]
try! iconutil.run()
iconutil.waitUntilExit()
print(iconutil.terminationStatus == 0 ? "Wrote \(out)" : "iconutil failed")
exit(iconutil.terminationStatus)

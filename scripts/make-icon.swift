// Renders Resources/AppIcon.icns without Xcode: draws PNGs with Core Graphics, packs with iconutil.
// Usage: swift scripts/make-icon.swift Resources/AppIcon.icns [preview.png]
//
// Design: a graphite macOS-grid squircle with a single slit of warm light — an eye mid-blink.
import AppKit

let args = CommandLine.arguments
let out = args.count > 1 ? args[1] : "Resources/AppIcon.icns"
let preview = args.count > 2 ? args[2] : nil

/// Apple's continuous-corner rounded rect ("squircle"): straight sides with curvature that eases
/// into the corners. One quarter is built from the well-known UIKit corner curve, then mirrored.
func squircle(in r: CGRect, radiusFraction: CGFloat = 0.225) -> CGPath {
    let A = r.width / 2, B = r.height / 2, k = r.width * radiusFraction
    // Top-right quarter, centre-relative, from the top edge midpoint to the right edge midpoint.
    let segs: [(to: CGPoint, c1: CGPoint?, c2: CGPoint?)] = [
        (CGPoint(x: A - 1.52866471 * k, y: B), nil, nil),
        (CGPoint(x: A - 0.66993427 * k, y: B - 0.0644019 * k),
         CGPoint(x: A - 1.08849323 * k, y: B), CGPoint(x: A - 0.86840689 * k, y: B)),
        (CGPoint(x: A - 0.63149399 * k, y: B - 0.07491139 * k), nil, nil),
        (CGPoint(x: A - 0.07491139 * k, y: B - 0.63149399 * k),
         CGPoint(x: A - 0.37282383 * k, y: B - 0.16905956 * k), CGPoint(x: A - 0.16905956 * k, y: B - 0.37282383 * k)),
        (CGPoint(x: A - 0.0644019 * k, y: B - 0.66993427 * k), nil, nil),
        (CGPoint(x: A, y: B - 1.52866471 * k),
         CGPoint(x: A, y: B - 0.86840689 * k), CGPoint(x: A, y: B - 1.08849323 * k)),
        (CGPoint(x: A, y: 0), nil, nil),
    ]
    // Flatten the quarter into points.
    var quarter: [CGPoint] = [CGPoint(x: 0, y: B)]
    for seg in segs {
        let p0 = quarter.last!
        if let c1 = seg.c1, let c2 = seg.c2 {
            for i in 1...64 {
                let t = CGFloat(i) / 64, u = 1 - t
                let x = u*u*u*p0.x + 3*u*u*t*c1.x + 3*u*t*t*c2.x + t*t*t*seg.to.x
                let y = u*u*u*p0.y + 3*u*u*t*c1.y + 3*u*t*t*c2.y + t*t*t*seg.to.y
                quarter.append(CGPoint(x: x, y: y))
            }
        } else {
            quarter.append(seg.to)
        }
    }
    // Mirror into the other three quarters, keeping a consistent winding.
    let q1 = quarter
    let q4 = q1.reversed().map { CGPoint(x: $0.x, y: -$0.y) }
    let q3 = q1.map { CGPoint(x: -$0.x, y: -$0.y) }
    let q2 = q1.reversed().map { CGPoint(x: -$0.x, y: $0.y) }
    let path = CGMutablePath()
    path.addLines(between: (q1 + q4 + q3 + q2).map { CGPoint(x: r.midX + $0.x, y: r.midY + $0.y) })
    path.closeSubpath()
    return path
}

/// Almond/lens shape between two points: an eye that's nearly closed.
func lens(center c: CGPoint, width w: CGFloat, height h: CGFloat) -> CGPath {
    let p = CGMutablePath()
    let l = CGPoint(x: c.x - w / 2, y: c.y), r = CGPoint(x: c.x + w / 2, y: c.y)
    p.move(to: l)
    p.addQuadCurve(to: r, control: CGPoint(x: c.x, y: c.y + h))
    p.addQuadCurve(to: l, control: CGPoint(x: c.x, y: c.y - h))
    p.closeSubpath()
    return p
}

/// Seeded generator so the grain — and therefore the .icns — is identical on every build.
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

func color(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: a)
}

func linear(_ ctx: CGContext, _ stops: [(CGFloat, CGColor)], from: CGPoint, to: CGPoint) {
    let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                      colors: stops.map(\.1) as CFArray, locations: stops.map(\.0))!
    ctx.drawLinearGradient(g, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
}

func radial(_ ctx: CGContext, _ stops: [(CGFloat, CGColor)], center: CGPoint, radius: CGFloat) {
    let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                      colors: stops.map(\.1) as CFArray, locations: stops.map(\.0))!
    ctx.drawRadialGradient(g, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: [])
}

func render(_ px: Int) -> Data {
    let s = CGFloat(px)
    let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.interpolationQuality = .high

    // macOS icon grid: 824/1024 body, room for the drop shadow.
    let body = CGRect(x: s * 0.0977, y: s * 0.0977 + s * 0.008, width: s * 0.8047, height: s * 0.8047)
    let shape = squircle(in: body)

    // Drop shadow
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.012), blur: s * 0.03, color: color(0x000000, 0.45))
    ctx.addPath(shape)
    ctx.setFillColor(color(0x0B0C0E))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(shape)
    ctx.clip()

    // Graphite body: lighter at the top, like brushed dark metal.
    linear(ctx, [(0, color(0x2A2C31)), (0.55, color(0x17181C)), (1, color(0x0C0D10))],
           from: CGPoint(x: body.midX, y: body.maxY), to: CGPoint(x: body.midX, y: body.minY))

    // Faint grain so the surface doesn't look like flat vector fill (skipped at tiny sizes).
    if px >= 128 {
        var rng = SplitMix64(state: UInt64(px))
        let dot = max(1, s / 512)
        for _ in 0..<(px * px / 14) {
            let x = CGFloat.random(in: body.minX...body.maxX, using: &rng)
            let y = CGFloat.random(in: body.minY...body.maxY, using: &rng)
            ctx.setFillColor(Bool.random(using: &rng) ? color(0xFFFFFF, 0.018) : color(0x000000, 0.035))
            ctx.fill(CGRect(x: x, y: y, width: dot, height: dot))
        }
    }

    let c = CGPoint(x: body.midX, y: body.midY - body.height * 0.01)
    let w = body.width * 0.62
    // Thicker slit at small sizes so it still reads in Finder lists and the menu bar.
    let h = max(body.height * 0.06, s <= 32 ? s * 0.11 : s <= 64 ? s * 0.075 : s <= 128 ? s * 0.055 : 0)

    // Soft warm bloom behind the slit.
    ctx.saveGState()
    ctx.translateBy(x: c.x, y: c.y)
    ctx.scaleBy(x: 1, y: 0.32)
    radial(ctx, [(0, color(0xFFB65C, 0.42)), (0.45, color(0xFF8A3D, 0.12)), (1, color(0xFF7A30, 0))],
           center: .zero, radius: w * 0.62)
    ctx.restoreGState()

    // Horizon hairline: light escaping past the corners of the eye.
    if px >= 64 {
        ctx.saveGState()
        let lineH = max(1, s * 0.0028)
        ctx.clip(to: CGRect(x: body.minX, y: c.y - lineH / 2, width: body.width, height: lineH))
        linear(ctx, [(0, color(0xFFD9A8, 0)), (0.5, color(0xFFE3BD, 0.55)), (1, color(0xFFD9A8, 0))],
               from: CGPoint(x: c.x - w * 0.78, y: c.y), to: CGPoint(x: c.x + w * 0.78, y: c.y))
        ctx.restoreGState()
    }

    // The slit itself: glowing edge, then a hot white core fading to amber at the tips.
    let slit = lens(center: c, width: w, height: h)
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: s * 0.035, color: color(0xFFA24A, 0.9))
    ctx.addPath(slit)
    ctx.setFillColor(color(0xFFC27A))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(slit)
    ctx.clip()
    linear(ctx, [(0, color(0xFF9A3C)), (0.3, color(0xFFD7A0)), (0.5, color(0xFFF8EE)),
                 (0.7, color(0xFFD7A0)), (1, color(0xFF9A3C))],
           from: CGPoint(x: c.x - w / 2, y: c.y), to: CGPoint(x: c.x + w / 2, y: c.y))
    ctx.restoreGState()

    // Machined rim: bright top edge, darker bottom edge.
    ctx.addPath(shape)
    ctx.setLineWidth(max(1, s * 0.006))
    ctx.replacePathWithStrokedPath()
    ctx.clip()
    linear(ctx, [(0, color(0xFFFFFF, 0.22)), (0.35, color(0xFFFFFF, 0.04)), (1, color(0x000000, 0.4))],
           from: CGPoint(x: body.midX, y: body.maxY), to: CGPoint(x: body.midX, y: body.minY))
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

let p = Process()
p.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
p.arguments = ["-c", "icns", iconset.path, "-o", out]
try! p.run()
p.waitUntilExit()
print(p.terminationStatus == 0 ? "Wrote \(out)" : "iconutil failed")
exit(p.terminationStatus)

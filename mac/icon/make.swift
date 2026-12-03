// Draws Facet's icons: `swift icon/make.swift <output folder>` (run by icon/make.sh).
// A cut gem seen from the side, which is also an arrow pointing down, over a tray line.
import AppKit

typealias Point = CGPoint

// The gem on a 1024 canvas, y up: table, girdle, culet.
let table = [372, 465, 559, 652].map { Point(x: $0, y: 716) }
let girdle = [262, 387, 512, 637, 762].map { Point(x: $0, y: 604) }
let culet = Point(x: 512, y: 318)

var facets: [[Point]] = []
for i in 0..<4 {
    facets.append([girdle[i], table[i], girdle[i + 1]])
    if i < 3 { facets.append([table[i], girdle[i + 1], table[i + 1]]) }
}
for i in 0..<4 { facets.append([girdle[i], girdle[i + 1], culet]) }
let outline = [table[0], table[3], girdle[4], culet, girdle[0]]
let tray = CGRect(x: 352, y: 214, width: 320, height: 34)

func path(_ points: [Point]) -> CGPath {
    let p = CGMutablePath()
    p.addLines(between: points)
    p.closeSubpath()
    return p
}

func render(_ size: Int, _ name: String, draw: (CGContext) -> Void) {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: size, pixelsHigh: size, bitsPerSample: 8, samplesPerPixel: 4,
        hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    let context = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
    context.scaleBy(x: CGFloat(size) / 1024, y: CGFloat(size) / 1024)
    draw(context)
    let file = URL(fileURLWithPath: CommandLine.arguments[1]).appendingPathComponent(name)
    try! rep.representation(using: .png, properties: [:])!.write(to: file)
}

func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> CGColor {
    CGColor(red: r, green: g, blue: b, alpha: a)
}

/// The spectrum across the gem, left to right.
func spectrum(_ t: CGFloat) -> (CGFloat, CGFloat, CGFloat) {
    let stops: [(CGFloat, CGFloat, CGFloat)] = [
        (0.20, 0.86, 1.00), (0.26, 0.52, 1.00), (0.58, 0.40, 1.00), (1.00, 0.42, 0.74), (1.00, 0.66, 0.36),
    ]
    let x = min(max(t, 0), 0.999) * CGFloat(stops.count - 1)
    let (a, b, f) = (stops[Int(x)], stops[Int(x) + 1], x - CGFloat(Int(x)))
    return (a.0 + (b.0 - a.0) * f, a.1 + (b.1 - a.1) * f, a.2 + (b.2 - a.2) * f)
}

// The app icon: macOS's rounded square (824 of 1024) with its shadow.
render(1024, "app.png") { c in
    let space = CGColorSpaceCreateDeviceRGB()
    let plate = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 186, cornerHeight: 186, transform: nil)
    c.saveGState()
    c.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: rgb(0, 0, 0, 0.35))
    c.addPath(plate)
    c.setFillColor(rgb(0.06, 0.06, 0.13))
    c.fillPath()
    c.restoreGState()

    c.addPath(plate)
    c.clip()
    let night = CGGradient(colorsSpace: space, colors: [rgb(0.15, 0.16, 0.31), rgb(0.04, 0.04, 0.10)] as CFArray, locations: [0, 1])!
    c.drawLinearGradient(night, start: Point(x: 512, y: 924), end: Point(x: 512, y: 100), options: [])
    let glow = CGGradient(colorsSpace: space, colors: [rgb(0.45, 0.40, 1.0, 0.42), rgb(0.45, 0.40, 1.0, 0)] as CFArray, locations: [0, 1])!
    c.drawRadialGradient(glow, startCenter: Point(x: 512, y: 560), startRadius: 0, endCenter: Point(x: 512, y: 560), endRadius: 430, options: [])

    for (i, facet) in facets.enumerated() {
        let x = facet.map(\.x).reduce(0, +) / 3
        let (r, g, b) = spectrum((x - 262) / 500)
        // Neighbouring faces catch the light differently; the crown is the brightest.
        let crown = i < 7
        let light: CGFloat = (crown ? 0.22 : 0) + (i % 2 == 0 ? 0.10 : -0.08)
        let mix = { (v: CGFloat) in light > 0 ? v + (1 - v) * light : v * (1 + light) }
        c.addPath(path(facet))
        c.setFillColor(rgb(mix(r), mix(g), mix(b)))
        c.fillPath()
    }
    c.setStrokeColor(rgb(1, 1, 1, 0.55))
    c.setLineWidth(5)
    c.setLineJoin(.round)
    for facet in facets { c.addPath(path(facet)) }
    c.strokePath()

    c.addPath(CGPath(roundedRect: tray, cornerWidth: 17, cornerHeight: 17, transform: nil))
    c.setFillColor(rgb(1, 1, 1, 0.92))
    c.fillPath()
}

// The menu bar icons: black with alpha, which the menu bar tints. Outlined when idle, filled
// while something is downloading.
for (name, filled) in [("menubar-idle.png", false), ("menubar-downloading.png", true)] {
    render(72, name) { c in
        // The gem and tray fill the canvas (their box is 500 x 502 around 512, 465).
        c.translateBy(x: 512, y: 512)
        c.scaleBy(x: 1.7, y: 1.7)
        c.translateBy(x: -512, y: -465)
        c.setLineJoin(.round)
        c.setFillColor(rgb(0, 0, 0))
        c.setStrokeColor(rgb(0, 0, 0))
        if filled {
            c.addPath(path(outline))
            c.fillPath()
            // The faces show as cuts in the fill.
            c.setBlendMode(.clear)
            c.setLineWidth(22)
            c.addLines(between: [girdle[0], girdle[4]])
            c.addLines(between: [girdle[1], culet, girdle[3]])
            c.strokePath()
            c.setBlendMode(.normal)
        } else {
            c.setLineWidth(30)
            c.addPath(path(outline))
            c.addLines(between: [girdle[0], girdle[4]])
            c.strokePath()
            c.setLineWidth(22)
            c.addLines(between: [girdle[1], culet, girdle[3]])
            c.strokePath()
        }
        c.addPath(CGPath(roundedRect: tray.insetBy(dx: -60, dy: -6), cornerWidth: 20, cornerHeight: 20, transform: nil))
        c.fillPath()
    }
}

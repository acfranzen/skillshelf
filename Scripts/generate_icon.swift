import AppKit

// Generates the macOS 26 Tahoe Liquid Glass squircle iconset using the Floating Flight Node mark.
let args = CommandLine.arguments
guard args.count >= 2 else {
    fputs("Usage: swift generate_icon.swift <output.iconset>\n", stderr)
    exit(1)
}

let iconsetDir = args[1]
try FileManager.default.createDirectory(atPath: iconsetDir, withIntermediateDirectories: true)

func renderIcon(pixelSize: Int) -> Data? {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: pixelSize,
        pixelsHigh: pixelSize,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!

    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let ctx = NSGraphicsContext.current!.cgContext
    let s = CGFloat(pixelSize)

    // macOS Squircle inset (~9.5% margin)
    let inset = s * 0.095
    let rect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let radius = rect.width * 0.225
    let squircle = NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius)

    // Spatial Apple blue-to-indigo gradient base
    ctx.saveGState()
    squircle.addClip()
    let bgColors = [
        CGColor(red: 0x38 / 255.0, green: 0xB6 / 255.0, blue: 0xFF / 255.0, alpha: 1.0),
        CGColor(red: 0x0A / 255.0, green: 0x74 / 255.0, blue: 0xFF / 255.0, alpha: 1.0),
        CGColor(red: 0x1E / 255.0, green: 0x2A / 255.0, blue: 0x78 / 255.0, alpha: 1.0)
    ] as CFArray
    let bgGrad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: bgColors, locations: [0.0, 0.52, 1.0])!
    ctx.drawLinearGradient(
        bgGrad,
        start: CGPoint(x: rect.minX + rect.width * 0.2, y: rect.maxY),
        end: CGPoint(x: rect.maxX - rect.width * 0.15, y: rect.minY),
        options: [.drawsBeforeStartLocation, .drawsAfterEndLocation]
    )

    // Soft top-left cyan refraction bloom
    let bloomColors = [
        CGColor(red: 0.72, green: 0.94, blue: 1.0, alpha: 0.42),
        CGColor(red: 0.72, green: 0.94, blue: 1.0, alpha: 0.0)
    ] as CFArray
    let bloomGrad = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: bloomColors, locations: [0.0, 1.0])!
    ctx.drawRadialGradient(
        bloomGrad,
        startCenter: CGPoint(x: rect.minX + rect.width * 0.28, y: rect.maxY - rect.height * 0.2),
        startRadius: 0,
        endCenter: CGPoint(x: rect.minX + rect.width * 0.28, y: rect.maxY - rect.height * 0.2),
        endRadius: rect.width * 0.65,
        options: []
    )

    // Floating 5-trace Liquid Glass Flight Node
    let pad = rect.width * 0.17
    let innerBox = rect.insetBy(dx: pad, dy: pad)
    func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
        let nx = (x - 2.0) / 84.0
        let ny = 1.0 - ((y - 2.0) / 84.0)
        return CGPoint(x: innerBox.minX + nx * innerBox.width, y: innerBox.minY + ny * innerBox.height)
    }

    let outerTop = CGMutablePath()
    outerTop.move(to: pt(2, 14.5))
    outerTop.addLine(to: pt(16, 14.5))
    outerTop.addCurve(to: pt(29, 25), control1: pt(22.5, 14.5), control2: pt(22.5, 25))
    outerTop.addLine(to: pt(38, 25))
    outerTop.addCurve(to: pt(61, 44.5), control1: pt(47, 25), control2: pt(50.5, 44.5))

    let innerTop = CGMutablePath()
    innerTop.move(to: pt(2, 29.5))
    innerTop.addLine(to: pt(16, 29.5))
    innerTop.addCurve(to: pt(27, 36), control1: pt(21.5, 29.5), control2: pt(21.5, 36))
    innerTop.addLine(to: pt(43, 36))
    innerTop.addCurve(to: pt(61, 44.5), control1: pt(50, 36), control2: pt(53, 44.5))

    let centerTrunk = CGMutablePath()
    centerTrunk.move(to: pt(2, 44.5))
    centerTrunk.addLine(to: pt(76, 44.5))

    let innerBottom = CGMutablePath()
    innerBottom.move(to: pt(2, 59.5))
    innerBottom.addLine(to: pt(16, 59.5))
    innerBottom.addCurve(to: pt(27, 53), control1: pt(21.5, 59.5), control2: pt(21.5, 53))
    innerBottom.addLine(to: pt(43, 53))
    innerBottom.addCurve(to: pt(61, 44.5), control1: pt(50, 53), control2: pt(53, 44.5))

    let outerBottom = CGMutablePath()
    outerBottom.move(to: pt(2, 74.5))
    outerBottom.addLine(to: pt(16, 74.5))
    outerBottom.addCurve(to: pt(29, 64), control1: pt(22.5, 74.5), control2: pt(22.5, 64))
    outerBottom.addLine(to: pt(38, 64))
    outerBottom.addCurve(to: pt(61, 44.5), control1: pt(47, 64), control2: pt(50.5, 44.5))

    let traces: [(CGPath, CGFloat)] = [
        (outerTop, 0.44),
        (outerBottom, 0.44),
        (innerTop, 0.68),
        (innerBottom, 0.68),
        (centerTrunk, 0.96)
    ]

    for (tPath, alpha) in traces {
        ctx.saveGState()
        ctx.setShadow(
            offset: CGSize(width: 0, height: -max(0.5, s * 0.014)),
            blur: max(1.0, s * 0.032),
            color: CGColor(red: 0.02, green: 0.06, blue: 0.22, alpha: 0.32)
        )
        ctx.addPath(tPath)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.setLineWidth(max(1.1, s * 0.034))
        ctx.setStrokeColor(CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: alpha))
        ctx.strokePath()
        ctx.restoreGState()
    }

    let nodeCenter = pt(78, 44.5)
    let glassOrbR = max(1.6, s * 0.072)
    let glassOrbRect = CGRect(x: nodeCenter.x - glassOrbR, y: nodeCenter.y - glassOrbR, width: glassOrbR * 2, height: glassOrbR * 2)
    ctx.saveGState()
    ctx.setShadow(
        offset: CGSize(width: 0, height: -max(0.5, s * 0.015)),
        blur: max(1.0, s * 0.04),
        color: CGColor(red: 0.02, green: 0.06, blue: 0.22, alpha: 0.38)
    )
    ctx.setFillColor(CGColor(red: 0.82, green: 0.95, blue: 1.0, alpha: 0.32))
    ctx.fillEllipse(in: glassOrbRect)
    ctx.setStrokeColor(CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.75))
    ctx.setLineWidth(max(0.8, s * 0.010))
    ctx.strokeEllipse(in: glassOrbRect)
    ctx.restoreGState()

    let coreR = max(1.0, s * 0.035)
    let coreRect = CGRect(x: nodeCenter.x - coreR, y: nodeCenter.y - coreR, width: coreR * 2, height: coreR * 2)
    ctx.setFillColor(CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.98))
    ctx.fillEllipse(in: coreRect)

    ctx.restoreGState()

    // Outer squircle specular glass border
    NSColor(calibratedWhite: 1.0, alpha: 0.32).setStroke()
    squircle.lineWidth = max(1.0, s * 0.012)
    squircle.stroke()

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

let specs: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

for (filename, px) in specs {
    if let data = renderIcon(pixelSize: px) {
        try data.write(to: URL(fileURLWithPath: "\(iconsetDir)/\(filename)"))
    }
}

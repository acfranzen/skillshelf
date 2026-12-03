import SwiftUI
import AppKit
import CoreGraphics

// MARK: - Unified Skillemetry / SkillShelf Liquid Glass Flight Node Icons

struct FlightNodeAppIconView: View {
    var size: CGFloat = 28

    var body: some View {
        let radius = size * 0.225
        Canvas { context, canvasSize in
            let w = canvasSize.width
            let h = canvasSize.height
            let rect = CGRect(origin: .zero, size: canvasSize)
            let squircle = Path(roundedRect: rect, cornerRadius: radius, style: .continuous)

            context.drawLayer { clipped in
                clipped.clip(to: squircle)

                clipped.fill(
                    Path(rect),
                    with: .linearGradient(
                        Gradient(stops: [
                            .init(color: Color(red: 0x38 / 255.0, green: 0xB6 / 255.0, blue: 0xFF / 255.0), location: 0.0),
                            .init(color: Color(red: 0x0A / 255.0, green: 0x74 / 255.0, blue: 0xFF / 255.0), location: 0.52),
                            .init(color: Color(red: 0x1E / 255.0, green: 0x2A / 255.0, blue: 0x78 / 255.0), location: 1.0)
                        ]),
                        startPoint: CGPoint(x: w * 0.20, y: 0),
                        endPoint: CGPoint(x: w * 0.85, y: h)
                    )
                )

                clipped.fill(
                    Path(rect),
                    with: .radialGradient(
                        Gradient(stops: [
                            .init(color: Color(red: 0.72, green: 0.94, blue: 1.0).opacity(0.42), location: 0.0),
                            .init(color: Color(red: 0.72, green: 0.94, blue: 1.0).opacity(0.0), location: 1.0)
                        ]),
                        center: CGPoint(x: w * 0.28, y: h * 0.20),
                        startRadius: 0,
                        endRadius: w * 0.65
                    )
                )

                let pad = w * 0.17
                let inner = rect.insetBy(dx: pad, dy: pad)
                func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                    let nx = (x - 2.0) / 84.0
                    let ny = (y - 2.0) / 84.0
                    return CGPoint(x: inner.minX + nx * inner.width, y: inner.minY + ny * inner.height)
                }

                var outerTop = Path()
                outerTop.move(to: pt(2, 14.5))
                outerTop.addLine(to: pt(16, 14.5))
                outerTop.addCurve(to: pt(29, 25), control1: pt(22.5, 14.5), control2: pt(22.5, 25))
                outerTop.addLine(to: pt(38, 25))
                outerTop.addCurve(to: pt(61, 44.5), control1: pt(47, 25), control2: pt(50.5, 44.5))

                var innerTop = Path()
                innerTop.move(to: pt(2, 29.5))
                innerTop.addLine(to: pt(16, 29.5))
                innerTop.addCurve(to: pt(27, 36), control1: pt(21.5, 29.5), control2: pt(21.5, 36))
                innerTop.addLine(to: pt(43, 36))
                innerTop.addCurve(to: pt(61, 44.5), control1: pt(50, 36), control2: pt(53, 44.5))

                var centerTrunk = Path()
                centerTrunk.move(to: pt(2, 44.5))
                centerTrunk.addLine(to: pt(76, 44.5))

                var innerBottom = Path()
                innerBottom.move(to: pt(2, 59.5))
                innerBottom.addLine(to: pt(16, 59.5))
                innerBottom.addCurve(to: pt(27, 53), control1: pt(21.5, 59.5), control2: pt(21.5, 53))
                innerBottom.addLine(to: pt(43, 53))
                innerBottom.addCurve(to: pt(61, 44.5), control1: pt(50, 53), control2: pt(53, 44.5))

                var outerBottom = Path()
                outerBottom.move(to: pt(2, 74.5))
                outerBottom.addLine(to: pt(16, 74.5))
                outerBottom.addCurve(to: pt(29, 64), control1: pt(22.5, 74.5), control2: pt(22.5, 64))
                outerBottom.addLine(to: pt(38, 64))
                outerBottom.addCurve(to: pt(61, 44.5), control1: pt(47, 64), control2: pt(50.5, 44.5))

                let strokeW = max(1.1, w * 0.042)
                let style = StrokeStyle(lineWidth: strokeW, lineCap: .round, lineJoin: .round)

                clipped.stroke(outerTop, with: .color(.white.opacity(0.48)), style: style)
                clipped.stroke(outerBottom, with: .color(.white.opacity(0.48)), style: style)
                clipped.stroke(innerTop, with: .color(.white.opacity(0.72)), style: style)
                clipped.stroke(innerBottom, with: .color(.white.opacity(0.72)), style: style)
                clipped.stroke(centerTrunk, with: .color(.white.opacity(0.98)), style: style)

                let nodeCenter = pt(78, 44.5)
                let haloR = max(2.2, w * 0.089)
                let haloRect = CGRect(x: nodeCenter.x - haloR, y: nodeCenter.y - haloR, width: haloR * 2, height: haloR * 2)
                let haloPath = Path(ellipseIn: haloRect)
                clipped.fill(haloPath, with: .color(Color(red: 0.82, green: 0.95, blue: 1.0).opacity(0.34)))
                clipped.stroke(haloPath, with: .color(.white.opacity(0.80)), lineWidth: max(0.75, w * 0.015))

                let coreR = max(1.2, w * 0.044)
                let coreRect = CGRect(x: nodeCenter.x - coreR, y: nodeCenter.y - coreR, width: coreR * 2, height: coreR * 2)
                clipped.fill(Path(ellipseIn: coreRect), with: .color(.white.opacity(0.99)))
            }

            let borderWidth = max(0.6, w * 0.018)
            let borderPath = Path(
                roundedRect: rect.insetBy(dx: borderWidth / 2, dy: borderWidth / 2),
                cornerRadius: max(0, radius - borderWidth / 2),
                style: .continuous
            )
            context.stroke(borderPath, with: .color(.white.opacity(0.32)), lineWidth: borderWidth)
        }
        .frame(width: size, height: size)
    }
}

/// Monochrome Skillemetry Flight Node vector glyph for compact pills, sidebar Locations, and toolbar triggers.
struct FlightNodeGlyph: View {
    var size: CGFloat = 13
    var color: Color = .accentColor

    var body: some View {
        Canvas { context, canvasSize in
            let w = canvasSize.width
            let h = canvasSize.height
            let pad = w * 0.04
            let inner = CGRect(x: pad, y: pad, width: w - pad * 2, height: h - pad * 2)

            func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                let nx = (x - 2.0) / 86.0
                let ny = (y - 2.0) / 84.0
                return CGPoint(x: inner.minX + nx * inner.width, y: inner.minY + ny * inner.height)
            }

            var outerTop = Path()
            outerTop.move(to: pt(2, 14.5))
            outerTop.addLine(to: pt(16, 14.5))
            outerTop.addCurve(to: pt(29, 25), control1: pt(22.5, 14.5), control2: pt(22.5, 25))
            outerTop.addLine(to: pt(38, 25))
            outerTop.addCurve(to: pt(61, 44.5), control1: pt(47, 25), control2: pt(50.5, 44.5))

            var innerTop = Path()
            innerTop.move(to: pt(2, 29.5))
            innerTop.addLine(to: pt(16, 29.5))
            innerTop.addCurve(to: pt(27, 36), control1: pt(21.5, 29.5), control2: pt(21.5, 36))
            innerTop.addLine(to: pt(43, 36))
            innerTop.addCurve(to: pt(61, 44.5), control1: pt(50, 36), control2: pt(53, 44.5))

            var centerTrunk = Path()
            centerTrunk.move(to: pt(2, 44.5))
            centerTrunk.addLine(to: pt(76, 44.5))

            var innerBottom = Path()
            innerBottom.move(to: pt(2, 59.5))
            innerBottom.addLine(to: pt(16, 59.5))
            innerBottom.addCurve(to: pt(27, 53), control1: pt(21.5, 59.5), control2: pt(21.5, 53))
            innerBottom.addLine(to: pt(43, 53))
            innerBottom.addCurve(to: pt(61, 44.5), control1: pt(50, 53), control2: pt(53, 44.5))

            var outerBottom = Path()
            outerBottom.move(to: pt(2, 74.5))
            outerBottom.addLine(to: pt(16, 74.5))
            outerBottom.addCurve(to: pt(29, 64), control1: pt(22.5, 74.5), control2: pt(22.5, 64))
            outerBottom.addLine(to: pt(38, 64))
            outerBottom.addCurve(to: pt(61, 44.5), control1: pt(47, 64), control2: pt(50.5, 44.5))

            let strokeW = max(1.0, w * 0.088)
            let style = StrokeStyle(lineWidth: strokeW, lineCap: .round, lineJoin: .round)

            context.stroke(outerTop, with: .color(color.opacity(0.62)), style: style)
            context.stroke(outerBottom, with: .color(color.opacity(0.62)), style: style)
            context.stroke(innerTop, with: .color(color.opacity(0.82)), style: style)
            context.stroke(innerBottom, with: .color(color.opacity(0.82)), style: style)
            context.stroke(centerTrunk, with: .color(color), style: style)

            let nodeCenter = pt(79, 44.5)
            let coreR = max(1.6, w * 0.11)
            let coreRect = CGRect(x: nodeCenter.x - coreR, y: nodeCenter.y - coreR, width: coreR * 2, height: coreR * 2)
            context.fill(Path(ellipseIn: coreRect), with: .color(color))
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

enum FlightNodeMenuBarIcon {
    static func makeTemplateImage(pointSize: CGFloat = 16) -> NSImage {
        let size = NSSize(width: pointSize, height: pointSize)
        let image = NSImage(size: size, flipped: true) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            let pad = rect.width * 0.07
            let box = rect.insetBy(dx: pad, dy: pad)
            func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                let nx = (x - 2.0) / 86.0
                let ny = (y - 2.0) / 84.0
                return CGPoint(x: box.minX + nx * box.width, y: box.minY + ny * box.height)
            }

            let outerTop = CGMutablePath()
            outerTop.move(to: pt(2, 13))
            outerTop.addLine(to: pt(16, 13))
            outerTop.addCurve(to: pt(29, 24), control1: pt(22.5, 13), control2: pt(22.5, 24))
            outerTop.addLine(to: pt(38, 24))
            outerTop.addCurve(to: pt(60, 44.5), control1: pt(47, 24), control2: pt(50, 44.5))

            let innerTop = CGMutablePath()
            innerTop.move(to: pt(2, 29))
            innerTop.addLine(to: pt(16, 29))
            innerTop.addCurve(to: pt(27, 36), control1: pt(21.5, 29), control2: pt(21.5, 36))
            innerTop.addLine(to: pt(42, 36))
            innerTop.addCurve(to: pt(60, 44.5), control1: pt(49, 36), control2: pt(52.5, 44.5))

            let centerTrunk = CGMutablePath()
            centerTrunk.move(to: pt(2, 44.5))
            centerTrunk.addLine(to: pt(72, 44.5))

            let innerBottom = CGMutablePath()
            innerBottom.move(to: pt(2, 60))
            innerBottom.addLine(to: pt(16, 60))
            innerBottom.addCurve(to: pt(27, 53), control1: pt(21.5, 60), control2: pt(21.5, 53))
            innerBottom.addLine(to: pt(42, 53))
            innerBottom.addCurve(to: pt(60, 44.5), control1: pt(49, 53), control2: pt(52.5, 44.5))

            let outerBottom = CGMutablePath()
            outerBottom.move(to: pt(2, 76))
            outerBottom.addLine(to: pt(16, 76))
            outerBottom.addCurve(to: pt(29, 65), control1: pt(22.5, 76), control2: pt(22.5, 65))
            outerBottom.addLine(to: pt(38, 65))
            outerBottom.addCurve(to: pt(60, 44.5), control1: pt(47, 65), control2: pt(50, 44.5))

            let traces: [(CGPath, CGFloat)] = [
                (outerTop, 0.56),
                (outerBottom, 0.56),
                (innerTop, 0.78),
                (innerBottom, 0.78),
                (centerTrunk, 1.0)
            ]

            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.setLineWidth(max(1.25, pointSize * 0.088))

            for (path, alpha) in traces {
                ctx.addPath(path)
                ctx.setStrokeColor(NSColor.black.withAlphaComponent(alpha).cgColor)
                ctx.strokePath()
            }

            let nodeCenter = pt(77.5, 44.5)
            let haloR = max(2.2, pointSize * 0.165)
            let haloRect = CGRect(x: nodeCenter.x - haloR, y: nodeCenter.y - haloR, width: haloR * 2, height: haloR * 2)
            ctx.setStrokeColor(NSColor.black.withAlphaComponent(0.85).cgColor)
            ctx.setLineWidth(max(0.95, pointSize * 0.065))
            ctx.strokeEllipse(in: haloRect)

            let coreR = max(1.15, pointSize * 0.085)
            let coreRect = CGRect(x: nodeCenter.x - coreR, y: nodeCenter.y - coreR, width: coreR * 2, height: coreR * 2)
            ctx.setFillColor(NSColor.black.cgColor)
            ctx.fillEllipse(in: coreRect)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "SkillShelf"
        return image
    }
}

// MARK: - Monochrome Adaptive Vector Brand Glyphs (24x24 SVG Paths with eoFill)

struct BrandIconView: View {
    let appKey: String
    var size: CGFloat = 15

    var body: some View {
        BrandVectorShape(pathString: Self.svgPath(for: appKey))
            .fill(style: FillStyle(eoFill: true))
            .frame(width: size, height: size)
    }

    static func svgPath(for rawKey: String) -> String {
        let key = rawKey.lowercased()
        switch key {
        case "claude", "claude-code", "claude-desktop", "claude-duet":
            return "m4.7144 15.9555 4.7174-2.6471.079-.2307-.079-.1275h-.2307l-.7893-.0486-2.6956-.0729-2.3375-.0971-2.2646-.1214-.5707-.1215-.5343-.7042.0546-.3522.4797-.3218.686.0608 1.5179.1032 2.2767.1578 1.6514.0972 2.4468.255h.3886l.0546-.1579-.1336-.0971-.1032-.0972L6.973 9.8356l-2.55-1.6879-1.3356-.9714-.7225-.4918-.3643-.4614-.1578-1.0078.6557-.7225.8803.0607.2246.0607.8925.686 1.9064 1.4754 2.4893 1.8336.3643.3035.1457-.1032.0182-.0728-.164-.2733-1.3539-2.4467-1.445-2.4893-.6435-1.032-.17-.6194c-.0607-.255-.1032-.4674-.1032-.7285L6.287.1335 6.6997 0l.9957.1336.419.3642.6192 1.4147 1.0018 2.2282 1.5543 3.0296.4553.8985.2429.8318.091.255h.1579v-.1457l.1275-1.706.2368-2.0947.2307-2.6957.0789-.7589.3764-.9107.7468-.4918.5828.2793.4797.686-.0668.4433-.2853 1.8517-.5586 2.9021-.3643 1.9429h.2125l.2429-.2429.9835-1.3053 1.6514-2.0643.7286-.8196.85-.9046.5464-.4311h1.0321l.759 1.1293-.34 1.1657-1.0625 1.3478-.8804 1.1414-1.2628 1.7-.7893 1.36.0729.1093.1882-.0183 2.8535-.607 1.5421-.2794 1.8396-.3157.8318.3886.091.3946-.3278.8075-1.967.4857-2.3072.4614-3.4364.8136-.0425.0304.0486.0607 1.5482.1457.6618.0364h1.621l3.0175.2247.7892.522.4736.6376-.079.4857-1.2142.6193-1.6393-.3886-3.825-.9107-1.3113-.3279h-.1822v.1093l1.0929 1.0686 2.0035 1.8092 2.5075 2.3314.1275.5768-.3218.4554-.34-.0486-2.2039-1.6575-.85-.7468-1.9246-1.621h-.1275v.17l.4432.6496 2.3436 3.5214.1214 1.0807-.17.3521-.6071.2125-.6679-.1214-1.3721-1.9246L14.38 17.959l-1.1414-1.9428-.1397.079-.674 7.2552-.3156.3703-.7286.2793-.6071-.4614-.3218-.7468.3218-1.4753.3886-1.9246.3157-1.53.2853-1.9004.17-.6314-.0121-.0425-.1397.0182-1.4328 1.9672-2.1796 2.9446-1.7243 1.8456-.4128.164-.7164-.3704.0667-.6618.4008-.5889 2.386-3.0357 1.4389-1.882.929-1.0868-.0062-.1579h-.0546l-6.3385 4.1164-1.1293.1457-.4857-.4554.0608-.7467.2307-.2429 1.9064-1.3114Z"
        case "codex":
            return "M8.086.457a6.105 6.105 0 013.046-.415c1.333.153 2.521.72 3.564 1.7a.117.117 0 00.107.029c1.408-.346 2.762-.224 4.061.366l.063.03.154.076c1.357.703 2.33 1.77 2.918 3.198.278.679.418 1.388.421 2.126a5.655 5.655 0 01-.18 1.631.167.167 0 00.04.155 5.982 5.982 0 011.578 2.891c.385 1.901-.01 3.615-1.183 5.14l-.182.22a6.063 6.063 0 01-2.934 1.851.162.162 0 00-.108.102c-.255.736-.511 1.364-.987 1.992-1.199 1.582-2.962 2.462-4.948 2.451-1.583-.008-2.986-.587-4.21-1.736a.145.145 0 00-.14-.032c-.518.167-1.04.191-1.604.185a5.924 5.924 0 01-2.595-.622 6.058 6.058 0 01-2.146-1.781c-.203-.269-.404-.522-.551-.821a7.74 7.74 0 01-.495-1.283 6.11 6.11 0 01-.017-3.064.166.166 0 00.008-.074.115.115 0 00-.037-.064 5.958 5.958 0 01-1.38-2.202 5.196 5.196 0 01-.333-1.589 6.915 6.915 0 01.188-2.132c.45-1.484 1.309-2.648 2.577-3.493.282-.188.55-.334.802-.438.286-.12.573-.22.861-.304a.129.129 0 00.087-.087A6.016 6.016 0 015.635 2.31C6.315 1.464 7.132.846 8.086.457zm-.804 7.85a.848.848 0 00-1.473.842l1.694 2.965-1.688 2.848a.849.849 0 001.46.864l1.94-3.272a.849.849 0 00.007-.854l-1.94-3.393zm5.446 6.24a.849.849 0 000 1.695h4.848a.849.849 0 000-1.696h-4.848z"
        case "cursor":
            return "M11.503.131 1.891 5.678a.84.84 0 0 0-.42.726v11.188c0 .3.162.575.42.724l9.609 5.55a1 1 0 0 0 .998 0l9.61-5.55a.84.84 0 0 0 .42-.724V6.404a.84.84 0 0 0-.42-.726L12.497.131a1.01 1.01 0 0 0-.996 0M2.657 6.338h18.55c.263 0 .43.287.297.515L12.23 22.918c-.062.107-.229.064-.229-.06V12.335a.59.59 0 0 0-.295-.51l-9.11-5.257c-.109-.063-.064-.23.061-.23"
        case "copilot":
            return "M23.922 16.997C23.061 18.492 18.063 22.02 12 22.02 5.937 22.02.939 18.492.078 16.997A.641.641 0 0 1 0 16.741v-2.869a.883.883 0 0 1 .053-.22c.372-.935 1.347-2.292 2.605-2.656.167-.429.414-1.055.644-1.517a10.098 10.098 0 0 1-.052-1.086c0-1.331.282-2.499 1.132-3.368.397-.406.89-.717 1.474-.952C7.255 2.937 9.248 1.98 11.978 1.98c2.731 0 4.767.957 6.166 2.093.584.235 1.077.546 1.474.952.85.869 1.132 2.037 1.132 3.368 0 .368-.014.733-.052 1.086.23.462.477 1.088.644 1.517 1.258.364 2.233 1.721 2.605 2.656a.841.841 0 0 1 .053.22v2.869a.641.641 0 0 1-.078.256Zm-11.75-5.992h-.344a4.359 4.359 0 0 1-.355.508c-.77.947-1.918 1.492-3.508 1.492-1.725 0-2.989-.359-3.782-1.259a2.137 2.137 0 0 1-.085-.104L4 11.746v6.585c1.435.779 4.514 2.179 8 2.179 3.486 0 6.565-1.4 8-2.179v-6.585l-.098-.104s-.033.045-.085.104c-.793.9-2.057 1.259-3.782 1.259-1.59 0-2.738-.545-3.508-1.492a4.359 4.359 0 0 1-.355-.508Zm2.328 3.25c.549 0 1 .451 1 1v2c0 .549-.451 1-1 1-.549 0-1-.451-1-1v-2c0-.549.451-1 1-1Zm-5 0c.549 0 1 .451 1 1v2c0 .549-.451 1-1 1-.549 0-1-.451-1-1v-2c0-.549.451-1 1-1Zm3.313-6.185c.136 1.057.403 1.913.878 2.497.442.544 1.134.938 2.344.938 1.573 0 2.292-.337 2.657-.751.384-.435.558-1.15.558-2.361 0-1.14-.243-1.847-.705-2.319-.477-.488-1.319-.862-2.824-1.025-1.487-.161-2.192.138-2.533.529-.269.307-.437.808-.438 1.578v.021c0 .265.021.562.063.893Zm-1.626 0c.042-.331.063-.628.063-.894v-.02c-.001-.77-.169-1.271-.438-1.578-.341-.391-1.046-.69-2.533-.529-1.505.163-2.347.537-2.824 1.025-.462.472-.705 1.179-.705 2.319 0 1.211.175 1.926.558 2.361.365.414 1.084.751 2.657.751 1.21 0 1.902-.394 2.344-.938.475-.584.742-1.44.878-2.497Z"
        case "gemini", "antigravity":
            return "M11.04 19.32Q12 21.51 12 24q0-2.49.93-4.68.96-2.19 2.58-3.81t3.81-2.55Q21.51 12 24 12q-2.49 0-4.68-.93a12.3 12.3 0 0 1-3.81-2.58 12.3 12.3 0 0 1-2.58-3.81Q12 2.49 12 0q0 2.49-.96 4.68-.93 2.19-2.55 3.81a12.3 12.3 0 0 1-3.81 2.58Q2.49 12 0 12q2.49 0 4.68.96 2.19.93 3.81 2.55t2.55 3.81"
        case "hermes":
            return "M12 2L2 7l10 5 10-5-10-5zm0 9l-8-4v9l8 4 8-4v-9l-8 4zm0 2.2l5.5-2.75v4.55L12 18.25l-5.5-2.75V10.95L12 13.2z"
        case "opencode", "zed":
            return "M12 2a10 10 0 1 0 10 10A10 10 0 0 0 12 2zm1 14.93V15a1 1 0 0 1-2 0v-2a1 1 0 0 1 1-1 2 2 0 1 0-2-2 1 1 0 0 1-2 0 4 4 0 1 1 5 3.93z"
        case "universal":
            return "M12 2L3 7v10l9 5 9-5V7l-9-5zm0 2.2l7 3.9v7.8l-7 3.9-7-3.9V8.1l7-3.9z"
        case "windsurf":
            return "M2 12c0 5.52 4.48 10 10 10s10-4.48 10-10S17.52 2 12 2 2 6.48 2 12zm14.5-1.5l-5 5a1 1 0 0 1-1.4 0l-2.5-2.5a1 1 0 1 1 1.4-1.4l1.8 1.8 4.3-4.3a1 1 0 0 1 1.4 1.4z"
        case "continue":
            return "M12 2a10 10 0 1 0 10 10A10 10 0 0 0 12 2zm-2 14.5v-9l7 4.5-7 4.5z"
        case "aider":
            return "M12 2a10 10 0 1 0 10 10A10 10 0 0 0 12 2zm1 15h-2v-6h2v6zm0-8h-2V7h2v2z"
        case "grok":
            return "M19.8 3.2L8.9 14.1l-3.1-3.1-1.9 1.9 5 5L21.7 5.1 19.8 3.2zM12 2C6.48 2 2 6.48 2 12s4.48 10 10 10 10-4.48 10-10c0-1.45-.31-2.83-.87-4.07l-2.06 2.06c.29.62.45 1.3.45 2.01 0 4.13-3.37 7.5-7.5 7.5S4.5 16.13 4.5 12 7.87 4.5 12 4.5c1.54 0 2.97.47 4.16 1.27l1.8-1.8C16.29 2.73 14.23 2 12 2z"
        case "grok-bot":
            return "M12 2a9.96 9.96 0 0 0-7.07 2.93A9.96 9.96 0 0 0 2 12c0 5.52 4.48 10 10 10s10-4.48 10-10S17.52 2 12 2zm4.95 6.46-6.36 8.49-3.54-3.54 1.41-1.41 1.93 1.93 5.01-6.69 1.55 1.22z"
        case "dot":
            return "M12 4a8 8 0 1 0 0 16 8 8 0 0 0 0-16zm0 4.5a3.5 3.5 0 1 1 0 7 3.5 3.5 0 0 1 0-7z"
        case "muse":
            return "M3 18V6h2.8l3.7 6.4L13.2 6H16v12h-2.5v-7.3l-3.2 5.4h-1.6L5.5 10.7V18H3zm15-9h3v9h-3V9zm0-3h3v2h-3V6z"
        case "openclaw":
            return "M12 2L4 6.5v11L12 22l8-4.5v-11L12 2zm0 2.8l5.5 3.1v6.2L12 17.2l-5.5-3.1V7.9L12 4.8z"
        case "kiro":
            return "M5 4h3v6.5L14.5 4H18l-6.8 6.8L18.5 20H15l-5.5-7.2L8 14.3V20H5V4z"
        case "github":
            // Official 24x24 GitHub Octocat silhouette
            return "M12 .297c-6.63 0-12 5.373-12 12 0 5.303 3.438 9.8 8.205 11.385.6.113.82-.258.82-.577 0-.285-.01-1.04-.015-2.04-3.338.724-4.042-1.61-4.042-1.61C4.422 18.07 3.633 17.7 3.633 17.7c-1.087-.744.084-.729.084-.729 1.205.084 1.838 1.236 1.838 1.236 1.07 1.835 2.809 1.305 3.495.998.108-.776.417-1.305.76-1.605-2.665-.3-5.466-1.332-5.466-5.93 0-1.31.465-2.38 1.235-3.22-.135-.303-.54-1.523.105-3.176 0 0 1.005-.322 3.3 1.23.96-.267 1.98-.399 3-.405 1.02.006 2.04.138 3 .405 2.28-1.552 3.285-1.23 3.285-1.23.645 1.653.24 2.873.12 3.176.765.84 1.23 1.91 1.23 3.22 0 4.61-2.805 5.625-5.475 5.92.42.36.81 1.096.81 2.22 0 1.606-.015 2.896-.015 3.286 0 .315.21.69.825.57C20.565 22.092 24 17.592 24 12.297c0-6.627-5.373-12-12-12"
        default:
            // skills.sh / shared / agents equilateral triangle
            return "M12 2.5L22.5 21H1.5L12 2.5z"
        }
    }
}

private struct BrandVectorShape: Shape {
    let pathString: String

    func path(in rect: CGRect) -> Path {
        let basePath = SVGPathCache.shared.path(for: pathString)
        let sx = rect.width / 24.0
        let sy = rect.height / 24.0
        let transform = CGAffineTransform(translationX: rect.minX, y: rect.minY).scaledBy(x: sx, y: sy)
        return basePath.applying(transform)
    }
}

private final class SVGPathCache: @unchecked Sendable {
    static let shared = SVGPathCache()
    private let lock = NSLock()
    private var cache: [String: Path] = [:]

    func path(for svg: String) -> Path {
        lock.lock()
        if let existing = cache[svg] {
            lock.unlock()
            return existing
        }
        lock.unlock()

        let parsed = SVGPathParser.parse(svg)
        lock.lock()
        cache[svg] = parsed
        lock.unlock()
        return parsed
    }
}

// MARK: - Complete SVG Path Data Parser (Supports M/L/H/V/C/S/Q/T/A/Z)

enum SVGPathParser {
    static func parse(_ d: String) -> Path {
        var path = Path()
        var scanner = SVGScanner(d)

        var current = CGPoint.zero
        var subpathStart = CGPoint.zero
        var lastControl: CGPoint?
        var lastCommand: Character = " "

        while let cmd = scanner.nextCommand(fallback: lastCommand) {
            let isRel = cmd.isLowercase
            let upper = Character(cmd.uppercased())

            switch upper {
            case "M":
                guard let x = scanner.nextNumber(), let y = scanner.nextNumber() else { break }
                let pt = isRel ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
                path.move(to: pt)
                current = pt
                subpathStart = pt
                lastControl = nil
                lastCommand = isRel ? "l" : "L"
                continue

            case "L":
                guard let x = scanner.nextNumber(), let y = scanner.nextNumber() else { break }
                let pt = isRel ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
                path.addLine(to: pt)
                current = pt
                lastControl = nil

            case "H":
                guard let x = scanner.nextNumber() else { break }
                let pt = CGPoint(x: isRel ? current.x + x : x, y: current.y)
                path.addLine(to: pt)
                current = pt
                lastControl = nil

            case "V":
                guard let y = scanner.nextNumber() else { break }
                let pt = CGPoint(x: current.x, y: isRel ? current.y + y : y)
                path.addLine(to: pt)
                current = pt
                lastControl = nil

            case "C":
                guard let x1 = scanner.nextNumber(), let y1 = scanner.nextNumber(),
                      let x2 = scanner.nextNumber(), let y2 = scanner.nextNumber(),
                      let x = scanner.nextNumber(), let y = scanner.nextNumber()
                else { break }
                let ox = isRel ? current.x : 0
                let oy = isRel ? current.y : 0
                let c1 = CGPoint(x: ox + x1, y: oy + y1)
                let c2 = CGPoint(x: ox + x2, y: oy + y2)
                let end = CGPoint(x: ox + x, y: oy + y)
                path.addCurve(to: end, control1: c1, control2: c2)
                lastControl = c2
                current = end

            case "S":
                guard let x2 = scanner.nextNumber(), let y2 = scanner.nextNumber(),
                      let x = scanner.nextNumber(), let y = scanner.nextNumber()
                else { break }
                let ox = isRel ? current.x : 0
                let oy = isRel ? current.y : 0
                let c1: CGPoint
                if ("CcSs").contains(lastCommand), let lc = lastControl {
                    c1 = CGPoint(x: 2 * current.x - lc.x, y: 2 * current.y - lc.y)
                } else {
                    c1 = current
                }
                let c2 = CGPoint(x: ox + x2, y: oy + y2)
                let end = CGPoint(x: ox + x, y: oy + y)
                path.addCurve(to: end, control1: c1, control2: c2)
                lastControl = c2
                current = end

            case "Q":
                guard let x1 = scanner.nextNumber(), let y1 = scanner.nextNumber(),
                      let x = scanner.nextNumber(), let y = scanner.nextNumber()
                else { break }
                let ox = isRel ? current.x : 0
                let oy = isRel ? current.y : 0
                let c1 = CGPoint(x: ox + x1, y: oy + y1)
                let end = CGPoint(x: ox + x, y: oy + y)
                path.addQuadCurve(to: end, control: c1)
                lastControl = c1
                current = end

            case "T":
                guard let x = scanner.nextNumber(), let y = scanner.nextNumber() else { break }
                let ox = isRel ? current.x : 0
                let oy = isRel ? current.y : 0
                let c1: CGPoint
                if ("QqTt").contains(lastCommand), let lc = lastControl {
                    c1 = CGPoint(x: 2 * current.x - lc.x, y: 2 * current.y - lc.y)
                } else {
                    c1 = current
                }
                let end = CGPoint(x: ox + x, y: oy + y)
                path.addQuadCurve(to: end, control: c1)
                lastControl = c1
                current = end

            case "A":
                guard let rx = scanner.nextNumber(),
                      let ry = scanner.nextNumber(),
                      let xAxisRotation = scanner.nextNumber(),
                      let largeArcFlag = scanner.nextFlag(),
                      let sweepFlag = scanner.nextFlag(),
                      let x = scanner.nextNumber(),
                      let y = scanner.nextNumber()
                else { break }
                let end = isRel ? CGPoint(x: current.x + x, y: current.y + y) : CGPoint(x: x, y: y)
                addSVGArc(
                    to: &path,
                    from: current,
                    end: end,
                    rx: abs(rx),
                    ry: abs(ry),
                    phiDegrees: xAxisRotation,
                    largeArc: largeArcFlag,
                    sweep: sweepFlag
                )
                current = end
                lastControl = nil

            case "Z":
                path.closeSubpath()
                current = subpathStart
                lastControl = nil

            default:
                break
            }

            lastCommand = cmd
        }

        return path
    }

    private static func addSVGArc(
        to path: inout Path,
        from p1: CGPoint,
        end p2: CGPoint,
        rx rawRx: CGFloat,
        ry rawRy: CGFloat,
        phiDegrees: CGFloat,
        largeArc: Bool,
        sweep: Bool
    ) {
        if p1 == p2 { return }
        if rawRx == 0 || rawRy == 0 {
            path.addLine(to: p2)
            return
        }

        var rx = rawRx
        var ry = rawRy
        let phi = phiDegrees * .pi / 180.0
        let cosPhi = cos(phi)
        let sinPhi = sin(phi)

        let dx2 = (p1.x - p2.x) / 2.0
        let dy2 = (p1.y - p2.y) / 2.0
        let x1p = cosPhi * dx2 + sinPhi * dy2
        let y1p = -sinPhi * dx2 + cosPhi * dy2

        var rxSq = rx * rx
        var rySq = ry * ry
        let x1pSq = x1p * x1p
        let y1pSq = y1p * y1p

        let radiiCheck = x1pSq / rxSq + y1pSq / rySq
        if radiiCheck > 1.0 {
            let scale = sqrt(radiiCheck)
            rx *= scale
            ry *= scale
            rxSq = rx * rx
            rySq = ry * ry
        }

        let sign: CGFloat = (largeArc == sweep) ? -1.0 : 1.0
        let num = max(0.0, rxSq * rySq - rxSq * y1pSq - rySq * x1pSq)
        let den = rxSq * y1pSq + rySq * x1pSq
        let coef = den == 0 ? 0 : sign * sqrt(num / den)

        let cxp = coef * ((rx * y1p) / ry)
        let cyp = coef * (-(ry * x1p) / rx)

        let cx = cosPhi * cxp - sinPhi * cyp + (p1.x + p2.x) / 2.0
        let cy = sinPhi * cxp + cosPhi * cyp + (p1.y + p2.y) / 2.0

        func vectorAngle(_ ux: CGFloat, _ uy: CGFloat, _ vx: CGFloat, _ vy: CGFloat) -> CGFloat {
            let dot = ux * vx + uy * vy
            let len = sqrt(ux * ux + uy * uy) * sqrt(vx * vx + vy * vy)
            guard len > 0 else { return 0 }
            let clamped = max(-1.0, min(1.0, dot / len))
            let angle = acos(clamped)
            return (ux * vy - uy * vx) < 0 ? -angle : angle
        }

        let ux = (x1p - cxp) / rx
        let uy = (y1p - cyp) / ry
        let vx = (-x1p - cxp) / rx
        let vy = (-y1p - cyp) / ry

        let theta1 = vectorAngle(1, 0, ux, uy)
        var dTheta = vectorAngle(ux, uy, vx, vy)

        if !sweep && dTheta > 0 {
            dTheta -= 2 * .pi
        } else if sweep && dTheta < 0 {
            dTheta += 2 * .pi
        }

        let segments = max(1, Int(ceil(abs(dTheta) / (.pi / 2.0))))
        let delta = dTheta / CGFloat(segments)
        let t = (4.0 / 3.0) * tan(delta / 4.0)

        for i in 0..<segments {
            let a1 = theta1 + CGFloat(i) * delta
            let a2 = a1 + delta

            let cos1 = cos(a1), sin1 = sin(a1)
            let cos2 = cos(a2), sin2 = sin(a2)

            let e1x = cos1 - t * sin1
            let e1y = sin1 + t * cos1
            let e2x = cos2 + t * sin2
            let e2y = sin2 - t * cos2

            func mapPoint(_ px: CGFloat, _ py: CGFloat) -> CGPoint {
                let sx = px * rx
                let sy = py * ry
                return CGPoint(
                    x: cosPhi * sx - sinPhi * sy + cx,
                    y: sinPhi * sx + cosPhi * sy + cy
                )
            }

            let c1 = mapPoint(e1x, e1y)
            let c2 = mapPoint(e2x, e2y)
            let endPt = mapPoint(cos2, sin2)
            path.addCurve(to: endPt, control1: c1, control2: c2)
        }
    }
}

private struct SVGScanner {
    private let chars: [Character]
    private var idx: Int = 0

    init(_ str: String) {
        self.chars = Array(str)
    }

    private mutating func skipSeparators() {
        while idx < chars.count {
            let c = chars[idx]
            if c.isWhitespace || c == "," {
                idx += 1
            } else {
                break
            }
        }
    }

    mutating func nextCommand(fallback: Character) -> Character? {
        skipSeparators()
        guard idx < chars.count else { return nil }
        let c = chars[idx]
        if c.isLetter && c != "e" && c != "E" {
            idx += 1
            return c
        }
        return fallback == " " ? nil : fallback
    }

    mutating func nextFlag() -> Bool? {
        skipSeparators()
        guard idx < chars.count else { return nil }
        let c = chars[idx]
        if c == "0" {
            idx += 1
            return false
        }
        if c == "1" {
            idx += 1
            return true
        }
        if let n = nextNumber() {
            return n != 0
        }
        return nil
    }

    mutating func nextNumber() -> CGFloat? {
        skipSeparators()
        guard idx < chars.count else { return nil }

        let start = idx
        if chars[idx] == "+" || chars[idx] == "-" {
            idx += 1
        }

        var hasDigits = false
        while idx < chars.count && chars[idx].isNumber {
            idx += 1
            hasDigits = true
        }

        if idx < chars.count && chars[idx] == "." {
            idx += 1
            while idx < chars.count && chars[idx].isNumber {
                idx += 1
                hasDigits = true
            }
        }

        guard hasDigits else {
            idx = start
            return nil
        }

        if idx < chars.count && (chars[idx] == "e" || chars[idx] == "E") {
            let expStart = idx
            idx += 1
            if idx < chars.count && (chars[idx] == "+" || chars[idx] == "-") {
                idx += 1
            }
            var expDigits = false
            while idx < chars.count && chars[idx].isNumber {
                idx += 1
                expDigits = true
            }
            if !expDigits {
                idx = expStart
            }
        }

        let str = String(chars[start..<idx])
        return Double(str).map { CGFloat($0) }
    }
}

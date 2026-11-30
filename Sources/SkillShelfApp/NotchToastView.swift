import SwiftUI
import Observation

@MainActor
@Observable
final class NotchToastViewModel {
    var payload = NotchToastPayload(
        title: "SkillShelf Ready",
        subtitle: "Watching agent skills",
        symbol: "sparkles"
    )
    var isPresented: Bool = false
    /// Physical hardware notch height (`screen.safeAreaInsets.top`), reserved as solid black
    /// so content renders cleanly in the drop-down chin just below the non-screen camera bezel.
    var hardwareNotchHeight: CGFloat = 0
}

/// MacBook notch-hugged Dynamic Island shape: concave top outer ears seamlessly meeting
/// the top edge of the display, with smooth rounded bottom corners.
struct NotchIslandShape: Shape {
    var topEarRadius: CGFloat = 12
    var bottomCornerRadius: CGFloat = 16

    func path(in rect: CGRect) -> Path {
        let ear = min(topEarRadius, rect.height * 0.45)
        let r = min(bottomCornerRadius, rect.height * 0.6)
        let left = rect.minX + ear
        let right = rect.maxX - ear
        let top = rect.minY
        let bottom = rect.maxY

        var p = Path()
        p.move(to: CGPoint(x: rect.minX, y: top))
        p.addQuadCurve(
            to: CGPoint(x: left, y: top + ear),
            control: CGPoint(x: left, y: top)
        )
        p.addLine(to: CGPoint(x: left, y: bottom - r))
        p.addQuadCurve(
            to: CGPoint(x: left + r, y: bottom),
            control: CGPoint(x: left, y: bottom)
        )
        p.addLine(to: CGPoint(x: right - r, y: bottom))
        p.addQuadCurve(
            to: CGPoint(x: right, y: bottom - r),
            control: CGPoint(x: right, y: bottom)
        )
        p.addLine(to: CGPoint(x: right, y: top + ear))
        p.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: top),
            control: CGPoint(x: right, y: top)
        )
        p.closeSubpath()
        return p
    }
}

/// GPU-only 3pt progress bar:
/// - Determinate mode animates `scaleEffect(x:anchor:.leading)` with strong custom ease-out (zero layout recalc).
/// - Indeterminate mode glides with constant `.linear` motion (zero end-stall).
private struct NotchProgressBar: View {
    let progress: Double?
    let color: Color
    let reduceMotion: Bool

    @State private var isGliding: Bool = false

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(Color.white.opacity(0.14))

                if let progress {
                    let clamped = max(0.05, min(1.0, progress))
                    Capsule()
                        .fill(color)
                        .scaleEffect(x: clamped, y: 1.0, anchor: .leading)
                        .animation(
                            reduceMotion ? nil : SkillemetryMotion.easeOut(duration: 0.22),
                            value: clamped
                        )
                } else {
                    let barWidth = geo.size.width * 0.34
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [color.opacity(0.15), color, color.opacity(0.15)],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: barWidth)
                        .offset(
                            x: reduceMotion
                                ? (geo.size.width - barWidth) * 0.5
                                : (isGliding ? geo.size.width + barWidth * 0.25 : -barWidth)
                        )
                        .onAppear {
                            guard !reduceMotion else { return }
                            isGliding = false
                            withAnimation(.linear(duration: 0.9).repeatForever(autoreverses: false)) {
                                isGliding = true
                            }
                        }
                }
            }
            .clipShape(Capsule())
        }
        .frame(height: 3)
    }
}

/// True MacBook Notch Dynamic Island HUD:
/// - Enters with an interruptible Apple spring emerging vertically from behind the hardware notch (no text squish).
/// - Exits asymmetrically faster with strong custom ease-out (`140ms`).
struct NotchToastView: View {
    let viewModel: NotchToastViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var accentColor: Color {
        if viewModel.payload.isWarning { return .orange }
        if viewModel.payload.isLoading { return Color(red: 0.25, green: 0.62, blue: 1.0) }
        if viewModel.payload.symbol.contains("checkmark") { return Color(red: 0.22, green: 0.84, blue: 0.44) }
        return Color(red: 0.35, green: 0.68, blue: 1.0)
    }

    private var showsProgressBar: Bool {
        viewModel.payload.isLoading || viewModel.payload.progress != nil
    }

    private var islandAnimation: Animation {
        if reduceMotion {
            return .easeOut(duration: SkillemetryMotion.reducedMotionFadeDuration)
        }
        return viewModel.isPresented
            ? .spring(duration: 0.24, bounce: 0.0)
            : SkillemetryMotion.easeOut(duration: 0.14)
    }

    var body: some View {
        let shape = NotchIslandShape(topEarRadius: 12, bottomCornerRadius: 16)

        VStack(spacing: 0) {
            // Solid black area hugging the physical MacBook camera notch (0pt on non-notched displays)
            if viewModel.hardwareNotchHeight > 0 {
                Spacer()
                    .frame(height: viewModel.hardwareNotchHeight)
            }

            // Fixed 44pt chin below the hardware notch so loading -> done never pops window height
            VStack(spacing: 6) {
                HStack(spacing: 10) {
                    Image(systemName: viewModel.payload.symbol)
                        .font(.system(size: 13.5, weight: .semibold))
                        .foregroundStyle(accentColor)
                        .frame(width: 18, height: 18)

                    Text(viewModel.payload.title)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(1)

                    Spacer(minLength: 12)

                    Text(viewModel.payload.subtitle)
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(accentColor)
                        .lineLimit(1)
                }

                if showsProgressBar {
                    NotchProgressBar(
                        progress: viewModel.payload.progress,
                        color: accentColor,
                        reduceMotion: reduceMotion
                    )
                    .transition(.opacity)
                }
            }
            .padding(.horizontal, 26)
            .frame(height: 44)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(shape.fill(Color.black))
        .overlay(
            shape.stroke(
                LinearGradient(
                    colors: [
                        accentColor.opacity(0.12),
                        accentColor.opacity(0.65),
                        accentColor.opacity(0.12)
                    ],
                    startPoint: .leading,
                    endPoint: .trailing
                ),
                lineWidth: 1.1
            )
        )
        .shadow(color: .black.opacity(0.45), radius: 12, y: 5)
        .compositingGroup()
        .opacity(viewModel.isPresented ? 1 : 0)
        .scaleEffect(viewModel.isPresented || reduceMotion ? 1.0 : 0.96, anchor: .top)
        .offset(y: viewModel.isPresented || reduceMotion ? 0 : -46)
        .animation(islandAnimation, value: viewModel.isPresented)
        .animation(SkillemetryMotion.easeOut(duration: 0.16), value: accentColor)
        .padding(.bottom, 12)
    }
}

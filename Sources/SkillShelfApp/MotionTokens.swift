import AppKit
import QuartzCore
import SwiftUI

/// Centralized motion tokens for SkillShelf macOS.
///
/// Curves and timing rules follow design-engineering principles:
/// - Strong custom ease-out (`0.23, 1, 0.32, 1`) for entering/exiting UI so motion starts immediately on frame 1.
/// - Sub-200ms UI durations with asymmetric timing (exits snap faster than enters).
/// - Zero animation on keyboard-initiated high-frequency surfaces (`⌘K`, `⌘⇧S`, arrow-key list navigation).
/// - GPU-only properties (`transform`, `opacity`) and full `Reduce Motion` support.
@MainActor
enum SkillemetryMotion {
    // MARK: - Curves

    static func easeOut(duration: Double) -> Animation {
        .timingCurve(0.23, 1.0, 0.32, 1.0, duration: duration)
    }

    static func easeInOut(duration: Double) -> Animation {
        .timingCurve(0.77, 0.0, 0.175, 1.0, duration: duration)
    }

    static var caEaseOut: CAMediaTimingFunction {
        CAMediaTimingFunction(controlPoints: 0.23, 1.0, 0.32, 1.0)
    }

    // MARK: - Durations (seconds)

    static let modalEnterDuration: Double = 0.18
    static let modalExitDuration: Double = 0.11

    static let popoverEnterDuration: Double = 0.13
    static let popoverExitDuration: Double = 0.18
    static let commandExitDuration: Double = 0.18

    static let panelExpandDuration: Double = 0.16
    static let panelCollapseDuration: Double = 0.11

    static let toastEnterDuration: Double = 0.18
    static let toastExitDuration: Double = 0.11

    static let disclosureExpandDuration: Double = 0.16
    static let disclosureCollapseDuration: Double = 0.11

    static let hoverDuration: Double = 0.12
    static let pressDuration: Double = 0.12
    static let reducedMotionFadeDuration: Double = 0.10

    // MARK: - Ready-Made Animations

    static func modal(presenting: Bool, reduceMotion: Bool) -> Animation {
        if reduceMotion {
            return .easeOut(duration: reducedMotionFadeDuration)
        }
        return easeOut(duration: presenting ? modalEnterDuration : modalExitDuration)
    }

    static func disclosure(expanding: Bool, reduceMotion: Bool) -> Animation {
        if reduceMotion {
            return .easeOut(duration: reducedMotionFadeDuration)
        }
        return easeOut(duration: expanding ? disclosureExpandDuration : disclosureCollapseDuration)
    }

    static func toast(presenting: Bool, reduceMotion: Bool) -> Animation {
        if reduceMotion {
            return .easeOut(duration: reducedMotionFadeDuration)
        }
        return easeOut(duration: presenting ? toastEnterDuration : toastExitDuration)
    }

    static var hover: Animation {
        easeOut(duration: hoverDuration)
    }

    static var press: Animation {
        easeOut(duration: pressDuration)
    }

    static var prefersReducedMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }
}

/// Immediate press feedback with an eased release for custom buttons.
struct TactilePressButtonStyle: ButtonStyle {
    var pressedScale: CGFloat = 0.97
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? pressedScale : 1.0)
            .opacity(configuration.isPressed ? 0.88 : 1.0)
            .animation(configuration.isPressed ? nil : SkillemetryMotion.press, value: configuration.isPressed)
    }
}

/// GPU-composited in-window modal overlay replacing AppKit's slow linear `.sheet()` animation.
///
/// - Enters from `scale(0.965)` + `4pt` vertical lift + `opacity(0)` in `180ms` strong ease-out.
/// - Exits asymmetrically faster (`110ms`) to `scale(0.975)` + `opacity(0)`.
/// - Supports `isInstant = true` (0ms) for keyboard-triggered command palettes (`⌘K`).
/// - Releases hit testing immediately on dismiss so the user can interact underneath without waiting.
struct FastModalHost<ModalContent: View>: View {
    let isPresented: Bool
    var isInstant: Bool = false
    var fadesOutOnDismiss: Bool = false
    let maxWidth: CGFloat
    let maxHeight: CGFloat
    let onDismiss: () -> Void
    @ViewBuilder let modalContent: () -> ModalContent

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var activeAnimation: Animation? {
        if isInstant {
            guard fadesOutOnDismiss, !isPresented else { return nil }
            let duration = reduceMotion
                ? SkillemetryMotion.reducedMotionFadeDuration
                : SkillemetryMotion.commandExitDuration
            return SkillemetryMotion.easeOut(duration: duration)
        }
        return SkillemetryMotion.modal(presenting: isPresented, reduceMotion: reduceMotion)
    }

    private var backdropTransition: AnyTransition {
        if isInstant {
            return fadesOutOnDismiss ? .asymmetric(insertion: .identity, removal: .opacity) : .identity
        }
        return .opacity
    }

    private var modalTransition: AnyTransition {
        if isInstant {
            return fadesOutOnDismiss ? .asymmetric(insertion: .identity, removal: .opacity) : .identity
        }
        if reduceMotion {
            return .opacity
        }
        return .asymmetric(
            insertion: .opacity
                .combined(with: .scale(scale: 0.965, anchor: .center))
                .combined(with: .offset(y: 4)),
            removal: .opacity
                .combined(with: .scale(scale: 0.975, anchor: .center))
                .combined(with: .offset(y: 2))
        )
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack {
                if isPresented {
                    Color.black.opacity(colorScheme == .dark ? 0.46 : 0.24)
                        .ignoresSafeArea()
                        .contentShape(Rectangle())
                        .onTapGesture { onDismiss() }
                        .transition(backdropTransition)

                    let topClearance: CGFloat = 16
                    let bottomClearance: CGFloat = 24
                    let w = min(maxWidth, max(360, proxy.size.width - 48))
                    let h = min(maxHeight, max(300, proxy.size.height - topClearance - bottomClearance))

                    modalContent()
                        .frame(width: w, height: h)
                        .background(Color(nsColor: .windowBackgroundColor))
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(
                                    colorScheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.12),
                                    lineWidth: 1
                                )
                        )
                        .shadow(color: .black.opacity(colorScheme == .dark ? 0.52 : 0.24), radius: 28, y: 12)
                        .compositingGroup()
                        .padding(.top, topClearance)
                        .padding(.bottom, bottomClearance)
                        .transition(modalTransition)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(activeAnimation, value: isPresented)
        }
        .allowsHitTesting(isPresented)
    }
}

/// Identifiable-item variant of `FastModalHost` that keeps the outgoing item alive during the 110ms exit animation.
struct FastItemModalHost<Item: Identifiable, ModalContent: View>: View {
    let item: Item?
    var itemRevision = 0
    let maxWidth: CGFloat
    let maxHeight: CGFloat
    let onDismiss: () -> Void
    @ViewBuilder let modalContent: (Item) -> ModalContent

    @State private var retainedItem: Item?

    private struct ItemRevision: Equatable {
        let id: Item.ID?
        let revision: Int
    }

    var body: some View {
        FastModalHost(
            isPresented: item != nil,
            isInstant: false,
            maxWidth: maxWidth,
            maxHeight: maxHeight,
            onDismiss: onDismiss
        ) {
            if let current = item ?? retainedItem {
                modalContent(current)
            }
        }
        .onChange(of: ItemRevision(id: item?.id, revision: itemRevision), initial: true) {
            if let item {
                retainedItem = item
            }
        }
    }
}

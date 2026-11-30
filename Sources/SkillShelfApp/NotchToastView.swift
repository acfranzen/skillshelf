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
}

/// Native macOS 26 Liquid Glass floating capsule HUD notification with GPU-composited drop/retract motion.
struct NotchToastView: View {
    let viewModel: NotchToastViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 10) {
            Group {
                if viewModel.payload.isLoading {
                    if let progress = viewModel.payload.progress {
                        ProgressView(value: progress)
                    } else {
                        ProgressView()
                    }
                } else {
                    Image(systemName: viewModel.payload.symbol)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(viewModel.payload.isWarning ? Color.orange : Color.accentColor)
                }
            }
            .controlSize(.small)
            .frame(width: 24, height: 24)

            VStack(alignment: .leading, spacing: 1) {
                Text(viewModel.payload.title)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Text(viewModel.payload.subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .frame(width: 336, height: 50)
        .glassEffect(.regular, in: .capsule)
        .compositingGroup()
        .opacity(viewModel.isPresented ? 1 : 0)
        .scaleEffect(viewModel.isPresented || reduceMotion ? 1.0 : 0.96, anchor: .top)
        .offset(y: viewModel.isPresented || reduceMotion ? 0 : -8)
        .animation(
            SkillemetryMotion.toast(presenting: viewModel.isPresented, reduceMotion: reduceMotion),
            value: viewModel.isPresented
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .padding(.top, 8)
    }
}

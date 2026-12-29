import ActivityKit
import SwiftUI
import WidgetKit

struct DownloadLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: DownloadActivityAttributes.self) { context in
            DownloadCard(state: context.state, isStale: context.isStale)
                .activityBackgroundTint(Color(white: 0.12))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.bottom) {
                    DownloadSummary(state: context.state, isStale: context.isStale)
                }
            } compactLeading: {
                Image(systemName: "arrow.down.circle")
            } compactTrailing: {
                Text(context.state.progress, format: .percent.precision(.fractionLength(0)))
                    .monospacedDigit()
            } minimal: {
                Image(systemName: "arrow.down.circle")
            }
        }
    }
}

private struct DownloadCard: View {
    let state: DownloadActivityAttributes.ContentState
    let isStale: Bool

    var body: some View {
        HStack(alignment: .bottom, spacing: 12) {
            DownloadSummary(state: state, isStale: isStale)
            VStack(alignment: .trailing) {
                if state.otherCount > 0 {
                    Text("+\(state.otherCount) more")
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.7))
                    Spacer(minLength: 4)
                }
                Image("CardIcon")
                    .resizable()
                    .frame(width: 24, height: 24)
                    .clipShape(.circle)
                    .accessibilityHidden(true)
            }
            .fixedSize()
        }
        .foregroundStyle(.white)
        .padding(16)
        .background(alignment: .leading) {
            GeometryReader { proxy in
                Color(red: 0.12, green: 0.27, blue: 0.5)
                    .frame(width: proxy.size.width * state.progress)
            }
        }
    }
}

private struct DownloadSummary: View {
    let state: DownloadActivityAttributes.ContentState
    let isStale: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(state.title)
                .font(.headline)
                .lineLimit(2)
            Text(isStale ? "Open Synq to update" : state.detail)
                .font(.subheadline)
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

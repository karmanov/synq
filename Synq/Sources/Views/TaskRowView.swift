import SwiftUI
import SynqKit

struct TaskRowView: View {
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let task: DownloadTask

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                statusIcon
                    .font(.title3)
                    .frame(width: 24, height: 24)

                VStack(alignment: .leading, spacing: 3) {
                    Text(task.title)
                        .font(.headline)
                        .lineLimit(2)

                    // Use more lines rather than break words when the row is narrow or text is large.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 6) {
                            statusText
                            separator
                            typeText
                            if task.size > 0 {
                                separator
                                sizeText
                            }
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                statusText
                                separator
                                typeText
                            }
                            if task.size > 0 { sizeText }
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            statusText
                            typeText
                            if task.size > 0 { sizeText }
                        }
                    }

                    // At accessibility sizes the text above needs the full row width.
                    if dynamicTypeSize.isAccessibilitySize {
                        percentageText
                    }
                }

                if !dynamicTypeSize.isAccessibilitySize {
                    Spacer(minLength: 4)
                    percentageText
                }
            }

            ProgressView(value: task.progress)
                .tint(statusColor)

            if task.downloadSpeed > 0 || task.uploadSpeed > 0 || task.etaSeconds != nil {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        speedLabels
                        Spacer()
                        etaLabel
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        speedLabels
                        etaLabel
                    }
                }
                .labelStyle(CompactLabelStyle())
            } else if let errorMessage = task.statusExtra?.errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .lineLimit(2)
            }
        }
        .padding(.vertical, 4)
        // Start every separator at the title: 24 pt icon + 10 pt spacing.
        .alignmentGuide(.listRowSeparatorLeading) { _ in 34 }
    }

    private var statusText: some View {
        Text(task.status.displayName)
            .font(.caption.weight(.medium))
            .foregroundStyle(statusColor)
    }

    private var typeText: some View {
        Text(task.type.displayName)
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    private var percentageText: some View {
        Text(SynqFormatters.percentage(task.progress))
            .font(.subheadline.weight(.semibold))
            .monospacedDigit()
            .foregroundStyle(.secondary)
    }

    private var separator: some View {
        Text("•")
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    private var sizeText: some View {
        Text("\(SynqFormatters.byteCount(task.downloadedBytes)) / \(SynqFormatters.byteCount(task.size))")
            .font(.caption)
            .foregroundStyle(.secondary)
            .monospacedDigit()
    }

    @ViewBuilder
    private var speedLabels: some View {
        if task.downloadSpeed > 0 {
            Label(SynqFormatters.speed(task.downloadSpeed), systemImage: "arrow.down")
                .font(.caption)
                .foregroundStyle(.blue)
                .monospacedDigit()
        }
        if task.uploadSpeed > 0 {
            Label(SynqFormatters.speed(task.uploadSpeed), systemImage: "arrow.up")
                .font(.caption)
                .foregroundStyle(.green)
                .monospacedDigit()
        }
    }

    @ViewBuilder
    private var etaLabel: some View {
        if let eta = task.etaSeconds {
            Label(SynqFormatters.eta(eta), systemImage: "clock")
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
    }

    private var statusColor: Color {
        switch task.status {
        case .downloading, .waiting, .filehostingWaiting, .hashChecking:
            .blue
        case .seeding:
            .green
        case .finished, .finishing, .extracting:
            .teal
        case .paused:
            .orange
        case .error:
            .red
        case .unknown:
            .secondary
        }
    }

    @ViewBuilder
    private var statusIcon: some View {
        switch task.status {
        case .downloading:
            Image(systemName: "arrow.down.circle.fill")
                .foregroundStyle(.blue)
        case .seeding:
            Image(systemName: "arrow.up.circle.fill")
                .foregroundStyle(.green)
        case .finished, .finishing, .extracting:
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(.teal)
        case .paused:
            Image(systemName: "pause.circle.fill")
                .foregroundStyle(.orange)
        case .waiting, .filehostingWaiting, .hashChecking:
            Image(systemName: "clock.fill")
                .foregroundStyle(.blue)
        case .error:
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.red)
        case .unknown:
            Image(systemName: "questionmark.circle.fill")
                .foregroundStyle(.secondary)
        }
    }
}

/// The default label style inside a `List` wraps instead of reporting its full width, which defeats `ViewThatFits`.
struct CompactLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon
            configuration.title
        }
    }
}

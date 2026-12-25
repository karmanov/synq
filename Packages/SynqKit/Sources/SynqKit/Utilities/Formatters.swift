import Foundation

public enum SynqFormatters {
    public static func byteCount(_ bytes: Int64) -> String {
        let formatter = ByteCountFormatter()
        formatter.allowedUnits = [.useBytes, .useKB, .useMB, .useGB, .useTB]
        formatter.countStyle = .file
        return formatter.string(fromByteCount: max(0, bytes))
    }

    public static func speed(_ bytesPerSecond: Int64) -> String {
        guard bytesPerSecond > 0 else { return "0 B/s" }
        return "\(byteCount(bytesPerSecond))/s"
    }

    public static func percentage(_ fraction: Double) -> String {
        let clamped = min(max(fraction, 0.0), 1.0)
        return clamped.formatted(.percent.precision(.fractionLength(0...1)))
    }

    public static func eta(_ seconds: TimeInterval?) -> String {
        guard let seconds, seconds.isFinite, seconds > 0 else {
            return "—"
        }
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = seconds >= 86400
            ? [.day, .hour]
            : (seconds >= 3600 ? [.hour, .minute] : [.minute, .second])
        formatter.unitsStyle = .abbreviated
        formatter.maximumUnitCount = 2
        return formatter.string(from: seconds) ?? "—"
    }

    public static func ratio(_ ratio: Double?) -> String {
        guard let ratio, ratio.isFinite else { return "—" }
        return String(format: "%.2f", ratio)
    }
}

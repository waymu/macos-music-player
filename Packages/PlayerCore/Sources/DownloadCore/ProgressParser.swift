import Foundation

/// Download progress reported by yt-dlp through the app's progress template.
public struct DownloadProgress: Sendable, Equatable, Codable {
    public var downloadedBytes: Int64
    /// Exact total, or yt-dlp's estimate when ``isEstimate`` (DASH streams often only have an estimate).
    public var totalBytes: Int64?
    public var isEstimate: Bool
    /// Bytes per second.
    public var speed: Double?
    /// Seconds left.
    public var eta: Int?

    public init(downloadedBytes: Int64, totalBytes: Int64? = nil, isEstimate: Bool = false, speed: Double? = nil, eta: Int? = nil) {
        self.downloadedBytes = downloadedBytes; self.totalBytes = totalBytes; self.isEstimate = isEstimate
        self.speed = speed; self.eta = eta
    }

    /// 0…1, or `nil` when the size isn't known.
    public var fraction: Double? {
        guard let totalBytes, totalBytes > 0 else { return nil }
        return min(1, max(0, Double(downloadedBytes) / Double(totalBytes)))
    }
}

/// Parses yt-dlp progress lines printed with ``template``.
public enum ProgressParser {
    /// The marker that starts every progress line.
    public static let marker = "[smp]"

    /// `--progress-template` value: downloaded, total, estimated total, speed, ETA (each a number or `NA`).
    public static let template = "download:\(marker) %(progress.downloaded_bytes)s %(progress.total_bytes)s "
        + "%(progress.total_bytes_estimate)s %(progress.speed)s %(progress.eta)s"

    /// The progress in a line, or `nil` if it isn't a well-formed progress line.
    public static func parse(_ line: String) -> DownloadProgress? {
        guard let range = line.range(of: marker) else { return nil }
        let fields = line[range.upperBound...].split(whereSeparator: \.isWhitespace).map(String.init)
        guard fields.count >= 5, let downloaded = number(fields[0]).flatMap(int64) else { return nil }
        let total = number(fields[1]).flatMap(int64).flatMap { $0 > 0 ? $0 : nil }
        let estimate = number(fields[2]).flatMap(int64).flatMap { $0 > 0 ? $0 : nil }
        let speed = number(fields[3]).flatMap { $0 >= 0 ? $0 : nil }
        let eta = number(fields[4]).flatMap { $0 >= 0 && $0 < 1e7 ? Int($0) : nil }
        return DownloadProgress(
            downloadedBytes: downloaded, totalBytes: total ?? estimate, isEstimate: total == nil && estimate != nil,
            speed: speed, eta: eta
        )
    }

    private static func number(_ text: String) -> Double? {
        guard text != "NA", text != "None", let value = Double(text), value.isFinite else { return nil }
        return value
    }

    private static func int64(_ value: Double) -> Int64? {
        guard value >= 0, value < 9e18 else { return nil }
        return Int64(value)
    }
}

import Foundation

/// #197: the timings the signposts record, kept somewhere a person with only a phone can reach.
///
/// The system log needs a Mac and Console to read, and a sideloaded build on a phone has neither, so
/// asking someone to "send the log" was asking for something they could not do. The same lines are
/// written here as well, and the Diagnostics screen hands them out as a text file through the share
/// sheet.
///
/// Nothing is written unless the diagnostic flag is on, and the file keeps only the most recent
/// lines so it can never grow without bound.
enum WalkthroughTimingsLog {
    static let fileName = "walkthrough-timings.log"
    /// The oldest lines are dropped past this. A single walkthrough is a handful of entries, so this
    /// is several sessions' worth.
    static let maximumLines = 400

    /// Where the log lives: Application Support inside the app's own container.
    static func fileURL(
        in directory: URL? = nil,
        fileManager: FileManager = .default
    ) -> URL {
        let base = directory
            ?? (try? fileManager.url(
                for: .applicationSupportDirectory,
                in: .userDomainMask,
                appropriateFor: nil,
                create: true
            ))
            ?? fileManager.temporaryDirectory
        return base.appendingPathComponent(fileName)
    }

    /// Records one measured step. A no-op unless the diagnostic flag is on.
    static func record(
        _ name: String,
        milliseconds: Double,
        enabled: Bool = WalkthroughSignposts.isEnabled(),
        in directory: URL? = nil,
        now: Date = .now,
        fileManager: FileManager = .default
    ) {
        guard enabled else { return }
        let line = "\(timestamp(now)) \(name) \(String(format: "%.1f", milliseconds))ms"
        append(line, in: directory, fileManager: fileManager)
    }

    /// Records a moment rather than a measurement: logging started, logging stopped, a restore ran.
    /// Gated like `record`, except that turning logging off still writes its own stop line, which is
    /// the one line that has to survive the flag going off.
    static func mark(
        _ name: String,
        enabled: Bool = WalkthroughSignposts.isEnabled(),
        in directory: URL? = nil,
        now: Date = .now,
        fileManager: FileManager = .default
    ) {
        guard enabled else { return }
        append("\(timestamp(now)) \(name)", in: directory, fileManager: fileManager)
    }

    /// The recorded lines, oldest first. Empty when nothing has been recorded.
    static func lines(
        in directory: URL? = nil,
        fileManager: FileManager = .default
    ) -> [String] {
        let url = fileURL(in: directory, fileManager: fileManager)
        guard let text = try? String(contentsOf: url, encoding: .utf8) else { return [] }
        return text.split(separator: "\n").map(String.init)
    }

    /// A dated copy for the share sheet, so the original keeps its order and is not handed out
    /// under a name that changes.
    static func exportURL(
        in directory: URL? = nil,
        now: Date = .now,
        fileManager: FileManager = .default
    ) throws -> URL {
        let stamp = timestamp(now).replacingOccurrences(of: ":", with: "-")
        let destination = fileManager.temporaryDirectory
            .appendingPathComponent("walkthrough-timings-\(stamp).txt")
        let body = lines(in: directory, fileManager: fileManager).joined(separator: "\n") + "\n"
        try body.write(to: destination, atomically: true, encoding: .utf8)
        return destination
    }

    static func clear(in directory: URL? = nil, fileManager: FileManager = .default) {
        try? fileManager.removeItem(at: fileURL(in: directory, fileManager: fileManager))
    }

    private static func append(_ line: String, in directory: URL?, fileManager: FileManager) {
        var current = lines(in: directory, fileManager: fileManager)
        current.append(line)
        if current.count > maximumLines {
            current.removeFirst(current.count - maximumLines)
        }
        let body = current.joined(separator: "\n") + "\n"
        try? body.write(to: fileURL(in: directory, fileManager: fileManager), atomically: true, encoding: .utf8)
    }

    private static func timestamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }
}

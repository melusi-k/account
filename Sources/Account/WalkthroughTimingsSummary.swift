import Foundation

/// #470: the recorded timings read as the screen shows them, rather than as one flat file.
///
/// The file is one line per event, ordered by time, and the screen used to show exactly that. A
/// measured step could therefore sit several screens away from the step beside it, with the markers
/// written around them in between. This reads the same lines into the two things the screen is for:
/// the measured steps, in the order an answer takes them, and the markers, newest first.
///
/// Nothing here changes what is recorded, and nothing here changes the export: that still hands out
/// the file exactly as it was written.
struct WalkthroughTimingsSummary: Equatable {
    /// One measured step. `milliseconds` is the latest reading, and is nil when the step has never
    /// been recorded in this file.
    struct Reading: Equatable, Identifiable {
        let name: String
        let milliseconds: Double?
        let count: Int

        var id: String { name }
        var isRecorded: Bool { milliseconds != nil }
    }

    /// Every measured step, in the order an answer takes them. All of them are present, recorded or
    /// not, so the screen always answers "what does an answer measure" rather than only "what was
    /// written last".
    let steps: [Reading]
    /// Every line that is not a measured step, newest first: the markers, and anything this screen
    /// does not recognise, which is shown rather than dropped.
    let markers: [String]
    /// How many lines the file holds, which is what the export hands out.
    let lineCount: Int

    init(lines: [String]) {
        var latest: [String: Double] = [:]
        var counts: [String: Int] = [:]
        var markerLines: [String] = []

        for line in lines {
            guard let parsed = Self.parse(line) else {
                markerLines.append(line)
                continue
            }
            guard Self.stepNames.contains(parsed.name) else {
                markerLines.append(line)
                continue
            }
            counts[parsed.name, default: 0] += 1
            if let milliseconds = parsed.milliseconds {
                latest[parsed.name] = milliseconds
            }
        }

        steps = Self.stepNames.map { name in
            Reading(name: name, milliseconds: latest[name], count: counts[name] ?? 0)
        }
        markers = markerLines.reversed()
        lineCount = lines.count
    }

    /// The measured steps, named once from the instrumentation itself so the screen and the file
    /// cannot drift apart.
    static let stepNames: [String] = WalkthroughSignposts.Step.all.map { String(describing: $0) }

    private struct Parsed {
        let name: String
        let milliseconds: Double?
    }

    /// A recorded line is `<timestamp> <name>` or `<timestamp> <name> <value>ms`. Anything else is
    /// not a line this screen can read, and the caller keeps it rather than losing it.
    private static func parse(_ line: String) -> Parsed? {
        let parts = line.split(separator: " ", omittingEmptySubsequences: true)
        guard parts.count >= 2 else { return nil }
        let name = String(parts[1])
        guard parts.count >= 3 else { return Parsed(name: name, milliseconds: nil) }
        let value = String(parts[2])
        guard value.hasSuffix("ms"), let milliseconds = Double(value.dropLast(2)) else { return nil }
        return Parsed(name: name, milliseconds: milliseconds)
    }
}

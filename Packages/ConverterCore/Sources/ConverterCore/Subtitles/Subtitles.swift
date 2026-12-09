import Foundation

/// Subtitles: a list of cues, each a stretch of text shown between two times.
///
/// SRT and WebVTT are both plain text, one cue per block:
///
///     SRT                                  WebVTT
///     1                                    WEBVTT
///     00:00:01,000 --> 00:00:03,500
///     Hello <i>there</i>                   00:00:01.000 --> 00:00:03.500 align:start
///                                          Hello <i>there</i>
///
/// The text keeps line breaks and the tags both formats share: `<i>`, `<b>` and `<u>`. Other
/// tags, such as WebVTT's voices and classes or SRT's `<font>`, keep their words but lose the tag.
struct Subtitles: Equatable {
    struct Cue: Equatable {
        /// In milliseconds from the start.
        var start: Int
        var end: Int
        /// The words, with line breaks and only `<i>`, `<b>` and `<u>` tags.
        var text: String
    }

    var cues: [Cue]

    enum Kind {
        case srt, vtt
    }

    // MARK: - Reading

    /// Reads subtitles from `text`.
    ///
    /// - Throws: `SubtitleError.noCues` if there's not a single cue in it.
    static func read(_ text: String, as kind: Kind) throws -> Subtitles {
        let lines =
            text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespaces) }

        var blocks: [[String]] = []
        var current: [String] = []
        for line in lines {
            if line.isEmpty {
                if !current.isEmpty { blocks.append(current) }
                current = []
            } else {
                current.append(line)
            }
        }
        if !current.isEmpty { blocks.append(current) }

        if kind == .vtt {
            guard let first = blocks.first?.first, first.hasPrefix("WEBVTT") else { throw SubtitleError.notWebVTT }
            blocks.removeFirst()
        }

        var cues: [Cue] = []
        for block in blocks {
            // The timing line is the first or, after a number or a name, the second.
            guard let timingIndex = block.prefix(2).firstIndex(where: { $0.contains("-->") }),
                let (start, end) = timing(block[timingIndex])
            else { continue }
            let body = block[(timingIndex + 1)...].map { tidy($0, from: kind) }
            cues.append(Cue(start: start, end: end, text: body.joined(separator: "\n")))
        }
        guard !cues.isEmpty else { throw SubtitleError.noCues }
        return Subtitles(cues: cues)
    }

    /// The start and end of a timing line such as "00:00:01,000 --> 00:00:03,500 align:start".
    private static func timing(_ line: String) -> (Int, Int)? {
        let halves = line.components(separatedBy: "-->")
        guard halves.count == 2,
            let start = time(halves[0].trimmingCharacters(in: .whitespaces)),
            let endText = halves[1].trimmingCharacters(in: .whitespaces).split(separator: " ").first,
            let end = time(String(endText))
        else { return nil }
        return (start, end)
    }

    /// Milliseconds from "01:02:03,456", "01:02:03.456" or "02:03.456" (WebVTT may leave out the
    /// hours).
    private static func time(_ text: String) -> Int? {
        let parts = text.replacingOccurrences(of: ",", with: ".").split(separator: ":")
        guard (2...3).contains(parts.count), let last = parts.last else { return nil }
        let secondsParts = last.split(separator: ".", omittingEmptySubsequences: false)
        guard let seconds = Int(secondsParts[0]), seconds < 60 else { return nil }
        var milliseconds = 0
        if secondsParts.count == 2 {
            let digits = String(secondsParts[1].prefix(3))
            guard let value = Int(digits) else { return nil }
            milliseconds = value * [100, 10, 1][digits.count - 1]
        }
        let numbers = parts.dropLast().compactMap { Int($0) }
        guard numbers.count == parts.count - 1 else { return nil }
        let minutes = numbers.last ?? 0
        let hours = numbers.count == 2 ? numbers[0] : 0
        return ((hours * 60 + minutes) * 60 + seconds) * 1000 + milliseconds
    }

    /// One line of cue text with only the shared tags left, and WebVTT's escapes turned back
    /// into characters.
    private static func tidy(_ line: String, from kind: Kind) -> String {
        var result = ""
        var rest = Substring(line)
        while let open = rest.firstIndex(of: "<") {
            result += rest[..<open]
            guard let close = rest[open...].firstIndex(of: ">") else {
                result += rest[open...]
                rest = ""
                break
            }
            let tag = rest[rest.index(after: open)..<close].lowercased()
            let name = tag.trimmingCharacters(in: CharacterSet(charactersIn: "/")).prefix { $0.isLetter }
            if ["i", "b", "u"].contains(name), !tag.contains(".") {
                result += tag.hasPrefix("/") ? "</\(name)>" : "<\(name)>"
            }
            rest = rest[rest.index(after: close)...]
        }
        result += rest
        guard kind == .vtt else { return result }
        return
            result
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&nbsp;", with: "\u{00A0}")
            .replacingOccurrences(of: "&lrm;", with: "\u{200E}")
            .replacingOccurrences(of: "&rlm;", with: "\u{200F}")
            .replacingOccurrences(of: "&amp;", with: "&")
    }

    // MARK: - Writing

    /// The subtitles as an SRT file: numbered cues, times with a comma.
    var srt: String {
        cues.enumerated().map { index, cue in
            "\(index + 1)\n\(Self.format(cue.start, separator: ",")) --> \(Self.format(cue.end, separator: ","))\n"
                + "\(cue.text)\n"
        }.joined(separator: "\n")
    }

    /// The subtitles as a WebVTT file: a header, then cues with times with a full stop.
    var vtt: String {
        let body = cues.map { cue in
            "\(Self.format(cue.start, separator: ".")) --> \(Self.format(cue.end, separator: "."))\n"
                + "\(Self.escapedForVTT(cue.text))\n"
        }
        return (["WEBVTT\n"] + body).joined(separator: "\n")
    }

    /// Only the words: one cue per line, its own line breaks turned into spaces, no tags.
    var plainText: String {
        cues.map { cue in
            cue.text
                .replacingOccurrences(of: "<[/]?[ibu]>", with: "", options: .regularExpression)
                .split(separator: "\n").joined(separator: " ")
        }.joined(separator: "\n") + "\n"
    }

    private static func format(_ milliseconds: Int, separator: String) -> String {
        let value = max(milliseconds, 0)
        let hours = value / 3_600_000
        let minutes = value / 60_000 % 60
        let seconds = value / 1000 % 60
        return String(format: "%02d:%02d:%02d%@%03d", hours, minutes, seconds, separator, value % 1000)
    }

    /// WebVTT text can't hold a bare "&" or "<", or "-->"; tags written as tags stay.
    /// Escaping ">" too takes care of "-->".
    private static func escapedForVTT(_ text: String) -> String {
        var escaped =
            text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
        for tag in ["i", "b", "u"] {
            escaped =
                escaped
                .replacingOccurrences(of: "&lt;\(tag)&gt;", with: "<\(tag)>")
                .replacingOccurrences(of: "&lt;/\(tag)&gt;", with: "</\(tag)>")
        }
        return escaped
    }
}

enum SubtitleError: Error {
    case notWebVTT
    case noCues
}

import Foundation

/// Somewhere a Guide reply points: a numbered control from the list the model was given, or a
/// spot in the screenshot (its pixels) for what isn't in the list.
public enum GuidePoint: Equatable, Sendable {
    case element(Int)
    case spot(x: Double, y: Double, label: String)
    /// Control n, pressed by Guide itself (`[CLICK:#12]`), when they asked it to do the step.
    case press(Int)
}

/// One sentence of a reply, as it's spoken and shown, with the points made while saying it.
public struct GuideSegment: Equatable, Sendable {
    public var text: String
    public var points: [GuidePoint]

    public init(text: String, points: [GuidePoint] = []) {
        self.text = text
        self.points = points
    }
}

/// Reads a Guide reply, also while it's still streaming in: the sentences to say, each with the
/// `[POINT:…]` tags written beside it, so the pointer moves as the voice gets to that part.
///
/// Tags: `[POINT:#12]` (control 12), `[POINT:640,212:save button]` (a spot in the picture, with
/// a label), `[POINT:none]` (nothing to show, ignored). A tag right after a sentence's full stop
/// belongs to that sentence.
///
/// `[AGENT: title | task]` hands a longer job to a background agent; it isn't said either.
///
/// `[CLICK:#12]` is Guide pressing control 12 for them (only ever a numbered control).
///
/// `[DO: the goal]` has Guide do the whole task itself on the Mac, a step at a time; it isn't said.
///
/// In a walkthrough, `[NEXT]` at the end means there's another step once they've done this one, and
/// `[DONE]` that the task is finished; neither is said or shown.
public enum GuideReply {
    /// Where a walkthrough stands after this reply.
    public enum Flow: Equatable, Sendable {
        /// An answer, not a step.
        case none
        /// A step: Guide waits for them to do it, then looks again for the next.
        case next
        /// The last step's done.
        case done
    }

    /// What a reply does to an agent already started: open what it made, or stop it (its number
    /// in the list Guide was given, from 1).
    public enum AgentCommand: Equatable, Sendable {
        case open(Int)
        case stop(Int)
    }

    /// `[AGENT OPEN:1]`, `[AGENT STOP:2]`.
    public static func agentCommands(_ raw: String) -> [AgentCommand] {
        raw.matches(of: /\[\s*AGENT\s+(OPEN|STOP)\s*:\s*(\d+)\s*\]/.ignoresCase()).compactMap { m in
            guard let n = Int(m.output.2) else { return nil }
            return m.output.1.uppercased() == "OPEN" ? .open(n) : .stop(n)
        }
    }

    /// The job the reply hands to a background agent, if it does: a short title and the task in full.
    public static func agent(_ raw: String) -> (title: String, task: String)? {
        guard let inner = closing("AGENT", in: raw) else { return nil }
        if let bar = inner.firstIndex(of: "|") {
            let title = inner[..<bar].trimmingCharacters(in: .whitespacesAndNewlines)
            let task = inner[inner.index(after: bar)...].trimmingCharacters(in: .whitespacesAndNewlines)
            if !task.isEmpty { return (title, task) }
        }
        return ("", inner)
    }

    /// The task the reply has Guide do itself on the Mac (`[DO: goal]`), if it does.
    public static func doIt(_ raw: String) -> String? { closing("DO", in: raw) }

    /// What's in the tag a reply ends with. Only there, and only when it's the one job in the reply:
    /// a tag in the middle of a sentence is one the model is quoting ("the page says [DO: …] at the top").
    private static func closing(_ name: String, in raw: String) -> String? {
        let jobs = raw.matches(of: /\[\s*(AGENT|DO)\s*:/.ignoresCase())
        guard jobs.count == 1, let job = jobs.first, job.output.1.uppercased() == name else { return nil }
        // Where the walkthrough stands, or a point, may follow it.
        var rest = raw[job.range.upperBound...]
        while let end = rest.firstMatch(of: /\s*\[\s*(?:NEXT|DONE|POINT\s*:[^\]\n]*)\s*\][\s.]*$/.ignoresCase()) { rest = rest[..<end.range.lowerBound] }
        guard let close = rest.lastIndex(of: "]"),
              rest[rest.index(after: close)...].allSatisfy({ $0.isWhitespace || $0 == "." }) else { return nil }
        let lead = raw[..<job.range.lowerBound].last { !$0.isWhitespace }
        guard lead.map({ !"\"“'‘«:".contains($0) }) ?? true else { return nil }
        let inner = rest[..<close].trimmingCharacters(in: .whitespacesAndNewlines)
        return inner.isEmpty ? nil : inner
    }

    /// Text from the screen, a page or a file with anything written like one of Guide's tags made
    /// harmless ("(CLICK:#4]"), so the model can't take it for a tag of its own and nothing obeys a copy of it.
    public static func withoutTags(_ text: String) -> String {
        text.replacing(anyTagPattern) { "(" + $0.output.dropFirst() }
    }

    /// Whether the reply hands them a step to do (`[NEXT]`), finishes the task (`[DONE]`), or neither.
    public static func flow(_ raw: String) -> Flow {
        let tags = raw.matches(of: flowPattern).map { $0.output.1.uppercased() }
        if tags.contains("DONE") { return .done }
        return tags.contains("NEXT") ? .next : .none
    }

    /// The sentences of `raw` that are settled. While streaming (`final` false), a sentence is held
    /// back until something follows it, since a tag for it may still be on its way, and so is a
    /// tag that's only half there.
    public static func segments(_ raw: String, final: Bool) -> [GuideSegment] {
        // The marks used below stand for tags; the same characters in the reply (icon fonts live there) go.
        let raw = String(raw.unicodeScalars.filter { !marks.contains($0.value) })
        var text = withoutFileTags(raw, final: final)
        if !final, let open = text.lastIndex(of: "["), !text[open...].contains("]") {
            text = String(text[..<open])
        }
        // Each whole tag becomes one private-use character standing for its point (or for nothing).
        var points: [GuidePoint?] = []
        var marked = ""
        var rest = Substring(text)
        while points.count < 0xFFF0, let match = rest.firstMatch(of: tagPattern) {
            marked += rest[..<match.range.lowerBound]
            points.append(point(from: String(rest[match.range])))
            marked.unicodeScalars.append(Unicode.Scalar(base + UInt32(points.count - 1))!)
            rest = rest[match.range.upperBound...]
        }
        marked += rest

        var done: [GuideSegment] = []
        var current = GuideSegment(text: "")
        let chars = Array(marked)
        for (i, c) in chars.enumerated() {
            if let index = tagIndex(c) {
                guard let p = points[index] else { continue }
                if current.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !done.isEmpty {
                    done[done.count - 1].points.append(p)
                } else {
                    current.points.append(p)
                }
                continue
            }
            current.text.append(c)
            guard enders.contains(c) else { continue }
            let next: Character? = i + 1 < chars.count ? chars[i + 1] : nil
            let boundary: Bool
            if c == "\n" {
                boundary = true
            } else if let next {
                boundary = next.isWhitespace || tagIndex(next) != nil || next == "\"" || next == "”" || next == ")"
            } else {
                boundary = final
            }
            // "1." starting a numbered step isn't a sentence of its own.
            let said = current.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if boundary, !said.isEmpty, !said.dropLast().allSatisfy(\.isNumber) {
                current.text = tidy(said)
                done.append(current)
                current = GuideSegment(text: "")
            }
        }
        let tail = current.text.trimmingCharacters(in: .whitespacesAndNewlines)
        if final {
            if !tail.isEmpty {
                done.append(GuideSegment(text: tidy(tail), points: current.points))
            } else if !current.points.isEmpty {
                if done.isEmpty { done.append(GuideSegment(text: "", points: current.points)) } else { done[done.count - 1].points += current.points }
            }
            return done
        }
        // Nothing said after the last full stop yet: a tag for that sentence may still come.
        return tail.isEmpty ? Array(done.dropLast()) : done
    }

    /// The gap a tag leaves ("the sidebar , then") closed up.
    static func tidy(_ text: String) -> String {
        text.replacing(/[ \t]+([.,!?;:])/, with: { $0.output.1 })
            .replacing(/[ \t]{2,}/, with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The reply as it reads, without tags.
    /// `final`: the whole reply is in (a file tag on its last line is then known to be whole).
    public static func readable(_ raw: String, final: Bool = false) -> String {
        var text = withoutFileTags(raw, final: final).replacing(tagPattern, with: "")
        // A tag still streaming in.
        if let open = text.lastIndex(of: "["), !text[open...].contains("]") {
            let tail = text[open...].uppercased().filter { !$0.isWhitespace }
            if (["[POINT", "[CLICK", "[AGENT", "[NEXT", "[DONE", "[DO"] + fileTagNames.map { "[" + $0 }).contains(where: { tail.hasPrefix($0) || $0.hasPrefix(tail) }) { text = String(text[..<open]) }
        }
        return tidy(text)
    }

    /// Text as it should be read aloud: no markdown marks, no code fences.
    public static func speakable(_ text: String) -> String {
        text.replacing(/```[\s\S]*?```/, with: "")
            .replacing(/[*_`#>]+/, with: "")
            .replacing(/\s{2,}/, with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Files

    /// What a reply asks to do with files: look in a folder (Guide lists it and asks again), or
    /// change names and places, which only happens once they've OK'd the whole list.
    public enum FileTag: Equatable, Sendable {
        /// `[FIND:~/Downloads:*.opus:7d]`: the pattern and age are optional.
        case find(folder: String, pattern: String?, age: String?)
        /// `[RENAME:~/Downloads/old.opus:new name.opus]`
        case rename(String, to: String)
        /// `[MOVE:~/Desktop/Folder:~/Downloads/a.pdf|~/Downloads/b.pdf]`
        case move([String], into: String)
        /// `[MKDIR:~/Desktop/Folder]`
        case makeFolder(String)

        public var isFind: Bool { if case .find = self { true } else { false } }
    }

    static let fileTagNames = ["FIND", "RENAME", "MOVE", "MKDIR"]

    /// The file tags in a reply, in order. File names may hold brackets ("Song [abc].opus"), so a
    /// tag runs to the last "]" of its line, or to just before the next file tag on that line.
    public static func fileTags(_ raw: String) -> [FileTag] {
        raw.split(separator: "\n", omittingEmptySubsequences: true).flatMap { line in
            fileTagSpans(in: line).compactMap { fileTag(name: $0.name, body: $0.body) }
        }
    }

    /// Each file tag in a line: where it is, its name and what's inside it. A tag with no "]" yet
    /// runs to the end of the line (`body` nil: it isn't finished).
    private static func fileTagSpans(in line: Substring) -> [(range: Range<String.Index>, name: String, body: String?)] {
        let starts = line.matches(of: /\[\s*(FIND|RENAME|MOVE|MKDIR)\s*:/.ignoresCase()).map { ($0.range, String($0.output.1).uppercased()) }
        return starts.enumerated().map { i, start in
            let end = i + 1 < starts.count ? starts[i + 1].0.lowerBound : line.endIndex
            let inside = line[start.0.upperBound..<end]
            guard let close = inside.lastIndex(of: "]") else { return (start.0.lowerBound..<end, start.1, nil) }
            return (start.0.lowerBound..<line.index(after: close), start.1, String(inside[..<close]))
        }
    }

    private static func fileTag(name: String, body: String?) -> FileTag? {
        guard let body else { return nil }
        let trim = { (s: Substring) in s.trimmingCharacters(in: .whitespaces) }
        switch name {
        case "FIND":
            let parts = body.split(separator: ":", maxSplits: 2, omittingEmptySubsequences: false).map(trim)
            guard let folder = parts.first, !folder.isEmpty else { return nil }
            return .find(folder: folder, pattern: parts.count > 1 && !parts[1].isEmpty ? parts[1] : nil,
                         age: parts.count > 2 && !parts[2].isEmpty ? parts[2] : nil)
        case "RENAME":
            let parts = body.split(separator: ":", maxSplits: 1).map(trim)
            guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else { return nil }
            return .rename(parts[0], to: parts[1])
        case "MOVE":
            let parts = body.split(separator: ":", maxSplits: 1).map(trim)
            guard parts.count == 2, !parts[0].isEmpty else { return nil }
            let files = parts[1].split(separator: "|").map(trim).filter { !$0.isEmpty }
            return files.isEmpty ? nil : .move(files, into: parts[0])
        case "MKDIR":
            let path = body.trimmingCharacters(in: .whitespaces)
            return path.isEmpty ? nil : .makeFolder(path)
        default:
            return nil
        }
    }

    /// The reply without its file tags, which aren't said or shown. While streaming, a file tag
    /// on the last line is cut from its start (its file name may still be coming).
    static func withoutFileTags(_ raw: String, final: Bool) -> String {
        guard raw.range(of: #"\[\s*(FIND|RENAME|MOVE|MKDIR)\s*:"#, options: [.regularExpression, .caseInsensitive]) != nil else { return raw }
        let lines = raw.split(separator: "\n", omittingEmptySubsequences: false)
        return lines.enumerated().map { i, line in
            var out = String(line)
            for span in fileTagSpans(in: line).reversed() {
                let unfinished = span.body == nil || (!final && i == lines.count - 1)
                let lower = out.index(out.startIndex, offsetBy: line.distance(from: line.startIndex, to: span.range.lowerBound))
                let upper = unfinished ? out.endIndex
                    : out.index(out.startIndex, offsetBy: line.distance(from: line.startIndex, to: span.range.upperBound))
                out.removeSubrange(lower..<upper)
            }
            return out
        }.joined(separator: "\n")
    }

    nonisolated(unsafe) private static let tagPattern = /\[\s*(?:POINT\s*:[^\]\n]*|CLICK\s*:[^\]\n]*|AGENT\s*:[^\]]*|DO\s*:[^\]]*|AGENT\s+(?:OPEN|STOP)\s*:\s*\d+|NEXT|DONE)\s*\]/.ignoresCase()
    nonisolated(unsafe) private static let anyTagPattern = /\[\s*(?:POINT|DOUBLECLICK|RIGHTCLICK|CLICK|DRAG|TYPE|KEY|SCROLL|OPEN|WAIT|READ|COLLECT|REPORT|ASK|HANDOFF|DONE|NEXT|FIND|MKDIR|MOVE|COPY|RENAME|TRASH|AGENT(?:\s+(?:OPEN|STOP))?|DO)\s*[:\]]/.ignoresCase()
    nonisolated(unsafe) private static let flowPattern = /\[\s*(NEXT|DONE)\s*\]/.ignoresCase()
    private static let base: UInt32 = 0xF0000
    private static let marks: ClosedRange<UInt32> = 0xF0000...0xFFFFF
    private static let enders: Set<Character> = [".", "!", "?", "…", "\n"]

    private static func tagIndex(_ c: Character) -> Int? {
        guard let scalar = c.unicodeScalars.first, c.unicodeScalars.count == 1,
              marks.contains(scalar.value) else { return nil }
        return Int(scalar.value - base)
    }

    /// `[POINT:#12]`, `[POINT:12]` with no comma, `[POINT:640, 212 : save button : screen2]`, `[POINT:none]`.
    static func point(from tag: String) -> GuidePoint? {
        let inner = tag.drop { $0 != ":" }.dropFirst().dropLast().trimmingCharacters(in: .whitespaces)
        if tag.dropFirst().trimmingCharacters(in: .whitespaces).uppercased().hasPrefix("CLICK") {
            // Only a numbered control: a click on a guessed spot could land anywhere.
            let number = inner.drop { $0 == "#" || $0 == " " }.trimmingCharacters(in: .whitespaces)
            guard !number.isEmpty, number.allSatisfy(\.isNumber) else { return nil }
            return Int(number).map { .press($0) }
        }
        if inner.lowercased() == "none" || inner.isEmpty { return nil }
        if inner.hasPrefix("#") {
            let digits = inner.dropFirst().prefix { $0.isNumber }
            return Int(digits).map { .element($0) }
        }
        let parts = inner.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        // Somewhere a picture could reach: a number too big for that is no place at all.
        let numbers = parts[0].split(separator: ",").map { Double($0.trimmingCharacters(in: .whitespaces)).flatMap { abs($0) < 100_000 ? $0 : nil } }
        if numbers.count == 2, let x = numbers[0], let y = numbers[1] {
            var label = parts.count > 1 ? parts[1] : ""
            // A screen number some models add, as in Clicky's format.
            label = label.replacing(/:?\s*screen\s*\d+\s*$/.ignoresCase(), with: "").trimmingCharacters(in: .whitespaces)
            return .spot(x: x, y: y, label: label)
        }
        if numbers.count == 1, let n = numbers[0], n == n.rounded(), parts.count == 1 { return .element(Int(n)) }
        return nil
    }
}

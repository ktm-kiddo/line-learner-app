import Foundation

public enum RehearsalMode: String, Codable, CaseIterable, Sendable, Identifiable {
    case listen, perform
    public var id: String { rawValue }
    public var label: String { rawValue.capitalized }
    public var symbol: String { self == .listen ? "headphones" : "theatermasks" }
}

/// What the scene partners say before your line.
public enum CueStyle: Codable, Hashable, Sendable {
    /// Every other line plays in full.
    case everything
    /// Only the line right before each of yours plays, trimmed to its last `lastWords` words (0 = whole line).
    /// This is how actors run "cues" to drill fast.
    case cuesOnly(lastWords: Int)
}

public struct RehearsalOptions: Codable, Hashable, Sendable {
    public var mode: RehearsalMode = .listen
    public var myCharacters: Set<UUID> = []
    public var readStageDirections = true
    public var readSceneHeadings = true
    public var cueStyle: CueStyle = .everything
    /// Listen mode: leave a gap instead of speaking your lines, so you can say them along.
    public var silenceMyLinesInListen = false

    public init() {}
}

/// Who a spoken step should sound like.
public enum Speaker: Hashable, Sendable {
    case character(UUID)
    case narrator
}

public struct RehearsalStep: Hashable, Sendable, Identifiable {
    public enum Action: Hashable, Sendable {
        /// Synthesize and play `text`.
        case speak(Speaker, text: String, direction: String?)
        /// Actor's turn: listen and wait.
        case perform
        /// Leave room for the actor to say the line along (listen mode).
        case gap(seconds: Double)
        /// A scripted "Pause." / "Beat." — held as real silence rather than read aloud.
        case pause(seconds: Double)
    }

    public var id: Int { index }
    public var index: Int
    public var blockID: UUID
    public var action: Action
}

public enum RehearsalPlanner {
    /// Average speaking pace used to size silent gaps: ~2.6 words/second plus breathing room.
    public static func estimatedDuration(of text: String) -> Double {
        let words = text.split(whereSeparator: \.isWhitespace).count
        return 0.8 + Double(words) / 2.6
    }

    public static func steps(for script: Script, options: RehearsalOptions, blockRange: Range<Int>? = nil) -> [RehearsalStep] {
        let range = blockRange ?? script.blocks.indices
        var steps: [RehearsalStep] = []
        let blocks = script.blocks

        func isMine(_ i: Int) -> Bool { script.isSpoken(by: options.myCharacters, block: blocks[i]) }

        /// For cue drilling: is the next *dialogue* after i one of mine?
        func precedesMyLine(_ i: Int) -> Bool {
            var j = i + 1
            while j < blocks.count {
                if blocks[j].kind == .dialogue { return isMine(j) }
                if blocks[j].kind == .sceneHeading { return false }
                j += 1
            }
            return false
        }

        for i in range {
            let block = blocks[i]
            let action: RehearsalStep.Action?
            switch block.kind {
            case .sceneHeading:
                action = options.readSceneHeadings && options.cueStyle == .everything
                    ? .speak(.narrator, text: spokenHeading(block.plainText), direction: nil) : nil
            case .transition:
                action = nil
            case .direction:
                if let seconds = StageBusiness.pauseDuration(block.spokenText) {
                    action = options.cueStyle == .everything ? .pause(seconds: seconds) : nil
                } else {
                    action = options.readStageDirections && options.cueStyle == .everything
                        ? .speak(.narrator, text: block.spokenText, direction: nil) : nil
                }
            case .dialogue:
                guard let speaker = block.characterID, !block.spokenText.isEmpty else { action = nil; break }
                let direction = block.parentheticals.isEmpty ? nil : block.parentheticals.joined(separator: "; ")
                if isMine(i) {
                    switch options.mode {
                    case .perform: action = .perform
                    case .listen where options.silenceMyLinesInListen: action = .gap(seconds: estimatedDuration(of: block.spokenText))
                    case .listen: action = .speak(.character(speaker), text: block.spokenText, direction: direction)
                    }
                } else {
                    switch options.cueStyle {
                    case .everything:
                        action = .speak(.character(speaker), text: block.spokenText, direction: direction)
                    case .cuesOnly(let lastWords):
                        if precedesMyLine(i) {
                            action = .speak(.character(speaker), text: trimCue(block.spokenText, lastWords: lastWords), direction: direction)
                        } else {
                            action = nil
                        }
                    }
                }
            }
            if let action {
                steps.append(RehearsalStep(index: steps.count, blockID: block.id, action: action))
            }
        }
        return steps
    }

    /// When the step at `index` is one of the actor's lines and the next of theirs follows with
    /// nothing but scripted pauses in between, that line's step index and how long those pauses
    /// are (script seconds). The microphone stays open into it: the pause is theirs to hold.
    public static func runOn(after index: Int, in steps: [RehearsalStep]) -> (index: Int, pause: Double)? {
        guard steps.indices.contains(index), steps[index].action == .perform else { return nil }
        var pause = 0.0
        for j in steps.indices.dropFirst(index + 1) {
            switch steps[j].action {
            case .perform: return (j, pause)
            case .pause(let seconds): pause += seconds
            case .speak, .gap: return nil
            }
        }
        return nil
    }

    /// "Skip to my next line": the step to carry on from, a couple of lines before the actor's next
    /// line so they hear their cue. The lead-in is the `cueLines` lines of dialogue before theirs
    /// (with any directions and pauses in between), and never reaches back into a line of their own.
    ///
    /// It always moves forward: a line whose lead-in has already begun (the cursor is in it, or on
    /// the line itself) is passed over for the one after, so pressing again hops from one of the
    /// actor's lines to the next. nil when none of their lines are left.
    public static func leadIn(toMyNextLineAfter index: Int, in steps: [RehearsalStep], cueLines: Int = 2,
                              isMine: (RehearsalStep) -> Bool) -> Int? {
        for mine in steps.indices where mine > index && isMine(steps[mine]) {
            var start = mine
            var cues = 0
            while cues < cueLines, start > 0, !isMine(steps[start - 1]) {
                start -= 1
                if case .speak(.character, _, _) = steps[start].action { cues += 1 }
            }
            if start > index { return start }
        }
        return nil
    }

    static func trimCue(_ text: String, lastWords: Int) -> String {
        guard lastWords > 0 else { return text }
        let words = text.split(whereSeparator: \.isWhitespace)
        guard words.count > lastWords else { return text }
        return "…" + words.suffix(lastWords).joined(separator: " ")
    }

    /// "INT. KITCHEN - NIGHT" reads better aloud as "Interior. Kitchen. Night."
    static func spokenHeading(_ heading: String) -> String {
        var s = heading
        let replacements: [(String, String)] = [
            ("INT./EXT.", "Interior, exterior."), ("EXT./INT.", "Exterior, interior."), ("I/E", "Interior, exterior."),
            ("INT.", "Interior."), ("EXT.", "Exterior."), ("INT ", "Interior. "), ("EXT ", "Exterior. "),
        ]
        for (from, to) in replacements where s.uppercased().hasPrefix(from) {
            s = to + " " + s.dropFirst(from.count)
            break
        }
        s = s.replacingOccurrences(of: " - ", with: ". ").replacingOccurrences(of: " – ", with: ". ")
        return s.split(separator: " ").map { $0 == $0.uppercased() && $0.count > 1 ? $0.capitalized : String($0) }.joined(separator: " ")
    }
}

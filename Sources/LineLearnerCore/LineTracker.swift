import Foundation

/// Follows one line as the actor says it, from what one or more speech recognisers have heard so far.
///
/// Recognisers revise their text as they go, and sometimes revise a right word into a wrong one
/// or start their text afresh after a pause. So a word, once heard, stays heard: progress never
/// goes backwards, and a word counts if any recogniser caught it.
public struct LineTracker: Sendable {
    public let matcher: LineMatcher
    /// The line as heard so far.
    public private(set) var result: LineMatcher.Result
    /// For each recogniser, how many of its words this line has used up. Anything it heard after
    /// them belongs to the line that follows.
    public private(set) var consumed: [Int] = []

    private var transcripts: [String] = []
    private var memo = LineMatcher.Memo()
    /// Words heard right at some point, by some recogniser.
    private var said: [LineMatcher.Word.Status?]
    private var furthest = 0

    public init(line: String) {
        self.init(matcher: LineMatcher(line: line))
    }

    public init(matcher: LineMatcher) {
        self.matcher = matcher
        result = matcher.match("")
        said = Array(repeating: nil, count: matcher.expected.count)
    }

    /// How many words have been heard, right or wrong.
    public var heardCount: Int { result.heardCount }

    /// Takes each recogniser's transcript of the line so far. Returns whether anything changed.
    @discardableResult
    public mutating func hear(_ transcripts: [String]) -> Bool {
        guard transcripts != self.transcripts else { return false }
        self.transcripts = transcripts
        let before = result
        result = merge(final: false)
        return result != before
    }

    /// The actor's voice was heard. For a line that's only sounds ("Mmh?"), which no recogniser
    /// transcribes, that's the line said; for any other line it changes nothing.
    @discardableResult
    public mutating func heardVoice() -> Bool {
        guard matcher.isVocalSoundsOnly, !soundsMade else { return false }
        soundsMade = true
        result = merge(final: false)
        return true
    }
    private var soundsMade = false

    /// The actor has stopped: words never reached are now missed.
    @discardableResult
    public mutating func finish() -> LineMatcher.Result {
        result = merge(final: true)
        return result
    }

    private mutating func merge(final: Bool) -> LineMatcher.Result {
        var memo = self.memo
        var heard: [LineMatcher.Result] = []
        for transcript in transcripts { heard.append(matcher.align(transcript, final: final, memo: &memo)) }
        self.memo = memo
        consumed = heard.map(\.consumed)

        var words = matcher.match("", final: final).words
        for i in words.indices {
            for source in heard {
                let status = source.words[i].status
                switch status {
                case .matched: said[i] = .matched
                case .close: if said[i] == nil { said[i] = status }
                case .substituted: words[i].status = status
                case .missed: if case .substituted = words[i].status {} else { words[i].status = .missed }
                case .pending, .unclear: break
                }
            }
            if let status = said[i] {
                words[i].status = status
                furthest = max(furthest, i + 1)
            }
        }
        LineMatcher.forgiveSmallWords(&words)
        let longest = heard.max { $0.heardCount < $1.heardCount }
        var reached = max(furthest, heard.map(\.reached).max() ?? 0)
        LineMatcher.forgiveVocalSounds(&words, reached: &reached)
        if soundsMade {
            for i in words.indices where !words[i].isCorrect { words[i].status = .unclear }
            reached = words.count
        }
        return LineMatcher.Result(
            words: words,
            extraWords: longest?.extraWords ?? [],
            reached: reached,
            consumed: longest?.consumed ?? 0,
            heardCount: longest?.heardCount ?? 0)
    }
}

/// Decides when the actor has finished a line, from how far through it they are and how long
/// they've been quiet.
///
/// Reaching the last words ends the line straight away. Going quiet near the end ends it after
/// the silence timeout. Going quiet in the middle doesn't: that's an actor thinking, so they get
/// time, then a prompt, and the line only ends if they stay silent well after that.
///
/// Where words can't be recognised (Apple Watch), how long they've spoken stands in for how far
/// through they are.
public struct LineEnding: Sendable {
    public enum Decision: Sendable {
        /// Keep listening.
        case listen
        /// They're stuck: show the next few words.
        case prompt
        /// They reached the end of the line.
        case done
        /// They stopped before the end.
        case stopped
    }

    public struct Moment: Sendable {
        public var result: LineMatcher.Result
        /// Speech recognition is working; without it there's only the sound level to go on.
        public var recognising = true
        /// The microphone has picked up a voice this turn.
        public var heardSpeech = false
        /// The next line follows straight on, with the microphone left open.
        public var runsOn = false
        /// Seconds since the turn began.
        public var elapsed = 0.0
        /// Seconds since the microphone last picked up a voice.
        public var silence = 0.0
        /// Seconds since the recognisers last heard a new word.
        public var idle = 0.0
        /// Prompts given since the actor last got further.
        public var prompts = 0
        /// Without recognition: seconds of voice heard this turn, and about how many it takes to
        /// say the line (0: not known).
        public var voiced = 0.0
        public var expected = 0.0

        public init(result: LineMatcher.Result) {
            self.result = result
        }
    }

    /// How long a pause near the end of the line ends it.
    public var silenceTimeout: Double
    /// How long stuck before a prompt; 0 never prompts.
    public var promptDelay: Double

    public init(silenceTimeout: Double, promptDelay: Double) {
        self.silenceTimeout = silenceTimeout
        self.promptDelay = promptDelay
    }

    /// The pause after the last word that confirms the line is over.
    static let endPause = 0.45

    /// About how many seconds of voice a line of `words` words takes: actors run near three words
    /// a second, a quarter of it the gaps between them.
    public static func voicedSeconds(forWords words: Int) -> Double {
        Double(words) / 4
    }

    public func decide(_ now: Moment) -> Decision {
        guard now.recognising else {
            guard now.heardSpeech else { return .listen }
            // Only the sound of a voice to go on. A pause ends the line once they've spoken for
            // about as long as it takes to say; before that it's a breath, a cough or an actor
            // thinking, and they get longer.
            let saidEnough = now.expected <= 0 || now.voiced >= 0.6 * now.expected
            return now.silence > (saidEnough ? silenceTimeout : max(silenceTimeout * 3, 4)) ? .stopped : .listen
        }
        // Background noise can hold the sound level up, so no new words for a while is a pause too;
        // and a word that has only just arrived means they were speaking a moment ago.
        let pause = min(max(now.silence, now.idle - 1), now.idle + 0.3)
        let result = now.result
        if result.reachedEnd { return now.runsOn || pause > Self.endPause ? .done : .listen }

        // Only words count as having started. A sound with no words in it (the "your turn" chime,
        // a cough, the room) isn't the actor speaking: counted as that, the silence after it ended
        // the line unsaid.
        let spoke = result.heardCount > 0
        let quiet = spoke ? pause : now.elapsed
        if spoke {
            let count = result.words.count
            // All but the last word, or about as many words as the line has: they think they're done.
            // (Of a one-word line, that has to be the word itself: a sound alone, a breath or the
            // room, gets the time any other line would.)
            if result.reached >= max(1, count - 1) || (result.heardCount > 0 && Double(result.heardCount) >= 0.8 * Double(count)) {
                return quiet > silenceTimeout ? .stopped : .listen
            }
            if quiet > (promptDelay > 0 ? max(promptDelay * 2, 4) : max(silenceTimeout * 3, 4)) { return .stopped }
        }
        if promptDelay > 0, quiet > promptDelay * Double(now.prompts + 1) { return .prompt }
        return .listen
    }
}

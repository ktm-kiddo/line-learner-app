import Foundation
import Observation
import LineLearnerCore

/// Runs a rehearsal: walks the planned steps, speaks partner lines, and — in Perform mode —
/// hands the floor to the actor, listens, and decides when they've finished.
///
/// A line is finished when the first of these happens:
/// 1. The actor reaches the last words of the line and pauses briefly.
/// 2. The actor gets nearly to the end and then stays silent longer than the silence timeout.
///    A pause in the middle of a line is thinking time: it earns a prompt, and only a long
///    silence after that ends the line (see `LineEnding`).
/// 3. The actor taps ✓. ✕ skips.
@Observable
final class RehearsalEngine {
    enum Phase: Equatable {
        case idle, preparing, speaking, gap, pause, listening, reviewing, finished
    }

    // MARK: Observable state
    private(set) var phase: Phase = .idle
    private(set) var scriptID: UUID?
    private(set) var currentBlockID: UUID? {
        didSet { if let scriptID, let currentBlockID, currentBlockID != oldValue { onCursorMove?(scriptID, currentBlockID) } }
    }
    /// Told whenever the cursor lands on a new line, so the app can reopen there next time.
    @ObservationIgnored var onCursorMove: ((_ scriptID: UUID, _ blockID: UUID) -> Void)?
    private(set) var speaker: Speaker?
    private(set) var live: LineMatcher.Result?
    private(set) var results: [UUID: LineMatcher.Result] = [:]
    private(set) var hint: String?
    /// Script words revealed by the current hint (indices into the line's words).
    private(set) var hintRange: Range<Int>?
    private(set) var errorMessage: String?
    private(set) var progress: (done: Int, total: Int) = (0, 0)

    var mode: RehearsalMode = .listen { didSet { if oldValue != mode { replan() } } }
    /// Session toggles (not persisted): drill cues only, leave gaps for my lines in Listen.
    var cueDrill = false { didSet { if oldValue != cueDrill { replan() } } }
    var silenceMyLines = false { didSet { if oldValue != silenceMyLines { replan() } } }

    /// Options changed (mode, cast, toggles, edits): rebuild the plan from the current line.
    func replan() {
        guard let scriptID else { return }
        if isActive {
            if !replanUnderCurrentLine() { begin(scriptID: scriptID, from: currentBlockID) }
        } else {
            let block = currentBlockID
            steps = []
            currentBlockID = block
        }
    }

    /// While a line is being read out, a change of options (e.g. switching to Perform halfway
    /// through it) doesn't start that line again: it's read to the end, and the run carries on from
    /// the next line under the new plan. Returns false when the run has to be restarted instead.
    private func replanUnderCurrentLine() -> Bool {
        guard phase == .speaking, stepIndex < steps.count, case .speak = steps[stepIndex].action,
              let scriptID, let script = library.script(scriptID),
              let current = script.index(ofBlock: steps[stepIndex].blockID),
              !(mode == .perform && script.myCharacterIDs.isEmpty) else { return false }
        #if os(watchOS)
        // The watch's audio session is set up for recording or not when a run starts.
        guard AudioSession.listens == (mode == .perform && listener.usesMicrophone) else { return false }
        #endif
        let plan = RehearsalPlanner.steps(for: script, options: options(for: script), blockRange: runRange)
        let order = script.blockIndices()
        let next = plan.firstIndex { (order[$0.blockID] ?? 0) > current } ?? plan.count
        steps = plan
        stepIndex = max(0, next - 1)
        nextStepAfterLine = next
        progress = (stepIndex, steps.count)
        AudioSession.listens = mode == .perform && listener.usesMicrophone
        if mode == .perform { SpeechListener.prepare(localeIdentifier: settings.recognitionLocale) }
        return true
    }

    /// A run is in progress (speaking, listening, or between lines).
    private(set) var isActive = false
    var isListening: Bool { phase == .listening }

    // MARK: Dependencies
    let player = ClipPlayer()
    let listener = SpeechListener()
    @ObservationIgnored private let library: Library
    @ObservationIgnored private let voices: Voices
    @ObservationIgnored private let settings: Settings

    // MARK: Run state
    @ObservationIgnored private var steps: [RehearsalStep] = []
    @ObservationIgnored private var stepIndex = 0
    @ObservationIgnored private var runTask: Task<Void, Never>?
    @ObservationIgnored private var pendingCommand: Command?
    @ObservationIgnored private var hintLevel = 0
    /// Set when the plan changed under the line being read: the step the run goes on to after it.
    @ObservationIgnored private var nextStepAfterLine: Int?
    /// With the microphone left open into the next line: how many words of each recogniser's
    /// transcript the line just finished used up. nil: all of them.
    @ObservationIgnored private var carriedWords: [Int]?
    /// The block range this run is limited to ("Rehearse This Scene"); kept across replans,
    /// resumes and jumps within it.
    @ObservationIgnored private var runRange: Range<Int>?

    private enum Command { case finish, skip }

    init(library: Library, voices: Voices, settings: Settings) {
        self.library = library
        self.voices = voices
        self.settings = settings
    }

    // MARK: Transport

    /// Starts a new run at a block. `range` limits it to e.g. one scene. Feedback from earlier runs
    /// is cleared, so lines you performed before are hidden again in memory mode.
    func start(scriptID: UUID, from blockID: UUID? = nil, range: Range<Int>? = nil) {
        runRange = range
        results = [:]
        begin(scriptID: scriptID, from: blockID)
    }

    /// Moving to another script ends the previous one's scene limit and feedback.
    private func switchScript(to scriptID: UUID) {
        if scriptID != self.scriptID { runRange = nil; results = [:] }
    }

    /// (Re)plans and plays, keeping the current run's range.
    private func begin(scriptID: UUID, from blockID: UUID?) {
        guard prepare(scriptID: scriptID, from: blockID, range: runRange) else { return }
        launch()
    }

    /// Plans the run and positions the cursor without starting playback.
    @discardableResult
    private func prepare(scriptID: UUID, from blockID: UUID?, range: Range<Int>?) -> Bool {
        let resumeFrom = currentBlockID
        let wasFinished = phase == .finished
        // Replanning a Perform run as it goes (a jump, or a change of options): it carries on.
        stop(keepingMicrophone: isActive && mode == .perform)
        guard let script = library.script(scriptID) else {
            listener.closeMicrophone()
            return false
        }
        errorMessage = nil
        if mode == .perform && script.myCharacterIDs.isEmpty {
            errorMessage = "Choose the character you're playing first."
            listener.closeMicrophone()
            return false
        }
        self.scriptID = scriptID
        steps = RehearsalPlanner.steps(for: script, options: options(for: script), blockRange: range)
        stepIndex = 0
        // (Positions looked up once: a scan per step is slow on a long play.)
        let order = script.blockIndices()
        if let blockID, let target = order[blockID] {
            stepIndex = steps.firstIndex { (order[$0.blockID] ?? 0) >= target } ?? steps.count
        } else if range == nil, let current = resumeFrom, !wasFinished, let target = order[current] {
            stepIndex = steps.firstIndex { (order[$0.blockID] ?? 0) >= target } ?? 0
        }
        guard stepIndex < steps.count else {
            errorMessage = mode == .perform ? "Nothing to rehearse from here." : nil
            listener.closeMicrophone()
            return false
        }
        currentBlockID = steps[stepIndex].blockID
        progress = (stepIndex, steps.count)
        forgetResults(from: currentBlockID, in: script)
        return true
    }

    /// Going back to a line means saying it again: it and the lines after it are hidden again
    /// (in memory mode) instead of showing how they went last time.
    private func forgetResults(from blockID: UUID?, in script: Script) {
        guard !results.isEmpty, let blockID else { return }
        let order = script.blockIndices()
        guard let start = order[blockID] else { return }
        results = results.filter { (order[$0.key] ?? -1) < start }
    }

    func togglePlayPause(for scriptID: UUID) {
        if isActive { pause() } else { resume(scriptID) }
    }

    func resume(_ scriptID: UUID) {
        switchScript(to: scriptID)
        if self.scriptID == scriptID, !steps.isEmpty, stepIndex < steps.count, phase != .finished {
            launch()
        } else if phase == .finished && self.scriptID == scriptID {
            // After the curtain call, Play runs the same scene (or play) again from the top.
            results = [:]
            begin(scriptID: scriptID, from: nil)
        } else {
            begin(scriptID: scriptID, from: currentBlockID)
        }
    }

    /// Also lets the speaker go to sleep at once, rather than after the keep-alive between lines:
    /// while it's awake, iOS takes the app to be still playing, and the lock screen keeps
    /// offering pause.
    func pause() {
        halt(keepingMicrophone: false)
        player.shutDown()
    }

    /// Stops the run. `keepingMicrophone`: it's about to carry on (from another line, or replanned),
    /// so the microphone stays on: with the phone locked, iOS wouldn't turn it back on.
    private func halt(keepingMicrophone: Bool) {
        runTask?.cancel()
        runTask = nil
        isActive = false
        nextStepAfterLine = nil
        player.stop()
        if keepingMicrophone { listener.stop() } else { listener.closeMicrophone() }
        listeningAheadFor = nil
        phase = .idle
    }

    func stop() { stop(keepingMicrophone: false) }

    private func stop(keepingMicrophone: Bool) {
        halt(keepingMicrophone: keepingMicrophone)
        steps = []
        stepIndex = 0
        live = nil
        hint = nil
        hintRange = nil
        speaker = nil
        errorMessage = nil
        progress = (0, 0)
    }

    /// Leaving the script: stop everything, and give the speaker back to other apps.
    func shutDown() {
        stop()
        player.shutDown()
        AudioSession.deactivate()
    }

    func next(in scriptID: UUID) { move(by: 1, in: scriptID) }
    func previous(in scriptID: UUID) { move(by: -1, in: scriptID) }

    /// Moves the cursor to a block (or the first line after it); keeps playing if a run was in progress.
    func jump(to blockID: UUID, in scriptID: UUID) {
        switchScript(to: scriptID)
        if let range = runRange, let index = library.script(scriptID)?.index(ofBlock: blockID), !range.contains(index) { runRange = nil }
        if isActive {
            begin(scriptID: scriptID, from: blockID)
        } else {
            prepare(scriptID: scriptID, from: blockID, range: runRange)
        }
    }

    private func move(by delta: Int, in scriptID: UUID) {
        guard planned(for: scriptID) else { return }
        land(on: stepIndex + delta, in: scriptID)
    }

    /// Skips ahead to your next line, landing a couple of lines before it so you hear your cue
    /// (see `RehearsalPlanner.leadIn`). Keeps playing if a run was in progress.
    func skipToMyNextLine(in scriptID: UUID) {
        guard planned(for: scriptID), let script = library.script(scriptID) else { return }
        let mine = Set(script.blocks.filter { script.isSpoken(by: script.myCharacterIDs, block: $0) }.map(\.id))
        guard let target = RehearsalPlanner.leadIn(toMyNextLineAfter: stepIndex, in: steps, isMine: { mine.contains($0.blockID) }) else {
            errorMessage = mine.isEmpty ? "Choose the character you're playing first." : "No more of your lines from here."
            return
        }
        land(on: target, in: scriptID)
    }

    /// Nothing planned yet (just opened, or edited): plans from the cursor first.
    private func planned(for scriptID: UUID) -> Bool {
        switchScript(to: scriptID)
        if steps.isEmpty || self.scriptID != scriptID {
            let wasActive = isActive
            guard prepare(scriptID: scriptID, from: self.scriptID == scriptID ? currentBlockID : nil, range: runRange) else { return false }
            if wasActive { launch() }
        }
        return !steps.isEmpty
    }

    /// Moves the cursor to a step of the plan; keeps playing if a run was in progress.
    private func land(on index: Int, in scriptID: UUID) {
        let wasActive = isActive
        halt(keepingMicrophone: wasActive && mode == .perform)
        stepIndex = max(0, min(steps.count - 1, index))
        currentBlockID = steps[stepIndex].blockID
        progress = (stepIndex, steps.count)
        if let script = library.script(scriptID) { forgetResults(from: currentBlockID, in: script) }
        if wasActive { launch() }
    }

    // MARK: Actor controls

    func finishLine() { if phase == .listening { pendingCommand = .finish } }
    func skipLine() { if phase == .listening { pendingCommand = .skip } else if let scriptID { next(in: scriptID) } }

    func requestHint() {
        guard phase == .listening, let scriptID, let block = currentBlock(in: scriptID) else { return }
        hintLevel += 1
        let words = LineMatcher(line: block.spokenText).expected
        let from = min(live?.reached ?? 0, words.count)
        let text = Prompter.hint(for: words, from: from, level: hintLevel)
        guard !text.isEmpty else { return } // every word already reached: nothing left to prompt
        hint = text
        hintRange = from..<min(words.count, from + hintLevel * 3)
    }

    // MARK: Loop

    private func launch() {
        runTask?.cancel()
        isActive = true
        errorMessage = nil
        // (Without the microphone, as when testing in the Simulator, the session needn't record:
        // asking for one that does would open the Mac's microphone.)
        AudioSession.listens = mode == .perform && listener.usesMicrophone
        if mode == .perform { SpeechListener.prepare(localeIdentifier: settings.recognitionLocale) }
        runTask = Task { [weak self] in
            await self?.run()
        }
    }

    private func run() async {
        // Perform: the microphone goes on now, while the app is surely on screen, and stays on
        // until the run ends. Once the phone is locked iOS keeps it on, but won't turn it on.
        // (If it was never allowed, the first line of yours asks, and turns it on then.)
        if mode == .perform, listener.access == .granted { try? listener.openMicrophone() }
        defer { if !Task.isCancelled { listener.closeMicrophone() } }
        // The microphone is still open from the line before, and how long a pause it skipped.
        var micOpen = false
        var heldPause = 0.0
        while stepIndex < steps.count, !Task.isCancelled {
            guard let scriptID, let script = library.script(scriptID) else { break }
            let step = steps[stepIndex]
            currentBlockID = step.blockID
            progress = (stepIndex, steps.count)
            prefetch(after: stepIndex, in: script)

            // Your next line follows with only scripted pauses between: the microphone stays open
            // into it, and you hold the pause yourself.
            var runOn: (index: Int, pause: Double)?
            do {
                switch step.action {
                case .speak(let who, let text, let direction):
                    speaker = who
                    // Your line is next: start listening for it as this one ends.
                    let yours = steps.indices.contains(stepIndex + 1) && steps[stepIndex + 1].action == .perform ? stepIndex + 1 : nil
                    try await speak(voices.parts(for: who, text: text, direction: direction, fullLine: fullLine(of: step, in: script), in: script),
                                    listeningAheadFor: yours.map { (index: $0, script: script) })
                case .gap(let seconds):
                    speaker = nil
                    phase = .gap
                    try await Task.sleep(for: .seconds(seconds / settings.playbackRate))
                case .pause(let seconds):
                    speaker = nil
                    phase = .pause
                    try await Task.sleep(for: .seconds(seconds * settings.pauseScale / settings.playbackRate))
                case .perform:
                    speaker = nil
                    let next = RehearsalPlanner.runOn(after: stepIndex, in: steps)
                    let carried = micOpen
                    micOpen = false
                    let nextBlock = next.flatMap { n in script.blocks.first { $0.id == steps[n.index].blockID } }
                    micOpen = try await perform(step.blockID, in: script, micOpen: carried, runsOnInto: nextBlock, hold: heldPause)
                    if micOpen { runOn = next }
                }
                if let runOn {
                    stepIndex = runOn.index
                    heldPause = runOn.pause * settings.pauseScale / settings.playbackRate
                    continue
                }
                heldPause = 0
                // A scripted pause is itself the gap; don't stack another on top.
                if case .pause = step.action {} else {
                    try await Task.sleep(for: .seconds(settings.lineGap / settings.playbackRate))
                }
            } catch is CancellationError {
                return
            } catch {
                errorMessage = error.localizedDescription
            }
            if let next = nextStepAfterLine { stepIndex = next; nextStepAfterLine = nil } else { stepIndex += 1 }
        }
        guard !Task.isCancelled else { return }
        progress = (steps.count, steps.count)
        phase = .finished
        speaker = nil
        runTask = nil
        isActive = false
        player.shutDown() // the curtain: nothing follows, so no need to keep the speaker awake
    }

    /// Plays one or more voices. A line that can't be voiced is reported and skipped, so the run continues.
    /// `listeningAheadFor`: your line follows (the step at `index`), so listening for it starts
    /// `listenAheadSeconds` before this one ends, and you can come in over its last moment.
    private func speak(_ parts: [Voices.Part], listeningAheadFor yours: (index: Int, script: Script)? = nil) async throws {
        guard !parts.isEmpty else { return }
        if parts.contains(where: { !voices.isReady($0) }) { phase = .preparing }
        var playable: [URL] = []
        for part in parts {
            do {
                let url = try await voices.file(for: part)
                // Speed changes are made offline in top quality; playback itself never stretches audio.
                playable.append(try await voices.playable(url, rate: part.rate * settings.playbackRate))
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                // Paused or stopped while this was rendering: don't report into whatever runs next.
                try Task.checkCancellation()
                errorMessage = "A line couldn't be voiced: \(error.localizedDescription)"
            }
        }
        guard !playable.isEmpty else { return }
        try Task.checkCancellation()
        phase = .speaking
        var ahead: Task<Void, Never>?
        defer { ahead?.cancel() }
        if let yours, mode == .perform, listener.isMicrophoneOpen {
            // Voices playing together end with the longest.
            let length = playable.map(ClipPlayer.duration(of:)).max() ?? 0
            ahead = Task { [weak self] in
                try? await Task.sleep(for: .seconds(max(0, length - Self.listenAheadSeconds)))
                guard !Task.isCancelled else { return }
                self?.listenAhead(for: yours.index, in: yours.script, until: Date().addingTimeInterval(min(length, Self.listenAheadSeconds)))
            }
        }
        try await player.play(playable)
    }

    /// How long before the line before yours ends that listening for yours starts: voices often
    /// leave a moment at the end of a line, and an actor coming in over it shouldn't be cut off.
    private static let listenAheadSeconds = 0.75

    /// The line listening started early for (see `listenAheadSeconds`), until it's yours to say.
    @ObservationIgnored private var listeningAheadFor: UUID?

    /// Starts listening for your line at `index` while the line before it is still playing (it
    /// ends at `castEnds`). Only with the microphone already on: never asks for it or turns it on.
    private func listenAhead(for index: Int, in script: Script, until castEnds: Date) {
        guard isActive, steps.indices.contains(index), case .perform = steps[index].action,
              let block = script.blocks.first(where: { $0.id == steps[index].blockID }),
              case let matcher = LineMatcher(line: block.spokenText), !matcher.isEmpty,
              listener.isMicrophoneOpen, !listener.isListening else { return }
        let next = RehearsalPlanner.runOn(after: index, in: steps).flatMap { n in script.blocks.first { $0.id == steps[n.index].blockID } }
        guard (try? listener.start(localeIdentifier: settings.recognitionLocale, contextualStrings: vocabulary(for: matcher, next: next, in: script))) != nil else { return }
        // The cast is still speaking: its sound isn't you (though any words you say count).
        listener.holdActivity(until: castEnds)
        listeningAheadFor = block.id
    }

    /// The words to prime the recognisers with for a line: its own, the next line's if it runs on, and the cast's names.
    private func vocabulary(for matcher: LineMatcher, next: Block?, in script: Script) -> [String] {
        matcher.vocabulary + (next.map { LineMatcher(line: $0.spokenText).vocabulary } ?? []) + script.characters.map { $0.displayName }
    }

    private func prefetch(after index: Int, in script: Script) {
        let upcoming = steps.dropFirst(index + 1).prefix(voices.lookahead)
        let parts = upcoming.flatMap { step -> [Voices.Part] in
            if case .speak(let who, let text, let direction) = step.action {
                return voices.parts(for: who, text: text, direction: direction, fullLine: fullLine(of: step, in: script), in: script)
            }
            return []
        }
        voices.prefetch(parts, speed: settings.playbackRate)
    }

    /// The whole line a step speaks part of (a cue-drill cue).
    private func fullLine(of step: RehearsalStep, in script: Script) -> String? {
        script.blocks.first { $0.id == step.blockID }?.spokenText
    }

    // MARK: Perform a line

    /// Listens for one of your lines. `micOpen`: the microphone is still on from your line before
    /// (`hold` seconds of scripted pause skipped between them). `runsOnInto`: your next line
    /// follows on, so the microphone is left open for it. Returns whether it was.
    private func perform(_ blockID: UUID, in script: Script, micOpen: Bool = false, runsOnInto next: Block? = nil, hold: Double = 0) async throws -> Bool {
        guard let block = script.blocks.first(where: { $0.id == blockID }), case let matcher = LineMatcher(line: block.spokenText), !matcher.isEmpty else {
            listener.stop()
            listeningAheadFor = nil
            return false
        }

        hintLevel = 0
        hint = nil
        hintRange = nil
        pendingCommand = nil
        live = matcher.match("")

        let granted = await listener.requestAccess()
        try Task.checkCancellation() // paused while a permission prompt was up
        guard granted else {
            if case .denied(let why) = listener.access { errorMessage = why }
            try await waitForManualAdvance()
            return false
        }

        let runsOn = next != nil
        var attempts = 0
        var carried = micOpen && listener.isListening
        // Listening since the line before this one was ending (see `listenAhead`).
        var listeningAlready = !carried && listeningAheadFor == blockID && listener.isListening
        listeningAheadFor = nil
        while true {
            try Task.checkCancellation()
            if carried {
                // No chime: you're still going.
                listener.startNextLine(after: carriedWords)
            } else if listeningAlready {
                listeningAlready = false
                // Already under way, over the end of the line before: no chime to talk over.
                // (Where words are recognised, only if they're the start of this line: the
                // microphone may have caught the cast's last words.)
                let underWay = listener.recognitionAvailable
                    ? heard(for: matcher).contains { matcher.match($0).reached > 0 }
                    : listener.heardSpeech
                if !underWay {
                    // Whatever was heard belongs to the line before, and the clock starts now.
                    listener.startNextLine()
                    if settings.playChime {
                        listener.holdActivity(until: Date().addingTimeInterval(0.25)) // the chime isn't you
                        Chime.yourTurn()
                    }
                }
            } else {
                if settings.playChime { Chime.yourTurn() }
                try await Task.sleep(for: .milliseconds(120)) // let the chime clear the mic
                guard try await startListening(localeIdentifier: settings.recognitionLocale, contextualStrings: vocabulary(for: matcher, next: next, in: script)) else {
                    // ✓ or ✕ while the microphone couldn't start: the line's done, unheard.
                    live = nil
                    return false
                }
            }
            carriedWords = nil
            phase = .listening

            var tracker = LineTracker(matcher: matcher)
            let outcome = try await listen(&tracker, runsOn: runsOn, hold: carried ? hold : 0)
            carried = false
            guard outcome != .skipped else {
                if !runsOn { listener.stop() }
                live = nil
                return runsOn && listener.isListening
            }
            // Not word perfect: the recognisers may still be holding the last words back.
            if !(runsOn && outcome == .completed), tracker.result.words.contains(where: { !$0.isCorrect }) {
                await listener.settle()
                try Task.checkCancellation()
                tracker.hear(heard(for: matcher))
            }
            let final = tracker.finish()
            // Anything said after the line's last word starts the next line.
            carriedWords = outcome == .completed ? tracker.consumed : nil
            if !runsOn { listener.stop() }

            // No usable transcript (recognition off, or it heard nothing): judge nothing, rather than score 0.
            let judged = listener.recognitionAvailable && final.heardCount > 0
            if judged { results[blockID] = final }
            live = judged ? final : nil
            phase = .reviewing
            let accuracy = judged ? final.accuracy : 1
            if accuracy >= 0.9, settings.playChime { Chime.lineComplete() }
            if settings.mistakeHelp != .carryOn, judged, !final.passes(0.7), let speaker = block.characterID {
                // Model the line once, in the character's voice, so the right words stick.
                hint = "Here's how it goes…"
                listener.stop() // never hear ourselves
                self.speaker = .character(speaker)
                try await speak(voices.parts(for: .character(speaker), text: block.spokenText, direction: nil, in: script))
                self.speaker = nil
                if settings.mistakeHelp == .tryAgain, attempts < 2 {
                    // Then you say it back, until it's right or you've had three goes.
                    attempts += 1
                    hint = "Now you say it"
                    try await Task.sleep(for: .seconds(0.8))
                    hintLevel = 0
                    hint = nil
                    hintRange = nil
                    live = matcher.match("")
                    continue
                }
            }
            hint = nil
            hintRange = nil
            return runsOn && listener.isListening
        }
    }

    private enum ListenOutcome { case completed, paused, confirmed, skipped }

    /// `runsOn`: your next line follows straight on, so the line ends at its last word rather than
    /// waiting for you to stop. `hold`: a scripted pause you're holding first, before prompting.
    private func listen(_ tracker: inout LineTracker, runsOn: Bool = false, hold: Double = 0) async throws -> ListenOutcome {
        let started = Date().addingTimeInterval(hold)
        let ending = LineEnding(silenceTimeout: settings.silenceTimeout, promptDelay: settings.autoHintDelay)
        var handledLineCalls = 0
        let scriptedLineWords = tracker.matcher.expected.filter(Self.isLineCall).count
        var lastWord = Date()
        var flushed = false

        while true {
            try await Task.sleep(for: .milliseconds(60))
            if tracker.hear(heard(for: tracker.matcher)) {
                let reached = live?.reached ?? 0
                live = tracker.result
                lastWord = Date()
                if tracker.result.reached > reached {
                    // Moving again: the next time you stall, prompting starts over from there.
                    hintLevel = 0
                    if let range = hintRange, tracker.result.reached >= range.upperBound {
                        hint = nil
                        hintRange = nil
                    }
                }
            }

            if let command = pendingCommand {
                pendingCommand = nil
                return command == .finish ? .confirmed : .skipped
            }

            // Theatre convention: say "Line!" to be prompted.
            let lineCalls = (listener.transcripts.map { $0.split(separator: " ").map(String.init).filter(Self.isLineCall).count }.max() ?? 0) - scriptedLineWords
            if lineCalls > handledLineCalls {
                handledLineCalls = lineCalls
                requestHint()
            }

            // A line that's only a sound ("Mmh?") is said once your voice is heard: no recogniser writes it down.
            if listener.heardSpeech, tracker.heardVoice() { live = tracker.result; lastWord = Date() }
            var now = LineEnding.Moment(result: tracker.result)
            now.recognising = listener.recognitionAvailable
            now.heardSpeech = listener.heardSpeech
            now.runsOn = runsOn
            now.elapsed = Date().timeIntervalSince(started)
            now.silence = listener.silenceDuration
            now.idle = Date().timeIntervalSince(lastWord)
            now.prompts = hintLevel
            now.voiced = listener.voiced
            now.expected = LineEnding.voicedSeconds(forWords: tracker.matcher.expected.count)
            // At a pause, have the slower recogniser hand over what it has rather than wait for it.
            if listener.heardSpeech, now.silence > 0.35 {
                if !flushed { listener.flush() }
                flushed = true
            } else {
                flushed = false
            }
            switch ending.decide(now) {
            case .done: return .completed
            case .stopped: return .paused
            case .prompt: requestHint()
            case .listen: break
            }
        }
    }

    /// What each recogniser has heard of the line. A "Line!" you call isn't one of its words
    /// (unless the script says so), so it isn't held against you.
    private func heard(for matcher: LineMatcher) -> [String] {
        guard !matcher.expected.contains(where: Self.isLineCall) else { return listener.transcripts }
        return listener.transcripts.map { $0.split(separator: " ").filter { !Self.isLineCall(String($0)) }.joined(separator: " ") }
    }

    /// "Line!", "line", "LINE?": the actor asking for a prompt (the scripted word counts too).
    private static func isLineCall(_ word: String) -> Bool {
        word.lowercased().filter(\.isLetter) == "line"
    }

    /// Starts listening for your line. If the microphone won't start (iOS refuses to turn it on
    /// with the phone locked or the app otherwise in the background, unless it's already on), your
    /// line isn't skipped: the run waits on it, trying again each second, until the microphone
    /// starts (Greenroom is back on screen) or you press ✓ or ✕. Returns whether it started.
    private func startListening(localeIdentifier: String, contextualStrings: [String]) async throws -> Bool {
        do {
            try listener.start(localeIdentifier: localeIdentifier, contextualStrings: contextualStrings)
            return true
        } catch {
            phase = .listening
            errorMessage = "The microphone can't turn on while the screen is off. Open Greenroom to carry on, or press ✓ when you've said your line."
        }
        while pendingCommand == nil {
            try await Task.sleep(for: .seconds(1))
            if (try? listener.start(localeIdentifier: localeIdentifier, contextualStrings: contextualStrings)) != nil {
                errorMessage = nil
                return true
            }
        }
        pendingCommand = nil
        errorMessage = nil
        return false
    }

    /// No microphone: show the line state and wait for ✓ / ✕.
    private func waitForManualAdvance() async throws {
        phase = .listening
        while pendingCommand == nil { try await Task.sleep(for: .milliseconds(80)) }
        pendingCommand = nil
        live = nil
    }

    // MARK: Helpers

    /// How a run of this script is planned now: mode, who you're playing, reading and drill settings.
    func options(for script: Script) -> RehearsalOptions {
        var o = RehearsalOptions()
        o.mode = mode
        o.myCharacters = script.myCharacterIDs
        o.readStageDirections = settings.readStageDirections
        o.readSceneHeadings = settings.readSceneHeadings
        o.cueStyle = cueDrill && mode == .perform ? .cuesOnly(lastWords: RehearsalDefaults.cueWords) : .everything
        o.silenceMyLinesInListen = silenceMyLines
        return o
    }

    private func currentBlock(in scriptID: UUID) -> Block? {
        guard let id = currentBlockID else { return nil }
        return library.script(scriptID)?.blocks.first { $0.id == id }
    }

    func clearError() { errorMessage = nil }
}

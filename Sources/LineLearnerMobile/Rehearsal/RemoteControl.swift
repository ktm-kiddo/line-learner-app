import Foundation
import LineLearnerCore

extension RehearsalEngine {
    /// The rehearsal as an Apple Watch shows it: the phone's, on the watch that's its remote
    /// control, or the watch's own. `open`: the script whose rehearsal this is.
    func remoteState(open: UUID?, memory: MemoryLevel) -> RemoteState {
        var state = RemoteState()
        state.scriptID = open
        state.mode = mode
        state.memory = memory
        guard let open, scriptID == open else { return state }
        state.blockID = currentBlockID
        state.phase = switch phase {
        case .idle: .idle
        case .preparing: .preparing
        case .speaking: .speaking
        case .gap: .gap
        case .pause: .pause
        case .listening: .listening
        case .reviewing: .reviewing
        case .finished: .finished
        }
        state.isActive = isActive
        state.done = progress.done
        state.total = progress.total
        state.speaker = speaker.map(ClipIndex.speakerKey)
        if state.isYourLine {
            state.reached = live?.reached
            state.hintRange = hintRange
            state.hearsYou = listener.recognitionAvailable
        }
        state.message = hint
        state.error = errorMessage
        return state
    }
}

import Foundation

/// Running lines as a deck of cards: each shows your cue (what's said just before your line),
/// then your line once you've tried it from memory. The oldest way to learn lines, and one that
/// needs no sound, so it works on a watch.
public struct CueCard: Hashable, Sendable, Identifiable {
    /// Your line.
    public var lineID: UUID
    /// What comes right before it: another character's line, or the stage direction you speak
    /// after. nil at the top of a scene.
    public var cueID: UUID?
    /// The scene it's in.
    public var scene: String
    public var id: UUID { lineID }
}

public enum CueDeck {
    /// A card for each line `mine` speak, in script order, within `range` (a scene) or the whole play.
    public static func cards(for script: Script, mine: Set<UUID>, in range: Range<Int>? = nil) -> [CueCard] {
        var cards: [CueCard] = []
        for scene in script.scenes {
            var lastDialogue: UUID?
            var lastDirection: UUID?
            for i in scene.range {
                let block = script.blocks[i]
                switch block.kind {
                case .dialogue:
                    guard !block.spokenText.isEmpty else { continue }
                    if script.isSpoken(by: mine, block: block), range?.contains(i) ?? true {
                        cards.append(CueCard(lineID: block.id, cueID: lastDialogue ?? lastDirection, scene: scene.title))
                    }
                    lastDialogue = block.id
                    lastDirection = nil
                case .direction:
                    // The cue when no one has spoken yet in the scene. "Pause." is timing, not a cue.
                    if !StageBusiness.isTiming(block.spokenText) { lastDirection = block.id }
                case .sceneHeading, .transition:
                    break
                }
            }
        }
        return cards
    }
}

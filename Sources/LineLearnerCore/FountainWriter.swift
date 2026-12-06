import Foundation

/// Serialises a script to Fountain (https://fountain.io), the open plain-text screenplay format.
/// Round-trips through `ScriptParser`.
public enum FountainWriter {
    public static func write(_ script: Script) -> String {
        var out = "Title: \(script.title)\n"
        if !script.author.isEmpty { out += "Author: \(script.author)\n" }
        out += "\n"
        for block in script.blocks {
            // Where the original's pages began, so a re-import keeps the page markers.
            if let page = block.page { out += PageMarker.line(page) + "\n\n" }
            switch block.kind {
            case .sceneHeading:
                let text = block.plainText
                let natural = LineRules.sceneHeading(text) != nil
                out += (natural ? text : "." + text) + "\n\n"
            case .transition:
                out += "> " + block.plainText + "\n\n"
            case .direction:
                let text = block.plainText
                // Force action when it could be misread as a cue.
                out += (LineRules.screenplayCue(text) != nil ? "!" : "") + text + "\n\n"
            case .dialogue:
                let name = script.character(block.characterID)?.name.uppercased() ?? "UNKNOWN"
                out += (LineRules.screenplayCue(name) != nil ? name : "@" + name) + "\n"
                var line = ""
                for segment in block.segments {
                    switch segment {
                    case .parenthetical(let p):
                        if !line.isEmpty { out += line + "\n"; line = "" }
                        out += "(\(p))\n"
                    case .spoken(let s):
                        line += (line.isEmpty ? "" : " ") + s
                    }
                }
                if !line.isEmpty { out += line + "\n" }
                out += "\n"
            }
        }
        return out
    }

    /// A readable "sides" document: the whole script with one character's lines marked.
    public static func sides(_ script: Script, for characterIDs: Set<UUID>) -> String {
        script.blocks.map { block -> String in
            switch block.kind {
            case .sceneHeading: return "\n\(block.plainText.uppercased())\n"
            case .transition: return "\(block.plainText)\n"
            case .direction: return "    [\(block.plainText)]\n"
            case .dialogue:
                let name = script.character(block.characterID)?.name ?? "?"
                let mark = script.isSpoken(by: characterIDs, block: block) ? "▶ " : "  "
                return "\(mark)\(name.uppercased()): \(block.plainText)\n"
            }
        }.joined(separator: "\n")
    }
}

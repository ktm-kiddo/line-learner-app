import Foundation

/// A prompt for any AI chat (ChatGPT, Claude, Gemini…) that rewrites a script in the layout
/// Greenroom reads best. The example is parsed by the tests, so the prompt can't drift from
/// what the parser actually understands.
public enum FormattingPrompt {
    public static let example = """
    Title: The Garden Gate
    Author: Sam Rivera

    CHARACTERS
    MARGARET - a retired teacher, 70s, woman. Voice: low, dry and unhurried, with warmth underneath.
    TOMMY - her grandson, 8, boy. Voice: high, bright and breathless; talks fast when excited.
    MR. OKAFOR - the neighbour, 40s, man. Voice: deep, booming and cheerful, with a Nigerian accent.

    === Page 1 ===

    ACT ONE

    SCENE 1: The Garden

    [A small back garden. Morning. MARGARET kneels by a flower bed.]

    TOMMY: Grandma? Grandma, where are you?

    MARGARET: (without looking up) Out here, love.

    [TOMMY runs in, holding a jar.]

    TOMMY: I caught a beetle! Look —

    MARGARET: Not near my roses, you don't.

    [Pause.]

    TOMMY: Can I keep him?

    MARGARET & TOMMY: Please?

    === Page 2 ===

    SCENE 2: Over the Fence

    MR. OKAFOR: Morning, Margaret! Lovely day for it.

    MARGARET: It was, until —

    ALL: (laughing) Oh, stop it.

    ACT TWO

    SCENE 1: The Kitchen

    TOMMY: (singing) Twinkle, twinkle, little star,
    How I wonder what you are.

    MARGARET: Bed. Now.
    """

    public static let text = """
    Reformat the script I give you (pasted below, or attached as a PDF, photo or document) so a line-learning app can read it perfectly. Follow every rule exactly.

    THE WORDS
    - Keep every spoken word and stage direction exactly as written. Do not correct, modernise, shorten, summarise, reorder or add anything. Keep the original spelling and punctuation.
    - Remove only what isn't part of the play: running headers and footers, "(CONTINUED)", "(MORE)", "CONT'D", margin scene numbers, copyright notices and production notes. Page numbers are removed too, but each page's start is marked instead (rule 12).

    LAYOUT
    1. Start with "Title: " and the title, then "Author: " and the author (leave out the Author line if it isn't given).
    2. Then a line saying CHARACTERS, followed by one line per character, all on one line: the NAME IN CAPITALS, a space, a hyphen, a space, then a short description. Include their age (a number, or "20s", "40s", "70s") and whether they are a man, woman, boy or girl when the script says or clearly shows it. Then "Voice:" and a few words on how they sound, for the app's voice actors: pitch (high, low), texture (warm, gravelly, breathy, crisp), pace and energy, and any accent. Base it on the script: stage directions, what others say about them, and how they talk. Don't invent facts the script doesn't support, but do describe the voice their lines suggest.
    3. Put act and scene headings on their own lines, with a blank line before and after: "ACT ONE", then "SCENE 1: The Garden". Keep the script's own numbering and scene names. If the script has scenes but no acts, use only scenes. If it has neither, leave them out.
    4. Write every speech as the character's NAME IN CAPITALS, a colon, a space, then the words: "TOMMY: Grandma? Where are you?" Leave a blank line between speeches. Use exactly the same spelling of each name every time, matching the CHARACTERS list (never "HAMLET" in one place and "HAM." in another).
    5. A direction about how a line is said goes in round brackets inside the speech, where it happens: "MARGARET: (without looking up) Out here, love."
    6. Every other stage direction goes on its own line in square brackets, with blank lines around it: "[TOMMY runs in, holding a jar.]". Pauses too: "[Pause.]", "[Beat.]", "[Long pause.]", "[Silence.]".
    7. Several characters speaking together: "MARGARET & TOMMY: Please?". Everyone at once: "ALL: Hooray!"
    8. A speech that is cut off or interrupted ends with a dash: "It was, until —". Keep a "/" where the script marks where the next speaker overlaps.
    9. Songs and verse: the words are the singer's or speaker's speech. Keep the original line breaks, with each new line directly under the one before, and no blank lines inside a speech.
    10. If the original is in two columns (people speaking at the same time), write the speeches one after the other.
    11. Plain text only: no bold, italics, asterisks, # headings, bullet points or tables.
    12. Mark where each page of the original begins with a line of its own, "=== Page 12 ===", with a blank line before and after, using the page number printed on that page (if the pages aren't numbered, count from 1, starting at the first page of the play itself). If a page begins in the middle of a speech or stage direction, put the marker straight after that speech or direction ends, never inside it. Leave the markers out only if what I give you has no pages (for example, text typed straight into the chat).

    OUTPUT
    Reply with only the formatted script inside one plain-text code block, with nothing before or after it. If it's too long for one reply, stop at the end of a scene, close the code block, and write CONTINUE underneath it (outside the block). I'll ask for the next part, and you carry on from exactly where you stopped, in a new code block.

    EXAMPLE OF THE FORMAT

    \(example)

    THE SCRIPT TO FORMAT

    """
}

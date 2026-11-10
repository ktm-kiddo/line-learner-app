# Line Learner

A free, open-source Mac app for learning lines for school plays. Import a script and Line Learner
splits it into scenes, stage directions and each character's lines, then gives every character a voice.

- **Listen** — the whole scene is read aloud, each character in their own voice.
- **Perform** — pick your character. The cast reads their lines, then *waits for you*. Line Learner
  listens, follows along word by word, and moves on when you finish.

Everything runs on your Mac by default: Apple voices, on-device speech recognition, and optional
on-device Apple Intelligence. In Settings → Local Voices, download **Breeze TTS 2** (the top-rated open
voice model; each character's voice is designed from their casting note) or **Kokoro** (28 fast, natural
voices), both running entirely on your Mac, or bring your own API keys (OpenRouter, OpenAI, ElevenLabs)
for cloud voices and smarter parsing.

## Features

| | |
|---|---|
| **Import anything** | Paste text, or drop a PDF (including scanned pages, via OCR), Word, RTF, Final Draft `.fdx`, Fountain, text, or a photo of a page. |
| **Understands layouts** | Screenplay (`KID` / `(whispering)` / line), stage play (`HAMLET: …`, `HAMLET. …`), Fountain, cast lists, page numbers, `(CONT'D)`, ensemble cues (`ALL`, `KID & PARENT`). Every block gets a confidence score; doubtful ones are flagged. |
| **Acts & scenes** | Plays in acts show each act with its scenes inside it (`ACT ONE` → `SCENE 1`, or `ACT I, SCENE 2`), plus any prologue or epilogue. Jump to, rehearse or export a whole act or a single scene. |
| **Find, add and fix lines** | ⌘F finds a line by its words (or a character's name) and jumps there. Right-click any line to edit it, change its speaker or type, add a line above or below it, or record it. |
| **Record your own voice** | Record any line (or step through a character's lines: *Record Lines…*, ⌘⇧R) to play instead of the AI voice. Takes behave like any other audio — speed, trimming, levelling, exports, Prepare Audio and shared packages — and are kept apart from the cache, so clearing audio never deletes them. |
| **Tidy a script with any AI** | *Add a Script → Copy AI Prompt* copies a prompt for ChatGPT, Claude or Gemini that lays any script out in the format Line Learner reads best (tested: it parses with nothing left to review). |
| **AI, carefully** | "Improve with AI" (Apple Intelligence or any OpenRouter model) *labels line numbers* — it never rewrites your script, so no words can be paraphrased or lost. |
| **Voices** | Free, offline Apple neural voices (the older standard voices are only listed on Macs without enough neural ones, or when switched on in Settings), including **Siri's own voices** (all the American, British, Australian, Irish and South African Siri voices this Mac has downloaded — reached through Siri's private speech service, since macOS exposes only one to apps; if a macOS update closes that door the app falls back gracefully), **Breeze TTS 2** (≈4.7 GB, Apple silicon with 16 GB of memory; designs each character's voice from their casting note and age, then keeps it line to line; acts out directions like *(laughing)*; slower than real time, so render ahead with Prepare Audio; non-commercial licence, accepted before download), **Kokoro**, a natural AI voice model downloaded once in Settings → Local Voices (≈360 MB; 28 American and British voices, rendered offline at about 4× real time, with a voice sampler), or cloud voices via OpenRouter, OpenAI or ElevenLabs. Auto-casting gives each character a distinct voice matched to gender and age (inferred from "KID (8)", cast lists, and pronouns in stage directions). Ensemble lines play several voices together. Parentheticals are sent as acting directions to voices that support them. |
| **Perform mode** | Your line is masked (full / first letters / blurred / hidden) and each word reveals itself as you say it. Pause to think and it waits, then prompts you; say **"Line!"** for a prompt sooner. A word the recogniser might have misheard is given the benefit of the doubt, and one wrong word never fails a line. Strict mode, cue drills, and "teach me" replays when you stumble. |
| **Prepare & share** | *Script Audio* (toolbar) shows what's saved on this Mac per character, renders the rest in one go (cost shown first; saved lines are free), so rehearsals start instantly and work offline, and deletes a script's audio. Settings → Saved Audio lists audio per script and clears out unused clips; any line can be re-recorded from its menu. Voices from different providers are evened out to one loudness. The silence voices pad around each line is trimmed, and *Pacing* (Relaxed / Normal / Snappy, in the speed menu) sets the gap between lines and the length of scripted pauses. *Share Script with Audio* writes one `.linelearnerpack` file with the script and all its audio; opening it on another Mac imports both, so nothing is rendered or paid for again. |
| **Export** | A full read-through, a *rehearsal track* (your lines become timed silences), or a *cue track*, as high-quality `.m4a` or lossless `.wav`, with every voice (ensemble lines mix all of theirs). Set the speed, the pause between lines, scripted pauses, how long the gaps for your lines are, how much of each cue plays, a chime before your lines, stereo placement (each character at their own spot left to right), levelling and trimming; the sheet shows the length and cost first and remembers your choices. Export the whole script, an act or a scene, as one file or a folder with one numbered track per scene. Scripts export as Fountain, as "sides" with your lines marked, or as `.linelearner` files to share with your cast. |

### Keyboard

| Key | Action |
|---|---|
| Space | Play / pause |
| ⏯ / ⏮ / ⏭ (keyboard media keys, headphone buttons) | Play / pause, previous / next line |
| Return | I'm done with my line |
| Esc | Skip line / pause |
| H | Prompt me |
| ↑ / ↓ | Previous / next line |
| ⌘1 / ⌘2 | Listen / Perform |
| ⌘K | Cue drill |
| ⌘I | Show / hide cast |

## Building

Requires macOS 26 or later and Swift 6.2 or later. Full Xcode is **not** required.

```sh
./scripts/bundle.sh          # → build/Line Learner.app (signed ad hoc, with mic permissions)
open "build/Line Learner.app"
./scripts/dmg.sh             # → build/Line-Learner-<version>.dmg, drag-to-Applications

./scripts/test.sh            # unit tests (parser, matcher, planner, AI assembly)
./scripts/build.sh           # debug build only
```

You can also open `Package.swift` in Xcode.

The app is signed ad hoc, not notarised (that needs a paid Apple Developer account), so on another
Mac the first launch from the DMG is blocked once; then choose System Settings → Privacy & Security → **Open Anyway**.
(Right-click → Open no longer skips this on macOS 15 and later.)

> **Command Line Tools only?** The macOS 27 SDK implements SwiftUI's `@State` as a macro whose plugin
> ships only with Xcode. The scripts detect this and compile against the macOS 26 SDK, and the app runs
> fine on macOS 27. The scripts also point the compiler at the Swift Testing macro plugin.

Diagnostics (no windows, nothing played aloud, a throwaway library):

```sh
BIN="$(./scripts/build.sh --show-bin-path)/LineLearner"
"$BIN" --selftest            # voices → casting → rendering → cache → export mix and settings → speech availability
"$BIN" --performtest         # Perform mode end to end: synthesised speech in place of the microphone (clean,
                             # thinking pauses, a wrong word, run-on lines, a wrong line), cast muted
"$BIN" --snapshot out/       # renders key screens to PNGs off-screen
"$BIN" --layoutcheck live    # hosts the window hierarchy off-screen to catch layout loops
"$BIN" --voicetest [model]   # renders real lines with every OpenRouter voice model (uses your key; a few cents)
LL_MODELS_DIR=/tmp/models "$BIN" --breezetest  # the same for Breeze (~4.7 GB): licence gate, cancel, private Python,
                             # voices designed from casting notes (pitch-checked), lines transcribed back, delete
LL_MODELS_DIR=/tmp/models "$BIN" --kokorotest  # downloads Kokoro (~360 MB) into a scratch folder: cancel, checksum,
                             # install, 4 accents transcribed back, speed, pitch, casting, delete
                             # and checks each clip opens, plays, isn't clipped or cut short, and says the words

# Drives the *real* app (window, toolbar, sidebar) off-screen with a throwaway library:
LL_AUTOTEST=sample LL_LIBRARY=/tmp/ll-test "$BIN"   # also =import, =typing (keys reach text fields),
                                                    # =open (file opened at launch), =engine (muted one-scene run)
LL_APPEARANCE=light "$BIN" --snapshot out/          # renders in light (or dark) mode
LL_SNAPSHOT_STRESS=1 "$BIN" --snapshot out/         # awkward scripts: empty, one line, huge cast, narrow window
"$BIN" --audiostatus         # how much of each script in your library has saved audio
LL_LIBRARY=/tmp/lib-copy "$BIN" --packagetest /tmp/test.linelearnerpack  # shares the biggest script with its audio,
                                                    # printing progress and timing (only reads the audio cache)
```

## iPhone

The iPhone app plays scripts made on the Mac: import, cast, render and fix scripts on the Mac, then
**Share Script with Audio** and AirDrop the `.linelearnerpack` to your phone (or open it from Files
or Mail). It opens in Line Learner with every voice the Mac cast. Listen and Perform work as on the
Mac, plus cue drills, memory levels, peeking (tap your current line), speed and pacing, scene
navigation, lock-screen and headphone controls, and playback with the screen locked. Share a script
again after editing it on the Mac and the phone updates its copy, keeping who you're playing. It
has no AI, script import or voice rendering: lines that arrive without audio (a plain `.linelearner`
file, or narration the Mac never rendered) are read by the iPhone's own voices.

Building it needs Xcode (with an iOS SDK) and an Apple Developer account:

1. Open `Mobile/LineLearner.xcodeproj`.
2. Select the **LineLearnerApp** target → Signing & Capabilities → choose your team. If Xcode says
   the bundle identifier `org.linelearner.LineLearner` isn't available, change it to one of your own.
3. Pick your iPhone as the destination and press Run. iOS 26 or later.

Packages shared before the iPhone app existed have no clip index (`clips.json`), so the phone can't
tell which audio belongs to which line; share them again from an updated Mac app.

Almost all the iPhone app lives in the `LineLearnerMobile` package target, which also builds for
macOS, so it compiles and is tested without Xcode (`./scripts/test.sh --filter LineLearnerMobileTests`).
`Mobile/` holds only the app's shell: entry point, icon and Info.plist. The project is generated
from `Mobile/project.yml` with [XcodeGen](https://github.com/yonaskolb/XcodeGen) (run `xcodegen`
in `Mobile/` after changing it); the generated project is checked in.

```sh
LL_PACK=~/Desktop/Play.linelearnerpack ./scripts/test.sh --filter RealPackage  # imports a real package as the
                             # phone does, checks every line finds its audio, plays the opening (muted)
LL_SNAPSHOT=out/ ./scripts/test.sh --filter Snapshot  # renders the phone's script page off-screen
# UI tests drive the real app with touches in a (hidden) Simulator, e.g. tapping Current Line mid-scroll:
xcodebuild test -project Mobile/LineLearner.xcodeproj -scheme LineLearnerApp -destination 'platform=iOS Simulator,name=iPhone 18 Pro'
swift scripts/assets/make-ios-icon.swift Mobile/LineLearner/Assets.xcassets/AppIcon.appiconset/AppIcon.png
```

## Architecture

```
Sources/
  LineLearnerCore/          Pure Swift, no UI, fully unit-tested
    Model.swift             Script · Block · Segment · Role · VoiceSelection
    ScriptParser.swift      Rule-based layout analysis with per-block confidence
    CharacterProfiler.swift Gender / age / casting-note inference
    AIAnalysis.swift        LLM contract: label numbered lines → rebuild from source
    LineMatcher.swift       Word alignment for Perform mode, masking, prompts
    LineTracker.swift       Following a line across recognisers; deciding when it's over
    RehearsalPlan.swift     Script + options → steps (speak / perform / gap)
    FountainWriter.swift    Export
    ClipIndex.swift         Which audio file plays for each line (shared packages → the phone)
  LineLearner/              The macOS app (SwiftUI, main-actor by default)
    App/                    Entry point, AppModel (object graph), sample, diagnostics (self-test, snapshots, autotest)
    Models/                 ScriptStore (JSON library), AppSettings, APIKeys
    Services/
      Import/               PDF/OCR, Word/RTF, Final Draft, images
      AI/                   OpenRouter & on-device clients, chunked analysis
      Voice/                SpeechProvider interface, Apple/OpenAI-compatible/ElevenLabs, casting, cache
      Audio/                Clip playback, effects (speed, pitch, levelling, trimming), export mixer
      Speech/               Microphone, recognition, voice-activity detection
    Features/               Reader · Rehearsal (engine + bar) · Cast · Import · Export · Settings · Library
  LineLearnerMobile/        The iPhone app (builds for macOS too, for tests)
    Library/                Packages in (a small zip reader: iOS has no ditto), scripts, audio
    Audio/ Speech/ Voice/   The Mac's player, listener and effects with an iOS audio session; the
                            Mac's clips, or the phone's own voices for lines without audio
    Rehearsal/              The Mac's engine, lock-screen controls
    UI/                     Library · script page · rehearsal bar · scenes, part and settings sheets
Mobile/                     The iPhone app's Xcode shell (generated from project.yml)
```

### Key decisions

1. **Scripts are JSON files, not a database.** Each script is one readable `.linelearner` file in
   `~/Library/Application Support/LineLearner/Scripts`. It's portable, shareable with a castmate,
   diff-able, and easy to back up. Writes are debounced and atomic.
2. **Every line is an audio clip.** Every voice provider, Apple's included, renders to a file,
   cached under a SHA-256 of *(provider, model, voice, rate, pitch, direction, persona, text)*.
   Playback, prefetching, caching and export share one path, so exporting audio you've already
   listened to costs nothing, and editing one line re-renders only that line.
3. **The parser runs in layers.** Deterministic rules come first: instant, offline, free, and
   they score their own confidence. An LLM is optional, and it only *classifies numbered lines*:
   the app rebuilds text from the original, so it can't hallucinate lines. Anything the model
   skips goes back through the rule-based parser, flagged for review. A review UI (hover `•••` or
   right-click) fixes the rest.
4. **One engine for both modes.** `RehearsalPlanner` (pure, tested) turns a script into steps.
   `RehearsalEngine` runs them. Listen and Perform differ only in how the actor's lines are
   planned, and so does export.
5. **Deciding when a line is done.** `LineEnding` (pure, tested) decides, whichever comes first:
   the actor reaches the end of the line and pauses (~0.45s); they get nearly to the end and go
   quiet past the silence timeout; or they press Return. A pause in the *middle* of a line is
   thinking time, not an ending: it earns a prompt after the "prompt me when stuck" delay, and the
   line only ends if they stay silent as long again.
6. **Hearing what was said, not what was typed.** Recognisers rewrite speech ("they're" → "they
   are", "half past three" → "3:30", "witch" → "which") and swallow small words. `LineMatcher`
   aligns words with an edit distance that has a *free trailing gap* (half-said lines are progress,
   not errors), compares them by sound as well as spelling, lets one word stand for several
   (contractions, numbers, times), and forgives an unheard "the" or "of" between words it did hear.
   Two on-device recognisers run on one `SpeechAnalyzer`: `DictationTranscriber` reports each word
   as it's said, `SpeechTranscriber` is a second slower but sturdier in noise. `LineTracker` merges
   them: a word either one caught counts, and once heard it stays heard, so a recogniser changing
   its mind never moves progress backwards. One wrong word never fails a line (short of Strict at
   100%), because on a three-word line it's as likely the recogniser's mistake as the actor's.
   The app also never hears itself: the microphone opens only on the actor's turn, after the cast's
   audio stops. The recognisers are primed with the line's words (`contextualStrings`), and voice
   activity uses an adaptive noise floor, which helps in noisy classrooms.
7. **Concurrency.** The app target defaults to `MainActor` isolation. Heavy work (parsing, OCR,
   synthesis, mixing, HTTP) lives in `nonisolated` types and `@concurrent` functions. Callbacks
   from audio and recogniser threads are built in `nonisolated` factories, so the Swift 6 runtime's
   isolation checks hold.

## Privacy

No accounts, no analytics, no server. API keys are stored in `~/Library/Application Support/LineLearner/api-keys.json` (readable only by your user account) and sent only to the
provider they belong to. Microphone audio is transcribed on-device and never stored. Kokoro runs on-device: the
model and the open-source [sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx) engine are downloaded from GitHub
once (checked against pinned SHA-256 hashes; a dropped connection resumes where it stopped) into `~/Library/Application Support/LineLearner/Models`, and
text never leaves your Mac. Kokoro-82M and sherpa-onnx are Apache-2.0; sherpa-onnx includes espeak-ng (GPL-3.0).
Breeze TTS 2 runs the same way: the 8-bit MLX model (pinned revision, checked against SHA-256) plus a private
Python 3.12 with exactly pinned packages (MLX Audio), built by `uv` inside that folder, never touching your system
Python. Its weights are under the BreezeBlue Research and Non-Commercial License, which the app asks you to accept.

## License

MIT

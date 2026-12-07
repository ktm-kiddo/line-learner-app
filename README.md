# Greenroom

A free, open-source Mac app for learning lines for plays. Import a script and Greenroom
splits it into scenes, stage directions and each character's lines, then gives every character a voice.

- **Listen** — the whole scene is read aloud, each character in their own voice.
- **Perform** — pick your character. The cast reads their lines, then *waits for you*. Greenroom
  listens, follows along word by word, and moves on when you finish.

Everything runs on your Mac by default: Apple voices and on-device speech recognition. In Settings → Voices, download **Breeze TTS 2** (the top-rated open
voice model; each character's voice is designed from their casting note) or **Kokoro** (28 fast, natural
voices), both running entirely on your Mac, or sign in to OpenRouter (in the browser; no keys to paste) for
cloud voices from ElevenLabs, Google and others.

## Features

| | |
|---|---|
| **Import anything** | Paste text, or drop a PDF (including scanned pages, via OCR), Word, RTF, Final Draft `.fdx`, Fountain, text, or a photo of a page. |
| **Understands layouts** | Screenplay (`KID` / `(whispering)` / line), stage play (`HAMLET: …`, `HAMLET. …`), Fountain, cast lists, page numbers, `(CONT'D)`, ensemble cues (`ALL`, `KID & PARENT`). Every block gets a confidence score; doubtful ones are flagged. |
| **Page markers** | Scripts remember where the original's pages began, so "from the top of page 12" is easy to find: a faint rule with the page number marks each page. PDFs and photos are marked as they're imported, using the numbers printed on the pages when they're there (so a cover and cast list don't throw the count off); the AI formatting prompt keeps the markers as `=== Page 12 ===` lines. |
| **Acts & scenes** | Plays in acts show each act with its scenes inside it (`ACT ONE` → `SCENE 1`, or `ACT I, SCENE 2`), plus any prologue or epilogue. Jump to, or export, a whole act or a single scene. |
| **Bookmarks** | Mark any line (right-click on the Mac, touch and hold on iPhone) and name it; bookmarks are listed with the scenes on Mac, iPhone and Watch, to jump to or rehearse from. |
| **Find, add and fix lines** | ⌘F finds a line by its words (or a character's name) and jumps there. Right-click any line to edit it, change its speaker or type, add a line above or below it, or record it. |
| **Record your own voice** | Record any line (or step through a character's lines: *Record Lines…*, ⌘⇧R) to play instead of the AI voice. Takes behave like any other audio — speed, trimming, levelling, exports, Prepare Audio and shared packages — and are kept apart from the cache, so clearing audio never deletes them. |
| **Tidy a script with any AI** | *Add a Script → Copy AI Prompt* copies a prompt for ChatGPT, Claude or Gemini that lays any script out in the format Greenroom reads best (tested: it parses with nothing left to review). |
| **Voices** | Free, offline Apple neural voices (the older standard voices are only used on Macs without enough neural ones), including **Siri's own voices** (all the American, British, Australian, Irish and South African Siri voices this Mac has downloaded — reached through Siri's private speech service, since macOS exposes only one to apps; if a macOS update closes that door the app falls back gracefully), **Breeze TTS 2** (≈4.7 GB, Apple silicon with 16 GB of memory; designs each character's voice from their casting note and age, then keeps it line to line; acts out directions like *(laughing)*; slower than real time, so render ahead with Prepare Audio; non-commercial licence, accepted before download), **Kokoro**, a natural AI voice model downloaded once in Settings → Local Voices (≈360 MB; 28 American and British voices, rendered offline at about 4× real time, with a voice sampler), or cloud voices (ElevenLabs, Google and others) through one OpenRouter sign-in: you pay OpenRouter for what you use, and a few voices are free. Auto-casting gives each character a distinct voice matched to gender and age (inferred from "KID (8)", cast lists, and pronouns in stage directions). Ensemble lines play several voices together. Cloud voices are sent the line alone, exactly as written, and (for models that take direction, such as Google's) a few words on how to say it: what the parentheticals say about the voice (*whispering*, not *crossing to the door*), or else the character's manner from their casting note. Every cloud clip is then checked against its line (how long the speech runs and, where this Mac can transcribe the language, how many words are heard) and rendered again if the voice added to it, cut it short or came back silent. |
| **Perform mode** | Your line is masked (full / first letters / blurred / hidden) and each word reveals itself as you say it. Pause to think and it waits, then prompts you; say **"Line!"** for a prompt sooner. A word the recogniser might have misheard is given the benefit of the doubt, and one wrong word never fails a line. Cue drills, and a choice of what happens when you stumble: carry on, hear the line, or hear it and try again. |
| **Prepare & share** | *Script Audio* (toolbar) shows what's saved on this Mac per character, renders the rest in one go (cost shown first; saved lines are free), so rehearsals start instantly and work offline, and deletes a script's audio. Settings → Storage lists audio per script and clears out unused clips; any line can be re-recorded from its menu. Voices from different providers are evened out to one loudness. The silence voices pad around each line is trimmed, and *Pacing* (Relaxed / Normal / Snappy, in the speed menu) sets the gap between lines and the length of scripted pauses. *Send Script with Audio* packs the script and all its saved audio into one `.greenroom` file (as is a script sent on its own; older `.linelearner` and `.linelearnerpack` files still open) and opens the share menu; opening it on another Mac or an iPhone imports both, so nothing is rendered or paid for again. |
| **Export** | A full read-through, a *rehearsal track* (your lines become timed silences), or a *cue track*, as high-quality `.m4a` or lossless `.wav`, with every voice (ensemble lines mix all of theirs). Set the speed, the pause between lines, scripted pauses, how long the gaps for your lines are, how much of each cue plays, a chime before your lines, stereo placement (each character at their own spot left to right), levelling and trimming; the sheet shows the length and cost first and remembers your choices. Export the whole script, an act or a scene, as one file or a folder with one numbered track per scene. *Send Script* (AirDrop, Messages, Mail) shares the script itself with your cast or your phone; *Send Script with Audio* sends its audio along too. |

### Keyboard

| Key | Action |
|---|---|
| Space | Play / pause |
| ⏯ / ⏮ / ⏭ (keyboard media keys, headphone buttons) | Play / pause, previous / next line |
| Return | I'm done with my line |
| Esc | Skip line / pause |
| H | Prompt me |
| ↑ / ↓ | Previous / next line |
| → | Skip to my next line (starts a couple of lines before it) |
| ⌘1 / ⌘2 | Listen / Perform |
| ⌘K | Cue drill |
| ⌘I | Show / hide cast |
| ⌘Return (typing a line) | Save it and type the next line below |

## Building

Requires macOS 26 or later and Swift 6.2 or later. Full Xcode is **not** required.

```sh
./scripts/bundle.sh          # → build/Greenroom.app (signed ad hoc, with mic permissions)
open "build/Greenroom.app"
./scripts/dmg.sh             # → build/Greenroom-<version>.dmg, drag-to-Applications

./scripts/test.sh            # unit tests (parser, matcher, planner, AI assembly)
./scripts/build.sh           # debug build only
```

You can also open `Package.swift` in Xcode.

For the Mac App Store, build with `LL_APP_STORE=1` set: it leaves out what the App Store doesn't
allow (Siri's own voices, reached through private API; Breeze, which runs a Python of its own) and
the voices that need an account elsewhere.

```sh
LL_APP_STORE=1 ./scripts/bundle.sh   # → build/AppStore/Greenroom.app, in the App Sandbox
```

That copy is signed with the sandbox entitlements in `scripts/assets/AppStore.entitlements`
(microphone, outgoing network, files you choose) and sits beside `build/Greenroom.app` rather than
replacing it. It keeps its library, voices and settings in a container of its own under
`~/Library/Containers`, so it starts empty and doesn't touch the everyday copy's data. Signed ad hoc
it runs on this Mac, for trying the sandbox.

To upload it (a paid Apple Developer account), name the two certificates and the Mac App Store
provisioning profile, and the script also writes the installer package to send with Transporter:

```sh
LL_APP_STORE=1 \
LL_SIGN_IDENTITY="Apple Distribution: Your Name (TEAMID)" \
LL_INSTALLER_IDENTITY="3rd Party Mac Developer Installer: Your Name (TEAMID)" \
LL_PROVISIONING_PROFILE=~/Downloads/Greenroom_Mac_App_Store.provisionprofile \
./scripts/bundle.sh                  # → build/AppStore/Greenroom-<version>-<build>.pkg
```

The Mac and iPhone apps share the bundle identifier `org.linelearner.LineLearner`, so in App Store
Connect they are one app with two platforms.

Without Siri's speech service this variant has the one Siri voice macOS offers publicly, beside
Kokoro's and Apple's other voices. In the sandbox, `--selftest`, `--kokorotest` (given an
`LL_MODELS_DIR` inside the app's container) and `--performtest` all pass.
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
                             # and checks each says its line and no more, including lines a model could take
                             # for a request ("Tell me a story about a dragon.") and a line with a direction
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
LL_LIBRARY=/tmp/lib-copy "$BIN" --packagetest /tmp/test.greenroom  # shares the biggest script with its audio,
                                                    # printing progress and timing (only reads the audio cache)
```

## iPhone

The iPhone (and iPad) app works on its own or with the Mac. **Add a Script** (+) reads a PDF (even
a scan), Final Draft, Fountain, RTF or text file, scans paper pages with the camera, reads photos of
pages, or takes pasted text, all on the device, with the same parser as the Mac, and shows what it
found before adding it. PDFs and script files can also be opened in Greenroom from Files, Mail or
Safari. Scripts added this way are read by the device's own voices. To bring a script over from the Mac,
choose **Send Script** there and AirDrop it to your phone: it's read by the same Kokoro voices. **Send Script with Audio** brings the Mac's audio too, so cloud and Breeze voices come across as well. Listen and Perform work as on the Mac, plus cue drills, memory levels, peeking
(tap your current line), speed and pacing, scene navigation, lock-screen and headphone controls, and
playback with the screen locked. Share a script again after editing it on the Mac and the phone
updates its copy, keeping who you're playing.

A fresh install, on the Mac or the iPhone, comes with a sample scene ("The Box") and a short
tutorial (`Tutorial` in LineLearnerCore). It can be seen again from Settings → How Greenroom Works
on iPhone, or Help → Greenroom Tutorial on the Mac.

Building it needs Xcode (with an iOS SDK) and an Apple Developer account:

1. Open `Mobile/LineLearner.xcodeproj`.
2. Select the **LineLearnerApp** target → Signing & Capabilities → choose your team. If Xcode says
   the bundle identifier `org.linelearner.LineLearner` isn't available, change it to one of your own.
3. Pick your iPhone as the destination and press Run. iOS 26 or later.

**Free, all of it.** Greenroom has no purchases, subscriptions or ads: the Apple Watch app and
every theme (Typewriter, Prompt Book, Playbill) come with it. To render the Mac themes
off-screen, run `LL_SNAPSHOT_THEMES=1 LineLearner --snapshot <folder>`.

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
# The first launch and adding a script, with a screenshot of each screen (uninstall the app first, so
# it's a fresh install). Run it on an iPad and the iPhone Duo too:
TEST_RUNNER_LL_SHOTS=out/ xcodebuild test … -only-testing:LineLearnerUITests/TourTests
swift scripts/assets/make-ios-icon.swift Mobile/LineLearner/Assets.xcassets/AppIcon.appiconset/AppIcon.png
```

## Apple Watch

The watch app comes with the iPhone app (it installs on a paired watch with it) and rehearses on
its own, with the phone left at home:

- **Your scripts, synced.** Every script on the phone appears on the watch, and stays up to date
  as you add, edit or delete them, and as you choose who you're playing on either one.
- **Perform and Listen on the watch.** The cast's lines play through the watch's speaker (or your
  Bluetooth headphones, if connected), and on your line the watch's microphone listens for when
  you've finished saying it, then carries on. watchOS has no speech recognition, so the watch goes
  by the sound of your voice: it can tell when you've stopped, not whether the words were right.
  Tap ✓ to move on yourself, 💡 for the next words, or ⏭ to skip. Your lines show as the memory
  level you chose (full, first letters, blurred, hidden).
- **Download Voices.** On a script, **Download Voices** brings the cast's voices from the phone
  (the Mac's clips, or the phone's own voices), sped up as cast, levelled, trimmed, and compressed
  for speech, about a quarter of a megabyte a minute. It arrives in bundles you can rehearse
  during, carries on in the background, and resumes where it stopped. Until a line's voice
  arrives, the watch reads it in one of its own voices, so a script works the moment it syncs.
- **Run Lines.** Cue cards in silence: the cue, then try your line and reveal it.
- **A remote for the phone.** When the phone's in reach, a rehearsal on it can be started and
  controlled from the watch instead.

It's built with the iPhone app: run **LineLearnerApp** to a phone with a paired watch (watchOS 26
or later), or pick the **LineLearnerWatchApp** scheme to run it on the watch directly. Its logic
is the `LineLearnerWatch` package target, which uses the phone's engine (`LineLearnerMobile`
builds for watchOS without its UI), so it's tested with the rest (`./scripts/test.sh`).

The Simulator can't send files between phone and watch, so there both apps fall back to live
messages. To check the watch off-screen:

```sh
# Muted, without the microphone (✓ ends your lines), straight to a screen of the first script
# (script, scenes, part, run, listen, perform, voices, remote):
SIMCTL_CHILD_LL_MUTED=1 SIMCTL_CHILD_LL_NO_MIC=1 SIMCTL_CHILD_LL_OPEN=perform \
  xcrun simctl launch <watch> org.linelearner.LineLearner.watchkitapp
LL_SNAPSHOT=out/ ./scripts/test.sh --filter WatchSnapshot  # renders cue cards and the player
```

## Architecture

```
Sources/
  LineLearnerCore/          Pure Swift, no UI, fully unit-tested
    Model.swift             Script · Block · Segment · Role · VoiceSelection
    ScriptParser.swift      Rule-based layout analysis with per-block confidence
    CharacterProfiler.swift Gender / age / casting-note inference
    SignInCode.swift        Browser sign-in (PKCE): verifier, challenge, reading the callback
    LineMatcher.swift       Word alignment for Perform mode, masking, prompts
    LineTracker.swift       Following a line across recognisers; deciding when it's over
    RehearsalPlan.swift     Script + options → steps (speak / perform / gap)
    FountainWriter.swift    Export
    ClipIndex.swift         Which audio file plays for each line (shared packages → the phone)
    WatchSync.swift         What the phone and watch say to each other · WatchAudio.swift: voices for the watch
    VoiceActivity.swift     A voice against the room's noise floor · CueCards.swift: Run Lines decks
  LineLearner/              The macOS app (SwiftUI, main-actor by default)
    App/                    Entry point, AppModel (object graph), sample, diagnostics (self-test, snapshots, autotest)
    Models/                 ScriptStore (JSON library), AppSettings
    Services/
      Import/               PDF/OCR, Word/RTF, Final Draft, images
      Voice/                SpeechProvider interface, Apple/Breeze/Kokoro/OpenRouter (and its sign-in), casting, cache
      Audio/                Clip playback, effects (speed, pitch, levelling, trimming), export mixer
      Speech/               Microphone, recognition, voice-activity detection
    Features/               Reader · Rehearsal (engine + bar) · Cast · Import · Export · Settings · Library
  LineLearnerMobile/        The iPhone app (builds for macOS too, for tests)
    Library/                Packages in (a small zip reader: iOS has no ditto), scripts, audio
    Audio/ Speech/ Voice/   The Mac's player, listener and effects with an iOS audio session; the
                            Mac's clips, or the phone's own voices for lines without audio
    Rehearsal/              The Mac's engine, lock-screen controls; LocalRehearsal (the engine for the watch)
    UI/                     Library · script page · rehearsal bar · scenes, part and settings sheets
    Watch/                  The phone's side of the watch: syncing scripts, making its audio, the remote
  LineLearnerWatch/         The watch app: its copy of the scripts and voices, the link to the phone
    UI/                     Library · script · scenes · part · cue cards · player and remote
Mobile/                     The iPhone and watch apps' Xcode shell (generated from project.yml)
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
   they score their own confidence. There is no model in the app: for a script the rules can't
   make sense of, Copy AI Prompt has a chatbot of the person's choosing lay it out first. A
   review UI (hover `•••` or right-click) fixes the rest.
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
   its mind never moves progress backwards. The mistakes a line is allowed are a share of its words (at 70%, one
   in a three-word line, three in a ten-word one), so a one-word line said wrong is corrected.
   The app also never hears itself: the microphone opens only on the actor's turn, after the cast's
   audio stops. The recognisers are primed with the line's words (`contextualStrings`), and voice
   activity uses an adaptive noise floor, which helps in noisy classrooms.
7. **Concurrency.** The app target defaults to `MainActor` isolation. Heavy work (parsing, OCR,
   synthesis, mixing, HTTP) lives in `nonisolated` types and `@concurrent` functions. Callbacks
   from audio and recogniser threads are built in `nonisolated` factories, so the Swift 6 runtime's
   isolation checks hold.

## Privacy

No analytics, no server, and no account unless you want cloud voices. Signing in to OpenRouter happens in your browser; the key it gives this Mac is stored in `~/Library/Application Support/LineLearner/api-keys.json` (readable only by your user account) and sent only to OpenRouter, along with the lines to be spoken. Microphone audio is transcribed on-device and never stored. On Apple Watch it isn't transcribed at all, only measured for loudness. Scripts and voices go between your iPhone and watch directly. Kokoro runs on-device: the
model and the open-source [sherpa-onnx](https://github.com/k2-fsa/sherpa-onnx) engine are downloaded from GitHub
once (checked against pinned SHA-256 hashes; a dropped connection resumes where it stopped) into `~/Library/Application Support/LineLearner/Models`, and
text never leaves your Mac. Kokoro-82M and sherpa-onnx are Apache-2.0; sherpa-onnx includes espeak-ng (GPL-3.0).
Breeze TTS 2 runs the same way: the 8-bit MLX model (pinned revision, checked against SHA-256) plus a private
Python 3.12 with exactly pinned packages (MLX Audio), built by `uv` inside that folder, never touching your system
Python. Its weights are under the BreezeBlue Research and Non-Commercial License, which the app asks you to accept.

## License

MIT

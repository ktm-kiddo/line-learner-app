# Greenroom (line-learner-app)

A free app for learning lines for plays: Mac (SwiftUI, Swift package), iPhone/iPad and Apple
Watch (thin Xcode shells in `Mobile/` around package targets). Import a script, it's parsed into
scenes, directions and each character's lines; Listen reads it aloud with a voice per character,
Perform listens to the actor say their lines (on-device speech recognition). Everything is free:
no purchases (removed in 9af71a8; don't reintroduce StoreKit).

## Layout

| Target | What |
|---|---|
| `Sources/LineLearnerCore` | Pure logic, no UI: model (`Model.swift`), parser, PDF/OCR text (`ScriptText`), matcher/tracker (Perform), rehearsal planning, themes' colours (`AppTheme`), watch sync. Fully unit-tested. Builds for every platform. |
| `Sources/LineLearner` | The Mac app (executable). `App/` (AppModel, entry, off-screen test runners), `Features/` (Reader, Rehearsal, Cast, Import, Export, Settings, Library), `Services/` (Voice providers, Audio). |
| `Sources/LineLearnerMobile` | The iPhone app minus its shell. Also builds for macOS (so it's tested without the iOS SDK) and partly for watchOS. |
| `Sources/LineLearnerWatch` | The watch app minus its shell. |
| `Sources/KokoroVoice`, `CBZip2` | On-device Kokoro voice engine (sherpa-onnx binary targets) and bz2 for its downloads. |
| `Mobile/` | Xcode project (generated from `project.yml` by XcodeGen), app shells, privacy manifests, UI tests. |

**Mac and iPhone mirror each other.** Many files exist twice with the same shape: the two
`RehearsalEngine.swift`, `AudioEffects.swift`, `BlockViews.swift` (with `WordFlow`), script views,
theme pickers. A fix to one usually belongs in the other; grep both. Watch UI (`LineText.swift`)
often needs the same change too.

## Commands

```sh
swift build                      # everything that builds for macOS (Mac app, Core, Mobile, Watch)
swift test                       # all unit tests (Swift Testing), ~180, a few seconds
swift test --filter PageMarkerTests
LL_APP_STORE=1 swift build       # the App Store variant (no private Siri API): check it still compiles
./scripts/bundle.sh              # → build/Greenroom.app (the user's own copy; see below)

# iPhone + Watch for real (code inside #if os(iOS)/os(watchOS) isn't compiled by `swift build`):
cd Mobile && xcodebuild -project LineLearner.xcodeproj -scheme LineLearnerApp \
  -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
```

Use the default DerivedData for `xcodebuild`: a `-derivedDataPath` under `/tmp` fails (binary
targets' symlinks resolve through `/private/tmp`). Off-screen diagnostics (`--selftest`,
`--performtest`, `--snapshot`, `LL_AUTOTEST=…`) are listed in README → Building.

## Working with this user

- **Commit and push to `main` only.** No branches, no PRs.
- **Conventional Commits** (`fix(perform): …`, `feat(mac): …`, `perf(reader): …`, `docs: …`), a body
  saying what changed and why, one logical change per commit, each commit building on its own.
  End with the Co-Authored-By line. Update `CHANGELOG.md` (Keep a Changelog, under Unreleased)
  with every user-facing change.
- **Check `git status` for untracked files before committing.** Earlier commits once left out
  whole source folders, and the pushed code didn't build.
- **Don't launch the app or put anything on the user's screen** (windows, dialogs, permission
  prompts, screenshots). Verify with builds, unit tests and the off-screen diagnostics. The user
  rebuilds and opens the app themselves: `./scripts/bundle.sh && open build/Greenroom.app`.
- **Off-screen runs share the user's real data.** Voices, recordings, the OpenRouter key and the
  audio cache under `~/Library/Application Support/LineLearner` and `~/Library/Caches/LineLearner`
  are the real ones. Never delete there to "clean up".
- The user writes in plain language and often sends several requests at once, mid-task. Keep a
  list and account for each one at the end.

## Pitfalls that have bitten before

- **Main-actor default isolation + system callbacks = crash.** The Mac, Mobile and Watch targets use
  `.defaultIsolation(MainActor.self)`, so a closure written inside them is main-actor isolated.
  Handed to a system API that calls it on another queue (AVAudioApplication handlers, MPRemoteCommand
  targets, NSColor/UIColor dynamic providers, WatchConnectivity, Siri TTS callbacks), it traps with
  `dispatch_assert_queue` / EXC_BREAKPOINT. Build such closures in a `nonisolated static func` and
  hop back with `Task { @MainActor in … }` (see `MediaKeys.add`, `MediaKeys.muteHandler`).
- **Don't hook AirPods/headset presses through `AVAudioApplication`'s input-mute handler.** macOS
  calls it for mute-state changes too (e.g. as the mic opens), and setting the mute state from it
  re-triggers it: Perform mode flipped between paused and playing until it was removed (0db43bf).
  Anything touching audio hardware or the mic must be tried by the user on real hardware before
  it's relied on; say so rather than assume.
- **Saved data must stay readable across versions.** Scripts travel between castmates' devices.
  New `Block`/`Script`/`Role` fields are optional with `decodeIfPresent` defaults (see "Tolerant
  decoding" in `Model.swift`). Settings migrations keep the old look (e.g. `AppTheme.formerAppearance`).
- **Performance in the reader**: long scripts have thousands of blocks. Don't store fast-changing
  scroll state in `@State` on `ScriptReaderView` (it re-diffs every block); per-row work in
  `BlockRow` runs for every visible row on every engine change, so no file-system or linear scans there.
- **Swift Testing `#expect`**: no `mutating` calls inside it, and key-path arguments such as
  `allSatisfy(\.isCorrect)` can fail to compile in the macro; use closures.
- **zsh**: a command stored in a variable (`S="python3 x.py"; $S …`) isn't word-split. Use a function.
- **Private API**: Siri voices (incl. macOS 27's expressive "fmvoice" generation) go through
  `SiriTTSService` at runtime (`SiriAssistantVoices.swift`), excluded from `LL_APP_STORE=1` builds.

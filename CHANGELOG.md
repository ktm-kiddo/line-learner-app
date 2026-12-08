# Changelog

All notable changes to Greenroom are recorded here.

The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/), and the project
uses [Semantic Versioning](https://semver.org/spec/v2.0.0.html). Commit messages follow
[Conventional Commits](https://www.conventionalcommits.org/en/v1.0.0/), so each entry below
can be traced to the commits that made it.

Nothing has been released yet: every app is at version 1.0, the first App Store version (the
build number is the commit count). Changes collect under **Unreleased** until the first release
is tagged `v1.0`.

## [Unreleased]

### Added

- **iCloud sync for scripts.** Turn on **Sync Scripts with iCloud** (iPhone and iPad: Settings;
  Mac: Settings → Storage) and your scripts appear on every device signed in to the same iCloud
  account: added, edited and deleted. When the same script was changed on two devices, the later
  save wins. Audio isn't synced; each device keeps or makes its own. It needs a copy of Greenroom
  signed for iCloud (the App Store and TestFlight builds), so a Mac copy built with
  `scripts/bundle.sh` says it can't use iCloud.

- **Time spent rehearsing each script**, in the library (iPhone/iPad) and the Mac's sidebar:
  a small clock with the hours and minutes you've rehearsed it on that device, counting the time a
  rehearsal is playing, in Listen or Perform. It's kept on the device, not in the script, so a
  script you send doesn't carry your time with it.

- **Privacy policy and support online.** The privacy policy and a support page are published at
  https://ktm-kiddo.github.io/greenroom/ (questions go to that project's GitHub Issues). On iPhone
  and iPad, Settings → Privacy links to them; on the Mac, the Help menu has **Greenroom Support**
  and **Privacy Policy**.

- **Paste the Reply** (iPhone/iPad). Under Copy AI Prompt in Add a Script, a button that opens
  the text box (with its Paste button) for the chatbot's reply. Before, the hint said to paste
  the reply "here" with nowhere on the screen to paste it.

- **Bookmarks.** Mark any line to jump back to it the way you jump to an act or a scene. On the
  Mac, right-click a line (or use its ••• menu) and choose **Add Bookmark…**, or press ⌘D to
  bookmark the line the rehearsal is on; bookmarks are listed above the scenes in the sidebar
  and in the Scenes menu, and ⇧⌥⌘↓ / ⇧⌥⌘↑ go to the next and previous one. On iPhone and
  iPad, touch and hold a line, or use **Bookmark the Current Line** in Scenes; bookmarks sit
  at the top of Scenes, where ▶ rehearses from one and a swipe renames
  or removes it. The Watch lists them in Scenes too. A bookmarked line shows a small bookmark,
  a new one is named after its line until you rename it, and bookmarks are saved in the script,
  so they travel with it when it's sent.

- **Lines said together** belong to the people saying them, not to a new character. In a
  line's editor (Mac), ⌘-click more names to have them say it in unison; a line's right-click
  menu has **Said Together With** for the same. Imported cues such as "MARY, JOHN & SUE:" are
  read as those three people, each a character of their own even if one never speaks alone.
  Groups no longer show in the cast, the import summary or character counts.

- **Send Script with Audio…** (Mac), beside Send Script in the Export menu and a script's
  right-click menu: packs the script with all the audio already made for it into one file,
  showing its progress, then opens the share menu (AirDrop, Messages, Mail). The iPhone or
  other Mac plays every line without making it again. Send Script on its own still sends just
  the script.

- **Skip to my next line** (Mac, iPhone): a button picturing an arrow landing on the line
  above yours (just right of the rehearsal bar's
  capsule on Mac, beside Listen / Perform on iPhone, so play stays in the middle; → or
  Rehearse → Skip to My Next Line on Mac) jumps ahead to your next line, starting two lines before it so you hear your cue. Press
  it again to hop to the one after. It works in Listen and Perform, playing or paused, once
  you've chosen who you play.

- **A Mac App Store build to try.** `LL_APP_STORE=1 ./scripts/bundle.sh` makes
  `build/AppStore/Greenroom.app`: the variant without private API, signed with the App Sandbox
  entitlements (microphone, outgoing network, files you choose) and carrying a privacy manifest.
  It sits beside the everyday copy and keeps its own library in a sandbox container, so nothing
  of yours is moved or changed. The everyday copy now carries the privacy manifest too.
  Given the two certificates and the provisioning profile of a paid Apple Developer account
  (`LL_SIGN_IDENTITY`, `LL_INSTALLER_IDENTITY`, `LL_PROVISIONING_PROFILE`), the same command
  also signs it for the store and writes the installer package to upload.

### Changed

- **No "Tap any line to start from there."** under a script's title (iPhone/iPad).

- **The library's footer** (iPhone/iPad) is just a small line with how much room the scripts
  and their audio take, in place of a paragraph on adding scripts.

- **A tidier library** (iPhone/iPad). Each script shows its title, its author and who you're
  playing, without the count of acts, scenes and characters.

- **The lock screen shows Greenroom's icon** (iPhone/iPad) between lines, the teal script
  page you see on the home screen, instead of purple theatre masks. Who's speaking still
  shows in their colour.

- **The page follows the rehearsal again** once you've scrolled back to the line that's
  playing (Mac, iPhone/iPad). It used to wait a few seconds after any scroll of your own, so the
  next line could play off screen; now, if the playing line is in view, the page follows the
  next one as soon as it would go out of sight.

- **Quicker pacing.** Normal now runs at what Snappy was (short gaps between lines, short
  pauses), Relaxed at what Normal was, and Snappy is quicker still. A choice made with an
  earlier version's gap slider still lands where it did.

- **The "show my lines as" menu** (all devices but the watch) pictures each choice (Full Text,
  First Letters, Blurred, Hidden) with the same little drawing as the button that opens it,
  instead of unrelated symbols, and no longer carries a line of explanation above the choices.

- **Renaming a bookmark** (iPhone/iPad) selects its whole name, so you can type straight over it.

- **Reopening a script** (Mac, iPhone/iPad) scrolls to the line you were on, where Play starts.
  It often opened at the top of the play instead: the page wasn't laid out yet when it tried.
  It now keeps trying for longer as the page settles, and the Mac does the same when you
  switch back to a script.

- **Rehearsing a scene carries on into the next.** ▶ beside a scene or bookmark (in Scenes on
  iPhone, or on the Watch) starts there and keeps going through the play, instead of stopping
  when the scene ends.
- **The lock screen shows a rehearsal like a radio station.** Instead of an empty progress bar
  with no times, the Now Playing controls on iPhone (and the Mac's) show it as live.
- **Quieter play button, and a line button that shows its setting.** Play / pause on the
  rehearsal bar is a pale green circle with a green symbol instead of a glowing gradient (Mac,
  iPhone; the Watch remote's play button is tinted the same way). The button beside it, which
  sets how much of your lines to show, is no longer a brain: it pictures the current setting
  (lines of text, first letters and dots, a smudge, or dots only).

- **Shared scripts are `.greenroom` files.** Send Script and Send Script with Audio both save a
  `.greenroom` file (the app tells a script from a script with audio by what's inside). Files
  sent by earlier versions, `.linelearner` and `.linelearnerpack`, still open on Mac and iPhone.

### Removed

- The "Whole of Act …" row in the iPhone Scenes sheet, with its play button. Play a scene
  instead; acts still head their scenes.
- The per-character Speed slider (Mac Cast panel). Voices are no longer given a speed at all:
  Kokoro, Apple and Siri voices speak at their natural rate. The rehearsal speed menu still
  changes playback afterwards. Speeds saved on characters are ignored.
- The Ghost Light and Curtain Up themes. Anyone using one moves to the nearest theme left:
  Ghost Light to Prompt Book, Curtain Up to Playbill, still in dark if that's how it looked.
- From a line's menu (Mac): Rehearse This Scene, Rehearse This Act and Merge with Previous,
  and the greyed-out “Voice Audio Not Made Yet” (Regenerate Voice Audio only appears once
  there's audio to regenerate).
- **Export** (Mac) is down to **Send Script** (AirDrop, Messages, Mail), **Send Script with
  Audio** and **Create Audio Track** (formerly Export Audio). Gone: “Greenroom File”, which
  saved the same file as Send Script; Fountain Screenplay; and Sides with My Lines Marked. The Export button's icon is also centred now.
- **Re-analyse Script** (Mac). It rebuilt every line from the original text, throwing away
  any fixes made by hand, and was rarely what anyone wanted. The toolbar's analysis menu is now
  a single button, shown only while some blocks need checking, that jumps to the first one.
- **All payments.** Greenroom Supporter, the one-time in-app purchase, is gone, and everything
  it unlocked is free: the Apple Watch app and the Ghost Light, Prompt Book and Curtain Up
  themes. No purchase screens, App Store checks or StoreKit remain in the Mac, iPhone or Watch
  apps.

### Added

- Add lines quickly (Mac): while typing a line, ⌘Return (or the editor's Next Line button)
  saves it and opens a new line just below, already given to whoever probably speaks next
  (the person before last, so a two-hander alternates). Type a whole exchange without the
  mouse; Esc on the empty last one drops it.
- Undo for Delete Block (Mac): ⌘Z (Edit ▸ Undo) puts a deleted line back where it was,
  and ⌘⇧Z deletes it again.
- Two themes: **Typewriter** (onion-skin paper, ribbon-blue ink, typewriter type) and
  **Playbill** (warm paper, coral, rounded type), each in light and dark.
- A live preview at the top of the Theme settings (Mac and iPhone): a scrap of script drawn
  with the app's own rows in the chosen theme and appearance. Settings covers the script, so
  before this a change couldn't be seen until Settings was closed.
- **Light and dark for every theme**, with an **Appearance** choice (System, Light or Dark) at
  the top of the theme settings on Mac and iPhone. Ghost Light gains a bright stage, Prompt
  Book a dark page and Curtain Up a lit house; each theme keeps the look it had until you
  change it.
- **Page markers.** Scripts remember where the original's pages began, shown as a faint rule
  with "p. 12" above each page's first line (Mac and iPhone). PDFs and photos are marked on
  import, using the page numbers printed on them; the AI formatting prompt and Fountain export
  keep them as `=== Page 12 ===` lines.
- **Vocal sounds in Perform mode.** Sounds recognisers don't write down ("Mmh?", "Hm",
  "Uh-huh", "Shh", "Tsk") count as said beside the words around them, and a line of nothing but
  sounds is done once your voice is heard.
- **Line editor with the speaker in it** (Mac). Pick who says a line from the cast, right in the
  editor, or make it a stage direction or a new character. A new line starts with nobody, and
  the editor asks. Done and Cancel buttons, and Copy Text in each line's menu.
- **Siri's expressive voices** (macOS 27, M3 or later with 12 GB) are labelled "Expressive",
  cast first, and become the default for new scripts the first time they're found.
- **Hold ◀◀ / ▶▶** on iPhone to step quickly through lines.
- **iPhone: prepare a whole script ahead.** Every line is made and kept, so rehearsals play
  offline and never wait. The lock screen shows who's speaking, in their colour.

### Changed

- **New script and character icons.** Characters are now their initials in a thin ring of their
  colour instead of a filled disc (Mac, iPhone, Watch), and each script in the Mac library is a
  little rehearsal binder, its spine in your part's colour, instead of a gradient tile.

- Prompt Book's dark mode is now neutral charcoal with a cream accent, instead of brown.
- Each rehearsal setting lives in one place (Mac). **Read stage directions** and **When I get
  a line wrong** are only in Settings → Rehearsal (no longer also in the rehearsal options and the
  Cast panel's narrator row); **Pacing** only in the speed menu; **text size** only in View →
  Bigger/Smaller Text (⌘= / ⌘-).
- Settings (Mac): **Storage** comes after **Theme**.
- Voice kinds are named **Apple Voices, Breeze TTS 2, Kokoro** and **OpenRouter (online)**:
  only the one that needs the internet is marked, instead of “(on this Mac)” on two of the three
  that all run on the Mac.
- The **Natural Voices** suggestion in the Cast panel (Mac) is made once. Closing it, using it
  or moving on from it hides it for good, and its switch in Settings → Voices is gone: Natural
  Voices themselves are still there to download.
- **Smoother scrolling** through long scripts (Mac), and the page no longer jumps back to the
  current line while you scroll, or for 5 seconds after (Mac and iPhone).
- **Hidden** memory mode shows every hidden word at the same size, so word lengths give nothing
  away.
- **Narrow windows** (Mac): the page needs much less width, and the Cast panel floats over it
  rather than pushing the window wider.
- **Breeze clips are stored compressed**, like every other voice's; older clips are compressed
  in the background as they're used.
- Clicking a line's words acts on the line (go there; double-click to edit) instead of
  selecting a word.

### Fixed

- **iPhone/iPad: sheets wear the theme.** Settings, Cast, Scenes, Add a Script, Theme, Voices
  and Privacy were on the system's grey, so opening How Greenroom Works from Settings jumped
  from grey to the theme's cream. They now sit on the theme's page colour with its card-coloured
  rows, as the library does. Screen titles ("Settings", "Greenroom") take the theme's type
  too, instead of the system font beside a serif Done. Deleting a script asks from the script's
  own row, rather than from a box floating over the title and the + button.
- **iPhone/iPad: taps answer straight away.** Choosing who you play in Cast was slow on a long
  play: the list recounted every character's lines through the whole script for each step of
  sorting it, on every tap. Scrolling the script redrew every line on the page and searched the
  play for each one on screen, which kept the rehearsal buttons waiting; the microphone's level
  redrew ✕ and ✓ many times a second; and the library measured its audio folder each time it
  was drawn. Starting or jumping in a rehearsal (on the Mac too) no longer searches the play
  once per step of the plan.
- **iPhone/iPad: scene and bookmark jumps scroll to the line.** Tapping a scene or bookmark moved
  the rehearsal cursor but the page stayed put if you had scrolled by hand a moment before.
- **Perform no longer moves on from a line you haven't said.** If the microphone picked up any
  sound as your turn began (the "your turn" chime, a cough, the room), staying silent ended the
  line after a few seconds and the scene carried on without it. Now only words count as having
  started: say nothing and you get prompts, for as long as you need (Mac, iPhone).

- **Lines no longer stop short on a click.** At any speed but 1×, the end of a line's last
  word was cut off (60 to 115 ms of it) and the line stopped mid-sound, with a click; lines
  with no silence after them, as Breeze's have, were hit most. Sped-up copies now keep the
  whole line, and the copies made before are made again the first time each line plays. On
  top of that, every clip's two ends are eased in and out (4 ms, 20 ms) wherever it's played
  or written: rehearsals on Mac, iPhone and Watch, Create Audio Track, and the clips sent to
  the watch. A voice that stops mid-wave no longer clicks either.

- Switching between Listen and Perform (or changing who you play, Cue Drill or Silence My
  Lines) while a line is being read no longer starts that line again from the beginning. It's
  read to the end, and the rehearsal carries on from the next line in the new mode.
- The welcome screen (Mac) shows Greenroom's icon, the highlighted script page, instead of the
  old theatre masks.
- Holding **⏭ or ⏮** (the keyboard's media keys, or a headphone button) runs through the
  lines until you let go, then plays on from there if it was playing (Mac and iPhone).
- **Find** (Mac) shows its results in full: the list had shrunk to a sliver that cut the first
  line in half.
- When the microphone opened for your line, the rehearsal flipped rapidly between paused and
  playing (and, before that, an AirPods press crashed the app). Both came from an attempt to
  make the AirPods' stem pause while listening, which has been taken out.
- The script window no longer crops its contents on both sides when it's narrower than its
  content.
- Going back to a line you've already said in Perform mode hides it again, instead of showing
  it in full.
- Clicks between lines, or while the microphone is listening, now reach the line.
- The line editor no longer closes on its own when it loses focus (another window, or a
  dictation app such as Speechify or VoiceInk pasting in), keeps the cursor when it's clicked,
  and never throws away words typed into a new line.
- Clicks, crunches and stray breaths some voices (Breeze above all) leave after a line's last
  word are no longer played, including in clips made before this fix.
- The source files the earlier commits left out are in the repository, so it builds from a
  fresh clone again.

## Before this changelog

Development up to 11 November 2026, summarised from the commit history:

- Greenroom for Mac and iPhone: import a script (PDF, scans, Word, Final Draft, Fountain,
  text, photos), Listen and Perform modes, voices from Apple, Siri, Kokoro, Breeze and the cloud,
  audio export and shared script packages.
- Perform mode rebuilt around two on-device recognisers, sound-alike word matching, and
  thinking time before a prompt.
- Themes, the iPhone's own script import, a tutorial and the sample scene, the Apple Watch app,
  privacy manifests and an in-app privacy policy, and test suites for the shared code and the
  iPhone app.

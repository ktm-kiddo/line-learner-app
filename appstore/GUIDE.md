# Putting Greenroom on the App Store

A step-by-step guide, from nothing in App Store Connect to "Ready for Sale". The text to paste is
in [METADATA.md](METADATA.md), the screenshots in [screenshots/](screenshots/), and the privacy
policy and support pages are live at https://ktm-kiddo.github.io/greenroom/ (source in
[site/](site/), served from the public repo `ktm-kiddo/greenroom`).

Allow an afternoon for steps 1–6, then 1–3 days for Apple's review.

---

## 0. Before you start: one decision about espeak-ng

Kokoro's voices go through **sherpa-onnx**, which has **espeak-ng** compiled in (it turns words
into pronunciations). espeak-ng is **GPL-3.0**. Greenroom is MIT-licensed and its repo is private,
so the App Store binary would contain GPL code without its source being offered. Apple's review
doesn't check this and won't reject the app for it, but it is a licence obligation. The usual
options:

1. **Make the code public** (the README already calls Greenroom open source) and offer its source
   under the GPL. Most apps that ship sherpa-onnx do this. It's the simplest fix.
2. **Replace espeak-ng** with a pronunciation step that isn't GPL. That means real engineering work.
3. **Ship anyway** and accept the risk. In practice, the risk is a takedown request.

This isn't legal advice. Decide before step 5.

---

## 1. Apple Developer Program

You need a paid membership ($99 a year) on the Apple Account that owns team `488D26XKYG` (set in
`Mobile/project.yml`). Check at https://developer.apple.com/account → Membership. If you're
enrolling now, approval can take a day or two.

## 1b. Turn on iCloud for the app (for script sync)

Greenroom syncs scripts through iCloud (a switch in Settings), using the container
`iCloud.org.linelearner.LineLearner`.

- **iPhone/iPad:** nothing to do by hand. The entitlements are in `Mobile/LineLearner/LineLearner.entitlements`,
  and Xcode's automatic signing adds the iCloud capability and container to the App ID the first
  time it signs (step 4). If it asks, let it. You can check under Signing & Capabilities → iCloud:
  iCloud Documents should be on, with the container ticked.
- **Mac (later):** at https://developer.apple.com/account/resources/identifiers, open
  `org.linelearner.LineLearner`, tick **iCloud** (Include CloudKit support is not needed), click
  **Edit** beside it and choose the same container. Then make the Mac App Store provisioning
  profile. `scripts/bundle.sh` adds iCloud to the signature only when that profile allows it.

Test sync with TestFlight builds on two devices signed in to the same iCloud account. iCloud
doesn't sync between the Simulator and real devices reliably.

## 2. Create the app in App Store Connect

1. Go to https://appstoreconnect.apple.com → **Apps** → **+** → **New App**.
2. Platforms: **iOS** (add **macOS** later, when you ship the Mac version).
3. Name: `Greenroom: Learn Your Lines`. If it's taken, try `Greenroom – Line Learner`.
4. Primary language: English (U.K.) or English (U.S.).
5. Bundle ID: `org.linelearner.LineLearner`. If it isn't in the list, register it first at
   https://developer.apple.com/account/resources/identifiers → **+** → App IDs → App, with
   Explicit Bundle ID `org.linelearner.LineLearner`. Xcode usually registers it for you when it
   first signs the app (step 4).
6. SKU: `greenroom`. User Access: Full Access.

## 3. Fill in the app's pages

Paste everything from [METADATA.md](METADATA.md):

- **App Information**: subtitle, categories (Education / Entertainment), content rights (Yes),
  age rating (the questionnaire: all None/No → 4+).
- **Pricing and Availability**: Free, all countries.
- **App Privacy**: Privacy Policy URL, then **Get Started** → "No, we do not collect data".
- **iOS App → version 1.0**: promotional text, description, keywords, support URL, marketing URL,
  copyright, and the App Review notes. Uncheck "Sign-in required".

## 4. Archive and upload the build

1. Open `Mobile/LineLearner.xcodeproj` in Xcode.
2. Choose the **LineLearnerApp** scheme and **Any iOS Device (arm64)** as the destination.
3. **Signing & Capabilities**: for both `LineLearnerApp` and `LineLearnerWatchApp`, check that
   your team is selected and "Automatically manage signing" is on.
4. Make the version right: `MARKETING_VERSION` is `0.1.0` in `project.yml`. The App Store version
   in App Store Connect must match it, so either name the store version **0.1.0** or change
   `MARKETING_VERSION` (both targets) to `1.0` and run `xcodegen` in `Mobile/`.
5. **Product → Archive**. When the Organizer opens, select the archive → **Distribute App** →
   **App Store Connect** → **Upload**. Leave the default options on.
6. Wait 10–30 minutes for "processing". Apple emails you if something's wrong. The privacy
   manifest issue that would have been flagged (ITMS-91053) has been fixed.

**Every later upload needs a higher build number.** `CURRENT_PROJECT_VERSION` is `1` in
`project.yml`. Raise it (both targets) before each archive, e.g. 2, 3, 4, then run `xcodegen`.

## 5. Test it with TestFlight first (recommended)

In App Store Connect → **TestFlight**, the build appears once processed. Add yourself under
**Internal Testing**, install **TestFlight** on your iPhone, and try the things a reviewer will:

- first launch → tutorial → open "The Box" → Listen;
- Your Part → Kid → Perform → say the lines (the microphone and speech prompts appear);
- download the voices (about 350 MB);
- Add a Script → Scan Pages (the camera prompt appears), Choose a File, Paste;
- the Apple Watch app (installed from the Watch app on the iPhone) → open a script.

Anything involving the microphone, headphones or the watch should be tried on real devices. The
simulator can't prove it.

## 6. Screenshots

The iPhone and iPad screenshots are already made: `appstore/screenshots/iPhone-18-Pro-Max/` and
`appstore/screenshots/iPad-Pro-13-inch--M5-/`. Drag them, in number order, into the version's
**iPhone 6.9" Display** and **iPad 13" Display** slots. To make them again after the app changes:

```sh
./appstore/screenshots.sh
```

It runs the `AppStoreScreenshots` UI test in hidden simulators (nothing opens on screen), from a
fresh install with the status bar at 9:41.

**Apple Watch screenshots** (required, because the watch app ships with the iPhone app) need the
phone to send a script to the watch first, so take them yourself:

1. In Xcode, run the **LineLearnerApp** scheme on an iPhone simulator paired with an Apple Watch
   Ultra simulator (Xcode → Window → Devices and Simulators shows the pairs).
2. Open "The Box" on the phone, then open Greenroom on the watch.
3. Take 2–3 screenshots of the watch: in Terminal,
   `xcrun simctl io booted screenshot watch-1.png` (with the watch simulator selected as
   "booted"), or File → Save Screen in Simulator.
4. Upload them to the **Apple Watch** slot (size 422 × 514 for Ultra).

## 7. Submit for review

1. On the version page, under **Build**, choose the uploaded build.
2. Check **App Review Information** (your contact details plus the notes from METADATA.md).
3. **Version Release**: "Manually release" lets you choose the day, or pick automatic.
4. **Add for Review** → **Submit to App Review**.

Review usually takes 1–3 days. If Apple asks a question, reply in App Store Connect →
**Messages**. The most likely questions are about background audio and the microphone, and the
review notes already explain both.

## 8. The Mac version (later, optional)

The Mac build is ready for the Mac App Store (sandboxed, no private API, no warnings). In App
Store Connect, open the app → **+** next to iOS → **macOS**, so iPhone and Mac share one listing.
Then:

```sh
LL_APP_STORE=1 \
LL_SIGN_IDENTITY="Apple Distribution: Your Name (488D26XKYG)" \
LL_INSTALLER_IDENTITY="3rd Party Mac Developer Installer: Your Name (488D26XKYG)" \
LL_PROVISIONING_PROFILE=~/Downloads/Greenroom_Mac_App_Store.provisionprofile \
./scripts/bundle.sh
```

Upload `build/AppStore/Greenroom-<version>-<build>.pkg` with the **Transporter** app. The two
certificates and the profile come from https://developer.apple.com/account/resources (the
profile: Profiles → + → Mac App Store Connect → `org.linelearner.LineLearner`). Mac screenshots are
2880 × 1800 or 1440 × 900. The build is Apple-silicon only, so Intel Macs won't be offered it.

---

## Checklist

- [ ] espeak-ng licence decision (step 0)
- [ ] Developer Program active
- [ ] iCloud on for the App ID (step 1b), and sync tried on two devices through TestFlight
- [ ] App record created, bundle ID `org.linelearner.LineLearner`
- [ ] App Information, Pricing, App Privacy filled in
- [ ] Version text pasted and within limits (`./appstore/check-metadata.sh`)
- [ ] Version number matches `MARKETING_VERSION`; build number raised for each upload
- [ ] Archive uploaded and processed
- [ ] Tried through TestFlight on a real iPhone and watch
- [ ] iPhone, iPad and Apple Watch screenshots uploaded
- [ ] Review notes and contact details in
- [ ] Submitted

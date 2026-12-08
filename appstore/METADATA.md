# Greenroom: App Store Connect text

Everything App Store Connect asks for, ready to paste. The limits are App Store Connect's;
`appstore/check-metadata.sh` checks this file against them. Steps to follow are in
[GUIDE.md](GUIDE.md).

## App information (once per app)

| Field | Value |
|---|---|
| Name (30) | `Greenroom: Learn Your Lines` |
| Subtitle (30) | `Your scene partner, any time` |
| Bundle ID | `org.linelearner.LineLearner` (iPhone/iPad and Mac: one app, two platforms) |
| SKU | `greenroom` |
| Primary language | English (U.K.). Use English (U.S.) if most of your actors are American; the text below works for either. |
| Primary category | Education |
| Secondary category | Entertainment |
| Content rights | **Yes**, it contains third-party content, and you have the rights: the Kokoro voices (Apache-2.0) are downloaded from the sherpa-onnx project. Scripts are the user's own. |
| Age rating | 4+ (answers below) |
| Privacy Policy URL | `https://ktm-kiddo.github.io/greenroom/privacy.html` |
| Support URL | `https://ktm-kiddo.github.io/greenroom/` |
| Marketing URL (optional) | `https://ktm-kiddo.github.io/greenroom/` |
| Copyright | `2026 Greenroom contributors` (as in LICENSE; or your own name) |
| Price | Free (Tier 0), all countries and regions |

## Version information (each release)

### Promotional text (170; can be changed without a new build)

```
Add any script and rehearse it out loud: every character gets a voice, and Perform listens while you say your lines. Free, private, and no account.
```

### Description (4000)

```
Greenroom is your scene partner. Add a script, choose your part, and rehearse: the cast reads everyone else's lines, then waits for you to say yours.

LISTEN
Hear the whole scene read aloud, every character in their own natural voice. Keep it playing with the screen locked, and use your headphones to pause or skip.

PERFORM
Choose who you play. Your lines are hidden – show the first letters, blur them, or hide them completely – and each word appears as you say it. Pause to think and Greenroom waits, then prompts you. Say "Line!" for a prompt sooner. Run cue drills, and decide what happens when you stumble: carry on, hear the line, or hear it and try again.

ADD ANY SCRIPT
• Open a PDF, Final Draft, Fountain, RTF or text file
• Scan the pages of a paper script with the camera
• Pick photos of the pages you've already taken
• Paste text from an email or a website
Greenroom finds the scenes, stage directions and each character's lines in screenplays and stage plays. Lines it isn't sure about are marked for you to check. For a messy script, Copy AI Prompt gives you a prompt that any AI chatbot can use to tidy it up.

VOICES FOR THE WHOLE CAST
Download 28 lifelike voices once, free, and every character gets a voice of their own. They run on your iPhone or iPad, so rehearsals work offline.

APPLE WATCH
Rehearse on your wrist, aloud or as cue cards, or use your watch as a remote for the rehearsal on your phone.

MAC
Greenroom for Mac adds recording your own lines and audio tracks to rehearse with anywhere. Scripts move between your devices with AirDrop, Messages or Mail.

PRIVATE BY DESIGN
No account, no ads, no tracking. Your scripts stay on your device, and your speech is turned into text on the device itself. It isn't recorded or sent anywhere.

FREE
No subscriptions and no in-app purchases.
```

### Keywords (100 bytes, commas without spaces)

```
script,actor,acting,theatre,theater,rehearse,rehearsal,memorize,memorise,play,drama,audition,cue
```

### What's New (first version: App Store Connect hides this field; later, a short list)

```
The first version of Greenroom.
```

## App Review Information

| Field | Value |
|---|---|
| Sign-in required | No |
| Contact | your name, phone and email (only Apple sees these) |

### Notes (4000)

```
Greenroom is a free app for actors learning lines. No account, no purchases.

To try it:
1. On first launch, a short tutorial opens with a sample scene, "The Box". Tap "Open The Box" (or Add a Script → Add the Sample Scene later).
2. Listen: tap Play. The scene is read aloud with a voice per character. Until the natural voices are downloaded, Apple's built-in voices read.
3. Perform: tap the "Your Part" button (top right), choose Kid, then switch to Perform and tap Play. The app asks for the microphone and speech recognition. Say Kid's lines; the hidden words appear as you say them, and the scene carries on when you finish. You can also tap "Done with my line".
4. Voices: Your Part → Voices → Download (about 350 MB, once) installs 28 natural voices that run on the device.

Permissions:
- Microphone and speech recognition: only in Perform, to follow the user's lines. Speech is transcribed on the device and not recorded or sent anywhere.
- Camera: only for Add a Script → Scan Pages.

Background audio: Listen keeps reading the scene with the screen locked, controlled from the Lock Screen and headphones. On Apple Watch, background audio keeps a rehearsal (reading aloud and listening for the user's line) going when the wrist is lowered.

Network: the only download is the optional voice model, from the sherpa-onnx project on GitHub. Nothing is uploaded. The app collects no data.

Apple Watch: the watch app gets scripts from the iPhone. Open a script on the iPhone, then open Greenroom on the watch.
```

## Age rating questionnaire

Answer **None** or **No** to everything:

- Violence, sexual content, nudity, profanity, horror, drugs, alcohol, tobacco, gambling,
  medical themes: **None**. (Scripts are added by the user. The app doesn't provide any.)
- Simulated gambling, contests: **No**.
- Unrestricted web access: **No**.
- User-generated content shared with other users, messaging or chat: **No**. Scripts are sent
  person to person with the system's share sheet; there's no feed and no server.
- Advertising: **No**. In-app controls / parental controls: **No**. Age assurance: **No**.
- Made for Kids: **No** (don't put it in the Kids category; that has extra rules).

Result: **4+**.

## App Privacy ("nutrition label")

- Do you or your third-party partners collect data from this app? **No, we do not collect data
  from this app.** → shown as **Data Not Collected**.
- Tracking: **No**.

This is accurate for the iPhone, iPad, Apple Watch and Mac App Store versions: nothing leaves the
device except the request for the voice model download. (OpenRouter's cloud voices are only in
the Mac copy that isn't from the App Store.)

## Export compliance

Already answered in the app's Info.plist (`ITSAppUsesNonExemptEncryption` = NO: the app uses
only Apple's standard HTTPS). App Store Connect won't ask on each upload.

## Screenshots

Made by `appstore/screenshots.sh` in hidden simulators, into `appstore/screenshots/`:

| Device | Size (portrait) | App Store Connect slot |
|---|---|---|
| iPhone 18 Pro Max | 1320 × 2868 | iPhone 6.9" Display (also used for every smaller iPhone) |
| iPad Pro 13-inch (M5) | 2064 × 2752 | iPad 13" Display (also used for smaller iPads) |
| Apple Watch Ultra (49 mm) | 422 × 514 | Apple Watch (take these yourself: see GUIDE.md) |
| Mac | 2880 × 1800 or 1440 × 900 | Mac (only when you add the Mac platform) |

Suggested order and captions (if you frame them with text later):

1. `01-perform`: **Say your lines. It listens.**
2. `02-listen`: **Hear every character in their own voice.**
3. `03-cast`: **Choose your part.**
4. `04-library`: **All your scripts in one place.**
5. `05-add`: **Add a PDF, a file, a scan or a photo.**
6. `06-memory`: **Show your lines as much or as little as you need.**

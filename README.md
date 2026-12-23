# Voicemail Archiver

<img src="docs/images/icon.png" width="96" align="right" alt="Voicemail Archiver icon">

Voicemail Archiver keeps a **permanent, encrypted copy of your voicemails**, so one you delete, or one that disappears, is still there when you need it. It reads them from your Mac's Phone app: the recording, the caller, the date, the length and the transcript. Everything stays on your Mac.

**[Download the latest version](https://github.com/AxialForge/voicemail-archiver/releases/latest/download/VoicemailArchiver.dmg)** · [Website](https://axialforge.github.io/voicemail-archiver/) · [Guide](docs/Guide.md) · [Privacy](docs/Privacy.md) · [Roadmap](docs/Roadmap.md) · [Releases](https://github.com/AxialForge/voicemail-archiver/releases)

![Voicemails](docs/images/voicemails.jpg)

> **This is a beta.** It has been used on one Mac, with one person's real voicemails, so far. Keep a backup, and read [Before you delete anything](docs/Guide.md#before-you-delete-anything) before you rely on it.

## What it does
- **Archives by itself** from the menu bar: every 15 minutes, after sleep and at login. Later checks only add. Nothing in the archive is removed by one.
- **Plays voicemails with their words.** Sentences light up as they are spoken, and a click on one jumps there.
- **Writes missing transcripts** with Apple's speech model on your Mac, clearly marked as its own.
- **Tells you when a voicemail is safe to delete:** archived, recording whole, and in a checked backup. It also says when you can empty the Phone app's Deleted list.
- **Sorts** into Voicemail, Deleted and Spam as the Phone app does, with favorites, by date or by person.
- **Exports** everything as a web page with recordings that play almost anywhere, or saves a copy of one.
- **Backs up**, encrypted, to a drive, a network share or iCloud Drive, and restores with only your recovery key.
- **Locks** behind Touch ID or your Mac password, while checks keep running.

## What it cannot do
- Save a voicemail that was erased for good before this Mac got it and checked it.
- Read voicemails that do not show up in your Mac's Phone app.
- Put voicemails back into the Phone app.

## Requirements
- **A Mac whose Phone app shows your voicemails.** It has been used only on macOS 27 with Apple silicon. The app opens on macOS 14.4 or later, but older versions may not keep voicemail in a place it knows, and Intel Macs have not been tried.
- **Full Disk Access.** macOS protects voicemail, and this is the only way to read it.
- For missing transcripts: macOS 26 or later, with Apple's speech model for your Mac's language already on it.

## Install
1. [Download VoicemailArchiver.dmg](https://github.com/AxialForge/voicemail-archiver/releases/latest/download/VoicemailArchiver.dmg), open it, and drag **Voicemail Archiver** to **Applications**.
2. Open it from Applications and follow the setup. The [guide](docs/Guide.md) explains each step.
3. **Save the recovery key somewhere other than this Mac.** Nobody can recover it for you.

The app is signed with a Developer ID and checked by Apple's notary service, so it opens normally. That is a check for malware, not an App Store review.

## Why isn't it on the Mac App Store?
App Store apps must run in Apple's sandbox, which keeps them away from voicemail. Reading it is the whole point of this app, so it is released here instead, free, with its source code public.

## Privacy
No account, no analytics and no ads. The app makes no network connections of its own, unless you turn on the daily look for new versions. The archive is encrypted on disk. [What it reads and stores](docs/Privacy.md).

## Build it yourself
```bash
swift test          # made-up data only, never your own voicemails
./build-app.sh      # makes build/Voicemail Archiver.app
```
Needs Xcode 26 or later. [How it works inside, and where macOS keeps voicemail](docs/Architecture.md).

To look around with made-up voicemails instead of your own:
```bash
swift run make-voicemail /tmp/demo
TEST=1 ./build-app.sh
"build/test/Voicemail Archiver Test.app/Contents/MacOS/VoicemailArchiver" --home /tmp/demo --archive /tmp/demo-archive --key-file /tmp/demo.key
```

## License
[MIT](LICENSE) © 2026 AxialForge. Includes [SQLCipher](Sources/CSQLCipher/LICENSE.md).

Voicemail Archiver is not made by, or connected to, Apple. FaceTime, iCloud, iPhone and Touch ID are trademarks of Apple Inc.

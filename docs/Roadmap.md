# Roadmap

As of version 0.3.1 (beta), December 22, 2026. The order is by how much a problem would hurt, not by how interesting the work is. Nothing here has a promised date.

## 1. Prove what is already built: before 1.0
No new features until these are done. Each one is built and passes its tests on made-up data, but has had little or no real use.

| What | Done when |
| --- | --- |
| Backup to a real external drive | A backup runs by itself on schedule, is read back whole, and survives the drive being unplugged halfway |
| **Restore from that backup** | An archive restored with only the recovery key opens, and its voicemails play |
| Backup to iCloud Drive | "Still uploading" ends by itself, and a restore works after iCloud has moved files off the Mac |
| Backup to a network share | One backup, one restore, and a clear message when the share is gone |
| Start at login, sleep and wake | Checks go on by themselves for a week |
| The 3-day reminder | It appears when no check has run, and its buttons work |
| Transcripts written by the Mac | Tried on real calls with noise and accents, and on FaceTime videos without words |
| Light mode, VoiceOver, larger text | Every screen checked |

## 2. Survive a macOS update: 0.4
Apple does not document how it stores voicemail, so this is the likeliest thing to break.

- **Tell people about a new version.** The app never goes online, so nobody learns of a fix. An optional look once a day, off by default, as Message Archiver has it. *Decision needed: it ends "no network connections", for those who turn it on.*
- **A "what went wrong" report** for the unknown-layout message: table and column names only, never content, to copy into an issue.
- **Try each new macOS beta** before people update.
- **Try older versions.** Find out whether macOS 26, 15 and 14 keep voicemail in the same place. If they do not, raise the oldest supported version instead of letting the app open and find nothing.
- **Try an Intel Mac**, or say plainly that it is not supported.

## 3. Everyday use: 0.5
- Say on a voicemail that its recording is identical to another one, and offer to show such pairs once.
- Notes on a voicemail, and search in them.
- Choose the language for transcripts, for one voicemail or for all.
- Filter by date, length, and "not heard yet".
- Export only one person, or only favorites.
- Open a voicemail from the menu bar when a new one arrives.

## 4. Later, if people ask
- **Import from an iPhone backup**, for old voicemails that never reached the Mac.
- Other languages for the app itself.
- One shared engine for this app and Message Archiver, so that a fix reaches both.
- A view on the iPhone.

## Not planned
- **The Mac App Store.** Its sandbox keeps apps away from voicemail.
- **Deleting voicemails from the Phone app**, or putting them back. This app never changes Apple's files.
- Accounts, a server, analytics or ads.

## 1.0 means
Everything in part 1 is done, several people have used the app on different Macs, it has survived at least one macOS update, and no known problem can lose a voicemail.

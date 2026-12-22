# Voicemail Archiver (working title)

A Mac app that keeps a permanent encrypted archive of the voicemails in your Mac's Phone app: recording, caller, date, length, transcript, and whether it was spam or deleted. Early version, not released.

- **Reads only.** Apple's files are never changed, and nothing is added next to them.
- **Encrypted.** SQLCipher database, AES-GCM recordings, key in the Keychain, and a recovery key you keep.
- **Nothing archived is ever deleted**, also when Apple or you remove a voicemail from the Phone app.
- **Says when it is safe to delete.** Only if the last check was good, the recording reads back byte for byte, and a backup that has it was read back too. Any doubt means no.
- **Writes missing transcripts** with Apple's speech model on the Mac (macOS 26 or later, for the Mac's own language). Nothing is sent or downloaded. They are marked as the Mac's own, and Apple's transcript is shown instead if one arrives.
- **By date or by person**, with favorites.
- **No network connections.** Works by itself from the menu bar, locks with Touch ID, makes encrypted backups, and exports to a web page with recordings that play anywhere.

Needs macOS 14.4 or later to run, and voicemails that show up in the Mac's Phone app. Tried only on macOS 27.0.1, and earlier versions may keep voicemail elsewhere.

## Building
- `./build-app.sh` builds and signs `build/Voicemail Archiver.app`. `TEST=1 ./build-app.sh` makes a copy with its own bundle ID for made-up data
- `swift run make-voicemail <new folder>` makes made-up voicemails. Options of the app: `--home <folder> --archive <folder> --key-file <file> --fake-unlock`
- `./build-finder.sh` builds Voicemail Finder, the small app that found out where macOS keeps voicemail. It reports folder names, file types, counts and column names, never content
- `swift test` runs the tests, on made-up data only
- `swift run make-demo <new folder>` makes a made-up home folder. Open the app on it with `open "build/Voicemail Finder.app" --args --home <folder>`

## Where the Mac keeps voicemail
Seen on one Mac with macOS 27.0.1. Apple does not document any of it.
- `~/Library/Group Containers/group.com.apple.FaceTime/com.apple.facetimemessagestored/<folder>/FaceTimeMessageStore-local.sqlitedb`, table `ZSTOREDMESSAGE`. The service `facetimemessagestored` fills it from iCloud.
- Each row has caller, recipient, dates (created, changed, deleted), length, transcript, mailbox and read mark. Voicemails are AMR sound. FaceTime video messages are in the same table.
- `ZMAILBOXTYPE`: 0 inbox, 1 junk, 2 trash. The names come from Apple's own framework. `ZDATEDELETED` can be empty for rows in the trash.
- `ZMESSAGETYPE`: 0 seems to be video messages and 1 voicemail, judging by the counts.
- `ZMESSAGEFILE` holds a short reference of about 64 bytes, not the sound. The files are in `.FaceTimeMessageStore-local_SUPPORT/_FBF`, without extensions. Most also have a copy in `Assets`, as `.amr`, with a `.transcript`. A reference is `03 23 23 23`, the file's size (8 bytes, little-endian), an ID (16 bytes) and the file's name (36 letters).
- `ZTRANSCRIPTDATA` is thought to be Apple's Protocol Buffer: 1 = utterances (2 text, 4 number, 5 start, 6 length), 2 = formatted text. An unknown format is archived as it is.
- Known fault in Voicemail Finder 0.1.1: it counts those references as recordings "inside the database".

iPhone backups: `Library/Voicemail/voicemail.db`, and copies per account in `A-<UUID>` folders. That `flags` 8 means deleted and 128 spam is one developer's finding ([ios-backup-core, pull request 34](https://github.com/charleswest775/ios-backup-core/pull/34)). No code was taken from it.

License: MIT

# How it works

```
Phone app's store ---> Importer ---> Archive (archive.db + media/) ---> app
(read-only)                              |
                                         +--> BackupRunner --> drive, share, iCloud Drive
```

| Part | What it is |
| --- | --- |
| `Sources/VoicemailCore` | The engine: import, encryption, queries, transcripts, safety check, export, backup, restore |
| `Sources/VoicemailArchiverApp` | The SwiftUI app |
| `Sources/MadeUpVoicemail`, `make-voicemail` | Make made-up voicemails |
| `Sources/FinderCore`, `VoicemailFinder` | A small separate app that finds out where a Mac keeps voicemail. It reports folder names, file types, counts and column names, never content. Build it with `./build-finder.sh` |
| `Sources/CSQLCipher` | SQLCipher, as one C file |

The engine started as a copy of [Message Archiver](https://github.com/AxialForge/message-archiver)'s.

## Promises, each with a test
1. **Apple's files are never changed**, and nothing is created next to them. Another program can be writing at the same time.
2. **A crash loses nothing.** Voicemails land in one transaction. A recording is on disk before its row is written.
3. **Nothing archived is deleted.** Database triggers refuse it.
4. **A changed transcript keeps the old one.**
5. **An unknown database layout stops the check** before the archive is touched, and missing permission is never mistaken for an empty Mac.
6. **Every original field is kept** in `raw`, so a parsing mistake can be repaired later.
7. **"Safe to delete" means no doubt is left.** See `Safety.swift`.
8. **Words the Mac wrote itself are kept apart** from Apple's, and Apple's win.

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

## Rules for contributors
- **Never commit a real voicemail, archive, key or screenshot of real voicemails.** Use `make-voicemail`.
- Never edit a released schema step in `Archive.swift`. Add a new one and raise `schemaVersion`.
- Never import Apple's `SQLite3` next to `CSQLCipher`. The names collide.
- Never call `assetInstallationRequest` of the Speech framework: it downloads.

## Trying the app without your own voicemails
`TEST=1 ./build-app.sh` makes a copy with its own bundle ID. `--home <folder>` reads a made-up home folder, `--archive` and `--key-file` keep the archive and its key apart from yours, and `--background` starts without a window. `--fake-unlock` skips Touch ID, but only together with `--key-file`: whoever has that file can open the archive anyway.

## Releasing
`./release.sh` builds for Apple silicon and Intel, signs, has Apple notarize the disk image, and writes checksums. It publishes nothing.

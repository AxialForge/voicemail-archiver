# Voicemail Archiver (working title)

Planned: a Mac app that keeps a permanent encrypted archive of your voicemails. It does not exist yet.

What is here now is **Voicemail Finder**, a small app that finds out where a Mac keeps voicemail. It opens everything read-only and reports folder names, file types, sizes, counts, and table and column names. It never reports callers, numbers, transcripts or sound, and it makes no network connections.

- `./build-app.sh` builds and signs `build/Voicemail Finder.app`
- `swift test` runs the tests, on made-up data only
- `swift run make-demo <new folder>` makes a made-up home folder. Open the app on it with `open "build/Voicemail Finder.app" --args --home <folder>`

## Where the Mac keeps voicemail
Seen on one Mac with macOS 27.0.1. Apple does not document any of it.
- `~/Library/Group Containers/group.com.apple.FaceTime/com.apple.facetimemessagestored/<folder>/FaceTimeMessageStore-local.sqlitedb`, table `ZSTOREDMESSAGE`. The service `facetimemessagestored` fills it from iCloud.
- Each row has caller, recipient, dates (created, changed, deleted), length, transcript, mailbox and read mark. Voicemails are AMR sound. FaceTime video messages are in the same table.
- `ZMAILBOXTYPE`: 0 inbox, 1 junk, 2 trash. The names come from Apple's own framework. `ZDATEDELETED` can be empty for rows in the trash.
- `ZMESSAGETYPE`: 0 seems to be video messages and 1 voicemail, judging by the counts.
- `ZMESSAGEFILE` holds a short reference of about 64 bytes, not the sound. The files are in `.FaceTimeMessageStore-local_SUPPORT/_FBF`, without extensions. Most also have a copy in `Assets`, as `.amr`, with a `.transcript`. How a reference leads to its file is not worked out yet.
- Known fault in Voicemail Finder 0.1.1: it counts those references as recordings "inside the database".

iPhone backups: `Library/Voicemail/voicemail.db`, and copies per account in `A-<UUID>` folders. That `flags` 8 means deleted and 128 spam is one developer's finding ([ios-backup-core, pull request 34](https://github.com/charleswest775/ios-backup-core/pull/34)). No code was taken from it.

License: MIT

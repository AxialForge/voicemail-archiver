# Voicemail Archiver (working title)

Planned: a Mac app that keeps a permanent encrypted archive of your voicemails. It does not exist yet.

What is here now is **Voicemail Finder**, a small app that finds out where a Mac keeps voicemail. It opens everything read-only and reports folder names, file types, sizes, counts, and table and column names. It never reports callers, numbers, transcripts or sound, and it makes no network connections.

- `./build-app.sh` builds and signs `build/Voicemail Finder.app`
- `swift test` runs the tests, on made-up data only
- `swift run make-demo <new folder>` makes a made-up home folder. Open the app on it with `open "build/Voicemail Finder.app" --args --home <folder>`

## Where voicemail may be
Read from macOS 27.0.1 itself, not from anyone's data, and not yet confirmed on a real Mac's voicemails:
- A service called `facetimemessagestored` keeps the messages of the Phone and FaceTime apps. Its sandbox lets it write to `~/Library/Application Support/com.apple.FaceTime`. It also has access to the group folders `group.com.apple.FaceTime` and `group.com.apple.telephonyutilities.callservicesd`.
- Its database files are named `FaceTimeMessageStore…sqlitedb`. The data model ships with macOS (`MessageModel.momd`), and has a recording, thumbnail, caller, recipient, dates (created, changed, deleted), length, transcript, mailbox type and read mark.
- The meaning of the mailbox type numbers is unknown.

iPhone backups: `Library/Voicemail/voicemail.db`, and copies per account in `A-<UUID>` folders. That `flags` 8 means deleted and 128 spam is one developer's finding ([ios-backup-core, pull request 34](https://github.com/charleswest775/ios-backup-core/pull/34)). No code was taken from it.

License: MIT

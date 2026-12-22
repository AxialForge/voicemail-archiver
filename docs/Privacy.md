# Privacy

**Nothing leaves your Mac unless you make a backup or an export yourself.** There is no account, no analytics and no server. Two items in the Help menu open a page in your browser.

**Network:** the app makes no connections of its own, with one exception that is off until you turn it on. **Look for new versions** asks GitHub once a day for the latest version number. GitHub sees your internet address and that the request comes from this app, as with any website. Nothing about you, your Mac or your archive is sent, and nothing is downloaded or installed.

## What it reads
- **Voicemails** in the Mac's Phone app, with their recordings and transcripts, and FaceTime video messages, which macOS keeps in the same place. Read-only.
- **Contacts**, if you allow it, to show names instead of numbers. Names are not stored in the archive. They are in an export if you make one.

Full Disk Access would let the app read more than this. It does not, and the source code is here to check.

## What it stores
- **The archive**, in the folder you chose: an encrypted database (SQLCipher) and encrypted recordings (AES-256-GCM). File names reveal nothing.
- **The key**, in your login Keychain. The recovery key is the same key in readable form. Anyone who has it and a copy of your archive can open it.
- **Settings**, such as how often to check and where backups go. They hold no voicemails or contacts.
- **Backups**, where you put them, encrypted with the same key.

## What it does not protect against
- Someone who can use your unlocked Mac account. The lock covers the window, not your account.
- An **export or saved copy** is not encrypted. Anyone who can open it can read and hear it.
- The number of files, their sizes and dates can be seen without the key. A backup also shows how many voicemails it holds.
- The Phone app itself. This app does not change how Apple stores your voicemails. Turn on FileVault to protect them.

Transcripts written on this Mac are made with Apple's speech model, on the device. Recordings are decoded in memory for playing and transcribing. Exporting or saving a copy writes a readable file, and saving one uses a private temporary folder for a moment. In rare cases Apple's database cannot be read in place. Then the app reads a private temporary copy and deletes it right after.

## Removing it
Turn off **Start at login** in Settings, quit the app, and move it to the Trash. The archive folder stays until you delete it. The key stays in your Keychain, as "Voicemail Archiver key".

## Other people
Your archive holds the voices and words of people who called you. Think of them before you share an export, and follow the law where you live.

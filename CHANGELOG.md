# Changelog

## 0.4.3, beta
Fixes for backups and restores.

- A restore stops if the backup drive disappears halfway. Before, it finished as if all was well, with the remaining recordings missing
- A damaged recording in the archive no longer replaces the good copy in a backup
- A damaged newest restore point no longer looks like a wrong recovery key, so older restore points can be used
- A folder left behind by an interrupted restore no longer blocks the next one

## 0.4.2, beta
- The archive's main file is complete after every check. Before, the newest data could stay in the file next to it, which mattered only to someone who copied `archive.db` alone by hand
- When a check fails, Home offers what is most likely to help, and a report without private details
- Voicemails with exactly the same recording are marked, and lead to each other
- Long names and numbers stay on one line

## 0.4.1, beta
- Build details that the app does not need are no longer in the download. Nothing else changed

## 0.4.0, beta
- An optional daily look for new versions, off by default. Nothing is downloaded or installed by itself

## 0.3.1, beta
First public release.

- Archives voicemails from the Mac's Phone app, encrypted, from the menu bar: recording, caller, date, length, transcript, and whether it was spam or deleted
- Plays them with sentences that light up, and FaceTime video messages too
- Writes missing transcripts on the Mac
- Says when a voicemail, or the whole Deleted list, is safe to delete
- Favorites, and lists by date or by person
- Export to a web page, and copies as M4A
- Encrypted backups to a drive, network share or iCloud Drive, each read back after it is made, and restore with the recovery key
- Touch ID lock

Versions 0.1 to 0.3.0 were never published.

# Guide

![Home](images/home.jpg)

*The pictures show made-up people and voicemails.*

## Setting up
1. **Check that your voicemails show up and play in the Mac's Phone app.** If they do not, turn on Phone & FaceTime on your iPhone under Settings > your name > iCloud > See All, and give it time to sync.
2. **Allow Full Disk Access.** Click **Open System Settings** on the setup screen and turn on Voicemail Archiver. If it is not in the list, click **+** and pick it from Applications. Then quit and reopen the app.
3. **Choose a folder** on this Mac or an attached drive. Network and cloud folders are for backups only: a live database can break there.
4. **Save the recovery key** in a password manager or on paper. It is the only way to open your archive or a backup if this Mac or its Keychain is lost. The app can show it again under Settings > Security, as long as this Mac works.

## Before you delete anything
Every voicemail in the app says whether it is safe to delete for good. The answer is green only when all of this is true:

1. **Archived:** the last check worked and is less than a day old.
2. **Recording is whole:** it was read back from the archive, and every byte is right.
3. **In a checked backup:** a backup on another disk has it, and was read back in the last 30 days. The app does this after every backup. A backup to iCloud Drive counts once it has been uploaded.

**Home** and **Deleted** give one answer for the Phone app's whole Deleted list. It counts what was there at the last check, so click **Check Now** right before you empty the list.

Also play a few yourself. Erasing a voicemail usually erases it on your iPhone too, and it cannot be put back into the Phone app.

## Checks
The app checks every 15 minutes, after sleep and at login. You can change this in Settings, or pause it from the menu bar. Closing the window does not stop it. **Quit** does.

- If no check has run for 3 days, you get a reminder.
- A recording that is "not on this Mac" exists only in iCloud. Play it once in the Phone app. Every check tries again.
- FaceTime video messages are kept in the same place as voicemails, so they are archived too.

## Transcripts
Apple's transcript is shown if there is one. If there is none, this Mac writes one with Apple's speech model. Nothing is sent or downloaded. It says "Written by this Mac" below the text, because it can contain mistakes: listen before you rely on a name or a number. It only knows the language your Mac is set to. **Write Again** repeats it, and Settings turns it off.

## Finding things
Search looks at names, numbers and words in the open list. Switch between **By Date** and **By Person** above it. All numbers and addresses on one contact card count as one person. Click the star to add a voicemail to **Favorites**.

## Getting everything out
**File > Export Everything** makes a folder with a web page, the recordings as M4A, and Apple's original files. You do not need this app to use it. It is not encrypted. **Save a Copy** does the same for one recording.

## New versions
The app does not look for new versions unless you turn that on in Settings. Then it asks GitHub once a day and tells you on Home. It never downloads or installs anything by itself. **Help > Look for a New Version** opens the download page in your browser.

It is worth turning on: a macOS update can change how voicemail is stored, and then only a new version helps.

## Backups
Add a drive, network share or iCloud Drive under **Backup**. Backups run by themselves when the Mac is on power and the place can be reached.

- Everything in a backup is encrypted. Your recovery key opens it.
- It keeps 7 daily, 4 weekly and 12 monthly restore points.
- Every backup is read back right away to prove it can be restored. **Verify** does it again.
- A backup on the same disk as the archive does not help if that disk fails.

## Restoring, or moving to a new Mac
Click **Restore…** under Backup, or **Restore from a backup instead…** on the setup screen of a new Mac. Pick the backup, a restore point and a folder. On a new Mac, type the recovery key. The app restores into a new folder and never changes an existing archive.

Only one Mac should write to an archive.

## If something goes wrong
| What you see | What to do |
| --- | --- |
| "Cannot read … Turn on Full Disk Access" | Turn it on in System Settings > Privacy & Security, then quit and reopen the app. If it is already on, turn it off and on again. |
| "No voicemail was found on this Mac" | See step 1 of Setting up. |
| "a layout this version does not know" | A macOS update changed how voicemail is stored. Your archive was not touched. Look for a new version with the button on Home. If there is none, **Make a Report** and [paste it into an issue](https://github.com/AxialForge/voicemail-archiver/issues). |
| "This archive's key was not found" | Enter your recovery key. |
| Numbers instead of names | Allow Contacts in System Settings > Privacy & Security. |

**When you report a problem, never attach your archive, a recovery key, or screenshots of real voicemails.**

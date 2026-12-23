# Flono for macOS

A native menu bar scratchpad for capturing a thought without leaving the current app. See the [system design](SYSTEM_DESIGN.md) and [open issues](https://github.com/zaid-brk/flono/issues).

## Run locally

Use a Mac with macOS 14 or later and Xcode 26 or later with the macOS 26 SDK or newer.

```sh
swift test
./build-app.sh
open ".build/Flono.app"
```

`./build-app.sh --share` makes `.build/share/Flono.zip` for other people: the app without a personal signature, and a page that shows how to open it. It needs an Apple chip.

On the first launch without notes, a small panel shows the shortcuts and opens the settings for Accessibility and Screen Recording. While Double Control lacks Accessibility, the menu bar has an entry that opens the panel again.

Double Control is experimental and needs Accessibility permission to work in other apps. The Shortcut submenu also offers Option + Command + N, Control + Shift + N and Menu only. Choose Open at Login in the menu bar to start Flono when you log in.

Press Command-/ in a note for a cheat sheet of every shortcut. Command-F searches it.

## Notes

- Double Control shows or hides your floating notes. Command-N opens another. The menu under the note icon in the menu bar has Show Notes and New Note too.
- Command-S saves and closes a floating note. In the library it saves the note and leaves it open. Closing an unfinished draft in a floating window offers Save, Discard and Cancel. The library saves it without asking.
- Double-click the top of a note, or press Command-M, to collapse it to a strip.
- Background Tint in the menu bar sets the default color, and right-clicking a note gives it its own. Background Opacity sets how much shows through. Notes follow the system light or dark appearance.
- Right-click a note to pin, tag or archive it, which also saves a draft. Archived in the menu bar lists archived notes, and Unarchive Note is in the same right-click menu.
- The menu bar shows five notes, pinned ones first and then the most recent.

## Writing, images and drawing

- Start a line with `# ` for a heading, `- ` for a bulleted list or `[] ` for a checklist, and press Command-B for bold. Command-Z right after brings back what you typed. The same choices are in the right-click menu on the text.
- Click a box, or press Command-Return, to check an item.
- Paste an image with Command-V, or drag one in. Drag it anywhere on the note, and drag its lower right corner to resize it. Click it, then press Command-C to copy it or Delete to remove it.
- Press Shift-Command-D, or choose Draw in the right-click menu, to draw. The bar at the bottom has the pen color, three widths and an eraser. Escape or Done stops.

## Finding notes

Press Command-K, or use the list button that appears when you point at a note. Type words to search titles, text and words in images. Each result shows the matching line, and opening it goes there. Flono reads images on the Mac a moment after you paste them. If nothing matches, the search tries likely typos. Archived notes appear only when you type a search.

Type `#school` to see only notes with that tag, or click a colored dot to see only that bookmark color. Command-F finds within a note.

Type a few words such as `cabin wifi` and the list shows the line with the answer marked. Command-C copies the answer and Return opens the note there.

## Pull

Press Option-Command-K in any app and ask for a fact, such as `flight confirmation`. Return copies the answer, Command-Return opens its note or a highlighted screenshot preview, and Escape goes back to where you were. The Pull Shortcut submenu also offers Option + Space, Control + Shift + P and Menu only.

Pull answers when the subject is in the note's title or on the same line as the value: `Flight confirmation: KX72QP`, or `Confirmation: KX72QP` in a note titled `Flight` or `Flight AA 1932`. If an untitled note has `Flight AA 1932` on one line and `Confirmation: KX72QP` on the next, Pull shows the line without an answer.

The exact value shows above the note and line it comes from. Check that line. Pull gives no answer when a later line such as `New one: QQ81PL` replaces the value, but it can miss a change that is worded differently or is in another note. A line marked Closest is not an answer, and a line can also show without an answer and without that mark. Neither is ever copied. Pull uses word rules on the Mac and no AI model.

## Reminders

Press Shift-Command-R, or right-click and choose Remind Me. On an unchecked checklist item the reminder is for that item. The next one shows at the top of the note, and items with one have a small bell. The notification says only that there is a reminder, and clicking it opens the note at the item. Checking an item ends its reminder.

A reminder can repeat daily, weekly, monthly or on a schedule of your own. Checking its item ends only that round, and the box opens again at the next one. On a note with a checklist, Uncheck all items gives every round a fresh list, and Done for Now ends a round early. Click the bell at the top and choose Clear to end the one it shows. Reminders in the menu bar lists overdue and upcoming ones, also when notifications are off.

## Deleted notes, versions and backups

- Right-click a note and choose Delete Note. Undo appears for a few seconds, and Recently Deleted in the menu bar keeps deleted notes for 30 days.
- Right-click a note and choose Earlier Versions to go back to what it said before. Versions are kept for 30 days. The current text becomes a version too, so you can switch back.
- Flono backs up all notes once a day in `~/Library/Application Support/FloatingNotes/Backups` and normally removes copies older than 30 days. A note you deleted for good can stay in the backups until they go. The backups are on the same disk, so they do not replace a backup of the Mac.
- Choose Restore Backup in the menu bar to go back to one. If a restore cannot check the current notes file, it first keeps a copy named Set Aside in the Backups folder. Flono never removes that copy, and Restore Backup does not list it.
- If Flono cannot open its notes file at all, move `~/Library/Application Support/FloatingNotes/notes.sqlite` somewhere else, open Flono and choose Restore Backup.
- If only some notes cannot be read, Flono says so once at launch, and its menu shows a line such as 1 Note Could Not Be Read. It leaves those notes in the file as they are and includes them in new backups. While any exist, it keeps every backup and every unused image. If the bookmarks cannot be read, the menu says so. Flono then leaves the list as it is, does not let you change it and keeps every backup. To get the bookmarks back, choose Restore Backup and pick a day when they still worked. That brings the notes from that day back too.

Notes are not encrypted, and locking is still planned. Keep passwords and other sensitive content elsewhere.

## Library and bookmarks

Choose Open Library in the menu bar. Double Control still hides and restores the floating notes while the library stays open. Opening the library leaves those notes in place until you select one from the list. Use the three buttons at the top to show or hide the bookmark tree, notes list and editor. Command-F searches the selected bookmark, or all notes when none is selected, including words in images. If nothing matches, it tries likely typos. Archived notes show up only in a search. Command-N creates a note in the selected bookmark. Command-W saves the open note and closes the library. If saving fails, the library stays open. Pop Out Note moves the same editor into a floating window. Reopening it in the library moves it back, including unsaved edits. Meeting recordings already in your library are kept, but this version cannot play them.

Click the ribbon to file the note under one bookmark or choose Unassigned. Use the plus button to create a bookmark. Right-click a bookmark to rename, recolor, move it or create a child. Old non-lime ribbons become named groups. Old lime notes and new unfiled notes stay unassigned. The old color filter still matches ribbon colors, including colors shared by several bookmarks.

After a two-second typing pause, similar saved examples may produce a bookmark suggestion. Click to accept, wait for it to fade, or dismiss it to suppress further suggestions for this note.

## Quick Capture

In another app, press Control + Shift + C or choose Quick Capture from Flono's menu. Capture Shortcut also offers Control + Shift + 4, Option + Command + 4 and Menu only. Press Command-/ in a note to see your active shortcuts.

- Select text first, then press T or click Text. Flono saves the selection as a new note. If the app doesn't share its selection, use Area or choose New Flono Note from Services to open a draft. You can give that Service a shortcut in System Settings under Keyboard, Keyboard Shortcuts, Services.
- Drag a rectangle on one display. Press A or click Area first if the chooser is in the way. Release to save, or press Escape to cancel.
- Take another screenshot within two minutes to add it below the last one in the same note. Each screenshot restarts the timer. Click Change on the confirmation to move only the latest screenshot to another saved note or New Note. Your choice becomes the next destination. Text captures stay separate.
- In Command-K, right-click a result and choose Delete Note. Use Undo or Recently Deleted to restore it.
- Click Open on the brief confirmation to edit the note. Otherwise, keep working. Click the source under the title or in Pull to reopen it. Option + Command + Return does the same when a link is available.

Text needs Accessibility. Area needs Screen & System Audio Recording permission, even though Flono takes just one still image and no audio. macOS may require reopening Flono after approving access. A screenshot can include anything visible in the rectangle. Keep sensitive content out of it. With Accessibility already enabled, Flono also checks the focused page or document for a link. Some apps only provide a window name. A local document must still be at its saved path.

## Pull settings

- Turn on Direct Paste in Pull from the menu bar to insert the selected answer with Return. It needs Accessibility. It does not paste into common terminals, or into VS Code, Cursor, Zed and JetBrains editors. Other code editors are not blocked. If the original field is unavailable, use Command-C. Chrome, Brave, Edge and Arc use a temporary clipboard value, and Flono restores the previous contents unless you copied something else. In these browsers it works only in fields on a web page. Brave, Edge and Arc are handled like Chrome but have not been tested. Escape cancels.
- Choose a screenshots folder in Pull or skip setup. The Screenshots menu shows progress and lets you pause, rescan or disconnect. Flono checks PNG, JPEG and HEIC images directly in the chosen folder every ten seconds. If the folder is unavailable, such as on a disconnected drive, its screenshots are left out of the results until it is back. An image it cannot read is tried again when the file changes, after Flono restarts or when you connect the folder again. Rescan does not retry it. It stores filenames, dates, recognized text and text positions locally in ScreenshotIndex.json, outside note backups. Disconnect removes this index and related phrases, leaving the images alone.
- Select a result and choose Remember this answer. Enter the phrase you want to use. Choose Edit remembered phrase to rename it or forget it. To replace it, remember another result under that phrase and confirm. Add an answer creates an editable note. PullAnswers.json stores phrases and source references alongside the library. These files are local and unencrypted.

## Test builds

For a separate signed capture build, run `./build-app.sh --capture-qa` and `open ".build/Flono Capture QA.app"`. Its own bundle ID and FlonoQA flag keep its preferences and temporary database separate even when macOS starts it through Services. If the installed app owns the usual shortcuts, choose different ones in the QA menu. Run `".build/Flono Capture QA.app/Contents/MacOS/Flono" --smoke-test` for the bundled launch, chooser, cancellation and focus checks.

To test separately with the standard bundle, quit the running copy and run `open ".build/Flono.app" --args --qa`. This opens a panel with its own preferences and a temporary database in the user temporary directory, both named after the bundle identifier plus `.qa`. Do not use this mode for personal notes. macOS starts an app without `--qa` for the Service and at login, so a copy used for testing those also needs a `FlonoQA` key in its Info.plist.

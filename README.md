<p align="center">
  <img src="Assets/Flono.png" width="140" alt="Flono icon">
</p>

<h1 align="center">Flono</h1>

<p align="center">A private notes app for the Mac that lives in the menu bar and floats over whatever you are doing.</p>

![Two floating notes and a third one collapsed to a strip](Assets/screenshots/notes.png)

## Download and open Flono

You need macOS 14 or later and a Mac with an Apple chip (M1 or later). To check, open the Apple menu and choose About This Mac.

**[Download Flono.zip](https://github.com/zaid-brk/flono/releases/latest/download/Flono.zip)**

This is an early test version. The zip holds the app and a page named `How to open Flono.html` with these same steps.

1. Double-click `Flono.zip` to unzip it. If you already see a Flono folder, skip this step.
2. Open the Flono folder it makes and drag the Flono app to your Applications folder.
3. Open Flono. macOS says it could not check the app. Choose **Done** (OK or Cancel on macOS 14), not Move to Trash.
4. Open System Settings, choose **Privacy & Security** and scroll down to Security.
5. Next to the message about Flono, choose **Open Anyway**. The button stays for about an hour after you try to open the app. If it is gone, open Flono again.
6. If macOS asks again, choose Open Anyway (Open on macOS 14). Then confirm with your password or Touch ID if asked.

macOS shows this warning because Flono is not registered with Apple. You only do this once for each copy you download.

If you have no notes yet, a small panel shows the shortcuts and has buttons that open the settings for Accessibility and Screen Recording. It appears once. After that, look for the note icon in the menu bar. Flono has no Dock icon.

### Permissions

All of them are optional. Notes, the library, search, Pull and drawing work without any.

| Permission | What it is for |
| --- | --- |
| Accessibility | Pressing Control twice in any app, capturing selected text, pasting an answer straight into another app, and linking a captured area to its page or document. |
| Screen & System Audio Recording | Capturing an area of the screen. Flono asks the first time you drag one. It takes one still image and never records audio. |
| Notifications | Alerts for reminders. Flono asks when you set the first one. Without it, reminders still show in the menu. |

macOS may ask you to reopen Flono after you allow screen recording.

If Double Control stops after an update, select Flono under Privacy & Security > Accessibility, remove it with the minus button and open Flono again.

If you skip Accessibility, open Shortcut in Flono's menu and pick Option-Command-N or Control-Shift-N to show your notes. Menu only turns the shortcut off. While Double Control lacks Accessibility, the menu also has an entry that opens the first panel again.

## What it does

### Floating notes

Press Control twice to show your notes over any app, and twice again to hide them. Each note can have headings, lists, checklists and its own color, and it can collapse to a strip.

![A floating note with a menu and a checklist](Assets/screenshots/floating-note.png)

### Library

Choose Open Library in the menu bar to see every note in one window. File notes under bookmarks, search them all, and pop a note out to float again.

![The library with bookmarks, the list of notes and an open note](Assets/screenshots/library.png)

### Pull

Press Option-Command-K in any app and ask for a fact, such as `cabin door code`. Flono shows the exact value from your notes and the line it came from. Return copies it.

![Pull showing 4417 as the answer to cabin door code](Assets/screenshots/pull.png)

### Quick Capture

Press Control-Shift-C in any app, then drag over part of the screen, or press T to save the selected text. Flono saves it as a note with the time and where it came from.

![A captured area saved as a note, and the confirmation below it](Assets/screenshots/quick-capture.png)

### Reminders

Press Shift-Command-R to set a reminder for a note or for one checklist item. It can repeat.

![A checklist item with a reminder, and the panel for picking its time](Assets/screenshots/reminders.png)

### Drawing and images

Paste an image or drag one in and place it anywhere on the note. Press Shift-Command-D to draw on the note and over its images.

![A note with an image, a route drawn over it and the drawing bar](Assets/screenshots/drawing.png)

## Shortcuts

| Press | To |
| --- | --- |
| Control twice | Show or hide your notes |
| Option-Command-K | Ask your notes with Pull |
| Control-Shift-C | Quick Capture |
| Command-N | Open a new note |
| Command-S | Save and close the note |
| Command-K | See all notes |
| Command-F | Find in the note |
| Command-M | Collapse or expand the note |
| Shift-Command-D | Draw |
| Shift-Command-R | Set a reminder |
| Command-/ | See every shortcut |

The first three work in any app. The others work in a floating note. In the library, Command-F searches your notes, and Command-K and Command-M are not used. Command-F also searches the full list that Command-/ opens.

You can change the first three in Flono's menu:

- **Shortcut:** Double Control (still experimental), Option-Command-N, Control-Shift-N or Menu only.
- **Pull Shortcut:** Option-Command-K, Option-Space, Control-Shift-P or Menu only.
- **Capture Shortcut:** Control-Shift-C, Control-Shift-4, Option-Command-4 or Menu only.

## Privacy and where notes are kept

Everything stays on your Mac. Flono has no account, uses no network and does not watch the clipboard. It finds answers with word rules and no AI model, and it reads the words in images on the Mac.

Your notes are in `~/Library/Application Support/FloatingNotes`. To get there, choose Go > Go to Folder in the Finder and paste that path.

**Notes are not encrypted.** Locked notes are planned but not built. Keep passwords and other sensitive content somewhere else.

## More about using Flono

<details>
<summary><b>Working with notes</b></summary>

- The menu under the note icon has Show Notes and New Note. It also lists five notes, pinned ones first and then the most recent.
- Command-S saves and closes a floating note. In the library it saves the note and leaves it open.
- Closing an unfinished draft in a floating window offers Save, Discard and Cancel. The library saves it without asking.
- Double-click the top of a note, or press Command-M, to collapse it to a strip.
- Background Tint in the menu bar sets the default color. Right-click a note to give it its own. Background Opacity sets how much shows through. Notes follow the system light or dark appearance.
- Right-click a note to pin, tag or archive it, which also saves a draft. Archived in the menu bar lists archived notes, and Unarchive Note is in the same right-click menu.
- Choose Open at Login in the menu bar to start Flono when you log in.

</details>

<details>
<summary><b>Writing, images and drawing</b></summary>

- Start a line with `# ` for a heading, `- ` for a bulleted list or `[] ` for a checklist. Press Command-B for bold. Command-Z right after brings back what you typed. The same choices are in the right-click menu on the text.
- In a list, press Tab to move an item under the one above it and Shift-Tab to move it back out. Items under it move along, and with several lines selected they all move. Return on an empty nested item, or Backspace at its start, also moves it out one level.
- Click a box, or press Command-Return, to check an item.
- Paste an image with Command-V, or drag one in. Drag it anywhere on the note, and drag its lower right corner to resize it. Click it, then press Command-C to copy it or Delete to remove it.
- Press Shift-Command-D, or choose Draw in the right-click menu, to draw. The bar at the bottom has the pen color, three widths and an eraser. Escape or Done stops.

</details>

<details>
<summary><b>Finding notes</b></summary>

- Press Command-K, or use the list button that appears when you point at a note. Type words to search titles, text and words in images. Each result shows the matching line, and opening it goes there. The name of a note's bookmark is beside its date.
- Flono reads images a moment after you paste them.
- If nothing matches, the search tries likely typos.
- Archived notes appear only when you type a search.
- Type `#school` to see only notes with that tag, or click a bookmark at the top to see only its notes, including those in bookmarks inside it. Click it again to see everything. Only bookmarks with notes in the list are there. The highlight follows the pointer.
- Type a few words such as `cabin wifi` and the list shows the line with the answer marked. Command-C copies the answer and Return opens the note there.
- Command-F finds within a note.

</details>

<details>
<summary><b>Library and bookmarks</b></summary>

- The three buttons at the top show or hide the bookmark tree, the notes list and the editor.
- Double Control still hides and restores the floating notes while the library stays open. Opening the library leaves those notes in place until you select one from the list.
- Command-F searches the selected bookmark, or all notes when none is selected, including words in images. If nothing matches, it tries likely typos. Archived notes show up only in a search.
- Command-N creates a note in the selected bookmark. Command-W saves the open note and closes the library. If saving fails, the library stays open.
- Pop Out Note moves the same editor into a floating window. Reopening the note in the library moves it back, including unsaved edits.
- Click the ribbon on a note to file it under one bookmark, or choose Unassigned. When the note has no bookmark, the ones that fit it best are at the top. Edit Bookmarks in the same menu lets you change any bookmark.
- You can also drag a note from the list onto a bookmark, or right-click the note. The list shows each note's bookmark beside its date.
- Use the plus button to create a bookmark. Double-click a bookmark to rename it. Right-click it to rename, recolor, move or delete it, or to create one inside it. Deleting a bookmark keeps its notes and makes them unassigned. Bookmarks inside it move up a level.
- After you stop typing for two seconds, Flono may suggest a bookmark. It compares the note with the names of your bookmarks and the saved notes in them, and shows nothing unless one is a clear match. Click to accept it or wait for it to fade. Dismiss it to stop suggestions for that note.
- If you used an older version: ribbons in any color but lime became bookmarks with names. Old lime notes, like new unfiled ones, are unassigned. The color filter still matches ribbon colors, including a color that several bookmarks share. Meeting recordings already in your library are kept, but this version cannot play them.

</details>

<details>
<summary><b>What Pull can and cannot answer</b></summary>

Return copies the answer. Command-Return opens its note, or a preview of the screenshot with the answer highlighted. Escape goes back to where you were.

Pull answers when the subject is in the note's title or on the same line as the value. `Flight confirmation: KX72QP` works. So does `Confirmation: KX72QP` in a note titled `Flight` or `Flight AA 1932`. If an untitled note has `Flight AA 1932` on one line and `Confirmation: KX72QP` on the next, Pull shows the line without an answer.

The exact value shows above the note and line it comes from. **Check that line.** Pull gives no answer when a later line such as `New one: QQ81PL` replaces the value, but it can miss a change that is worded differently or is in another note.

A line marked Closest is not an answer. A line can also show without an answer and without that mark. Neither is ever copied.

**Remembered answers.** Select a result, right-click it, choose Remember this answer and enter the phrase you want to use. Edit remembered phrase renames or forgets it. To replace one, remember another result under the same phrase and confirm. When nothing matches, Add an answer creates a note you can edit.

</details>

<details>
<summary><b>Direct Paste: put the answer straight into a field</b></summary>

Turn on Direct Paste in Pull in the menu bar. Return then inserts the selected answer where you were typing. It needs Accessibility.

- It does not paste into common terminals, or into VS Code, Cursor, Zed and JetBrains editors. Other code editors are not blocked.
- Some apps do not let Flono see their text fields. Pull then shows `No field · ↩ Copy`, and Return copies the answer so you can paste it with Command-V. Escape cancels.
- In Chrome, Brave, Edge and Arc it works only in fields on a web page. It puts the answer on the clipboard for a moment, then restores what was there unless you copied something else. Brave, Edge and Arc are handled like Chrome but have not been tested.

</details>

<details>
<summary><b>Let Pull search your screenshots folder</b></summary>

Choose a screenshots folder in Pull, or skip it. The Screenshots menu shows progress and lets you pause, rescan or disconnect.

- Flono checks PNG, JPEG and HEIC images directly in the chosen folder every ten seconds.
- If the folder is unavailable, such as on a disconnected drive, its screenshots are left out of the results until it is back.
- An image Flono cannot read is tried again when the file changes, after Flono restarts or when you connect the folder again. Rescan does not retry it.
- Disconnect removes what Flono stored about the folder and the remembered phrases that point to it. It leaves the images alone.

</details>

<details>
<summary><b>More about Quick Capture</b></summary>

You can also choose Quick Capture in Flono's menu.

- **Text:** select it first, then press T or click Text. If the app does not share its selection, use Area, or choose New Flono Note from the Services menu to open a draft. You can give that Service a shortcut in System Settings > Keyboard > Keyboard Shortcuts > Services.
- **Area:** drag a rectangle on one display. Press A or click Area first if the chooser is in the way. Release to save, or press Escape to cancel. The image includes anything visible in the rectangle, so keep sensitive content out of it.
- **Several screenshots:** take another within two minutes and it goes below the last one in the same note. Each one restarts the timer. Text captures stay separate.
- **After a capture:** click Open on the brief confirmation to edit the note, or keep working. After a screenshot, Change moves only that screenshot to another saved note or a new one. The next screenshot goes there too.
- **The source:** click it under the title or in Pull to reopen the page or document. Option-Command-Return does the same when there is a link. Links need Accessibility. Some apps give only a window name, and a document on your Mac must still be where it was saved.

</details>

<details>
<summary><b>More about reminders</b></summary>

- You can also right-click and choose Remind Me. On an unchecked checklist item the reminder is for that item.
- The next reminder shows at the top of the note, and items with one have a small bell.
- The notification says only that there is a reminder. Click it to open the note at the item. Checking an item ends its reminder.
- A reminder can repeat daily, weekly, monthly or on a schedule of your own. Checking its item ends only that round, and the box opens again at the next one.
- On a note with a checklist, Uncheck all items gives every round a fresh list, and Done for Now ends a round early.
- Click the bell at the top and choose Clear to end the reminder it shows.
- Reminders in the menu bar lists overdue and upcoming ones, also when notifications are off.

</details>

<details>
<summary><b>Deleted notes, earlier versions and backups</b></summary>

- **Delete:** right-click a note and choose Delete Note. This works on a result in Command-K too. Undo appears for a few seconds, and Recently Deleted in the menu bar keeps deleted notes for 30 days.
- **Earlier versions:** right-click a note and choose Earlier Versions to go back to what it said before. Versions are kept for 30 days. The current text becomes a version too, so you can switch back.
- **Backups:** Flono backs up all notes once a day in `~/Library/Application Support/FloatingNotes/Backups` and normally removes copies older than 30 days. A note you deleted for good can stay in the backups until they go. The backups are on the same disk, so they do not replace a backup of your Mac.
- **Restore:** choose Restore Backup in the menu bar to go back to one. If a restore cannot check the current notes file, it first keeps a copy named Set Aside in the Backups folder. Flono never removes that copy, and Restore Backup does not list it.

The backups cover notes and bookmarks. They leave out remembered phrases and what they point to (`PullAnswers.json`) and the words read from your screenshots folder (`ScreenshotIndex.json`, which holds filenames, dates, text and text positions). Both files are beside your notes and are not encrypted.

</details>

<details>
<summary><b>If notes cannot be read</b></summary>

- **Flono cannot open its notes file at all:** move `~/Library/Application Support/FloatingNotes/notes.sqlite` somewhere else, open Flono and choose Restore Backup.
- **Some notes cannot be read:** Flono says so once at launch, and its menu shows a line such as 1 Note Could Not Be Read. It leaves those notes in the file as they are and includes them in new backups. While any exist, it keeps every backup and every unused image.
- **The bookmarks cannot be read:** the menu says so. Flono leaves the list as it is, does not let you change it and keeps every backup. To get the bookmarks back, choose Restore Backup and pick a day when they still worked. That brings the notes from that day back too.

</details>

## Build from source

You need macOS 14 or later and Xcode 26 or later with the macOS 26 SDK or newer. The [system design](SYSTEM_DESIGN.md) explains how Flono works, and open work is in the [issues](https://github.com/zaid-brk/flono/issues).

```sh
swift test
./build-app.sh
open ".build/Flono.app"
```

To make a copy for someone else, run this on a Mac with an Apple chip:

```sh
./build-app.sh --share
```

It makes `.build/share/Flono.zip`: the app without a personal signature, and the page that shows how to open it.

<details>
<summary><b>Test builds</b></summary>

For a separate signed build with its own data:

```sh
./build-app.sh --capture-qa
open ".build/Flono Capture QA.app"
```

Its own bundle ID and `FlonoQA` flag keep its preferences and temporary database separate, even when macOS starts it through Services. If the installed app owns the usual shortcuts, choose different ones in the QA menu. This checks launch, the chooser, cancellation and focus:

```sh
".build/Flono Capture QA.app/Contents/MacOS/Flono" --smoke-test
```

To test separately with the standard bundle, quit the running copy first:

```sh
open ".build/Flono.app" --args --qa
```

This opens a panel with its own preferences and a temporary database in the user temporary directory, both named after the bundle identifier plus `.qa`. Do not use this mode for personal notes. macOS starts an app without `--qa` for the Service and at login, so a copy used for testing those also needs a `FlonoQA` key in its Info.plist.

</details>

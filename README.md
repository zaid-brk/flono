# Flono for macOS

A native menu bar scratchpad for capturing a thought without leaving the current app. See the [approved design](SYSTEM_DESIGN.md) and [implementation issues](https://github.com/zaid-brk/flono/issues).

## Run locally

Use a Mac with macOS 14 or later and Xcode with Swift 5.10 or later.

```sh
swift test
./build-app.sh
open ".build/Flono.app"
```

Choose Background Tint in the menu bar to pick the default color from a grid of 17. Right-click a note to give it its own color. Background Opacity sets how much shows through. Both persist across launches. Notes follow the system light or dark appearance. Double-click the top of a note, or press Command-M, to collapse it to a strip. Click the bookmark to pick one of 10 colors for it. Use the note icon in the menu bar to show the editor. Double Control is experimental and may need Accessibility permission. The Shortcut submenu also offers Option + Command + N, Control + Shift + N and Menu only. Command-N opens another panel. To capture text from another app, select it and choose New Flono Note from the Services menu. It opens as a new draft. Give it a shortcut in System Settings under Keyboard, Keyboard Shortcuts, Services. Choose Open at Login in the menu bar to start Flono when you log in. Command-S saves and closes the active note. Start a line with `# ` for a heading, `- ` for a bulleted list or `[] ` for a checklist, and press Command-B for bold. Command-Z right after brings back what you typed. Click a box, or press Command-Return, to check an item. The same choices are in the right-click menu on the text. Paste an image with Command-V, or drag one in from Finder or a browser. Drag it anywhere on the note and drag its lower right corner to resize it. Click it and press Delete to remove it. Press Shift-Command-D, or choose Draw in the right-click menu, to draw on the note. The bar at the bottom picks the pen color, three widths and an eraser. Press Escape or Done to stop. Press Command-/ for a cheat sheet of every shortcut, or choose Cheat Sheet in the menu bar. Press Command-K, or use the list button that appears when you point at a note, to find and reopen saved notes. Right-click a note to pin, tag or archive it, which also saves a draft. Pinned notes come first. In the list, type words to search titles and text. Each result shows the line with the match, and opening it goes there. If nothing matches, the search tries likely typos. Press Command-F to find within a note. Type `#school` to see only notes with that tag, or click a colored dot to see only notes with that bookmark color. Archived notes leave that list unless you type a search. Choose Archived in the menu bar to see them all. Unarchive Note is in the same right-click menu. The menu bar shows five notes, pinned ones first and then the most recent. Right-click a note and choose Delete Note to delete it. Undo appears for a few seconds, and Recently Deleted in the menu bar keeps deleted notes for 30 days. Closing an unfinished draft offers Save, Discard and Cancel.

## Development status

The app covers text with headings, lists, checklists and bold, images, drawing, panel management and draft persistence. The notes list covers ranked search, pins, tags and archive. Screenshot search, reminders, backups and locking are still planned. Avoid sensitive content. Local data is unencrypted in `~/Library/Application Support/FloatingNotes/notes.sqlite`.

To test separately, quit the running copy and run `open ".build/Flono.app" --args --qa`. This opens a panel with its own preferences and a temporary database in the user temporary directory, both named after the bundle identifier plus `.qa`. Do not use this mode for personal notes. macOS starts an app without `--qa` for the Service and at login, so a copy used for testing those also needs a `FlonoQA` key in its Info.plist.

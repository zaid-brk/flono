# Floating Notes for macOS

A native menu bar scratchpad for capturing a thought without leaving the current app. Floating Notes is the working name. See the [approved design](SYSTEM_DESIGN.md) and [implementation issues](https://github.com/zaid-brk/floating-notes/issues).

## Run locally

Use a Mac with macOS 14 or later and Xcode with Swift 5.10 or later.

```sh
swift test
./build-app.sh
open ".build/Floating Notes.app"
```

Choose Background Tint in the menu bar to set the default color to Pine, Purple, Midnight or Graphite. Right-click a note to give it its own color. Background Opacity sets how much shows through. Both persist across launches. Notes follow the system light or dark appearance. Double-click the top of a note, or press Command-M, to collapse it to a strip. Click the bookmark to change its color. Use the note icon in the menu bar to show the editor. Double Control is experimental and may need Accessibility permission. The Shortcut submenu also offers Option + Command + N, Control + Shift + N and Menu only. Command-N opens another panel. Command-S saves and closes the active note. Press Command-K, or use the list button that appears when you point at a note, to find and reopen saved notes. The menu bar shows the five most recent. Right-click a note and choose Delete Note to delete it. Undo appears for a few seconds, and Recently Deleted in the menu bar keeps deleted notes for 30 days. Closing an unfinished draft offers Save, Discard and Cancel.

## Development status

Stage 1 covers plain text, panel management and draft persistence. The library, rich editor, search, reminders, backups and locking are still planned. Avoid sensitive content. Local data is unencrypted in `~/Library/Application Support/FloatingNotes/notes.sqlite`.

To test separately, quit the running copy and run `open ".build/Floating Notes.app" --args --qa`. This opens a panel with its own preferences and a temporary database in the user temporary directory, both named after the bundle identifier plus `.qa`. Do not use this mode for personal notes.

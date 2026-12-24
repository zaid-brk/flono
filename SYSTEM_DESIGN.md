# Flono system design

What Flono does today and the rules behind it. Open work is in [GitHub issues](https://github.com/zaid-brk/flono/issues). Working rules are in [CLAUDE.md](CLAUDE.md).

The daily test is whether I can capture a thought while coding, get back to the same cursor, and find a half-remembered line two months later. Accounts, sync, subscriptions and external services stay out. Revisit distribution after regular use.

## Look

- A borderless, softly blurred panel, 400 by 440 points at first, with 24-point insets. System sans serif: 19 pt semibold title, 15 pt body, 12 pt dates. No permanent toolbar.
- 17 tints, each with a light and a dark version, with Pine as the default. Background opacity is separate from the text and can be fully opaque. Respect Reduce Transparency and Reduce Motion.
- One of 10 accents per note, shown on the ribbon, the caret and completed checks. A note takes the accent of its bookmark. The ribbon stays visible when collapsed. Color alone never shows completion: use a checkmark and strikethrough too.
- Close and list controls appear on hover or keyboard focus, and stay reachable from menus and VoiceOver.
- Collapsing leaves a title strip with the nearest reminder. Expanding returns to the same scroll position and selection. Animations aim for 150 ms and never delay the first keystroke.
- An untitled note is previewed by its first nonempty line.

## Windows

Saving, showing a window and unlocking a note are separate decisions. A hidden draft remains a draft. A closed saved note stays in the library.

| Action | Result |
| --- | --- |
| First double Control | Show an empty note with focus in the body. Nothing is saved yet. |
| Double Control while visible | Hide every floating note, keep drafts and window state, and return focus if the app held it. The library stays open. |
| Double Control while hidden | Restore the same panels and strips. If none remain, start blank. |
| Command-N | Open another draft, slightly offset. In the library, create a note in the selected bookmark. |
| Command-S or Save and Exit | Save and close only this window. In the library, Command-S saves and the note stays open. |
| X or Command-W | In a floating window, ask Save, Discard or Cancel for any nonempty draft, including one with only a drawing or image. Close empty drafts at once and flush saved notes. The library saves the open note without asking, then closes, and stays open if saving fails. |
| Open a result | Raise its window or open another. Keep the current draft. |
| Click another app | Panels stay visible and do not take the keyboard back. |
| Control-Shift-C in any app | Open Quick Capture. See Capture. |
| Option-Command-K in any app | Open Pull. See Pull. |
| Command-K | Open the notes list with focus in search. Each note shows its bookmark name, and the bookmarks on top filter the list. Escape returns to the editor. |
| Command-F | Find within the note. In the library, search the notes. |

Each panel remembers its size, position, display, stacking order and collapsed state. A new note uses the last frame. Frames that are missing or offscreen are moved to a visible display. Panels follow the user across Spaces and ordinary full-screen apps. Floating over protected system surfaces is not promised.

The library window has a bookmark tree, a notes list and one editor, and each can be hidden. Dropping a note on a bookmark files it. The editor can move to a floating window and back with its unsaved edits. There is one editing session per note, never two copies. The notes list shows pinned notes first, then recent ones. Archived notes leave it unless something is typed.

## Parts

Swift and AppKit for the whole interface, in one menu bar process with no Dock icon.

| Part | Responsibility |
| --- | --- |
| App | Menu bar, login setting, commands and activation. |
| Shortcut | Recognizes two isolated Control taps, cancels on other keys, clicks or held modifiers, and never records typing. Starts again by itself once Accessibility is allowed. Also registers the ordinary shortcuts and reports collisions. |
| Welcome | Shown once, on a launch with no notes at all, drafts, deleted and unreadable ones included. Shows the shortcuts and whether Accessibility and Screen Recording are allowed. Its buttons ask macOS, which lists Flono there, and open that page of System Settings. |
| Panel | One AppKit panel per open note: frame, focus, displays and group visibility. |
| Editor and Canvas | Selection, undo, draft status and ordered edits. An AppKit text view with TextKit, and a scrolling overlay for images and ink. |
| Library and list | The library window and the floating notes list. Navigate by note ID and text range, image ID or checklist item ID. |
| Capture | Quick Capture and the macOS Service, which opens selected text as a new draft without touching other drafts. |
| Pull and Search | Search, answers, remembered phrases and the screenshots folder. |
| Store | Writes in order, off the UI thread. Owns the schema, revisions, images, search index, history and backups. Reports failed saves to the editor. |
| Reminders | Schedules, macOS notifications and clicks on them. |

## Storage

Notes and their data are in `~/Library/Application Support/FloatingNotes`: `notes.sqlite`, `PullAnswers.json` with remembered phrases, `ScreenshotIndex.json` with the text of the chosen screenshots folder, `Backups`, and a `lock` file that keeps a second copy of the app out. Backups cover the database, not the two JSON files. Settings such as the tint, shortcuts and last window frame are in the app's macOS preferences. Nothing is encrypted.

- A note has an ID, draft or saved status, optional title, edit time, pinned and archived flags, deletion date, accent, optional bookmark, optional capture source and a list of lowercase tags. Bookmarks, with their color and parent, are stored together as one list in the `bookmarks` table. Deleting a bookmark clears it from its notes in the same transaction and never deletes a note.
- Text is stored as plain text, with bullets and checklist boxes as characters in it. The level of a nested item is the number of tabs before its mark, so search, undo and copying need nothing extra. Tab moves an item at most one level deeper than the item on the line above it, and five in all. Bold ranges, headings and stable checklist item IDs are beside it in a versioned `format` field, which plain notes do not have.
- Images and ink sit at page coordinates from the top left of the text view and never make text wrap. I chose free placement, so editing text does not move an image. Command-V puts an image just below the caret's line, and a drop puts it where it lands. Images stack in the order they were added, under all ink. A clipboard that also holds text pastes as text.
- Image bytes have an immutable ID in the `images` table and are written before the note refers to them. Removing an image from a note leaves its bytes, so undo works. At launch, images that no note or earlier version mentions are deleted. A missing image shows a placeholder and keeps its reference.
- Recordings from an earlier build stay in the `audio` table until their note is erased, and backups include them. This version cannot play them.

### Saving

Edits save after a short delay, and on hide, close and quit. A note and its searchable text are committed together. A failed save is never dismissed as successful: the work is kept for retry.

### Notes and bookmarks that cannot be read

They stay in the file as they are, and nothing is saved over them. Flono reports them, and backups include them. While any exist, no backup and no unused image is removed, because an old backup may hold the last good copy and the image IDs may be lost.

A bookmark list that cannot be read also stays as it is, is reported and is included in backups. Bookmarks cannot be changed until it can be read, and no backup is removed.

### History and deletion

- Before an edit overwrites a saved note, the old state becomes a version if the note has none yet, the last edit was at least a minute ago, or the last version at least ten minutes ago. Versions last 30 days, or until the note is erased. Restoring one creates a new revision. Damaged history never stops a save.
- Deleted notes leave search and lose their reminders. They can be restored or erased for 30 days, then go. Older backups can still hold them.

### Backups

- The database file is copied once a day while no write can run. The copy is opened and checked before it counts, and only then are backups older than 30 days removed.
- Restoring copies and checks the backup next to the library, adds typing the library would not take as drafts, backs up the current notes, then swaps the two files in one step. Open notes close only after the restored file has opened, so an earlier failure changes nothing.
- A current file that fails its check is first copied to Backups as it is. Without that copy the restore stops.
- Backups are on the same disk, so they do not cover loss of the Mac.

## Capture

Quick Capture creates a separate saved note without restoring other windows. A screenshot taken within two minutes of the last one joins its note. The chooser keeps Text and Area apart, so an old selection cannot replace a requested screenshot. It never copies from another app or watches the clipboard. Changing apps cancels it.

Text asks for Accessibility only on use. It reads the focused selection and checks its ancestors for a secure field and the containing web page. Area asks for screen access only after a valid drag. ScreenCaptureKit takes one frame of the rectangle at the display's scale. The image and note are committed together, then Vision reads the words and refreshes an open search.

A capture source holds the time, app name and bundle ID, window title and web or file URL. Each screenshot has its own. A screenshot gets a link only when the focused window matches the crop's owner and frame, and a region spanning windows can have no single source. A text capture takes the link of the page or document it came from, when the app gives one. A missing link never blocks saving. The source is kept out of the title, text, OCR and answers, and opens only when the user asks.

## Search

SQLite FTS5 covers the title, text and image words of saved notes, archived ones included. Drafts and deleted notes are left out. Triggers update the index in the note's own transaction.

- Order: exact title, title that starts with the search, title that contains it, text that contains it as a phrase, then notes with the words apart. Pins do not matter. A word in an image counts for less than one in the text.
- A word matches the start of words. It also matches inside words when there are fewer than eight results, or always in scripts such as Arabic and Chinese.
- Typos are tried only when nothing matches: one wrong letter from four letters up, two from eight, with the first letter right.
- Search does not understand synonyms.
- More than six words match only the start of words and skip typos.
- The library uses the same search within the selected bookmark and also checks the open note as it is typed.
- If the index cannot be used, search reads the notes themselves. A damaged index is dropped so that saving works, and the next launch builds a new one. If SQLite cannot drop it, search keeps reading the notes and the old words stay in the file.

Vision reads images on the Mac, off the main thread, one at a time. An image never changes, so it is read once and its words are kept under its ID, also when there are none. The words go at the launch after their image does.

## Pull

Pull is the notes list and its search, opened over any app. It shows every answer before any title. It also covers remembered answers and a chosen screenshots folder. A remembered answer points at a screenshot by ID, so while the folder cannot be reached its screenshots are hidden, not forgotten. Command-K shows answers too.

`Reader` splits notes into lines and parts once and keeps them. A line scores by how close the asked words stand to the value: same part, same line, title, or elsewhere. Rules pick the value by the shape the question suggests, such as a phone number or date. Every value is copied word for word.

It is called an answer only when all words are near it and no other part of the line fits better. If one line has the old and the new value, the new one is taken. A line that says "now" or "changed" goes before an older answer. If that line misses an asked word, or the older fact is in a note edited later, neither is an answer. Nor is a value that a later line of the note replaces without naming it, as in "New one: QQ81PL". A short line speaks for the value under it, unless the two seem to be about different things, as in "Passport / Photo shop number: 4471". Otherwise the line shows as one of the closest, with no marked value and nothing to copy.

The rules still miss some changes, such as `Confirmation: KX72QP` and then `Bo says it is QQ81PL these days`, where the old code is given as the answer. Apple's on-device model was tried on blind tests. It made results worse and invented answers, so it is not used.

Return copies only an answer, or pastes it into the field that had the focus when Direct Paste is on. With no field to paste into, Return copies. If a paste fails, that Return leaves the clipboard alone and the hint changes to Copy. When Pull closes over another app, no note may take the keyboard, because macOS would otherwise give it to an open one. If another app holds the shortcut, the menu says so and offers others. I chose Option-Command-K because Command-K searches inside Flono.

## Reminders

A reminder belongs to a note and optionally to a checklist item. It counts while the note is saved and not deleted and the item is unchecked. That is worked out from the note each time, so undo and restore bring it back.

- After every change, at launch, after sleep and once an hour, Flono compares the alerts macOS holds with the reminders that count, then adds and cancels the difference. macOS delivers alerts also when Flono is not running.
- An alert is named after its note, item and time. That prevents duplicates and tells a click where to go. Its text is generic. Alerts for a note that cannot be read are kept.
- Permission is asked on first use. Overdue and upcoming reminders show in the menu without it, and overdue ones stay until the item is checked or the reminder is cleared. One that fell due while notifications were off is not alerted later.
- A one-time reminder is a moment in time and does not move with the time zone.
- A repeating one stores its rule, its start, the round to be done and, once that is done, the next round. These are clock times without a zone, so 9:00 stays 9:00. Rounds count from the start, which brings a monthly reminder back to the 31st after a short month. A time skipped in spring comes an hour later. Missed rounds count as one, the latest.
- Checking a repeating item ends only that round, and its box opens at the next. Unchecking it before then brings the round back. A new round does not count as an edit. For a whole note, unchecking all items each round is a choice and is off at first. Items with their own repeating reminder are left out.
- Flono queues at most 64 alerts, because macOS may keep no more. Every reminder gets its next alert first. The rest go to later rounds of repeating ones, up to eight each. Boxes that should have opened while it was closed open at the next launch.

## Planned: locked notes

Not built ([#16](https://github.com/zaid-brk/flono/issues/16)). Until then, passwords belong in a password manager. The constraints when it is built:

- Encrypt the title, text, drawings, images and history with a per-note key protected by Keychain and Touch ID.
- Keep locked content out of search, the image words, Pull, previews, notifications, saved window state and new plaintext backups. Use a neutral label for its title.
- On hide, close or screen lock: cover the note at once, finish encrypted writes, clear undo and decrypted state, and ask again before showing it.
- Deal with older plaintext copies and backups when an existing note is locked. Do not claim they are erased.
- Settle recovery on a new Mac first. A key that exists only on one Mac can leave backups unreadable.

## Speed

Targets at the 95th percentile, over at least 100 trials: under 100 ms from the second Control release to an editable warm panel, and under 100 ms from a query change to the first results.

Measured on 2026-12-20 with 10,000 made-up notes and the release build: 36 ms and 90 ms. Results for the words already typed are remembered until a note changes, because looking inside every word took most of that time. Idle CPU, wakeups and memory still need measuring ([#17](https://github.com/zaid-brk/flono/issues/17)).

## References

- [AppKit window behavior across Spaces](https://developer.apple.com/documentation/appkit/nswindow/collectionbehavior-swift.struct/canjoinallspaces)
- [AppKit global event monitoring and permission limits](https://developer.apple.com/documentation/appkit/nsevent/addglobalmonitorforevents(matching:handler:))
- [SQLite full-text search](https://www.sqlite.org/fts5.html)
- [Vision text recognition](https://developer.apple.com/documentation/vision/vnrecognizetextrequest)
- [Keychain access with Touch ID](https://developer.apple.com/documentation/localauthentication/accessing-keychain-items-with-face-id-or-touch-id)

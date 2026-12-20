# Flono for macOS

Approved for incremental implementation. This plan supersedes the preliminary scope in ARCHITECTURE.md. Track progress in [GitHub issues](https://github.com/zaid-brk/flono/issues).

The daily test is whether Zaid can capture a thought while coding, get back to the same cursor, and find a half-remembered line two months later. Build for one Mac first. Revisit public distribution after regular use. Keep accounts, sync, subscriptions and external services out of the initial app.

## Visual direction

Use the left typography option from the approved comparison. Keep the borderless, softly blurred panel and colored bookmark from the earlier mockup. The following sizes are starting points to check on the Mac.

- Start at 400 by 440 points with 24-point content insets. Use the system sans serif at 19 pt semibold for the optional title and 15 pt regular for body text. Use 12 pt for dates. Avoid oversized titles, italics and monospaced body text by default.
- Use a muted pine surface in dark mode and a pale neutral surface in light mode. Offer 17 named tints, each with a light and a dark version, as a swatch grid in the Background Tint menu and the right-click menu, with Pine as the default across all notes. Adjust background opacity independently of text. Offer a fully opaque setting and respect Reduce Transparency. Test legibility over both code and bright web pages.
- Carry one of 10 accents per note, picked from a grid that opens from the bookmark, through the small bookmark at the top right, insertion caret and completed checks. Keep the ribbon visible when collapsed. Use a checkmark and strikethrough so color alone never conveys completion. No permanent toolbar.
- Reveal close and library controls at the top on hover or keyboard focus. Keep them available through menus and VoiceOver. Put manual Save and Exit in the note menu. Format while typing (`# `, `- `, `[] ` and Command-B) and offer the same choices, image, reminder and drawing tools from the editor menu. A cheat sheet of every shortcut opens with Command-/ and stays open while typing. While it is open, Command-F searches it instead of the note.
- Double-click unused header space to collapse to a title strip with the nearest reminder. Expand back to the same scroll position and selection. Preserve the ribbon position through the transition. Aim for 150 ms and skip motion under Reduce Motion. Show and focus the editor before any reveal animation finishes.
- Use the first nonempty line for untitled previews. Use a neutral label for locked notes. There is no sidebar. One floating list, opened with Command-K, shows pinned notes first and then recent ones, with a row of bookmark color dots under the filter box. Typing `#tag` filters by tag. Archived notes leave it unless something is typed. Archived and Recently Deleted open the same list from the menu bar. Each row has a title, tags and edit date.

## Window and note behavior

Treat saving, showing a window and unlocking a note as separate decisions. A hidden draft remains a draft. A closed saved note stays in the library.

| Action | Expected result |
| --- | --- |
| First double Control | Show an empty note with focus in the body. Do not create a saved entry. |
| Double Control while visible | Hide every panel together, preserve drafts and window state, relock protected notes and return focus if the app held it. |
| Double Control while hidden | Restore the same open panels and collapsed strips. Focus the last editor when appropriate. If none remain, start blank. |
| Command-N | Open another draft slightly offset from the last window. |
| Command-S or Save and Exit | Save this draft to the collection or flush edits to an existing note. Close only this window. If it was the last one, the next toggle opens a blank note. |
| X or Command-W | Prompt Save, Discard or Cancel for any nonempty draft, including drawings or images alone. Close empty drafts immediately. Flush saved notes automatically. |
| Open a result | Raise its existing window or open a separate one. Keep the current draft intact. |
| Click another app | Leave panels visible, without taking keyboard focus back. |
| Control-Shift-C from another app | Show Text and Area. T saves selected text. Drag to save a rectangle, or press A first to hide the choices. Escape cancels. After saving, show a brief confirmation with Open and leave the original app focused. |
| Option-Command-K in any app | Open Pull, a search field over the app in front. Return copies the answer and Command-Return opens its note at the line or image. Escape or the same shortcut gives the keyboard back to where it was. |
| Command-K or top-right list button | Open the notes list and focus search. Escape returns to the editor. Command-F finds within the note. |

Remember each panel's size, position, display, stacking order and collapsed state. Use the last frame for a new note. Clamp missing or offscreen frames to a visible display. Follow the user across Spaces and ordinary full-screen apps. Check actual behavior on the target Mac before promising coverage of specific apps or system surfaces.

## Component ownership

Use Swift with AppKit for windows, text and the notes list, and SwiftUI for settings and reminder controls where it helps. A single menu bar process keeps the command path warm. Avoid a web runtime, background server or third-party dependency unless a measured limitation justifies one.

| Component | Responsibility and boundary |
| --- | --- |
| App coordinator | Menu bar fallback, login setting, no Dock icon, command dispatch and activation tracking. Launch quietly at login. |
| Shortcut controller | Recognize two isolated Control taps, cancel on other keys, clicks or held modifiers, and never record typed content. Make timing testable. Provide a configurable conventional shortcut and explain permission or collision issues. |
| Panel coordinator | Own one AppKit panel per open note, frame restoration, focus, display changes and group visibility. Try floating panels with all-Spaces and full-screen auxiliary behavior first. |
| Editor session | Own selection, undo, draft status and ordered edits. Use an AppKit text view with TextKit and a shared scrolling overlay for images and pen strokes. Share one session per note ID. |
| Library and search | The AppKit notes list shows pinned, tagged, archived, deleted and searchable notes. Cancel stale searches. Navigate by note ID and text range, attachment ID or checklist item ID. |
| Capture service | Offer a macOS Service for selected text with a configurable shortcut. Open a new draft without touching existing drafts. Check support in Safari and a code editor. Avoid background clipboard polling. |
| Store | Serialize writes off the UI thread. Own schema migrations, revision checks, attachments, search index, history and backup snapshots. Report save failures to the editor. |
| Reminder coordinator | Persist schedules, reconcile native notification requests, handle notification clicks and update the reminder overview. |
| Lock coordinator | Gate access through Touch ID and Keychain, manage encrypted content and invalidate active access on hide, close or screen lock. |

## Documents and persistence

Use a local SQLite database in Application Support. Stable IDs let a later sync design refer to the same notes without depending on window titles or filesystem paths.

- A note has an ID, draft or saved status, optional title, creation and edit times, pinned flag, archive and deletion dates, accent and document version. Tags are stored as a list of lowercase names on each note.
- Store the text as plain text, with bullets and checklist boxes as characters in it. Store bold ranges, heading positions and stable checklist item IDs beside it in a versioned `format` field, which plain notes do not have. Keep image references, normalized pen paths, color, width, position, dimensions and layer order in the document. Store original image bytes separately by immutable ID.
- Images and ink sit at page coordinates, measured from the top left of the text view, and never make text wrap. Command-V puts an image just below the line with the caret. A drop puts it where it lands. Dragging moves an image and its lower right corner resizes it without changing its shape. Both scroll with the page, and the page grows to hold them. Text edits above an image do not move it: Zaid chose free placement over images that follow the text. Images stack in the order they were added, under all ink. A clipboard that also holds text, such as a copied table, pastes as text.
- Image bytes live in their own `images` table under an immutable ID and are written before the note refers to them. Removing an image from a note leaves its bytes, so undo can bring it back. At launch, images no note mentions are deleted. A note that refers to a missing image shows a placeholder and keeps the reference.
- Write new assets before committing references. Commit document edits and searchable text together. Autosave drafts privately and saved notes in place. Flush on hide, close and quit. Never dismiss a failed explicit save as successful. Retain unsaved work for retry and keep the last good revision.
- Autosave after a short delay. Before an edit overwrites a saved note, keep what it held as a version if the last edit was a minute ago or the last version ten minutes ago. Versions go 30 days after they were kept, and with the note when it is erased. Copy the database file once a day while no write can run, which includes images and history. Open and check the copy before it counts as a backup, and only then remove backups older than 30 days. Restoring a backup copies and checks it next to the library, adds typing the library would not take as drafts, backs up the current notes, and then lets the two files trade places in one step. Open notes close only after the restored file has opened, so any failure before that changes nothing. A current file that fails its check is first copied to the Backups folder as it is, and without that copy the restore stops. Damage to the history never stops a note from being saved. Same-disk backups help with accidental edits but cannot cover loss of the Mac.
- Restore an old version as a new revision. Archive keeps content searchable. Trash excludes notes from search, cancels reminders and allows restore or permanent deletion for 30 days. Purge expired live data, history and unreferenced assets. Explain that older backup copies can survive until rotation.

## Capture with source

The original Service still receives selected text from macOS and opens a new draft. Quick Capture creates an independent saved note without restoring other windows. It uses a registered shortcut and a nonactivating panel per display. The chooser keeps the two actions explicit so an old selection cannot override a request for a screenshot. It never copies from another app or watches the clipboard.

Text asks for Accessibility only on use. It reads the focused selection and checks its ancestors for a secure field and the containing web page. Area requests screen access only after a valid drag. ScreenCaptureKit takes one frame of the rectangle in display-local points at the display's backing scale. The image and note commit together. Vision starts after the commit and refreshes an open search when words arrive.

An optional source in the note document holds the capture time, app name and bundle identifier, title and web or file URL. A screenshot gets a link only when the focused window matches the crop's owner and frame. A region spanning windows can have no single source. Changing apps cancels the chooser. Missing links do not block saving. The source stays outside the note's title, body, OCR and answer inputs. It follows the note through backups and deletion. Source links are opened only by user action. Like the note, their addresses and titles are stored unencrypted.

## Retrieval and reminders

Use SQLite FTS5 for title, content and recognized image text. Run Vision OCR locally after paste. Return text matches immediately while recognition finishes. Rank exact titles, matching phrases and prefixes ahead of approximate matches. Try a bounded typo fallback on weak results. Support tag filters, keyboard navigation and jumping to the matching passage or image. Evaluate offline topic matching separately with real examples such as "winter goals" versus "things to accomplish during break". Do not assume keyword search understands synonyms.

The index covers the title and text of saved notes, archived ones included, and leaves out drafts and deleted notes. SQLite triggers update it in the same transaction as the note. Results come in this order: the exact title, a title that starts with the search, a title that contains it, text that contains it as a phrase, then notes with the words apart. A word matches the start of words, and the inside of words when there are fewer than eight results. Typos are tried only when nothing matches: one wrong letter from four letters up, two from eight, with the first letter right. Pins do not affect the order of results. In scripts such as Arabic and Chinese, the inside of words counts however many results there are. Searches of more than six words match only the start of words and skip typos. If the index cannot be used, search reads the notes themselves. A damaged index is dropped so that saving still works, and the next launch builds a new one. If SQLite cannot drop it, which takes damage to the settings of the index, search keeps reading the notes and the old words stay in the file.

The notes list also answers questions. `Reader` splits each note into lines and parts once and keeps them, so a typed word is compared with every different word only once. A line scores by how close the words asked for stand to the value: in the same part, the same line, the title, or elsewhere in the note. Rules pick the value by the shape the question suggests, such as a phone number, a date or a password. Every value is copied word for word. It is called an answer only when all words are near it and no other part of the line fits better. If one line has both the old and the new value, the new one is taken. A line that says "now" or "changed" goes before an older answer, and if it misses a word that was asked for, or the older fact is in a note edited later, neither is called an answer. Otherwise the line shows as one of the closest, without a marked value and without Command-C. On blind tests with made-up notes, Apple's on-device model made the results worse and invented answers, so it is not used.

Pull is the same list and the same search, opened by its own global shortcut. It starts as an empty field, shows every answer before any title, and puts the exact value above the title, the edit date and the source line. Return copies only an answer, never one of the closest lines. Zaid chose Option-Command-K because Command-K searches inside Flono. If another app already holds the shortcut, the menu says so and offers others. When it closes over another app, no note may take the keyboard, because macOS would otherwise give it to an open note.

Words in images are read with Vision, on the Mac and off the main thread, one image at a time. An image never changes, so it is read once and its words are kept beside it under the same ID, also when there are none. Images from before this feature are read after the next launch. The index has a column for them, filled from the images a note has at that moment: taking an image out, deleting the note or undoing that is right without reading anything again. A word in an image counts for less than one in the text. The result shows the line in the image, and opening it scrolls to the image and outlines it without taking the keyboard. The words go at the launch after their image does. Locked notes must be left out of this when locking is added.

Each reminder belongs to a note and optionally a stable checklist item. Store local date and time, time zone, recurrence rule, next occurrence and notification ID. Use a manual picker for one-time, daily, weekly, monthly and custom reminders. Ask for permission on first use. Show overdue and upcoming items even when permission is denied. Clicking a notification opens the exact note and focuses its item after any required authentication.

One-time reminders are stored in the note as a moment in time and an optional item ID, so they keep that moment when the time zone changes. A reminder counts while its note is saved and not deleted and its item is unchecked. That is worked out from the note each time, so unchecking an item, undo and restoring a note bring its reminder back. After every change, at launch, after sleep and once an hour, the app compares the alerts macOS holds with the reminders that count, then adds and cancels the difference. macOS delivers alerts by itself, also when the app is not running. An alert is named after its note, item and time, which prevents duplicates and tells a click where to go. Overdue reminders stay in the menu until the item is checked or the reminder is cleared. A reminder that fell due while notifications were off is not alerted later.

Checking a recurring item completes only that occurrence. Cancel its outstanding alert and retain the next occurrence. Reset the checkbox at the next scheduled time, including after sleep or relaunch. Reconcile after edits, deletion, time changes and wake. Test daylight saving changes, missed occurrences and month-end dates. Avoid duplicate alerts.

A repeating reminder also stores its rule, its start, the round to be done and, once that is done, the next round. These are clock times without a time zone, so 9:00 stays 9:00 when the clocks change or the Mac travels. Rounds are counted from the start, which brings a monthly reminder back to the 31st after a short month. A time that is skipped in spring comes an hour later. Missed rounds count as one, the latest. Unchecking an item before the next round brings the current one back. A round that comes does not count as an edit, so the note keeps its place in the list. For a whole note, unchecking the items each round is a choice in the picker and is off at first. Items with their own repeating reminder are left out of it. Open notes settle their rounds themselves and the store does it for the others. Besides the current round, macOS holds alerts for the next eight of each reminder, within the limit of 64 in all, so they keep coming for a while when the app is not running. The boxes open at the next launch then.

## Privacy and recovery

Keep all content local. Use generic notification text. For locked notes, encrypt the title, document, drawings, attachments and history with a per-note key protected by Keychain authentication. Exclude protected content from the general search index, OCR cache, previews and window restoration metadata. Locking an existing note must also address earlier plaintext copies and backup retention. Do not claim retroactive erasure.

On hide or close, obscure protected views immediately, finish encrypted writes, clear undo and decrypted view state and require fresh authentication before revealing content. Test failed authentication and write failure together. Resolve recovery on a replacement Mac before enabling protected backups. A local key alone may leave restored data unreadable. Keep passwords in a password manager.

## Implementation and acceptance gates

Each stage ends with a demonstration on Zaid's Mac. These are planned checks, not completed results.

| Stage | Deliverable | Pass condition |
| --- | --- | --- |
| 1 | Menu bar, shortcut and plain-text panels with durable drafts | Toggle three panels repeatedly across Spaces and full screen. Verify the first keystroke lands, Control shortcuts still work, closing one leaves the others alone and focus returns correctly. Recover a draft after forced quit. Test denied permissions and a disconnected display. |
| 2 | Approved appearance, library and saved notes | Check light and dark surfaces over real apps, opacity, keyboard focus, collapsed strips and reduced motion. Exercise every close choice, autosave, pinning, tags, archive, trash and selected-text capture. |
| 3 | Rich editor | Round-trip formatting, headings, bullets, checklists, pasted images and colored variable-width ink through undo, resize, scrolling and relaunch. Confirm no clipping or lost attachments. |
| 4 | Retrieval | Search a 10,000-note test library offline. Verify typo, tag, old passage and screenshot queries, duplicates, edits and deleted entries. Check that opening a result preserves an active draft. |
| 5 | Reminders | Receive a real notification, open its item, complete a recurring task and verify the next reset. Repeat across sleep, restart and denied notifications. |
| 6 | Recovery and protected notes | Restore history and a complete backup into a clean test library. Verify Touch ID, automatic relocking and no protected text in general search, previews, notifications or new plaintext backups. |
| 7 | Daily use | Review actual launch, memory, CPU and search traces. Use for a week, record friction and fix regressions before deciding on distribution or sync. |

Proposed performance targets on the test Mac are under 100 ms from the second Control release to an editable warm panel and under 100 ms from a query change to first text results at the 95th percentile. Measure at least 100 trials per path. Measured on 2026-12-20 with 10,000 made-up notes and the release build that `build-app.sh` makes: a note is on screen 36 ms after the shortcut and results take 90 ms, both at the 95th percentile. The words already typed are remembered until a note changes, because looking inside every word of the library for each of them took most of that time. Record cold launch separately. Sample idle CPU, wakeups and resident memory with zero, one and three panels and after closing image-heavy notes. Investigate sustained idle work or retained image buffers before setting a memory budget.

## Technical references

- [AppKit window behavior across Spaces](https://developer.apple.com/documentation/appkit/nswindow/collectionbehavior-swift.struct/canjoinallspaces)
- [AppKit global event monitoring and permission limits](https://developer.apple.com/documentation/appkit/nsevent/addglobalmonitorforevents(matching:handler:))
- [SQLite full-text search](https://www.sqlite.org/fts5.html)
- [Vision text recognition](https://developer.apple.com/documentation/vision/vnrecognizetextrequest)
- [Keychain access with Touch ID](https://developer.apple.com/documentation/localauthentication/accessing-keychain-items-with-face-id-or-touch-id)

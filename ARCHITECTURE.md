# Flono for macOS

This is the preliminary plan. [SYSTEM_DESIGN.md](SYSTEM_DESIGN.md) supersedes it.

## Goals and components

**Goal:** preserve the thought and the user's place in the underlying app. Prefer a native macOS app with a small menu bar entry, AppKit windows and a panel controller. Keep the shortcut configurable and detect conflicts. Use a registered shortcut without recording general keyboard input.

The panel controller tracks visibility, active display, previous application and last focused control. Handle Spaces, full-screen windows, display removal and multiple monitors explicitly. Floating over protected system surfaces cannot be guaranteed. Keep a menu bar fallback if shortcut registration fails.

## Data flow and failure handling

Store notes locally with stable IDs, body, optional title, creation and edit times. Maintain a local full-text index in the same transaction as edits. Save during editing and flush on dismissal. If saving fails, retain the draft and show recovery options. Search should remain usable offline.

A reminder references the note ID, intended time, time zone, notification request ID and state. Ask for notification permission when the first reminder is created. Reconcile pending requests on launch, cancel superseded requests and handle deleted notes gracefully. Default to private notification text.

## First implementation and acceptance checks

Build the show, type, hide and restore loop before adding search. Verify rapid toggling while typing, a shortcut collision, switching Spaces, full-screen browsing and unplugging a monitor. Test offline relaunch, duplicate titles, search after editing, notification denial, rescheduling and deletion. Measure time from shortcut to first editable keystroke and retrieval from thousands of sample notes.

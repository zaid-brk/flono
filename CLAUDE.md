# Flono

A native macOS menu bar app for catching a thought without leaving the app in front, then getting the exact fact back later. It is local, private and has no dependencies. It is built for one Mac first.

Read [SYSTEM_DESIGN.md](SYSTEM_DESIGN.md) before changing behavior. [README.md](README.md) is the user guide. Open work is in GitHub issues, not in documents.

## Rules

- A wrong answer in Pull is worse than none, and no right answer may be lost. Change Pull in small steps and score it before and after. The fix for #76 was tried and closed on purpose. Do not retry it without asking.
- Never lose or overwrite something that cannot be read. Leave it as it is, report it, and include it in backups.
- Everything stays on the Mac. No accounts, network calls, clipboard watching or cloud fallback.
- Swift and AppKit only. Add a dependency only when something measured forces it.
- Keep the `Meeting` model, the `audio` table and their handling in `Store`. Meeting recording is gone, but old libraries may hold recordings. Commit d973880 is the last one with the feature.
- When behavior changes, update README.md, SYSTEM_DESIGN.md and the cheat sheet in the same PR.
- Write the README and every other document in first person, as me ("I chose this"), never by my name.
- Found another bug? File it and say so. Do not fix it in the same PR.

## Gates

```sh
swift test
./build-app.sh
```

A bug fix needs a test that fails before the fix and passes after it. There is no CI, so paste the results in the PR.

To check the running app, use the separate QA build:

```sh
./build-app.sh --capture-qa
".build/Flono Capture QA.app/Contents/MacOS/Flono" --smoke-test
```

- Tests that use the screen, mouse or keyboard need my OK first, and an earlier OK covers only that run. Say when a hands-off stretch starts and ends. Window and focus tests fail or hang while the Mac is locked.
- Tests and manual checks use temporary libraries. Never write to `~/Library/Application Support/FloatingNotes`. Never run the installed app for QA.
- GitGuardian flags made-up passwords. Avoid `Password: ...` lines in new test notes.
- Pull's larger question sets, scoring and speed scripts are in `../flono-qa-tools/pull` beside the main checkout, outside git for the same reason. Run `sh ../flono-qa-tools/pull/score.sh <worktree> quiet`.

## Installed app

Ask before replacing or relaunching `/Applications/Flono.app`. An earlier yes does not carry over. After a yes: copy the installed app and the library to `~/Library/Application Support/Flono Rollbacks`, build from main, quit Flono normally, replace it, reopen it, and check that the notes are unchanged.

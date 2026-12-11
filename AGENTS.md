# Blink

Minimal native macOS launcher (Spotlight/Raycast replacement). Swift + AppKit, SwiftPM, no dependencies,
builds with the Command Line Tools alone (no Xcode).

## Project

- Values: speed, native look, minimalism, no extra permissions. Keep additions small and permission-free.
- `Sources/BlinkCore`: pure logic (parsers, matching), no AppKit, unit-tested. `Sources/Blink`: the app.
- Scripts: executables in `~/.config/blink/scripts`, described by their header comments (`ScriptProvider`).
- AI (`?`): llama.cpp `llama-server` in router mode, or Gemini through Google AI Studio. Everything must work on
  the AI Studio free tier: no google_search grounding (it needs billing). Current-info answers use the model's
  `SEARCH: <title> | <title>` reply, then Wikipedia articles that Gemini reads via `url_context`. Check new AI
  ideas against free-tier per-minute limits.
- Decided, do not reopen: no Apple Intelligence on-device model (it invents macOS commands); no launchd agents or
  brew services for the model server.

## Running it

```sh
make app      # build/Blink.app
make run      # build and launch
make test     # BlinkCore tests
.build/release/Blink --selftest [--snapshot dir]   # headless checks and PNG snapshots of the UI
```

Don't leave anything running after work; stop any `llama-server` you started.

## Code style

- **Avoid comments; write code that does not need them.** First try a better name, a named constant or a small
  named function. A comment is allowed only where the logic is very hard to follow otherwise (private Core
  Animation values, AppKit workarounds), and then it says why in one or two short lines. No comments that
  restate the code, no file headers, no `// MARK:` dividers, no commented-out code, no TODOs. When a nearby
  comment is no longer needed, delete it.
- **Clear over clever.** No nested ternaries (use a small function with early returns), no assignments inside
  expressions, no tuples read by position (use a named struct), no inline magic numbers (name them), no cryptic
  short names outside tiny loops or closures.
- **Small named functions** over long ones. If a block needs a comment to say what it does, make it a function.
- **No bloat.** No generic helpers, wrappers, options or "for later" code; no dead parameters or unused code.
- Native macOS text is fine: `…` in titles, ⌘ ⇧ ⌥ ↩ for keys.
- **Refactors keep behaviour identical** and the same or better speed. If a cleanup would change what the user
  sees, flag it instead.
- **Simple version first.** Build the smallest clear version of a feature; no extras that were not asked for.

## Git

- One short line, conventional prefix, lower case, imperative: `feat: add port search`, `fix: stale icon in dark
  mode`, `refactor: ...`, `docs: ...`, `chore: ...`. No body, no `Co-Authored-By` or other trailers.
- Commit only when asked. Stage new files too.
- Never commit `.env`, `.build/`, `build/` or local notes.

## Before you say done

Run `make test` and `make app`, both clean. For UI changes, run `--selftest --snapshot` and look at the PNGs, or
say you could not. Then reread the diff against the code style above.

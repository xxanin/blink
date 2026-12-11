# Blink

> **Note:** Blink is vibe-coded and made for my personal use. It's tailored to
> my own use cases and tested on exactly one machine (macOS 27). Feel free to
> try it or borrow from it

A small native macOS launcher that replaces Spotlight for me: apps, math, units
and currency, time zones, files, processes, scripts and AI answers.

I specifically gave much attention to it being identical in terms of animations
and UI to apple spotlight (pre-SiriAI), therefore it uses a bit of Apple's
private APIs, which makes it kinda prone to being broken in the future but I
don't care

![Blink](docs/screenshot.jpg)

## Install

Grab `Blink.zip` from [Releases](https://github.com/xxanin/blink/releases),
unzip it and move `Blink.app` to Applications. It isn't notarized, so macOS
blocks the first launch. Remove the quarantine flag once:

```sh
xattr -dr com.apple.quarantine /Applications/Blink.app
```

(or try to open it, then click Open Anyway in System Settings > Privacy &
Security).

### From source

Needs only the Command Line Tools, no Xcode:

```sh
xcode-select --install
git clone https://github.com/xxanin/blink && cd blink
make install     # builds and copies Blink.app to ~/Applications
```

`make run` builds and launches it from `build/`, `make test` runs the tests,
`make uninstall` removes it.

## Use

Press ⌥Space and type: `saf`, `2+2`, `100 usd to eur`, `5 km to mi`, `tokyo
time`, `f invoice`, `k chrome`, `port 3000`, `define word`, `? some question`.

Executables in `~/.config/blink/scripts` show up as results. The optional AI
part uses a local `llama-server` or a Google AI Studio key (set in Settings).

## How it works

The rules are speed, native look, no dependencies and no extra permissions.
Anything that needs a new permission or a background service stays out.

- **Apps.** Fuzzy match on the name. Blink remembers what you picked for each
  prefix you typed, so `te` learns Terminal over Telegram. Picks fade over a
  couple of weeks and only reorder close matches. The index is built in the
  background and refreshed by folder watchers.
- **Math, currency, units, time zones, dates.** Small hand-written parsers,
  unit-tested. Currency rates come from open.er-api.com and are cached for 6
  hours. Time and date queries only trigger on clear phrasing (`tokyo time`,
  `in 3 weeks`), so app names never turn into dates.
- **Files (`f`).** Blink keeps its own in-memory index of your home folder
  rather than using Spotlight: full depth in Downloads, Desktop, Documents and
  media, folders only elsewhere. It skips Library, node_modules, build output
  and the like. Every typed word has to appear in the name, so results stay
  predictable, and a search over ~25k entries takes about a millisecond.
- **Processes (`k`) and ports (`port`).** Read straight from the kernel
  (sysctl, proc_pidinfo) instead of running `ps` or `lsof`, so they show up
  instantly. ↩ quits, ⇧↩ force-quits.
- **System.** Settings panes open by URL, lock and restart use the same calls
  as the menu bar. Typed addresses like `github.com/x` or `localhost:3000`
  open directly.
- **Define, color, OCR.** All built-in macOS APIs with no permission prompts:
  the system dictionary, the system color picker, and Vision on a screenshot
  you copied (⌃⇧⌘4), fully on device.
- **AI (`?`).** A local `llama-server` or Gemini on the free AI Studio tier.
  Gemini's own web search needs billing, so for current info the model asks for
  Wikipedia articles, Blink fetches them, and the model answers from them with
  sources listed. `fix`, `shorter`, `translate de` and the like rewrite the
  selected text, or the clipboard if Accessibility isn't granted.
- **Scripts.** Instead of an extension API, any executable in
  `~/.config/blink/scripts` becomes a result, in any language. A few header
  comments set the title, keywords, icon and whether to show the output.
  `Blink --menu` behaves like dmenu (options on stdin, pick on stdout), so
  existing dmenu scripts work with a one-line wrapper. New small features go
  here first, not into the app.
- **Look.** The glass and animations were measured from Spotlight's live
  layers and matched, which is where the private APIs come in. The hotkey uses
  Carbon's hotkey API, which needs no Accessibility permission.

## License

[GPL-3.0-or-later](LICENSE)

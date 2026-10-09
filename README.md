# Blink

A tiny, native macOS launcher: apps, kill processes, inline calculator, currency conversion.
Swift + AppKit, zero dependencies, builds with Command Line Tools only (no Xcode).

## Build & install

```sh
xcode-select --install   # once, if you don't have the Command Line Tools
make install             # builds, bundles, ad-hoc signs, copies to ~/Applications, launches
```

Other targets: `make app` (→ `build/Blink.app`), `make run`, `make test`, `make uninstall`, `make clean`.

## Use

Press **⌥Space** (change it in Settings).

| Type | Result | ↩ does |
|---|---|---|
| `saf`, `vsc`, `term` | fuzzy app search (learns your favorites) | open |
| `(12+30)*2.5`, `2^10`, `sqrt(2)`, `5!`, `3 x 4` | calculator | copy result |
| `100 usd to eur`, `100$ in €`, `€50`, `2,5 euro rub` | currency (166 currencies, daily rates) | copy result |
| `5 km to mi`, `180cm in ft`, `100 f`, `2 gb mb`, `3 days to hours` | unit conversion (one unit → its usual counterpart) | copy result |
| `time in tokyo`, `tokyo time`, `15:00 nyc to warsaw`, `3pm london`, `9am in pst` | time zones (bare time = your local zone) | copy time |
| `wifi`, `bluetooth`, `displays`, `full disk`, `login items` | System Settings panes, incl. Privacy sub-pages | open |
| `lock`, `sleep`, `restart`, `shut down`, `log out`, `empty trash`, `eject`, `dark mode` | system commands | run |
| `? jq select where key exists`, `? flush dns cache` | ask the AI model (local llama.cpp or Google AI Studio), answer streams in | copy (just the code if it's one block) |
| `fix`, `formal`, `casual`, `shorter`, `summarize`, `explain`, `translate`, `translate pl`, `tr de` | rewrite the **clipboard** text with the local model | copy result |
| `kill ` / `k chrome` / `kill 1234` | running processes, heaviest first | quit / SIGTERM |
| `f ` / `f downloads` / `f kuroko 05` | folders (4 levels under home) and everything in Downloads, Desktop, Documents, notes, images, videos, Music, Pictures, Movies | open (⇧↩ reveal in Finder) |
| `movie`, any script name or keyword | your scripts from `~/.config/blink/scripts` | run / show output |
| `settings`, `quit` | built-in commands | — |

Keys: **↑↓** (or ⌃N/⌃P) select · **↩** run · **⇧↩** reveal in Finder / force quit / `kill -9` · **⌘1–9** run row N ·
**Esc** clear, then close · **⌘,** settings.

`?`, `>`, `kill` (`k`) and `f` followed by a space turn into a chip in front of the query; ⌫ at the start removes it.
Typing just the prefix shows its entry first (Ask AI…, Apply Instruction…, Kill Process, Search Files); ↩ adds the space.

Blink learns from what you pick: choose Telegram after typing `tel` and it ranks first for `t`, `te` and `tel`
next time (apps, files, scripts, commands, settings panes). Picks fade with a two-week half-life; they're kept in
`~/Library/Application Support/Blink/picks.json`.

File search (`f`) is Blink's own index, not Spotlight: about 20k entries, rebuilt in the background when it's
over a minute old, skipping Library, hidden files, `node_modules`, build output, virtualenvs and app data (CapCut,
Wine bottles). Folders go 4 levels under home, the file folders all the way down. Every word you
type has to appear in the name (case and separators ignored, so `rezero` finds `Re.Zero`); folders, shallow
paths, recent files and the ones you open often rank first. `f` alone lists the usual places and newest downloads.

Processes owned by root or another user prompt for your admin password.
Restart / Shut Down / Log Out show the standard macOS confirmation; Empty Trash asks first.
Empty Trash, Eject and Toggle Dark Mode trigger a one-time macOS Automation permission prompt.

Calculator functions: `sqrt cbrt abs sin cos tan asin acos atan ln log log2 exp floor ceil round min max`,
constants `pi e tau`, `%` is modulo, `^` is power, implicit multiplication (`2pi`, `3(4+1)`).

## Scripts

Any executable in `~/.config/blink/scripts` (symlinks too) shows up as a result. Optional header comments
in the first 20 lines describe it (`#`, `//` or `--` comments):

```bash
#!/usr/bin/env bash
# blink: Watch movie                     ← title (default: the file name, "select-movie" → "Select movie")
# keywords: anime show episode           ← extra words it matches
# icon: play.rectangle.fill purple       ← SF Symbol and tile color (red orange yellow green mint teal cyan blue indigo purple pink brown gray)
# mode: output                           ← silent (default): run in the background · output: show what it prints, ↩ copies
```

Scripts run from your home folder with your login shell's `PATH`. The folder is rescanned each time the
panel opens, so new and edited scripts show up right away.

### Menus from scripts

`Blink --menu [-p prompt]` is a dmenu-compatible picker: options on stdin, the chosen line on stdout, exit 1
when dismissed (with no options it asks for text and prints what you typed). It shows in Blink's own panel,
so there's no app to launch. To point an existing dmenu script at it, shadow `dmenu` in a wrapper:

```bash
#!/usr/bin/env bash
# blink: Watch movie
dmenu() { "$HOME/Applications/Blink.app/Contents/MacOS/Blink" --menu "$@"; }
export -f dmenu
exec ~/scripts/select-movie-menu
```

When a script started from Blink asks for one menu after another, the panel stays up in between.

## AI (optional)

Runs locally through [llama.cpp](https://github.com/ggml-org/llama.cpp)'s `llama-server` (default), or through the Google AI Studio API (Settings → AI).

### Local

Needs `llama-server` running in router mode, with a preset named after the model (default `gemma4-12b`):

```sh
brew install llama.cpp
llama-server --models-preset ~/.config/llama.cpp/models.ini --models-max 1 --port 8080
```

- Typing `?` or a transform keyword starts loading the model in the background, so it's usually ready by the time you press ↩.
- In an answer: ↩ copies, esc goes back, ↑↓ scroll; typing edits the query again.
- Questions that need current information (latest versions, recent releases, events) make the model reply
  `SEARCH: <article> | <article>` instead of guessing; Blink then has Gemini read those Wikipedia articles and
  answer from them, listing the sources in the footer (~2–4 s). Local and Gemma models don't look things up
  (they pick outdated articles) and say the question needs current information instead.
  ⌘↩ on any `?` answer searches the web for the question; ⌘1/⌘2 open the sources.
- Transforms work on the selected text if Blink has Accessibility access (Settings → Selection): ↩ replaces
  the selection in place, ⇧↩ copies. Otherwise they use the clipboard (max 12,000 characters), as before.
- A copied image (screenshot) works with `explain`, `translate` and `summarize`.
- `> instruction` applies any instruction to the selected or copied text or image (`> make it a numbered list`).
- `fix` shows what changed: removed words struck through, added words highlighted.
- ⇥ on a finished answer asks a follow-up (“only in Downloads”, “shorter”); the new answer replaces the old one.
- ↑ in an empty search field lists earlier `?` answers (kept in `~/Library/Application Support/Blink/history.json`,
  cleared from Settings). Transforms aren't stored.
- When nothing matches, Blink offers to ask the AI or search the web with the engine picked in Settings
  (Startpage, Google, DuckDuckGo, Bing, Kagi, Ecosia, Brave, or a custom `…?q=%s` URL).
- Without llama-server the transform suggestions are hidden and `?` explains how to start it.
- Model and server: Settings → AI model, or `defaults write app.blink.launcher aiModel qwen3.5-2b` /
  `defaults write app.blink.launcher llamaHost http://127.0.0.1:8080`. Model names are the preset sections
  (`/v1/models`); an old Ollama-style name like `gemma4:12b` is migrated to `gemma4-12b` on launch.

Recommended server settings. The router flags can live in your shell rc, so a bare `llama-server` starts it:

```sh
export LLAMA_ARG_MODELS_PRESET="$HOME/.config/llama.cpp/models.ini"
export LLAMA_ARG_MODELS_MAX=1          # one model in RAM at a time
export LLAMA_ARG_PORT=8080
```

and the per-model settings go in the preset (models in `~/.local/share/llama.cpp/models`):

```ini
[*]
ctx-size = 8192                ; context is fixed per model; Blink's prompts fit in 8k
flash-attn = on
cache-type-k = q8_0
cache-type-v = q8_0
parallel = 1
sleep-idle-seconds = 120       ; give the RAM back 2 min after the last request

[gemma4-12b]
model = /Users/you/.local/share/llama.cpp/models/gemma4-12b/gemma4-12b-Q4_K_M.gguf
mmproj = /Users/you/.local/share/llama.cpp/models/gemma4-12b/mmproj-gemma4-12b-bf16.gguf   ; for images
model-draft = /Users/you/.local/share/llama.cpp/models/gemma4-12b/draft-gemma4-12b-assistant.gguf
spec-type = draft-mtp          ; ~30% faster generation with the assistant draft model
```

### Google AI Studio

Settings → AI → Google AI Studio, then paste an API key from [aistudio.google.com/apikey](https://aistudio.google.com/apikey)
(stored in the login Keychain). Defaults to `gemini-3.5-flash-lite` — typically under a second for a whole
answer or transform, versus 2–5 s for `gemma4-12b` on an M2 Pro, and no model load. `gemma-4-26b-a4b-it` is
also offered. Clipboard text and questions are sent to Google.

## Settings

⌘, in the launcher (or type `settings`): shortcut, default target currency, AI backend, model and API key, launch at login.
Also via `defaults write app.blink.launcher defaultCurrency EUR`.

## Debug

`build/Blink.app/Contents/MacOS/Blink --selftest` prints provider results and timings, then exits.
Add `--ai` to also exercise the model (cold vs. warmed-up latency, transforms, error path) and
`--snapshot <dir>` to render panel PNGs. `--selftest --memtest` drives the panel through typical use and
prints the memory footprint while shown and after hiding.

## Layout

```
Sources/BlinkCore/   pure logic, unit-tested: FuzzyMatcher, Calculator, CurrencyQuery, NumberFormat, ScriptHeader
Sources/Blink/
  UI/                LauncherPanel (NSPanel), LauncherController, ResultViews, SettingsWindow
  Providers/         AppProvider, ProcessProvider, ScriptProvider, Calculator/Currency/Command providers
  System/            Hotkey (Carbon), RatesStore, Settings, LoginItem, Icons, ScriptRunner, Menu (socket + CLI)
scripts/make-icon.swift   renders AppIcon.icns with AppKit + iconutil
```

Rates by [Exchange Rate API](https://www.exchangerate-api.com).

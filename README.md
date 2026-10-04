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
| `? jq select where key exists`, `? flush dns cache` | ask the local AI model (Ollama), answer streams in | copy (just the code if it's one block) |
| `fix`, `formal`, `casual`, `shorter`, `summarize`, `explain`, `translate`, `translate pl`, `tr de` | rewrite the **clipboard** text with the local model | copy result |
| `kill ` / `kill chrome` / `kill 1234` | running processes, heaviest first | quit / SIGTERM |
| `settings`, `quit` | built-in commands | — |

Keys: **↑↓** (or ⌃N/⌃P) select · **↩** run · **⌥↩** force quit / `kill -9` · **⌘1–9** run row N ·
**Esc** clear, then close · **⌘,** settings.

Processes owned by root or another user prompt for your admin password.
Restart / Shut Down / Log Out show the standard macOS confirmation; Empty Trash asks first.
Empty Trash, Eject and Toggle Dark Mode trigger a one-time macOS Automation permission prompt.

Calculator functions: `sqrt cbrt abs sin cos tan asin acos atan ln log log2 exp floor ceil round min max`,
constants `pi e tau`, `%` is modulo, `^` is power, implicit multiplication (`2pi`, `3(4+1)`).

## Local AI (optional)

Needs [Ollama](https://ollama.com) running locally with the model pulled:

```sh
brew install ollama && brew services start ollama
ollama pull gemma4:12b
```

- Typing `?` or a transform keyword starts loading the model in the background, so it's usually ready by the time you press ↩.
- In an answer: ↩ copies, esc goes back, ↑↓ scroll; typing edits the query again.
- Transforms work on the clipboard (max 12,000 characters) — no Accessibility permission needed.
- Without Ollama the transform suggestions are hidden and `?` explains how to start it.
- Model and server: Settings → AI model, or `defaults write app.blink.launcher aiModel qwen3.5:4b` /
  `defaults write app.blink.launcher ollamaHost http://127.0.0.1:11434`.

Recommended server settings (e.g. in your shell rc, or the launchd plist for `brew services`):

```sh
export OLLAMA_KEEP_ALIVE=2m            # give the RAM back 2 min after the last request
export OLLAMA_MAX_LOADED_MODELS=1
export OLLAMA_NUM_PARALLEL=1
export OLLAMA_CONTEXT_LENGTH=8192      # Blink requests 8k context; matching avoids reloads
export OLLAMA_FLASH_ATTENTION=1
export OLLAMA_KV_CACHE_TYPE=q8_0
```

## Settings

⌘, in the launcher (or type `settings`): shortcut, default target currency, AI model, launch at login.
Also via `defaults write app.blink.launcher defaultCurrency EUR`.

## Debug

`build/Blink.app/Contents/MacOS/Blink --selftest` prints provider results and timings, then exits.
Add `--ai` to also exercise the model (cold vs. warmed-up latency, transforms, error path) and
`--snapshot <dir>` to render panel PNGs. `--selftest --memtest` drives the panel through typical use and
prints the memory footprint while shown and after hiding.

## Layout

```
Sources/BlinkCore/   pure logic, unit-tested: FuzzyMatcher, Calculator, CurrencyQuery, NumberFormat
Sources/Blink/
  UI/                LauncherPanel (NSPanel), LauncherController, ResultViews, SettingsWindow
  Providers/         AppProvider, ProcessProvider, Calculator/Currency/Command providers
  System/            Hotkey (Carbon), RatesStore, Settings, LoginItem, Icons
scripts/make-icon.swift   renders AppIcon.icns with AppKit + iconutil
```

Rates by [Exchange Rate API](https://www.exchangerate-api.com).

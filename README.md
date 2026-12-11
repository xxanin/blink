# Blink

A small macOS launcher I use instead of Spotlight and Raycast. It opens apps, does quick math and
conversions, kills processes, finds files, runs your scripts, and can ask a local or Gemini model.

It's written in Swift and AppKit with no dependencies and builds with just the Command Line Tools.

<!-- screenshot -->

## Install

Download `Blink.zip` from [Releases](https://github.com/xxanin/blink/releases), unzip it and move `Blink.app` to
Applications. It isn't notarized, so macOS blocks the first launch: right-click it and choose Open, or run
`xattr -dr com.apple.quarantine /Applications/Blink.app`.

Or build it yourself:

```sh
xcode-select --install   # Command Line Tools, if you don't have them
make install             # builds and copies Blink.app to ~/Applications
```

`make run` builds and launches from `build/`, `make test` runs the tests, `make dist` makes `build/Blink.zip`,
`make uninstall` removes it.

Each build is signed ad hoc, so macOS forgets the Accessibility permission after every rebuild. To keep it, create
a self-signed code-signing certificate named "Blink Local" (Keychain Access > Certificate Assistant > Create a
Certificate, type Code Signing); `make` uses it when it exists.

Blink runs on macOS 13 and later. On macOS 26 and later it uses Liquid Glass, tuned to match Spotlight with a few
private Core Animation values; older systems get a plain blurred panel. Tested on macOS 27.

## Use

Press ⌥Space (change it in Settings) and type:

| Type | Gets you |
|---|---|
| `saf`, `term` | apps (it learns what you pick) |
| `(12+30)*2.5`, `sqrt(2)` | calculator |
| `100 usd to eur`, `€50` | currency |
| `5 km to mi`, `180cm in ft` | units |
| `tokyo time`, `3pm london` | time zones |
| `next friday`, `days until christmas`, `in 3 weeks` | dates |
| `github.com/x`, `localhost:3000` | open the address |
| `wifi`, `lock`, `dark mode` | System Settings panes and system commands |
| `k chrome` | kill a process |
| `f invoice` | find files and folders |
| `port 3000`, `port node` | what listens on a port; ↩ kills it |
| `define serendipity` | dictionary senses; ↩ reads the full entry, ⇧↩ opens Dictionary |
| `color` | pick a color from the screen, copied as hex |
| `ocr` | read the text in a copied screenshot (⌃⇧⌘4), on device |
| `? flush dns cache` | ask the AI |
| `fix`, `shorter`, `translate de` | rewrite the selected or copied text |

↩ runs or copies, ⇧↩ is the alternate action (reveal in Finder, force quit), ⌘ plus a digit picks that row,
Esc clears and then closes.

## Scripts

Executables in `~/.config/blink/scripts` show up as results. A few header comments describe them, all optional:

```bash
#!/usr/bin/env bash
# blink: Open project
# keywords: code repo editor
# icon: folder.fill blue
# mode: output        # show what it prints instead of running silently
```

`Blink --menu [-p prompt]` works like dmenu: options on stdin, the pick on stdout. To reuse a dmenu
script, override `dmenu` in a wrapper:

```bash
dmenu() { "$HOME/Applications/Blink.app/Contents/MacOS/Blink" --menu "$@"; }
export -f dmenu
exec ~/scripts/my-dmenu-script
```

## AI

The AI part is optional. Blink talks to llama.cpp's `llama-server` running in router mode, or to Google AI Studio
(add an API key in Settings; it's stored in the Keychain).

```sh
brew install llama.cpp
llama-server --models-preset ~/.config/llama.cpp/models.ini --port 8080
```

Blink uses the preset named in Settings (`gemma4-12b` by default). With Gemini, questions that need
current information are answered from Wikipedia articles, and the sources are listed under the answer.
Text transforms work on the selected text if you grant Accessibility access. Otherwise they use the clipboard.

## License

Copyright (c) 2026 xxanin. Licensed under [GPL-3.0-or-later](LICENSE).

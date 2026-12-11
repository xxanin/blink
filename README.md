# Blink

> **Note:** Blink is vibe-coded and made for my personal use. It's tailored to
> my own use cases and tested on exactly one machine (macOS 27). Feel free to
> try it or borrow from it

A small native macOS launcher that replaces Spotlight for me. It has mostly
only features I use daily and I made sure each feature works fast with no
delays (unlike Apple's spotlight...).

I specifically gave much attention to it being identical in terms of animations
and UI to apple spotlight (pre-SiriAI), therefore it uses a bit of Apple's
private APIs, which makes it kinda prone to being broken in the future but I
don't care.

![Blink](docs/screenshot.jpg)

## Install

With [Homebrew](https://brew.sh):

```sh
brew tap xxanin/tap
brew trust xxanin/tap
brew install --cask xxanin/tap/blink
```

Or download `Blink.zip` from [Releases](https://github.com/xxanin/blink/releases),
unzip it and move `Blink.app` to Applications. It isn't notarized, so macOS
blocks the first launch, you can remove a quarantine flag like this:

```sh
xattr -dr com.apple.quarantine /Applications/Blink.app
```

### From source

It needs Command Line Tools, so make sure you have it:

```sh
xcode-select --install
```

Then just:

```sh
git clone https://github.com/xxanin/blink
cd blink
make install
```

`make uninstall` to remove it.

## Use

Press Option+Space and use. Command+, opens a settings window with basic
configurations.

Executables in `~/.config/blink/scripts` show up as menu entries. The optional
AI part uses a local `llama-server` or a Google AI Studio key (set in
Settings).

## How it works

I aimed for speed, native look, no dependencies and no extra permissions.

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
  predictable, and a search takes a few milliseconds at most.
- **Processes (`k`) and ports (`port`).** Read straight from the kernel
  (sysctl, proc_pidinfo) instead of running `ps` or `lsof`, so they show up
  instantly. Enter quits, Shift+Enter force-quits.
- **System.** Settings panes open by URL, lock and restart use the same calls
  as the menu bar. Typed addresses like `github.com/x` or `localhost:3000` open
  directly.
- **Define, color, OCR.** All built-in macOS APIs: the system dictionary, the
  system color picker, and Vision on a screenshot you copied, fully on device.
- **AI (`?`).** A local `llama-server` or Gemini. Why Gemini? Cause that's what
  I had at a time, it is focused on a free tier, so for current info the model
  asks for Wikipedia articles, Blink fetches them, and the model answers from
  them with sources listed. I don't know if AI will persist at all here, I
  don't use it much, it's more of an experiment. `fix`, `shorter`, `translate
  de` and the like rewrite the selected text, or the clipboard if Accessibility
  isn't granted.
- **Scripts.** Instead of an extension API, any executable in
  `~/.config/blink/scripts` becomes a result, in any language. A few header
  comments set the title, keywords, icon and whether to show the output. `Blink
  --menu` behaves like dmenu (options on stdin, pick on stdout), so existing
  dmenu scripts work with a one-line wrapper.
- **Look.** The glass and animations were measured from Spotlight's live layers
  and matched, which is where the private APIs come in. The hotkey uses
  Carbon's hotkey API.

## License

[GPL-3.0-or-later](LICENSE)

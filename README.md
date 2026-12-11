# Blink

> **Note:** Blink is vibe-coded and made for my personal use. It's tailored to my own use cases and tested on
> exactly one machine (macOS 27). Feel free to try it or borrow from it, but expect rough edges.

A small native macOS launcher that replaces Spotlight for me: apps, math, units and currency, time zones, files,
processes, scripts and AI answers.

<!-- screenshot -->

## Install

Grab `Blink.zip` from [Releases](https://github.com/xxanin/blink/releases) and move `Blink.app` to Applications.
It isn't notarized, so open it the first time with right-click > Open.

To build it yourself (Command Line Tools are enough): `make install`.

## Use

Press ⌥Space and type: `saf`, `2+2`, `100 usd to eur`, `5 km to mi`, `tokyo time`, `f invoice`, `k chrome`,
`port 3000`, `define word`, `? some question`.

Executables in `~/.config/blink/scripts` show up as results. The optional AI part uses a local `llama-server` or a
Google AI Studio key (set in Settings).

## License

[GPL-3.0-or-later](LICENSE)

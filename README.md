<p align="center">
  <img src="docs/assets/icon.png" width="128" alt="VimAction app icon">
</p>

# VimAction

> [!IMPORTANT]
> **VimAction is being rebuilt, and `main` is missing features.** It moves and edits by sending the app's own keyboard shortcuts. Visual mode, `aw` and the quote and bracket objects don't work yet, and some edits go wrong at the edge of a line ([details](docs/KEYBINDINGS.md#what-the-shortcuts-cant-do)). Upstream's release has the full set, and the code removed here is in git history at commit `3924469`.

**System-wide Vim keybindings for macOS.** A menu bar app that brings modal editing — Normal and Visual modes, operators, text objects — to almost every place you type on your Mac: Notion, Slack, Apple Notes, Mail, Safari, and more. Free and open source.

This is a fork of [pilyang/vim-action](https://github.com/pilyang/vim-action), the original project. The fork is maintained separately and ships no prebuilt releases, so you build it yourself (see below).

[![CI](https://github.com/aaronhall/vim-action/actions/workflows/ci.yml/badge.svg)](https://github.com/aaronhall/vim-action/actions/workflows/ci.yml)
[![macOS 14+](https://img.shields.io/badge/macOS-14%2B-black)](#build-and-install-locally)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue)](LICENSE)

## Why

If you live in Vim, every Notion page and Slack message costs you a context switch back to arrow keys and the mouse. VimAction intercepts keys at the system level and replays your Vim muscle memory as native editing commands in whatever app has focus.

It is not a full Vim emulator. It is a curated subset of motions and edits — enough to cover most text navigation and everyday editing, chosen to work reliably across apps.

## Build and install locally

This fork publishes no releases, no Homebrew cask, and no Developer ID-signed or notarized builds. You build the app on your own Mac.

**Requirements.** The app runs on macOS 14 or later (its deployment target), but you cannot build it on that Mac. Building needs Xcode 26 or later, the first release with Swift 6.2, which the engine package requires (`swift-tools-version: 6.2`), and Xcode 26 requires a Mac running macOS Sequoia 15.6 or later. CI builds with Xcode 26.6 on macOS 26, and the fork's author uses Xcode 27.2. `xcodebuild` needs the full Xcode app selected, not only the Command Line Tools: `xcode-select -p` should print a path inside `Xcode.app`.

**Upstream's app has the same file name.** Upstream's build is also `VimAction.app`, so the steps below install this fork next to it, as `/Applications/VimAction Dev.app`. Don't copy a local build over `/Applications/VimAction.app`. Run only one of the two at a time, since both would intercept your keyboard; they share `~/.config/vim-action`. Turn on "Launch at login" in only one of them, or the next login starts both.

```sh
git clone https://github.com/aaronhall/vim-action.git
cd vim-action

# Build an ad-hoc signed Release build into ./build
xcodebuild build -project VimAction.xcodeproj -scheme VimAction \
  -configuration Release -destination 'platform=macOS' \
  -derivedDataPath build CODE_SIGN_IDENTITY=- CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO

# Install it. Quit any running VimAction first (menu bar icon → Quit VimAction) and remove
# the old dev copy: cp -R would otherwise merge into the existing bundle.
rm -rf '/Applications/VimAction Dev.app'
cp -R build/Build/Products/Release/VimAction.app '/Applications/VimAction Dev.app'
open '/Applications/VimAction Dev.app'
```

**Accessibility permission and rebuilds.** The app's bundle identifier is `dev.aaronhall.VimAction`. Upstream's build is a separate app with its own bundle identifier and its own Accessibility entry, so its grant does not carry over. An ad-hoc signed build has a different code identity every time you rebuild it, so macOS drops the Accessibility grant it gave the previous build: the menu bar icon shows the "not running" state, and the menu bar menu shows "⚠ Accessibility permission required" with a *Grant Permission…* item. If re-enabling the toggle in *System Settings → Privacy & Security → Accessibility* does not fix it, clear the stale entry:

```sh
tccutil reset Accessibility dev.aaronhall.VimAction
```

Then grant the permission again through the menu bar menu's *Grant Permission…* (or *Settings → General → Request Permission…*).

To keep the permission across rebuilds, sign your builds with a certificate of your own: see [Keeping the permission across rebuilds](CONTRIBUTING.md#keeping-the-permission-across-rebuilds).

The app does not update itself. To upgrade, quit the app, then pull, rebuild, and repeat the `rm -rf` and `cp -R` steps above.

## Getting started

1. **Launch VimAction.** It runs as a menu bar app — no Dock icon.
2. **Grant Accessibility permission.** The settings window opens on first launch; click *Request Permission…* (or use *Grant Permission…* in the menu bar menu) and enable VimAction under *System Settings → Privacy & Security → Accessibility*. The app detects the grant within a second — no restart needed.
3. **Press `Esc` in any text field** (or `Ctrl-[`) — you are in Normal mode. `i` puts you back in Insert.

VimAction starts in **Insert mode**: your typing is completely untouched until you explicitly press `Esc`. Unmapped `Cmd`/`Opt` shortcuts (Spotlight, Raycast, …) pass through *and* drop you back to Insert, so typing right after them just works.

The menu bar icon shows the current mode and state:

| Icon | Meaning |
|:----:|---------|
| <img src="docs/assets/menubar-insert.png" width="28" alt="Outlined square with an i"> | Insert — every key passes through unchanged |
| <img src="docs/assets/menubar-normal.png" width="28" alt="Filled square with an n"> | Normal — keys are interpreted as Vim commands |
| <img src="docs/assets/menubar-visual.png" width="28" alt="Filled square with a v"> <img src="docs/assets/menubar-visual-line.png" width="28" alt="Filled square with Vl"> | Visual / Visual Line |
| <img src="docs/assets/menubar-app-disabled.png" width="28" alt="Outlined square with a minus"> | Turned off for the app you are in — every key passes through (menu bar → "Disable for This App") |
| <img src="docs/assets/menubar-paused.png" width="28" alt="Slashed square"> | Interception paused (menu bar toggle) |
| <img src="docs/assets/menubar-inactive.png" width="28" alt="Dashed square"> | Not running — usually the Accessibility permission is missing |
| <img src="docs/assets/menubar-secure-input.png" width="28" alt="Square with a lock"> | Secure input active while the tap is down — keys aren't reaching VimAction |

If anything ever misbehaves, **`Ctrl-Option-Cmd-Esc` is the kill switch** — it turns interception off instantly. The menu bar toggle re-enables it.

## Keybindings

Visual mode, `aw` and the quote and bracket objects are being rebuilt and don't work on `main` yet; the rest does, in the fields your app's keyboard shortcuts can edit:

| Keys | What they do |
|------|--------------|
| `h j k l` · `w b e` · `0 ^ $` · `gg G` | Motions — all accept counts (`3w`) |
| `i a I A o O` | Enter Insert mode |
| `x` · `s` `S` · `D` `C` `Y` · `p P` · `u` · `Ctrl-r` | Delete, substitute, change, yank, paste, undo, redo |
| `d` `c` `y` + motion / text object | Operators — `dw`, `3dd`, `diw`, `dG`, … |
| `v` / `V` | Visual / Visual Line selection (not yet) |
| `Ctrl-d` `Ctrl-u` / `Ctrl-f` `Ctrl-b` | Scroll half / full page |
| `Esc` or `Ctrl-[` | Back to Normal mode |

The full vocabulary — including what is planned and what is deliberately out of scope — lives in **[docs/KEYBINDINGS.md](docs/KEYBINDINGS.md)**.

## Per-app configuration

Configuration is plain YAML in **`~/.config/vim-action/`** — `config.yaml` is seeded with commented defaults on first launch, and never overwritten after that. The file is yours (dotfiles-friendly).

`config.yaml` is a per-app on/off map. Terminals (Terminal, iTerm2, Ghostty) and editors with their own Vim plugins (VS Code, Cursor, Windsurf) are **off by default**: double interpretation breaks both sides.

The menu bar menu covers the common flows without hand-editing: toggle VimAction for the frontmost app, copy its bundle id, open `config.yaml`, and **Reload Config** to apply your edits without restarting.

The format and how errors are handled are documented in **[docs/CONFIGURATION.md](docs/CONFIGURATION.md)**.

## Privacy & safety

An app that intercepts every keystroke has to earn trust. VimAction is built accordingly:

- **Accessibility permission only.** Input Monitoring is never requested.
- **Keystrokes never leave your Mac.** No telemetry, no analytics, and the app makes no network requests.
- **Secure-input aware.** When macOS engages Secure Input (password fields), keys stop reaching VimAction, so nothing is intercepted.
- **Hard kill switch.** `Ctrl-Option-Cmd-Esc` runs on its own event tap and dedicated thread, so it works even if the app stalls.
- **Open source and auditable.** MIT-licensed, and you build it from source yourself.

## How it works

Keys enter through a single `CGEventTap` and are normalized into layout-independent key values. A pure Swift mode engine ([`Packages/VimActionCore`](Packages/VimActionCore), no macOS dependency) interprets them into abstract Vim actions — it knows nothing about how they execute. Each action is then carried out in the focused app by sending its own keyboard shortcuts (selecting with Shift and the arrows, then cutting or copying), without reading the text.

## Development

```sh
# Engine tests — pure Swift, no macOS APIs needed
swift test --package-path Packages/VimActionCore

# App unit tests
xcodebuild test -project VimAction.xcodeproj -scheme VimAction \
  -destination 'platform=macOS' -only-testing:VimActionTests

# Build (CI-equivalent, unsigned)
xcodebuild build -project VimAction.xcodeproj -scheme VimAction \
  -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO
```

```
VimAction/               # App: menu bar, event tap, safety features, settings UI
Packages/VimActionCore/  # Pure Swift engine + config layer (swift test, no macOS)
VimActionTests/          # App unit tests
docs/                    # User documentation (keybinding vocabulary)
```

Bug reports and feature requests are welcome in [Issues](https://github.com/aaronhall/vim-action/issues); for pull requests, please open an issue first — [CONTRIBUTING.md](CONTRIBUTING.md) explains the workflow. VimAction is maintained by a solo developer working with an AI coding agent (Claude Code); a human reviews, tests, and decides everything that ships.

## Related projects

If VimAction isn't quite what you need, these explore the same idea:

- [kindaVim](https://kindavim.app) — a polished app that brings Vim moves to macOS system-wide.
- [SketchyVim](https://github.com/FelixKratz/SketchyVim) — an open-source project adding Vim moves and modes to macOS text fields.

## Acknowledgements

VimAction owes its vocabulary — and its reason to exist — to [Vim](https://www.vim.org) and [Neovim](https://neovim.io). It also builds on open source: [Yams](https://github.com/jpsim/Yams) parses configuration.

This fork exists thanks to [pilyang/vim-action](https://github.com/pilyang/vim-action): the engine, the app, and the docs started there.

## License

[MIT](LICENSE)

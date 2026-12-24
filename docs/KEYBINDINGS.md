# VimAction Keybindings

System-wide Vim keybindings for macOS. This document is the reference for the keys VimAction supports and what is planned — it describes the *vocabulary* (which keys mean what), not the implementation, and not the implementation order.

> **VimAction is being rebuilt.** `main` carries commands out by sending the app's own keyboard shortcuts, without reading the text. Visual mode, `aw` and the quote and bracket objects don't work yet, and some edits go wrong at the edge of a line: see [What the shortcuts can't do](#what-the-shortcuts-cant-do).

> **Status legend**
>
> | Mark | Meaning |
> |:----:|---------|
> | ✅ | Works on `main` |
> | 🚧 | Only part of the entry works — see Notes |
> | 📅 | Planned |
> | ❌ | Not planned |

## Modes at a Glance

VimAction starts in **Insert mode** — your normal typing is untouched until you explicitly enter Normal mode. `Ctrl-[` is a full alias for `Esc` everywhere.

| From | Key | To | Status | Notes |
|------|-----|----|:------:|-------|
| Insert | `Esc` | Normal | ✅ | |
| Normal | `i` `a` `I` `A` `o` `O` | Insert | ✅ | See [Normal Mode](#normal-mode) |
| Normal | `v` / `V` | Visual (char / line) | 📅 | You stay in Normal mode |
| Visual | `Esc` | Normal | 📅 | Clears the selection |
| Visual | `v` / `V` (same kind again) | Normal | 📅 | |
| Normal / Visual | *modifier shortcut* (e.g. `Cmd+Space`) | Insert | ✅ | Unmapped `Cmd`/`Opt` shortcuts pass through **and** escape to Insert, so typing right after Spotlight/Raycast just works. Configurable. |
| Insert | `jk` | Normal | ❌ | Explored, deferred indefinitely |

## Insert Mode

Insert mode is transparent: every key passes through to the app unchanged, except `Esc` (and `Ctrl-[`) which enters Normal mode.

## Normal Mode

**Outside a text field** (a file list, a web page), only motions and scrolling are sent. Edits, paste, undo, redo and `o` / `O` do nothing, because a shortcut meant for text could delete or undo something else there. `0`, `^`, `$`, `I` and `A` do nothing either, because their shortcuts go back and forward in a browser. The same applies while VimAction can't tell what has the focus, just after switching apps. The other motions are still keyboard shortcuts, so they can mean something else outside text: in Finder, `gg` and `G` send `Cmd-↑` / `Cmd-↓`, which open the parent folder and the selected item.

### Motions

Motions move the cursor. Every motion accepts a `[count]` prefix (`3w` = three words forward; counts are capped at 1,000).

| Key | Motion | Status | Notes |
|-----|--------|:------:|-------|
| `h` `j` `k` `l` | Left / down / up / right | ✅ | |
| `w` / `b` / `e` | Word forward / back / to word end | ✅ | |
| `0` / `^` / `$` | Line start / first non-blank / line end | ✅ | A `0` typed after count digits is part of the count (`10j`) |
| `gg` / `G` | Document start / end | ✅ | Counts are ignored — `3gg` does **not** jump to line 3 |
| `f` `F` `t` `T` | Find character in line | ❌ | Not in the v1 vocabulary or the backlog |

### Actions

| Key | Action | Status | Notes |
|-----|--------|:------:|-------|
| `i` `a` `I` `A` | Insert before / after the cursor, at the line start / end | ✅ | |
| `o` / `O` | Open a line below / above | ✅ | Sends `Shift-Return`, since a plain `Return` sends the message in many apps. Does nothing in a single-line field |
| `x` | Delete character(s) under cursor | ✅ | `3x` deletes 3 characters as one edit |
| `s` / `S` | Substitute character(s) / line(s) | ✅ | Shorthand for `cl` / `cc`; both finish in Insert mode. Counts are valid — `3s` substitutes 3 characters, `3S` 3 lines |
| `D` / `C` / `Y` | Delete / change / yank to end of line | ✅ | Shorthand for `d$` / `c$` / `y$`; `C` finishes in Insert mode. A count (`3D`, `3C`, `3Y`) is invalid — Vim's multi-line meaning is not supported. `Y` follows Neovim (`y$`), not Vim's `yy` |
| `p` / `P` | Paste after / before | ✅ | Uses the system clipboard; `3p` pastes 3 copies. What VimAction deleted or yanked as lines pastes as lines; other text pastes as lines if it ends with a newline |
| `u` | Undo | ✅ | Delegates to the app's native undo; `3u` undoes 3 times |
| `Ctrl-r` | Redo | ✅ | Delegates to the app's native redo |
| `Ctrl-d` / `Ctrl-u` | Scroll half page down / up | ✅ | Moves the cursor 15 lines. Scroll counts are capped at 33 |
| `Ctrl-f` / `Ctrl-b` | Scroll full page down / up | ✅ | Moves the cursor 30 lines. Scroll counts are capped at 33 |
| `Ctrl-e` / `Ctrl-y` | Scroll line down / up | 📅 | |

### Operators — the composable grammar

Operators (`d` delete, `c` change, `y` yank) don't act alone; they combine with a *target*:

    [count] operator [count] (motion | text object | doubled key)

Reading a few examples:

| You type | Meaning |
|----------|---------|
| `dw` | Delete to the next word |
| `d3w` / `3dw` / `2d3w` | Delete 3 (or 2×3 = 6) words — counts multiply |
| `dd` / `3dd` | Delete line(s) — doubling the operator targets whole lines |
| `diw` | Delete inner word (cursor can be anywhere in the word) |
| `ci"` | Change inside the surrounding `"…"` quotes, then enter Insert (📅 planned) |
| `dgg` / `dG` | Delete whole lines from the cursor to the document start / end |

An invalid sequence (e.g. `dq`) is discarded silently, like in Vim. `c` enters Insert mode once the change has worked (`cc`, `c$`, `ciw`, `s`, `S`, …). If it didn't, for example `ci"` on a line without quotes, you are in Normal mode, so what you type next doesn't end up in the text. The same goes for the other commands that end in Insert, except plain `i`, and for entering Visual mode.

> **Clipboard warning.** Delete and change (`x`, `s`, `S`, `D`, `C`, `d…`, `c…`, and their Visual-mode forms) cut through the **system clipboard** — the removed text overwrites whatever you had copied. This is by design: the clipboard acts as Vim's unnamed register, so `p` pastes what you last deleted.

#### Operator × Target support matrix

Each cell answers: can this operator take this target?

| Target ↓ / Operator → | `d` delete | `c` change | `y` yank |
|---|:---:|:---:|:---:|
| `w` `b` `e` (word motions) | ✅ | ✅ | ✅ |
| `h` `l` `0` `^` `$` (character motions) | ✅ | ✅ | ✅ |
| `j` `k` (whole lines, relative) | ✅ | ✅ | ✅ |
| `gg` `G` (whole lines, to document start/end) | ✅ | ✅ | ✅ |
| Doubled key `dd` `cc` `yy` (whole lines) | ✅ | ✅ | ✅ |
| `iw` (inner word) | ✅ | ✅ | ✅ |
| `aw` (a word) | 📅 | 📅 | 📅 |
| `i"` `i'` `` i` `` / `a…` (quote text objects) | 📅 | 📅 | 📅 |
| `i(` `i[` `i{` `i<` / `a…` (pair text objects) | 📅 | 📅 | 📅 |

**Count rules** (per row):

- `$` as a target: a count makes the command do nothing (`d3$`), since reaching the lines below isn't supported.
- Motions: counts multiply — `2d3w` deletes 6 words.
- `gg` / `G` targets: any count makes the command invalid (absolute line targets like Vim's `d3G` are not supported).
- Text objects: counts are not accepted (`d2iw` is invalid).

**Note on `cw`:** as in Vim, `cw` is special-cased — it changes to the *end* of the word under the cursor (like `ce`), not to where `dw` would delete. Unlike Vim, on whitespace it changes through the end of the next word.

#### Text object keys

Text objects come after an operator plus `i` (inner) or `a` (around):

| Key | Object | Status | Notes |
|-----|--------|:------:|-------|
| `w` | Word | 🚧 | `iw` only; `aw` is planned |
| `"` `'` `` ` `` | Quoted string | 📅 | |
| `(` `)` `b` | Parentheses | 📅 | Opening, closing, and alias keys are equivalent |
| `[` `]` | Brackets | 📅 | |
| `{` `}` `B` | Braces | 📅 | |
| `<` `>` | Angle brackets | 📅 | |

The engine already reads every key in this table; `aw` and the quote and bracket objects do nothing in an app.

## Visual Mode (char & line)

**Not on `main` yet:** `v` and `V` leave you in Normal mode. This is how it will behave.

Enter with `v` (character-wise) or `V` (line-wise) from Normal mode. Motions extend the selection instead of moving the cursor; operators act on the selection immediately — there is no operator-pending state, so a leading count before an operator is simply ignored (`3d` deletes the selection).

| Key | Action | Status | Notes |
|-----|--------|:------:|-------|
| *(any motion)* | Extend selection | 📅 | Same motion set and counts as Normal mode |
| `v` / `V` | Switch char ↔ line, or exit if already in that kind | 📅 | The selection anchor is kept when switching |
| `d` / `x` | Delete selection → Normal | 📅 | |
| `c` | Change selection → Insert | 📅 | |
| `s` | Change selection → Insert | 📅 | Same as `c` |
| `S` | Change the selected **lines** → Insert | 📅 | In character-wise Visual the selection expands to whole lines first, like pressing `V` then `c` |
| `y` | Yank selection → Normal | 📅 | The selection highlight is cleared, like in Vim |
| `Esc` | Clear selection → Normal | 📅 | |

Text objects (`iw`, `i(`, …) are not available in Visual mode.

## What the shortcuts can't do

VimAction doesn't read the text, so it can't see where the cursor is. These follow from that:

- **Line edges.** `x`, `s` or `dl` at the end of a line takes the newline and joins the next line; `dh` at the start of a line does the same with the line above. `dw` on the last word of a line takes the newline too.
- **The wrong line.** With the cursor after the last character of a line, which is where `Esc` leaves it when you were typing there, `a` goes to the start of the next line, and `p` of characters pastes there. On an empty or blank line, `^` and `I` go to the next line's first word, and `I` starts typing there. `d^` or `c^` on an empty line deletes the newline.
- **Words.** `diw` with the cursor on a space or punctuation mark takes the next word. `dw` or `yw` inside the last word of the text takes that word from its start, including the letters before the cursor.
- **Nothing to select.** `D` at the end of a line, or `dw` at the start of the last word of the text, selects nothing. Some apps then cut the whole line. `Y`, `y$` or `yw` with nothing to select also moves the cursor one character left.
- **First and last line.** `dk` on the first line and `dj` on the last still delete a line. `dgg` on the last line leaves that line, and `dG` leaves an empty one.
- **Pasting the last line.** A line copied from the very end of the text has no newline, so `p` or `P` joins it to the line you paste it on. On the last line, `p` pastes whole lines above it.
- **Wrapped text.** A "line" is a line on screen, so in wrapped text `dd` takes one row of a paragraph.
- **Switching apps.** If another app comes to the front while a long command is still being sent, VimAction sends nothing more, so what it had selected stays selected in the first app. A panel that takes the keys without switching apps, such as Spotlight, isn't noticed.
- **Keys the app treats differently.** An app that gives an arrow shortcut another meaning gets that meaning.

## Planned — v2+ backlog

These are backlog candidates. They are **not** commitments with a timeline, but you can expect them to be considered after v1:

- **Search** — `/`, `?`, `n`, `N` (where the host app exposes the needed accessibility queries).
- **Marks** — `m{a-z}`, backtick / `'` jumps.
- **Registers** — `"a`–`"z`. Until then, the system clipboard is the only register.
- **Macros** — `q` / `@`.

## Not Planned

Explicitly out of scope (deliberate decisions, not oversights):

- **Ex commands** (`:w`, `:q`, `:%s/…/…`) — VimAction is a modal layer over existing apps, not a text editor.
- **Buffers, split windows, `.vimrc` parsing** — same reason: VimAction is not a full Vim emulator.
- **`f` / `F` / `t` / `T`** — not part of the curated vocabulary.
- **`jk` escape mapping** — explored and deferred indefinitely.

# VimAction Configuration

VimAction is configured with plain YAML in **`~/.config/vim-action/`**. On first launch the app seeds that directory with a commented `config.yaml`; after that the file is yours — VimAction never overwrites it, so the directory is safe to manage as dotfiles.

    ~/.config/vim-action/
    └── config.yaml            # per-app on/off

Edits are applied with **Reload Config** in the menu bar menu — no restart needed. If a reload fails, VimAction keeps the last valid configuration and tells you what went wrong (an alert on reload, a status line in the menu, and the *Apps* tab of the settings window).

VimAction reads only `config.yaml`. It ignores anything else in the directory, and doesn't change or delete it.

## `config.yaml` — per-app on/off

A single map from bundle id to `true`/`false`:

```yaml
apps:
  com.mitchellh.ghostty: false      # terminals interpret keys themselves
  com.microsoft.VSCode: false       # editors usually have a Vim extension
```

- **Apps not listed are on.** You only list apps you want off (or explicitly back on).
- The seeded file ships with terminals (Terminal, iTerm2, Ghostty) and Vim-extension editors (VS Code, Cursor, Windsurf) turned off — double interpretation breaks both sides.
- To find an app's bundle id: focus the app and use **Copy Bundle ID** in the VimAction menu, or run `osascript -e 'id of app "Slack"'`.
- The menu bar's **Disable for This App** toggle edits this file for you as a minimal single-line change — your comments and formatting are preserved.

## How errors are handled

Configuration mistakes never take the whole Vim layer down — the rules are:

- **Unknown things are ignored per entry, with a warning**: an unknown field, or an app set to something other than `true`/`false`, drops just that entry, never the file.
- **A file that fails to parse counts as absent**, and the error is shown. One easy way to trigger this by hand: a *duplicate key* in a map (the same app listed twice in `apps:`) fails that whole file — every app you turned off would come back on, so VimAction surfaces the error instead of continuing silently.
- **On reload, errors keep the last valid configuration** — a bad edit never downgrades a running setup.

Warnings and errors are visible in the settings window (*Apps* tab) and in the menu bar status line.

## File ownership and seeding

Seeding only creates `config.yaml` when it is **missing**; an existing file is never touched, no matter its content. The one exception is the menu bar per-app toggle, which makes a single-line edit to it.

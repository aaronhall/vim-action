# AGENTS.md

Guidance for coding agents (and humans) working in this repository.

# VimAction

A macOS menu bar background app that adds system-wide Vim key bindings (Swift/SwiftUI, Xcode).

This repo is a fork of upstream VimAction (pilyang/vim-action). The fork does not ship releases:
it is built and installed locally on a Mac with Xcode (see [Local build and install](#local-build-and-install)).

## Conventions

- **All text in this repo going forward is English**: code comments, test names, log messages,
  docs, commit messages, PRs and issues. Much of the existing source (comments, test names, log
  messages) is still Korean; leave it for a dedicated translation pass, and write anything new or
  rewritten in English.
- Commit messages: English `type(scope): subject`, all lowercase (`feat`, `fix`, `docs`, `chore`,
  ...). Older history uses uppercase `FEAT(...)` with Korean text; don't copy that style.
- PR titles and bodies are English.
- No release tags. Releases are intentionally off in this fork: the upstream release workflow is
  parked at `.github/disabled-workflows/release.yml`, and what the fork needs before shipping its
  own builds is tracked in aaronhall/vim-action#17 (background in #2 and #3).
- Upstream's project skills (architecture, decisions, plans) are parked untranslated in
  `upstream-skills/` and are not loaded; don't rely on them. #8 decides their fate.

## Common commands

```bash
# Engine (pure Swift) tests: the fastest feedback loop
swift test --package-path Packages/VimActionCore

# A single engine test
swift test --package-path Packages/VimActionCore --filter <TestClassOrMethodName>

# App unit tests (excludes the UI tests)
xcodebuild test -project VimAction.xcodeproj -scheme VimAction \
  -destination 'platform=macOS' -only-testing:VimActionTests

# App build only (same as CI: compile check without signing)
xcodebuild build -project VimAction.xcodeproj -scheme VimAction \
  -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO

# Watch the app's logs while dogfooding. `.debug` messages aren't kept in the log store, so
# `log show` can't see them; and zsh shadows `log` with a builtin, so use the absolute path.
/usr/bin/log stream --level debug --predicate 'subsystem == "dev.aaronhall.VimAction"'
```

CI (GitHub Actions, `.github/workflows/ci.yml`) runs on every PR and every push to `main`: the
engine tests, the app build, and the app build at the macOS 14.0 deployment floor.

**The app build has a zero-warning baseline.** If a change introduces a warning, fix it there and
then.

## Local build and install

The bundle ID is `dev.aaronhall.VimAction`. The Sparkle updater is never started in this fork:
one switch, `AppUpdater.isEnabledInThisBuild` in `VimAction/AppUpdater.swift`, keeps it off, and
all update UI is hidden while it is off.

```bash
# Release build, ad-hoc signed (no Developer ID needed). build/ is gitignored.
xcodebuild build -project VimAction.xcodeproj -scheme VimAction -configuration Release \
  -destination 'platform=macOS' -derivedDataPath build

# Quit the running VimAction first, then replace the installed copy
rm -rf /Applications/VimAction.app
ditto build/Build/Products/Release/VimAction.app /Applications/VimAction.app
```

Ad-hoc signed builds lose their Accessibility grant on every rebuild; see the next section for
the recovery.

Xcode versions: CI pins Xcode 26.6; the author currently builds with Xcode 27.2. Under Xcode 27
the test target has some pre-existing warnings; they are not a regression. The app target stays at
zero.

## Accessibility (TCC) permission

The app asks for **Accessibility only** at runtime through TCC (no Input Monitoring; App Sandbox
is off).

With an ad-hoc signed build, **every rebuild changes the code signature's hash (cdhash), which
invalidates the existing TCC grant.** The checkbox in System Settings can still look on, but it
belongs to the old build, so `AXIsProcessTrusted()` returns false (the menu bar glyph shows
`square.dashed`). To recover:

```bash
# Reset the stale TCC entry, then launch the app and grant access to the current build
# in System Settings
tccutil reset Accessibility dev.aaronhall.VimAction
```

Once access is granted, the app's one-second poll notices it and installs the event tap without a
restart.

## Architecture big picture

Key input enters through exactly one `CGEventTap` → `KeyTranslator` normalizes each `CGEvent` into
a `Key` → the pure-Swift **mode engine** (`VimEngine` in `Packages/VimActionCore`, no macOS
dependencies) interprets `Key`s into abstract `VimAction`s → a **strategy dispatcher** chooses, per
app and element, between Accessibility execution (`AXUIElement`) and Keyboard execution
(synthetic events) → all output goes through a single `ActionExecutor`, which stamps synthetic
events with a re-entry marker so the tap doesn't process its own output in an infinite loop.

Core invariant: interpretation (the engine) and execution (the adapters) are separate; the engine
knows nothing about how actions are carried out. Engine logic is tested with `swift test`, without
macOS.

## Writing tests

**Injection seams.** For synthetic output, inject a collector into `ActionExecutor(postEvent:)`
and assert on key codes, flags and the marker (creating a `CGEvent` doesn't need TCC, so this runs
headless). For the config layer, inject in-memory implementations of `ConfigLoader.FileSystem` and
`ConfigSeeder.FileSystem`. **No test may touch the real `~/.config`.**

**Defaults change under XCTest.** The execution sinks and `FrontmostAppGate` are swapped for
harmless versions when running under XCTest. Without that, tests would inject real arrow keys into
the machine, or the gate would read the real frontmost app: running `xcodebuild test` from Ghostty
(which the bundled config turns VimAction off for) switches the gate on and flips every key-handling
decision test to a false pass. Tests that check behavior must inject their own sinks and gate
through `init`.

**Assertion pitfall: `defaults.bool(forKey:)` returns `false` for a key that was never set.** When
asserting persistence, check `object(forKey:) != nil` first; otherwise the test still passes with
the persistence code deleted (upstream once found four tests in this state). For the same reason,
when asserting that a file is *not* overwritten, assert whether the **write seam was called**, not
the file's content: a regression that rewrites the same bytes passes a content comparison.

## Swift 6 language mode: three remaining sites

The app compiles in Swift 5 mode. Under strict concurrency checking, the only app-source
violations are (re-checked with Xcode 27.2):

- `AccessibilityPermissionMonitor.swift`: references `kAXTrustedCheckOptionPrompt`, a global `var`.
- `EventTapController.swift`: sends a non-`Sendable` `CGEvent` across a concurrency boundary
  (with a suggestion to import CoreGraphics `@preconcurrency`).
- `ModeIndicatorPanel.swift`: the fade-out `completionHandler` (a `Sendable` closure) touches the
  main-actor-isolated `alphaValue` and `orderOut`.

To re-check, don't override `SWIFT_VERSION=6.0`: a command-line setting also compiles the Yams
package dependency in Swift 6 mode, and the build stops on Yams errors before it reaches the app.
Instead keep Swift 5 mode and pass `SWIFT_STRICT_CONCURRENCY=complete` on the command line (not in
the pbxproj, so there is nothing to revert); the same problems surface as warnings and the build
completes. `clean` is required, since an incremental build skips compilation and shows zero
warnings:

```bash
xcodebuild clean build -project VimAction.xcodeproj -scheme VimAction \
  -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO SWIFT_STRICT_CONCURRENCY=complete \
  2>&1 | grep "warning:" | grep "$PWD/VimAction/" | sort -u
```

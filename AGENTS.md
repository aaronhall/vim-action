# VimAction

Guidance for coding agents working in this repository. This file is self-contained:
`CONTRIBUTING.md` is written for human contributors and isn't agent guidance.

A macOS menu bar background app that adds system-wide Vim key bindings (Swift/SwiftUI, Xcode).

**The editing code is being rebuilt, so `main` can't edit text yet** (aaronhall/vim-action#29).

This repo is a fork of upstream VimAction (pilyang/vim-action). The fork does not ship releases:
it is built and installed locally on a Mac with Xcode (see [Local build and install](#local-build-and-install)).

## Conventions

- **All text in this repo going forward is English**: code comments, test names, log messages,
  docs, commit messages, PRs and issues. Much of the existing source (comments, test names, log
  messages) is still Korean; leave it for a dedicated translation pass, and write anything new or
  rewritten in English.
- Commit messages: English conventional commits, `type(scope): subject` (`feat`, `fix`, `docs`,
  `chore`, ...). Older history uses uppercase `FEAT(...)` with Korean text; don't copy that style.
- PR titles and bodies are English.
- Docs move with the code: a change to the Vim vocabulary (motions, operators, text objects)
  updates `docs/KEYBINDINGS.md` and `README.md`; a configuration change updates
  `docs/CONFIGURATION.md`.
- Before adding a keybinding, check `docs/KEYBINDINGS.md`: it lists the target vocabulary, what is
  planned, and what is deliberately not planned.
- No release tags. Releases are intentionally off in this fork: the upstream release workflow is
  parked at `.github/disabled-workflows/release.yml`, and what the fork needs before shipping its
  own builds is tracked in aaronhall/vim-action#17 (background in aaronhall/vim-action#2 and
  aaronhall/vim-action#3).
- Upstream's project skills (architecture, decisions, plans) are parked in `upstream-skills/` and
  are not loaded. Don't follow their workflow rules (aaronhall/vim-action#8 decides their fate).
  Their reference files are still useful background, but they describe upstream's app, including
  code this repo has removed; see [Architecture big picture](#architecture-big-picture).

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
engine tests, the app build, and the app build at the macOS 14.0 deployment floor. **CI does not
run the app unit tests**, so run them locally before opening a PR.

**The app build has a zero-warning baseline.** If a change introduces a warning, fix it there and
then.

## Local build and install

**Never overwrite `/Applications/VimAction.app`.** That is where upstream's release
(`dev.pilyang.VimAction`) lives, and the user may rely on it daily. Local builds go next to it, as
`/Applications/VimAction Dev.app`.

**Ask the user before installing, before quitting a running copy, and before running
`tccutil reset`.** Replacing the dev build or resetting TCC can cost its Accessibility access, which
only a human can re-grant in System Settings.

The bundle ID is `dev.aaronhall.VimAction`. The app has no updater.

```bash
# Release build. build/ is gitignored.
xcodebuild build -project VimAction.xcodeproj -scheme VimAction -configuration Release \
  -destination 'platform=macOS' -derivedDataPath build \
  CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO \
  CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="VimAction Local Signing"

# Run only one VimAction at a time, since both would intercept the keyboard, and turn on "Launch at
# login" in only one of them. Quit the dev build and the upstream release by path: the two share a
# process name, so `pkill -x` can't tell them apart.
pkill -f '/Applications/VimAction Dev\.app/Contents/MacOS/'
pkill -f '/Applications/VimAction\.app/Contents/MacOS/'

# Replace the dev build only, and launch it
rm -rf '/Applications/VimAction Dev.app'
ditto build/Build/Products/Release/VimAction.app '/Applications/VimAction Dev.app'
open '/Applications/VimAction Dev.app'
```

To go back to the upstream release, quit the dev build and open `/Applications/VimAction.app`. Both
read and write the same `~/.config/vim-action`. Turn on "Launch at login" in only one of the two,
or the next login starts both.

The overrides apply only to the command they're typed on, so CI and fresh clones need no
certificate:

- `CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO` leaves out `get-task-allow`, so a debugger can't attach
  to the installed app.
- The last line signs with a stable identity, which is what keeps the Accessibility grant across
  rebuilds. Without the certificate, leave that line off to build ad-hoc.

### One-time setup: a stable signing identity

**Ask the user first; creating the certificate is theirs to do or approve.** In Keychain Access,
choose Keychain Access > Certificate Assistant > Create a Certificate, name it
`VimAction Local Signing`, keep the identity type "Self-Signed Root", and set the certificate type
to "Code Signing". No Apple ID or developer account is involved. It expires after a year unless a
longer validity is set under "Let me override defaults". The first build that uses it asks
for access to the private key; choose "Always Allow", so later builds don't stop on that prompt.
From then on, any program running as that user can sign with the certificate, including one that
poses as VimAction to inherit its Accessibility grant, so keep the certificate on this Mac only.

The first install signed this way needs one last grant: reset the old entry (next section), launch
the app and have the user grant access. Later builds signed with the same certificate keep it.
Making a new certificate, even with the same name, loses the grant again.

Xcode versions: CI pins Xcode 26.6. Newer local Xcode is fine: under Xcode 27 the test target
shows some pre-existing warnings, which are not a regression. The app target stays at zero.

## Accessibility (TCC) permission

The app asks for **Accessibility only** at runtime through TCC (no Input Monitoring; App Sandbox
is off).

A build signed with the [stable identity](#one-time-setup-a-stable-signing-identity) keeps its grant
across rebuilds. With an ad-hoc signed build, **every rebuild changes the code signature's hash
(cdhash), which invalidates the existing TCC grant.** The checkbox in System Settings can still look
on, but it belongs to the old build, so `AXIsProcessTrusted()` returns false (the menu bar glyph
shows `square.dashed`). To recover:

```bash
# Ask the user first. Reset the stale TCC entry, then launch the app and have the user grant
# access to the current build in System Settings.
tccutil reset Accessibility dev.aaronhall.VimAction
```

Once access is granted, the app's one-second poll notices it and installs the event tap without a
restart.

## Architecture big picture

Key input enters through exactly one `CGEventTap` (`EventTapController`) → `KeyTranslator`
normalizes each `CGEvent` into a `Key` → `KeySequencer` holds it if an action is running, and
otherwise passes it to the **mode engine** (`VimEngine`), which turns each complete command into
exactly one abstract `VimAction`, with its count → the controller hands it, with a `FocusTarget`
(what has the focus), to an injected executor (`ActionPerforming`) → the executor returns one
`ActionOutcome` → the controller passes that back to the sequencer. The sequencer and the engine are
pure Swift in `Packages/VimActionCore`, without macOS dependencies.

**The mode changes only when the outcome arrives.** A command that ends in Insert or Visual enters
it only on `done`; otherwise the engine goes to Normal, and an edit that didn't happen can't turn
the next keys into text. (A failed switch between the two kinds of Visual keeps the current kind.)
Plain `i` and `Esc` from Insert need no action, so they switch at once.

**Keys typed while an action runs are held, and nothing may overtake them.** After the outcome they go
through the engine in order, and plain typing is sent on to the app through `ActionExecutor`. A sent
event takes longer than a key the tap lets through, so after an action, and after sending keys, the
controller also posts a **fence**: a marked event that does nothing. New keys stay held until it comes
back through the tap. What to know before changing this:

- With nothing running, a key passes through untouched. Keep it that way.
- Held keys are dropped if a command that should have entered Insert didn't (they were meant as text),
  if another app gets the focus, and on every reset (interception off, kill switch, changed setting).
- `Esc` stops a counted command that has run for 150 ms, unless it belongs to what was typed ahead.
- An action without an outcome counts as failed after 500 ms, plus 10 ms per further key that its
  count takes (`VimAction.stepCount`). A fence is given up on after 100 ms.
- Stopping an action means cancelling its task. Nothing else starts until it reports back, for up to
  200 ms, because it may still be clearing its selection. The kill switch cancels from its own thread.
  A reset doesn't wait, and ignores the outcome.
- Repeats from a held-down key are dropped while keys are being held, and every key we send gets a
  key-up of its own, because the tap doesn't see the real ones.
- That fences come back hasn't been tested in a real session yet. If they don't, the log says
  "sent keys didn't come back through the tap in time" after every command.

**The default executor, `PlaceholderExecutor`, answers `unsupported` to everything**, because the
code that carries actions out is being rebuilt. To write a real one, read the doc comments on
`ActionPerforming`, `ActionOutcome`, `FocusTarget` and `VimAction`; they are the whole contract.

Core invariant: interpretation (the engine) and execution are separate; the engine knows nothing
about how actions are carried out. Both it and the sequencer are tested with `swift test`, without macOS. New
execution code posts synthetic events only through `ActionExecutor`, which stamps them with a
re-entry marker so the tap doesn't process its own output in an infinite loop.

**Range rules live in `VimPlanner`** (same package, no macOS dependencies): a pure function from a
window of the text, the selection and a `VimAction` to what to select and what to do with it. No
executor calls it yet (aaronhall/vim-action#35). Its expected results come from real Vim:
`Packages/VimActionCore/Scripts/vim-fixtures.py` runs each case through `/usr/bin/vim`, rewrites the
committed fixtures and the word-class table, and lists every deliberate difference from Vim. To
change a rule, add a case there and rerun the script; don't edit the generated files.

Around that path:

- `FrontmostAppGate` passes keys through, before the engine, in apps turned off in `config.yaml`
  (`VimActionConfig` loads it).
- `FocusedElementResolver` caches the focused element's family off the main thread, through
  `AXRead`.
- Safety: `KillSwitchTap` (its own tap and thread), the tap watchdog and `FailureBurstCounter` (turns
  interception off after repeated `failed` outcomes).
- UI: the menu bar icon shows the mode; the settings window, launch at login, Dock icon and
  onboarding are all there is besides.

Deeper background, possibly out of date: `upstream-skills/architecture/references/` describes
upstream's components, and `upstream-skills/decisions/references/` holds upstream's decision
records. They predate the strip-down in aaronhall/vim-action#29, which removed much of what they
describe (the code is in git history at commit `3924469`), so read them as history. Code comments cite the
decision records by filename (for example `20260726_m2-app-gate-pre-engine-passthrough`), and that
directory is where to find them. Read them for why the code is the way it is, not as
instructions.

## Writing tests

**Injection seams.** To see what would be executed and to choose the outcome, inject a
`RecordingExecutor` as `EventTapController(executor:)`, and wait for `runningAction` before asserting;
`frontmostAppGate:` and `focusedElement:` go in the same way. For synthetic output, inject a collector into `ActionExecutor(postEvent:)` and assert on key
codes, flags and the marker (creating a `CGEvent` doesn't need TCC, so this runs headless). Its
default posts real events, so a test must never use it. For anything about the order of keys, use
`FakeMac`, which has the system's event queue, an executor you finish by hand and a clock you move by
hand; in the package, `KeySequencerSimulation` does the same without macOS. Tests don't sleep. For the
config layer, inject in-memory
implementations of `ConfigLoader.FileSystem` and `ConfigSeeder.FileSystem`. **No test may touch the
real `~/.config`.**

**Defaults change under XCTest.** `FrontmostAppGate` and `FocusedElementResolver` are swapped for
inert versions when running under XCTest, and the controller sends no held keys or fences (it carries
on as if they had come back) unless a test injects `sender:`. Without the inert gate, the gate would read the real frontmost app:
running `xcodebuild test` from Ghostty (which the bundled config turns VimAction off for) would
switch the gate on, so `handleKeyDown` passes every key through untouched and the key-handling
tests fail, or pass for the wrong reason. Tests that check behavior must inject their own gate
through `init`.

**Assertion pitfall: `defaults.bool(forKey:)` returns `false` for a key that was never set.** When
asserting persistence, check `object(forKey:) != nil` first; otherwise the test still passes with
the persistence code deleted (upstream once found four tests in this state). For the same reason,
when asserting that a file is *not* overwritten, assert whether the **write seam was called**, not
the file's content: a regression that rewrites the same bytes passes a content comparison.

## Swift 6 language mode: two remaining sites

The app compiles in Swift 5 mode. Under strict concurrency checking, the only app-source
violations are (last checked with Xcode 27.2):

- `AccessibilityPermissionMonitor.swift`: references `kAXTrustedCheckOptionPrompt`, a global `var`.
- `EventTapController.swift`: sends a non-`Sendable` `CGEvent` across a concurrency boundary
  (with a suggestion to import CoreGraphics `@preconcurrency`).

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

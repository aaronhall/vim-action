# Contributing to VimAction

VimAction is a fork of the upstream project. This repository is where it is developed: the app is built and installed locally with Xcode, and there are no releases published from here. Issues and pull requests for this fork live in this repository.

## The short version

- **Bug reports and feature requests are the most valuable contribution.** Please open an [issue](https://github.com/aaronhall/vim-action/issues/new/choose) — the templates ask for exactly what makes a report actionable.
- **Pull requests are welcome.** Keep one change per PR, say what it does and why, and make sure the checks below pass. When the direction is unclear, an issue or a draft PR costs far less than a finished implementation that has to be thrown away.

## Development setup

You need macOS 14 or later — that is the app's deployment target — and Xcode. CI builds with Xcode 26.6, so that is the safe floor; a newer Xcode works for local builds.

```sh
# Engine tests — pure Swift, no macOS APIs, fastest feedback loop
swift test --package-path Packages/VimActionCore

# App unit tests
xcodebuild test -project VimAction.xcodeproj -scheme VimAction \
  -destination 'platform=macOS' -only-testing:VimActionTests

# Build (CI-equivalent, unsigned)
xcodebuild build -project VimAction.xcodeproj -scheme VimAction \
  -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO
```

The `-only-testing:VimActionTests` filter matters: the `VimAction` scheme also carries the `VimActionUITests` target, which launches the app, so an unfiltered `test` run is slower without testing more. To use the app itself, open `VimAction.xcodeproj` in Xcode and run the `VimAction` scheme.

CI runs on every pull request: the engine tests, an unsigned app build, and a second unsigned build with `MACOSX_DEPLOYMENT_TARGET=14.0` that keeps the deployment floor honest. It does **not** run the app unit tests, so run those locally before opening a PR.

Running the app needs the Accessibility permission. With default ad-hoc signing, every rebuild changes the code signature and silently invalidates the previous grant; if motions stop working after a rebuild, run

```sh
tccutil reset Accessibility dev.aaronhall.VimAction
```

and re-grant in System Settings.

## Before you add a keybinding

VimAction intercepts every keystroke system-wide, so small changes have an outsized blast radius, and the Vim vocabulary is deliberately curated. [docs/KEYBINDINGS.md](docs/KEYBINDINGS.md) lists what already works, what is planned, and what is intentionally out of scope — check it before proposing a new motion, operator, or text object.

## Conventions

- **Commit messages**: lowercase English [conventional commits](https://www.conventionalcommits.org) — `feat(scope): …`, `fix(scope): …`. PR titles and bodies are English too.
- **All new text is English**: code comments, test names, log messages, docs, commits, and issue or PR text. Existing Korean comments in the source are left in place until a translation pass.
- **Zero-warning baseline**: the app target builds with no warnings. A new warning is a failure to fix on the spot, not something to live with.
- **Architecture invariant**: interpretation and execution stay separated. The engine in `Packages/VimActionCore` is pure Swift with no macOS dependency — it decides *what* a key means, never *how* to perform it.
- **Tests stay inside the process**: no test touches the real `~/.config`, and none posts real keyboard events. Inject the in-memory seams the existing tests use — `ConfigLoader.FileSystem`, `ConfigSeeder.FileSystem`, `ActionExecutor(postEvent:)`.
- **Docs move with the code**: a vocabulary change updates [docs/KEYBINDINGS.md](docs/KEYBINDINGS.md), a configuration change updates [docs/CONFIGURATION.md](docs/CONFIGURATION.md).

## Proposing a change

1. Pick the issue template that matches: Vim behavior or app behavior, bug or feature request.
2. Describe what should change and why — for a bug, the keys you pressed, what you expected, and what happened instead.
3. For a pull request: one concern per PR, tests for behavior changes, docs updated where they apply, CI green on the head commit.

AI-assisted contributions are welcome — much of this code is written that way — as long as you have run the checks and can explain the change yourself. Please don't send untested machine-generated PRs.

# Contributing to VimAction

VimAction is a fork of [vim-action](https://github.com/pilyang/vim-action) by Jaepil Yang. This repository is where the fork is developed: the app is built and installed locally with Xcode, and no releases are published from here.

## The short version

- **Bug reports and feature requests are the most valuable contribution.** Please open an [issue](https://github.com/aaronhall/vim-action/issues/new).
- **Pull requests are welcome.** When the direction is unclear, an issue or a draft PR costs far less than a finished implementation that has to be thrown away.

## Development setup

The app runs on macOS 14 or later — that is its deployment target. Building it needs Xcode 26 or later, the first release with the Swift 6.2 toolchain that `Packages/VimActionCore/Package.swift` requires (`swift-tools-version: 6.2`). CI pins Xcode 26.6.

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

CI runs on every pull request: the engine tests, an unsigned app build, and a second unsigned build with `MACOSX_DEPLOYMENT_TARGET=14.0` that checks the app still builds for macOS 14.0. It does **not** run the app unit tests, so run those locally before opening a PR.

Running the app needs the Accessibility permission. With default ad-hoc signing, every rebuild changes the code signature and silently invalidates the previous grant; if motions stop working after a rebuild, run

```sh
tccutil reset Accessibility dev.aaronhall.VimAction
```

and re-grant in System Settings.

### Keeping the permission across rebuilds

Sign your local builds with a certificate of your own. You set it up once, and no Apple ID or developer account is needed.

1. In Keychain Access, choose Keychain Access > Certificate Assistant > Create a Certificate. Name it `VimAction Local Signing`, keep the identity type "Self-Signed Root", and set the certificate type to "Code Signing". It expires after a year unless you tick "Let me override defaults" and set a longer validity.
2. Build with the local signing settings, and choose "Always Allow" when macOS asks to use the key:

   ```sh
   xcodebuild build -project VimAction.xcodeproj -scheme VimAction -configuration Release \
     -destination 'platform=macOS' -derivedDataPath build \
     CODE_SIGN_ENTITLEMENTS=signing/local.entitlements CODE_SIGN_INJECT_BASE_ENTITLEMENTS=NO \
     CODE_SIGN_STYLE=Manual CODE_SIGN_IDENTITY="VimAction Local Signing"
   ```

3. Quit any running VimAction, then install the build next to the upstream release, under its own name:

   ```sh
   rm -rf '/Applications/VimAction Dev.app'
   ditto build/Build/Products/Release/VimAction.app '/Applications/VimAction Dev.app'
   open '/Applications/VimAction Dev.app'
   ```

   Never copy a local build over `/Applications/VimAction.app`: that is where upstream's release lives. Run only one of the two at a time, and turn on "Launch at login" in only one of them, or the next login starts both. They share `~/.config/vim-action`.

4. Grant access in System Settings. If an earlier build left a stale entry there, run the `tccutil reset` command above first. Later builds signed the same way keep the grant.

Without the certificate, leave off the last line of the command to get an ad-hoc build. Keep `signing/local.entitlements` in either case: without it a Release build can't load its bundled Sparkle framework and doesn't launch.

Any program running as you can sign with a certificate you have set to "Always Allow", including one that poses as VimAction to inherit its permission, so keep it on your own Mac.

## Before you add a keybinding

VimAction intercepts every keystroke system-wide, so small changes have an outsized blast radius, and the Vim vocabulary is deliberately curated. [docs/KEYBINDINGS.md](docs/KEYBINDINGS.md) lists what already works, what is planned, and what is intentionally out of scope — check it before proposing a new motion, operator, or text object.

## Conventions

- **Commit messages**: English [conventional commits](https://www.conventionalcommits.org) — `feat(scope): …`, `fix(scope): …`. Older history uses a different style; follow this one. PR titles and bodies are English too.
- **All new text is English**: code comments, test names, log messages, docs, commits, and issue or PR text. Existing Korean comments in the source are left in place until a translation pass.
- **Zero-warning baseline**: the app target builds with no warnings. A new warning is a failure to fix on the spot, not something to live with.
- **Architecture invariant**: interpretation and execution stay separated. The engine in `Packages/VimActionCore` is pure Swift with no macOS dependency — it decides *what* a key means, never *how* to perform it.
- **Test isolation**: new tests must not touch the real `~/.config` or post real keyboard events — inject the seams the existing tests use, for example `ConfigLoader.FileSystem`, `ConfigSeeder.FileSystem`, `ActionExecutor(postEvent:)`.
- **Docs move with the code**: a vocabulary change updates [docs/KEYBINDINGS.md](docs/KEYBINDINGS.md) and [README.md](README.md); a configuration change updates [docs/CONFIGURATION.md](docs/CONFIGURATION.md).

## Proposing a change

**Reporting a bug or requesting a feature:** open an [issue](https://github.com/aaronhall/vim-action/issues/new). For a Vim behavior bug, say which app you were typing in, the keys you pressed, and what happened versus what you expected.

**Sending a pull request:**

1. Keep it to one concern, and say what it does and why.
2. Add tests for behavior changes, and update the docs where they apply.
3. Make sure CI is green on the head commit.

AI-assisted contributions are welcome — much of this code is written that way — as long as you have run the checks and can explain the change yourself. Please don't send untested machine-generated PRs.

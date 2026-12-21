# Developing Tito

How Tito is put together, how to build and test it, and where things live. For using Tito, see
the [README](../README.md).

## How it fits together

```
 Tito.app (sandboxed, no network)               Tito's helper (bundled, run by macOS)
 ┌────────────────────────────────────┐          ┌──────────────────────────────────────┐
 │ mic + Mac audio → on-device speech  │ question │ the agent you chose, in macOS's       │
 │ → transcript → overlay, shortcuts   │ ───────▶ │ sandbox: read and search files,      │──▶ the agent's provider
 │ meetings in SQLite, export          │ answer   │ git history (tito-git), no web       │
 │ repo index browser, settings        │ ◀─────── │ reads ~/.tito/repos (at dev)         │──▶ GitHub (git, gh)
 └────────────────────────────────────┘          │ refreshes the repo index             │
     both use ~/.tito/shared/ (the app may touch it and nothing else in your home)       └──────────────────────────────────────┘
```

- **The app** is sandboxed and signed without network permission, so macOS blocks any
  connection it tries. Its file exception is `~/.tito/shared/`, where it swaps files with the
  helper (macOS won't let a background helper into the app's own container), plus the
  `~/.tito` folder itself, so it can create it, and reading `~/.tito/helper.err`. Until 8 Dec it
  was all of `~/.tito/`, which let the app write files the unsandboxed helper trusts. It writes
  each question as JSON to `Bridge/requests/` and reads the answer from `Bridge/answers/`.
  Settings the helper needs go to `Bridge/config.json`.
- **The helper** (`bridge/`, plain Python 3) is bundled inside the app and installed as your
  own background item by double-clicking "Install Tito helper"
  (`~/Library/LaunchAgents/dev.ayvy.Tito.helper.user.plist`). macOS starts it, so it runs
  outside the app's sandbox. The app can't register it itself: macOS doesn't let a sandboxed
  app register a background item that runs outside the sandbox (`SMAppServiceErrorDomain 1`,
  tested 9 Dec with signed test apps; signature makes no difference). Because that file isn't
  tied to the app, the helper removes it itself (`bridge/removal.py`): when Tito.app has been
  gone for two checks a minute apart, on Turn off answers, and on Uninstall Tito…, which can
  also move `~/.tito` to the Bin (through `TitoHelper --trash`; nothing is ever deleted).
  Notes run locked down (`sandbox.py`, Notes): a separate instance of the agent whose sandbox
  closes your home folder except what it needs to start, an empty working folder, and for
  Claude Code no tools at all (`NOTES_LOCKDOWN`). It refreshes the repo index and the pull requests twice a day, at times set in
  Settings › Answers (9:00 AM and 2:00 PM by default), while Tito is open; a time missed while
  it was closed runs once when it opens, and a Check refreshes first when the last refresh is
  more than an hour old. `./scripts/bridge.sh` runs it from this repo.
- **The agent** always runs inside macOS's sandbox (`bridge/sandbox.py`): it may write only its
  own folders and temporary files, and if the sandbox is missing it doesn't run. Its one command
  is `tito-git`, which allows `git log`, `show`, `diff` and `blame` with a fixed list of options,
  and only on paths inside the repo copies.
  - **Claude (your subscription)** runs your installed Claude Code directly:
    `claude -p --restricted --strict-mcp-config --no-session-persistence`, with only file read
    and search and `tito-git`.
  - **API-key agents** talk to the helper over ACP (the Agent Client Protocol). Each one's
    adapter installs only when you choose it, into `~/.tito/adapters/<provider>`, with
    `pnpm install --frozen-lockfile` from `bridge/adapters/<provider>/pnpm-lock.yaml`. That
    lockfile pins every package with its hash, and pnpm's settings there block install scripts,
    packages younger than 3 days, git or tarball dependencies, and provenance downgrades. Each
    agent gets a home folder of its own, `~/.tito/agent-home/<provider>`, emptied before every
    start, and sees only its own key. The helper refuses every permission it asks for.
- **The repos folder** is read only once you allow it in the helper's own dialog; the approval
  is kept in `~/.tito/helper-state.json`, where the app can't write. The folder must be inside
  your home folder, and not the home folder itself, `~/Library` or a hidden folder.
- **Private copies of the repos** live in `~/.tito/repos`, one per GitHub repo, cloned from
  your local folders (in the repos folder and one level down), fetched from GitHub, checked out
  at `dev` (or `main`). Nothing runs in your own clones.
- **Meetings** are one SQLite file (`Meetings.sqlite`) with full-text search, in the app's
  container. Deleted text is overwritten, not left in the file (`secure_delete`). Each record
  has its own ID and created and changed times and no file paths, so a cloud sync can be added
  later without migrating. Audio is kept beside it, per meeting.

## Build and test

```sh
./scripts/test.sh                                           # app core tests (198)
(cd bridge && python3 -m unittest test_acp test_adapters test_bridge test_pipeline \
   test_removal test_schedule test_tito_git test_workspace)               # helper tests (129)
./scripts/build.sh --open                                   # build .build/manual/Tito.app and launch it
./scripts/install.sh                                        # install a test build in /Applications
./scripts/build.sh --release                                # build .build/release/Tito-<version>.dmg
```

There are two ways to get a build into your Applications folder:

- **To try a change: `./scripts/install.sh`.** As often as you like. It builds, signs with your
  Developer ID, and installs, checking first that Tito isn't recording a meeting; then it quits
  Tito, keeps one previous copy in `.build/install/previous`, restarts the helper and opens the
  new build. Nothing goes to Apple and there's no DMG: a copy you build yourself isn't marked as
  downloaded, so macOS doesn't ask for notarization. Signing with the same Developer ID as
  releases means macOS keeps Tito's microphone, call-audio and Documents permissions from one
  test build to the next. The About window shows the build number;
  `defaults read /Applications/Tito.app/Contents/Info TitoBuild` shows the commit, for example
  `dev 8de799c with changes`.
- **To publish a version: `./scripts/build.sh --release`,** only as part of a release (below).
  Each one sends the app and the DMG to Apple to be notarized.

`build.sh` refuses to build while Tito is running (replacing a running app's files makes macOS
stop it mid-meeting). `--release` builds in its own folder, so it's safe while Tito runs; it
refuses uncommitted changes in anything that ships, prints the commit it built, leaves out the
`--listen-for` testing switch, and won't overwrite a DMG of the same version (raise
`CFBundleShortVersionString` in `Support/Info.plist` for a new one).

**Signing.** `build.sh` signs development builds with your Apple Development certificate if
there is one (Xcode > Settings > Accounts, then Manage Certificates, + Apple Development).
An ad-hoc build may ask for the microphone and call-audio permissions again after each
rebuild.

`--release` signs with a Developer ID Application certificate, has Apple notarize the app and
then the DMG, staples the ticket to both and checks them with `spctl`; it stops if any step
fails, printing Apple's log for a refused submission. It needs the certificate in your login
keychain and notarization credentials saved as a keychain profile, `tito-notary` by default:
`xcrun notarytool store-credentials tito-notary --apple-id <you> --team-id <team>`.
`TITO_RELEASE_IDENTITY` and `TITO_NOTARY_PROFILE` override both. Notarizing takes a few
minutes per release.

### Releasing

Versions are `0.MINOR.PATCH`: a PATCH release for fixes, a MINOR one for new features. Each build
also gets a build number, the UTC time it was built (`202612091530`), so a newer build always
has a bigger number, in either repo.

1. **A release PR** raises `CFBundleShortVersionString` in `Support/Info.plist` and adds the
   version's entry to `CHANGELOG.md`, in plain words for people who use Tito.
2. **After it merges,** on a clean checkout of that commit: `./scripts/build.sh --release`. It
   refuses a version that's already tagged, and a DMG that already exists, so Apple never
   checks the same version twice.
3. **Test the DMG as a stranger would:** download it in a separate macOS account, open it, set
   up, record, ask.
4. **Tag and publish,** with the commands `--release` prints:
   `git tag v<version> <commit> && git push origin v<version>`, then
   `gh release create v<version> <dmg> --title "Tito <version>"` with the changelog entry as
   notes. The release page shows the DMG's sha256.

If the DMG needs a change after step 2 but before step 4, fix it, move the old DMG out of
`.build/release`, and build again with the same version: nothing was published yet. After step 4, a fix is the next PATCH version.

**Adapters.** To move an API-key agent to a new version, change its pin in
`bridge/adapters/<provider>/package.json` and `bridge/agents.py`, then run
`pnpm install --lockfile-only` in that folder. A version under 3 days old is refused.

### Why the scripts call `swiftc` instead of `swift build`

On the Mac this was built on, the Command Line Tools are half-upgraded:

- `swift build` and `swift test` crash on launch (`dyld: Symbol not found` in
  `BuildServerProtocol`).
- `xcrun` picks a beta macOS 27 SDK built for Swift 6.4, while the compiler is 6.3.3.
- Swift macros don't load: Swift Testing, SwiftData's `@Model` and `@Observable` all fail.
  That's why the tests use a small runner (`Tests/TitoCoreTests/Harness.swift`), meetings
  use SQLite directly, and the app uses `ObservableObject`.

With Xcode installed and selected (`xcode-select -p`), `scripts/env.sh` uses Xcode's matching
compiler and SDK; without it, it pins the Command Line Tools' macOS 26.5 SDK. The scripts drive
`swiftc` directly either way. Since Xcode 27.2 was installed (26 Nov), `swift build` runs again;
moving the tests back to Swift Testing and the app to `@Observable` is possible but not done.

## Layout

| Path | What |
| --- | --- |
| `Sources/TitoCore` | Pure logic, no audio or UI: transcript, questions, shortcuts, meetings database, list paging and export, repo matching, safe links, the plain-words helper status and setup checklist. Tested. |
| `Sources/Tito` | The app: audio and speech, the overlay, menu bar, main window, settings, setup, the helper manager, global hot keys. |
| `Sources/TitoHelper` | The small signed program macOS starts as the background helper; it runs the Python helper. |
| `Tests/TitoCoreTests` | Tests and their small runner. |
| `bridge` | The helper: main loop, agents and their sandbox, `tito-git`, repo copies and index, repos-folder approval, prompts, settings, installers. Tested. |
| `bridge/adapters` | One pnpm project per API-key agent: its pinned adapter, lockfile and pnpm's supply-chain settings. |
| `Support` | `Info.plist`, entitlements, the app icon, the helper's background-item definition. |
| `scripts` | `test.sh`, `build.sh`, `bridge.sh`, shared `env.sh`, the icon and DMG background makers. |

# Contributing to Tito

Thanks for helping. Bug reports, fixes and ideas are all welcome.

## Reporting a bug

Open an issue with the **Bug report** form. The most useful reports say what you did, what you
expected, and what happened instead, with your macOS version, Tito's version (Tito › About Tito)
and which agent answers. The **Diagnostics** page in Tito's main window shows the helper's log; paste the
lines around the problem, after checking they hold nothing private.

Security problems are different: report them privately (see [SECURITY.md](SECURITY.md)).

## Building and testing

You need a Mac with macOS 26 or later, Xcode, and Apple's command-line tools.

```sh
./scripts/test.sh                       # app tests
(cd bridge && python3 -m unittest test_acp test_adapters test_bridge test_pipeline \
   test_removal test_schedule test_tito_git test_workspace)        # helper tests
./scripts/build.sh --open               # build and launch a development copy
```

[docs/DEVELOPMENT.md](docs/DEVELOPMENT.md) explains how the app, its helper and the AI agents fit
together, and why the scripts call `swiftc` directly.

## Sending a change

1. Open an issue first for anything bigger than a small fix, so we can agree on the approach.
2. Branch from the default branch, and keep one topic per pull request.
3. Add or update tests: pure logic lives in `Sources/TitoCore` and `bridge/`, where it's tested.
4. Keep both test suites passing; CI runs them on every pull request.
5. Write for people who aren't in the code: plain words in the UI, and comments that say why.

By sending a pull request you agree that your contribution is licensed under the
[MIT License](LICENSE).

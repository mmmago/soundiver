# Contributing

Bug reports, ideas and pull requests are welcome.

## Report a bug

Say what you did, what you expected and what happened, with the version of Soundiver, of your system and, for spotting, of your DAW. If a sound file is needed to see it, only send one that you may share.

## Change the code

1. Open an issue first for anything big, so that no work is lost.
2. Read [`macOS/AGENTS.md`](macOS/AGENTS.md): it says how each part works, and what was learnt the hard way. Correct it when your change makes it wrong.
3. Build and test, from `macOS`: `Tools/build.sh`, then `Tools/build.sh test` (Xcode and XcodeGen are needed: `brew install xcodegen`). The tests use their own library, not yours. To work in Xcode, run `Tools/fetch-speech.sh` once (the libraries of the transcription, which aren't in the repository), then `xcodegen generate`, and open `Soundiver.xcodeproj`.
4. Try spotting in a session made for that, never in a real one.
5. Keep a pull request to one thing. Add a line to [CHANGELOG.md](CHANGELOG.md) if users will notice it.

One type per file, and no new dependency without a good reason.

By contributing, you agree that your work is published under the [GPL 3.0](LICENSE).

## Code written with an AI agent

It's welcome, as long as you have read it, tested it, and can explain it.

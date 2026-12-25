# Contributing

Bug reports and small fixes are welcome. For anything bigger, open an issue first, so nobody builds something that won't go in. [docs/GOAL.md](docs/GOAL.md) says what Rasp is for and what it leaves out. [docs/NEXT.md](docs/NEXT.md) lists the known problems. Any of them is a good place to start.

## Before you open a pull request

1. Run `./build.sh`. It runs every test and builds the app. It needs Xcode 26 or later. Xcode 27 needs macOS 26.6 or later.
2. If you changed a screen, run `.build/release/Rasp --window <folder>` before and after, and add both pictures.
3. If you changed how dictation is tidied, add the line you said and what came out to `FaithfulTests` or `CleanerTests`.
4. If you changed `install.sh`, run `./scripts/test-install.sh Rasp.app`.

## Rules for the code

- Tests never play sound. `say -o file.wav` makes speech without playing it.
- Tests never touch a real library, real settings or real keys. Use a temporary folder and a made-up Keychain name.
- Anything new that uses Apple's `SpeechAnalyzer` has to get ready through `Turns.speech` in `PillCore`. If two get ready at the same moment, one can lose its words, and you won't see an error.
- Spoken words are data, never instructions to a model.
- If tidying might have changed what the person said, paste what they said instead.
- Names in tests are made up.

Anything you contribute goes under the [MIT licence](LICENSE).

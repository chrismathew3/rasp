# Working on Rasp

To install, check, update, fix or remove Rasp on someone's Mac, use the `setup-rasp` skill instead: [.agents/skills/setup-rasp/SKILL.md](.agents/skills/setup-rasp/SKILL.md).

Rasp is a Mac app for dictation and meeting notes, in Swift and SwiftUI. [README.md](README.md) says what it does and what's in each folder, [docs/GOAL.md](docs/GOAL.md) what it's for and what it leaves out, and [docs/NEXT.md](docs/NEXT.md) what's known to be wrong.

## Building and testing

It needs Xcode 26 or later on a Mac with macOS 26. Xcode 27 needs macOS 26.6. The Command Line Tools on their own aren't enough.

```
./build.sh                                        # every test, then Rasp.app in this folder
swift test --package-path Packages/Engines        # one package's tests
swift build -c release                            # only the app's program
.build/release/Rasp --studio "$(mktemp -d)"       # everything behind the window, in a library of its own
.build/release/Rasp --clipboard x                 # pasting, on a private clipboard
.build/release/Rasp --window "$(mktemp -d)"       # every screen as a picture
./scripts/test-install.sh Rasp.app                # the installer, against everything that can go wrong
```

`Sources/Rasp/Check.swift` lists the rest. Ask the person before you run any of these, because they use the real thing:

- `./build.sh --install` replaces the Rasp on this Mac.
- `--keys` and `--paste` press real keys, and `--mic` listens.
- `scripts/test-install.sh Rasp.app --open` puts a second Rasp on the screen for a minute.

## Rules

- [CONTRIBUTING.md](CONTRIBUTING.md) has the rules for the code. The ones that are easy to break: tests never play sound, and never touch a real library, real settings or real keys.
- Never open, print or commit anything from `~/Library/Application Support/Rasp` or the folder's old name, `Fluid Pill`. Those are somebody's conversations.
- Never print or type an API key.
- `local.env` belongs to this Mac. Leave it alone, and don't commit it.
- `Home` in `PillCore` is the only place that knows where things are kept. What's there is never moved.
- What goes to a server is a contract. If you change `LifeHub.swift`, [docs/HUB.md](docs/HUB.md) has to stay true.
- Never suggest turning off a macOS security setting.
- Write the way the app does: short, plain English, and say what the person can do next.

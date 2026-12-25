# Rasp

Rasp is a free, open source Mac app that types what you say and takes notes on your calls.

Hold `fn`, talk, let go. Say "um, tell Sam dinner is at seven, no, eight, and uh, he should bring the wine" and it types "Tell Sam dinner is at eight, and he should bring the wine." On a call, type a few words. Rasp fills in the rest and shows when each line was said.

It needs no account or API key. Dictation works with the Wi-Fi off once the speech model is downloaded. The sound never leaves your Mac, and your words don't either, unless you pick a cloud AI or connect a server of your own.

If you use Wispr Flow, [one click](#moving-in-from-wispr-flow) brings your history over.

![Notes from a call about a workshop lease. The lines that were typed are bright, and Claude's are grey. One of Claude's lines is pointed at, and the sentence it came from is lit up in the transcript beside it, at 15:09.](docs/pictures/notes.png)

*A made-up meeting, with made-up notes.*

There's a short film of it at [rasp.chrischackomathew.com](https://rasp.chrischackomathew.com).

## Get it

It needs macOS 26 or later and a Mac with Apple silicon (M1 or later). There are three ways.

**1. One line in Terminal.** It puts Rasp in the Applications folder in your home folder and opens it. No password, no Xcode.

```
curl -fsSL https://raw.githubusercontent.com/chrismathew3/rasp/main/install.sh | bash
```

Apple hasn't checked (notarized) this version. macOS looks for that check when you open an app from a browser, and a file fetched with `curl` skips it. So you're trusting this repo: read [install.sh](install.sh) first if you want to see what the line does. Until Rasp is notarized, macOS also asks for its permissions again after every update. If macOS warns you about pasting it, stop there. You can read the script first, or build Rasp yourself.

**2. Ask your agent.** Paste this into Claude Code, Codex or another coding agent on your Mac:

```
Install Rasp on this Mac for me. It's a free, open source app for dictation and meeting notes: https://github.com/chrismathew3/rasp

1. Check that this Mac has Apple silicon and macOS 26 or later. If it doesn't, stop and tell me.
2. Download https://raw.githubusercontent.com/chrismathew3/rasp/main/install.sh to a temporary file. Don't run it yet.
3. Read it. Tell me in a few lines what it downloads, where it puts things, and anything that worries you.
4. Ask me before you run it. Don't use sudo, and don't change any macOS security setting. If you can't run it from here, give me the command to run myself.
5. Check that Rasp is in the Applications folder in my home folder and that it opened. Then take me through the steps it printed, one at a time, and say why each permission is needed. I'll allow them myself. If I want to use an API key, I'll paste it into Rasp myself.
```

**3. Build it yourself.** You need Xcode 26 or later:

```
git clone https://github.com/chrismathew3/rasp.git
cd rasp
./build.sh --install
```

That runs the tests, puts Rasp in the same place and opens it. [Building it](#building-it) has the details.

Whichever way you choose, Rasp opens with a short list of what it needs from you. Allow the microphone and Accessibility, wait for the speech model if it has to download one, then hold `fn` and talk.

## Dictation

| Do this | And it |
|---|---|
| Hold `fn`, talk, let go | pastes at your cursor |
| Double-tap `fn`, or `fn` + `space`, or click the pill | goes hands-free; press `fn` once to finish |
| `esc` | cancels, with Undo |
| `⌃⌘V` | pastes the last dictation again |

The pill is the small button at the bottom of your screen. `fn` is the only key Rasp answers to, so if your keyboard doesn't have one, click the pill to start and to finish.

![A list of past dictations, each with the time and the app it was typed into.](docs/pictures/dictations.png)

## Meetings

Meetings from your Mac's calendars (Google, iCloud, Outlook) show up on the Today screen. Record one, type what matters to you, and the notes fill in around it. Every line the AI adds shows when it was said.

The transcript keeps what you said apart from what came from the other side. On a call with one other person, their words get their name, if Rasp has it from the calendar or from you. When there are several people on the other side, it doesn't tell them apart.

![The Today screen. The next meeting starts in 12 minutes, with a button to join and record it, and the rest of the week below.](docs/pictures/today.png)

Recordings are saved to disk while people talk and deleted after 7 days, unless you choose otherwise. Ask everyone before you record. In many places the law says you have to.

Call notes haven't been tested on a real call yet, only on made-up meetings.

## Which AI

| Job | On this Mac | Elsewhere, with your own account or key |
|---|---|---|
| Speech to text | Parakeet, Apple | |
| Tidying dictation | Apple Intelligence, Ollama, LM Studio | Claude, OpenAI, Gemini |
| Notes and answers | Apple Intelligence, Ollama, LM Studio | Claude Code, Claude, OpenAI, Gemini |

Speech always becomes text on your Mac. A cloud AI gets the words, never the sound. Ollama has cloud models too. If you pick one, Rasp tells you your words leave your Mac.

Most dictation needs no AI at all. Rasp takes out the ums and follows plain corrections ("at 5, no, 6") by itself, so the words land straight away. If Apple Intelligence does your tidying, it's only asked about the rest. Any other AI you pick for tidying gets every dictation.

Apple Intelligence is a small model. For notes, it picks the lines that mattered and shows them word for word. The others write a summary.

So far, notes have only been tried with Apple Intelligence and Claude Code. Claude, OpenAI, Gemini, Ollama and LM Studio are built from their makers' documentation and haven't been tried with a real key or server. If one goes wrong, please open an issue.

Parakeet is NVIDIA's [Parakeet TDT 0.6B v3](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3). It's about 600 MB, and Rasp downloads it when you press Download. If you have FluidVoice and its fine-tuned version of the same model, Fluid Parakeet Pro, Rasp copies that and there's nothing to download. Both models are CC BY 4.0.

## Moving in from Wispr Flow

One click brings over the dictations, meetings, transcripts and words that Wispr Flow keeps on your Mac, and five of its settings: sounds, the pill, meeting prompts, opening at login and writing style. Rasp only reads them. Nothing in Wispr Flow changes.

## Your own database

If you run a server, Rasp can send your meetings there. It's off until you connect one in Settings.

When a meeting ends, its notes, its transcript and the list of who was there go to your server, and so does every later change. Delete a meeting in Rasp and it's deleted there too. Sound, dictations and phone calls you chose not to keep are never sent, and you can keep any meeting on this Mac only.

Your server has to answer three requests. They're all in [docs/HUB.md](docs/HUB.md).

## What it can see, and when it goes online

| Permission | Why Rasp needs it | Without it |
|---|---|---|
| Microphone | To hear you. It listens only while you dictate or record | You can't dictate, and your side is missing from meetings |
| Accessibility | To notice `fn`, and to paste where your cursor is | You can't dictate. Meetings still work |
| Sound from calls | To record the other side. In System Settings it's under Screen & System Audio Recording. Rasp never records your screen | Meetings have only your side |
| Calendar | To show your next meeting and use its title and guests | Today shows no meetings. You can still record any call |

macOS shows an app with Accessibility every key you press. Rasp looks for `fn`, `space`, `esc` and `⌃⌘V`. Any other key only tells it that `fn` was part of a shortcut. It doesn't keep or send any of them. Just before it pastes, it checks whether you're in a text box or a password box, and looks at the one character before your cursor to see if it needs a space. The code is in [KeyTap.swift](Sources/Rasp/KeyTap.swift) and [Paster.swift](Sources/Rasp/Paster.swift).

Rasp goes online only when:

- you press Download, to get a speech model from Hugging Face or Apple
- you chose Claude, OpenAI, Gemini, Claude Code or one of Ollama's cloud models, which get the words they have to work on. If you ask a question about all your meetings, that's up to 12 of them in full
- you connected a database of your own, which gets your meetings

It has no account, no analytics and no check for updates. A meeting's Join button and other links open in your browser or the call's own app.

## Where your things are

Your meetings, recordings and the speech model are in `~/Library/Application Support/Rasp`. API keys are in your Keychain, under "Rasp API keys".

Rasp was first called Fluid Pill. If your Mac already has the folder or the keys under that name, Rasp keeps using them.

## Updating and removing it

To update, run the same line, or `git pull` and `./build.sh --install` if you build it yourself. Your meetings, settings and keys stay. It won't interrupt a recording, and if the new version doesn't start, the old one goes back.

Until Rasp is notarized, macOS takes every update for a new app and asks for the permissions again. The installer clears the old ones first, so you don't end up with switches that are on but do nothing. If you saved an API key, macOS may ask once whether the new version can use it.

To remove it:

```
curl -fsSL https://raw.githubusercontent.com/chrismathew3/rasp/main/install.sh | bash -s -- --uninstall
```

That leaves your meetings where they are and tells you the folder.

## If something's off

| What you see | What to do |
|---|---|
| Holding `fn` does nothing | Open Rasp's window from the menu bar and finish the list there. Accessibility is the one that lets it see `fn` |
| A switch in System Settings is on, but Rasp says it isn't allowed | The switch belongs to an older version. Quit Rasp, run `tccutil reset All io.github.chrismathew3.rasp`, open Rasp and allow it again |
| Two apps start when you press `fn` | Wispr Flow answers `fn` too. Quit it, or pick another key in its settings |
| The other side of a call is missing from the transcript | Allow "Sound from calls". macOS calls it Screen & System Audio Recording |
| A Google calendar is missing | In Rasp's Settings, under your calendars, press "Choose calendars" |
| Something else | This writes down what's ready and what isn't, with nothing private in it: `f="$(mktemp -d)/rasp.json"; open -n -W ~/Applications/Rasp.app --args --doctor "$f"; cat "$f"`. Put it in [an issue](https://github.com/chrismathew3/rasp/issues) |

## Building it

```
./build.sh             # runs the tests, then builds and signs Rasp.app in this folder
./build.sh --install   # the same, then puts it in ~/Applications and opens it
```

Building needs more than running Rasp does: Xcode 26 or later, from the App Store. Xcode 27 needs macOS 26.6 or later, and Xcode 26.4 to 26.6 need macOS 26.2 or later. [Apple's list](https://developer.apple.com/support/xcode/) has the rest. The Command Line Tools on their own aren't enough, because they leave out parts that SwiftUI and Apple Intelligence need.

The first build downloads about 200 MB. Nearly all of it is a library that FluidAudio brings along and Rasp doesn't use.

If your Mac has an Apple Development certificate, the build signs with it and macOS remembers the permissions you gave Rasp. Without one the app still works, but macOS asks for every permission again after each rebuild. Xcode makes one from a free Apple Account, under Settings > Accounts > Manage Certificates.

The bundle id is `io.github.chrismathew3.rasp`. To use another one, put `RASP_BUNDLE_ID=com.example.rasp` in a file called `local.env`. Git ignores it.

`./release.sh` makes `Rasp.zip` and its checksum, the two files the install line downloads. With a Developer ID certificate it signs with that, and `./release.sh <profile>` also has Apple notarize it, using a profile you saved with `xcrun notarytool store-credentials`. On GitHub, pushing a tag like `v1.0` does the same and publishes them, with GitHub's record of which commit they were built from.

| Where | What |
|---|---|
| `Packages/PillCore` | What the `fn` key means, spelling, and the check that tidying didn't change your meaning |
| `Packages/Engines` | Every AI, and how notes are written and traced to what was said |
| `Packages/Meetings` | Recording both sides of a call, and the calendar |
| `Packages/Library` | The database, search, Markdown export and the Wispr Flow import |
| `Packages/Parakeet` | Parakeet, run by FluidAudio |
| `Packages/Press` | Colours, corners and motion |
| `Sources/Rasp` | The app: the pill, the window, the icon, and what joins them |

`./scripts/test-install.sh Rasp.app` tries the installer against cut-off downloads, wrong checksums, old Macs and more, in a temporary folder.

The app can check itself without playing a sound. Run `.build/release/Rasp` with one of these:

| Run it with | And it checks |
|---|---|
| `--studio <folder>` | everything behind the window, in a library of its own |
| `--clipboard x` | pasting into slow, frozen and switched apps, on a private clipboard |
| `--keys x` | what `fn`, `space` and `esc` do. Your terminal needs to be allowed under Accessibility |
| `--life <line> <cookie>` | sending meetings to a server on this Mac |
| `--words <file.wav>` | nothing, but it prints what a recording turns into |
| `--render <folder>`, `--window <folder>` | nothing, but they draw the pill and every screen as pictures |

## Contributing

Start with [CONTRIBUTING.md](CONTRIBUTING.md). Agents get theirs from [AGENTS.md](AGENTS.md). [docs/GOAL.md](docs/GOAL.md) says what we're aiming for, and [docs/NEXT.md](docs/NEXT.md) lists the known problems. For a security problem, see [SECURITY.md](SECURITY.md).

## Licence

[MIT](LICENSE). The speech models and other people's work in Rasp have their own licences, listed in [THIRD_PARTY.md](THIRD_PARTY.md).

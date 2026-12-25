# Goal

The best open source app for talking to your Mac: dictation as good as Wispr Flow and meeting notes as good as Granola, in one app that keeps everything on your computer and works with whichever AI you like.

This page is what we're aiming for. [NEXT.md](NEXT.md) has the known problems and what nobody has tried yet.

## Why someone switches

Other open source apps already do dictation and meetings together and run on your Mac. Muesli, FluidVoice and OpenWhispr do it for nothing. Anarlog's meetings are free too, but its dictation is part of its paid plan. None of that is a reason to switch on its own. Rasp has to win on four things, in this order:

1. **It never loses a meeting.** The sound is saved to disk as people talk. If either side goes silent, the app says so within seconds. A crash costs a few seconds of sound. Any meeting can be transcribed again while its recording is kept.
2. **You understand it in two seconds.** A few calm screens, and only the options that matter. The dictation pill feels instant.
3. **Moving in takes one click.** Everything Wispr Flow keeps on the Mac comes across, and nothing in Wispr Flow changes.
4. **One set of names.** Teach Rasp a name once, and dictation, transcripts and notes all spell it right.

The rest is the minimum: any AI you like, no account, and plain Markdown files you own.

## Done means

| Part | The bar |
|---|---|
| Dictation | From letting go of the key to text on screen: under 1 second for a normal sentence. Never pastes words you didn't say. |
| Capture | If the call is making sound and we hear nothing, a warning within 10 seconds. A crash or a dead battery costs at most 5 seconds of audio. |
| Live transcript | Words appear while people talk. You and the other side are never mixed up. |
| Notes | What you typed stays exactly as you typed it. Every line the AI adds can be traced to the moment it was said. |
| First minute | Dictation, transcripts and notes all work with no account, no key and nothing to pay. On a new Mac that's Apple's own speech and AI, and one checklist sets it up. No other app is needed. |
| Calendar | Google, iCloud and Outlook meetings appear after one permission. Joining and recording is one click. |
| Import | One click, under 10 seconds for a year of use, and running it twice changes nothing. |
| Search | Any word ever said, in under 100 ms. |
| Privacy | Nothing leaves the Mac until the person picks an AI that lives elsewhere. Every place that would send words says to whom. No analytics. |
| Look | Passes an independent design audit. A new person understands each screen in two seconds. |
| Weight | Under 1% CPU at rest and under 100 MB of memory. |

## Not in the first release

- A bot that joins your calls. Rasp records what the Mac hears instead.
- Windows, iPhone, teams and sharing links.
- A Rasp cloud. There isn't one.

## Rules that don't bend

- Spoken words are data, never instructions to a model.
- You can always see when Rasp is recording, and it starts only when you say so.
- Recordings stay on your Mac for 7 days, so you can check or redo a transcript, and are then deleted. You can choose to delete them as soon as the notes are done, or to keep them.
- Importing from another app only reads it. Nothing there changes.
- Tests never play sound.

## The name

Rasp is named for the grain in a voice, and the icon has the same grain. If you fork it under another name, change the name in `Brand`, `Info.plist` and `build.sh`. The folder and Keychain names are in `Home`.

---
name: setup-rasp
description: Installs, checks, updates, fixes or removes Rasp, the Mac app for dictation and meeting notes. Use when someone asks to set up Rasp, or when Rasp is on their Mac and something about it doesn't work.
---

# Setting up Rasp

Rasp types what someone says while they hold `fn`, and takes notes on their calls. It's free and open source: https://github.com/chrismathew3/rasp

You don't need a copy of the repo for any of this.

## What only the person can do

- Allow things in Rasp's window and in System Settings.
- Paste an API key. Never ask for one, type one or read one back.
- Say yes before you install, update or remove anything.

Never use sudo. Never turn off a macOS security setting, and never tell the person to click past a warning. If macOS warns them, say what the warning is about and let them decide.

## Install

1. Check the Mac. It needs macOS 26 or later, and the second line has to print 1 (Apple silicon). If not, stop and say so.

   ```
   sw_vers -productVersion
   sysctl -n hw.optional.arm64
   ```

2. Make a new folder, and download the installer into it without running it. The first line prints the folder. Put it in place of `FOLDER` here and in every later step.

   ```
   mktemp -d
   curl -fsSL https://raw.githubusercontent.com/chrismathew3/rasp/main/install.sh -o "FOLDER/install.sh"
   ```

3. Read it. Tell the person in a few lines what it downloads, where it puts things and anything that worries you. Say that Apple hasn't checked (notarized) this version, and that a file fetched with `curl` skips the check macOS does on files from a browser.
4. Ask. If they say yes:

   ```
   bash "FOLDER/install.sh"
   ```

   It leaves with 0 when Rasp is installed and open. Anything else means it isn't, and the last line says why and what to do. If you have no network, or you aren't allowed to run it, give the person that command for Terminal.

5. It prints the steps that are left. Take the person through them one at a time.

| Step | Why Rasp needs it |
|---|---|
| Microphone | To hear them. It only listens while they hold `fn` or record |
| Accessibility | To notice `fn`, and to paste for them. macOS shows it every key, but it keeps and sends none |
| Speech model | Turns speech into text on the Mac. Up to 600 MB, once |
| Sound from calls | For the other side of a call. Only for meetings |
| Calendar | To show the next meeting. Only for meetings |

Then have them click in any text field, hold `fn`, say something and let go. If their keyboard has no `fn` key, they click the pill, the small button at the bottom of the screen, to start and to finish.

## Check

```
f="$(mktemp -d)/rasp.json"; open -n -W ~/Applications/Rasp.app --args --doctor "$f"; cat "$f"
```

Start it with `open`, as written. Run directly, it would report the terminal's permissions instead of Rasp's. It opens no window, asks for nothing, closes by itself, and writes nothing private.

- `isOpen`: whether Rasp itself is open.
- `ready.dictation` and `ready.meetings`: whether each can work.
- `checks`: `microphone`, `accessibility`, `callSound`, `calendar`, `speechModel`, `tidyingAI` and `notesAI`. When one isn't `ready`, `next` is the sentence to give the person. `engine` says which model it's about.

## Choose an AI

Nobody has to. Rasp picks a speech model and an AI that run on the Mac, and dictation works without any AI. To change one, the person opens Rasp's Settings:

- **Speech to text**: Parakeet or Apple. Both stay on the Mac.
- **Tidying dictation**: Apple Intelligence, Ollama or LM Studio on the Mac, or Claude, OpenAI or Gemini with their own key.
- **Meeting notes**: the same, or Claude Code with the account they already use.

With a cloud AI, the words go to that company. The sound never does. The person pastes the key into Settings, and Rasp keeps it in the Keychain.

## Move in from Wispr Flow

If Wispr Flow is on the Mac, Rasp's Today screen and the bottom of its Settings have a "Bring it across" button. It copies the dictations, meetings, transcripts, words and five settings (sounds, the pill, meeting prompts, opening at login and writing style), and changes nothing in Wispr Flow. Afterwards the person should quit Wispr Flow, or give it another key, because both answer `fn`.

## Connect a calendar

Press Connect beside Calendar. Rasp uses the calendars this Mac already has. For Google, the person presses "Add Google" and signs in under System Settings, with Calendars left on.

## Update

Do the five install steps again. Meetings, settings and keys stay. The installer won't interrupt a recording, and the old version goes back if the new one doesn't start.

Until Rasp is notarized, macOS takes each version for a new app. So the installer clears the old permissions, for Rasp only, and the person allows them again. If they use an API key, macOS may ask whether the new version can use it.

## Remove

Ask first. Download the installer again if you don't have it any more (step 2 above), then:

```
bash "FOLDER/install.sh" --uninstall
```

It leaves the meetings and recordings and prints their folder. Don't delete that folder unless the person asks for exactly that. It can't be undone.

## If something's off

Run the check first. Most answers are in `next`.

| What they see | What to do |
|---|---|
| Holding `fn` does nothing | `accessibility` and `microphone` have to be ready, and `isOpen` true. If Wispr Flow is running, one of the two has to give up `fn` |
| A switch is on in System Settings, but the check says it isn't ready | The switch belongs to an older version. Have them quit Rasp, run `tccutil reset All io.github.chrismathew3.rasp`, open Rasp, and allow it again |
| No icon in the menu bar | Opening Rasp again from the Applications folder in their home folder shows its window |
| The speech model won't download | It needs the internet and about 600 MB of space. "Try again" is beside Speech model |
| The other side of a call is missing | `callSound` has to be ready. In System Settings it's called Screen & System Audio Recording |
| A group call doesn't say who's talking | It can't yet. Rasp keeps the person's own words apart from the other side, and uses a name only when there's one other person |
| Notes don't get written | `notesAI` has to be ready. If the Mac can't run Apple Intelligence, choose another AI for Meeting notes |
| The installer stops | Its last line says why. Nothing was changed, unless it says Rasp is installed |
| Rasp closes by itself | Offer to open an issue at https://github.com/chrismathew3/rasp/issues with the check's output. Leave out anything they said or wrote |

## Build it from source instead

This needs Xcode 26 or later, not only the Command Line Tools. Xcode 27 needs macOS 26.6 or later.

```
git clone https://github.com/chrismathew3/rasp.git
cd rasp
./build.sh --install
```

The tests and the build take several minutes the first time. If the Mac has no Apple Development certificate, macOS asks for the permissions again after every rebuild.

# Next

Known problems and ideas, and what nobody has tried yet. The problems are small, and on the default setup none of them changes what anyone said. Where there's a file to look in, it's at the end.

## Notes written by Claude, OpenAI, Gemini or a local model

Rasp checks what these write against the transcript, and leaves out what it can't trace.

- A short quote stays with the wrong person when the name comes after it ("No idea," said Dana). Only the words before a quote are checked. `Sieve.swift`
- When the AI quotes a few words, Rasp puts in the whole sentence they came from. In the middle of a line, that can read oddly, as in: You said three years is "Three is longer than I wanted." `Sieve.swift`
- Inch marks (30" by 40") are read as quote marks. If there are four or more words between them, the whole point is dropped. `Sieve.swift`

## Names

- Telling several people on the other side of a call apart. The Mac gives Rasp their sound as one track, so everyone there is stored as the same unnamed voice. Only a call with one other person gets a name. Transcripts that came from Wispr Flow keep their numbered voices. `Events.swift`, `Calls.swift`
- When two people's names are the wrong way round in a transcript, you can swap them. If you type only first names, or type in small letters, both names can end up on one person. The fix is to compare first names and ignore capitals. `Fixes.swift`

## Dictation

- A correction after a full stop or question mark, with a whole phrase behind it ("Book it for two. No, three people from Dana's team"), stays as it was said. `Corrections.swift`
- Rasp checks that tidying didn't change your meaning. If a sentence has both a morning and an evening time, the check wouldn't notice AM and PM trading places. Apple's model got it right in all ten tries. `Faithful.swift`

## Calendar

- "Continue with Google" inside the app, so nobody has to go through System Settings. It needs a Google Cloud project that somebody owns, read-only calendar access, and Google's review before more than 100 people can use it. Until then, Google calendars come through the Mac's own accounts.
- Hiding one calendar. All of them count today, so a shared one can bring up somebody else's meeting. `CalendarReader.swift`
- macOS doesn't say which account is Google's, so Rasp takes any CalDAV account that isn't iCloud (Fastmail, say) for Google. `CalendarReader.swift`

## Live transcript

- Rasp uses one of Apple's two speech models here. It gives three or four words every 0.7 seconds. The other, `DictationTranscriber`, gives a word every quarter second but gets fewer of them right. Showing its words first, then settling on the better ones, would be steadier still, for twice the work. `LiveTranscript.swift`

## Installing

- A Developer ID certificate and Apple's notarizing. Until then, a zip downloaded in a browser won't open, and every update asks for the permissions again. `release.sh` and `release.yml` are ready for it, but nobody has run that part.

## Not tried yet

- A real call, sleep during a recording, a power cut, and pasting into many different apps.
- Claude, OpenAI and Gemini with a real key, and Ollama and LM Studio. Notes have been tried with Apple Intelligence and Claude Code.
- VoiceOver by ear, and every control by keyboard.
- Whether "Open at login" survives an update while Rasp has no Developer ID.

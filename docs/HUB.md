# Your own database

Rasp can send the meetings you keep to a server you run. Here is everything that server has to do.

## Connecting

Your server gives you one line, and you paste it into Rasp's Settings, under "Your own database":

```
https://meetings.example.com/#hos_a1B2c3D4e5F6g7H8i9J0k1
```

The part before `#` is the address. Only the scheme, host and port are used. It has to be `https`, or `http` on `localhost` or `127.0.0.1`. The part after `#` is the key: `hos_`, then 20 to 200 letters, digits, `-` or `_`. Rasp keeps it in the Keychain.

Every request has the header `Authorization: Bearer hos_...`. Give Rasp a key that can only do the three things below. It never reads a meeting back.

## The three requests

| Request | What it means |
|---|---|
| `GET /api/ingest/meetings` | Does this key work? |
| `POST /api/ingest/meetings` | Add these meetings, or replace the ones with the same `id`. |
| `DELETE /api/ingest/meetings/{id}` | Remove this one. It's fine if it was never there. |

The "Open" button in Settings opens `/meetings` on your server in the browser, or `/settings` when the key has stopped working.

## What a POST looks like

```json
{
  "version": 1,
  "device": "fluid-pill",
  "meetings": [{
    "id": "3f0c1c2e-6f0e-4a57-9d6b-0c6a5f1f9a11",
    "kind": "meeting",
    "origin": "fluid-pill",
    "title": "Garden plans",
    "startedAt": "2026-09-21T14:00:00.000Z",
    "endedAt": "2026-09-21T14:31:00.000Z",
    "people": [{ "name": "Rosa Lindqvist", "email": "rosa@garden.example" }],
    "notes": "## Decided\n- The fig goes by the south wall",
    "writer": "Claude",
    "jotted": "ask about frost",
    "transcript": [
      { "me": true, "start": 0, "end": 2.4, "text": "Where should the fig go?" },
      { "me": false, "voice": 1, "name": "Rosa Lindqvist", "start": 3.5, "end": 8, "text": "By the south wall." }
    ],
    "changedAt": "2026-09-21T14:33:10.250Z"
  }]
}
```

`fluid-pill` is there because Rasp was first called Fluid Pill. It stays, so meetings sent under the old name still match.

| Field | |
|---|---|
| `meetings` | Rasp sends one at a time. |
| `id` | A UUID in small letters. It never changes. |
| `kind` | `meeting` or `phone`. |
| `origin` | Where it was first recorded: `fluid-pill`, `wispr-flow` or `granola`. |
| `title` | Up to 500 characters. It can be empty. |
| `startedAt`, `endedAt`, `changedAt` | ISO 8601, with milliseconds, in UTC. |
| `people` | Up to 500. A name is up to 200 characters, an email up to 320. |
| `notes` | Markdown, up to 200,000 characters. |
| `writer` | What wrote the notes. Up to 100 characters. |
| `jotted` | What the person typed, as Markdown, up to 200,000 characters. It can be empty. |
| `transcript` | Up to 20,000 lines of up to 20,000 characters. |
| `me` | True for the person whose Mac it is. |
| `voice` | Tells the other voices apart: 1, 2, 3, up to 999. |
| `start`, `end` | Seconds from the start of the meeting, to a hundredth. |

`endedAt`, `email`, `notes`, `writer`, and a line's `voice` and `name` are left out when Rasp has nothing to put there. Characters are counted as UTF-16 units, as JavaScript does.

A meeting is sent again after every change. If the copy you have has a later `changedAt`, keep yours.

## What to answer

| Status | Rasp takes it as |
|---|---|
| `200` with `{"ok": true}` in the body | Done. Any other body counts as not reached, because a Wi-Fi sign-in page answers 200 too. |
| `401`, `403` | The key is wrong. Rasp stops and asks for a new line. |
| `400`, `413`, `422` | You won't have this meeting. Rasp goes on with the others and tries it again when it changes or the app is reopened. |
| `429` | Too much at once. Rasp waits as many seconds as `Retry-After` says, from 1 minute to 1 hour, or 10 minutes without it. |
| Anything else, redirects too | Not reached. Rasp tries again after 30 seconds, then waits longer each time, up to 15 minutes. |

## What's never sent

Sound, dictations, phone calls you chose not to keep, meetings that are still going, and any meeting with "Keep only on this Mac" ticked.

## Trying it

`.build/release/Rasp --life <line> <cookie>` sends made-up meetings to a server on `127.0.0.1` and checks they arrive. To read them back it also uses `GET /api/v1/meetings` and `GET /api/v1/meetings/{id}`, with the cookie you give it. In normal use, Rasp never calls those. `Sources/Rasp/LifeCheck.swift` shows what it expects.

## Why

A click on two rings in the player's bar starts a radio from the song that plays. You steer it by mood, or shuffle the whole library. The song that plays never starts again because of it.

## What changed

- **Rings and window** (`RadioRings.swift`): Calm, Balanced, Energetic, Shuffle library, Stop Radio.
- **Shuffle library** (`RadioMix.swift`): any song of the library, no artist or album twice in a row where the library allows it. It needs no add-on and works with nothing playing.
- **Moods** (`SuggestAddon.swift`): a thin loader for the private `eta-suggest` add-on. It runs off the main thread and is ended after 20 s. Without the add-on the window says "Suggestions add-on not installed".
- **Skips**: a skip under 5 s counts fully, one after 30 s a tenth, and skips in a row up to twice. A song heard to its end takes half back. This lasts as long as the radio.
- **Queue** (`ETAPlayer.swift`): the radio's songs stand right below the song that plays. The player gets the new queue in that song's last 0.3 s, or at once on Next.
- Up Next in the menu bar shows the radio's songs.

## Scope

Mac only. Windows parity is for later, and FEATURES.md is left alone, so the features check warns. The engine's logic isn't here.

## Tradeoffs

- etad can't add to its queue, and a start plays a song from its beginning. So the last 0.3 s of a song can be cut where the queue changes. A queue command in etad would remove that.
- Only an add-on signed by ETA starts, as with ETA Meta. An ad hoc build of `eta-suggest` has to be signed first: `make -C mac addon-suggest SUGGEST=<path>`.

## Blast Radius

With no radio on, playing goes the way it did. Skips and listens are added to `listening.jsonl`, unless `listeningLogPaused` is set. They have no `key` or `start`, so the listening log to come (#111) passes over them. Until that is merged, the app has no Pause or Clear for them.

## Verification

MAC_RESULTS

SCREENSHOTS

🤖 Generated with [Claude Code](https://claude.com/claude-code)

https://claude.ai/code/session_01XDrGa1Eyfp8VC8WgMSj9Yy

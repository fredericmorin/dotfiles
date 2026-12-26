# Stream Deck: what to know before changing it

Elgato Stream Deck + (8 keys, 4 dials with a touch strip), used on more than one Mac.
Setup for a new Mac is in `README.md`.

## Files

- `deck/`: my own plugin "Fred's Deck" (`in.fmor.deck`), native Swift, no dependencies.
  - `main.swift`: connection, events, mic, Claude usage, Herdr, shared drawing helpers
  - `brightness.swift`, `discord.swift`, `slack.swift`, `spotify.swift`, `volume.swift`: one topic each
  - `in.fmor.deck.sdPlugin/manifest.json`: the actions. `build.sh` compiles and packs.
- `layout/`: which action is on which key. Written by `layout.py save`; don't edit by hand.
- T1 also depends on `../claude/.claude/statusline-command.sh`, which writes `usage-limits`.

## Names and current layout

Keys are K1-K8 and dials D1-D4, left to right. T1-T4 is the touch strip above each dial.
In the MCP tools, columns and rows start at 0, so K5 is col 0, row 1.

| K1 mute mic | K2 brightness AUTO/25/50/100% | K3 empty | K4 mic in use, by which apps |
|---|---|---|---|
| K5 Herdr agent counts | K6 Discord room | K7 Slack unread | K8 open Spotify |
| D1 Claude 5h / weekly limits | D2 system volume | D3 Spotify song | D4 Spotify volume |

K8 uses Elgato's built-in "Open". Everything else is the plugin.

## Changing the plugin

1. Edit, raise `Version` in the manifest, run `deck/build.sh`.
2. `open deck/in.fmor.deck.streamDeckPlugin`. I have to confirm it in the app, every time.
3. Check that the version in `~/Library/Application Support/com.elgato.StreamDeck/Plugins/in.fmor.deck.sdPlugin/manifest.json` changed.
4. Errors from `log()` are in `~/Library/Logs/ElgatoStreamDeck/in.fmor.deck0.log`.

Test before installing: the plugin is a WebSocket client, so run the binary with
`-port N -pluginUUID T -registerEvent r -info {}` against a small local server, send `willAppear`,
`keyDown`, `dialRotate`, and look at the PNGs it sends back. Leave Discord out of such tests, or
point it at a fake: a second sign-in can invalidate the installed plugin's login.

## Changing the layout

Use the `streamdeck` MCP server (`generation_start` first, and again after the app restarts). Only the
page shown on the device can be edited. Removing or placing actions is immediate, with no undo.
Afterwards run `./layout.py save`. IDs differ per Mac, so look them up instead of reusing old ones.

## Facts that took a while to find

- Keys are 144x144 px. A dial's strip is 200x100 px, drawn as one image (`layouts/canvas.json`).
- The app refuses a plugin that has a `Category` but no `CategoryIcon`; the packer doesn't notice.
- Mic in use: ask CoreAudio per process, not per device, and ignore `com.apple.CoreSpeech`, which
  is "Hey Siri" and listens whenever sound plays. Apps count only while the mic is really open.
- iPhone mics and many monitors have no mute or volume control in macOS.
- Herdr: use `herdr-app ls`. `hc ls` keeps saying "done" for agents I already looked at.
- Spotify: AppleScript commands plus its `PlaybackStateChanged` notification. No account needed.
- Slack: only the Dock badge is available (number = DMs, mentions, keywords; dot = other unread).
  The plugin reads it with the same undocumented call as `lsappinfo info -long`, which is the way to
  check it (`-only StatusLabel` leaves it out). There is no official way to get to-dos or unread counts.
- Discord: local RPC with the `rpc` scope, which works because I own the app. `rpc.voice.read`
  fails with `invalid_scope`. Secret and login are in the Keychain (`streamdeck-discord*`).
- AUTO brightness (K2) follows the built-in screen in nits, read from `IOMFBBrightnessLevel` / 65536
  (undocumented). Elgato publishes no nits, so I matched the deck to the screen by eye: 25% = 61,
  50% = 242, 100% = 480 nits (`brightnessCurve`). My Mac was at or near its maximum at 480.
- Plugins can't set the device's brightness, so K2 calls the app's own MCP server, which has to be on
  (Preferences > AI > HTTP server). Elgato's Multi Action could do it too, but always flashes a green
  check mark. Plugins can't change pages of my profile either.

## How updates work, and what they cost

The timers are at the end of `main.swift`. Costs are in other apps too, so measure those as well.

- Mic: each process asked costs `coreaudiod` time, so all of them are asked only while an input device
  is running. "Hey Siri" doesn't count as running. Listeners on audio processes miss changes: keep polling.
- Spotify: every second only volume and position. Title, artist and play state are read for 3 seconds
  after an announcement. Creating an `SBApplication` takes 10 ms, so it is kept while Spotify runs.
- Herdr: `hc events` only says when to run `herdr-app ls` again: for 6 seconds, because the window can
  be behind the event, plus every 30 seconds in any case.
  Without `hc events`, it runs every 2 seconds.

## How I like to work on this

- Show mockups first, with real icons and several situations, and open them in Preview.
- No paid plugins. Build it here instead.
- Icons fill the whole key. Red means "needs attention" or "mic is live".
- This repo is public: no serial numbers, tokens or client IDs. `layout.py` strips the serial number.

# DotStudio's remote

Another app on this Mac can show DotStudio's controls instead of its menu bar item. NotchTune does,
in the notch. This is what the two say to each other. The app side is App/Remote; nothing here goes
through the AI bridge (`.ai-bridge.sock`): its gates, notices and Undo are for assistants, and these
are the user's own clicks.

## Finding each other

- `DotStudioRemote` in DotStudio's Info.plist is the protocol's version (integer, now `1`). An app
  without the key can't be connected to.
- DotStudio listens on `<store>/.remote.sock` (Unix domain, stream, mode 0600), where `<store>` is
  `SharedStore.appBaseDir` (`~/Library/Application Support/DotStudio`, or `DOTSTUDIO_STORE_DIR`).
- The connection stays open for as long as the other app wants the controls. Closing it, quitting and
  crashing all look the same to the other side, and that's the point: **DotStudio's menu bar item is
  away only while a connection with `holdsMenu` is open**, so there's always a way to its controls.
- Launched with the argument `--in-background`, DotStudio starts as it does at login: no window.
- With Settings › General › Keep running in the menu bar off, DotStudio usually quits with its last
  window. It stays open while a connection holds the menu; once none does, it's back to the usual rule
  after ten seconds (the other app may only be restarting).
- After `update` has restarted DotStudio it opens its window, as it does from the menu bar, and the
  other app connects again.
- Only NotchTune may connect. Before `hello` is answered, the caller's code signature is checked
  (App/Remote/RemoteCaller.swift has the requirement); any other app is hung up on.

## Messages

One JSON object a line, UTF-8, newline-terminated, both ways. Unknown keys, ops and events are
ignored, so either side can be newer. At most 1 MB a line. UUIDs are strings. Optional keys are left
out rather than null.

### To DotStudio

The first line must be `hello`; anything else closes the connection. A client that hasn't said it in
5 seconds is let go.

| `op` | Keys | Does |
| --- | --- | --- |
| `hello` | `protocol` (1), `client` ("NotchTune"), `version`, `holdsMenu` (bool) | Answered with `welcome`, then `state`. |
| `holdMenu` | `on` | The menu bar item goes away, or comes back. |
| `refresh` | | The tab came up. DotStudio looks again at what may have changed without saying so (the screensaver setup); a `state` follows if anything did. |
| `stills` | `styles` ([UUID]) | Answered with one `still` each, as they're ready. |
| `playScreensaver` | `style` | As "Play as Screensaver ▸ …". |
| `setWallpaper` | `style` | As "Set as Wallpaper ▸ …" (starts it if it's off). |
| `followScreensaver` | `on` | As "Same as Screensaver". |
| `pauseWallpaper` | `on` | As "Pause Wallpaper" / "Resume Wallpaper". |
| `stopWallpaper` | | As "Stop Wallpaper". |
| `lyrics` | any of `style`, `onScreensaver`, `onLockScreen`, `onDesktop`, `overWindows`, `keepsAwake`, `size` | As the Lyrics menu; only the keys that are there change. `size` is clamped. |
| `lyricsDisplay` | `display`, `on` | As Lyrics ▸ Displays ▸ …. |
| `answer` | `notice`, `button` | Presses a notice's button. |
| `open` | `page`: `main` (default), `settings`, `setup`, `lyrics` | Opens that window, in front. |
| `update` | | As "Check for Updates…" / "Restart to Update". |
| `quit` | | Quits DotStudio. |

What the menu greys out does nothing: `overWindows` while they're off the desktop, `keepsAwake` and
`lyricsDisplay` with no lyrics window on, `onLockScreen` when `canLockScreen` is false. A style that's gone
is answered with `failed`. `size` 1 is Reset.

### From DotStudio

- `{"event":"welcome","protocol":1,"version":"1.9.1"}`
- `{"event":"state", …}`: everything below, whole, at first and after every change to any of it (changes
  that come together are sent once, no more than ten a second; nothing is sent when nothing changed).
- `{"event":"still","style":UUID,"stamp":"…","jpeg":"<base64>"}`: 448 × 280. `jpeg` is left out if it
  couldn't be drawn.
- `{"event":"failed","op":"…","message":"…"}`: a sentence for the user.

```json
{
  "event": "state",
  "setup": "ready",
  "styles": [{"id": "UUID", "name": "Tidewater", "kind": "scene", "stamp": "1f0c…"}],
  "screensaver": {
    "now": "UUID", "lineup": ["UUID"], "night": "UUID",
    "displays": [{"name": "Studio Display", "style": "UUID"}]
  },
  "wallpaper": {
    "isOn": true, "style": "UUID", "follows": false, "isPaused": false, "status": "Paused on battery",
    "displays": [{"name": "Studio Display", "style": "UUID"}]
  },
  "lyrics": {
    "style": "sky",
    "styles": [{"id": "sky", "name": "Sky", "family": "Drawn by the Words", "isPinned": true}],
    "onScreensaver": true, "onLockScreen": false, "canLockScreen": true, "onDesktop": false,
    "overWindows": false, "keepsAwake": true, "size": 1.0, "minSize": 0.6, "maxSize": 1.6, "step": 0.1,
    "displays": [{"key": "…", "name": "Studio Display", "isOn": true}]
  },
  "notices": [{"id": "newDisplay:KEY", "text": "Studio Display connected", "detail": "DotStudio isn't its screensaver yet",
               "buttons": [{"id": "setUp", "title": "Set Up…"}]}],
  "update": {"canCheck": true, "isReady": false}
}
```

- `setup`: `ready`, `notInstalled` or `notChosen` (as the menu's first lines).
- `kind`: `scene` or `look`. `stamp` changes when the still would look different for a reason other
  than the time or the weather, and is the same from one launch to the next, so stills can be kept.
- `screensaver.lineup` is what plays by day, in order; more than one rotate. `night` only if set.
- `screensaver.displays` and `wallpaper.displays` are there only when some display plays a style of its
  own (as in the menu, one line per display); `wallpaper.style` is what the desktop shows, or, while
  it's off, what starting it would show.
- `wallpaper.status` is the menu's status line, when there is one.
- `lyrics.displays` is there only when the menu offers Displays.

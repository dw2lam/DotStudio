# Changelog

## 1.9.1 — In the notch

![DotStudio's tab opening in the notch: another style on the desktop, paused, then the first one again](https://dotstudio.davidlam.online/media/whatsnew/1.9.1.webp)

### New
- **DotStudio in NotchTune.** [NotchTune](https://github.com/dw2lam/NotchTune), the app that lives
  in the notch, now has a tab for DotStudio: pause your wallpaper, change what's playing, and set
  the screensaver and lyrics. NotchTune 2.6.2 or later asks to connect it.
- **One less menu bar icon.** While NotchTune is connected, DotStudio's icon is away, and it's back
  the moment NotchTune isn't. To keep both, turn off Hide the menu bar icon while NotchTune is
  connected in Settings › General.

### Changed
- With Keep running in the menu bar off, closing the window no longer quits DotStudio while NotchTune
  is connected.

### Fixed in the second build of 1.9.1 (December 24)
- DotStudio could crash every time it opened if debug logging was on and NotchTune had its controls
  the last time it ran.

## 1.9.0 — Lyrics, redrawn

![Turning a knob through the redrawn lyrics styles, then the lock screen and the desktop](https://dotstudio.davidlam.online/media/whatsnew/1.9.0.webp)

### New
- **Sky,** a new lyrics style. Each word gathers out of a soft, slow sky as it's sung, and every
  finished line drifts off to become one of its clouds.
- **Lyrics follow the song.** All 18 styles react to held notes, the chorus and long breaks, each
  in its own way. In Drift, a held word grows out of the wall and the chorus fills it.
- **Five styles redrawn to look like the real thing:**
  - **Messages:** bubbles in a phone's own proportions, with typing dots and Delivered.
  - **Walk:** a city map at night with street names, parks and places. The words are on the
    directions card, and a break zooms out to the whole walk so far.
  - **Payments:** a wallet with the song's card, what you've spent, and a payment for every line.
  - **Notifications:** glass notifications under a big clock, and a player during breaks.
  - **Stack:** light sweeps through each word as it's sung, over the album cover's drifting colours.
- **A title card** opens each song, and choruses pick up a second colour from the album cover.
- **A new picture for songs without a cover,** like when Spotify's DJ is talking.

### Changed
- Stack lines up on the left and has the album cover's colours behind it. To change that, use Behind
  the lyrics in Settings › Music.
- No more film grain over album covers, with or without lyrics.
- Messages and Payments tell the time the way your Mac does, 12 or 24 hours.

### Fixed
- Turning music off for one display, or keeping it to another, now turns off that display's lyrics
  too. A smaller copy of them could stay on the desktop.
- More songs light up at the right moment. When a song only has times for its lines, DotStudio now
  takes the times of its words from another release of the same song, if one has them.

Songs that are only timed line by line get a gentler version of these effects.

### Fixed in the second build of 1.9.0 (December 22)
A review of the whole app, and the bugs it found:
- **Lyrics**
  - Changes made in the menu bar's Lyrics menu are kept after you quit.
  - Repeat no longer stutters at each new line with two or more displays.
  - Lyrics hidden on one display can be turned back on when it's the only one connected, and the
    other displays of a span no longer show just part of the words.
  - Branch, Constellation and Walk look right after you skip back or a long break.
- **Wallpaper**
  - Turning it off and on again keeps its own style.
  - Clocks with a sweeping seconds hand stay on time in Low Power Mode.
  - Each Space gets its own desktop picture back when the wallpaper stops.
  - Film scenes and videos that aren't on screen stop playing, which saves power.
- **When rules** keep going past 30 minutes, and editing one keeps the parts you didn't change.
- **Your library** is never replaced when it can't be read, and an update that runs out of disk space
  leaves the screensaver you have.
- **Shared styles** are checked more closely when you import them.
- **Privacy:** an API key you save for a signal stays with the address you entered it for. Report a
  Problem opens a blank GitHub page, and you paste the report in yourself.
- **Undo** after an assistant's change keeps what you've changed since.

## 1.8.2 — Lighter, and easier to set up

### Changed
- **Setup on macOS 27.3.** Guide Me now asks macOS to let DotStudio see System Settings, and nothing
  else, until tomorrow. Its steps match your version of macOS.
- **Lighter.** The live wallpaper keeps less memory after crossfades, Looks, music and lock screen
  pictures, and closing the gallery frees what it was using. The app also wakes your Mac less often
  when no song is playing, or while the wallpaper is covered.

### Fixed
- On macOS 14 and 15, setup opens the Screen Saver page and shows the three clicks those versions
  need.
- A song that starts after a quiet spell shows up right away instead of up to a second later.

## 1.8.1 — Lyrics across your displays

### New
- **Lyrics span.** When your displays span, lyrics use the whole span instead of one display. This
  works on the screensaver, the wallpaper, the desktop and the lock screen. Messages puts each side
  of the conversation on its own display, Payments splits the total from the cards, and most other
  styles get bigger or wider. On the screensaver and wallpaper, a display that doesn't line up with
  the others, like a laptop under two monitors, shows the song instead.

### Fixed
- DotStudio now tells you when a display is still set to macOS's own screensaver. A newly connected
  display can start out that way, so a spanned screensaver was missing a piece with no explanation.

## 1.8.0 — Lyrics

![Turning a knob through the lyrics styles, then the lock screen and the desktop](https://dotstudio.davidlam.online/media/whatsnew/1.8.0.webp)

### New
- **Lyrics.** Play a song in Spotify or Apple Music and every word lights up as it's sung. Go to
  Settings › Music and set Show music to **Lyrics**.
- **17 styles:**
  - **Moving type:** Drift, Lens, Stack.
  - **Album art:** Zoom Blur, Expand, Repeat, Close-Up, Slices, Orbit.
  - **Drawn by the words:** Terminal, Branch, Web, Constellation.
  - **On a phone:** Messages, Payments, Walk, Notifications.
- **On your screensaver, lock screen or desktop.** Turn on the last two in Settings › Music. On the
  desktop, lyrics sit behind your windows, or float above them if you like.
- **Pick what's behind the words:** your wallpaper, black, or the album cover.
- **Make it yours.** Change the font, size and colours, or match the album cover.
- **Fix the timing.** If the words run early or late, nudge them for that song. Songs that Spotify's
  DJ cuts short get their lyrics too.

Words come from LRCLIB, a free community library. With lyrics on, each song's title, artist, album
and length are sent there to find them. Some songs are only timed line by line, so their words are
estimated. Songs without lyrics show as Album.

## 1.7.4 — Lighter on the GPU

### Improved
- **Much less GPU work on big multi-display desks.** On three displays (two 6K, one built-in) the
  live wallpaper went from maxing out the GPU and dropping frames to about 40% GPU at a steady
  frame rate:
  - Displays showing the same style at the same size now share one drawing instead of each drawing
    its own.
  - Soft, slow-moving styles (Currents, Liquid Chrome, Lava Lamp, Soap Film and others) draw at a
    lower resolution and scale up, where you can't tell the difference.
  - Under Auto, slow styles play at their natural frame rate (30 or 60 fps) instead of always 120.
    A frame rate you set on a style still wins.
  - No display draws more than 4K per frame; 5K and 6K panels scale up from it. Clocks, DVD Pong
    and Looks stay at full resolution.

## 1.7.3 — Displays, simpler

### New
- **Settings › Displays, redesigned.** Click a display on the map to see its options right there:
  what its screensaver and wallpaper show (a style, a colour, a picture or Off), whether it spans
  with another display, and More for frame rate, quality, music and the lock screen picture.
  ⇧-click several displays to span them. No more "How they play" switch to pick first.
- **Swipe to delete a setup.** Swipe a saved display setup on the trackpad to reveal Delete, or
  right-click it to Rename or Delete.
- Displays that aren't connected no longer show in Settings › Displays (their settings are still
  remembered for when they're back).

### Fixed
- Full Screen music across several displays is sized for each display again, and the album art
  continues cleanly across screens of different sizes.
- Music set to one display no longer spreads across a span.
- When you skip a track while paused, the album cover changes too, not just the title.
- The alignment grid no longer stays on screen after arranging displays or when Settings reopens.
- The menu-bar icon is the same size as the system's icons, whichever one you pick, and no longer
  shifts when the wallpaper starts or stops.

## 1.7.2 — Every display, your way

### New
- **What each display shows.** In Settings › Displays, each display's screensaver and wallpaper
  can each play a style, a solid colour, a picture (one of yours or a built-in photo) or nothing
  at all. A colour or picture costs no power: it's drawn once and then left alone.
- **Span what you want.** A span can cover the screensaver, the wallpaper or both. Spanning just
  the wallpaper lets each display keep its own screensaver.
- **Mix on one desk.** Span two displays and give the third its own style, a colour, a picture,
  or turn it off.
- **Music where you want it.** Show music on every display, or on one. While it plays, the
  other displays can keep playing, continue the music's backdrop as one picture, spread the album
  art across them, or go dark.

### Fixed
- The screensaver no longer stutters when several displays play at once. Each display now plays
  at a rate its screen can show evenly, one display can no longer hold up another, and displays
  playing the same style move in step.
- A spanned screensaver no longer pauses on its first frame.
- A light band under the menu bar over the live wallpaper is gone: each covered display's
  desktop picture now matches what it plays, and your own picture comes back when the wallpaper
  stops or is off on that display.
- A display with its wallpaper off no longer gets a lock-screen still as its desktop picture.

## 1.7.1 — Every display

### New
- **Span across.** Stretch one wallpaper or screensaver across several displays, sized to the
  real screens, so a picture lines up from one to the next. Drag the displays into place on a
  map of your desk in Settings › Displays; bezels and different screen sizes are taken into account.
- **Music on a span.** In Full Screen, the album art fills the whole span and fades out from the
  main display, while the cover and song sit on the display you pick. Compact can sit anywhere
  across the span.
- **Settings that belong to the display.** Choose Same on each, Different on each or Span across.
  Each display remembers its own style, wallpaper, frame rate, quality, music and lock-screen
  picture by its name, so plugging it back in brings its settings back.
- **Desk setups.** DotStudio remembers each set of displays you use, such as at home or at work,
  and switches to that setup when you plug them in. When a display it hasn't seen connects, it
  can ask you, play what the others play, or leave it alone.
- **Settings › Displays** is always in the sidebar. With one display, it shows what Span across
  does when you connect another.

### Fixed
- The setup guide no longer says no screensaver is chosen when an Aerial is set as the screensaver.

## 1.7.0 — Middle-Aged Engineering

![Middle-Aged Engineering, assembled](https://dotstudio.davidlam.online/media/whatsnew/1.7.0.webp)

### New
- **Middle-Aged Engineering, the new look.** DotStudio now looks and feels like a small piece of hardware:
  aluminium dials with coloured caps, slim keys that press down, green switches, and panels
  set out like a console. It's the new default; Classic is one click away in
  Settings › General › Theme.
- **Dials in the editor.** A style's number settings are rotary dials now. Drag up or down,
  scroll, or use the arrow keys (⌥ for fine steps); double-click to go back to the default.
  Each turn ticks under your fingers on a trackpad.
- **Light, Dark or Auto.** Pick the app's look in Settings › General › Mode, in either theme.
- **Theme films.** Settings › General shows each theme as a short 3D film, so you can see
  what you're choosing.
- **What's New.** After an update, DotStudio shows what changed, once. Every release's notes
  live in Settings › Updates.
- **Adjust.** Brightness, contrast, saturation, exposure, highlights, shadows, warmth, tint,
  vibrance and fade for any style, from one Adjust key beside Add Effect in the editor.
- **Music on your wallpaper.** The Wallpaper card has its own Music key: show the song on the
  live wallpaper too, compact or full screen. Paused, the wallpaper holds its picture but the
  song keeps changing.
- **Dropdowns that match.** In the new look every menu opens as its own panel, not a stock
  macOS menu.

### Changed
- The Screensaver and Wallpaper panels are clean tiles with clear names; the filters and each
  section sit in their own boxes.
- The MCP menu is one simple column: add to Claude Desktop, copy the command for Claude Code
  or other apps, try an example, and the two AI switches.
- Bigger, easier-to-hit buttons and switches.
- Music's Corner is now Compact, and it can sit in any corner, the middle of the top or bottom
  edge, or the very centre.
- The wallpaper's Pause key lights amber while it's paused.
- The window's header shows the dotted DotStudio wordmark and the version.

### Fixed
- The window title no longer shows twice.
- After reordering layers, the colour picker kept editing the layer that used to be in that
  spot.
- In the new look, the header no longer fills in when you hover it, and no band draws over the
  filter row as it pins under the header.

## 1.6.8 — Frame rate, your way

### New
- **Frame rate, per power source.** Plugged in and On Battery each have their own frame rate,
  set on one draggable range — on battery up to 120 fps too.
- **Forced, Dynamic and Reactive:**
  - **Forced** always plays at the limit.
  - **Dynamic** eases off while your Mac's CPU or GPU is busy and comes back when it settles.
  - **Reactive** eases off while you type, click or scroll in another app and comes back a few
    seconds after you stop.
  - For Dynamic and Reactive, drag the range's left handle to set the lowest they ease down to.
- **Smoother Settings:** previews play at your display's full rate and fade between states;
  pickers animate on hover and selection.

### Changed
- **Power Saving sets the limit; each style picks its rate under it.** A style's Frame rate
  (Customize) can be Auto — the limit — or its own rate, which the limit caps. The editor says
  what it really plays at, plugged in and on battery. Styles in a library that had a Power
  Saving frame rate become Auto, so nothing plays any differently.
- Battery's Efficient playback now means lower resolution; its frame rate is the one you set.
- Plugged In and On Battery have coloured headers that say what each is set to.
- Presets updated: Best Quality (120, 60 on battery), Balanced (up to 120, Dynamic; 30 on
  battery), Battery Saver (up to 60, Reactive; pauses on battery).

## 1.6.7 — Field and Butterflies

### New
- **Field** — rolling hills and long grass moving in the wind; by night a full moon, stars and
  the odd shooting star.
- **Butterflies** — butterflies over a daisy meadow among swaying trees; by night they glow
  under the moon, with fireflies.
- Both are photoreal, rendered in Blender at 60 fps, with a day and a night version that switch at
  sunrise and sunset — or pick Always day, Always night, or Match Light/Dark mode in Customize.

### Improved
- Live tags shrink to icons when a style's name needs the room; film scenes say whether they're
  re-lit live (Live sky) or switch between day and night versions (Day & night).
- A style's editor shows only settings that do something for it.

## 1.6.6 — Make it yours

### New
- **Customize, right where you are.** A Customize button on the Screensaver and Wallpaper cards
  and on any style you hover or select opens its editor in one click.
- **Themes.** Every scene's editor has one-click colour themes — Blue, Neon, Sunset, Forest and
  Monochrome — that keep the scene's look while changing its colours. Lava Lamp adds Multicolour.
- **Live tags.** Styles that follow your real weather or the real sun say so ("Live weather",
  "Live sky") and lead the gallery, Golden Hour first.

### Fixed
- **Lava Lamp** no longer shows thin lines down the left and right of the glass.

## 1.6.5 — Power saving, your way

### New
- **Power Saving presets.** Best Quality, Balanced or Battery Saver set everything at once —
  change anything after and it's yours.
- **One frame rate for everything.** A single slider (15 · 24 · 30 · 60 · 120 fps) for the
  screensaver and the live wallpaper, instead of each style's own. Battery and Low Power Mode
  still cap it lower.
- **When another app is focused** — Keep Playing, Slow Down (20 fps, lower resolution) or Pause,
  set separately plugged in and on battery. Click the desktop and it plays again.
- **Settings lives in the main window** as a sheet, so it works in full screen, with a sidebar of
  panes and little animated pictures where a setting is easier to see than to read.

### Improved
- **Clearer onboarding.** A bigger welcome, with every step cut to one short line.
- **A real setup helper.** Beside System Settings, a card shows each of the five clicks with a
  picture; Settings › Screensaver shows the same card.

## 1.6.4 — A lighter gallery

### Improved
- **Smooth scrolling.** The gallery no longer plays a live preview inside the scrolling page (the
  Screensaver card shows a still; Preview still plays it full screen), and the glass, frost and
  per-tile shadows that were redrawn on every frame of a scroll are gone. Opening the gallery is
  also much quicker.
- **A calmer layout.** The Screensaver and Wallpaper cards are lighter: their settings are quiet
  rows instead of boxed keys with lights, and the wallpaper's Play · Pause · Off is one labelled
  Playback row. Sync works as before. Big windows show more tiles at a normal size instead of
  scaling everything up.
- **Clearer tile buttons.** Hovering a style now shows **Screensaver** and **Wallpaper** buttons
  — checked while it plays there — instead of unlabelled icons. **Set as Both**, the playlist,
  Preview and Edit are in the **…** menu.

### New
- **Choose the menu bar icon.** Settings › General › Menu bar icon: eight icons, each filled
  while a live wallpaper plays.

## 1.6.3 — Bloom in black

### New
- **A black theme for Bloom.** Blue Bloom, Baby's Breath and White Anemone have a Theme setting:
  their own sky colour, as before, or black — the flower, its cells and glow unchanged.

### Fixed
- **Blue Bloom's petals are never cut off.** When the flower turned well away, its petals could
  stretch out and be clipped along a circle, with a sliver of a second flower showing at the edge.
  The petals are now drawn exactly at every angle.

## 1.6.2 — Commute, lit live

### Improved
- **Commute, sharper and lit live.** The train film is re-rendered at 2560×1600 — finer detail
  everywhere — as light layers, so the sun, sky, cabin lights and city glow are mixed live: any
  time of day and every weather instead of four fixed clips.
- **Live-lit films use less power.** They're drawn at their own 24 fps where the display allows,
  relight only when the picture or the light changes, and draw each frame with less work —
  about a third less GPU time in clear weather, a little less in rain and snow, the same picture.
- **Faster film renders.** Film scenes render several times faster in Blender (a shadow the
  scenes never used was being redrawn for every sample), with the same picture.

## 1.6.1 — Fixes

### Improved
- **The Library follows a When rule.** While a rule is playing, the style it plays says "When"
  in the gallery, and the playlist's own badges wait until the rule ends.
- **Find your city with the keyboard.** In Settings ▸ Weather ▸ Location, the arrow keys move
  through the results, Return picks one and Escape closes.
- **The place you picked, by name.** The weather status line now names the place you set
  yourself, instead of the nearest area macOS finds.
- **Commute at night.** The city's lights now show in full in the live-lit version of the
  film, like the night render.
- **Less weather fetching.** A style pinned to one weather condition no longer makes DotStudio
  fetch the live weather.

### Fixed
- **Open at login** in Settings now shows the real state, including after an assistant or
  System Settings changes it.
- **Assistants follow the same rules everywhere.** Whether DotStudio is open or closed, an
  assistant's changes go through the same checks and give the same answers. Some edge cases used
  to differ: unpinning a display that isn't connected, the name of a duplicated style, deleting
  the wallpaper's own style while it follows the screensaver.
- **Signals are safer.** An assistant can no longer make DotStudio fetch from your home network
  by using a web address that leads there, and it can't point a signal that holds your API key
  at a different server — only you can, in Settings ▸ Signals.

## 1.6.0 — Live light, every kind of weather, and your own signals

### New
- **Commute, relit live.** Film scenes can now be rendered once per light source — the sun,
  a low sunset sun, the sky, the cabin lamps, the city's lights — and DotStudio mixes them live
  from your real sun and weather. Every time of day blends smoothly into the next, with no
  cuts between clips.
- **Every kind of weather.** Drizzle, rain, heavy rain, thunderstorms with gentle lightning,
  snow settling on the glass, sleet, fog with condensation, partly cloudy light that comes and
  goes. Scenes with a Weather menu now offer every condition (Drizzle, Heavy Rain and Sleet are
  new), and film styles get one too.
- **Signals and When rules (beta).** Settings ▸ Signals lists live values DotStudio can watch:
  the weather, the sun, the time, your battery, music — and your own, from a web address that
  returns JSON (like an air-quality service) or a file your own scripts write. On the Screensaver
  card, a When rule plays a style while a condition holds: "When it's snowing, play Snowfall."
  API keys stay in your Keychain.
- **Live inputs for Custom Scenes (beta).** A scene can declare inputs like "Air quality", and
  you connect each to a signal in the Inspector — it then changes with the real value.
- **Settings over AI (beta).** The assistant can also read and change DotStudio's own settings when
  you ask — the music card, the live wallpaper's quality and battery behaviour, how often the
  playlist changes, the crossfade, live weather, updates — and press the setup buttons for you
  (install the screensaver, open the setup guide and Guide Me). The things macOS owns, like which
  screensaver is chosen, stay yours to click; it takes you to the right place.
- **Set your own location.** Settings ▸ Weather ▸ Location shows where DotStudio thinks you are
  — for the live weather, the real sun and stars, and Universe's marker — and Change… finds
  your city (or takes coordinates). Handy on a VPN, which can put you in the wrong city; once
  set, DotStudio stops looking your location up. If the usual lookup is down, a second one
  is tried before giving up.

- **Clearer AI setup.** The MCP button and Settings ▸ AI start with what's recommended — an AI
  app, Blender for film scenes, live weather — each with a tick when it's done, then what an
  assistant can do and how long each kind of request takes, with example prompts to copy.

## 1.5.0 — Commute, and make your own with AI (beta)

### New
- **Commute.** A short film: a penguin in a suit dozes on the train home while the city slides
  by. Ray traced in Blender and looping seamlessly, it follows the real sun — bright day,
  golden hour, the city lit up at night — and switches to rain on the windows when it's
  raining where you are.
- **Penguin.** A little penguin on a glowing LED panel: it waddles, waves, belly-slides, dances
  and dozes off by its igloo, under snow, stars and a rippling aurora at night or a bright sun by
  day. Every part of the scene can be switched off, and you can swap in your own character image.
- **Make your own with AI (beta).** DotStudio now includes an MCP server, so an assistant like Claude,
  Cursor or VS Code can design screensavers with you. It reads DotStudio's style guide (and any
  guides of your own, like a brand guide), builds styles from the scenes and looks, shows you
  previews, checks how hard each one works your Mac, and — only when you ask — sets it as your
  screensaver or live wallpaper. Every change it makes shows a small notice with Undo. Set it up
  in Settings ▸ AI (one click for Claude Desktop); a switch there keeps the AI from changing
  what plays at all.
- **Custom Scenes (beta).** An assistant can also write a brand-new scene for you: DotStudio compiles
  it on your Mac and plays it in the screensaver, the live wallpaper and the gallery like any
  other style, with its own settings in the Inspector. Scenes can be smooth shader art, an LED
  panel of dots or pixels like Bloom and Penguin, or a port of a Shadertoy you wrote (that
  engine downloads the first time it's needed). If a scene can't be drawn, its style shows a
  calm gradient and the Inspector says why.
- **Films over AI (beta).** With Blender installed, an assistant can render film scenes like Commute
  for you — stills to try ideas, then a looping film for your screensaver or wallpaper.

### Fixed
- Clock styles in the gallery, and a live wallpaper holding a still frame (On Battery: Still,
  Low Power Mode), could show the previous minute for a whole minute. In the last instant of
  an hour, a clock could also flash the next hour.

## 1.4.6 — A style for each display

### New
- **A different style on each display.** Pick a style for the screensaver or the live
  wallpaper on one display only, with Set as Screensaver on ▸ and Set as Wallpaper on ▸.
  Styles in use show which display they're on. With one display, nothing
  changes.
- **A new installer.** The disk image now opens as a designed window: drag DotStudio to
  Applications, with a How to Install guide beside it and the first-launch step
  (System Settings › Privacy & Security › Open Anyway) printed right there.
- **Show What's Playing** is now its own step in the welcome tour.
- **Bloom Dots.** Bloom can now be drawn as round LED dots, every dot the same size.
- **Guide Me in System Settings.** The setup guide can now point at the exact control to
  click — Wallpaper, Screen Saver…, the Other section, DotStudio, Done — with a glowing ring
  right in System Settings, and moves on by itself as you click. It never gets in the way of
  your clicks. It asks once for Accessibility permission (it only reads System Settings, and
  only while the guide is open); without it, the illustrated guide works as before.
- **Move to Applications.** Opened straight from the disk image or Downloads, DotStudio offers
  once to move itself into Applications and reopen — updates and Open at login need it there.

### Changed
- **Low Power Mode shows your wallpaper.** A live wallpaper turned on in Low Power Mode used to
  draw nothing until Low Power was switched off. It now draws a still frame (a clock turns over
  once a minute), and the card says "Still — Low Power Mode".
- Full Screen music uses smaller type, with the artist sitting closer under the title.
- Bloom steps evenly at 24 fps in the screensaver too, and at 12 when it needs to save power.
- Meadow and Tall Grass in live weather draw at a size that keeps 5K displays smooth.

### Fixed
- An imported or hand-edited style with impossible values (not-a-number, infinity, huge
  numbers) could crash the app or the screensaver. Values are now kept in range when a
  library is loaded.
- Time Lapse no longer jumps once an hour, and Follow the Sun stays continuous.
- Bloom's captions step aside instead of running into the flower, and a rare dark speck at a
  leaf's tip is gone.
- Full Screen music's Album layout stays inside the screen's safe area; with Increase
  Contrast on, the artist, album and times are easier to read.
- The library's filter chips fade only at the edge you can scroll toward.
- The setup guide keeps clear of System Settings' buttons on smaller displays and never grows
  taller than the screen.
- "Start DotStudio at login" is now suggested the first time a song shows on your screensaver
  (music is on from the start, so it was never offered for music before).

## 1.4.5 — Meadow and Bloom

### New
- **Meadow.** Wildflowers at your feet and rolling hills under big summer clouds, with a fine
  film grain. Follows the real sun, moon and your weather. Also **Tall Grass**: low in long
  grass, backlit at golden hour. (Rolling Hills and Hillside are in File › Add Built-in Styles.)
- **Bloom.** A single flower swaying in a breeze, set in tiny letters or glowing LED dots at
  24 fps: **Blue Bloom** (a blue poppy on a deep-to-powder blue sky) and **Baby's Breath**.
  White Anemone is in Add Built-in Styles.

### Changed
- **Tidewater is now Golden Hour.** They were the same scene; Follow the Sun is Golden Hour's
  setting. An untouched Tidewater leaves your library, and if you were using it, Golden Hour
  takes its place with Follow the Sun on. An edited Tidewater stays.

### Fixed
- More of the layouts that could crash on macOS 26 and earlier (Settings rows, banners, the
  filter chips) no longer swap controls while the window lays itself out.

## 1.4.4 — Stability

### Fixed
- **Crash on macOS 26 when opening a style.** Opening the editor (double-click a scene, or
  its Edit button) could crash DotStudio on macOS 26: the colour wells in the editor kept
  re-laying the window out. They now pick their layout without measuring mid-layout.
- The screensaver plays black instead of crashing if the library is empty, and the renderer
  falls back to black instead of crashing if the GPU can't create a resource.

### New
- **Crash reports.** If DotStudio ever quits unexpectedly, the next launch shows what
  happened and offers to send a report (opens a pre-filled GitHub issue — nothing is
  uploaded automatically). Help › Report a Problem… does the same any time.
- **Safe mode.** After repeated crashes at launch, DotStudio starts with live previews and
  the live wallpaper paused, with a button to start normally.

## 1.4.3 — Setup, battery and the lock screen

### New
- **Guided setup.** An animated walkthrough of System Settings › Wallpaper › Screen Saver…
  › Other › DotStudio, with a checklist that ticks itself: installed, chosen (on every
  display), "Start Screen Saver when inactive", and a warning when your display sleeps
  before the screensaver starts. Open it any time from Help › Set Up Screensaver….
- **Open at login** is on by default in setup, and DotStudio offers it once when you turn
  on the wallpaper or music.
- **Lock & login screen picture** (optional): DotStudio sets a still of your wallpaper as
  your Mac's picture, refreshed when it locks. Turning it off restores your picture.

### Better on battery
- The live wallpaper's new **On Battery** setting: Efficient (default — 20 fps at a lower
  resolution, about 70–80% less GPU work), Full or Still.
- The screensaver runs at 24 fps and a lower resolution on battery, 15 fps at half
  resolution in Low Power Mode, and its System Settings preview is much lighter.

### Fixed
- The wallpaper no longer cuts out when you switch desktops.
- The screensaver's thumbnail in System Settings shows Liquid Chrome.

## 1.4.2 — Three new clocks

### New
- **StandBy.** The time in huge, bold rounded digits, readable from across the room,
  turning deep red after sunset.
- **Minimal.** Thin, quiet time with the weekday and date set beneath it.
- **Chronometer.** A classic wristwatch dial: sunburst finish, polished indices,
  a sweeping seconds hand and a date window.

### Retired
- Sunray, Opaline, Pipeworks, Brass Pipes, Light Tunnel, Hex Tunnel, Fireflies and
  Blue Hour. They're removed from your library unless you edited them — an edited copy
  stays and keeps working. Anything that pointed at a removed style (your current
  style, night style, rotation or wallpaper) moves to another one; Sunray and Opaline
  hand over to Chronometer.

### Fixed
- **Zen Garden.** The rake cart now ploughs the gravel instead of floating over it — its tines
  sit in the furrows, the new pattern starts right at the tines, gravel heaps in front of the
  rake and the wheels leave ruts.
- Zen Garden now reaches libraries that came from 1.3 and never got it.

## 1.4.1 — Bounce

### New
- **Bounce.** A logo drifts corner to corner, bouncing off the edges and changing
  colour on every bounce — and every couple of minutes it lands exactly in a corner,
  with a little flourish. Use the built-in DotStudio mark, type your own word, or pick
  any image (transparent logos are trimmed to their visible edges and tinted).

## 1.4.0 — What's playing, live skies, and a wallpaper in sync

### New
- **What's playing.** Spotify or Apple Music over any screensaver — in a corner, or
  full screen in Album, Stage or Cover layouts over the album's living art. Play,
  pause and skip from the app or the menu bar.
- **Live wallpaper with SYNC.** Any style behind your windows, or press SYNC and the
  desktop follows the screensaver in step.
- **Live skies.** Tidewater follows the real sun and moon; the sea scenes follow your
  local weather — cloud, rain, storms, fog and snow.
- **New scenes.** Zen Garden, Tidewater, Shallows, Sunray, Pleats, Dichroic and more,
  plus a fidelity pass across the library. Glass Clock is retired (Sunray replaces it).
- **A new home.** Redesigned gallery and cards, an editor that scales to any window,
  a menu-bar app, and a new icon.

### Faster
- The screensaver appears almost instantly (pipelines precompiled per Mac).
- Every scene draws with its own GPU pipeline — 20–80% less GPU per frame.
- Smoother scrolling, far fewer redraws, and a near-idle menu-bar app.
- Signed with a stable identity, so privacy permissions survive updates.

## 1.3.0 — A new DotStudio: gallery, scenes, and making your own

### New
- **A gallery-first app.** Every style is a tile; the Playback bar on top picks
  what plays (One Style, Rotate, Day & Night). Double-click any tile to open the
  editor — a big live preview with Effects and Source side by side.
- **Welcome guide.** Pick a preset or create your own on the spot, then turn the
  screensaver on with a live checklist. Reopen it from Help → Welcome to DotStudio.
- **Scenes and Looks.** Scenes draw themselves; Looks restyle your canvas — now a
  built-in slideshow of public-domain photos that slowly pans and cross-fades, or
  your own photos and video.
- **New scenes**
  - *Clocks* — Glass & Plaster type clocks, a 3D Flip Clock, a Word Clock, and
    Window Light (sunlight drifting across a wall with the real sun).
  - *Flowing* — Lava Lamp, Currents, Fireflies.
  - *Nature* — Golden Hour, Night Sky (with tonight's real moon phase),
    First Snow, and a completely rebuilt Aurora.
  - *Retro* — Neon Horizon, Pipeworks, Light Tunnel, Light Ribbons.
  - *Universe* is now a 3D solar system on a slowly orbiting camera.
- **Automatic updates.** DotStudio checks GitHub hourly, downloads new versions in
  the background and installs them when you quit (or Settings → Updates →
  Restart to Update). The screensaver updates along with the app.

### Fixed / improved
- **"Couldn't Save Changes" is gone.** The library now lives in
  `~/Library/Application Support/DotStudio` instead of the screensaver's sandbox
  container, which macOS blocks after every app update.
- Looks were re-tuned on real photos (ASCII, Atkinson, Floyd–Steinberg, Soft
  Focus, Fluted Glass); dated and duplicate effects were retired from the menus
  (old libraries still open and render them).
- The default library is a curated 28; everything else is in File → Add Built-in
  Styles.

> **Installing:** DotStudio isn't notarized. Open it once, then go to
> System Settings → Privacy & Security and click **Open Anyway**. From 1.3.0 on,
> updates install themselves.

## 1.2.0 — Rotation, day/night, and a trustworthy foundation

### New
- **Rotate through styles** — the screensaver can cycle your presets on an
  interval (1 min – 1 hour), in order or shuffled, with a **GPU crossfade**
  between them. Every display shows the same preset with no coordination.
- **Day / night styles** — pick one preset for daytime and one for night;
  DotStudio follows the actual sun at your location (falls back to your
  time zone) and crossfades at sunrise/sunset.
- **Share presets** — File → Export/Import Screensavers (`.dotstudiopreset`
  files, drag-drop onto the sidebar works too). Files from newer versions
  import gracefully, skipping effects this build doesn't know.
- **Quality setting** (Full / Balanced / Efficient): renders the screensaver
  at reduced resolution — Efficient cuts GPU memory and bandwidth ~4× on
  Retina displays with the same chunky aesthetic.
- **Auto-updates via Sparkle** — the app checks for new releases and refreshes
  the installed screensaver after updating itself.

### Fixed / improved
- **Fixed runaway memory in the macOS screensaver host.** macOS never releases
  screensaver views it has abandoned (a system bug affecting all third-party
  savers) — each activation stranded a full GPU stack, growing the
  `legacyScreenSaver (Wallpaper)` process by hundreds of MB per lock/unlock
  (observed: 5 GB in two days on two displays). DotStudio now tears down its
  Metal resources the moment the host abandons a view; memory stays flat.
- **Your library can no longer be silently wiped.** A damaged `library.json` is
  backed up and reported with a "Reveal Backup" alert; the running screensaver
  keeps its last-good preset. Import and save failures are surfaced too.
- **Battery aware**: frame rate caps at 15 fps on battery, 10 fps in Low Power
  Mode, and the System Settings preview thumbnail now runs at 10 fps.
- **Video presets get real thumbnails** (poster frame) instead of a gradient.
- Releases are now built and published by CI directly from the version tag.
- Debug logging is opt-in (`touch debug.enabled` next to `library.json`).

## 1.1.3 — Critical fix: screensaver memory leak

- **Fixed a severe GPU memory leak** in the screensaver render loop that could grow
  the `legacyScreenSaver` host process to 14 GB+ over time while idle. The per-frame
  Metal draw path was missing an autorelease pool, so each frame's `CAMetalDrawable` /
  IOSurface and command buffer accumulated instead of being released. `MetalRenderer.draw(in:)`
  now runs inside an `autoreleasepool`.
- **Capped frames-in-flight** with a semaphore so at most two frames' GPU resources
  are ever outstanding.
- **Capped the CAMetalLayer drawable pool** (`maximumDrawableCount = 3`). Previously
  uncapped, it had grown to ~13 display drawables (~430 MB). Steady-state footprint
  drops from ~1.2 GB to ~400 MB.

## 1.1.2 and earlier

See the [GitHub releases](https://github.com/dw2lam/DotStudio/releases) for
history prior to this changelog.

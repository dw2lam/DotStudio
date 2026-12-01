# Spanning (#5): hosting a span group in the live wallpaper

The engine is done: geometry (`Shared/SpanGeometry.swift`), rendering a display's part of a
bigger picture (`MetalRenderer.span`, `Shared/SpanEntries.metal`), and the screensaver
(`Saver/DotSaverView.swift`, `resolveSpan`). This note is for the pass that wires span groups
into `App/WallpaperController.swift` and builds the arrangement editor.

## The model (Shared/DisplaySetup.swift)

`Library.displaySetups` → `DisplaySetup.spans: [SpanGroup]`. A group has `members`
(`SpanMember`: key, `originMM?`, `sizeMM?`, `rotation`), `style` (nil = the default lineup),
`bezelMM`, `fill` (.fill / .fit / .stretch), `screensaver` and — added for #5's music
decisions — `musicDisplay: String?` (nil = macOS's main display if it's a member, else the
largest member). A display in a group is neither default nor custom (`DisplaySetup.state`).

## The API

```swift
// Every connected display, as plain values (NSScreen.frame — never visibleFrame —, render
// pixels, backing scale, CGDisplayScreenSize, rotation, main, mirror master, name).
let displays = SpanDisplay.current()

// The layout of a group on these displays, or nil when fewer than 2 members can be drawn.
let layout: SpanLayout? = SpanGeometry.solve(group, displays: displays)   // designAspect: 16:9 default

layout.members            // [SpanLayout.Member]: key, rectMM (desk, mm), slice (share of the picture),
                          // pixels, density, estimatedSize, tunedOrigin, rotation
layout.canvasMM, layout.pictureMM, layout.pictureAspect, layout.fill
layout.missing            // members not connected (the span covers the rest)
layout.mirrored           // members left out: they mirror another display
layout.musicKey           // the music display
layout.slice(for: key)    // SpanSlice for the renderer (nil: not a member)

renderer.span = layout.slice(for: key)   // set on the thread that draws; nil = per display

// Editor / validation helpers
SpanGeometry.validate(group, displays:)  // [.tooFewDisplays, .mirrored(k), .estimatedSize(k), .overlap(a, b, mm²), .duplicate(k)]
SpanGeometry.tuned(group, layout:)       // writes every origin + size out (call when the user drags anything)
SpanGeometry.reconcile(group, connected: [(key, name)])  // re-key members that came back with a new UUID
SpanGeometry.physicalSize(display, hand:)                // mm + estimated flag (for the size fields)

// Music
SpanGeometry.presentation(p, member: key, layout:)  // MusicPresentation for one member
SpanGeometry.cardPlacement(corner, layout:)         // Compact: which member + anchor in it
SpanGeometry.corner(for: anchor)                    // that anchor as the member's own Corner
layout.showsMusicForeground(key)
MetalRenderer.spanSupport(preset)                   // .exact / .approximate(why) / .perDisplay(why)
```

## Hosting a group in WallpaperController

Keep **one `WallpaperHost` per display**, exactly as today — windows, Spaces, occlusion and the
per-display pause all keep working. Spanning only changes what each host's renderer draws:

1. **On every rebuild** (`didChangeScreenParametersNotification`, wake, library change): read
   `SpanDisplay.current()`, find the setup for the connected keys
   (`lib.displaySetup(for: keys)`), and for each host whose key is in a group of that setup:
   `SpanGeometry.solve(group, displays:)`. Cache the `SpanLayout` per group; re-solve only when
   the displays or the group change (it's cheap, but needn't run per frame).
2. **Per host**: hand `layout.slice(for: key)` to its render thread and set `renderer.span` there
   (the renderer is single-threaded: set it from `WallpaperRenderLoop`'s thread, between
   frames). Apply the group's style (`group.style`, else the default lineup — never the
   display's own pin) to every member, and force `renderer.timeBase = .wallClock` so all
   members (and the saver after them) draw the same instant. Pass the display link's
   `targetTimestamp` as `presentAt` (already done): on the wall clock a span renderer adds
   the time to presentation, so 60/120/144 Hz members agree at every vsync.
3. **Render scale**: nothing to do. The renderer works the picture's resolution out from the
   drawable it's given (`drawable / slice.size`), so a member at Balanced / Efficient quality or
   a power-capped scale still shows exactly its part. Each host renders only its own pixels
   (plus an apron on post-effect passes): the cost is a per-display render's (span-selftest's
   GPU table).
4. **Occlusion / pause** stay per display: a covered member pauses, the others keep drawing;
   on resume it reads the wall clock and is back in sync on its first frame. Battery stills
   (`settled:`) work per host too — each holds its own part of the same minute.
5. **Hot-plug fallback**: `solve` returns a layout over whatever members are connected
   (`layout.missing` lists the rest) — the span continues across what's left. With one member
   left it returns nil: set `renderer.span = nil` and play that display normally (the group's
   style or its default — product choice; the saver plays the default lineup). The group and
   its tuning stay in the setup, so the span comes back when the display returns. A display
   that returns under a new UUID: `SpanGeometry.reconcile` before solving (by name, like
   `DisplayPins.reconcile`). Two identical monitors: their `#2` keys are positional (left to
   right), so swapping ports keeps left and right straight.
6. **Mirroring**: a mirrored member is left out (`layout.mirrored`); macOS shows the master's
   picture on it anyway.
7. **Music** (owner decisions): the backdrop spans, the foreground sits on one display.
   - Each host: `p = MusicPresentation.resolve(...)`, then
     `p = SpanGeometry.presentation(p, member: key, layout: layout)`; feed `p.backdrop` to
     the renderer (`setMusicBackdrop`) and `p.overlay` to that host's `MusicOverlayLayer`.
   - Full Screen: the foreground (artwork, type, bar) only on `layout.musicKey`; the Album Art
     backdrop is drawn in picture coordinates across the span, strongest on the music display
     and fading toward the field colour across the others (`fx_musicFalloff`, continuous
     across seams). Cover: the sharp cover stays on the music display, sized for it, never
     upscaled past 2× its own pixels, feathered into the living art. The veil spans with the
     same falloff (its blur is per display, so the seam is approximate: max 6 levels, mean 0.4
     in the self-test).
   - Compact: corners go to the span's corner (the member owning it); top / bottom centre to
     the canvas edge's midpoint unless that falls on a seam, then the music display; Center to
     the music display. `presentation` already returns `.card(corner)` for the right member
     and `.hidden` for the others.
   - Displays not in a span: unchanged (per-display music from #7).
8. **Lock screen picture**: render each member's still with its `slice` set (`renderThumbnail`
   honours `span`), so the lock screen shows the same cut.

## What spans exactly, and what doesn't

`MetalRenderer.spanSupport(preset)`:
- `.exact` — every built-in scene, the weather scenes (their `_span` copies), Now Playing, and
  Looks: each part is the same pixels as cutting one render of the whole picture (scenes
  bit-exact; Looks within 3 levels on < 0.1 % of pixels — slot-0 texture-coordinate rounding).
- `.approximate` — error-diffusion dither (each display diffuses its own part) and whole-frame
  warps (mirror, kaleidoscope, fisheye, swirl: they need the other displays' pixels).
- `.perDisplay` — Custom Scenes and films (their own shaders don't know about spans): the
  renderer ignores `span` for them and draws per display. The editor should say so.

## The arrangement editor

- Start from `SpanGeometry.solve` (the macOS arrangement in mm); show `rectMM` per member on a
  canvas; dragging writes `SpanGeometry.tuned(group, layout:)` with the moved origin, so a
  tuned layout survives System Settings rearrangements.
- Size fields: `physicalSize(display)` — when `estimated`, ask the user to measure.
- Bezel gap in mm; fill picker; music display picker (`musicDisplay`).
- Live preview on the real displays: set each host's `renderer.span` from the edited group on
  every change (no save needed) and draw a grid scene; `validate` for warnings.

## Files

- `Shared/SpanGeometry.swift` — the solver (pure) and `SpanDisplay.current()`.
- `Shared/MetalRenderer.swift` — `span`, `SpanFrame`, aprons, `spanSupport`, span pipelines.
- `Shared/EffectUniforms.h` — `FXSpan` (buffer 1 of the span copies).
- `Shared/SpanEntries.metal` — the span copies (`fx_scene_<id>_span`, weather `_span`,
  `fx_music_span`, `fx_veil_span`) in a unit of their own; the single-display functions compile
  exactly as before (gallery renders byte-identical). Keep its id list equal to
  `SceneEntries.metal`'s.
- `Saver/DotSaverView.swift` — `resolveSpan`: the saver's span.
- `tools/span-selftest/run.sh` — geometry, stitched-vs-whole renders, wall-clock sync, GPU cost.

## Integration pass (done)

- **Hosting**: `Shared/SpanHosting.swift` is the pure decision (`SpanHosting.plan`: the setup of
  exactly the connected displays → each group re-keyed (`reconcile`) and solved → display key →
  `SpanHostPlan`). `WallpaperController.resolveSpans` runs it on every host rebuild (screens
  changed: arrangement, resolution, "looks like"), library change and editor preview, re-solving
  only when the displays or the groups changed, and hands the slices to
  `WallpaperRenderLoop.setSpans`, which sets `renderer.span` on the render thread and forces that
  renderer onto the wall clock (other displays keep the wallpaper's own time base). A spanned
  display plays `group.style`, else the shared pick (never its pin); music goes through
  `SpanHosting.presentation`; the lock-screen still renders with the member's slice
  (`Exporter.renderImage(span:)`).
- **Hot-plug**: setups are keyed by the exact set of displays, so a span survives an unplug
  through `DisplaySetups.sync` — a setup made from the one it grew out of keeps each span trimmed
  to the displays still connected (two or more; one left plays normally). The full group stays in
  the bigger set's setup and comes back with it.
- **Editor**: `App/SpanArrangeEditor.swift` (see its header). Dragging writes origins only
  (`SpanArrange.moved`) so EDID sizes stay EDID and estimates stay flagged; the size fields write
  `sizeMM`. Alignment lines: `SpanAlignment.lines` (desk mm, clipped per member).
- **Screensaver music**: the saver now applies a display's own music override
  (`Library.musicSpec(display:connected:)`); a spanned display has none (one music display).
- **Pipeline archive**: the span copies stay OUT of the archive. Harvesting them would roughly
  double it for a feature most people never use, and the archive is built per saver install,
  not per library (making it depend on which styles are in a span group would rebuild it on
  every span edit). Instead `MetalRenderer.prewarmSpan` starts compiling a style's span copies in
  the background the moment a renderer starts spanning or a spanned renderer changes style, so
  the first spanned frame finds them built (or waits only for the remainder of an in-flight
  build). Pipelines are shared per GPU (FXPipelines.shared), so one member warms all of them.
- Tests: `tools/span-selftest` (a2) hosting — plans, hot-plug through sync, re-keying,
  rearrangement vs hand tuning, "looks like", the editor override, music, alignment lines,
  snapping; UIShots `displays-arrange-*`.

## Settings › Displays rework (owner feedback on build 513)

- **Per-display settings belong to the display** (`Library.knownDisplays`: key, last-seen name,
  built-in, `own: DisplayOverrides`, seen). They come back on any desk the display is plugged
  into; in effect where that desk plays Each its own and the display isn't in the picture
  (`Library.effectiveOverrides`). Matched again by name when a display comes back under a new
  UUID (`DisplaySetups.knownRekey`, one-to-one); identical monitors keep their `#2` keys.
  48 remembered (connected ones always). Older libraries' per-setup `DisplaySetup.custom` moves
  here when the library is read (`Library.adoptSetupOverrides`; the most recently used setup
  that played Each its own wins).
- **A setup keeps only the combination**: how it plays (`DisplaySetup.play`: `.same` /
  `.each` (mode .custom) / `.picture` (spans not empty)) and the span groups with each member's
  placement. Switching away from One picture parks the groups in `spansOff`; switching back
  restores them (`setPlay`). A new desk plays Each its own when one of its displays has
  settings of its own.
- **The pane**: the display map (`App/DisplayMap.swift`) at the top — tiles to scale, Identify
  on it, remembered displays under it; one question (Same on all · Each its own · One
  picture); only that answer's rows. In One picture the map is the arrangement editor (drag
  with snapping, Reset to macOS Arrangement, alignment lines on the real displays while it's
  up; `DisplaySetupCenter.previewArrangement` while dragging, `showArrangement` for the saved
  group). No prose under sections.
- MCP: `displays.mode` same / custom / picture; `displays.remembered`; `display.<key>.<field>`
  works for remembered displays too.

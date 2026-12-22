# Film scenes: the Blender toolkit (photoreal, ray-traced)

A film scene is a real 3D set — CC0 assets, physical materials and light — built in Blender by DotStudio's film toolkit (`dsfilm`), rendered with Cycles/EEVEE into seamless video loops (one per variant: `day`, `golden`, `night`, `rain`), and played by DotStudio as a scene that follows the sun and the weather. This page is the contract for an AI driving the toolkit through the MCP tools. DotStudio's `film` engine — the part that plays the finished clips, built into the app — has its own guide, `engines/film` (variants, clip rules, live grain); read both.

## The flow (every step is a tool)

1. `film_status` — Blender installed and new enough? Film toolkit installed? Which GPU? If Blender is missing or too old, pass its install steps to the user **word for word and stop**: DotStudio never installs Blender, and you must not either (no scripts, no Homebrew, no downloads on the user's behalf). The user downloads Blender 5.1+ for Apple Silicon from blender.org, drags it to Applications, opens it once and quits.
2. The film toolkit (Python + scene templates; no native code) ships separately from the app; `film_status` says whether this Mac has it. The `film` engine that plays the clips is built into DotStudio — nothing to pull for that.
3. `list_film_templates` — start from a template. **Commute** is the first: a Japanese commuter-train interior at real scale, the city scrolling past on a viaduct, an original penguin in a suit dozing on the end seat. Templates list their params, cameras, variants and loop length.
4. `create_film_scene(template, params, variants, loop_seconds, look)` — a draft. Edit later with `update_film_scene` (`spec_patch` deep-merges into the spec) and read it back with `get_film_scene`.
5. `render_film_stills(draft)` (and `render_film_loop`) **runs the scene's Python code in Blender on the user's Mac, with the user's permissions and no sandbox.** For a scene you wrote yourself (`scene_files`), say in a sentence what its code does and ask before the first render; keep it to building the set (no other files, no network of its own). `render_film_stills` makes ray-traced stills per variant, returned as images. **Show them to the user and get an explicit yes on the base scene before animating.** Iterate on stills (cheap) — never on loops (expensive).
6. `render_film_loop(draft)` — a background job: Blender headless at low priority, one at a time, survives the chat ending. Returns a job id at once. Confirm the cost with the user first.
7. `film_job_status(job)` — progress, ETA and the log's tail; poll every few minutes, not in a tight loop. `cancel_film_job` stops it. When it finishes, the clips are packaged and installed as a scene and the status returns its id.
8. `create_style(effects: [{"kind": "custom", "scene": "<id>", "params": {"ds.grain": 0.2}}])`, `preview_style`, and only if the user asks, `set_screensaver` / `set_wallpaper`.

## Light layers: one render for every time of day and weather

Light adds up. Instead of one clip per variant, the toolkit can render a scene **once per light source** — the high sun, a low warm sun, the sky, the scene's own lamps, the city's night lights — plus a matte of where the glass is. DotStudio mixes those layers live from the real sun elevation and weather (film engine ≥ 1.1, DotStudio 1.6): dawn, noon, golden hour, dusk, night, overcast and rain all come from the same render and change smoothly, with rain, fog and condensation drawn live on the glass. In `render_film_loop` it's the `layers` entry of `variants` (alone, or next to variants); the package gets `clips/layers.mov` and a `layers` block in its manifest. Templates list the layers they support (`layers` in `list_film_templates`; Commute supports all six).

**Choose the cheapest thing that does the job, and say why to the user:**

| The user wants | Make | Cost (M5 Pro) |
|---|---|---|
| Something stylised, graphic or abstract — anything a shader can draw | **No render**: a shader scene on the `metal` engine (see `engines/metal`) | seconds; follows the sun and weather by construction |
| A photoreal place that can hold still (a room, a view out of a window), relit live by time of day and weather | **Layer stills**: `render_film_loop` with `variants: ["layers"]` and `still_frame: N` (one frame; a relightable still package) | ~40 s |
| A photoreal set with motion (passing scenery, a dozing character), every time of day and weather | **A layered loop**: `variants: ["layers"]` | ~2 h for Commute's 24 s loop at 1600×1000 tiles (~11 s per frame for all six tiles, plus packing) |
| Weather that changes the set itself: snow cover, wet reflective streets, water running down the glass in the render, thick fog, a different sky that must be seen sharply | **Variant loops** (`day`, `golden`, `night`, `rain`), alone or next to `layers` | ~1 h per variant (EEVEE) |

- A layered loop costs about as much as two or three variant loops and replaces all four (and every condition between them). Prefer it for any photoreal scene that should follow the day.
- Layers come from the scene's *base* build (day geometry and materials: dry streets, clean glass). If the user's idea depends on the set looking different in some weather, that weather needs its own variant loop.
- Before a layered loop: render stills of the base scene and get a yes, then tell the user the time (~2 h for 24 s at 1600×1000) and disk use (~14 GB of temporary EXR tiles while it renders, deleted when it's packed; the finished `layers.mov` is a few hundred MB). It renders one tile at a time; progress reads `layers: tile sky frame 12/576`.
- Layers carry no film look: for a layered package DotStudio applies the whole `look` live (bloom, halation, vignette, grain) along with the glass effects, so the `look` block still applies — and can be changed later without re-rendering.

## The look

`create_film_scene` / `update_film_scene` take a `look` block — first-class, always set it deliberately:

| Key | Range | Default | What it does | Applied |
|---|---|---|---|---|
| `bloom` | 0–1 | 0.25 | Soft glow around bright lights (lamps, sun on glass). Above 0.5 reads as cheap "dreamy". | at render for variant clips; live at playback for layered packages |
| `halation` | 0–1 | 0.15 | The warm red-orange glow film stock gives bright edges against dark. Lovely at night and golden; keep ≤ 0.2 by day. | at render for variant clips; live at playback for layered packages |
| `grain` | 0–1 | 0.2 | Live film grain added by DotStudio while it plays — never baked into the clips, so it never repeats with the loop. The package carries it as the default; the style's `ds.grain` param (the film engine's Grain) overrides it. 0.1–0.3 is natural; 0 looks like CG. | at playback |

## Budgets (Apple Silicon, M5 Pro 16-core GPU, 24 GB — scale up for smaller GPUs)

| Work | Cost |
|---|---|
| First Cycles render after a restart | +60–90 s compiling Metal kernels (cached afterwards) |
| Building a template scene (Commute) | ~12 s, ~2,000 objects, plus ~25 s build/sync per Blender process |
| Cycles still 800×500, 128 samples (iteration) | ~8 s |
| Cycles still 1600×1000, 384 samples (approval) | 50–70 s each |
| EEVEE ray-traced loop frame 1920×1200, 64 samples | ~5 s per frame (measure on 24 frames first) |
| A 48 s loop at 24 fps | 1,152 frames per variant: ~1.5–2 h in EEVEE, a day or more in Cycles |
| Light layers, one frame, six tiles at 1600×1000 (EEVEE) | ~11 s (sun 2.1, low sun 2.8, sky 2.2, cabin 2.4, city 1.1, mask 0.3) + ~12 s build + 5 × 2 s probe bakes: ~40 s end to end |
| Light-layer loop, 24 s (576 frames) at 1600×1000 tiles | ~2 h (1 h 45 min of tiles + 10–15 min packing); smaller tiles barely help (the time is in the samples and a fixed ~0.5 s per render) |
| Clip size | HEVC 10-bit 2560×1600, 25–40 Mb/s: 150–250 MB per variant per 48 s; four variants ≈ 0.6–1 GB |

Rules: quick stills at 800×500/128 while iterating; approval stills at full size; loops in EEVEE unless the user asks for Cycles and accepts a day-long render; render only the variants the user wants. Never run two renders at once (the job runner queues; don't start a second job while one runs). Tell the user the expected time and disk use before every loop.

## Assets: CC0 only, logged

- Only CC0 sources: Poly Haven (`https://polyhaven.com/a/<id>`) and ambientCG (`https://ambientcg.com/view?id=<id>`). No "free for personal use", no marketplace models, no scraped images, no logos.
- Every download is recorded with its source page and licence in the toolkit's licence log (`LICENSES.tsv` in the film cache); a scene whose assets aren't all in the log doesn't ship.
- Text, signs, posters and screens in a scene are original: fictional brands and route names (Commute draws its own posters).

## Seamless loops

- Everything that moves repeats exactly with the loop: frame N+1 equals frame 1. Use whole-number cycles per loop (`loop.wave(t, k)` with integer `k`), scenery scrolled by exactly one tile per loop, periodic events (`pulse_train`) whose period divides the loop.
- No camera move that has to "come back"; the camera holds or sways periodically.
- Prefer several incommensurate-looking but whole-number motions (e.g. 11 breaths, 26 rail joints, one doze per loop) so the loop never reads as a loop.
- Changing `loop_seconds` changes every period: re-check with stills at frames 1 and N/2 and let the toolkit's seam check run.

## Burn-in and static elements

A film scene is mostly static set; that's fine — light, reflections and passing scenery move. But: no bright static UI-like elements (an LCD sign at full white, a logo on a wall); keep emissive signs dim and let something cross or flicker them; avoid pure-white sky patches that sit for minutes; the live grain also breaks up static pixels. See `burn-in`.

## Characters: original only

Characters must be original. "Inspired by" is fine — a dozing commuter penguin, a cat on a windowsill — but never reproduce a specific trademarked or copyrighted character's distinctive design, costume, colours or name (no Pingu, Club Penguin, Pikachu, Hello Kitty, Totoro…), and never a real person's likeness. If the user asks for one, offer an original character in the same spirit and say why. Commute's penguin is the model: its own head shape, eye placement, colouring, bill and suit, documented in the template.

## Taste

The same as `style/dotstudio`: calm, lived-in, quiet light, one idea per scene, motion you could watch for an hour. Not a tech demo: no lens flares, no chrome, no glossy CG sheen, no dramatic camera.

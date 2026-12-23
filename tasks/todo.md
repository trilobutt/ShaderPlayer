# ABL Films Christmas loops

**Request, in the user's words** (the path is shortened, since this repository is public): "a
shader for ABL Films with their logo rebuilt in HLSL [logo.png on the ABL share] and using your full creative power to make
it a spectacular, looping Christmas sendoff. Use all of my art, film, book, design, and
aesthetic skills to guide your creativity, and propose me your ideas before building." Then:
"I want it to be so spectacular that the end viewer will not know whether this is a 3D
animation or a motion graphic, it has to be unique to something only a generative HLSL shader
can pull off." Offered three ideas, the user chose: "Make all three separately."

**Goal:** three separate looping shaders carrying the exact ABL mark and "Merry Christmas", and
nine rendered loops (each at 3840x2160, 1080x1920, and 1080x1080).

**done-when:** `python client_shaders/abl_christmas/check.py` exits 0 (all shaders validate; the
kit block is byte-identical in each; the HLSL mark matches `logo.png`; frame at `LoopLength`
equals frame at 0; each file under `dist/abl_christmas/deliver/` has the right size, rate, and
frame count), and the user has accepted each piece.

base: 7cc9471b

## Decisions

- **Three shaders** (user): `three_views`, `endless_forest`, `mirror_prism`.
- **Greeting** (user): "Merry Christmas", lettering drawn in HLSL to match the mark.
- **Home** (user): `client_shaders/abl_christmas/`, which is gitignored because the repository is
  public. The files exist on this machine only and have no git history, so the review reads them
  from disk, and `git clean -x` would delete them.
- **Renders** go to `dist/abl_christmas/`, which is gitignored; accepted ones to `deliver/`.
- **Loop:** `LoopLength` float parameter, default 12 s, 25 fps, 300 frames. Everything is a
  function of `frac(time / LoopLength)`, so the loop closes exactly.
- **Ending** (user): every loop ends on the held ABL mark with the greeting, so a player that stops
  at the end rests on it. The departure begins at frame 0.
- **Motion blur and edges in one loop:** each sub-sample jitters both pixel position and time
  across a 180-degree shutter. `EdgeSamples` sets the count and `SampleOffset` the first index, so
  `render_loops.py` can average several light draws into one frame.
- **GPU limit:** this machine has an integrated Radeon, and Windows resets the device when one
  draw passes about 2 s. A 3840x2160 frame at render quality stays under 1.2 s, startup excluded.
- **Colour:** the mark keeps its own colours (cyan 2FC2EF to ink 0D2932, light from upper right).

## Steps

1. **Kit and harness.** (done) `abl_kit.hlsl`, a test card whose block between `// ABL KIT BEGIN` and
   `// ABL KIT END` is pasted unchanged into each shader, since the runtime has no `#include`.
   Units: mark centred on the origin, height 2, y up.
   `float3 ablMark(float2 p)` (signed distance to A, B, L; A overlaps B overlaps L),
   `float3 ablMarkColour(float2 p, float3 d)` (linear, the 2024 gradient),
   `float ablGreeting(float2 p)` (cap height 1, centred), `ABL_GREETING_HALF` (half width).
   `check.py`, and `render_loops.py <shader> [--size WxH] [--draft]`.
   Skills: hlsl, python. Check: `check.py` passes on the kit.
2. **three_views.** One solid that is the mark, a snowflake, and a tree from three axes 120
   degrees apart about one diagonal; every pixel on its own clock. phase-artist.
3. **endless_forest.** Cut-paper forest of A's that contains itself for ever. phase-artist.
4. **mirror_prism.** Inside the A as a chamber of mirrors, then out to the mark. phase-artist.
   Steps 2 to 4 share no files. Each check: validator, seam test, contact sheet, user's acceptance.
5. **Renders.** Nine loops, H.264, checked by `check.py`, then an assembled round.
6. **Docs.** `client_shaders/abl_christmas/README.md`, ignored with the rest of the folder.
7. **Copy to the ABL share** (user), once all three pieces are accepted and the renders are checked:
   the whole of `client_shaders/abl_christmas/` and the nine delivered loops, into a new folder
   beside the logo's. Check: every copied file's hash matches its source. Nothing there is overwritten.

## Accepted

- `mirror_prism`, round 1, notes: "it is better for all of them to end the loop on the ABL logo with
  the message. My main issue witht he interior is that it is a bit too flat, needs more dynamism in
  its lighting"

## Open

(none)

# ShaderPlayer: active plans

- [ ] Build and upload a new installer, then update the shader count, version, and size in
      `site/content/index.md` and `site/content/thanks.md`. The published 1.0.0 installer holds
      the earlier forty-five shaders, so the product page still states that number.
- [ ] Retake the screenshots in `site/static/img/` that show a shader or its parameters.
- [ ] Time the heaviest shaders at 1080p on the GPU: `piston_hall`, `biomechanical_vault`,
      `oil_paint_filter`, `hele_shaw_fingering`, `psychoacoustic_topography`,
      `strange_attractor`, `synaptic_fire_network`, `chladni_plate`, `raking_light_relief`,
      `audio_fluid_vortex`.

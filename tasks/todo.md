# Shader pass and new shaders

**Request, in the user's words:** "Update the shaders to fit the latest hlsl and cpp and engine
skills, and come up with any new creative ones you can come up with." Narrowed to: "No need to
fix the UI, I just want the shaders themselves to be levelled up and any new creative ones to be
developed (with inspo from my marc- skills)." And: "When done, push to master."

**Goal:** every shipped shader meets the current `hlsl` and `engine` rules and looks like what
its name says, and the library gains a new set drawn from the user's taste skills.

**done-when:** `python tools/validate_shaders.py` reports every shader clean with no warnings, a
frame of each has been rendered through `shaderfx` and looked at, and the site builds.

base: 0b78eed

## Decisions

- The UI is out of scope.
- Parameter names stay, since saved presets and keyframes match on them.
- `tone_grade` renders what cutkit renders, so its output does not change.
- `trilobutt/shaders` (12 screen-space effects) gets the same pass, in its own repository.

## Steps

1. Tooling: `shaderfx --spectrum`, cbuffer `static_assert`s, CMake policy guard, shader count
   in `package.ps1` read from the repository (done)
2. Existing shaders: a to e, f to o, p to z, and the `shaders` repository
3. New generative: trilobite_eye, radiolarian, petrographic_section, megastructure_shaft,
   girih_strapwork, accretion_disc, biomechanical_vault
4. New video and audio: copperplate_engraving, raking_light_relief, compound_eye, gobo_relight,
   chladni_plate, cochlea, piston_hall
5. Site data, counts, `CLAUDE.md`
6. Full validation, review, push

# House look, shader pass, and new shaders

**Request, in the user's words:** "Rework the UI of shader player to fit the latest aesthetic
skill. Update the shaders to fit the latest hlsl and cpp and engine skills, and come up with
any new creative ones you can come up with." Then: "When done, push to master."

**Goal:** the app carries the current `coding-standards:aesthetic` look, every shipped shader
meets the current `hlsl` and `engine` rules and looks like what its name says, and the library
gains a new set.

**done-when:** `python tools/validate_shaders.py` reports every shader clean with no warnings;
the app launches and each dock, dialog, and menu has been looked at with a shader active and
with none; every text and ground pair measures 7:1 (4.5:1 at 24 px and up).

base: 0b78eed

## Decisions

- **Hues: the project's own palette stays** (the skill says to reuse one that exists, and the
  site shares it). Values move only where a pairing misses 7:1.
- **The active shader's category owns a hue** (audio, generative, video), and it follows the
  shader from its library row to the viewport's edge and the parameters panel.
- **Type:** a humanist sans shipped with the app, so it renders the same on every machine.
- **Buttons are drawn by one QProxyStyle**, since a stylesheet cannot animate a lift.
- `trilobutt/shaders` (12 screen-space effects) gets the same shader pass, in its own repository.

## Steps

1. Tooling: `shaderfx --spectrum`, cbuffer `static_assert`s, CMake policy guard, shader count
   in `package.ps1` read from the repository (done)
2. Existing shaders against the hlsl and engine rules, in three groups by filename
3. New shaders: six generative, four video, three audio
4. Icons: full-colour, shaded, drawn per size
5. UI: tokens and stylesheet, house style, islands with lift, category hue, big figures
6. Site data, counts, screenshots, `CLAUDE.md`
7. Full validation, app walk-through, review, push

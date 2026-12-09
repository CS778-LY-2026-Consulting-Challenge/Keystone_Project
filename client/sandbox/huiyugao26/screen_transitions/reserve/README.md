# Reserve transitions

Screen transition effects that work but are not in use. Nothing loads them, so they cost nothing.

Each separate shader freezes the web page for about 0.1 s the first time a new player's browser draws it (measured in Chrome on an M3 Max; slower machines take longer). Before using any of these, decide whether the extra load time is worth it, or merge the effects into one shader so they compile once.

| File | Effect |
|---|---|
| `diamond_sweep.gdshader` | A wave of growing diamonds with yellow rims sweeps the screen |
| `shutters.gdshader` | Two striped doors with yellow edges slam shut and fly open |
| `pixel_rain.gdshader` | Ink pours down in 16 px columns, then drops off the screen |

They use the same uniforms as the effects in use, from `client/main/transition/transition_common.gdshaderinc`. To use one, move it (with its `.uid` file) into `client/main/transition/` and add it to `SHADERS` in `screen_transition.gd`. This folder is in `sandbox/`, so the web build leaves it out.

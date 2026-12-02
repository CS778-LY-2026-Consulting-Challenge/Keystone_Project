# Map tiles (#118)

Builds `assets/map/map_tiles.png` and `assets/map/collapse_stages.png` from the Ninja Adventure tilesets in `ninja/`.

Run it from the repo root with Godot 4.7:

```bash
godot --headless --script client/tools/map_tiles/make_tiles.gd
```

It writes two versions of each file:

- `map_tiles.png` and `collapse_stages.png` here, at 16 px per tile. Look at or edit these.
- The same files in `assets/map/`, scaled up 6 times with no smoothing, so they fit the 96 px TileSet. The game uses these.

To change a tile, change `make_tiles.gd` and run it again. Then update the asset register in `assets/README.md` if the change is new.

`ninja/` holds the tilesets used, unchanged, from the [Ninja Adventure Asset Pack](https://pixel-boy.itch.io/ninja-adventure-asset-pack) by pixel-boy, with its CC0 licence. This folder has a `.gdignore`, so Godot doesn't import it and the web build leaves it out.

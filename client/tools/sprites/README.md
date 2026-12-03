# Sprites (#118, #119, #121)

Builds every sprite in `assets/` from the Ninja Adventure art in `ninja/` and, for the mushroom swamp, the Dead Swamp art in `dead_swamp/`, and checks that they all follow the same rules.

## The rules

- **One size.** Every sprite is 16 px art: one map tile or one player frame is 16×16. The game file is that art scaled up 6 times with no smoothing, so each tile or frame is 96×96 and fits the 96 px TileSet.
- **One palette.** Every pixel is fully clear or one of 54 colours: the 53 in Ninja Adventure's `ninja/Palette.png`, plus our outline `#1B1826` from the art style (#117).
- **One format.** RGBA PNG, frames in the layout the [client README](../../README.md#match-view-97) lists: tiles side by side in one row, and player sheets with one column per facing and one row per walk frame.

## Building

Run from the repo root with Godot 4.7:

```bash
godot --headless --script client/tools/sprites/make_sprites.gd
```

It writes two versions of each file:

- `map_tiles.png`, `collapse_stages.png`, `terrain_tiles.png`, `bomb.png`, `explosion.png`, `player_local.png` and `player_remote.png` here, at 16 px. Look at or edit these.
- The same files in `assets/map/`, `assets/bomb/` and `assets/player/`, scaled up 6 times. The game uses these.

Each map theme has a folder with its own `map_tiles.png` and `collapse_stages.png`, here and in `assets/map/`.

The script moves every pixel to the nearest palette colour, so source art with a few other colours still fits. To change a sprite, change `make_sprites.gd` and run it again. Then update the asset register in `assets/README.md` if the change is new.

## Checking

```bash
godot --headless --script client/tools/sprites/check_sprites.gd
```

It checks every PNG in `assets/` against the rules above, prints each problem, and exits with code 1 if there are any. Run it before you commit new art, including art you didn't make with `make_sprites.gd`. The [Check sprites](../../../.github/workflows/check-sprites.yml) workflow also runs it on every pull request that changes `assets/` or this folder, and fails if it finds a problem.

## Source art

`dead_swamp/` holds two files from [Dead Swamp](https://sevarihk.itch.io/dead-swamp-tileset) by Sevarihk, renamed but unchanged, with the pack's README. The licence is CC BY 4.0, so **credit Sevarihk wherever the game lists its credits**. `Shrooms.png` is `swamp-v3 - shrooms-preview.png` and `Dirt.png` is `dreck auf dreck.png`.

`ninja/` holds files from the [Ninja Adventure Asset Pack](https://pixel-boy.itch.io/ninja-adventure-asset-pack) by pixel-boy, with its CC0 licence, unchanged. The character sheets are renamed after their folder in the pack: `NinjaGreen.png` is `Actor/Character/NinjaGreen/SpriteSheet.png`. `Bomb.png` is `Items/Projectile/Bomb.png`, `Explosion.png` is `FX/Elemental/Explosion/SpriteSheet.png`, `Spark.png` is `FX/Particle/Spark.png` and `Fire.png` is `FX/Particle/Fire.png`. This folder has a `.gdignore`, so Godot doesn't import it and the web build leaves it out.

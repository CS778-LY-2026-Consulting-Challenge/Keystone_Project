# Sprites (#118, #119, #121, #145)

Builds every sprite in `assets/` from the Ninja Adventure art in `ninja/`, and checks that they all follow the same rules.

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

- `map_tiles.png`, `collapse_stages.png`, `bomb.png`, `explosion.png`, `power_ups.png`, `player_local.png`, `player_remote.png` and the player characters and classes in `characters/` (#236, #378) here, at 16 px. Look at or edit these.
- The same files in `assets/map/`, `assets/bomb/`, `assets/power_ups/` and `assets/player/`, scaled up 6 times. The game uses these.

The player characters are every Ninja Adventure character with the usual sheet layout, except `Spirit`, which looks like a ghost. They walk on the menu island, and players can pick any of them. The five classes with a skill (#378, #430) have the `Villager` body and walk cycle, recoloured, under a head drawn in the script: `CLASS_ART` in `make_sprites.gd` has a front, side and back head for each as letter grids, and `_class_sheet()` puts them on the body, the right facing mirrored and the head moving down with the body as it walks. `POT_LID` is the pot a hiding Pot sits under (`player/pot_lid.png`), drawn the same way. They are written to `characters/` like the others. The script writes every name to `server/src/characters.json`, the classes first, which the server accepts and picks from. To add a character, put its sheet in `ninja/`, add it to `CHARACTERS` (or a class to `CLASS_ART`, and to `CLASS_NAMES` in `screens/ui/ui_art.gd`), run the script and add a row to the asset register.

The script moves every pixel to the nearest palette colour, so source art with a few other colours still fits. To change a sprite, change `make_sprites.gd` and run it again. Then update the asset register in `assets/README.md` if the change is new.

`make_island.gd` builds the island map (#121) the same way, for the client and the server at once. Its first lines list the files it writes.

## Checking

```bash
godot --headless --script client/tools/sprites/check_sprites.gd
```

It checks every PNG in `assets/` against the rules above, and that every file in `assets/` has a row in the [asset register](../../assets/README.md) (#120), with its path in the first column and no empty cell. It prints each problem, and exits with code 1 if there are any. Run it before you commit new art, including art you didn't make with `make_sprites.gd`. The [Check sprites](../../../.github/workflows/check-sprites.yml) workflow also runs it on every pull request that changes `assets/` or this folder, and fails if it finds a problem.

## Source art

`ninja/` holds files from the [Ninja Adventure Asset Pack](https://pixel-boy.itch.io/ninja-adventure-asset-pack) by pixel-boy, with its CC0 licence, unchanged. The character sheets are renamed after their folder in the pack: `NinjaGreen.png` is `Actor/Character/NinjaGreen/SpriteSheet.png`, and the same goes for every other character sheet, such as `Knight.png`. `Bomb.png` is `Items/Projectile/Bomb.png`, `Explosion.png` is `FX/Elemental/Explosion/SpriteSheet.png` and `Spark.png` is `FX/Particle/Spark.png`. The power-up icons are drawn as letter pictures in `make_sprites.gd`, after the pack's skill icons listed in the [asset register](../../assets/README.md), so their source files are not here. This folder has a `.gdignore`, so Godot doesn't import it and the web build leaves it out.

# Island map (#121)

`island_full.png` is the whole island with its crates, to look at. The game doesn't use it. [`make_island.gd`](../../../tools/sprites/make_island.gd) writes it together with the files the game and the server use. Run from the repo root:

```sh
godot --headless --script client/tools/sprites/make_island.gd
```

It fails if part of the map is closed off for good, if a player could be trapped by a bomb on their own tile, or if there are fewer than 99 spawn tiles.

- Pillars stand on every other row and column. They thin out on the compass.
- **Standing objects are solid only at the bottom.** `_stands()` sets how many rows. Players walk behind the rest, and `overhang.png` draws it over them. Ponds and boulders are solid all over.
- Crates stand in clumps. There are none on roads, bridges or the compass.
- A ring road runs through all 8 biomes, and a road leads from each biome to the arena.
- **Special ground has no rules yet.** The idea: ice is fast, mud and quicksand are slow, vents hurt from time to time, and tall grass and leaves hide a player.
- **Blue barriers and locked gates are off.** Set `BARRIERS` to `true` in the script to turn them on. The gates are breakable walls, so the game would draw crates on them until it has gate art.

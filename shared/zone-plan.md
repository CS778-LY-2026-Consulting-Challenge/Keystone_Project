# Zone plan and match timeline (#387)

This spec defines the locked-zone structure, unlock rules, anti-hiding mechanics and default match timeline that the new map (#384), server locked zones (#388) and match pacing (#389) follow.

Rules in this document are **map-shape agnostic**: the server operates on abstract zone roles and barrier sets provided by each map, so the same pacing works on circular islands, square arenas, rectangular maps and future layouts.

## Zone plan (33 squads / 99 players)

A 99-player match holds 33 three-player squads. The only exact divisors of 33 are `1`, `3`, `11` and `33`.

Every match map is split into **3 equal outer spawn zones + 1 locked Center Arena**:

| Role | Squads | Players | Purpose |
|---|---:|---:|---|
| **Outer Zone 1** | 11 | 33 | Early-phase crate looting and local skirmishes |
| **Outer Zone 2** | 11 | 33 | Early-phase crate looting and local skirmishes |
| **Outer Zone 3** | 11 | 33 | Early-phase crate looting and local skirmishes |
| **Center Arena** | 0 | 0 | Sealed at start; mid-game loot rush and final-stage battleground |

### Why 3 outer zones + 1 locked center

- **Exact, symmetric split**: `33 / 3 = 11` squads per outer zone, giving every player roughly 60+ tiles of space (~2,000 tiles per outer zone on a `100 × 100` map) when paired with designed spawn pockets (#384).
- **Minimal barriers, clean navigation**: Only 3 outer dividers plus 1 center boundary are needed, keeping client cues clear and bot pathing simple (#388).
- **Center Arena sizing**: The sealed center should cover **~7%–10% of playable land** — roughly one ring wider than the final safe zone. On the `100 × 100` island, an octagon/circle of radius **`r = 12`** (`~532` tiles, `8.0%` of the island) hugs the golden compass area without cramping the three outer zones (`~2,028` tiles each).
- **Multi-biome & multi-shape support**: Visual biomes do not have to match zone count 1-to-1. On the 8-biome island, the 3 outer zones naturally group adjacent biomes (e.g. `-150°`, `-30°`, `+90°`: Ruins/Snow/Volcano, Desert/Mushroom/Swamp, Swamp/Bamboo/Autumn). Square or rectangular maps split their outer ring into 3 equal-area sectors around a central arena.

## Two-stage unlock and anti-hiding

Barriers come in two groups that open in **two stages**:

1. **Outer Barriers (`outer_barrier`)**: Separate Outer Zones 1, 2 and 3.
2. **Center Barrier (`center_barrier`)**: Seals the Center Arena from the outer ring.

Both barrier groups give a **5-second global warning** (HUD notice, countdown sound, flashing barriers) before disappearing completely.

### How we stop players from hiding

1. **Collapse begins before outer zones open (edge push)**: Wave 1 hits at **`0:45`**, trimming only the outermost edge (~4–5 tiles) while zones are still locked. Players camping on the outer rim are forced inward into their zone's mid-ring without running out of room.
2. **Stage 1 unlock (`1:00`) — Outer ring merges**: Outer barriers disappear entirely, merging all 3 outer zones into one continuous ring while Waves 2–3 continue shrinking the outer coast.
3. **Stage 2 unlock (`1:30`) — Center Arena opens (resource pull)**: The Center Arena starts untouched and holds fresh crates, a center healing tile and future airdrops (#404). Squads that stay passive on the outer ring fall behind on power-ups and face encroaching collapse waves.
4. **Low-cover final arena + dynamic climax**: The Center Arena contains little or no stealth cover (`g`), and entering the Final Stage triggers the Block 8 climax feature (#390) to break any late-game stalemate.

## Match timeline

Match simulation time (`elapsedMs`) starts after the `3, 2, 1, GO!` countdown ([protocol-v0.md](protocol-v0.md#start-countdown)).

### Default timeline (5:00 match — Wave 1 push before outer unlock)

```text
0:00 ─────── 0:45 ──── 1:00 ──────── 1:30 ────────────── 2:45 ───────── 4:00 ──── 5:00
 │ Locked (45s) │ Wave 1 │ Outer Open │ Center Open │  Waves 5–9 (15s) │ Final Stage │ Ghost Off │ End
```

| Elapsed time | Phase / Event | Details |
|---|---|---|
| `0:00 – 0:45` | **Early phase — Locked zones** (`45s`) | 3 outer zones (11 squads each) + Center Arena sealed. Squads loot starting crate pockets and fight nearby squads in their own zone. |
| `0:40` | Wave 1 warning (`5s`) | Outer rim collapse warning begins. |
| `0:45` | **Collapse Wave 1** | Outermost edge collapses (~4.4 tiles on `100 × 100` island), pushing edge campers inward while zones remain locked. |
| `0:55` | Outer unlock + Wave 2 warning (`5s`) | HUD warns `Outer zones opening in 5s` alongside Wave 2 warning. |
| `1:00` | **Stage 1 unlock: Outer zones open** + Wave 2 | All 3 outer barriers vanish (`tileChanges` → `.`). Outer ring becomes a single cross-zone arena; Center Arena stays sealed. |
| `1:15` | Collapse Wave 3 (`1:10` warn) | Outer ring narrows; surviving squads converge around the Center Arena perimeter. |
| `1:25` | Center unlock + Wave 4 warning (`5s`) | HUD warns `Center arena opening in 5s` alongside Wave 4 warning. |
| `1:30` | **Stage 2 unlock: Center Arena opens** + Wave 4 | Entire center barrier vanishes (`tileChanges` → `.`). Mid-game rush for untouched center loot (`45s+` before collapse reaches the center border). |
| `1:45 – 2:45` | **Map shrinks** (Waves 5–9) | Waves repeat every `15s` (each with a `5s` warning), removing the remaining outer ring and compressing survivors into the center. |
| `2:40` / `2:45` | **Final stage** | Final warning (`2:40`) switches to final-stage HUD and music; Wave 9 (`2:45`) locks in the final arena (~18-tile diameter compass zone) and starts the Block 8 feature (#390). |
| `4:00` | **Ghost cutoff** | `1:00` remaining (`GHOST_FREE_FINAL_MS = 60_000`). Active ghosts switch to spectating. |
| `5:00` | **Match time limit** | Standard standings and draw rules apply ([game-rules.md](game-rules.md#winning-and-ranking)). |

### Alternate preset for team review (strict `#387` ordering)

If the team prefers outer zones to open *before* the first collapse wave (matching the literal order `early phase → zones open → map shrinks`), the same settings support swapping `0:45` and `1:00`:

- `0:00 – 0:45`: Early phase (locked)
- `0:45` (`0:40` warn): **Stage 1 unlock: Outer zones open**
- `1:00` (`0:55` warn): **Collapse Wave 1** (Waves 1–9 run `1:00 – 3:00`)
- `1:30` (`1:25` warn): **Stage 2 unlock: Center Arena opens**
- `2:55` / `3:00`: **Final stage** → `4:00` Ghost cutoff → `5:00` End

Both presets use identical server logic and can be A/B tested live via the admin page during playtests.

## Barrier and server rules (for #388)

1. **Full-wall removal, not narrow gates**: When a barrier group opens, every tile in that group becomes plain floor (`.`) via standard `snapshot.tileChanges`. Removing the entire barrier prevents player bottlenecks and stops bots from getting stuck at narrow doorways.
2. **Collision while locked**: Locked barrier tiles behave like indestructible walls (`#`) for living players, bots, ghosts, normal/piercing blasts and kicked bombs (and thrown bombs must not cross into a locked zone).
3. **Coastline collapse compatibility**: Under `"coastline"` collapse ([protocol-v0.md](protocol-v0.md#collapse-and-results-107)), static 4-connectivity from `(50, 50)` must treat openable barrier tiles as passable, otherwise sealing the Center Arena would falsely mark the entire outer ring as disconnected from the center.
4. **Distinct client warnings**: Outer unlock and center unlock use separate warning messages so players immediately understand why the center stays sealed after outer zones open.

## Map contract (for #384 and future maps)

Any map (circular island, square, rectangular, or irregular) supports this pacing as long as it provides:

1. **3 balanced outer spawn zones**: Each holds 11 squad spawn clusters (3 squadmates close together, each with a surrounding crate pocket), with roughly symmetric playable area, crate density and healing-tile count.
2. **1 sealed Center Arena (~7%–10% of playable land)**: Zero spawns, aligned with the map's final collapse target, with little or no stealth cover (`g`).
3. **Balanced collapse pressure**: Each outer zone has a comparable outer edge exposed to Wave 1 and a comparable travel distance to the center barrier.
   - Circular/irregular islands use `collapseShape: "coastline"`.
   - Square/rectangular maps use `collapseShape: "rectangle"` (non-square rectangles should scale X/Y inset proportionally toward the Center Arena so the final zone stays compact).
4. **Explicit barrier markers**: `outer_barrier` and `center_barrier` tiles marked separately from permanent walls `#`.

## Admin-configurable timings (for #389)

All match-pacing timings live in next-match server settings and can be adjusted from the admin page without restarting:

| Setting | Default (ms) | Validation / Notes |
|---|---:|---|
| `zonesEnabled` | `true` | `boolean`. When `false`, all barrier tiles start as open floor `.`. |
| `zoneWarningMs` | `5_000` | Warning duration before each barrier group opens (fixed or configurable `>= 1_000`). |
| `outerZoneOpenMs` | `60_000` | Integer `>= zoneWarningMs`. May be before or after `collapseStartMs`, but must open before outer zones are crushed (at most `collapseStartMs + 2 * collapseIntervalMs`). |
| `centerZoneOpenMs` | `90_000` | Integer `>= outerZoneOpenMs`. Setting `centerZoneOpenMs === outerZoneOpenMs` produces a single-stage full unlock. Must open at least 1–2 waves before collapse reaches the center barrier. |
| `collapseStartMs` | `45_000` | Integer `>= 5_000` (`COLLAPSE_WARNING_MS`). |
| `collapseIntervalMs` | `15_000` | Integer `>= 5_000`. Last wave must finish before `matchDurationMs`. |
| `matchDurationMs` | `300_000` | Integer, leaving room for Final Stage and the `60_000` ms ghost-free ending (`ghostPlayEndsAtMs = max(0, matchDurationMs - 60_000)`). |

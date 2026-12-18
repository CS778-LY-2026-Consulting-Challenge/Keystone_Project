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
- **Center Arena sizing**:
  - **New-map design target (#384)**: Size the sealed Center Arena interior to roughly **7%–10% of total playable land** — larger than the final safe zone after Wave 9 so it works as a mid-game loot rush before the final climax.
  - **Current `100 × 100` island reference (`6,615` total land tiles, measured around generator center `(49.5, 49.5)`)**: A radius-12 octagon interior (`octDist < 12`, excluding barrier tiles) covers **464 tiles (`7.0%` of the 6,615 land tiles)** and a radius-12 circle covers **448 tiles (`6.8%`)**, leaving roughly **~2,000–2,050 land tiles per outer zone** after excluding divider cells. On the current island, Wave 9 (`inset = 45`) leaves **196 tiles in a centered `16 × 16` octagon** with `symmetricFinal`, or the original 99 tiles in a `12 × 11` bounding box for older coastline clients (Wave 8 at `inset = 40` leaves `320` tiles with max octagon radius `10.5`).
- **Multi-biome & multi-shape support**: Visual biomes do not have to match zone count 1-to-1. On the 8-biome island, the 3 outer zones naturally group adjacent biomes (e.g. `-150°`, `-30°`, `+90°`: Ruins/Snow/Volcano, Desert/Mushroom/Swamp, Swamp/Bamboo/Autumn). Square or rectangular maps split their outer ring into 3 equal-area sectors around a central arena.

## Two-stage unlock and anti-hiding

Barriers come in two groups that open in **two stages**:

1. **Outer Barriers (`outer_barrier`)**: Separate Outer Zones 1, 2 and 3.
2. **Center Barrier (`center_barrier`)**: Seals the Center Arena from the outer ring.

Both barrier groups give a **5-second global warning** (HUD notice, countdown sound, flashing barriers) before disappearing.

### How we stop players from hiding

1. **Stage 1 unlock (`0:45`) — Outer ring merges**: Outer barriers open right after the 45-second early phase, merging all 3 outer zones into one continuous ring so squads cannot stay sealed off in a quiet corner.
2. **Immediate outer-rim collapse (`1:00`) — Edge push**: Just 15 seconds after outer zones open, Collapse Wave 1 trims the outermost edge (~4–5 tiles on the `100 × 100` island) and repeats every `15s`, pushing edge campers steadily inward.
3. **Stage 2 unlock (`1:30`) — Center Arena opens (resource pull)**: The Center Arena starts untouched and holds fresh crates, a center healing tile and future airdrops (#404). Squads that stay passive on the outer ring fall behind on power-ups while the collapse closes behind them.
4. **Low-cover final arena + conditional climax**: The Center Arena contains little or no stealth cover (`g`), and when the final collapse wave finishes (`3:00` by default), the Block 8 climax feature (#390) activates if enabled in the admin page (#391) to break any late-game stalemate.

## Match timeline

Match simulation time (`elapsedMs`) starts after the `3, 2, 1, GO!` countdown ([protocol-v0.md](protocol-v0.md#start-countdown)).

### Implemented `island` schedule (3:00 match, 9-sector × 3-ring layout)

On the default `island` map, the outer board is further subdivided into **9 sectors × 3 concentric rings + 1 sealed Center Arena** (`28 → 19 → 4 → 1` connected components), splitting each 3-player squad across distinct outer sectors (`11` players from `11` squads per sector at full capacity) while keeping `arena` on the 3-outer-zone (`0:45` / `1:30`) layout above:

| Elapsed time | Event | Details |
|---|---|---|
| `0:00 – 0:25` | **Outer Ring farming** | 9 isolated outer sectors (`28` total regions); `15%` basic crate loot (`b`, `r`, `s`), collapse-free. |
| `0:25` (`0:20` warn) | **Middle Ring opens** (`outer_barrier`) | Expands playable area across all 9 sectors `20 s` before Wave 1; unlocks tactical/defense/curse loot (`32%`) and 6 mid-game golden caches. |
| `0:45 – 2:29` | **Coastline Collapse Waves 1–9** | 9 regular waves every `13 s`, each warned `5 s` early. |
| `1:19` (`1:14` warn) | **Inner Ring & 3 Regions open** (`outer_barrier`) | Opens `5 s` before Wave 4 (`1:24`), merging into 3 symmetric super-regions (`3` sectors each); unlocks rare loot (`40%`). |
| `1:58` (`1:53` warn) | **Center Arena & Final Dividers open** (`center_barrier`) | Opens `5 s` before Wave 7 (`2:03`), unifying the map (`1` region); loot ramps to `45%` + 4 center golden caches. |
| `2:00` | **Ghost cutoff (modern rooms)** | `1:00` remaining (`max(0, matchDurationMs - 60_000)`). |
| `2:24` | **Final stage warning (`finalStageAtMs`)** | Wave 9 warning switches HUD and music to Final Stage. |
| `2:29 – 3:00` | **Wave 9 & Final Arena** | Centered 196-tile octagon with 37 irregular cover walls (`island_final_layout.json`); healing disabled, fast fuse, minimum blast range 3, `2` bomb damage (`3` damage sudden death from `2:39`). |

### Default timeline (5:00 match)

Follows the #387 order: **45s early phase → outer zones open → map shrinks (with Center Arena opening mid-shrink) → final stage**.

```text
0:00 ──────── 0:45 ──── 1:00 ─────── 1:30 ────────────── 3:00 ──────── 4:00 ──── 5:00
 │ Locked (45s) │ Outer Open │ Wave 1 │ Center Open (+W3) │  Waves 4–9  │ Final Stage │ Ghost Off* │ End
```

| Elapsed time | Phase / Event | Details |
|---|---|---|
| `0:00 – 0:45` | **Early phase — Locked zones** (`45s`) | 3 outer zones (11 squads each) + Center Arena sealed. Squads loot starting crate pockets and fight nearby squads in their own zone. |
| `0:40` | Outer unlock warning (`5s`) | HUD warns `Outer zones opening in 5s` while outer barriers flash. |
| `0:45` | **Stage 1 unlock: Outer zones open** | Intact tiles in all 3 outer barriers vanish (`tileChanges` → `.`). Outer ring becomes a single cross-zone arena; Center Arena stays sealed. |
| `0:55` | Wave 1 warning (`5s`) | Outer rim collapse warning begins. |
| `1:00` | **Collapse Wave 1** | Outermost edge collapses, pushing outer-rim players inward. |
| `1:15` | Collapse Wave 2 (`1:10` warn) | Outer ring continues narrowing toward the Center Arena perimeter. |
| `1:25` | Center unlock + Wave 3 warning (`5s`) | HUD warns `Center arena opening in 5s` alongside Wave 3 warning. |
| `1:30` | **Stage 2 unlock: Center Arena opens** + Wave 3 | Intact tiles in the center barrier vanish (`tileChanges` → `.`). Mid-game rush for untouched center loot (`75s` / 5 waves before Wave 8 crosses the `r = 12` border on the current island). |
| `1:45 – 2:45` | **Map shrinks** (Waves 4–8) | Waves repeat every `15s` (each with a `5s` warning), removing the remaining outer ring and compressing survivors into the center. |
| `2:55` | **Final stage warning (`finalStageAtMs`)** | Final collapse warning switches HUD and music to Final Stage. In rooms with a legacy ghost client lacking `ghostDeadline=1`, ghost play ends here ([protocol-v0.md](protocol-v0.md#ghost-play-111)). |
| `3:00` | **Collapse Wave 9 & Final stage climax** | Wave 9 locks in the final arena (196 tiles in a centered octagon with `symmetricFinal`; new-map target sized for climax play in #384). The Block 8 climax feature (#390) activates here if enabled in admin settings (#391). |
| `4:00` | **Ghost cutoff (modern rooms)** | `1:00` remaining (`max(0, matchDurationMs - 60_000)`) when every ghost-capable client in the starting lobby advertises `ghostDeadline=1`. Active ghosts switch to spectating. |
| `5:00` | **Match time limit** | Standard standings and draw rules apply ([game-rules.md](game-rules.md#winning-and-ranking)). |

### Optional playtest preset (Wave 1 push before outer unlock)

The admin timing controls also support starting Wave 1 *before* opening outer zones if the team wants to test tighter early anti-camping during playtests:

- `0:00 – 0:45`: Early phase (locked)
- `0:45` (`0:40` warn): **Collapse Wave 1** (trims outer edge while still locked)
- `1:00` (`0:55` warn): **Stage 1 unlock: Outer zones open** + Wave 2
- `1:30` (`1:25` warn): **Stage 2 unlock: Center Arena opens** + Wave 4
- `2:40` / `2:45`: **Final stage warning (`finalStageAtMs`)** (legacy mixed-room ghost cutoff) / **Wave 9 & optional Block 8 climax**
- `4:00` (modern rooms) / `5:00`: Ghost cutoff / Match time limit

## Barrier and server rules (for #388)

1. **Full-wall removal while preserving collapsed holes**: When a barrier group opens, **only intact (non-collapsed) barrier tiles** become plain floor (`.`) in the server map and `snapshot.tileChanges`. Any barrier tile that has already collapsed (`~`) stays `~`. If a barrier unlock and a collapse wave share the same tick, tiles in that wave's collapse band end the tick as `~` in both the server map and `snapshot.tileChanges` (never `.`). Removing all intact barrier cells prevents bottlenecks and stops bots from getting stuck at narrow doorways.
2. **Collision while locked**: Locked barrier tiles behave like indestructible walls (`#`) for living players, bots, ghosts, normal/piercing blasts and kicked bombs (and thrown bombs must not cross into a locked zone).
3. **Ghost landing restrictions while locked**: While any barrier group is locked, both *Return as a ghost* (possession return beside a spectated player) and nearest-floor fallback landings ([ghost-rules.md](ghost-rules.md#spectating-and-possession)) are restricted to zones currently reachable from the ghost's previous zone without crossing locked barriers. A ghost cannot land beside a spectated player in another sealed outer zone or inside a sealed Center Arena; if the watched target is in an unreachable zone, *Return as a ghost* falls back to the ghost's last valid position and then the nearest open floor in reachable zones (or switches to spectating if no reachable floor remains).
4. **Coastline collapse connectivity**: Under `"coastline"` collapse ([protocol-v0.md](protocol-v0.md#collapse-and-results-107)), each coastline map must declare a traversable connectivity starting tile inside its final arena that remains safe through the last collapse wave (for example, `(50, 50)` on the current `100 × 100` island). The static 4-connectivity flood fill starts from that map's declared anchor tile and treats openable barrier tiles as passable so sealing the Center Arena never disconnects the outer ring.
5. **Distinct client warnings**: Outer unlock and center unlock use separate 5-second warning notices so players immediately understand why the center stays sealed after outer zones open.

## Map contract (for #384 and future maps)

Any map (circular island, square, rectangular, or irregular) supports this pacing as long as it provides:

1. **3 balanced outer spawn zones**: Each holds 11 squad spawn clusters (3 squadmates close together, each with a surrounding crate pocket), with roughly symmetric playable area, crate density and healing-tile count.
2. **1 sealed Center Arena (design target: ~7%–10% of playable land)**: Zero spawns, aligned with the map's final collapse target, with little or no stealth cover (`g`).
3. **Balanced collapse pressure and protocol-aligned collapse shape**: Each outer zone has a comparable outer edge exposed to Wave 1 and a comparable travel distance to the center barrier.
   - Circular/irregular islands use `collapseShape: "coastline"` and declare their final-arena connectivity starting tile.
   - Square/rectangular maps use `collapseShape: "rectangle"` with the existing shared single `inset` on all four sides ([protocol-v0.md](protocol-v0.md#collapse-and-results-107)) so server collapses and client warning bands stay aligned. Rectangular maps should use a moderate aspect ratio so the final shared-inset rectangle fits cleanly inside the Center Arena (independent X/Y insets would require a separate protocol capability negotiation and legacy fallback).
4. **Explicit barrier markers**: `outer_barrier` and `center_barrier` tiles marked separately from permanent walls `#`.

## Admin-configurable timings (for #389)

All match-pacing timings live in next-match server settings and can be adjusted from the admin page without restarting:

| Setting | Default | Validation / Notes |
|---|---:|---|
| `zonesEnabled` | `true` | `boolean`. When `false`, all barrier tiles start as open floor `.`. |
| `zoneWarningMs` | `5_000` ms | Warning duration before each barrier group opens (`>= 1_000` ms). |
| `outerZoneOpenMs` | `45_000` ms | Integer `>= zoneWarningMs`. May be before or after `collapseStartMs` (to allow playtest presets), at most `collapseStartMs + 2 * collapseIntervalMs`. |
| `centerZoneOpenMs` | `90_000` ms | Integer `>= outerZoneOpenMs`. Setting `centerZoneOpenMs === outerZoneOpenMs` produces a single-stage full unlock. Must open at least 1–2 waves before collapse reaches the center barrier. |
| `collapseStartMs` | `60_000` ms | Integer `>= 5_000` ms (`COLLAPSE_WARNING_MS`). |
| `collapseIntervalMs` | `15_000` ms | Integer `>= 5_000` ms. Last wave must finish at or before `matchDurationMs`. |
| `matchDurationMs` | `300_000` ms | Integer, leaving room for Final Stage. Ghost deadline is `max(0, matchDurationMs - 60_000)` when every ghost-capable client in the starting lobby advertises `ghostDeadline=1`, or `finalStageAtMs` when any ghost-capable client lacks that flag ([protocol-v0.md](protocol-v0.md#ghost-play-111)). |

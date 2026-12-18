# Shared

What the client and the server must agree on, kept in one place so both sides follow the same version. The first item is the message format (issue #71).

The client is written in GDScript and the server runs on Node.js, so they cannot import the same code. This folder holds the specs and data files that both sides follow.

If you change a file here, check that the client and the server still match it.

## Player guide

[How to play](game-rules.md) explains wins and draws, ranks, items, ghost play and bot difficulty with examples. Keep the guide and the [in-game panel](../client/screens/start/game_rules_panel.gd) in step with the rules when defaults change.

## Message format (#71)

See [Protocol v0](protocol-v0.md) for the JSON v0 messages, field types, sequencing, full snapshots and validation. See [Binary snapshots](binary-snapshots.md) for the binary frame format, map acknowledgements and recovery.

## Free movement (#360)

See [Free movement](protocol-v0.md#free-movement-360) for the fixed-point 2D model, speeds, 90-unit default corner assist, the optional `input` fields `tick` and `move2`, and `match_start.movement`, and [binary v8 and v9 (v9 uses the freeMove flag)](binary-snapshots.md) for positions in snapshots. [How to play](game-rules.md#free-movement) explains the rules for players. [`movement-vectors.json`](movement-vectors.json) holds test vectors: the server and the client movement code must both reproduce every expected value exactly, so add a vector when you change a movement rule.

## Bomb rules (#101)

See [Bomb rules (#101)](bomb-rules.md) for bomb placement, collision, detonation, damage and server tick order.

## Ghost rules (#111)

See [Ghost rules](ghost-rules.md) for choices after knockout, ghost movement and bombs, and what happens when a player disconnects.

## Power-ups (#145)

See [Power-ups (#145)](power-ups.md) for the power-ups hidden in breakable walls, what each one does and when players pick them up.

## Class skills (#430)

See [Skill rules](skill-rules.md) for what each class's skill on Q does, its default values, how bots use skills and what clients see, and [Class skills](protocol-v0.md#class-skills-430) for the `skill` input, the snapshot field and `skill_hit`.

## Matchmaking rules (#369)

See [Matchmaking rules (#369)](matchmaking-rules.md) for the Find Match queue wait cap, bot filling, solo vs. squad rules and matchmade lobby flow.

## Zone plan and match timeline (#387)

See [Zone plan and match timeline (#387)](zone-plan.md) for the 3-outer-zone + locked-center layout, two-stage unlock, anti-hiding mechanics, default match timeline, multi-map contract and admin timing settings.

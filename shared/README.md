# Shared

What the client and the server must agree on, kept in one place so both sides follow the same version. The first item is the message format (issue #71).

The client is written in GDScript and the server runs on Node.js, so they cannot import the same code. This folder holds the specs and data files that both sides follow.

If you change a file here, check that the client and the server still match it.

## Player guide

[How to play](game-rules.md) explains wins and draws, ranks, items, ghost play and bot difficulty with examples. Keep the guide and the [in-game panel](../client/screens/start/game_rules_panel.gd) in step with the rules when defaults change.

## Message format (#71)

See [Protocol v0](protocol-v0.md) for the JSON v0 messages, field types, sequencing, full snapshots and validation. See [Binary snapshots](binary-snapshots.md) for the binary frame format, map acknowledgements and recovery.

## Bomb rules (#101)

See [Bomb rules (#101)](bomb-rules.md) for bomb placement, collision, detonation, damage and server tick order.

## Ghost rules (#111)

See [Ghost rules](ghost-rules.md) for choices after knockout, ghost movement and bombs, and what happens when a player disconnects.

## Power-ups (#145)

See [Power-ups (#145)](power-ups.md) for the power-ups hidden in breakable walls, what each one does and when players pick them up.

## Zone plan and match timeline (#387)

See [Zone plan and match timeline (#387)](zone-plan.md) for the 3-outer-zone + locked-center layout, two-stage unlock, anti-hiding mechanics, default match timeline, multi-map contract and admin timing settings.

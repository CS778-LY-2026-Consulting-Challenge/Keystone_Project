# Matchmaking rules (#369)

Rules for **Find Match** matchmaking in Block 2 (#349), so the server queue (#372) and the start-screen UI (#373) build against one agreed specification. See [Protocol v0](protocol-v0.md#matchmaking-queue-369) for the JSON v0 message format.

## Summary

| Rule | Decision |
|---|---|
| Maximum queue wait | **15 seconds** from when the earliest player in the batch entered the queue |
| Matchmade lobby countdown | **5 seconds** fixed countdown starting immediately when the matchmade lobby is created (never paused or reset), for **20 seconds** hard worst-case wait before `match_start` |
| Early start when full | Immediately when the queue reaches `roomCapacity` human players (`27` now; `99` after #370) |
| Minimum human players | **1** — a solo player still gets a match when the 15-second wait expires |
| Bot filling | **Yes** — bots fill empty seats up to **99 total players**, following the server's bot-fill and admin API settings |
| Friends queueing together | **No (solo queue only)** in Sprint 3 — friends play together via **Create Room** / **Join Room** (and **Play Again** keeps former squadmates together) |

## Queueing and wait cap

- **One shared FIFO queue.** Every player who presses **Find Match** joins a single server-wide queue in arrival order. There is no skill-based rating or region split.
- **15-second hard cap per player.** Each queued entry records its `queuedAt` timestamp. The active batch deadline is `oldest.queuedAt + 15_000 ms`, where `oldest` is the earliest player still in the queue.
  - Joining the queue never resets or extends the deadline for players already waiting.
  - If the oldest queued player cancels or disconnects, the deadline recalculates from the next oldest remaining player's `queuedAt` (launching immediately if that player has already waited 15 seconds). If the queue becomes empty, the timer stops.
- **Immediate launch when full.** As soon as the queue holds at least `roomCapacity` human players (`27` now; `99` once #370 raises `ROOM_CAPACITY`), the server immediately takes the first `roomCapacity` players in FIFO order and forms a matchmade lobby without waiting for the timer. Any remaining queued players stay in the queue with their original `queuedAt` timestamps for the next batch.
- **Timer expiry launch.** When the 15-second deadline is reached with at least one player in the queue, the server takes all queued players (up to `roomCapacity`) and forms a matchmade lobby. Even a single queued player starts a match rather than waiting indefinitely.
- **Queue status and cancelling.** While queued, players see the current queued player count, the room's human capacity (`targetCount`, equal to `roomCapacity`) and the remaining wait time (rounded up to whole seconds). A player can cancel at any time before a match is formed and return to the start screen without penalty.
- **Disconnects while queued.** If a queued player's WebSocket closes or drops, the server removes them from the queue immediately, recalculates the batch deadline from the oldest remaining player, and updates `queue_status` for the remaining queued players. On the client (#373), a drop while queued (before `joined`) returns to the start screen with a retryable error rather than silently re-queueing, so the player knows their queue wait was interrupted and can press **Find Match** again.

## Bot filling

- **Full 99-player matches by default.** When a matchmade lobby transitions to `match_start`, the server fills empty seats with bots up to `MAX_SEATS` (`99` players), using the same `fillBots()` rules as invite and play-again rooms:
  1. Complete every partially filled human squad to `3` players with bots.
  2. Add full bot squads of `3` until the match has `99` players.
- **Solo launch example.** If 1 human presses **Find Match** and nobody else queues within 15 seconds, the match starts with that 1 human, 2 bot squadmates on their squad, and 32 bot squads (98 bots total, 99 players).
- **Bot difficulty and secrecy.** Bot tiers follow the normal server rules (5 to 10 Advanced bots capped to the match's bot count, with the remainder randomly split between Beginner and Regular; or the admin `botMix` override). Neither IDs, display names, characters nor roster ordering reveal which players are bots.
- **Admin playtest overrides.** If an admin disables bot filling (`botFillEnabled: false`) or caps `maxBots` through [POST /admin/api/config](../server/ADMIN.md#post-adminapiconfig), newly starting matchmade matches honor those settings. If bot filling is disabled and only one human squad enters the match, the normal single-squad match rules in [How to play](game-rules.md#winning-and-ranking) apply.

## Squads and friends

- **Solo queue only for Find Match.** In Sprint 3, **Find Match** queues individual players rather than pre-made squads. There is no pre-queue party screen on the start screen.
- **Playing with friends.** Friends who want to guarantee being in the same squad or room use **Create Room** and **Join Room** with the 6-character invite code or shareable link, and choose their squad in the lobby. After a match, pressing **Play Again** (#147) also keeps former squadmates in the same squad while seats are free.
- **Automatic squad seating.** When a queued batch enters a matchmade lobby, players are placed into squads of `3` (`SQUAD_SIZE`) in FIFO queue arrival order (filling Squad 1, then Squad 2, and so on).
- **Switching squads in the lobby.** Once inside the matchmade lobby, any player can still send `switch_squad` to move to another squad with a free seat before the lobby countdown reaches zero.
- **Future extension.** If the team later adds pre-made squad queueing (for example, letting a private lobby's host queue their squad of 1–3 players as a unit), it can layer onto the queue as an optional extension without changing the solo `find_match` flow.

## Matchmade lobby and match start

- **Reuses the existing lobby flow.** When a batch launches, the server creates a matchmade lobby and sends each matched player the normal `joined` and `lobby_state` messages. Clients open the lobby screen and send `client_ready: true` automatically.
- **Fixed 5-second countdown (cannot be stalled).** A matchmade lobby starts its **5-second** countdown (`5,000 ms`, `countdownEndsAt = createdAt + 5_000 ms`) **immediately on creation**, regardless of `seatCount` or readiness.
  - Member departures, late joins/reconnects and `client_ready: false` do **not** cancel, pause or reset `countdownEndsAt`.
  - When `countdownEndsAt` reaches `0`, the match starts unconditionally even if one or more members have not yet sent `client_ready: true` (for example, a backgrounded browser tab or a scripted client). This preserves the hard 20-second worst-case cap (`15 s` queue + `5 s` lobby).
  - At start, bots fill remaining seats, `match_start` is logged with `reason: "matchmaking"`, and `match_start` + tick-0 `snapshot` go out (followed by the normal 3, 2, 1 start countdown when all human clients advertise `startCountdown=1`).
- **Host and early start.** The earliest member in the matchmade lobby is `hostPlayerId` (reassigning to the earliest remaining member if they leave). The host can press **Start Match** (`start_match`) to skip the remaining seconds once every member currently in the lobby is ready; if any member is not ready yet, the fixed 5-second countdown finishes on its own.
- **Leaving the lobby.** A player leaving the matchmade lobby releases their seat immediately without resetting the countdown. If the lobby becomes empty before the countdown expires, the room is discarded.
- **Isolation from private and `play_again` lobbies.** Private rooms (`create_room`) and `play_again` lobbies (#147) are separate from matchmade lobbies:
  - Private rooms and `play_again` lobbies never pull players from the matchmaking queue, and queued batches never enter them.
  - Incoming `play_again` requests never join an open matchmade lobby (matchmade lobbies use their own room flag rather than `room.playAgain`).
  - Pressing **Play Again** after a matchmade match ends (or after knockout) uses the existing `play_again` flow (#147) on the same WebSocket connection.
- **`join_room` and lobby reconnect.** A matchmade lobby carries a valid `inviteCode` and `inviteUrl` and accepts `join_room` while `phase === "lobby"` and `seatCount < maxSeats`, so a player whose connection drops briefly in the matchmade lobby can reconnect via the existing `join_room(inviteCode, displayName, squadId)` flow and reclaim their squad seat if space remains. Rejoining or joining does not reset or extend the fixed 5-second countdown.

## Configurable defaults

For automated tests and playtest tuning, the server may expose the queue wait cap as a constructor/configuration option while keeping the defaults below:

| Constant | Default | Notes |
|---|---|---|
| `MATCHMAKING_WAIT_MS` | `15_000` (15 s) | Maximum time any player waits in the queue before a matchmade lobby is formed |
| `MATCHMAKING_LOBBY_COUNTDOWN_MS` | `5_000` (5 s) | Fixed countdown in a matchmade lobby starting immediately on creation (cannot be paused or reset) |
| `ROOM_CAPACITY` | `27` (`99` after #370) | Human player count that triggers immediate launch from the queue |
| `MAX_SEATS` | `99` | Total match roster size after bot filling |
| `SQUAD_SIZE` | `3` | Seats per squad |

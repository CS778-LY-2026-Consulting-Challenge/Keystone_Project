# Admin API

The admin API lets the team check and control the server during playtests and load tests. It lives under `/admin/api/` on the game server. The [admin page](#the-admin-page-75) at `/admin` (#75) uses the same API from a browser.

| Endpoint | Issue | What it does |
|---|---|---|
| `GET /admin/api/state` | #74 | Rooms, matches, player counts, timers, match settings and server metrics |
| `POST /admin/api/match/start` | #116 | Force a lobby to start |
| `POST /admin/api/match/reset` | #116 | Start a fresh match with the connected players in the room |
| `POST /admin/api/match/end` | #116 | End a running match and publish its result |
| `GET /admin/api/events` | #116 | Read recent events from memory |
| `GET /admin/api/log` | #116 | Download the JSONL event log |
| `POST /admin/api/config` | #111, #159, #160, #285, #361 | Update `movement`, ghost settings, bot filling and limit, the collapse schedule, the bot mix and enabled power-ups for matches that start after the request |
| `GET /admin/api/bots` | #285 | List the bots of a match with their difficulty, hearts and position |
| `POST /admin/api/bots/difficulty` | #285 | Change the difficulty of one bot or all bots in a running match |
| `POST /admin/api/bots/mix` | #285 | Set how many bots of a running match have each difficulty |

## The admin page (#75)

Open `/admin` on the server in a browser, for example https://cs778.gaoharry.com/admin or, on your machine, http://127.0.0.1:3000/admin. Choose **Continue with GitHub** when GitHub sign-in is configured. Only explicitly allowed GitHub users can enter; the header shows the signed-in account. The browser keeps an HttpOnly session cookie, and the page does not receive a GitHub access token. If GitHub sign-in is not configured, the page offers the existing admin-token form. The page itself holds no secrets, so it is served before sign-in.

The page polls `GET /state` and `GET /events?limit=200` every 2 seconds, and `GET /bots` while **Bots** is open. It has six tabs, and the open tab is in the URL hash, for example `/admin#rooms`:

- **Overview**: totals for rooms in each phase, humans, bots, alive players and ghosts, then the uptime and server metrics, including memory and reconnects. Tick time turns amber from 10 ms and red from 25 ms (a tick has 50 ms). CPU turns amber from 50 % and red from 80 %. Below the current metrics, line charts show tick time p95 and outgoing traffic rate over the last five minutes (#158). The last 10 match results follow the charts.
- **Rooms**: one card per room with its phase, countdown or time left, counts and result, and a **Bots** button once the match has started. The [playtest](#running-a-playtest-417) room's card has a **Playtest** badge and an amber edge, and its lobby says **Waiting for admin**. Click a playing or finished room card or its **View events** button to see up to 200 events for that match, newest first. The dialog refreshes with the dashboard while open. **Start** forces a lobby to start. **Reset** and **End** ask for confirmation in a dialog first, and send the `matchId` the card showed, so a confirmation cannot act on a match that has replaced it. A message in the corner says whether a command worked.
- **Bots** (#285, #376) lists living bots and ghosts together. Each bot keeps its difficulty when it becomes a ghost. Filter by status, difficulty or name. Change one row or set the entire match to one tier, including rows hidden by filters. Inactive rows and finished matches are read-only. Expand **This match · redistribute by count** to randomly reassign tiers across the roster. **New matches · default percentages** sets the split for new or reset matches and leaves active matches unchanged.
- **Power-ups**: on/off switches for each power-up kind in the next match, with **Enable all** and **Disable all** shortcuts, the server's effective `POWER_UP_SHARE` wall drop chance, and each enabled kind's live share among actual drops. Beside it, a comparison table shows each power-up's on/off state in a running match next to the next match, highlighting differences.
- **Skills**: the class skill values for the next match (#430), one box for each class, with times in seconds and each field's range from the server. **Defaults** fills in the default values; **Save** sends only what changed.
- **Settings**: a form for the next match's ghost settings (cooldown in seconds, five-second minimum; a room with an older client can use a ten-second minimum for that match), bot fill settings (#159: bot fill on/off and maximum bots from 0 to 98), and collapse schedule (#160: first collapse in minutes and seconds, interval in seconds, five-second minimum, with a live summary of the resulting final stage and last collapse times against the match length). Expand **Preview collapse times** to see each wave's warning, collapse and remaining match time; small maps that skip unused insets show only the waves a new match will run. Beside it, every setting of the next match next to those of a running match; pick the room when several matches run. Values that differ are highlighted.
- **Events**: the latest 50 events, newest first. The filter hides `hit` events by default, because bots in a full match send many; it can show all events or one type. **Download the log** saves the JSONL from `GET /log`.

The button in the top bar switches the page between English and Chinese, and the browser remembers the choice. The first visit uses Chinese when the browser's language is Chinese. Event types, event details and finish reasons stay as the server writes them, so they match the downloaded log. A new piece of text on the page needs an entry in both languages in `STRINGS` in `admin-page.js`. **Sign out** revokes a GitHub session on the server and clears everything the page showed. In token mode it removes the token from this browser. The dashboard appears only after authentication and a successful poll; answers from earlier sessions are dropped. If GitHub sign-out cannot reach the server, the page stays hidden and offers a retry instead of claiming the server session was revoked.

The page is plain HTML, CSS and JavaScript in [`src/admin-page/`](src/admin-page/), with no framework and no build step. The server reads the three files at start-up and sends them with `Cache-Control: no-store` and a Content Security Policy that lets the page load only its own files and call only this server.

## Running a playtest (#417)

1. Send everyone the fixed link, for example https://cs778.gaoharry.com/dev/?room=playtest, as early as you like. It names no room, so it still works after a redeploy.
2. At the agreed time, players open the link and join the playtest lobby automatically (and if they leave to change their name or character, or arrive while a match is already running, **Join Playtest** stays at the top of the start screen so they can enter again without reloading). The first one creates the playtest lobby and everyone after joins it, up to the same room capacity as **Create Room**. Nobody is host: players cannot start the match and the lobby never counts down. It says it is waiting for the organisers.
3. Press **Start** on the room card with the **Playtest** badge on the **Rooms** tab. The match starts whether or not everyone pressed ready, with the next match settings, as for any **Start**.
4. While the match runs, the link refuses newcomers with a message that the match has already started.
5. **Play again**, after a knockout or at the end, takes players back to the playtest lobby, which waits for the next **Start**. While the first match is still running, its card and the new lobby's card both have the badge.

The same flow works with a local server: run the client with `--room=playtest` (see [TESTING.md](../TESTING.md#local-client-local-server)). The [protocol](../shared/protocol-v0.md#playtest-lobby-417) has the details.

## GitHub sign-in

Register a dedicated GitHub OAuth App for this dashboard, using [GitHub's setup guide](https://docs.github.com/en/apps/oauth-apps/building-oauth-apps/creating-an-oauth-app). Use `https://cs778.gaoharry.com/admin` as the homepage and exactly `https://cs778.gaoharry.com/admin/auth/github/callback` as the callback URL. Keep callback wildcard matching disabled. The app is for identifying a user only; do not request repository or email scopes. A dedicated app avoids reusing broader permissions previously granted to an unrelated app.

Set all four variables together in `/srv/keystone.env` (or in the local process environment):

```dotenv
ADMIN_GITHUB_CLIENT_ID=<OAuth app client ID>
ADMIN_GITHUB_CLIENT_SECRET=<OAuth app client secret>
ADMIN_GITHUB_CALLBACK_URL=https://cs778.gaoharry.com/admin/auth/github/callback
ADMIN_GITHUB_ALLOWED_USER_IDS=268293952,221907327,266911100,221905970,265704156
```

The example allowlist is the approved team: `xiln630` (268293952), `wwan509` (221907327), `BoniHe` (266911100), `chenjunxi424` (221905970), and `HuiyuGao26` (265704156). For additional approved members, resolve each account's immutable numeric ID, for example `gh api users/xiln630 --jq .id`, and add IDs separated by commas. Authorization uses IDs, so a username change does not give access to a different account. Repository access or organization membership alone does not grant dashboard access. Do not add members without approval.

Keep the client secret out of Git, browser code, URLs and screenshots. Preserve existing entries such as `ADMIN_TOKEN` when editing the environment file; do not replace the whole file. `compose.yaml` already loads it. Recreate the container after a completed configuration change; a restart alone does not load new environment variables. This ends running matches.

For local development register a separate callback such as `http://127.0.0.1:3000/admin/auth/github/callback`. Unencrypted callback URLs are accepted only for `localhost` or `127.0.0.1`; production requires HTTPS. The browser URL must use the same origin as the configured callback so session writes pass Origin validation. An entirely absent/blank GitHub configuration leaves token mode available. A partial or unsafe GitHub configuration fails startup instead of opening an unrestricted login.

The server uses the authorization-code flow with a browser-bound, ten-minute state and PKCE S256. It obtains the current identity directly from GitHub, checks the allowlist, and discards the GitHub access token. Sessions expire after eight hours, at sign-out, or on a server restart. Sessions are kept only in memory, up to 1000. A sign-in that has not come back from GitHub is kept only in that browser's encrypted HttpOnly cookie, so requests to start sign-ins cannot crowd out anyone else's. The server remembers a sign-in only from its callback: at most 100 exchanges with GitHub at once (more get a sign-in error instead of dropping one under way), and used sign-ins until they expire, so a replayed callback is refused. A restart ends sign-ins in progress. A new login rotates that browser's prior session. GitHub or network failures return a generic sign-in error without exposing credentials.

| Endpoint | Purpose |
|---|---|
| `GET /admin/auth/session` | Discover available login methods and the current session. Authenticated sessions receive the user ID/login and a CSRF token; no OAuth credentials are exposed. |
| `GET /admin/auth/github` | Start GitHub sign-in. |
| `GET /admin/auth/github/callback` | Validate the one-time callback and return to `/admin`. |
| `POST /admin/auth/logout` | Revoke the current session and clear its cookie. |

The session cookie is HttpOnly and SameSite=Lax; HTTPS deployments also use Secure, host-only cookies. A session-authenticated write (including logout) must have the configured origin in `Origin` and its session's CSRF token in `X-CSRF-Token`. The page handles both automatically. An explicitly supplied invalid Authorization header is rejected rather than falling back to a browser cookie. Auth routes and API responses are not cached.

GitHub login can be enabled alongside `ADMIN_TOKEN` for existing scripts and emergency access. To require GitHub authentication exclusively, remove `ADMIN_TOKEN` after the new login has been verified. Changing the allowlist and recreating the service revokes existing sessions. The app's client ID, client secret and website sessions are separate from the `gh` CLI.

## The admin token

Scripts can continue to send the admin token in the `Authorization` header:

```
Authorization: Bearer $ADMIN_TOKEN
```

- The server reads the token from the `ADMIN_TOKEN` environment variable. Without it or a complete GitHub login configuration, every `/admin/api/` request gets `503`.
- Send the token only in the header. The server ignores a token in the URL.
- Never commit the token. This guide and scripts write it as `$ADMIN_TOKEN`.

### On your machine

Pick any value and start the server with it:

```sh
export ADMIN_TOKEN=local-admin
ADMIN_TOKEN=$ADMIN_TOKEN npm start --workspace=server
```

### On the live server

The token is in `/srv/keystone.env` on the VPS, as one line `ADMIN_TOKEN=...`. The file is outside `/srv/keystone`, so deploys and rollbacks never touch it, and `compose.yaml` loads it into the container. If the file is missing and no other environment variables configure authentication, the server still starts and `/admin/api/` answers `503`.

To use the token from your own machine, log in to the VPS ([DEPLOYMENT.md](../DEPLOYMENT.md#the-vps)) and copy the value:

```sh
sed -n '/^ADMIN_TOKEN=/p' /srv/keystone.env
```

To rotate a token, replace only the `ADMIN_TOKEN` line with a long random value and recreate the container. Preserve all GitHub OAuth entries and other settings. This restarts the server, which ends any match in progress.

```sh
sudo touch /srv/keystone.env
sudo chown deploy:keystone /srv/keystone.env
sudo chmod 640 /srv/keystone.env
# Edit only ADMIN_TOKEN; keep any ADMIN_GITHUB_* and other existing settings.
sudoedit /srv/keystone.env
cd /srv/keystone && docker compose -f server/compose.yaml up -d
```

The file belongs to the `deploy` user and the `keystone` group with mode `640`, so the deploy workflow and the team's accounts can read it and nobody else can. The first three lines set this before the token is written. `docker compose restart` does not pick up a new token: use `up -d`. Caddy sends every path except `/dev/` and `/play/` to the game server, so `/admin` and `/admin/api/` need no Caddy change.

## Responses

Every response has `Cache-Control: no-store`. The log download is JSONL. Other responses and errors are JSON.

| Status | When |
|---|---|
| `200` | The request worked. |
| `400` | The JSON body, configuration values or event limit are invalid. |
| `401` | No valid admin session or bearer token was supplied, or the session expired. |
| `403` | A session-authenticated write has a missing or invalid Origin/CSRF token. |
| `404` | The route or requested room was not found. |
| `405` | The endpoint exists but takes another method. The `Allow` header lists it. |
| `409` | The room's phase or connections do not allow the requested match command. |
| `413` | The configuration or match request body exceeds 1 KiB. |
| `503` | Neither token nor GitHub authentication is configured, or GitHub sign-in is unavailable. |

## Match commands (#116)

Set `ROOM_ID` to the `roomId` from `GET /admin/api/state`. Each successful command returns the updated room in the same shape as an entry in `state.rooms`.

The body can also hold the room's `matchId` from `GET /admin/api/state`. The command then runs only if the room still has that match, and otherwise answers `409` with the room's current `phase` and `matchId` (`null` in a lobby). Send it with `reset` and `end` whenever you act on a match you looked at earlier, as the admin page does. Without it, the command acts on whatever the room holds.

```sh
ADMIN_API=http://127.0.0.1:3000/admin/api
curl -fsS -H "Authorization: Bearer $ADMIN_TOKEN" -H 'Content-Type: application/json' \
  -d "{\"roomId\":\"$ROOM_ID\"}" "$ADMIN_API/match/start"
curl -fsS -H "Authorization: Bearer $ADMIN_TOKEN" -H 'Content-Type: application/json' \
  -d "{\"roomId\":\"$ROOM_ID\"}" "$ADMIN_API/match/reset"
curl -fsS -H "Authorization: Bearer $ADMIN_TOKEN" -H 'Content-Type: application/json' \
  -d "{\"roomId\":\"$ROOM_ID\"}" "$ADMIN_API/match/end"
```

- `start` starts a lobby immediately, regardless of readiness or countdown. It is the only way to start the [playtest lobby](#running-a-playtest-417).
- `reset` starts a fresh match in a playing or finished room with at least one connected player. It keeps connected players in their squads, fills vacant seats with bots and issues fresh resume tokens. If the previous match was running, the log closes it with `admin_reset` and a null winner.
- `end` finishes a playing match under the time-limit rules. Multiple surviving squads share first place and produce a draw. The server advances one tick to deliver the final result snapshot. The event log uses `admin_end` to identify the manual finish.
- Both `start` and `reset` apply `nextMatchSettings` through the same initialization as a normal lobby start.

## Playtest events (#116)

Use the full log after a playtest to answer these questions (#415).

- How long did matches last, who won, and how did bot counts affect outcomes?
- What knocked players out, which power-ups did they collect, and how long did they play as ghosts?
- Who left early, resumed, or chose Play again? How many reached another match?
- At which match ticks did round-trip time rise or frame rate fall? Do those patterns differ by browser family or screen size?
- Which spawn points, terrain and routes see early knockouts? How quickly do players move and place their first bomb?
- How often do players use their power-ups, hit themselves, choose ghost play or reconnect? How does each bot tier perform?

```sh
curl -fsS -H "Authorization: Bearer $ADMIN_TOKEN" "$ADMIN_API/events?limit=50"
curl -fsS -H "Authorization: Bearer $ADMIN_TOKEN" "$ADMIN_API/log" -o events.jsonl
```

`GET /events` returns `{ "events": [...] }` in oldest-to-newest order within the requested window. `limit` defaults to 50 and accepts integers from 1 to 200. The global and per-match windows each retain up to 200 events. Both exclude `bomb`, `positions`, `client_sample` and `server_sample` so frequent reports cannot push out joins, departures and knockouts. The full download includes all four types.

`GET /log` serves the full JSONL file as an attachment, one event per line in recording order. The local default is `server/data/playtest.jsonl`. Use `EVENT_LOG_PATH` to set a different path. Docker stores it on the `event-log` volume, so the file survives container replacement.

Add `matchId` from `GET /state` to `GET /events` to read the current match of a room. Each room keeps up to 200 events for its match independently of the global event window. The endpoint returns `404` after the room is removed or starts another match. Use the downloaded JSONL log to look up those matches or older events by `matchId`.

Each event includes `type`, UTC timestamp `at`, `roomId`, `matchId`, and simulation `tick`. Lobby events have a null `matchId` and `tick`. Link lobby joins to participants by `roomId` and `playerId`, then group events by `matchId`. Count a departure followed by a resumed join separately from a permanent exit. Follow Play again to the next lobby and check its participants to confirm another start. Independent visits have no persistent player identifier.

The log uses anonymous seat IDs. It excludes real names, nicknames, IP addresses, invite codes, raw user agents, request headers and tokens. Older `events.jsonl` files may contain nicknames. The default local and Docker paths now use a fresh `playtest.jsonl`. If overriding `EVENT_LOG_PATH`, choose a fresh path before collecting data. The download still uses the filename `events.jsonl`.

| Event | Additional data |
|---|---|
| `join`, `leave` | Player ID, squad ID and player kind. A resumed join has `resumed: true`. A join from Play again has `playAgain: true`. A join from the matchmaking queue has `matchmaking: true`. A leave includes `voluntary` and `midMatch`. |
| `play_again` | Departure from the old match with `midMatch`, `nextRoomId` and `nextPlayerId`. This replaces the old seat's `leave` event. |
| `pickup` | Successful collection with the [power-up tile code](../shared/power-ups.md) in `powerUp` and position `x`, `y`. |
| `client_sample` | Optional self-reported `pingMs`, `fps`, `browser`, `width` and `height`, plus the [optional counters](../shared/protocol-v0.md#optional-playtest-samples-415) such as `maxFrameMs` and `maxSnapshotsPerFrame`. Hidden pages skip reports. Missing samples can also mean a stalled connection or an older client. |
| `hit` | Victim and credited attacker IDs, bomb ID, damage and remaining hearts. A shielded hit has `damage: 0`. |
| `knockout` | Player and cause (`bomb`, `vent`, `collapse` or `disconnect`). Bomb knockouts identify the bomb and the attacker credited for it. After a dropped connection, a `disconnect` knockout is recorded only if the player is still alive when the 10-second grace period expires. |
| `bomb`, `ghost_bomb` | Successful placement with `bombId`, player, and tile `x`, `y`. Match hits to placements by match and bomb ID. |
| `ghost_choice` | Accepted explicit choice (`ghost` or `spectate`) and previous mode in `from`. Automatic changes on disconnect or timeout are excluded. |
| `heal` | A heart restored on a healing tile and its coordinates. Pickup hearts use `pickup` with code `h`. |
| `positions` | Once per simulation second, `points` contains `[playerId, x, y, ghostFlag]` for connected human seats that are alive or playing as ghosts. |
| `server_sample` | Once per wall-clock second while any match is active, process CPU, RSS and heap bytes, bytes written during the sample interval (`outgoingBytes`), outgoing bytes/s (`outgoingBytesPerSecond`), connection count, tick count, P95 and maximum tick time in ms. `matchSnapshots` maps each match ID that sent snapshots during the interval to `{ "bytes", "sends" }`: the snapshot payload bytes (binary frames and JSON text, without WebSocket framing) and the number of snapshot frames given to its sockets. Frames the server skipped or dropped are not counted. When a match ends, one more sample reports its last frames even if no other match is active. Room, match and tick are null. Correlate via UTC timestamps. |
| `bot_difficulty` | `difficulty` and the number of `bots` changed through the admin API. `playerId` names the selected bot for individual edits. |
| `bot_mix` | The `beginner`, `regular` and `advanced` counts set through `POST /admin/api/bots/mix`. |
| `match_start` | Start reason (`lobby`, `play_again`, `matchmaking`, `admin_start` or `admin_reset`), `playtest: true` for a [playtest](#running-a-playtest-417) match, effective settings, human and bot counts, and `participants` with `playerId`, `squadId` and `playerKind` for each seat. |
| `match_end` | Finish reason, `winnerSquadId` (null for no winner), elapsed simulation time in `elapsedMs`, and human, bot, connected, alive and active ghost counts at the end. `ghostMsByPlayer` maps each human ID to simulation milliseconds in ghost mode, including disconnected ghost seats until expiry. A room removed after its last seat leaves or expires ends with `abandoned`. A running match still retained at server shutdown ends with `server_shutdown`. |

### Lag measurements (#444)

- A `client_sample` may include `maxSocketGapMs` (longest gap between socket reads before snapshot handling), `dpr` (device pixel ratio), and `canvasWidth` and `canvasHeight` (backing pixels). See the [protocol limits](../shared/protocol-v0.md#optional-playtest-samples-415).
- The server adds per-connection peaks since the last accepted report, match start or resume. `serverMaxSendGapMs` excludes the countdown pause. `serverMaxBufferedBytes` measures queued bytes just before and after snapshot sends. `serverMaxAckLagTicks` measures the largest acknowledgement lag at send time and stays null without a send after an acknowledgement. `ackLagTicks` gives the lag at report time.
- Each `server_sample` includes `maxTickGapMs` between tick starts, including gaps across sampling boundaries (null with fewer than two ticks). `eventLoopDelayP99Ms` and `eventLoopDelayMaxMs` measure Node event-loop delay at 10 ms resolution and are null without observations.

### Offline analysis

After downloading the complete file, run this command from the repository root with Node.js 22 or newer.

```sh
node server/playtest-report.js events.jsonl > report.json
```

For a quick lag check of one match, `node server/lag-report.js server/data/playtest.jsonl` prints a summary table. Add `--json` for the same metrics, `gapCounts` and individual `gaps`. The event-loop figures are the highest one-second p99 and maximum during the match. [TESTING.md](../TESTING.md) describes the standard lag test.

Bytes per snapshot is the match's `matchSnapshots` bytes divided by its sends, summed over every `server_sample`, so idle connections, admin traffic and other matches do not change it. Logs from before `matchSnapshots` only have the bytes the whole server wrote. For those the report divides `outgoingBytes` by ticks × connections, marks the value `(est.)` in the table and sets `bytesPerSnapshotEstimated: true` in `--json`.

The lag report counts each player window once when either snapshot or socket gap reaches 200 ms. It estimates **server** if the send gap reaches 150 ms or a server sample in the preceding six seconds shows a tick gap of at least 150 ms or a tick duration of at least 100 ms. Otherwise it estimates **browser** for a frame of at least 150 ms and **network** for the remaining windows. Missing measurements in older logs can make that fallback less reliable.

The playtest report groups seats by match and includes tile counts keyed by `"x,y"` for movement, ghost movement, placements, pickups and deaths. Movement samples cover humans. The other maps include bots. Use `match_start` for the map, server build SHA (`unknown` without a valid `GIT_SHA`), spawn coordinates, starting bot difficulty and lobby wait in wall-clock milliseconds. Admin resets have no lobby wait. A lobby exit without a start can be timed from the original join and leave rows.

- **Activity.** `match_end.activity` contains human first successful movement, terrain time and inactivity in simulation ms. An uninterrupted stretch of at least 10 seconds without movement input or an action counts in full as AFK. Neutral input heartbeats do not interrupt it. Disconnects, spectator mode and the countdown are excluded. Blocked movement counts as activity. The log never stores individual keys. The first bomb time includes automatic placements. Knockouts record coordinates and survival time. Surviving seats use match length in the report.
- **Retention.** The report links consecutive starts only through Play again. `exitAfterKnockoutMs` measures wall time to a departure and clears on resume. `resumeRate` uses resumable drops as its denominator, including connection replacement. A resumed join records `reconnectMs`. First-choice shares cover only players who made an explicit choice. An unfinished match or a download before the last departure can have incomplete totals.
- **Combat.** Hit rate is the fraction of placed bombs that hit at least one other player, including shield blocks. Ghost bomb damage follows the original placement. Damage dealt and kills follow game credit including kicks. Self-knockouts use that same credit. Damage taken counts hearts removed by hits. Bot kills per minute divide credited kills by assigned bot seat minutes, including eliminated seats and mid-game tier changes.
- **Power-ups.** `uses` counts successful kicks, throws, remote triggers, shield blocks, healing pickups, skull applications and transfers. Passive upgrades count steps with speed, steps through bombs, placements above the default simultaneous capacity, and placements with upgraded range, piercing or fast fuse. These measure use while equipped, without estimating how much advantage each gave.
- **Performance.** Ping summaries use the sampled round trips. See the [optional client counters](../shared/protocol-v0.md#optional-playtest-samples-415). `ackLagTicks` is the server tick minus the last acknowledged snapshot tick, or null before an acknowledgement. Snapshot gaps can reflect pauses, resyncs, or delayed processing and cannot establish packet loss. Final partial windows may be absent. The server skips periodic samples when more than 1 MiB of file writes are queued and adds `skippedSamplesBefore` to the next accepted event. Check `skippedSamples` in the report and monitor disk space during long tests. The file is append-only.

## `GET /admin/api/state`

```sh
curl -fsS -H "Authorization: Bearer $ADMIN_TOKEN" https://cs778.gaoharry.com/admin/api/state
```

For a local server, use `http://127.0.0.1:3000/admin/api/state`.

The server runs many rooms at once: each invite link has its own room of up to 99 people in 33 squads, which becomes its own 99-player match. The [playtest link](#running-a-playtest-417) leads to one more room of the same size. `rooms` lists all of them. A room is listed from `create_room` until its last player leaves, so finished matches stay listed while someone is still on the results screen. A match can stay listed with `connected: 0` while a living player is in their 10-second disconnect grace period or a binary client has a seat they can resume within 30 seconds of disconnecting.

```json
{
  "uptimeSeconds": 3605,
  "metrics": {
    "tickDurationMs": 0.36, "cpuPercent": 5.1, "outgoingBytesPerSecond": 204837,
    "memoryRssBytes": 54525952, "memoryHeapUsedBytes": 16777216, "connections": 2, "reconnects": 0
  },
  "metricHistory": {
    "endMs": 3605230, "windowMs": 300000,
    "samples": [[3604000, 0.49, 197480], [3605000, 0.51, 204837]]
  },
  "nextMatchSettings": {
    "map": { "name": "island", "width": 100, "height": 100 },
    "movementSpeed": 5, "countdownMs": 10000, "matchDurationMs": 180000,
    "collapseStartMs": 45000, "collapseIntervalMs": 13000, "finalStageAtMs": 144000,
    "ghostPlayEndsAtMs": 120000,
    "ghostsEnabled": false, "ghostBombCooldownMs": 5000,
    "botFillEnabled": true, "maxBots": 98, "botMix": null,
    "powerUpShare": 0.15,
    "enabledPowerUps": {
      "bomb": true, "range": true, "speed": true, "kick": true, "shield": true,
      "heal": true, "remote": true, "pierce": true, "throwGlove": false, "bombPass": true, "fastFuse": true, "skull": true
    }
  },
  "totals": { "rooms": 2, "lobby": 1, "playing": 1, "finished": 0, "humans": 2, "bots": 98, "alive": 99, "ghosts": 0 },
  "rooms": [
    { "roomId": "01f1…", "inviteCode": "Y5FOMK", "phase": "lobby",
      "humans": 1, "connected": 1, "ready": 0, "bots": 0, "alive": 0, "ghosts": 0, "countdownMs": null },
    { "roomId": "2697…", "inviteCode": "KLQY01", "phase": "playing", "matchId": "c737…",
      "humans": 1, "connected": 1, "bots": 98, "alive": 99, "ghosts": 0,
      "elapsedMs": 1600, "remainingMs": 298400, "result": null, "settings": { "…": "same fields as nextMatchSettings" } }
  ],
  "recentResults": [
    { "at": "2026-12-08T01:02:03.456Z", "roomId": "2697…", "inviteCode": "KLQY01", "matchId": "a1b2…",
      "reason": "time_limit", "winnerSquadId": 7, "elapsedMs": 300000,
      "humans": 1, "bots": 98, "connected": 1, "alive": 12, "ghosts": 0 }
  ]
}
```

| Field | Meaning |
|---|---|
| `uptimeSeconds` | Seconds since the server process started. It drops to 0 after a deploy or restart. |
| `metrics` | The server metrics from #115 and #152. The [server README](README.md#server-metrics-115) explains each field. |
| `metricHistory` | Up to 300 samples from the last five minutes, oldest first. `endMs` and each sample time use the same monotonic process clock. |
| `nextMatchSettings` | The settings the next match starts with. `POST /admin/api/config` updates `movement`, ghost settings, bot fill settings, collapse timing, the next-match bot mix, enabled power-ups and class skill values. |
| `skillLimits` | For each number in `nextMatchSettings.skills`, its `min`, `max` and `default` (#430). The **Skills** tab uses them. |
| `collapseWaveOffsets` | Interval indexes of the collapse waves a new match will run (`0` for the first wave). A small map can skip slots whose inset did not grow; the settings preview uses these offsets with a draft start and interval. |
| `totals` | `rooms` and the number of rooms in each phase, then `humans`, `bots`, `alive` and `ghosts` added up over all rooms. |
| `rooms` | One entry per room, oldest first. |
| `recentResults` | The last 10 finished matches, newest first, kept apart from the event log so other events cannot push them out. Each has `at`, `roomId`, `inviteCode`, `matchId` and the fields of its `match_end` event: `reason`, `winnerSquadId`, `elapsedMs`, `humans`, `bots`, `connected`, `alive` and `ghosts`. The list starts empty when the server starts. |

`metricHistory.samples` contains `[atMs, tickP95Ms, outgoingBytesPerSecond]` tuples. The server takes one sample about every second. `tickP95Ms` is the nearest-rank 95th percentile of all ticks measured during that sampling interval and is `null` if the interval had no ticks. Outgoing traffic uses the same rate as `metrics.outgoingBytesPerSecond`, rounded to whole bytes per second. The history starts empty after each restart. The time axis runs from `endMs - windowMs` to `endMs`.

Match settings:

| Field | Meaning |
|---|---|
| `map` | The map's `name`, `width` and `height` in tiles. `name` is `null` for the built-in `arena` map. |
| `movementSpeed` | Tiles per second. |
| `movement` | Present only for free movement. The fields are `mode`, `unitsPerTile`, `maxUnitsPerTick`, `colliderRadius`, `nudgeReach`, `move2Fallback` and `hurtRadius`, as in [`match_start.movement`](../shared/protocol-v0.md#free-movement-360). Send `null` to go back to grid movement. |
| `countdownMs` | Lobby countdown: the host started the match, or the room is full and everyone is ready. |
| `matchDurationMs` | Time limit of a match. |
| `collapseStartMs`, `collapseIntervalMs` | When the first collapse wave hits, and the time between waves. |
| `finalStageAtMs` | When the final collapse warning starts, as in `match_start`. |
| `ghostPlayEndsAtMs` | The elapsed time when ghost play ends. A room with an older ghost-capable client uses the final collapse warning. Other rooms use 60 seconds before the time limit, clamped to zero. |
| `ghostsEnabled`, `ghostBombCooldownMs` | Ghost toggle and minimum time between ghost bombs, in milliseconds. |
| `botFillEnabled`, `maxBots` | Whether bots fill vacant seats at match start (default `true`), and the maximum number of bots added (`0` to `98`, default `98`). When `botFillEnabled` is `false`, matches start with no bots while keeping `maxBots`. |
| `botMix` | `null` for the usual split between bot tiers ([server README](README.md#bot-difficulty)), or `{ "beginner", "regular", "advanced" }` with the whole percentage of bots in each tier. |
| `powerUpShare` | Chance for each breakable wall to hide a power-up at match start, from `0` to `1` (set at startup via `POWER_UP_SHARE`, default `0.8`). |
| `enabledPowerUps` | Object mapping each power-up kind (`bomb`, `range`, `speed`, `kick`, `shield`, `heal`, `remote`, `pierce`, `throwGlove`, `bombPass`, `fastFuse`, `skull`) to a boolean controlling whether it can hide inside breakable walls when a match starts (all `true` by default except `throwGlove`). |
| `skills` | The class skill values (#430): ranges, times in milliseconds, cooldowns, Hothead's heart cost, `selfDestructShape`, and `parasiteViewTiles`, how many tiles a rival with Mushy on their head can still see (default `1`; `0` does not block their view). [Skill rules](../shared/skill-rules.md) says what each one does. |

Each room:

| Field | Phase | Meaning |
|---|---|---|
| `roomId`, `inviteCode` | all | The room's ID and its six-character invite code. |
| `playtest` | all | `true` for the playtest lobby, matches started from it, and their `recentResults` entries. Other rooms leave it out. |
| `phase` | all | `lobby`, `playing` or `finished`. |
| `humans` | all | People in the lobby, or human seats in the match, connected or not. |
| `connected` | all | Humans whose connection is open. In a match, a player on the binary client can resume their seat within 30 seconds of disconnecting. |
| `bots` | all | Bot seats. 0 in the lobby, because bots fill the seats when the match starts. |
| `alive` | all | Players with at least one heart. 0 in the lobby. |
| `ghosts` | all | Players in ghost mode, including disconnected players whose seats can still be resumed. |
| `ready` | lobby | People who pressed ready. |
| `countdownMs` | lobby | Time left on the countdown, `0` when the host started the match, `null` when no countdown is running. Always `null` in the playtest lobby. |
| `matchId` | match | The match ID from `match_start`. |
| `elapsedMs`, `remainingMs` | match | Match time so far and time left, counted in ticks like `elapsedMs` in snapshots. They stop when the match finishes. |
| `result` | match | `null` while playing, then `{ "winnerSquadId", "reason" }` as in the snapshot's `result`. |
| `settings` | match | The settings this match started with, with the same fields as `nextMatchSettings`. |

## `POST /admin/api/config`

```sh
curl -fsS -H "Authorization: Bearer $ADMIN_TOKEN" \
  -H 'Content-Type: application/json' \
  --data '{"ghostsEnabled":true,"ghostBombCooldownMs":5000,"botFillEnabled":true,"maxBots":20,"collapseStartMs":45000,"collapseIntervalMs":12000,"botMix":{"beginner":50,"regular":40,"advanced":10},"enabledPowerUps":{"remote":false,"pierce":false}}' \
  http://127.0.0.1:3000/admin/api/config
```

Send one or more of the ten fields. `ghostsEnabled` is a boolean, `ghostBombCooldownMs` is an integer of at least `5000`, `botFillEnabled` is a boolean, `maxBots` is an integer from `0` to `98`, `collapseStartMs` and `collapseIntervalMs` are integers of at least `5000` whose final collapse wave (`collapseStartMs + 8 * collapseIntervalMs`) is at most `matchDurationMs`, `botMix` is `null` or an object with exactly `beginner`, `regular` and `advanced`, each a whole number from 0, adding up to 100, and `enabledPowerUps` is a non-empty object mapping one or more power-up kinds (`bomb`, `range`, `speed`, `kick`, `shield`, `heal`, `remote`, `pierce`, `throwGlove`, `bombPass`, `fastFuse`, `skull`) to booleans (partial updates merge into the current toggles), and `skills` is an object with one or more class skill values (partial updates merge into the current values): each number a whole number from its `min` to its `max` in `skillLimits` from `GET /admin/api/state`, and `selfDestructShape` one of `diamond`, `square` and `spread`. For example `{"skills":{"selfDestructHearts":1,"catchCooldownMs":4000}}`. When `botFillEnabled` is `true`, each match adds up to `min(maxBots, 99 - humans)` bots, completing human squads first and then adding bot squads of three; when `false`, no bots are added. Updating either collapse field recalculates `finalStageAtMs` automatically (five seconds before the last wave). A match splits its bots by `botMix`; leftover bots from rounding go to the tiers with the largest remainders, so 98 bots at 50/40/10 become 49/39/10. Breakable walls keep the overall `POWER_UP_SHARE` drop chance and draw only from enabled power-ups using their relative weights; when every power-up is disabled, no power-ups hide in breakable walls. The server rejects unknown top-level fields and an empty request object.

Send `{"movement":{"mode":"free"}}` for free movement with the defaults. Each free movement object replaces the previous one. Omitted fields take their defaults and unknown fields inside `movement` are rejected. If supplied, `unitsPerTile` must be `240`, `maxUnitsPerTick` an integer from `1` to `239` (default `144`), `colliderRadius` an integer from `1` to `120` (default `90`), `nudgeReach` an integer from `0` to `120` (default `90`), `move2Fallback` a boolean (default `true`) and `hurtRadius` an integer from `0` to `120` (default `12`).

Send `{"movement":null}` or `{"movement":{"mode":"grid"}}` to return to grid movement (no extra fields are allowed with `mode: "grid"`). The server rejects missing or unknown modes. Leave out `movement` to keep the current setting. A restart restores the [startup movement settings](README.md#free-movement-361).

The response contains the updated `nextMatchSettings`. Settings take effect when a room starts a match, including rooms already in the lobby. A running match keeps its original settings, collapse schedule and enabled power-ups, including on reconnect.

For the live server, use `https://cs778.gaoharry.com/admin/api/config` in the same command.

The server saves both ghost settings before returning success and reloads them on restart. The runtime file is `server/data/ghost-config.json` locally and `/app/data/ghost-config.json` in Docker. Docker keeps it in the same named volume as the event log, including when a deploy replaces the container. `GHOST_CONFIG_PATH` overrides the runtime file path.

If the file is missing, the server uses the defaults in [ghost-config.json](src/ghost-config.json). If the runtime file is unreadable or invalid, the server logs the error, leaves the file in place, and starts with those defaults. The next successful admin update replaces the file. If a save fails, the API returns `500` and keeps the previous settings.

`botFillEnabled`, `maxBots`, `collapseStartMs`, `collapseIntervalMs`, `botMix`, `enabledPowerUps` and `skills` are kept in memory and return to their startup defaults (`true`, `98`, the server's collapse defaults, `null`, all power-ups except Throw Glove enabled and the [default skill values](../shared/skill-rules.md#the-skills)) after a restart.

## Bot controls (#285)

For playtests and debugging bot behaviour. `POST /admin/api/config` with `botMix` sets the share of each tier in the next match, as above. While a match runs, the bots can be listed and changed:

```sh
curl -fsS -H "Authorization: Bearer $ADMIN_TOKEN" "$ADMIN_API/bots?roomId=$ROOM_ID"
curl -fsS -H "Authorization: Bearer $ADMIN_TOKEN" -H 'Content-Type: application/json' \
  -d "{\"roomId\":\"$ROOM_ID\",\"matchId\":\"$MATCH_ID\",\"difficulty\":\"advanced\"}" "$ADMIN_API/bots/difficulty"
```

`GET /bots` answers `{ "roomId", "matchId", "phase", "bots": [...] }` for a playing or finished match, and `409` for a lobby, which has no bots yet. Each bot has `playerId`, `displayName`, `squadId`, `difficulty`, `hp`, `alive`, `ghost` (true only while playing as a ghost), its tile `x` and `y`, and its power-up levels `maxBombs`, `blastRange` and `speed`.

`POST /bots/difficulty` takes `roomId`, `matchId`, `difficulty` (`beginner`, `regular` or `advanced`) and, to change one bot only, its numeric `playerId`. It works only while the match is playing (`409` otherwise) and answers `{ "changed", "bots" }`. Bots read their difficulty on every decision, so the change applies from the next tick. The event log records each change as `bot_difficulty`.

The same player ID and tier carry over from living bot to ghost. Individual edits take effect on the next decision without resetting movement or bomb timers. Filters only change the displayed rows.

`POST /bots/mix` takes `roomId`, `matchId` and whole counts `beginner`, `regular` and `advanced` that add up to the match's bots, dead ones included (`400` otherwise). The server hands the tiers out to the bots in a random order and answers `{ "bots" }`. It works only while the match is playing, and the event log records it as `bot_mix` with the three counts.

Both writes require the `matchId` returned with the displayed bot list. If the room now holds another match, they return `409` with the current `phase` and `matchId` before changing any bot. Set `MATCH_ID` from `GET /bots` for the example above.

A reset or a new match assigns difficulties from `botMix` again.

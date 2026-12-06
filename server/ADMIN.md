# Admin API

The admin API lets the team check and control the server during playtests and load tests. It lives under `/admin/api/` on the game server. The admin page at `/admin` (#75) and the admin commands (#116) build on it.

| Endpoint | Issue | What it does |
|---|---|---|
| `GET /admin/api/state` | #74 | Rooms, matches, player counts, timers, match settings and server metrics |
| `POST /admin/api/config` | #111 | Update ghost settings for matches that start after the request |

## The admin token

Every request needs the admin token in the `Authorization` header:

```
Authorization: Bearer $ADMIN_TOKEN
```

- The server reads the token from the `ADMIN_TOKEN` environment variable. Without it, every `/admin/api/` request gets `503`, so a server started without a token never opens the API.
- Send the token only in the header. The server ignores a token in the URL.
- Never commit the token. This guide and scripts write it as `$ADMIN_TOKEN`.

### On your machine

Pick any value and start the server with it:

```sh
export ADMIN_TOKEN=local-admin
ADMIN_TOKEN=$ADMIN_TOKEN npm start --prefix server
```

### On the live server

The token is in `/srv/keystone.env` on the VPS, as one line `ADMIN_TOKEN=...`. The file is outside `/srv/keystone`, so deploys and rollbacks never touch it, and `compose.yaml` loads it into the container. If the file is missing, the server still starts and `/admin/api/` answers `503`.

To use the token from your own machine, log in to the VPS ([DEPLOYMENT.md](../DEPLOYMENT.md#the-vps)) and copy the value:

```sh
cat /srv/keystone.env
```

To set a new token, write a long random one to the file and recreate the container. This restarts the server, which ends any match in progress.

```sh
sudo touch /srv/keystone.env
sudo chown deploy:keystone /srv/keystone.env
sudo chmod 640 /srv/keystone.env
printf 'ADMIN_TOKEN=%s\n' "$(openssl rand -hex 32)" | sudo tee /srv/keystone.env > /dev/null
cd /srv/keystone && docker compose up -d
```

The file belongs to the `deploy` user and the `keystone` group with mode `640`, so the deploy workflow and the team's accounts can read it and nobody else can. The first three lines set this before the token is written. `docker compose restart` does not pick up a new token: use `up -d`. Caddy sends every path except `/dev/` and `/play/` to the game server, so `/admin` and `/admin/api/` need no Caddy change.

## Responses

Every response is JSON with `Cache-Control: no-store`, errors included.

| Status | When |
|---|---|
| `200` | The request worked. |
| `400` | The JSON body or configuration values are invalid. |
| `401` | The `Authorization` header is missing, is not `Bearer <token>`, or has the wrong token. |
| `404` | The token is right, but there is no such endpoint. |
| `405` | The endpoint exists but takes another method. The `Allow` header lists it. |
| `413` | The configuration request body exceeds 1 KiB. |
| `503` | The server has no `ADMIN_TOKEN`. |

## `GET /admin/api/state`

```sh
curl -fsS -H "Authorization: Bearer $ADMIN_TOKEN" https://cs778.gaoharry.com/admin/api/state
```

For a local server, use `http://127.0.0.1:3000/admin/api/state`.

The server runs many rooms at once: each invite link has its own room of up to 27 people in nine squads, which becomes its own 99-player match. `rooms` lists all of them. A room is listed from `create_room` until its last player leaves, so finished matches stay listed while someone is still on the results screen. A player on the binary client who disconnects from a match keeps their seat for 30 seconds in case they reconnect, so a match can stay listed with `connected: 0` for up to 30 seconds after the last player leaves.

```json
{
  "uptimeSeconds": 3605,
  "metrics": { "tickDurationMs": 0.36, "cpuPercent": 5.1, "outgoingBytesPerSecond": 204837, "connections": 2 },
  "nextMatchSettings": {
    "map": { "name": "island", "width": 100, "height": 100 },
    "movementSpeed": 5, "countdownMs": 10000, "matchDurationMs": 210000,
    "collapseStartMs": 60000, "collapseIntervalMs": 15000, "finalStageAtMs": 175000,
    "ghostsEnabled": false, "ghostBombCooldownMs": 10000
  },
  "totals": { "rooms": 2, "lobby": 1, "playing": 1, "finished": 0, "humans": 2, "bots": 98, "alive": 99, "ghosts": 0 },
  "rooms": [
    { "roomId": "01f1…", "inviteCode": "Y5FOMK", "phase": "lobby",
      "humans": 1, "connected": 1, "ready": 0, "bots": 0, "alive": 0, "ghosts": 0, "countdownMs": null },
    { "roomId": "2697…", "inviteCode": "KLQY01", "phase": "playing", "matchId": "c737…",
      "humans": 1, "connected": 1, "bots": 98, "alive": 99, "ghosts": 0,
      "elapsedMs": 1600, "remainingMs": 208400, "result": null, "settings": { "…": "same fields as nextMatchSettings" } }
  ]
}
```

| Field | Meaning |
|---|---|
| `uptimeSeconds` | Seconds since the server process started. It drops to 0 after a deploy or restart. |
| `metrics` | The server metrics from #115. The [server README](README.md#server-metrics-115) explains each field. |
| `nextMatchSettings` | The settings the next match starts with. `POST /admin/api/config` updates the ghost settings. |
| `totals` | `rooms` and the number of rooms in each phase, then `humans`, `bots`, `alive` and `ghosts` added up over all rooms. |
| `rooms` | One entry per room, oldest first. |

Match settings:

| Field | Meaning |
|---|---|
| `map` | The map's `name`, `width` and `height` in tiles. `name` is `null` for the built-in `arena` map. |
| `movementSpeed` | Tiles per second. |
| `countdownMs` | Lobby countdown: the host started the match, or the room is full and everyone is ready. |
| `matchDurationMs` | Time limit of a match. |
| `collapseStartMs`, `collapseIntervalMs` | When the first collapse wave hits, and the time between waves. |
| `finalStageAtMs` | When the final stage starts, as in `match_start`. |
| `ghostsEnabled`, `ghostBombCooldownMs` | Ghost toggle and minimum time between ghost bombs, in milliseconds. |

Each room:

| Field | Phase | Meaning |
|---|---|---|
| `roomId`, `inviteCode` | all | The room's ID and its six-character invite code. |
| `phase` | all | `lobby`, `playing` or `finished`. |
| `humans` | all | People in the lobby, or human seats in the match, connected or not. |
| `connected` | all | Humans whose connection is open. In a match, a player on the binary client can resume their seat within 30 seconds of disconnecting. |
| `bots` | all | Bot seats. 0 in the lobby, because bots fill the seats when the match starts. |
| `alive` | all | Players with at least one heart. 0 in the lobby. |
| `ghosts` | all | Players in ghost mode, including disconnected players whose seats can still be resumed. |
| `ready` | lobby | People who pressed ready. |
| `countdownMs` | lobby | Time left on the countdown, `0` when the host started the match, `null` when no countdown is running. |
| `matchId` | match | The match ID from `match_start`. |
| `elapsedMs`, `remainingMs` | match | Match time so far and time left, counted in ticks like `elapsedMs` in snapshots. They stop when the match finishes. |
| `result` | match | `null` while playing, then `{ "winnerSquadId", "reason" }` as in the snapshot's `result`. |
| `settings` | match | The settings this match started with, with the same fields as `nextMatchSettings`. |

## `POST /admin/api/config`

```sh
curl -fsS -H "Authorization: Bearer $ADMIN_TOKEN" \
  -H 'Content-Type: application/json' \
  --data '{"ghostsEnabled":true,"ghostBombCooldownMs":10000}' \
  http://127.0.0.1:3000/admin/api/config
```

Send either field or both. `ghostsEnabled` is a boolean and `ghostBombCooldownMs` is an integer of at least `10000`. Unknown fields and empty objects are rejected. The response contains the updated `nextMatchSettings`. Settings take effect when a room starts a match, including rooms already in the lobby. A running match keeps its original settings, including on reconnect.

For the live server, use `https://cs778.gaoharry.com/admin/api/config` in the same command. Collapse timing uses separate settings for the first wave and time between waves, so this endpoint accepts only the two ghost fields.

Updates last until the process restarts. The startup defaults are in [ghost-config.json](src/ghost-config.json).

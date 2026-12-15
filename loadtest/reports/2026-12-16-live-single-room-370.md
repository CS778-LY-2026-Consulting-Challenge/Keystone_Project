# Live server 99-player single-room verification (#370)

On 16 December 2026 (10:25–10:37 NZDT / 15 December 2026 21:25–21:37 UTC), scripted WebSocket clients ran against the live server (`wss://cs778.gaoharry.com/ws`, commit `9209dc0`, post-PR #422) to verify whether production can sustain 99 concurrent players in a single room (33 squads, zero bots) over the public network.

## Verdict

**Yes — the current live VPS (`uoa-01`, 1 vCPU / 955 MiB RAM) can sustain one 99-player room over the public network**, but with tight single-core CPU headroom during arena collapse waves and no safe margin for a second simultaneous 99-player match.

- **99-player room verified:** All **99/99** scripted clients joined one room, formed **33 squads** (`humans: 99`, `bots: 0`, confirmed in server `match_start` logs), and completed both a **60 s** run (1:1 with PR #422) and a **120 s** sustained run (crossing four arena collapse waves) with **zero disconnects, zero errors and zero reconnects**.
- **Bandwidth is not the bottleneck for one room:** Gameplay outbound traffic averaged **36.87 Mbps** (peak **48.56 Mbps**, NIC TX mean **38.17 Mbps** / overall peak **52.26 Mbps**) in the 60 s run, and **40.45 Mbps** (peak **55.43 Mbps**, NIC TX mean **41.88 Mbps** / peak **54.45 Mbps**) across 120 s including collapse waves. This is **19–28%** of the VPS's measured **~196.4 Mbps** sustained upload capacity to Cloudflare (**377–461 Mbps** on 25 MB bursts).
- **Single-core CPU (Node + Caddy) and collapse-wave tick spikes are the primary bottlenecks:** Node.js averaged **24.4–25.8% CPU** and Caddy TLS proxying added **18.2–18.5% CPU**, bringing total 1-vCPU host utilization to **45.5–47.3% mean** and **79.2% peak**. While normal 60 s gameplay stayed inside the 50 ms tick budget (`tickP95` highest **35.35 ms**, `tickMax` **36.68 ms**), every arena collapse wave (at 60 s, 75 s, 90 s and 105 s) produced single-tick spikes of **77.2–89.2 ms** (`tickP95` peaked at **73.37 ms** on Wave 3), and `match_start` took **151–162 ms** during the 4 s start countdown. Despite these transient overruns, the drift-compensated scheduler kept **20 ticks/s** (`snapshots/s` avg **20.0**, min **19.8–20.0**).
- **Memory is well within container limits:** Node RSS peaked at **60.5 MiB** (60 s) and **81.9 MiB** (120 s, during transient Wave 1 socket buffering with flat ~18–21 MiB JS heap), and the `keystone-server` container cgroup peaked at **89.9–112.7 MiB** against its **256 MiB** hard memory limit.

---

## Live Environment & Baseline

| Component | Observed Value |
|---|---|
| **Endpoint** | `wss://cs778.gaoharry.com/ws` (Cloudflare → `caddy:2-alpine` TLS proxy → `keystone-server`) |
| **Deployed Server Build** | Commit `9209dc07e5dd598d80fbb6465b23ff2abec5f479` (PR #427, includes PR #422), Node.js `v26.13.1` |
| **VPS Host (`uoa-01`)** | Ubuntu 24.04.4 LTS, **1 vCPU** (Intel Core Haswell, no TSX, IBRS), **955 MiB RAM** + 2.0 GiB swap |
| **Container Limits** | `keystone-server`: `Memory = 256 MiB`, `MemorySwap = 512 MiB`, `NanoCpus = 0` (shares 1 vCPU with `caddy`) |
| **Pre-test Live State** | Idle (`rooms: 0`, `connections: 0`, CPU `0.3%`, RSS `50.5 MiB`); returned cleanly to idle after all runs |
| **Effective Match Settings** | Map `island` (`100×100`), `collapseStartMs: 60000`, `collapseIntervalMs: 15000`, `ghostsEnabled: true`, `botFillEnabled: true`, `maxBots: 98` |
| **Measured VPS Upload Capacity** | Idle upload to `https://speed.cloudflare.com/__up`: **196.4 Mbps** sustained (100 MB in 4.27 s); **376.9 / 461.3 / 138.8 Mbps** across three 25 MB runs (download **1,305.8 Mbps**) |
| **Test Client Host** | Windows 11 (`win32` x64), Node.js `v24.14.1`, `loadtest/fake-players.js --single-room --ramp-ms 30`; measured client aggregate downlink **60.2 Mbps** (4×25 MB parallel from Cloudflare) |

---

## Live Single-Room Results (`10 → 27 → 50 → 75 → 99`)

All six runs used a fresh single room (`--single-room --ramp-ms 30`), verified `rooms: 1` and `33` squads in `match_start` logs, and completed with **0 disconnects, 0 errors, and 0 reconnects**.

### Gameplay & Server Metrics

| Clients | Bots | Duration | Snapshots/s (min / avg) | Ack p50 / p95 / p99 / max (ms) | Server Upload mean / peak (Mbps) | Host NIC TX mean / peak (Mbps) | Node / Caddy / Host CPU mean (%) | Host CPU max (%) | Node RSS / Cgroup max (MiB) | Highest `tickP95` / `tickMax` (ms) |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| 10 | 89 | 20 s | 20.0 / 20.0 | 57.1 / 85.7 / 101.9 / 103.8 | 5.55 / 6.21 | 5.66 / 6.60 | 6.3 / 3.1 / 10.4 | 21.0 | 55.3 / 83.1 | 5.97 / 6.75 |
| 27 | 72 | 20 s | 19.9 / 20.0 | 67.1 / 101.7 / 112.4 / 225.5 | 13.49 / 15.45 | 14.25 / 16.21 | 10.7 / 6.9 / 19.4 | 26.5 | 53.1 / 81.3 | 11.39 / 15.21 |
| 50 | 49 | 20 s | 19.9 / 20.0 | 53.7 / 86.0 / 96.7 / 140.3 | 20.90 / 25.09 | 22.05 / 26.39 | 14.2 / 10.1 / 26.3 | 35.0 | 55.4 / 84.3 | 13.30 / 18.90 |
| 75 | 24 | 20 s | 20.0 / 20.0 | 60.3 / 100.8 / 115.5 / 150.6 | 27.56 / 31.73 | 28.38 / 32.90 | 19.8 / 14.7 / 36.7 | 46.9 | 55.4 / 84.3 | 21.69 / 27.97 |
| **99** | **0** | **60 s** | **20.0 / 20.0** | **60.8 / 102.1 / 114.8 / 170.2** | **36.87 / 48.56** | **38.17 / 49.21** | **24.4 / 18.2 / 45.5** | **53.1** | **60.5 / 87.7** | **35.35 / 36.68** |
| **99** | **0** | **120 s** | **19.8 / 20.0** | **67.5 / 217.7 / 2059.5 / 5103.3**\* | **40.45 / 55.43** | **41.88 / 54.45** | **25.8 / 18.5 / 47.3** | **79.2** | **81.9 / 112.7** | **73.37 / 89.15** |

\* In the live 120 s run, ack latency remained `p50 = 64.9 ms / p95 = 104.2 ms / max = 302.7 ms` through `t = 65 s`. The `5,103.3 ms` spike occurred once during Collapse Wave 1 (`t = 68–75 s`) when host NIC TX reached `53.41 Mbps` against this single test machine's **60.2 Mbps** downlink ceiling, causing ~4 s of TCP backpressure (`+25.8 MiB` native Node RSS buffer growth while JS heap stayed flat at `17.5 MiB`) before draining cleanly. Subsequent collapse waves (including Wave 3 at `55.43 Mbps`) did not trigger multi-second stalls, and the matching local loopback 120 s run below saw **no stall at all** (`max = 85.3 ms` across 18,852 acks despite the same `53.38 Mbps` Wave 1 burst).

### Lobby, Transition, and Collapse Wave Peaks

| Run | Setup Time (s) | Client Lobby Roster Peak (rolling 1 s) | Server Lobby + `match_start` Peak | Host NIC Overall Peak | `match_start` `tickMax` | Notes |
|---|---:|---:|---:|---:|---:|---|
| 10 clients | 5.0 | 0.44 Mbps | 3.08 Mbps | 6.60 Mbps | 26.23 ms | Clean start |
| 27 clients | 5.8 | 3.01 Mbps | 9.23 Mbps | 16.40 Mbps | 55.41 ms | Exceeds 50 ms on start tick only |
| 50 clients | 6.5 | 8.35 Mbps | 14.72 Mbps | 26.39 Mbps | 74.72 ms | Exceeds 50 ms on start tick only |
| 75 clients | 7.5 | 16.69 Mbps | 30.73 Mbps | 35.30 Mbps | 123.37 ms | Exceeds 50 ms on start tick only |
| 99 clients (60 s) | 8.1 | 30.07 Mbps | 44.88 Mbps | 52.26 Mbps | 161.54 ms | Teardown + Wave 1 boundary hit `tickP95 = 52.30 ms` |
| 99 clients (120 s) | 8.6 | 28.68 Mbps | 38.34 Mbps | 54.45 Mbps | 151.39 ms | 4 collapse waves measured (see below) |

**Collapse-wave breakdown in the 99-player 120 s run (`server_sample` + VPS host telemetry):**

| Event | Match Time | Alive Change | `tickP95` (ms) | `tickMax` (ms) | Server Upload (Mbps) | Host NIC TX (Mbps) | Host CPU (Node / Caddy) |
|---|---:|---:|---:|---:|---:|---:|---:|
| `match_start` | 0.0 s | 99 | 23.28 | **151.39** | 38.34 | 51.51 | 29.9% (16.4 / 11.3%) |
| Wave 1 (`collapseStartMs`) | 60–61 s | 69 → 56 | 42.59 | **88.32** | 52.28 | 53.41 | 53.5–79.2% (31.7–53.4 / 19.4–23.4%) |
| Wave 2 | 75 s | 46 → 35 | 37.22 | **89.15** | 52.56 | 54.29 | 60.2% (35.7 / 21.7%) |
| Wave 3 | 90 s | 32 → 25 | **73.37** | **81.85** | **55.43** | **54.45** | 65.3% (40.1 / 22.9%) |
| Wave 4 | 105 s | 24 → 17 | 40.86 | **77.23** | 49.31 | 51.52 | 52.0% (30.2 / 19.6%) |
| Simultaneous 99-client close (`4001`) | 120 s | 16 → 0 | 42.27 | — | 36.46 | 48.81 | 51.0% (29.4 / 19.3%) |

Out of 134 one-second intervals in the 120 s run, **33 intervals** exceeded `25 ms` `tickP95` (the admin dashboard red threshold), and **1 gameplay interval** (Wave 3) exceeded the **50 ms** tick budget at P95 (`73.37 ms`), while single-tick `tickMax` exceeded 50 ms on every collapse wave (`77–89 ms`) and at `match_start` (`151–162 ms`).

---

## Local Reference Run on the Same Test Machine (`ws://127.0.0.1:3099/ws`)

To provide a direct apples-to-apples baseline (including the 120 s collapse-wave window and identical `ghostsEnabled: true` / `botMix` settings), the exact same six single-room runs were repeated locally against `ws://127.0.0.1:3099/ws` on the test host (Windows 11 `win32` x64, Intel Core Ultra 9 285H 16 cores, 32 GB RAM, Node.js `v24.14.1`, commit `9107990`). All six runs verified `33` squads and completed with **0 disconnects and 0 errors**.

| Clients | Bots | Duration | Snapshots/s (min / avg) | Ack p50 / p95 / p99 / max (ms) | Server Upload mean / peak (Mbps) | Lobby / Transition Peak (Mbps) | Node CPU mean / max (%) | Node RSS max (MiB) | Highest `tickP95` / `tickMax` (ms) | `match_start` `tickMax` (ms) |
|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|---:|
| 10 | 89 | 20 s | 20.0 / 20.0 | 46.2 / 62.8 / 65.2 / 66.5 | 5.30 / 6.30 | 0.59 / 4.89 | 6.8 / 20.1 | 86.0 | 5.00 / 7.19 | 25.03 |
| 27 | 72 | 20 s | 20.0 / 20.0 | 46.2 / 63.1 / 65.1 / 66.1 | 12.79 / 16.59 | 2.29 / 9.83 | 9.7 / 23.2 | 83.9 | 9.02 / 14.91 | 25.66 |
| 50 | 49 | 20 s | 20.0 / 20.0 | 46.6 / 63.3 / 65.6 / 67.7 | 21.59 / 24.88 | 7.33 / 20.12 | 10.0 / 29.6 | 83.7 | 13.18 / 25.36 | 21.48 |
| 75 | 24 | 20 s | 20.0 / 20.0 | 46.5 / 63.0 / 66.1 / 78.6 | 27.37 / 31.34 | 16.99 / 35.85 | 12.6 / 29.5 | 85.1 | 16.37 / 16.59 | 34.79 |
| **99** | **0** | **60 s** | **20.0 / 20.0** | **46.6 / 64.2 / 68.4 / 102.3** | **37.15 / 47.73** | **29.05 / 51.87** | **14.5 / 25.0** | **92.5** | **17.66 / 30.75** | **51.99** |
| **99** | **0** | **120 s** | **20.0 / 20.0** | **46.5 / 63.8 / 68.8 / 85.3** | **41.10 / 53.38** | **28.76 / 53.47** | **13.4 / 39.0** | **109.6** | **23.59 / 31.94** | **31.18** |

**What the same-machine local run confirms:**
- **Outbound bandwidth is environment-independent:** 99-player gameplay bandwidth matched within ~1–2% across all three environments — **37.70 Mbps** (PR #422 Apple M5) vs **37.15 Mbps** (local Ultra 9) vs **36.87 Mbps** (live VPS) at 60 s, and **41.10 Mbps** (local) vs **40.45 Mbps** (live VPS) at 120 s (peak **53.38** vs **55.43 Mbps** on collapse waves).
- **Collapse-wave >50 ms tick overruns are specific to the 1-vCPU Haswell VPS:** Locally, all four collapse waves in the 120 s run stayed safely under the 50 ms budget (`tickP95` max **23.59 ms**, `tickMax` **31.94 ms** at Wave 1 vs **73.37 ms / 89.15 ms** on the live VPS — **2.8–3.1×** slower on the VPS).
- **Wave 1's 5.1 s ack spike was a single-client-downlink artifact:** Locally, the same `53.38 Mbps` Wave 1 burst produced **`max = 85.3 ms`** ack latency across 18,852 acks (zero queueing delay), proving the live 120 s Wave 1 tail came from funneling 99 live sockets through one 60.2 Mbps client downlink rather than a server simulation stall.

---

## Comparison with Local Results in PR #422

Comparing the live 60 s / 20 s runs (`9209dc0`, 1-vCPU Haswell VPS + Cloudflare + Caddy TLS) against both the local Apple M5 loopback runs in [2026-12-14-single-room-416.md](2026-12-14-single-room-416.md) and the same-machine local Windows runs above:

| Clients (Duration) | Metric | PR #422 Local (Apple M5) | Same-Machine Local (Ultra 9) | Live VPS (`9209dc0`) | Difference / Takeaway |
|---|---|---:|---:|---:|---|
| **10** (20 s) | Upload mean / peak (Mbps) | 4.87 / 6.14 | 5.30 / 6.30 | 5.55 / 6.21 | Consistent across all 3 hosts |
| | Highest `tickP95` (ms) | 3.23 | 5.00 | 5.97 | 1.2–1.8× higher on Haswell 1 vCPU |
| | Ack p50 / p95 (ms) | 36.6 / 51.2 | 46.2 / 62.8 | 57.1 / 85.7 | +11–21 ms median / +23–35 ms p95 (public RTT + TLS) |
| **50** (20 s) | Upload mean / peak (Mbps) | 21.48 / 26.46 | 21.59 / 24.88 | 20.90 / 25.09 | Matches local closely |
| | Highest `tickP95` (ms) | 5.00 | 13.18 | 13.30 | 2.7× higher than M5 |
| | Node CPU mean (Host CPU) | 11.6% | 10.0% | 14.2% (26.3% host) | Caddy adds +10.1% on same core |
| **75** (20 s) | Upload mean / peak (Mbps) | 27.22 / 32.03 | 27.37 / 31.34 | 27.56 / 31.73 | Matches local closely |
| | Highest `tickP95` (ms) | 6.30 | 16.37 | 21.69 | 1.3–3.4× higher |
| | Node CPU mean (Host CPU) | 13.4% | 12.6% | 19.8% (36.7% host) | Caddy adds +14.7% on same core |
| **99** (60 s) | **Upload mean / peak (Mbps)** | **37.70 / 49.55** | **37.15 / 47.73** | **36.87 / 48.56** (NIC 38.17 / 49.21) | **Matches local (~46.5 KiB/s/client)** |
| | **Lobby rolling / transition peak** | **27.22 / 38.14 Mbps** | **29.05 / 51.87 Mbps** | **30.07 / 44.88 Mbps** | 250 ms roster batching held up over TLS |
| | **Highest `tickP95` (ms)** | **8.92** | **17.66** | **35.35** | **2.0× Ultra 9 / 4.0× M5** |
| | **Node CPU mean (Host CPU)** | **14.7%** | **14.5%** | **24.4%** (**45.5% host**) | **Caddy TLS consumes ~40% of total CPU** on 1 vCPU |
| | **Peak Node RSS (MiB)** | **128.1** | **92.5** | **60.5** (cgroup **87.7**) | Lower than local; well inside 256 MiB limit |
| | **Ack p50 / p95 / p99 (ms)** | **47.7 / 53.1 / 56.6** | **46.6 / 64.2 / 68.4** | **60.8 / 102.1 / 114.8** | +13–14 ms median / +38–49 ms p95 |
| **99** (120 s) | **Upload mean / peak (Mbps)** | — | **41.10 / 53.38** | **40.45 / 55.43** (NIC 41.88 / 54.45) | **~50.9 KiB/s/client** including 4 collapse waves |
| | **Highest `tickP95` / `tickMax` (ms)** | — | **23.59 / 31.94** | **73.37 / 89.15** | Local stays <50 ms; live breaches 50 ms on collapse waves |
| | **Ack p50 / p95 / max (ms)** | — | **46.5 / 63.8 / 85.3** | **67.5 / 217.7 / 5103.3**\* | Local confirms Wave 1 5.1 s tail was client-link backpressure |

---

## Bottlenecks Identified

1. **Single-core (1 vCPU) CPU contention between `keystone-server` and `caddy` (Primary Bottleneck).**
   - On loopback, only Node.js CPU (`14.7%`) was visible. In production, TLS termination and WebSocket proxying in `caddy:2-alpine` consumes **18.2–25.7% CPU** on the exact same vCPU, pushing total host CPU to **45.5–47.3% mean** and **79.2% peak** for a single 99-player room.
   - As a result, the current 1-vCPU VPS can sustain **one** 99-player room, but running a second concurrent full room (or heavy multi-room bot matches alongside a 99-player playtest) would saturate the vCPU and degrade snapshot rate below 20 Hz.
2. **Collapse-wave and `match_start` tick spikes exceeding the 50 ms budget (Secondary Bottleneck).**
   - Every arena collapse wave (`60 s`, `75 s`, `90 s`, `105 s`) creates a large map tile-change diff broadcast to all 99 connections, spiking single-tick duration to **77–89 ms** (and `tickP95` up to **73.37 ms** on Wave 3) and outbound traffic to **52–55 Mbps**.
   - `match_start` serialization for 99 clients takes **151–162 ms** in a single tick (masked by the 4 s `startCountdown`, though it would momentarily stall any *other* active match on the same server).
3. **Slow-client / single-downlink backpressure during peak bursts.**
   - When egress bursts hit ~53 Mbps into a constrained receiver, Node's native WebSocket send buffers grow (~`+25.8 MiB` RSS across 99 sockets in Wave 1), triggering `snapshot_sync` retries and amplifying CPU to `53%` Node / `79%` host for several seconds. With 99 independent real players (~0.4–0.56 Mbps each), individual slow clients will only affect their own socket, not all 99 simultaneously.

---

## Method & Limits

- **Commands run:**
  - `node loadtest/fake-players.js --url wss://cs778.gaoharry.com/ws --single-room --players N --ramp-ms 30 --duration D --report-every 5` for `N = 10, 27, 50, 75` (`D = 20 s`) and `N = 99` (`D = 60 s` and `D = 120 s`).
  - Collected 1 Hz `GET /admin/api/state` snapshots, full `metricHistory`, `/app/data/playtest.jsonl` (`match_start` participant/squad verification and `server_sample` `tickMaxMs`/`tickP95Ms`), and read-only VPS host telemetry (`/proc/stat`, `/proc/meminfo`, `enp1s0` TX/RX bytes, container cgroup v2 `cpu.stat` and `memory.current`).
- **Limits of what this test established:**
  1. **Scripted clients on one machine:** All 99 sockets shared one Windows host behind a **60.2 Mbps** downlink, which amplified Wave 1 tail latency (`5.1 s` max ack) and did not exercise browser WebGL/WASM rendering, Godot frame pacing, or background-tab socket deferral.
  2. **No active ghost play:** Although live `ghostsEnabled` was `true`, `fake-players.js` does not submit `ghost_choice` after knockout, so `ghosts` stayed `0` throughout. Active ghost bombing in late game could slightly increase snapshot size and CPU during collapse waves.
  3. **No concurrent second room:** Only one 99-player room was tested at a time.
  4. **VPS upload capacity measurement:** Measured via idle HTTP uploads to Cloudflare (`speed.cloudflare.com/__up`) from the VPS; actual VPS provider monthly transfer quotas or sustained multi-minute rate shaping were not tested.
  5. **Coordination note:** Live server was verified idle (`0` rooms, `0` connections) before starting and left idle after finishing; a real-player browser playtest is still recommended before a public 99-player event.

## Recommended Follow-Up Work

1. **Reduce collapse-wave and `match_start` single-tick cost** (e.g., pre-encode shared binary snapshot/map-diff payloads once per tick instead of per-client where identical, or spread/stream `match_start` writes) to keep `tickMax` and `tickP95` under 50 ms on 1 vCPU.
2. **Verify with a human/browser playtest (or distributed multi-machine load test)** with active ghost play enabled to confirm browser WebGL performance, background-tab behavior, and clean Wave 1 ack latency without the 60 Mbps single-client downlink cap.
3. **Provision 2 vCPUs** if the team expects to host multiple concurrent full matches or wants headroom below 50% peak host CPU during collapse waves.

# 99-Player Lobby Cross-Device, Browser and Screen Size Verification (#371)

On 17 December 2026, the exported Godot `4.7.2.stable` Web build (`main` commit `9f3f4e4`) and Godot `4.7.2.stable` Native Desktop build were tested against a local server (`127.0.0.1:3098`) across four browser engines, desktop and mobile/tablet viewports, and narrow and wide screen sizes to verify the #416 / PR #422 99-player lobby redesign.

## Verdict

- **Desktop Web (Chrome 159, Edge 158, Firefox 162, WebKit 27.2 / Safari engine) & Godot 4.7.2 Native Desktop:** **PASS** across all four acceptance criteria (wide, ultrawide, laptop, and narrow viewports; full 99-player / 33-squad lobby, short/max-length/duplicate usernames with mouse hover tooltips, partial-lobby squad switching, and full-squad / `SQUAD_FULL` rejection).
- **Mobile & Tablet Touch (Chrome Mobile Emulation & WebKit Mobile/Tablet Emulation):** **FAIL on AC3 (touch full-name inspection)** and **Usability Warning on portrait scaling / touch-target sizes**.
  - **Failure 1 (AC3 — Touch cannot read truncated usernames in full):** Compact squad seats clip long names to `157 px` and expose the full name only via Godot's mouse-hover `tooltip_text`. Neither tapping nor long-pressing (1.5 s hold) displays a tooltip on touch devices, leaving long duplicate names indistinguishable (`WWWWWW...` vs `WWWWWW...`, `DuplicateT...` vs `DuplicateT...`).
  - **Finding 2 (Mobile Portrait Ergonomics — Heavy letterboxing & tiny touch targets):** Because `client/project.godot` stretches a fixed `1920×1080` layout with `aspect = keep`, portrait phones (`360×800`, `390×844`) lose ~74% of vertical screen height to black letterbox bars, shrinking `Join` buttons to `15.0×9.9`–`16.3×10.8 CSS px` and the scrollbar to `2.3–2.4 CSS px`.

---

## Build & Test Environment

| Item | Value |
|---|---|
| **Commit / Build** | `9f3f4e43df91780f78d92e1aa3978d2214f5c212` (`main`, includes PR #422 and #434) |
| **Client Build** | Exported Godot `4.7.2.stable` Web build (`build/web/`, release preset, `threads = false`) + Godot `4.7.2.stable` Native Desktop (GL Compatibility) |
| **Local Server** | `server/src/index.js` on `ws://127.0.0.1:3098/ws`, Node.js `v22.18.0` (no scripted traffic sent to `cs778.gaoharry.com`) |
| **Test Host** | Windows 11 (`win32` x64) |
| **Baseline Automated Checks** | `check_lobby.gd` (**166/166 pass**), `check_start.gd` (**174/174 pass**), `check_menu_style.gd` (**9/9 pass**), `npm test --workspace=server` (**465/465 pass**) |
| **Browsers Tested** | Google Chrome `159.0.8154.107` (Blink), Microsoft Edge `158.0.4370.61` (Blink), Mozilla Firefox `162.0` (Gecko), WebKit `27.2` (Safari engine), Godot `4.7.2` Native Desktop |

Mobile and tablet runs used Blink (`Chrome 159`) and `WebKit 27.2` with `hasTouch: true`, `isMobile: true`, mobile DPR (`2×`/`3×`), and touch tap, 1.5 s touch long-press, and touch-swipe drag events on Windows 11. Physical iOS and Android handsets were not tested on hardware (see [Testing Limits](#testing-limits)).

---

## Pass / Fail Summary by Device, Browser and Screen Size

Legend: **PASS** = verified clean; **FAIL** = acceptance criterion failed; **WARN** = functionally works with degraded mobile ergonomics; **—** = abbreviated run covered by primary profile on same engine.

| # | Device / Profile | Browser / Engine | Viewport (CSS px) & DPR | Rendered Canvas | Scale | AC2: Full 99-Player Pin, Scroll & Footer | AC3: Names Fit & Full Read (Mouse / Touch) | AC4: Squad Switch, `YOU`, Open Seats & Full-Squad Guard | Overall |
|---|---|---|---|---|---:|---|---|---|---|
| 1 | Desktop (Wide 16:9) | Chrome 159 | `1920×1080` @ 1× | `1920×1080` | `1.000` | **PASS** (Guest + Host) | **PASS** (Mouse hover) | **PASS** (+ `SQUAD_FULL` race) | **PASS** |
| 2 | Desktop (Ultrawide 21:9) | Chrome 159 | `2560×1080` @ 1× | `1920×1080` | `1.000` | **PASS** (Pillarboxed) | **PASS** (Mouse hover) | — *(covered in #1)* | **PASS** |
| 3 | Laptop (16:9) | Chrome 159 | `1366×768` @ 1× | `1365×768` | `0.711` | **PASS** | **PASS** (Mouse hover) | — *(covered in #1)* | **PASS** |
| 4 | Desktop (Narrow 4:3) | Chrome 159 | `1024×768` @ 1× | `1024×576` | `0.533` | **PASS** | **PASS** (Mouse hover) | — *(covered in #1)* | **PASS** |
| 5 | Desktop (Narrow Split) | Chrome 159 | `800×900` @ 1× | `800×450` | `0.417` | **PASS** (Guest + Host live resize) | **PASS** (Mouse hover) | **PASS** | **PASS** |
| 6 | Desktop (Wide 16:9) | Edge 158 | `1920×1080` @ 1× | `1920×1080` | `1.000` | **PASS** | **PASS** (Mouse hover) | **PASS** | **PASS** |
| 7 | Desktop (Narrow Split) | Edge 158 | `800×900` @ 1× | `800×450` | `0.417` | **PASS** | **PASS** (Mouse hover) | — *(covered in #6)* | **PASS** |
| 8 | Desktop (Wide 16:9) | Firefox 162 | `1920×1080` @ 1× | `1920×1080` | `1.000` | **PASS** | **PASS** (Mouse hover) | **PASS** | **PASS** |
| 9 | Desktop (Narrow Split) | Firefox 162 | `800×900` @ 1× | `800×450` | `0.417` | **PASS** | **PASS** (Mouse hover) | — *(covered in #8)* | **PASS** |
| 10 | Desktop (Wide 16:10) | WebKit 27.2 | `1440×900` @ 2× | `1440×810` | `0.750` | **PASS** | **PASS** (Mouse hover) | **PASS** | **PASS** |
| 11 | Desktop (Narrow Split) | WebKit 27.2 | `800×900` @ 2× | `800×450` | `0.417` | **PASS** | **PASS** (Mouse hover) | — *(covered in #10)* | **PASS** |
| 12 | Mobile Portrait (Android emu) | Chrome 159 (Touch) | `360×800` @ 3× | `360×203` | `0.188` | **WARN** (Touch swipe scrolls; 75% letterbox) | **FAIL** (No touch tooltip; ~4 px text) | **WARN** (Tap switches work; `Join` = `15.0×9.9 px`) | **FAIL** |
| 13 | Mobile Landscape (Android emu) | Chrome 159 (Touch) | `800×360` @ 3× | `640×360` | `0.333` | **PASS** (Touch swipe scrolls cleanly) | **FAIL** (No touch tooltip on tap / 1.5 s hold) | **PASS** (`Join` = `26.7×17.7 px`) | **FAIL** |
| 14 | Mobile Portrait (iPhone emu) | WebKit 27.2 (Touch) | `390×844` @ 3× | `390×219` | `0.203` | **WARN** (Pin & footer clear; 74% letterbox) | **FAIL** (No touch tooltip on tap / hold) | **WARN** (Tap switches work; `Join` = `16.3×10.8 px`) | **FAIL** |
| 15 | Mobile Landscape (iPhone emu) | WebKit 27.2 (Touch) | `844×390` @ 3× | `693×390` | `0.361` | **PASS** (Pin & footer clear) | **FAIL** (No touch tooltip on tap / hold) | **PASS** (`Join` = `28.9×19.1 px`) | **FAIL** |
| 16 | Tablet Portrait (iPad emu) | WebKit 27.2 (Touch) | `768×1024` @ 2× | `768×432` | `0.400` | **WARN** (58% letterbox; pin & footer clear) | **FAIL** (No touch tooltip on tap / hold) | **PASS** (`Join` = `32.0×21.2 px`) | **FAIL** |
| 17 | Native Desktop (Windows 11) | Godot 4.7.2 | `1920×1080` @ 1× | `1920×1080` | `1.000` | **PASS** (Host + Guest + `check_lobby.gd`) | **PASS** | **PASS** (`check_lobby.gd` + `SQUAD_FULL`) | **PASS** |

Zero JS/WASM `pageerror` or `console.error` events occurred in Chrome, Edge, Firefox, or Desktop WebKit during any lobby run.

---

## Acceptance Criteria Details & Evidence

### Full 99-Player / 33-Squad Lobby (AC2)

- Tested both as **Player 99 (Guest in Squad 33)** and **Player 1 (Host in Squad 1)** with 98 live peers filling all 33 squads (`99 / 99`).
- `OwnCard` stayed pinned at the top while the other 32 squads scrolled smoothly in two columns (`Squad 1–6` → `Squad 27–32` for guest; `Squad 2–7` → `Squad 28–33` for host), preserving server squad numbering.
- The footer (`99 / 99`, `Waiting` / `10 s`, status text, `Leave room`, and host `Start Match`) never overlapped or obscured squad names or controls across top/bottom scroll or live window resizing (`1920×1080` ↔ `800×900`).

![Chrome 1920x1080 full 99-player lobby scrolled to bottom](images/371/chrome-1920x1080-full99-scrolled.png)

![Host 99-player lobby with Start Match enabled and 10s countdown](images/371/host-99-countdown-enabled.png)

### Short, Maximum-Length & Duplicate Usernames (AC3)

- Tested short (`A`, `Bo`, `K`), duplicate short (`Alex`, `Alex (2)`, `Alex (3)`), maximum-length 24-character (`WWWWWWWWWWWWWWWWWWWWWWWW`, `MaximilianTheBombMaster9`, `MMMMMMMMMMMMMMMMMMMMMMMM`, `HostWithMaxLenName_24Chr`), and duplicate maximum-length names (`WWWWWWWWWWWWWWWWWWWWWWWW` → `WWWWWWWWWWWWWWWWWWWW (2)` → `WWWWWWWWWWWWWWWWWWWW (3)`).
- Every name matched its player and character and stayed within seat bounds. Pinned seats fit 24 wide `W` characters in full; compact seats clipped long names with `…`.
- **Desktop mouse hover (PASS):** Hovering over truncated compact names (~1 s) displayed the full untruncated name tooltip in Chrome (`1920×1080` and `800×900`), Edge, Firefox, and WebKit Desktop.
- **Touch (FAIL):** See Failure 1 below.

![Chrome 1920x1080 hover tooltip showing full 24-char duplicate name](images/371/chrome-1920x1080-hover-tooltip.png)

### Partially Filled Lobby Squad Switching & Full-Squad Protection (AC4)

- Switching `Squad 2 → Squad 3 (partial) → Squad 6 (empty) → Squad 2 (back)` updated the pinned squad card, squad number, player names, `YOU` marker, `Open seat` slots, and `Join` buttons cleanly in sync with the server across all tested desktop and touch browsers.
- Full squads (`Squad 1` and `Squad 4`, 3/3) hid their `Join` button and could not be joined.
- **Race-condition check (`SQUAD_FULL`):** Filling `Squad 5` to 3/3 right as the client clicked `Join` caused the server to reject with `SQUAD_FULL`, kept the player in `Squad 2`, removed `Squad 5`'s `Join` button, and showed `"That squad just filled up. Pick another one."` in the footer.

![SQUAD_FULL race condition rejection in footer](images/371/squad-full-race-error.png)

---

## Failures & Follow-Up Issues

### Failure 1 (P1 / AC3 Failure): Truncated usernames cannot be read in full on touch devices

- **Follow-up issue:** #449
- **Affected:** Chrome Mobile (`360×800`, `800×360`), WebKit Mobile (`390×844`, `844×390`), WebKit Tablet (`768×1024`).
- **Root cause:** `client/screens/lobby/seat.gd:25` (`name_label.tooltip_text = name_label.text`) and `client/screens/lobby/pinned_lobby.gd:57` (`_readiness.tooltip_text = summary`) rely solely on Godot's mouse-hover tooltip. On Godot Web builds, neither tapping nor long-pressing (1.5 s hold) activates `tooltip_text`.
- **Impact:** Duplicate long usernames whose server-added `(2)` / `(3)` suffix is clipped off in compact squad cards (`WWWWWW...`, `DuplicateT...`) cannot be read in full or distinguished on touchscreens.
- **Reproduction steps:**
  1. Open the exported Web build on a touch device (or Chrome/WebKit DevTools with touch emulation enabled).
  2. Join a lobby with long/duplicate names (e.g., `WWWWWWWWWWWWWWWWWWWWWWWW`, `WWWWWWWWWWWWWWWWWWWW (2)`, `MaximilianTheBombMaster9`).
  3. Tap or long-press (1.5 s) any truncated name in `OTHER SQUADS`.
  4. Observe that no tooltip or full-name popover appears.

![Chrome Mobile touch long-press shows no tooltip](images/371/fail-touch-chrome-no-tooltip.png)

![WebKit Mobile touch long-press shows no tooltip](images/371/fail-touch-webkit-no-tooltip.png)

### Finding 2 (P2 / Mobile Usability): Portrait mobile viewports have heavy letterboxing and tiny touch targets

- **Follow-up issue:** #450
- **Affected:** Portrait phones (`360×800`, `390×844`) and to a lesser degree landscape phones (`800×360`, `844×390`) and portrait tablets (`768×1024`).
- **Root cause:** `client/project.godot` uses a fixed `1920×1080` canvas with `window/stretch/mode = "canvas_items"` and default `aspect = "keep"`.
- **Measurements:**
  - `360×800` Android portrait: rendered area `360×203 CSS px` (**74.6% black bars**), `Join` button **`15.0×9.9 CSS px`**, scrollbar **`2.3 CSS px`**.
  - `390×844` iPhone portrait: rendered area `390×219 CSS px` (**74.0% black bars**), `Join` button **`16.3×10.8 CSS px`**, scrollbar **`2.4 CSS px`**.
  - Note: Touch-swipe vertical scrolling still worked on Chrome Mobile portrait (`360×800`) and landscape (`800×360`). Also note `client/export_presets.cfg` has `html/experimental_virtual_keyboard = false`, which can prevent touch-only mobile browsers from opening an on-screen keyboard for manual name/code entry.

![Android 360x800 portrait heavy letterboxing](images/371/mobile-android-360x800-portrait-letterbox.png)

![Android 360x800 portrait after touch-swipe scrolling to Squad 32](images/371/mobile-android-360x800-touch-scrolled.png)

---

## Testing Limits

- Mobile and tablet checks used real Blink (`Chrome 159`) and `WebKit 27.2` engines with touch/mobile emulation on Windows 11 rather than physical iOS Safari / Android Chrome handsets. Real-device spot-checking is still recommended for iOS Safari touch-drag inertia and on-screen keyboard behavior.
- All runs ran against a local server (`127.0.0.1:3098`) per `AGENTS.md`.

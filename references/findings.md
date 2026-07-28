# Canvas Demo — findings

AUT: `https://testtrack.org/canvas-demo` (Test Track training module 013)
Baseline established 2026-07-28 · Chrome, 1200×1182 @ dpr 2 · vibium CLI v26.5.31
Bundle at the time of writing: `/assets/index-DteBLqPe.js`, component minified as `T7`.

Every item below was reproduced from a clean board. `run-tests.sh` **fails** while a
defect is present, so a green suite means the fixes landed.

---

## C1 · Toast overlay creates a dead zone on the canvas — P1

The toast viewport `<ol>` is `position: fixed` at the bottom-right with
`pointer-events: auto`, and at 1200×1182 it overlaps the canvas by roughly
**280×22 px**. Because *every* canvas click fires a toast, the app's own success
feedback covers the region the user is working in and eats the next click.

```
Clear Terrain, wait ~8s for the toast to clear
click (900,1070)  → Units 0→1, Grid (457,393)    registered
click (950,1070)  → Units 1,   Grid (457,393)    discarded
document.elementFromPoint(1044,1077) → LI.pointer-events-auto
```

Silent failure — no error, no visual cue. Fix: `pointer-events: none` on the
toast viewport (keeping it `auto` on the toast itself), or move the stack clear
of the interaction surface.

## C2 · "Set Waypoint" is a no-op that reports success — P1

Clicking in waypoint mode toasts *"Waypoint Established — Navigation point set:
(201, 201)"* and writes nothing. Canvas is pixel-identical before and after
(`ink` unchanged), no state entry, and Operation Status has no waypoint counter
at all. The `waypoint` branch of the click handler contains only the toast call.

The documented protocol *"Waypoint navigation and route plotting systems"* has no
persistent implementation — only the transient freehand drag (see C3).

## C3 · Imperative drawings are erased by the state-driven redraw — P2

`Map Comm Network` and the waypoint drag stroke straight onto the 2D context and
are never stored in state, but the redraw effect repaints from state only:

```js
useEffect(() => { redraw() }, [units, hazards])   // clears, then draws units + hazards + grid
```

| action | before | after one deploy |
|---|---|---|
| Map Comm Network | linkBlue **2222** px | **0** px |
| waypoint drag    | routeCyan **695** px | **0** px |

Any subsequent deploy or hazard mark destroys the network analysis output. Fix:
keep links/routes in state so the redraw is the single source of truth, or paint
them on a second stacked canvas.

## C4 · Drawing state sticks when the button is released off-canvas — P2

`onMouseUp` is bound to the canvas element only. Press inside → drag out →
release outside leaves `isDrawing = true`. Afterwards **plain hovering keeps
drawing**: routeCyan 311 → 1628 px from four move events with no button held.

Fix: listen for `pointerup` on `window`, or call `setPointerCapture` on
`pointerdown`.

## C5 · "Deploy Vehicle Fleet" silently destroys placed units — P2

`setUnits(generated)` replaces the array rather than appending.

```
place 3 units manually        → Units Deployed: 3
click Deploy Vehicle Fleet    → Units Deployed: 50    (not 53)
```

No warning, no undo, and the label reads additive.

## C6 · "Save" persists nothing — P2

Toast claims *"Mission data archived: 51 units, 1 hazards"*. `localStorage` and
`sessionStorage` are both empty and no request is made; reload returns a fresh
random 50/0 board. A false success message on the one action a user would trust.

(Also unpluralized: "1 hazards".)

## C7 · Canvas is unreachable by keyboard and assistive tech — P2

```json
{"role":null,"label":null,"tabindex":null,"fallback":0,
 "focusable":false,"inTabOrder":false,"live":0}
```

No role, no `aria-label`, no fallback children, `focus()` does not take, absent
from the 12 tabbable elements, no key handlers. Zero live regions — the counters
and Grid Position update silently, and the Radix toasts carry `aria-live="off"`,
overriding the implicit `polite` of `role="status"`.

The entire primary interface is mouse-only. **WCAG 2.1.1 Keyboard (A)** and
**1.1.1 Non-text Content (A)**.

## C8 · Every click is recorded 1 px off — P3

`getBoundingClientRect()` returns the *border* box, but the backing store maps to
the *content* box. The canvas is `box-sizing: border-box` with a 1px border, and
the border is never subtracted:

```js
const P = e.clientX - rect.left        // should be rect.left + borderLeft + paddingLeft
```

```
click viewport (544,778) → true canvas pixel (100,100)
reported Grid Position    → (101, 101)
marker fillRect bbox      → x 98–102, y 98–103   (centred 100.67)
```

Consistent +1,+1 on both the readout and every drawn marker. It also pushes the
usable range to 601 — a click on the far right edge reports a coordinate outside
the 600px canvas and draws the marker off-screen.

## C9 · `Date.now()` ids collide, silently dropping comm links — P3

Units are keyed `unit-${Date.now()}`; the link pass guards on `A.id !== P.id`, so
units created in the same millisecond never link. A/B with identical geometry —
3 units, 40 px apart, well under the 80 px threshold:

| | link pixels |
|---|---|
| 3 clicks in one millisecond | **0** |
| 3 clicks in distinct milliseconds | **82** |

Reachable from real input via double-click, trackpad tap bursts, or any scripted
deployment. Fix: `crypto.randomUUID()` or a monotonic counter.

## C10 · Not responsive — P3

The canvas is a fixed 600×400 with no `max-width` and no scaling. At 390×844:

```
scrollWidth 688 vs clientWidth 375  →  263px of terrain off-screen
```

The Operation Status values are pushed out of view as well. Fix: `max-width:100%`
plus a resize observer that rescales the backing store.

## C11 · Offline markers render with a stray spoke — P3

The offline ring arc is appended to the still-open path from the filled signal
circle — `beginPath()` is missing before it. Both arcs start at 0°, so the
implicit `lineTo` draws a radial line from centre to ring on **every** offline
unit, and the ring itself is left open:

```
oo#oooo############oo      ← spoke from core to ring at 0°
```

Renders as a "Pac-Man"/"G" glyph instead of a ring. See `assets/offline-artifact.png`.

## C12 · Backing store not scaled to devicePixelRatio — P4

`canvas.width = 600` at a 600 CSS px content box with `devicePixelRatio: 2` — the
browser upscales 2×, so the whole map is soft on any HiDPI display. Fix: size the
backing store to `cssWidth * dpr` and `ctx.scale(dpr, dpr)`.

## C13 · Success toasts fired with nothing to report — P4

`Map Comm Network` on an empty board toasts *"Vehicle-to-vehicle data links
established"* having drawn 0 pixels. `Clear Terrain` on an empty board likewise
reports removal.

---

## Not automated (visual / low value)

- **Light theme**: canvas fill is hard-coded `#1a1a1a` and its wrapper is
  `bg-black`, so the map stays a black slab in an otherwise light UI, with a wide
  black dead strip to the right of the 600px canvas.
- **Layering**: the grid is stroked last, so lines cut through every marker and
  hazard zone.
- **Export** is the only action with no confirmation toast.
- **Clear Terrain** leaves a stale Grid Position readout and does not reset the
  active tool.
- **Signal strength** is randomised per unit and never surfaced in the UI, so the
  "signal strength monitoring" protocol has no observable output.
- Comm-network linking is O(n²) and draws every pair twice — 0.4 ms at 50 units,
  5.3 ms at 400. Not a practical concern; noted for completeness.

## Verified working

Tool switching across all three modes including the panel subtitle · vehicle and
hazard placement, counters and coordinate toasts · Grid Position tracking on click
and move · Clear Terrain · fleet generation with randomised signal/offline ·
comm-link geometry (80 px threshold, online units only) · freehand route drawing ·
Export producing a valid 600×400 PNG · no hydration race (a click ~1.4 s after
load registered 3/3) · stress: 400 units and 400 hazards render without incident.

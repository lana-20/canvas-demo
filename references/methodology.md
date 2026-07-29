# Testing a `<canvas>` with the vibium CLI

A canvas has no DOM to assert against. `map`, `find`, `a11y-tree` and `get_text`
all return nothing useful — there is exactly one element and it has no children.
Everything below is about manufacturing the observability the DOM would normally
give you. All of it is AUT-agnostic; the helpers live in `scripts/lib.sh`.

---

## 1. Establish the coordinate mapping before anything else

This is where canvas bugs concentrate. Three separate frames of reference are in
play and apps routinely conflate them:

| frame | what it is |
|---|---|
| viewport px | what `vibium mouse click X Y` takes |
| CSS px | the canvas's rendered content box |
| backing-store px | `canvas.width` / `canvas.height`, what `getImageData` indexes |

`getBoundingClientRect()` returns the **border** box. The backing store maps to
the **content** box. Any border or padding on the canvas offsets every click, and
almost every app writes the naive version:

```js
const x = e.clientX - rect.left;   // wrong whenever the canvas has a border
```

`geom` in `lib.sh` returns the corrected origin and scale:

```sh
read -r originX originY scaleX scaleY w h <<<"$(geom)"
# viewportX = originX + canvasX / scaleX
```

**Probe**: click a known canvas pixel via `cxy`, then compare the app's own
coordinate readout against the true pixel under the cursor. If the app has no
readout, locate the drawn marker with `bbox` instead — but prefer the readout,
because a 4px marker's bounding box is dominated by antialiasing and will hide a
1px error. That distinction is exactly what made C8 pass falsely on the first
attempt.

Related checks that fall out of the same measurement:
- **HiDPI**: `canvas.width` should be `contentWidthCSS * devicePixelRatio`. If it
  equals the CSS width, the map is upscaled and soft on every retina display.
- **Edge range**: with a +1 offset, a click on the far edge reports a coordinate
  *outside* the canvas and draws off-screen.

## 2. Assert on pixels, not on elements

Two primitives cover most needs:

- `ink` — count of non-background pixels. The cheapest "did anything change?"
  probe. A no-op handler is proven by `ink` being byte-identical across an action
  (this is how C2 was pinned down).
- `scan` — bucket every pixel by hue and return counts. Give each visual feature
  its own colour bucket, then assert on the delta.

```sh
before=$(scan_key linkBlue)
"$VIB" click "#comm-network-btn"
after=$(scan_key linkBlue)
```

Bucketing beats image diffing here: it survives antialiasing, it names the
feature that changed, and the counts read well in a failure message. Tune the
thresholds in `scan` to the AUT's palette — that function is the one part of
`lib.sh` you will edit per app.

To capture the exact backing store rather than a device-pixel screenshot:

```sh
vibium eval --stdin <<'EOF'
(() => document.getElementById('the-canvas').toDataURL().slice(22))()
EOF
# → base64, decode to a native-resolution PNG
```

For structural artefacts, dump an ASCII map of a small neighbourhood. The stray
spoke in C11 was invisible in a screenshot and unmistakable as text:

```
oo#oooo############oo
```

## 3. Separate "the handler is broken" from "the click never arrived"

Both present as *"nothing happened"*. Distinguish them by driving the same action
two ways:

- `canvas_click` — a real trusted click through the browser's hit-testing. Fails
  if anything overlays the point.
- `synth_click` — a dispatched `MouseEvent` straight at the canvas. Bypasses
  overlays entirely.

If synth works and real does not, something is on top. Confirm with
`document.elementFromPoint(x, y)` and measure the intersection of the offending
element's rect with the canvas.

This is how C1 was caught, and it is a general hazard: **toast/snackbar viewports
are commonly `position: fixed` with `pointer-events: auto`, and a canvas app
usually fires a toast on every interaction.** The app's own feedback ends up
covering the surface the user is working on. Always test two consecutive clicks
in the region where the notifications appear.

Corollary for the rest of the suite: use `synth_click` for setup, and reserve
real clicks for the tests that are actually about hit-testing. Otherwise C1
contaminates everything.

## 4. Test what survives a redraw

The dominant architectural bug in React canvas code:

```js
useEffect(() => { redraw() }, [stateA, stateB])   // clears and repaints from state
```

Anything painted imperatively outside that function — an overlay, a measurement,
a freehand stroke — is destroyed by the next unrelated state change. It looks
correct in isolation and vanishes the moment the user does anything else.

**Probe**: perform the drawing action, record the pixel bucket, perform an
*unrelated* state change, re-record. A drop to zero means the feature lives only
in the 2D context. Both C3 defects were found this way.

## 5. Exercise the drag state machine at its edges

`mousedown` / `mousemove` / `mouseup` bound to the canvas element leaks state,
because `mouseup` outside the element never fires:

```sh
vibium mouse move $(cxy 100 100); vibium mouse down
vibium mouse move $(cxy 250 150)
vibium mouse move <coords outside the canvas>; vibium mouse up
# then move back over the canvas with no button held
```

If drawing continues, the app needs a window-level `pointerup` or
`setPointerCapture`. Cheap test, and it fails on most hand-rolled canvas editors.

## 6. Check identity generation

`id: \`thing-${Date.now()}\`` collides for anything created in the same
millisecond, which is trivially reachable from double-clicks, trackpad bursts, or
scripted input. Collisions surface indirectly — deduplication logic, `a.id !==
b.id` pair guards, and React keys all silently misbehave.

**Probe**: dispatch N events in one tick, then in distinct milliseconds, with
identical geometry, and compare the visual result:

```js
c.dispatchEvent(mk(100,100)); c.dispatchEvent(mk(140,100));   // same ms
let t = Date.now(); c.dispatchEvent(mk(100,100));
while (Date.now() === t) {}                                    // distinct ms
c.dispatchEvent(mk(140,100));
```

An A/B where only the timing differs makes the diagnosis unambiguous (C9: 0 link
pixels vs 82).

## 7. Accessibility is a hard gate, not a nice-to-have

A bare `<canvas>` is invisible to assistive tech and unreachable by keyboard.
Check in one shot: `role`, `aria-label`, `tabindex`, child fallback content,
whether `focus()` takes, membership in the tab order, and the presence of any
`[aria-live]` region that is not `off`.

Note that `role="status"` with an explicit `aria-live="off"` announces nothing —
worth checking on toast libraries specifically, since the explicit attribute
overrides the role's implicit `polite`.

An interactive canvas with no keyboard path fails **WCAG 2.1.1 (A)**; one with no
text alternative fails **1.1.1 (A)**.

## 8. Distrust success messages

Canvas apps report outcomes through toasts because there is no DOM to inspect.
Test each one against the pixels:

- Does the "saved" toast correspond to anything in `localStorage` / a request?
  Assert on the **round trip** — reload and check the state comes back. Never on
  a storage key count; unrelated keys (a `theme` entry, say) make an absolute
  count meaningless. That mistake produced a false pass on C6.
- Does the "network mapped" toast fire on an empty board with nothing drawn?
- Does an "archived N units" toast survive a reload?

## 9. Small viewports

A fixed-size canvas has no responsive behaviour by default. Set a phone viewport
and compare `documentElement.scrollWidth` against `clientWidth`. Anything above
zero means part of the interaction surface is unreachable without horizontal
scrolling — on a canvas that is a functional failure, not a cosmetic one.

## 10. Startup races

Worth one pass on any canvas app, since initialisation is async and the click
handler is attached by a framework. Reload, click as early as possible, and check
the action registered. See the `candy-mapping` skill for the full bisect
methodology when a race does show up. (It does not on this AUT — 3/3 registered
at ~1.4 s.)

---

## vibium notes

- `vibium eval` shares **one persistent global scope across invocations**. Top-level
  `const` / `let` survive between calls, so the *second* run of any script that
  declares a name fails on redeclaration — and the CLI truncates the error to
  `script exception:` with the detail stripped, so you cannot see why. Always wrap
  the payload in an IIFE; the `js()` helper does this. `var` is unaffected, which is
  the quickest way to confirm the diagnosis:

  ```sh
  vibium eval 'const zz = 1; zz'   # → 1
  vibium eval 'const zz = 2; zz'   # → Error: failed to evaluate: script exception:
  vibium eval 'var ww = 1; ww'     # → 1
  vibium eval 'var ww = 2; ww'     # → 2
  ```

  Multi-statement scripts are fine — that is not the constraint. Verified on v26.5.31.
- `vibium screenshot -o` keeps only the **basename**. Every path form writes to
  `~/Pictures/Vibium/<basename>`, silently and with exit 0, despite `--help` documenting
  the flag as "Output file path". The cause is a path-traversal guard in the daemon
  handler that the CLI inherits from the MCP surface — `pdf`, `storage` and `record stop`
  do not route through it and honour their paths normally. Copy afterwards, or prefer
  `toDataURL` and avoid the filesystem entirely. Verified on v26.5.31; tracked as B35 in
  the vibium-cli-test skill.
- `vibium mouse move` and `mouse click` need both coordinates as separate args;
  `mouse click` also accepts zero args to click at the current position.
- Screenshots are device-pixel and land in `~/Pictures/Vibium` unless `-o` is
  given. For pixel assertions prefer `toDataURL`, which gives the backing store
  at native resolution.
- Bash gotcha, not vibium: `"$var→"` parses the arrow as part of the identifier
  and dies under `set -u`. Brace it — `"${var}→"`.

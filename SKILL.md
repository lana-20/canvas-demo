---
name: canvas-demo
description: Test HTML5 canvas interfaces with the vibium CLI — coordinate mapping, pixel assertions, overlay hit-testing, redraw persistence, drag state machines, and canvas accessibility. Ships a 13-test regression suite (C1–C13) for testtrack.org/canvas-demo. Use when asked to test a canvas, a drawing/map/plotting UI, or to re-run the canvas demo suite.
---

# Canvas Demo

Canvas UIs are opaque to normal browser automation — one element, no children,
nothing for `map` or `find` to return. This skill supplies the missing
observability: coordinate mapping that accounts for the border box, pixel
bucketing as an assertion primitive, and probes for the failure modes canvas apps
share.

Two things ship here:

1. **A regression suite** for `testtrack.org/canvas-demo` — 13 confirmed defects,
   each failing while the bug is present.
2. **Reusable probes** in `scripts/lib.sh` that work against any canvas AUT.

Use the vibium **CLI**, not the MCP tools.

## Run it

```sh
cd ~/.claude/skills/canvas-demo/scripts
./run-tests.sh              # all 13
./run-tests.sh C1 C8 C9     # selected
```

Baseline on 2026-07-28 (vibium v26.5.31, Chrome @ dpr 2): **0 pass · 13 fail** —
every defect present. A green run means the fixes landed.

Takes ~6 minutes; most of it is waiting out toast animations, which is mandatory
(see C1). Run it in the background.

| | defect | sev |
|---|---|---|
| C1 | toast overlay swallows canvas clicks in the bottom-right | P1 |
| C2 | "Set Waypoint" is a no-op that reports success | P1 |
| C3 | comm network / route lines erased by the next state change | P2 |
| C4 | drawing state sticks when the mouse is released off-canvas | P2 |
| C5 | "Deploy Vehicle Fleet" silently destroys placed units | P2 |
| C6 | "Save" persists nothing | P2 |
| C7 | canvas unreachable by keyboard and AT (WCAG 2.1.1, 1.1.1) | P2 |
| C8 | every click recorded 1px off (border box vs content box) | P3 |
| C9 | `Date.now()` ids collide, silently dropping comm links | P3 |
| C10 | fixed 600×400 canvas, 313px overflow at 390×844 | P3 |
| C11 | offline markers drawn without `beginPath()` — stray spoke | P3 |
| C12 | backing store not scaled to `devicePixelRatio` | P4 |
| C13 | success toasts fired with nothing to report | P4 |

Repro steps, root causes and fixes: `references/findings.md`.

## Is snapshot testing even viable here?

```sh
./determinism.sh          # 5 unseeded + 5 seeded captures, both sets diffed
./determinism.sh 10
```

Captures the canvas through identical runs, diffs every pair, and puts the run-to-run
noise next to the size of one marker. If noise exceeds signal, no diff threshold can
work and you must assert on feature buckets instead.

On this AUT, unseeded: **noise 1.64% vs a 0.0088% one-marker defect — 190× the signal**.
With `Math.random` stubbed: **0.00%, byte-identical**. That is the empirical case for
`scan()` over image diffing, and it reproduces the 44.6%-vs-100% finding in
[arXiv:2208.02335](https://arxiv.org/abs/2208.02335) on a live target.

`diff-frames.py` does the analysis and works standalone on any set of captures:

```sh
./diff-frames.py 'frames/unseeded-*.png' --signal-colour green --signal-count 50
```

Cross-tool comparison — the same probes under Playwright and Selenium:

```sh
node compare-playwright.js          # Playwright 1.62 (Node client)
N=3 python3 compare-selenium.py     # Selenium 4.44+ (Selenium Manager fetches the driver)
python3 compare-python.py           # all three from ONE client — removes the process-model confound
```

`compare-python.py` is the fair timing comparison: vibium, Playwright and Selenium all
driven from Python, same process model, same async style. The earlier scripts mix a Go
CLI, an in-process Node client and an in-process Python client, so their elapsed times
measure execution model rather than capability.

All three reproduce C8 identically — `(101, 101)` for canvas pixel `(100, 100)` — which is
how that defect was confirmed as the AUT's rather than a tool artefact. Measured parity:

| Capability | vibium | Playwright | Selenium |
|---|---|---|---|
| Pointer coordinate frame | viewport | viewport | **element centre** |
| Pre-load script injection | **none** | `addInitScript` | BiDi `script.addPreloadScript` (4.46+) |
| JS exception detail (CLI/MCP) | **empty message** (#221) | full | full |
| JS exception detail (client libs) | **discarded — returns null, never raises** (B36) | full | full |
| Deterministic clock | `page_clock_*` | Clock API | none native |
| Built-in visual assertion | none | `toHaveScreenshot` | none |

Selenium's `move_to_element_with_offset` is centre-relative under W3C, so canvas targeting
needs a fourth conversion: `inset + canvasX/scale - width/2`. Getting it wrong makes the
click miss the canvas silently — no tool errors on a missed canvas click.

**Known gap:** vibium is the only one of the three without a pre-load hook. Playwright has
`addInitScript`; Selenium reaches it through raw CDP. The seeded vibium run only reaches
0.00% because post-load seeding happens to be enough on this AUT — `Deploy Vehicle Fleet` replaces the unit array, so
the mount-time randomisation is discarded. vibium has no pre-load hook
(`addInitScript` equivalent); Playwright does. Written up as
`~/.claude/skills/vibium-cli-test/issues/FR1.md`.

## Draw on the terrain map

```sh
./draw-shape.sh                      # orange filled heart
./draw-shape.sh star vehicle         # green star
./draw-shape.sh circle hazard outline
```

Plots a parametric shape as hazard or vehicle markers, resampled at uniform arc
length and auto-fitted to the canvas. It also serves as an end-to-end check of
the coordinate mapping — if the shape lands centred and unclipped, canvas↔viewport
conversion is correct. Result in `assets/heart.png`.

## Testing a different canvas

Point the helpers at another AUT:

```sh
AUT_URL=https://example.com/editor CANVAS_SEL="#board" \
  bash -c 'source ./lib.sh && open_aut && geom && ink'
```

`geom`, `cxy`, `canvas_click`, `synth_click`, `ink`, `scan`, `bbox` and `js` are
all AUT-agnostic. `status`, `tool`, `reset_board` and the colour thresholds in
`scan` are specific to this demo — rewrite those three and the rest carries over.

The generalisable probes, in the order worth running them:

1. **Coordinate mapping** — subtract border *and* padding from
   `getBoundingClientRect()`; verify against the app's own readout, not a
   marker's bounding box.
2. **Overlay hit-testing** — drive the same action via real and synthetic clicks;
   a divergence means something is on top. Toast viewports are the usual culprit.
3. **Redraw persistence** — draw, then trigger an unrelated state change, then
   re-scan. Anything painted outside the redraw function dies.
4. **Drag edges** — release the button outside the element and check the state
   machine unwound.
5. **Identity generation** — same-millisecond vs distinct-millisecond A/B.
6. **Accessibility** — role, label, tabindex, fallback, focusability, tab order,
   live regions.
7. **HiDPI and small viewports** — backing store vs `cssWidth * dpr`; document
   overflow at 390×844.

Full write-up with the reasoning behind each: `references/methodology.md`.

## Gotchas

- `vibium eval` shares one persistent global scope across invocations, so top-level
  `const`/`let` survive between calls and the *second* run of a declaring script dies
  on redeclaration — with the error truncated to `script exception:`. Wrap payloads in
  an IIFE; `js()` does it for you. Multi-statement scripts are fine.
- `vibium screenshot -o` keeps only the basename — everything lands in
  `~/Pictures/Vibium/` regardless of the path you pass, silently and with exit 0. It is a
  path-traversal guard the CLI inherits from the shared MCP handler. `cp` afterwards, or
  better, use `grab_canvas` / `toDataURL` and skip the filesystem. Tracked as B35.
- Wait out the toast (`settle`, ~8s) before any click in the lower half of the
  canvas, or C1 will contaminate the result. Use `synth_click` for test setup.
- Prefer `toDataURL` over `screenshot` for pixel assertions — screenshots are
  device-pixel scaled, `toDataURL` gives the backing store 1:1.
- In bash, `"$var→"` swallows the arrow into the identifier and dies under
  `set -u`. Brace it: `"${var}→"`.

## Layout

```
SKILL.md
scripts/
  lib.sh                 binary resolution, geometry, click helpers, pixel scanners
  run-tests.sh           C1–C13
  determinism.sh         is snapshot testing viable on this canvas?
  diff-frames.py         pairwise diff + noise:signal ratio (standalone)
  compare-playwright.js  same probes under Playwright 1.62
  compare-selenium.py    same probes under Selenium 4.44+
  compare-python.py      all three from Python — the fair timing comparison
  draw-shape.sh          parametric plotter / coordinate sanity check
  draw-scene.sh          multiple shapes on one board
references/
  findings.md     the 13 defects — repro, root cause, fix
  methodology.md  how to test any canvas
article/
  canvas-walkthrough.html  source for the published article (see article/README.md)
assets/           baseline, offline-artifact, mobile-overflow, hazard-layering, heart
```

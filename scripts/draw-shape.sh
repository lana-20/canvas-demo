#!/usr/bin/env bash
# Plot a parametric shape onto the Terrain Command Interface using hazard
# markers (orange) or vehicle markers (green).
#
#   ./draw-shape.sh                 orange filled heart
#   ./draw-shape.sh heart vehicle   green heart
#   ./draw-shape.sh circle hazard outline
#
# Doubles as an end-to-end check of the coordinate mapping in lib.sh: if the
# shape lands centred and unclipped, canvas↔viewport conversion is correct.
set -uo pipefail
cd "$(dirname "$0")"
source ./lib.sh

SHAPE="${1:-heart}"
MARKER="${2:-hazard}"
MODE="${3:-fill}"

open_aut
reset_board
tool "$MARKER"

# Markers are placed with synthetic events so the toast overlay (C1) cannot
# swallow points that land in the bottom-right of the canvas.
out=$(js "
const c = document.querySelector('$CANVAS_SEL'), r = c.getBoundingClientRect();
const W = c.width, H = c.height, CX = W/2, CY = H*0.455;

// A true 5-point star is a 10-vertex polygon, not a smooth modulated radius —
// |cos(kt/2)| gives a rounded flower. Walk the vertices and interpolate.
const star = t => {
  const R = 16, r = R * Math.sin(Math.PI/10) / Math.sin(3*Math.PI/10);  // ≈0.382R
  const seg = Math.PI/5, k = t/seg, i = Math.floor(k), f = k - i;
  // +PI/2, not -PI/2: P() flips y for screen space, so this puts a point up
  const v = j => { const a = Math.PI/2 + j*seg, rad = (j % 2 === 0) ? R : r;
                   return [rad*Math.cos(a), rad*Math.sin(a)]; };
  const [x0,y0] = v(i), [x1,y1] = v(i+1);
  return [x0 + (x1-x0)*f, y0 + (y1-y0)*f];
};

const shapes = {
  heart: t => [16*Math.pow(Math.sin(t),3),
               13*Math.cos(t) - 5*Math.cos(2*t) - 2*Math.cos(3*t) - Math.cos(4*t)],
  circle: t => [16*Math.cos(t), 16*Math.sin(t)],
  star,
};
const f = shapes['$SHAPE'];
if (!f) return 'ERR unknown shape: $SHAPE';

// fit the shape to the canvas with a margin for the marker radius (max ~40px)
let bx = 0, by = 0;
for (let i = 0; i <= 2000; i++) { const [x,y] = f(i/2000*2*Math.PI);
  bx = Math.max(bx, Math.abs(x)); by = Math.max(by, Math.abs(y)); }
const S = Math.min((W/2 - 55)/bx, (H/2 - 45)/by);
const P = t => { const [x,y] = f(t); return [CX + x*S, CY - y*S]; };

const dense = []; for (let i = 0; i <= 4000; i++) dense.push(P(i/4000*2*Math.PI));

// resample at uniform arc length so markers space evenly instead of bunching
// where the parametric speed is low (the cusps of a heart, the points of a star)
let total = 0; const cum = [0];
for (let i = 1; i < dense.length; i++) {
  total += Math.hypot(dense[i][0]-dense[i-1][0], dense[i][1]-dense[i-1][1]);
  cum.push(total);
}
// hazards render as 15–40px gradient blobs, vehicles as ~4px dots — space the
// markers to match or the shape reads as either a smear or a scatter
const STEP = '$MARKER' === 'hazard' ? 26 : 13;
const N = Math.max(24, Math.round(total/STEP));
const outline = [];
for (let k = 0; k < N; k++) {
  const target = k/N*total;
  outline.push(dense[Math.max(0, cum.findIndex(v => v >= target))]);
}

// even-odd point-in-polygon against the dense outline
const inside = (px, py) => { let hit = false;
  for (let i = 0, j = dense.length-1; i < dense.length; j = i++) {
    const [xi,yi] = dense[i], [xj,yj] = dense[j];
    if ((yi > py) !== (yj > py) && px < (xj-xi)*(py-yi)/(yj-yi) + xi) hit = !hit;
  }
  return hit; };

const pts = [];
if ('$MODE' === 'fill')
  for (let y = 20; y < H-20; y += STEP)
    for (let x = 20; x < W-20; x += STEP)
      if (inside(x, y)) pts.push([x, y]);
pts.push(...outline);

pts.forEach(p => c.dispatchEvent(
  new MouseEvent('click', {bubbles:true, clientX:r.left+p[0], clientY:r.top+p[1]})));
return JSON.stringify({shape:'$SHAPE', marker:'$MARKER', mode:'$MODE',
                       outline:outline.length, filled:pts.length-outline.length});
")

case "$out" in ERR*) echo "$out" >&2; exit 1;; esac
sleep 2
echo "$out"
status

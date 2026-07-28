#!/usr/bin/env bash
# Draw several shapes onto one board: clears once, then places each shape with
# its own marker type. draw-shape.sh resets the board on every run, so it can
# only ever leave one shape behind — this is the multi-shape version.
#
#   ./draw-scene.sh                              star (vehicles) + heart (hazards)
#   ./draw-scene.sh star:vehicle heart:hazard circle:vehicle
#
# The canvas is split into one even slot per shape, and each shape is fitted
# inside its slot with a margin for its marker size, so shapes never overlap or
# clip regardless of how many are requested.
set -uo pipefail
cd "$(dirname "$0")"
source ./lib.sh

[ $# -eq 0 ] && set -- star:vehicle heart:hazard
N=$#

open_aut
reset_board

placed=(); i=0
for spec in "$@"; do
  IFS=: read -r shape marker <<<"$spec"
  tool "$marker"
  out=$(js "
  const c = document.querySelector('$CANVAS_SEL'), r = c.getBoundingClientRect();
  const W = c.width, H = c.height;

  const star = t => {
    const R = 16, ri = R * Math.sin(Math.PI/10) / Math.sin(3*Math.PI/10);
    const seg = Math.PI/5, k = t/seg, j0 = Math.floor(k), f = k - j0;
    const v = j => { const a = Math.PI/2 + j*seg, rad = (j % 2 === 0) ? R : ri;
                     return [rad*Math.cos(a), rad*Math.sin(a)]; };
    const [x0,y0] = v(j0), [x1,y1] = v(j0+1);
    return [x0 + (x1-x0)*f, y0 + (y1-y0)*f];
  };
  const shapes = {
    heart: t => [16*Math.pow(Math.sin(t),3),
                 13*Math.cos(t) - 5*Math.cos(2*t) - 2*Math.cos(3*t) - Math.cos(4*t)],
    circle: t => [16*Math.cos(t), 16*Math.sin(t)],
    star,
  };
  const f = shapes['$shape'];
  if (!f) return 'ERR unknown shape: $shape';

  // a hazard paints a gradient blob reaching ~40px past its centre; a vehicle
  // is a ~4px dot. The margin has to cover the marker, not just the geometry.
  const PAD  = '$marker' === 'hazard' ? 42 : 8;
  const STEP = '$marker' === 'hazard' ? 26 : 13;

  // fit inside this shape's own slot so shapes never collide
  const slotW = W/$N, x0 = $i*slotW, x1 = x0 + slotW;
  const CX = (x0 + x1)/2, CY = H/2;

  let bx = 0, by = 0;
  for (let k = 0; k <= 2000; k++) { const [x,y] = f(k/2000*2*Math.PI);
    bx = Math.max(bx, Math.abs(x)); by = Math.max(by, Math.abs(y)); }
  const S = Math.min((slotW/2 - PAD)/bx, (H/2 - PAD)/by);
  const P = t => { const [x,y] = f(t); return [CX + x*S, CY - y*S]; };

  const dense = []; for (let k = 0; k <= 4000; k++) dense.push(P(k/4000*2*Math.PI));
  let total = 0; const cum = [0];
  for (let k = 1; k < dense.length; k++) {
    total += Math.hypot(dense[k][0]-dense[k-1][0], dense[k][1]-dense[k-1][1]);
    cum.push(total);
  }
  // uniform arc length, so markers do not bunch at cusps and points
  const M = Math.max(24, Math.round(total/STEP));
  const outline = [];
  for (let k = 0; k < M; k++) {
    const target = k/M*total;
    outline.push(dense[Math.max(0, cum.findIndex(v => v >= target))]);
  }
  const inside = (px, py) => { let hit = false;
    for (let a = 0, b = dense.length-1; a < dense.length; b = a++) {
      const [xi,yi] = dense[a], [xj,yj] = dense[b];
      if ((yi > py) !== (yj > py) && px < (xj-xi)*(py-yi)/(yj-yi) + xi) hit = !hit;
    }
    return hit; };

  const pts = [];
  for (let y = 6; y < H-6; y += STEP)
    for (let x = Math.round(x0)+6; x < x1-6; x += STEP)
      if (inside(x, y)) pts.push([x, y]);
  pts.push(...outline);
  pts.forEach(p => c.dispatchEvent(
    new MouseEvent('click', {bubbles:true, clientX:r.left+p[0], clientY:r.top+p[1]})));
  return '$shape/$marker: ' + pts.length + ' markers in slot ' +
         Math.round(x0) + '-' + Math.round(x1);
  ")
  case "$out" in ERR*) echo "$out" >&2; exit 1;; esac
  placed+=("$out")
  i=$((i+1))
  sleep 1.5
done

printf '%s\n' "${placed[@]}"
status

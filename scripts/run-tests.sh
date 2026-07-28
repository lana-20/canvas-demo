#!/usr/bin/env bash
# Canvas Demo regression suite — C1..C13.
# A test FAILS when the defect is still present. Run after a fix to confirm.
#
#   ./run-tests.sh          all
#   ./run-tests.sh C1 C5    selected
set -uo pipefail
cd "$(dirname "$0")"
source ./lib.sh

SEL="${*:-}"
run() { [ -z "$SEL" ] && return 0; case " $SEL " in *" $1 "*) return 0;; *) return 1;; esac; }

echo "Canvas Demo suite — $AUT_URL"
open_aut

# ── C1 · toast overlay swallows canvas clicks ────────────────────────────────
if run C1; then
  reset_board; tool vehicle
  read -r ox oy sx sy cw ch <<<"$(geom)"
  # a point near the bottom-right, where the toast stack lives
  TX=$(python3 -c "print(int($cw*0.75))"); TY=$(python3 -c "print(int($ch*0.97))")
  before=$(stat_key units)
  canvas_click "$TX" "$TY"; sleep 1
  mid=$(stat_key units)
  canvas_click "$((TX+40))" "$TY"; sleep 1          # toast from click 1 is up
  after=$(stat_key units)
  overlap=$(js "
    const c=document.querySelector('$CANVAS_SEL').getBoundingClientRect();
    const o=document.querySelector('ol'); if(!o) return '0';
    const t=o.getBoundingClientRect();
    const w=Math.max(0,Math.min(c.right,t.right)-Math.max(c.left,t.left));
    const h=Math.max(0,Math.min(c.bottom,t.bottom)-Math.max(c.top,t.top));
    return Math.round(w)+'x'+Math.round(h);
  ")
  if [ "$mid" -gt "$before" ] && [ "$after" = "$mid" ]; then
    bad C1 "toast occludes canvas (${overlap}px); 2nd click discarded (units ${before}→${mid}→$after)"
  elif [ "$after" -gt "$mid" ]; then
    ok C1 "consecutive clicks in the toast region both register (${before}→${mid}→$after)"
  else
    skip C1 "inconclusive: first click did not register (${before}→$mid)"
  fi
fi

# ── C2 · waypoint tool is a no-op that reports success ───────────────────────
if run C2; then
  reset_board; tool waypoint
  i0=$(ink); u0=$(stat_key units); h0=$(stat_key hazards)
  synth_click 200 200; sleep 1
  i1=$(ink); u1=$(stat_key units); h1=$(stat_key hazards); t=$(toast_text | head -1)
  if [ "$i0" = "$i1" ] && [ "$u0" = "$u1" ] && [ "$h0" = "$h1" ]; then
    bad C2 "waypoint click changed nothing (ink $i0) yet toasted '$t'"
  else
    ok C2 "waypoint click persists something (ink ${i0}→$i1, units ${u0}→$u1)"
  fi
fi

# ── C3 · imperative drawings erased by the state-driven redraw ───────────────
if run C3; then
  reset_board
  "$VIB" click "#deploy-fleet-btn" >/dev/null; sleep 1
  "$VIB" click "#comm-network-btn" >/dev/null; sleep 1
  l0=$(scan_key linkBlue)
  settle; tool vehicle; synth_click 300 200; sleep 1
  l1=$(scan_key linkBlue)
  if [ "$l0" -gt 100 ] && [ "$l1" -eq 0 ]; then
    bad C3 "comm network wiped by next deploy (linkBlue ${l0}→$l1); links live only in the 2D context"
  elif [ "$l0" -le 100 ]; then
    skip C3 "no links drawn to test (linkBlue $l0)"
  else
    ok C3 "comm network survives redraw (linkBlue ${l0}→$l1)"
  fi
fi

# ── C4 · drawing state sticks when the button is released off-canvas ─────────
if run C4; then
  reset_board; tool waypoint
  read -r ox oy sx sy cw ch <<<"$(geom)"
  "$VIB" mouse move $(cxy 100 100) >/dev/null
  "$VIB" mouse down >/dev/null
  "$VIB" mouse move $(cxy 250 150) >/dev/null
  "$VIB" mouse move $(python3 -c "print(round($ox+100), round($oy-70))") >/dev/null   # off-canvas
  "$VIB" mouse up >/dev/null; sleep 0.5
  r0=$(scan_key routeCyan)
  for p in "150 250" "250 300" "350 250" "450 300"; do "$VIB" mouse move $(cxy $p) >/dev/null; done
  sleep 0.5
  r1=$(scan_key routeCyan)
  if [ "$r1" -gt "$r0" ]; then
    bad C4 "hovering still draws after off-canvas mouseup (routeCyan ${r0}→$r1); needs window-level pointerup"
  else
    ok C4 "drawing stops on off-canvas release (routeCyan ${r0}→$r1)"
  fi
fi

# ── C5 · "Deploy Vehicle Fleet" replaces instead of appending ────────────────
if run C5; then
  reset_board; tool vehicle
  synth_click 100 100; synth_click 200 100; synth_click 300 100; sleep 1
  u0=$(stat_key units)
  settle; "$VIB" click "#deploy-fleet-btn" >/dev/null; sleep 1
  u1=$(stat_key units)
  if [ "$u1" -eq $((u0 + 50)) ]; then
    ok C5 "fleet deploy appends (units $u0 → $u1)"
  else
    bad C5 "fleet deploy replaced the board (units $u0 → $u1, expected $((u0+50))) — the $u0 placed units were destroyed"
  fi
fi

# ── C6 · "Save" persists nothing ─────────────────────────────────────────────
if run C6; then
  # Assert on the round trip, not on storage keys — unrelated keys (theme, etc.)
  # make an absolute storage count meaningless.
  reset_board; tool vehicle; synth_click 150 150; sleep 1
  u0=$(stat_key units)
  pre=$(js "return JSON.stringify([...Object.keys(localStorage),...Object.keys(sessionStorage)].sort());")
  settle; "$VIB" click "#save-operation-btn" >/dev/null; sleep 1
  claim=$(toast_text | tr '\n' ' ' | sed 's/ *$//')
  post=$(js "return JSON.stringify([...Object.keys(localStorage),...Object.keys(sessionStorage)].sort());")
  open_aut
  u1=$(stat_key units)
  if [ "$u1" = "$u0" ]; then
    ok C6 "save round-trips (units $u0 restored after reload; storage $pre → $post)"
  else
    bad C6 "save persisted nothing — toast claimed '$claim' but reload gave units $u1, not $u0 (storage unchanged: $pre → $post)"
  fi
fi

# ── C7 · canvas is unreachable by keyboard / assistive tech ──────────────────
if run C7; then
  a=$(js "
    const c=document.querySelector('$CANVAS_SEL');
    c.focus();
    const tabbable=[...document.querySelectorAll('a,button,input,select,textarea,[tabindex]')]
      .filter(e=>e.offsetParent!==null);
    return JSON.stringify({role:c.getAttribute('role'), label:c.getAttribute('aria-label'),
      tabindex:c.getAttribute('tabindex'), fallback:c.childNodes.length,
      focusable:document.activeElement===c, inTabOrder:tabbable.includes(c),
      live:document.querySelectorAll('[aria-live]:not([aria-live=off])').length});
  ")
  if echo "$a" | grep -q '"focusable":false'; then
    bad C7 "canvas not focusable, no role/label/fallback, no live region — $a (WCAG 2.1.1 A, 1.1.1 A)"
  else
    ok C7 "canvas exposed to keyboard/AT — $a"
  fi
fi

# ── C8 · click coordinates offset by the border box ──────────────────────────
# The readout is derived from the same P/N the marker is drawn at, so comparing
# it against the true canvas pixel under the cursor measures the drawing offset
# exactly — without fighting antialiasing on a 4px marker.
if run C8; then
  reset_board; tool vehicle
  read -r ox oy sx sy _ _ <<<"$(geom)"
  VX=$(python3 -c "print(round($ox + 100/$sx))"); VY=$(python3 -c "print(round($oy + 100/$sy))")
  want=$(python3 -c "print('(%d, %d)' % (round(($VX-$ox)*$sx), round(($VY-$oy)*$sy)))")
  "$VIB" mouse click "$VX" "$VY" >/dev/null; sleep 1
  got=$(stat_key grid)
  if [ "$got" = "$want" ]; then
    ok C8 "click at viewport ($VX,$VY) reported as $got"
  else
    off=$(python3 -c "
import re
g=[int(v) for v in re.findall(r'-?\d+','$got')]; w=[int(v) for v in re.findall(r'-?\d+','$want')]
print('%+d,%+d' % (g[0]-w[0], g[1]-w[1]))")
    bad C8 "coordinates off by ($off) px — click at viewport ($VX,$VY) is canvas $want, reported $got; border/padding not subtracted from getBoundingClientRect()"
  fi
fi

# ── C9 · Date.now() ids collide, silently dropping comm links ────────────────
if run C9; then
  reset_board; tool vehicle
  js "
    const c=document.querySelector('$CANVAS_SEL'), r=c.getBoundingClientRect();
    const mk=(x,y)=>new MouseEvent('click',{bubbles:true,clientX:r.left+x,clientY:r.top+y});
    c.dispatchEvent(mk(100,100)); c.dispatchEvent(mk(140,100)); c.dispatchEvent(mk(180,100));
    return 'same-ms';
  " >/dev/null; sleep 1
  "$VIB" click "#comm-network-btn" >/dev/null; sleep 1
  same=$(scan_key linkBlue)

  reset_board; tool vehicle
  js "
    const c=document.querySelector('$CANVAS_SEL'), r=c.getBoundingClientRect();
    const mk=(x,y)=>new MouseEvent('click',{bubbles:true,clientX:r.left+x,clientY:r.top+y});
    let t=Date.now(); c.dispatchEvent(mk(100,100));
    while(Date.now()===t){} t=Date.now(); c.dispatchEvent(mk(140,100));
    while(Date.now()===t){} c.dispatchEvent(mk(180,100));
    return 'distinct-ms';
  " >/dev/null; sleep 1
  "$VIB" click "#comm-network-btn" >/dev/null; sleep 1
  distinct=$(scan_key linkBlue)

  if [ "$same" -eq 0 ] && [ "$distinct" -gt 0 ]; then
    bad C9 "same-millisecond units never link (linkBlue $same vs $distinct for identical geometry) — id: \`unit-\${Date.now()}\` collides"
  else
    ok C9 "ids unique regardless of timing (linkBlue $same vs $distinct)"
  fi
fi

# ── C10 · fixed-size canvas breaks small viewports ───────────────────────────
if run C10; then
  "$VIB" viewport 390 844 >/dev/null; sleep 1
  o=$(js "
    const d=document.documentElement, c=document.querySelector('$CANVAS_SEL').getBoundingClientRect();
    return JSON.stringify({scrollW:d.scrollWidth, clientW:d.clientWidth,
                           overflow:d.scrollWidth-d.clientWidth, canvasW:Math.round(c.width)});
  ")
  ov=$(echo "$o" | python3 -c "import sys,json;print(json.load(sys.stdin)['overflow'])")
  "$VIB" viewport 1200 1182 >/dev/null; sleep 1; "$VIB" scroll into-view "$CANVAS_SEL" >/dev/null
  if [ "$ov" -gt 0 ]; then
    bad C10 "${ov}px horizontal overflow at 390x844 — $o; canvas has no max-width or scaling"
  else
    ok C10 "no horizontal overflow at 390x844 — $o"
  fi
fi

# ── C11 · offline marker drawn without beginPath() ───────────────────────────
if run C11; then
  reset_board; "$VIB" click "#deploy-fleet-btn" >/dev/null; sleep 1
  spoke=$(js "
    const c=document.querySelector('$CANVAS_SEL'), w=c.width, h=c.height;
    const d=c.getContext('2d').getImageData(0,0,w,h).data;
    const isRed=(x,y)=>{const i=(y*w+x)*4; return d[i]>150&&d[i+1]<120&&d[i+2]<120;};
    // an offline unit is a solid red core; probe the ray from core to ring at 0deg
    for (let y=10;y<h-10;y++) for (let x=10;x<w-14;x++) {
      if (isRed(x,y)&&isRed(x,y+1)&&isRed(x+1,y)&&isRed(x-1,y)&&isRed(x,y-1)) {
        let run=0; for (let k=3;k<=7;k++) if (isRed(x+k,y)) run++;
        if (run>=4) return 'spoke@'+x+','+y;
      }
    }
    return 'none';
  ")
  if [ "$spoke" != "none" ]; then
    bad C11 "stray radial spoke on offline markers ($spoke) — ring arc appended to the open path; missing beginPath()"
  else
    ok C11 "offline markers render as closed rings"
  fi
fi

# ── C12 · backing store not scaled to devicePixelRatio ───────────────────────
if run C12; then
  d=$(js "
    const c=document.querySelector('$CANVAS_SEL'), r=c.getBoundingClientRect(), s=getComputedStyle(c);
    const n=v=>parseFloat(v)||0;
    const cssW=r.width-n(s.borderLeftWidth)-n(s.borderRightWidth)-n(s.paddingLeft)-n(s.paddingRight);
    return JSON.stringify({backing:c.width, cssW, dpr:devicePixelRatio, want:cssW*devicePixelRatio});
  ")
  if echo "$d" | python3 -c "import sys,json;d=json.load(sys.stdin);sys.exit(0 if abs(d['backing']-d['want'])>1 else 1)"; then
    bad C12 "canvas not scaled for HiDPI — $d; upscaled and blurry at dpr>1"
  else
    ok C12 "backing store matches devicePixelRatio — $d"
  fi
fi

# ── C13 · success toasts fired with nothing to report ────────────────────────
if run C13; then
  reset_board
  "$VIB" click "#comm-network-btn" >/dev/null; sleep 1
  l=$(scan_key linkBlue); t=$(toast_text | tr '\n' ' ')
  if [ "$l" -eq 0 ] && [ -n "$t" ]; then
    bad C13 "empty terrain toasts '$(echo "$t" | sed 's/^ *//')' with 0 links drawn"
  else
    ok C13 "no false success on empty terrain (linkBlue $l)"
  fi
fi

summary
[ "$FAIL" -eq 0 ]

#!/usr/bin/env bash
# Shared helpers for canvas testing with the vibium CLI.
# Source this; do not execute.

: "${AUT_URL:=https://testtrack.org/canvas-demo}"
: "${CANVAS_SEL:=#terrain-map-canvas}"
: "${TOAST_WAIT_MS:=8000}"

if command -v vibium >/dev/null 2>&1; then
  VIB=vibium
elif [ -x "${VIBIUM_BIN_PATH:-}" ]; then
  VIB="$VIBIUM_BIN_PATH"
elif [ -x ./clicker/bin/vibium ]; then
  VIB=./clicker/bin/vibium
elif [ -x ./node_modules/.bin/vibium ]; then
  VIB=./node_modules/.bin/vibium
else
  echo "vibium binary not found" >&2; return 1 2>/dev/null || exit 1
fi

PASS=0; FAIL=0; SKIP=0
declare -a RESULTS

# vibium eval shares one persistent global scope between invocations, so top-level
# const/let survive and the second call declaring the same name dies on redeclaration
# (with the error truncated to "script exception:"). The IIFE scopes them away.
js() { "$VIB" eval --stdin <<JS
(() => {
$1
})()
JS
}

ok()   { PASS=$((PASS+1)); RESULTS+=("PASS $1 — $2"); printf '  \033[32mPASS\033[0m %-6s %s\n' "$1" "$2"; }
bad()  { FAIL=$((FAIL+1)); RESULTS+=("FAIL $1 — $2"); printf '  \033[31mFAIL\033[0m %-6s %s\n' "$1" "$2"; }
skip() { SKIP=$((SKIP+1)); RESULTS+=("SKIP $1 — $2"); printf '  \033[33mSKIP\033[0m %-6s %s\n' "$1" "$2"; }

# Assert helper: ok if $2 == $3, else fail with both values.
expect() { if [ "$2" = "$3" ]; then ok "$1" "$4"; else bad "$1" "$4 (want '$3', got '$2')"; fi; }

summary() {
  echo
  printf '%s\n' "── $PASS pass · $FAIL fail · $SKIP skip ──"
}

# ── canvas geometry ─────────────────────────────────────────────────────────
# Emits: originX originY scaleX scaleY width height  (content-box origin in
# viewport px, and backing-store px per CSS px). Border and padding are
# subtracted — the single most common source of canvas coordinate bugs.
geom() {
  js "
  const c = document.querySelector('$CANVAS_SEL');
  if (!c) return 'ERR no canvas';
  const r = c.getBoundingClientRect(), s = getComputedStyle(c);
  const n = v => parseFloat(v) || 0;
  const bl = n(s.borderLeftWidth), bt = n(s.borderTopWidth);
  const br = n(s.borderRightWidth), bb = n(s.borderBottomWidth);
  const pl = n(s.paddingLeft), pt = n(s.paddingTop);
  const pr = n(s.paddingRight), pb = n(s.paddingBottom);
  const cw = r.width - bl - br - pl - pr, ch = r.height - bt - bb - pt - pb;
  return [r.left + bl + pl, r.top + bt + pt, c.width / cw, c.height / ch, c.width, c.height].join(' ');
  "
}

# cxy <canvasX> <canvasY> -> viewport coords for `vibium mouse click`
cxy() {
  read -r ox oy sx sy _ _ <<<"$(geom)"
  python3 -c "print(round($ox + $1/$sx), round($oy + $2/$sy))"
}

# canvas_click <canvasX> <canvasY> — real trusted click at a canvas pixel
canvas_click() { "$VIB" mouse click $(cxy "$1" "$2") >/dev/null; }

# synth_click <canvasX> <canvasY> — synthetic event; bypasses overlays and
# hit-testing. Use to isolate "did the handler run" from "did the click land".
synth_click() {
  js "
  const c = document.querySelector('$CANVAS_SEL'), r = c.getBoundingClientRect();
  c.dispatchEvent(new MouseEvent('click', {bubbles:true, clientX:r.left+$1, clientY:r.top+$2}));
  return 'ok';
  " >/dev/null
}

# ── pixel scanning ──────────────────────────────────────────────────────────
# Bucket every non-background pixel by hue. Comparing two scans is how you
# detect "was this drawn?" and "was this erased?" without image diffing.
scan() {
  js "
  const c = document.querySelector('$CANVAS_SEL');
  const d = c.getContext('2d').getImageData(0,0,c.width,c.height).data;
  let green=0,red=0,orange=0,linkBlue=0,routeCyan=0,gridCyan=0,other=0;
  for (let i=0;i<d.length;i+=4) {
    const r=d[i],g=d[i+1],b=d[i+2];
    if (r<40&&g<40&&b<40) continue;
    if (g>190&&b>190&&r<90) routeCyan++;
    else if (g>150&&r<120&&b<120) green++;
    else if (r>150&&g<120&&b<120) red++;
    else if (r>150&&g>90&&g<190&&b<90) orange++;
    else if (b>140&&g>90&&g<200&&r<90) linkBlue++;
    else if (b>40&&g>40&&r<60) gridCyan++;
    else other++;
  }
  return JSON.stringify({green,red,orange,linkBlue,routeCyan,gridCyan,other});
  "
}

# scan_key <bucket> -> integer count
scan_key() { scan | python3 -c "import sys,json;print(json.load(sys.stdin)['$1'])"; }

# ink — total non-background pixels. The cheapest "did anything change?" probe.
ink() {
  js "
  const c = document.querySelector('$CANVAS_SEL');
  const d = c.getContext('2d').getImageData(0,0,c.width,c.height).data;
  let n=0; for (let i=0;i<d.length;i+=4) if (d[i]>40||d[i+1]>40||d[i+2]>40) n++;
  return String(n);
  "
}

# grab_canvas <path> — write the backing store to a PNG at native resolution.
# Prefer this over `screenshot` for pixel work: screenshots are device-pixel
# scaled, and `screenshot -o` discards the directory you give it (see B35).
grab_canvas() {
  js "return document.querySelector('$CANVAS_SEL').toDataURL().slice(22);" \
    | tr -d '"' \
    | python3 -c "import sys,base64;open('$1','wb').write(base64.b64decode(sys.stdin.read().strip()))"
}

# bbox <rMin> <gMin> <bMax> — bounding box of pixels matching a coarse filter.
# Used to measure where a marker actually landed vs where it was clicked.
bbox() {
  js "
  const c = document.querySelector('$CANVAS_SEL');
  const w=c.width,h=c.height;
  const d = c.getContext('2d').getImageData(0,0,w,h).data;
  let x0=1e9,y0=1e9,x1=-1,y1=-1,n=0;
  for (let y=0;y<h;y++) for (let x=0;x<w;x++) {
    const i=(y*w+x)*4;
    if (d[i]>=$1 && d[i+1]>=$2 && d[i+2]<=$3) {
      n++; if(x<x0)x0=x; if(y<y0)y0=y; if(x>x1)x1=x; if(y>y1)y1=y;
    }
  }
  return JSON.stringify({n,x0,y0,x1,y1});
  "
}

# ── AUT-specific readers (testtrack canvas-demo) ────────────────────────────
status() {
  js "
  const g = lbl => {
    for (const e of document.querySelectorAll('span,div'))
      if (!e.children.length && e.textContent.trim() === lbl)
        return e.parentElement.textContent.replace(lbl,'').trim();
    return null;
  };
  return JSON.stringify({units:g('Units Deployed:'), hazards:g('Hazards Marked:'),
                         tool:g('Active Tool:'), grid:g('Grid Position:')});
  "
}
stat_key() { status | python3 -c "import sys,json;print(json.load(sys.stdin)['$1'])"; }

toast_text() { js "return document.querySelector('ol').innerText;"; }

# Wait out the toast so it cannot occlude the next click (see C1).
settle() { "$VIB" sleep "$TOAST_WAIT_MS" >/dev/null; }

reset_board() { "$VIB" click "#clear-terrain-btn" >/dev/null; settle; }
tool() { "$VIB" click "#$1-tool-btn" >/dev/null; sleep 0.4; }

open_aut() {
  "$VIB" go "$AUT_URL" >/dev/null
  "$VIB" wait "$CANVAS_SEL" >/dev/null
  "$VIB" scroll into-view "$CANVAS_SEL" >/dev/null
  sleep 1
}

#!/usr/bin/env bash
# Is snapshot testing viable on this canvas at all?
#
#   ./determinism.sh          5 unseeded + 5 seeded captures, then diff both sets
#   ./determinism.sh 10       more captures
#
# Captures the canvas N times through identical runs and diffs every pair. If the
# run-to-run noise exceeds the size of the defect you want to catch, no diff
# threshold can work and you must assert on feature buckets instead (step 02 of
# references/methodology.md).
#
# Then repeats with Math.random stubbed, to show how much of the noise is RNG
# rather than something inherent to the rendering.
set -uo pipefail
cd "$(dirname "$0")"
source ./lib.sh

N="${1:-5}"
FRAMES="$(pwd)/frames"
rm -rf "$FRAMES" && mkdir -p "$FRAMES"

# ── AUT-specific: what generates the randomised content ─────────────────────
# On a different target, replace this with whatever populates the canvas.
populate() { "$VIB" click "#deploy-fleet-btn" >/dev/null; sleep 1; }

# vibium has no pre-load hook (no addInitScript equivalent), so the earliest
# injection point is an eval after the document is already running. That is
# sufficient only when the content under test is generated AFTER the seed —
# anything drawn during mount is already randomised by the time we get here.
seed() { js "
  let s = 42;
  Math.random = () => { s = (s * 1664525 + 1013904223) % 4294967296; return s / 4294967296; };
  return 'seeded';
" >/dev/null; }

echo "── capturing $N unseeded frames ──"
for i in $(seq 0 $((N-1))); do
  open_aut
  populate
  grab_canvas "$FRAMES/unseeded-$i.png"
  printf '.'
done
echo

echo "── capturing $N seeded frames ──"
for i in $(seq 0 $((N-1))); do
  open_aut
  seed
  populate
  grab_canvas "$FRAMES/seeded-$i.png"
  printf '.'
done
echo; echo

./diff-frames.py "$FRAMES/unseeded-*.png" --signal-colour green --signal-count 50 --label "UNSEEDED"
echo
./diff-frames.py "$FRAMES/seeded-*.png" --signal-colour green --signal-count 50 --label "SEEDED (Math.random stubbed post-load)"
echo
echo "frames kept in $FRAMES"

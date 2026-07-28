#!/usr/bin/env python3
"""Pairwise pixel-diff over a set of canvas captures.

Answers the question that decides whether snapshot testing is viable at all:
how much does this canvas differ from itself between identical runs, compared
with the size of the defect you are trying to catch?

    ./diff-frames.py 'frames/unseeded-*.png' --signal-colour green

Prints the run-to-run noise floor and, if a signal colour is given, the size of
one marker of that colour — the ratio between them is the whole verdict.
"""
import sys
import glob
import argparse
import itertools
import statistics

try:
    from PIL import Image, ImageChops
except ImportError:
    sys.exit("needs Pillow:  pip3 install pillow")

# same buckets as scan() in lib.sh — keep them in step if you retune one
BUCKETS = {
    "green":     lambda r, g, b: g > 150 and r < 120 and b < 120,
    "red":       lambda r, g, b: r > 150 and g < 120 and b < 120,
    "orange":    lambda r, g, b: r > 150 and 90 < g < 190 and b < 90,
    "linkBlue":  lambda r, g, b: b > 140 and 90 < g < 200 and r < 90,
    "routeCyan": lambda r, g, b: g > 190 and b > 190 and r < 90,
}


def diff_pct(a, b, threshold):
    ia, ib = Image.open(a).convert("RGB"), Image.open(b).convert("RGB")
    if ia.size != ib.size:
        sys.exit(f"size mismatch: {a} {ia.size} vs {b} {ib.size}")
    d = ImageChops.difference(ia, ib)
    px = d.load()
    w, h = d.size
    n = sum(1 for y in range(h) for x in range(w) if sum(px[x, y]) > threshold)
    return 100.0 * n / (w * h)


def colour_share(path, name):
    test = BUCKETS[name]
    im = Image.open(path).convert("RGB")
    px = im.load()
    w, h = im.size
    n = sum(1 for y in range(h) for x in range(w) if test(*px[x, y]))
    return n, 100.0 * n / (w * h)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("pattern", help="glob for the captures, quoted")
    ap.add_argument("--signal-colour", choices=sorted(BUCKETS), default=None,
                    help="bucket that carries the signal, for a noise:signal ratio")
    ap.add_argument("--signal-count", type=int, default=50,
                    help="how many markers of that colour are present (default 50)")
    ap.add_argument("--threshold", type=int, default=12,
                    help="summed RGB delta above which a pixel counts as changed")
    ap.add_argument("--label", default=None)
    args = ap.parse_args()

    files = sorted(glob.glob(args.pattern))
    if len(files) < 2:
        sys.exit(f"need at least 2 captures, found {len(files)} for {args.pattern!r}")

    pairs = [diff_pct(a, b, args.threshold)
             for a, b in itertools.combinations(files, 2)]
    label = args.label or args.pattern

    print(f"{label}")
    print(f"  {len(files)} captures · {len(pairs)} pairs")
    print(f"  noise  min {min(pairs):6.3f}%   mean {statistics.mean(pairs):6.3f}%   max {max(pairs):6.3f}%")

    if max(pairs) == 0.0:
        print("  → byte-identical: deterministic, snapshot comparison is viable")

    if args.signal_colour:
        n, share = colour_share(files[0], args.signal_colour)
        one = share / args.signal_count if args.signal_count else share
        print(f"  signal all {args.signal_count} {args.signal_colour} markers = {n} px = {share:.3f}%")
        print(f"         one marker{'':17s}≈ {n // max(args.signal_count,1)} px = {one:.4f}%")
        if one > 0:
            ratio = statistics.mean(pairs) / one
            print(f"  ratio  noise is {ratio:.0f}× the signal", end="")
            print("  → no usable diff threshold exists" if ratio > 1 else "  → snapshot diffing can work")


if __name__ == "__main__":
    main()

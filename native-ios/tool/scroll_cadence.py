#!/usr/bin/env python3
"""Scroll cadence of a screen recording (NR-HITCH, #590).

Prints the vertical displacement of every frame against the previous one
and the number of hitches. Pure Python; ffmpeg decodes the video.

Displacement: each frame is scaled to WIDTH columns of 8-bit luminance; its
1-D profile (mean luminance per row) is matched against the previous frame's
for every shift within +-MAX_SHIFT rows; the best shift (least mean absolute
difference over at least MIN_OVERLAP rows) times the scale factor is the
displacement in source pixels.

Hitch (same definition as ScrollCadence in
Packages/TerminalUI/Tests/TerminalUIUIKitTests/LiveOutputScrollCadenceTests.swift):
a frame whose displacement is below 40 % of the mean of its four neighbours,
with a moving frame among the two before it, followed within two frames by
one above 160 % of the mean of its own neighbours. Held frames within two
frames of each other count as one hitch.

Stall (also a hitch): a run of at least two frames without motion inside a
fling (one stray frame between still frames does not end it), between
moving frames, where the speed after the run (the mean of the
two frames after it) is below the speed before it (the two frames before):
the deceleration went on while the screen stood still (NR-HITCH round 2).

Recordings are resampled to a constant FPS (default 60) before analysis:
`simctl io recordVideo` writes variable-rate frames (gaps 1.7-166 ms), and a
per-frame metric on those counts encoder timing, not the app.

Usage:
  scroll_cadence.py recording.mp4 [--fps N] [--crop-top F] [--crop-bottom F] [--width N]
  scroll_cadence.py frames.gray --raw WxH [--scale S]
Exit status 0; the last line is "hitches=N stalls=S frames=M" (N includes S).
"""

import argparse
import json
import subprocess
import sys

WIDTH = 225
MAX_SHIFT = 110
MIN_OVERLAP = 200
TIE = 0.25
LOW = 0.4
HIGH = 1.6


def neighbour_mean(values, index):
    return (values[index - 2] + values[index - 1] + values[index + 1] + values[index + 2]) / 4


def hitches(deltas, min_motion=0.0):
    """First held frame of each hitch (indices into `deltas`)."""
    values = [abs(v) for v in deltas]
    found = []
    inner = range(2, len(values) - 2)
    for index in inner:
        mean = neighbour_mean(values, index)
        if mean <= min_motion or values[index] >= LOW * mean:
            continue
        if max(values[index - 2], values[index - 1]) <= min_motion:
            continue
        follower = any(
            nxt in inner and values[nxt] > HIGH * neighbour_mean(values, nxt)
            for nxt in (index + 1, index + 2)
        )
        if not follower:
            continue
        if found and index - found[-1] <= 2:
            continue
        found.append(index)
    return found


def stalls(deltas, min_motion=0.0):
    """(first, last) frame index of each stall: >= 2 still frames inside a fling, slower after than before."""
    values = [abs(v) for v in deltas]
    found = []
    index = 2
    while index < len(values):
        if values[index] > min_motion:
            index += 1
            continue
        end = index
        while end < len(values):
            if values[end] <= min_motion:
                end += 1
            elif end + 1 < len(values) and values[end + 1] <= min_motion and end > index:
                end += 1  # one stray frame between still frames (encoder noise) does not end the run
            else:
                break
        run = end - index
        if run >= 2 and index >= 2 and end + 1 < len(values):
            before = (values[index - 2] + values[index - 1]) / 2
            after = (values[end] + values[end + 1]) / 2
            moving = min(values[index - 2], values[index - 1], values[end], values[end + 1]) > min_motion
            if moving and after < before:
                found.append((index, end - 1))
        index = end
    return found


def profiles(data, width, height):
    size = width * height
    count = len(data) // size
    result = []
    for i in range(count):
        frame = data[i * size:(i + 1) * size]
        result.append([sum(frame[r * width:(r + 1) * width]) / width for r in range(height)])
    return result


def best_shift(current, previous, max_shift=MAX_SHIFT, min_overlap=MIN_OVERLAP, expected=0, tie=TIE):
    """Rows the content moved from `previous` to `current` (positive = down).

    Terminal text is nearly periodic (one line height), so several shifts can
    match almost equally well; among those within `tie` of the best error the
    one closest to `expected` (the previous frame's shift) wins.
    """
    height = len(current)
    errors = {}
    overlap_floor = min(min_overlap, height // 2)
    for shift in range(-max_shift, max_shift + 1):
        lo = max(0, shift)
        hi = min(height, height + shift)
        if hi - lo < overlap_floor:
            continue
        total = 0.0
        for row in range(lo, hi):
            total += abs(previous[row - shift] - current[row])
        errors[shift] = total / (hi - lo)
    best_value = min(errors.values())
    limit = best_value * (1 + tie) + 0.5
    best = min((shift for shift, value in errors.items() if value <= limit),
               key=lambda shift: (abs(shift - expected), errors[shift]))
    return best, errors[best]


def displacements(frames, scale=1.0, max_shift=MAX_SHIFT):
    out = []
    expected = 0
    for i in range(1, len(frames)):
        shift, error = best_shift(frames[i], frames[i - 1], max_shift, expected=expected)
        expected = shift
        out.append((i, shift * scale, error))
    return out


def probe(path):
    raw = subprocess.run(
        ["ffprobe", "-v", "error", "-select_streams", "v:0", "-show_entries", "stream=width,height",
         "-of", "json", path], check=True, capture_output=True).stdout
    stream = json.loads(raw)["streams"][0]
    return stream["width"], stream["height"]


def decode(path, width, crop_top, crop_bottom, fps=60):
    src_w, src_h = probe(path)
    keep = 1.0 - crop_top - crop_bottom
    crop_h = int(src_h * keep) // 2 * 2
    top = int(src_h * crop_top)
    height = max(2, round(width * crop_h / src_w) // 2 * 2)
    vf = f"fps={fps},crop={src_w}:{crop_h}:0:{top},scale={width}:{height}:flags=area,format=gray"
    data = subprocess.run(
        ["ffmpeg", "-v", "error", "-i", path, "-vf", vf, "-f", "rawvideo", "-"],
        check=True, capture_output=True).stdout
    return data, width, height, crop_h / height


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("input")
    parser.add_argument("--raw", help="WxH: input is raw 8-bit gray frames of that size")
    parser.add_argument("--scale", type=float, default=1.0, help="source pixels per analysed row (--raw)")
    parser.add_argument("--width", type=int, default=WIDTH)
    parser.add_argument("--fps", type=int, default=60, help="constant frame rate the recording is resampled to")
    parser.add_argument("--crop-top", type=float, default=0.0, help="fraction of the height ignored at the top")
    parser.add_argument("--crop-bottom", type=float, default=0.0, help="fraction ignored at the bottom")
    parser.add_argument("--max-shift", type=int, default=MAX_SHIFT)
    parser.add_argument("--min-motion", type=float, default=0.0,
                        help="displacements at or below this (source px) count as not moving")
    args = parser.parse_args(argv)

    if args.raw:
        width, height = (int(v) for v in args.raw.lower().split("x"))
        with open(args.input, "rb") as handle:
            data = handle.read()
        scale = args.scale
    else:
        data, width, height, scale = decode(args.input, args.width, args.crop_top, args.crop_bottom, args.fps)

    frames = profiles(data, width, height)
    rows = displacements(frames, scale, args.max_shift)
    deltas = [d for _, d, _ in rows]
    found = hitches(deltas, args.min_motion)
    stalled = stalls(deltas, args.min_motion)
    in_stall = {i for first, last in stalled for i in range(first, last + 1)}
    starts = {first for first, _ in stalled}
    for i, (index, delta, error) in enumerate(rows):
        tag = " HITCH" if i in found else (" STALL" if i in starts else (" stalled" if i in in_stall else ""))
        print(f"{index} {delta:.1f} {error:.1f}{tag}")
    # A stall's held frames can also match the per-frame rule; count each event once.
    extra = [i for i in found if not any(first - 2 <= i <= last + 1 for first, last in stalled)]
    print(f"hitches={len(extra) + len(stalled)} stalls={len(stalled)} frames={len(frames)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())

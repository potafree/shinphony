#!/usr/bin/env python3
"""Per-fling summary of the app's Debug frame-gap log (NR-HITCH round 2).

Reads Library/Caches/frame-gaps.log written by AppFrameGapLog (`-ShinFrameGapLog`) and the mark files the B scene
writes (fling-N-begin / fling-N-returned, each holding a wall-clock time). For every fling it reports the largest
display-link gap and main run-loop pass in [begin, begin + window], when it began relative to the gesture start and
to the moment XCUITest's gesture call returned, and the stall stacks taken in that window.

Motion is the time from the fling's first touch to the last frame the terminal scroll view moved; the gate counts
display-link gaps inside it (a gap before the touch is XCUITest resolving the gesture, not scrolling). Per fling the
report also gives the input (touch duration, longest interval between touch events, how long the finger stayed
still before it lifted), the longest run of frames where the scroll view did not move while dragged or
decelerating, and with --frames (the app's `-ShinFrameTrace` os_log lines, `log show --style compact`) the longest
interval between frames the renderer presented during the motion.

With --cadence (scroll_cadence.py output) and the `recording-started` mark, the video's stalls are placed on the
same clock.

Usage: frame_gap_report.py <frame-gaps.log> <marks dir> [--frames frames.log] [--cadence cadence.txt]
                           [--window S] [--limit MS]
Last line: "max_gap_ms=<n> max_still_ms=<n> max_present_interval_ms=<n> limit_ms=<n> verdict=pass|fail": during
motion, the longest display-link gap, the longest run of frames the scroll view did not move, and the longest
interval between presented frames must all stay within the limit (the B criterion; the recording is supporting
evidence only, its clock is not reliable).
"""

import argparse
import os
import re
import sys

LINE = re.compile(r"^(gap|busy|stack|tick|start|touch|scroll) wall=([0-9.]+)(.*)$")


def parse_log(text):
    """[(kind, wall, fields, stack_lines)]"""
    events = []
    for raw in text.splitlines():
        if raw.startswith("  ") and events and events[-1][0] == "stack":
            events[-1][3].append(raw.strip())
            continue
        match = LINE.match(raw)
        if not match:
            continue
        fields = dict(part.split("=", 1) for part in match.group(3).split() if "=" in part)
        events.append((match.group(1), float(match.group(2)), fields, []))
    return events


def read_marks(directory):
    marks = {}
    for name in os.listdir(directory):
        try:
            with open(os.path.join(directory, name)) as handle:
                marks[name] = float(handle.read().strip())
        except ValueError:
            continue
    return marks


def interesting(frame):
    """Drop the sampler's own frames and the run loop plumbing from a backtrace line."""
    skip = ("_sigtramp", "frameGapSample", "AppFrameGapLog", "backtrace")
    return not any(word in frame for word in skip)


def presents(text):
    """Wall times of presented frames from `log show --style compact` lines of the frames trace."""
    stamps = []
    for raw in text.splitlines():
        if "frame seq=" not in raw:
            continue
        match = re.match(r"^(\d{4}-\d\d-\d\d) (\d\d):(\d\d):(\d\d\.\d+)([+-]\d{4})?", raw)
        if not match:
            continue
        import datetime
        day = datetime.datetime.strptime(match.group(1), "%Y-%m-%d")
        offset = match.group(5)
        # `log show --style compact` prints local time without an offset; other styles add one.
        zone = None if not offset else datetime.timezone(
            datetime.timedelta(hours=int(offset[:3]), minutes=int(offset[0] + offset[3:])))
        moment = day.replace(tzinfo=zone) + datetime.timedelta(
            hours=int(match.group(2)), minutes=int(match.group(3)), seconds=float(match.group(4)))
        stamps.append(moment.timestamp())
    return sorted(stamps)


def longest_interval(stamps):
    best = (0.0, stamps[0] if stamps else 0.0)
    for a, b in zip(stamps, stamps[1:]):
        if b - a > best[0]:
            best = (b - a, a)
    return best


def still_run(scrolls):
    """Longest run (ms, start, kind) of consecutive scroll frames with the same offset while dragged/decelerating."""
    best = (0.0, 0.0, "-")
    start = None
    for prev, cur in zip(scrolls, scrolls[1:]):
        same = abs(float(cur[2]["y"]) - float(prev[2]["y"])) < 0.01
        moving = cur[2].get("tracking") == "1" or cur[2].get("decel") == "1"
        if same and moving:
            if start is None:
                start = prev
            length = cur[1] - start[1]
            if length > best[0]:
                kind = "drag" if cur[2].get("tracking") == "1" else "deceleration"
                best = (length, start[1], kind)
        else:
            start = None
    return best


def video_stalls(text, fps=60.0):
    """(first frame, last frame) of each stall scroll_cadence.py marked (STALL then 'stalled' lines)."""
    runs = []
    for raw in text.splitlines():
        parts = raw.split()
        if len(parts) >= 4 and parts[3] == "STALL":
            runs.append([int(parts[0]), int(parts[0])])
        elif len(parts) >= 4 and parts[3] == "stalled" and runs:
            runs[-1][1] = int(parts[0])
    return [tuple(run) for run in runs]


def report(events, marks, window=2.5, limit=50.0, frames=None, stalls=None, fps=60.0):
    lines = []
    overall = 0.0
    still_worst = 0.0
    present_worst = 0.0
    fling = 1
    while f"fling-{fling}-begin" in marks:
        begin = marks[f"fling-{fling}-begin"]
        returned = marks.get(f"fling-{fling}-returned", begin)
        end_window = max(begin + window, returned)
        inside = [e for e in events if begin <= e[1] <= end_window]
        touches = [e for e in inside if e[0] == "touch"]
        scrolls = [e for e in inside if e[0] == "scroll"]
        first_touch = next((e[1] for e in touches if e[2].get("phase") == "began"), None)
        # Motion starts at the first frame the offset changed after the touch: before that the pan recognizer is
        # still deciding (touch slop) and there is nothing new to draw.
        after_touch = [e for e in scrolls if first_touch is None or e[1] >= first_touch]
        first_move = next((cur[1] for prev, cur in zip(after_touch, after_touch[1:])
                           if abs(float(cur[2]["y"]) - float(prev[2]["y"])) >= 0.01), None)
        motion_start = first_move if first_move is not None else (first_touch if first_touch is not None else begin)
        motion_end = max((e[1] for e in scrolls), default=end_window)
        def rel(t):
            return (t - begin) * 1000
        gaps = [(float(e[2].get("ms", 0)), e[1]) for e in inside if e[0] == "gap"]
        moving_gaps = [g for g in gaps if motion_start <= g[1] <= motion_end + 0.001]
        busy = [(float(e[2].get("ms", 0)), e[1]) for e in inside if e[0] == "busy"]
        stacks = [e for e in inside if e[0] == "stack"]
        top_gap = max(gaps, default=(0.0, begin))
        top_moving = max(moving_gaps, default=(0.0, motion_start))
        top_busy = max(busy, default=(0.0, begin))
        overall = max(overall, top_moving[0])
        lines.append(
            f"fling {fling}: gesture_call_ms={(returned - begin) * 1000:.0f} touch_at_ms="
            + (f"{rel(first_touch):.0f}" if first_touch is not None else "none")
            + f" motion_ms={rel(motion_start):.0f}-{rel(motion_end):.0f} max_gap_in_motion_ms={top_moving[0]:.1f} (at {rel(top_moving[1]):.0f} ms)"
            f" max_gap_any_ms={top_gap[0]:.1f} (at {rel(top_gap[1]):.0f} ms) max_busy_ms={top_busy[0]:.1f}"
            f" (at {rel(top_busy[1]):.0f} ms) stacks={len(stacks)}")
        if touches:
            times = [e[1] for e in touches]
            ended = next((e for e in touches if e[2].get("phase") in ("ended", "cancelled")), touches[-1])
            down = [e for e in touches if e[1] <= ended[1]]
            interval = longest_interval([e[1] for e in down])
            moves = [e for e in down if e[2].get("phase") == "moved"]
            last_move = moves[-1][1] if moves else times[0]
            for prev, cur in zip(moves, moves[1:]):
                if abs(float(cur[2]["y"]) - float(prev[2]["y"])) >= 0.5:
                    last_move = cur[1]
            lines.append(
                f"  input: touches={len(down)} down_ms={(ended[1] - times[0]) * 1000:.0f}"
                f" longest_touch_interval_ms={interval[0] * 1000:.0f} (at {rel(interval[1]):.0f} ms)"
                f" still_before_lift_ms={(ended[1] - last_move) * 1000:.0f}")
        run = still_run([e for e in scrolls if e[1] >= motion_start])
        still_worst = max(still_worst, run[0] * 1000)
        lines.append(f"  scroll view: frames={len(scrolls)} longest_still_ms={run[0] * 1000:.0f}"
                     f" (at {rel(run[1]) if run[0] else 0:.0f} ms, during {run[2]})")
        if frames is not None:
            shown = [t for t in frames if motion_start <= t <= motion_end]
            gap = longest_interval(shown)
            present_worst = max(present_worst, gap[0] * 1000)
            lines.append(f"  renderer: presented={len(shown)} longest_present_interval_ms={gap[0] * 1000:.0f}"
                         f" (at {rel(gap[1]) if shown else 0:.0f} ms)")
        if stalls is not None and "recording-started" in marks:
            zero = marks["recording-started"]
            for first, last in stalls:
                at = zero + first / fps
                if begin <= at <= end_window:
                    lines.append(f"  video stall: frames {first}-{last} ({(last - first + 1) * 1000 / fps:.0f} ms)"
                                 f" at {rel(at):.0f} ms (recorder clock, +-1 frame of start latency)")
        for stack in stacks[:2]:
            frames_shown = [f for f in stack[3] if interesting(f)][:14]
            lines.append(f"  stack at {rel(stack[1]):.0f} ms ({stack[2].get('after_ms', '?')} ms into the pass):")
            lines.extend(f"    {f}" for f in frames_shown)
        fling += 1
    worst = max(overall, still_worst, present_worst if frames is not None else 0.0)
    verdict = "pass" if worst <= limit else "fail"
    lines.append(f"max_gap_ms={overall:.1f} max_still_ms={still_worst:.0f} max_present_interval_ms="
                 + (f"{present_worst:.0f}" if frames is not None else "n/a")
                 + f" limit_ms={limit:.0f} verdict={verdict}")
    return lines


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("log")
    parser.add_argument("marks")
    parser.add_argument("--frames", help="frames trace exported with log show --style compact")
    parser.add_argument("--cadence", help="scroll_cadence.py output for the recording (needs the recording-started mark)")
    parser.add_argument("--window", type=float, default=2.5)
    parser.add_argument("--limit", type=float, default=50.0)
    args = parser.parse_args(argv)
    with open(args.log) as handle:
        events = parse_log(handle.read())
    frames = None
    if args.frames:
        with open(args.frames) as handle:
            frames = presents(handle.read())
    stalls = None
    if args.cadence:
        with open(args.cadence) as handle:
            stalls = video_stalls(handle.read())
    for line in report(events, read_marks(args.marks), args.window, args.limit, frames, stalls):
        print(line)
    return 0


if __name__ == "__main__":
    sys.exit(main())

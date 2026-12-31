#!/usr/bin/env python3
import json
import math
import pathlib


def lin(c):
    c = c / 255.0
    return c / 12.92 if c <= 0.04045 else ((c + 0.055) / 1.055) ** 2.4


def gam(c):
    return 12.92 * c if c <= 0.0031308 else 1.055 * (c ** (1.0 / 2.4)) - 0.055


def rgb_to_oklch(r, g, b):
    r, g, b = lin(r), lin(g), lin(b)
    l = 0.4122214708 * r + 0.5363325363 * g + 0.0514459929 * b
    m = 0.2119034982 * r + 0.6806995451 * g + 0.1073969566 * b
    s = 0.0883024619 * r + 0.2817188376 * g + 0.6299787005 * b
    l, m, s = l ** (1 / 3), m ** (1 / 3), s ** (1 / 3)
    L = 0.2104542553 * l + 0.7936177850 * m - 0.0040720468 * s
    A = 1.9779984951 * l - 2.4285922050 * m + 0.4505937099 * s
    B = 0.0259040371 * l + 0.7827717662 * m - 0.8086757660 * s
    return L, math.hypot(A, B), math.atan2(B, A)


def oklch_to_rgb(L, C, H):
    A, B = C * math.cos(H), C * math.sin(H)
    l = L + 0.3963377774 * A + 0.2158037573 * B
    m = L - 0.1055613458 * A - 0.0638541728 * B
    s = L - 0.0894841775 * A - 1.2914855480 * B
    l, m, s = l ** 3, m ** 3, s ** 3
    r = +4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s
    g = -1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s
    b = -0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s
    out = []
    for v in (r, g, b):
        v = min(1.0, max(0.0, gam(v)))
        out.append(round(v * 255))
    return out


def parse(h):
    h = h.lstrip("#")
    return [int(h[i:i + 2], 16) for i in (0, 2, 4)]


def derive(bg_hex, fg_hex, mode):
    L, C, H = rgb_to_oklch(*parse(bg_hex))
    if mode == "dark":
        frame_L, raised_L, alpha = L + 0.02, L + 0.045, 0.08
    else:
        frame_L, raised_L, alpha = L - 0.03, min(L + 0.015, 1.0), 0.12
    frame = "#%02x%02x%02x" % tuple(oklch_to_rgb(frame_L, C, H))
    raised = "#%02x%02x%02x" % tuple(oklch_to_rgb(max(0.0, raised_L), C, H))
    hairline = parse(fg_hex) + [alpha]
    return {"frame": frame, "raised": raised, "hairline": hairline}


ANSI_NAMES = ["black", "red", "green", "yellow", "blue", "magenta", "cyan", "white",
              "brightBlack", "brightRed", "brightGreen", "brightYellow",
              "brightBlue", "brightMagenta", "brightCyan", "brightWhite"]


def case(name, mode, bg, fg, cursor, ansi):
    colors = {"background": bg, "foreground": fg, "cursor": cursor,
              "selectionBackground": cursor, "bold": fg}
    colors.update(dict(zip(ANSI_NAMES, ansi)))
    inp = {"v": 1, "name": name, "mode": mode, "colors": colors}
    return {"name": name, "input": inp, "expected": derive(bg, fg, mode)}


CASES = [
    case("fixture-dark", "dark", "#101211", "#e4e8e5", "#80c69a",
         ["#171b18", "#e78284", "#a6d189", "#e5c890", "#8caaee", "#ca9ee6", "#81c8be", "#d8e2da",
          "#858d87", "#ea999c", "#b5df9b", "#f1d99b", "#a4bdf5", "#d7b5ef", "#99ded3", "#f4f7f4"]),
    case("fixture-dark-blue", "dark", "#0b1026", "#dbeafe", "#7dd3fc",
         ["#0f172a", "#f87171", "#4ade80", "#facc15", "#60a5fa", "#c084fc", "#22d3ee", "#e2e8f0",
          "#475569", "#fca5a5", "#86efac", "#fde047", "#93c5fd", "#d8b4fe", "#67e8f9", "#f8fafc"]),
    case("fixture-dark-warm", "dark", "#211a15", "#f5e9dc", "#fbbf24",
         ["#292524", "#fca5a5", "#fdba74", "#fcd34d", "#fca5a5", "#f0abfc", "#5eead4", "#fef3c7",
          "#57534e", "#fecaca", "#fed7aa", "#fde68a", "#fecaca", "#f5d0fe", "#99f6e4", "#fffbeb"]),
    case("fixture-light", "light", "#fdf6e3", "#4c6168", "#206889",
         ["#073642", "#dc322f", "#647500", "#916d00", "#268bd2", "#d33682", "#16877e", "#657b83",
          "#586e75", "#cb4b16", "#647500", "#916d00", "#267ca3", "#6c71c4", "#16877e", "#073642"]),
    case("fixture-light-white", "light", "#ffffff", "#24292f", "#0969da",
         ["#24292f", "#cf222e", "#116329", "#4d2d00", "#0969da", "#8250df", "#1b7c83", "#d0d7de",
          "#57606a", "#a40e26", "#1a7f37", "#9a6700", "#218bff", "#a475f9", "#3192aa", "#ffffff"]),
    case("fixture-light-sage", "light", "#e8f0e4", "#2f3e2e", "#15803d",
         ["#14532d", "#b91c1c", "#15803d", "#a16207", "#1d4ed8", "#a21caf", "#0f766e", "#365314",
          "#3f6212", "#dc2626", "#16a34a", "#ca8a04", "#2563eb", "#9333ea", "#14b8a6", "#ecfccb"]),
]


def main():
    out = pathlib.Path(__file__).with_name("moshi_fixture.json")
    payload = {"generator": "generate_moshi_fixture.py", "cases": CASES}
    out.write_text(json.dumps(payload, indent=2) + "\n")
    print("wrote %s (%d cases)" % (out, len(CASES)))


if __name__ == "__main__":
    main()

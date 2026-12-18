#!/usr/bin/env python3
"""Zero-dependency generator for crisp anti-aliased Agent2API fnOS icons.

Generates:
  - fpk/ICON.PNG (64x64)
  - fpk/ICON_256.PNG (256x256)
  - fpk/app/ui/images/icon_64.png (64x64)
  - fpk/app/ui/images/icon_256.png (256x256)
"""

from __future__ import annotations

import math
import struct
import zlib
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
FPK_DIR = ROOT / "fpk"


def _png_chunk(chunk_type: bytes, data: bytes) -> bytes:
    crc = zlib.crc32(chunk_type + data) & 0xFFFFFFFF
    return struct.pack(">I", len(data)) + chunk_type + data + struct.pack(">I", crc)


def write_rgba_png(path: Path, width: int, height: int, pixels: bytearray) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    raw = bytearray()
    stride = width * 4
    for y in range(height):
        raw.append(0)  # filter type None
        start = y * stride
        raw.extend(pixels[start : start + stride])

    ihdr = struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)
    idat = zlib.compress(bytes(raw), level=9)
    png = (
        b"\x89PNG\r\n\x1a\n"
        + _png_chunk(b"IHDR", ihdr)
        + _png_chunk(b"IDAT", idat)
        + _png_chunk(b"IEND", b"")
    )
    path.write_bytes(png)


def _clamp(v: float, lo: float = 0.0, hi: float = 1.0) -> float:
    return lo if v < lo else (hi if v > hi else v)


def _smoothstep(edge0: float, edge1: float, x: float) -> float:
    t = _clamp((x - edge0) / (edge1 - edge0))
    return t * t * (3.0 - 2.0 * t)


def _sd_rounded_box(px: float, py: float, bx: float, by: float, r: float) -> float:
    qx = abs(px) - bx + r
    qy = abs(py) - by + r
    outside = math.hypot(max(qx, 0.0), max(qy, 0.0))
    inside = min(max(qx, qy), 0.0)
    return outside + inside - r


def _sd_segment(px: float, py: float, ax: float, ay: float, bx: float, by: float) -> float:
    pax, pay = px - ax, py - ay
    bax, bay = bx - ax, by - ay
    denom = bax * bax + bay * bay
    h = _clamp((pax * bax + pay * bay) / denom) if denom > 1e-12 else 0.0
    return math.hypot(pax - bax * h, pay - bay * h)


def _blend(dst: tuple[float, float, float, float], src: tuple[float, float, float, float]) -> tuple[float, float, float, float]:
    sr, sg, sb, sa = src
    dr, dg, db, da = dst
    out_a = sa + da * (1.0 - sa)
    if out_a <= 1e-9:
        return (0.0, 0.0, 0.0, 0.0)
    out_r = (sr * sa + dr * da * (1.0 - sa)) / out_a
    out_g = (sg * sa + dg * da * (1.0 - sa)) / out_a
    out_b = (sb * sa + db * da * (1.0 - sa)) / out_a
    return (out_r, out_g, out_b, out_a)


def sample_icon(u: float, v: float) -> tuple[float, float, float, float]:
    """Evaluate icon RGBA in normalized coordinates u, v in [-1, 1]."""
    # Rounded squircle background card
    d_card = _sd_rounded_box(u, v, 0.90, 0.90, 0.28)
    aa = 0.014
    card_alpha = 1.0 - _smoothstep(-aa, aa, d_card)
    if card_alpha <= 1e-5:
        return (0.0, 0.0, 0.0, 0.0)

    # Rich deep-indigo to cyan-teal diagonal gradient
    t = _clamp((u + v + 1.8) / 3.6)
    bg_r = 0.08 + 0.06 * t
    bg_g = 0.11 + 0.34 * (t ** 1.15)
    bg_b = 0.28 + 0.44 * (1.0 - 0.35 * abs(t - 0.65))

    # Subtle top-left radial glow
    glow = math.exp(-((u + 0.38) ** 2 + (v + 0.42) ** 2) * 2.4) * 0.24
    bg_r = _clamp(bg_r + glow * 0.35)
    bg_g = _clamp(bg_g + glow * 0.72)
    bg_b = _clamp(bg_b + glow * 1.00)

    # Subtle inner border ring
    border_alpha = (1.0 - _smoothstep(0.0, 0.025, abs(d_card + 0.025))) * 0.24
    col = (bg_r, bg_g, bg_b, card_alpha)
    col = _blend(col, (0.65, 0.92, 1.0, border_alpha * card_alpha))

    # Motif: 3 left agent nodes routing into 1 unified API gateway hub on right
    nodes_left = [(-0.46, -0.34), (-0.52, 0.0), (-0.46, 0.34)]
    hub = (0.08, 0.0)
    api_out = (0.56, 0.0)

    # Connection beams (left nodes -> central hub -> unified API output)
    line_dist = 1e9
    for nx, ny in nodes_left:
        line_dist = min(line_dist, _sd_segment(u, v, nx, ny, hub[0], hub[1]))
    line_dist = min(line_dist, _sd_segment(u, v, hub[0], hub[1], api_out[0], api_out[1]))

    # Arrow head on right endpoint
    line_dist = min(line_dist, _sd_segment(u, v, api_out[0], api_out[1], api_out[0] - 0.14, -0.13))
    line_dist = min(line_dist, _sd_segment(u, v, api_out[0], api_out[1], api_out[0] - 0.14, 0.13))

    # Soft cyan glow around routing lines
    beam_glow = math.exp(-(line_dist * line_dist) / 0.008) * 0.35
    col = _blend(col, (0.20, 0.88, 1.0, beam_glow * card_alpha))

    # Crisp white-cyan routing strokes
    stroke_w = 0.044
    stroke_alpha = 1.0 - _smoothstep(stroke_w - aa, stroke_w + aa, line_dist)
    if stroke_alpha > 1e-4:
        col = _blend(col, (0.86, 0.97, 1.0, stroke_alpha * 0.95 * card_alpha))

    # Left agent circles
    for idx, (nx, ny) in enumerate(nodes_left):
        d = math.hypot(u - nx, v - ny)
        ring_a = 1.0 - _smoothstep(0.105 - aa, 0.105 + aa, d)
        if ring_a > 1e-4:
            tint = [(0.45, 0.72, 1.0), (0.30, 0.92, 0.90), (0.58, 0.65, 1.0)][idx]
            col = _blend(col, (tint[0], tint[1], tint[2], ring_a * card_alpha))
        core_a = 1.0 - _smoothstep(0.052 - aa, 0.052 + aa, d)
        if core_a > 1e-4:
            col = _blend(col, (1.0, 1.0, 1.0, core_a * card_alpha))

    # Central unified gateway hub (double ring + bright core)
    dh = math.hypot(u - hub[0], v - hub[1])
    hub_outer = 1.0 - _smoothstep(0.205 - aa, 0.205 + aa, dh)
    if hub_outer > 1e-4:
        col = _blend(col, (0.14, 0.84, 0.98, hub_outer * card_alpha))
    hub_mid = 1.0 - _smoothstep(0.145 - aa, 0.145 + aa, dh)
    if hub_mid > 1e-4:
        col = _blend(col, (0.07, 0.15, 0.34, hub_mid * card_alpha))
    hub_core = 1.0 - _smoothstep(0.082 - aa, 0.082 + aa, dh)
    if hub_core > 1e-4:
        col = _blend(col, (1.0, 1.0, 1.0, hub_core * card_alpha))

    return col


def render_icon(size: int, ssaa: int = 2) -> bytearray:
    pixels = bytearray(size * size * 4)
    inv_n = 1.0 / (ssaa * ssaa)
    for y in range(size):
        for x in range(size):
            r = g = b = a = 0.0
            for sy in range(ssaa):
                for sx in range(ssaa):
                    px = (x + (sx + 0.5) / ssaa) / size * 2.0 - 1.0
                    py = (y + (sy + 0.5) / ssaa) / size * 2.0 - 1.0
                    sr, sg, sb, sa = sample_icon(px, py)
                    # Accumulate premultiplied alpha for clean anti-aliasing
                    r += sr * sa
                    g += sg * sa
                    b += sb * sa
                    a += sa
            a *= inv_n
            if a > 1e-6:
                r = _clamp((r * inv_n) / a)
                g = _clamp((g * inv_n) / a)
                b = _clamp((b * inv_n) / a)
            else:
                r = g = b = 0.0
            offset = (y * size + x) * 4
            pixels[offset] = int(round(r * 255))
            pixels[offset + 1] = int(round(g * 255))
            pixels[offset + 2] = int(round(b * 255))
            pixels[offset + 3] = int(round(_clamp(a) * 255))
    return pixels


def main() -> None:
    print("Rendering 256x256 icon...")
    px256 = render_icon(256, ssaa=2)
    print("Rendering 64x64 icon...")
    px64 = render_icon(64, ssaa=3)

    targets = [
        (FPK_DIR / "ICON.PNG", 64, px64),
        (FPK_DIR / "ICON_256.PNG", 256, px256),
        (FPK_DIR / "app" / "ui" / "images" / "icon_64.png", 64, px64),
        (FPK_DIR / "app" / "ui" / "images" / "icon_256.png", 256, px256),
    ]
    for path, size, data in targets:
        write_rgba_png(path, size, size, data)
        print(f"  wrote {path.relative_to(ROOT)} ({size}x{size}, {path.stat().st_size} bytes)")


if __name__ == "__main__":
    main()

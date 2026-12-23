#!/usr/bin/env python3
"""Generates deterministic 1024x1024 Pulsr app icons (iOS Light, Dark, Tinted + watchOS)."""
import math
import struct
import zlib
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
SIZE = 1024


def write_png(path: Path, width: int, height: int, rgba_bytes: bytes) -> None:
    def chunk(chunk_type: bytes, data: bytes) -> bytes:
        body = chunk_type + data
        return struct.pack('>I', len(data)) + body + struct.pack('>I', zlib.crc32(body) & 0xFFFFFFFF)

    stride = width * 4
    raw = bytearray()
    for y in range(height):
        raw.append(0)
        start = y * stride
        raw.extend(rgba_bytes[start:start + stride])
    compressed = zlib.compress(bytes(raw), level=6)
    ihdr = struct.pack('>IIBBBBB', width, height, 8, 6, 0, 0, 0)
    png = b'\x89PNG\r\n\x1a\n' + chunk(b'IHDR', ihdr) + chunk(b'IDAT', compressed) + chunk(b'IEND', b'')
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_bytes(png)


def dist_segment(px: float, py: float, ax: float, ay: float, bx: float, by: float) -> float:
    dx, dy = bx - ax, by - ay
    denom = dx * dx + dy * dy
    if denom == 0.0:
        return math.hypot(px - ax, py - ay)
    t = max(0.0, min(1.0, ((px - ax) * dx + (py - ay) * dy) / denom))
    return math.hypot(px - (ax + t * dx), py - (ay + t * dy))


def smoothstep(edge0: float, edge1: float, x: float) -> float:
    t = max(0.0, min(1.0, (x - edge0) / (edge1 - edge0)))
    return t * t * (3.0 - 2.0 * t)


def render_icon(variant: str) -> bytes:
    """Renders a crisp, glowing crimson/cyan ECG-pulse + BLE signal icon."""
    # Normalized polyline points for the ECG pulse wave across the center
    ecg = [
        (0.14, 0.54),
        (0.32, 0.54),
        (0.38, 0.44),
        (0.43, 0.65),
        (0.50, 0.24),
        (0.57, 0.76),
        (0.63, 0.48),
        (0.69, 0.54),
        (0.86, 0.54),
    ]
    segments = [(ecg[i], ecg[i + 1]) for i in range(len(ecg) - 1)]

    buf = bytearray(SIZE * SIZE * 4)
    inv = 1.0 / SIZE
    idx = 0
    for py in range(SIZE):
        y = (py + 0.5) * inv
        dy_c = y - 0.5
        for px in range(SIZE):
            x = (px + 0.5) * inv
            dx_c = x - 0.5
            r = math.hypot(dx_c, dy_c)

            if variant == 'tinted':
                bg_r, bg_g, bg_b = 18.0, 20.0, 26.0
                glow_r, glow_g, glow_b = 215.0, 220.0, 232.0
                ring_r, ring_g, ring_b = 180.0, 188.0, 204.0
                line_r, line_g, line_b = 255.0, 255.0, 255.0
            elif variant == 'dark':
                bg_r, bg_g, bg_b = 9.0, 12.0, 19.0
                glow_r, glow_g, glow_b = 248.0, 48.0, 92.0
                ring_r, ring_g, ring_b = 56.0, 206.0, 245.0
                line_r, line_g, line_b = 255.0, 250.0, 252.0
            else:
                bg_r, bg_g, bg_b = 14.0, 18.0, 30.0
                glow_r, glow_g, glow_b = 250.0, 56.0, 96.0
                ring_r, ring_g, ring_b = 46.0, 214.0, 245.0
                line_r, line_g, line_b = 255.0, 252.0, 254.0

            # Subtle diagonal depth + radial crimson ambient glow
            grad = max(0.0, 1.0 - r * 1.65)
            amb = grad * grad * (0.42 if variant != 'tinted' else 0.22)
            cr = bg_r + (glow_r - bg_r) * amb + (1.0 - y) * 10.0
            cg = bg_g + (glow_g - bg_g) * amb * 0.45 + (1.0 - x) * 8.0
            cb = bg_b + (glow_b - bg_b) * amb * 0.55 + (1.0 - y) * 18.0

            # Concentric wireless pulse rings
            for radius, strength in ((0.27, 0.26), (0.365, 0.34), (0.445, 0.16)):
                ring_d = abs(r - radius)
                ring_a = (1.0 - smoothstep(0.004, 0.011, ring_d)) * strength
                if ring_a > 0.0:
                    cr = cr * (1.0 - ring_a) + ring_r * ring_a
                    cg = cg * (1.0 - ring_a) + ring_g * ring_a
                    cb = cb * (1.0 - ring_a) + ring_b * ring_a

            # Distance to ECG polyline
            d_min = 1.0
            for (ax, ay), (bx, by) in segments:
                d = dist_segment(x, y, ax, ay, bx, by)
                if d < d_min:
                    d_min = d

            # Soft outer neon glow around ECG pulse
            if d_min < 0.095:
                g_a = (1.0 - smoothstep(0.012, 0.095, d_min)) * 0.65
                cr = cr * (1.0 - g_a) + glow_r * g_a
                cg = cg * (1.0 - g_a) + glow_g * g_a
                cb = cb * (1.0 - g_a) + glow_b * g_a

            # Crisp bright core of ECG line
            if d_min < 0.028:
                core_a = 1.0 - smoothstep(0.017, 0.025, d_min)
                cr = cr * (1.0 - core_a) + line_r * core_a
                cg = cg * (1.0 - core_a) + line_g * core_a
                cb = cb * (1.0 - core_a) + line_b * core_a

            buf[idx] = max(0, min(255, int(cr)))
            buf[idx + 1] = max(0, min(255, int(cg)))
            buf[idx + 2] = max(0, min(255, int(cb)))
            buf[idx + 3] = 255
            idx += 4

    return bytes(buf)


def main() -> None:
    ios_dir = ROOT / 'Pulsr/Assets.xcassets/AppIcon.appiconset'
    watch_dir = ROOT / 'PulsrWatch/Assets.xcassets/AppIcon.appiconset'

    light = render_icon('light')
    dark = render_icon('dark')
    tinted = render_icon('tinted')

    write_png(ios_dir / 'AppIcon.png', SIZE, SIZE, light)
    write_png(ios_dir / 'AppIcon-Dark.png', SIZE, SIZE, dark)
    write_png(ios_dir / 'AppIcon-Tinted.png', SIZE, SIZE, tinted)
    write_png(watch_dir / 'AppIcon.png', SIZE, SIZE, light)
    print('Generated Pulsr iOS and watchOS app icons (1024x1024).')


if __name__ == '__main__':
    main()

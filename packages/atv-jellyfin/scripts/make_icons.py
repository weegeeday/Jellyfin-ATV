#!/usr/bin/env python3
import os, struct, sys, zlib

def write_png(path, w, h, rgba_fn):
    raw = bytearray()
    for y in range(h):
        raw.append(0)
        for x in range(w):
            r, g, b, a = rgba_fn(x, y, w, h)
            raw.extend((r, g, b, a))

    def chunk(tag, data):
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xffffffff)

    ihdr = struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0)
    png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(bytes(raw), 6)) + chunk(b"IEND", b"")
    with open(path, "wb") as f:
        f.write(png)

def jf_tile(x, y, w, h):
    # Jellyfin purple (#AA5CC3) to blue (#00A4DC) diagonal gradient with white play triangle
    t = (x / float(w) * 0.65) + (y / float(h) * 0.35)
    r = int(170 * (1 - t) + 0 * t)
    g = int(92 * (1 - t) + 164 * t)
    b = int(195 * (1 - t) + 220 * t)

    # Subtle dark vignette near edges
    nx = (x - w * 0.5) / (w * 0.5)
    ny = (y - h * 0.5) / (h * 0.5)
    d2 = nx * nx + ny * ny
    shade = max(0.62, 1.0 - 0.25 * d2)
    r, g, b = int(r * shade), int(g * shade), int(b * shade)

    # Centered geometric play triangle
    cx, cy = w * 0.5, h * 0.5
    rad = min(w, h) * 0.28
    px, py = (x - cx) / rad, (y - cy) / rad
    # Triangle vertices: (-0.65, -0.85), (-0.65, +0.85), (+0.95, 0.0)
    if -0.65 <= px <= 0.95:
        max_y = 0.85 * (0.95 - px) / 1.60
        if abs(py) <= max_y:
            return (255, 255, 255, 255)
    return (r, g, b, 255)

out_dir = sys.argv[1]
os.makedirs(out_dir, exist_ok=True)
write_png(os.path.join(out_dir, "AppIcon.png"), 256, 152, jf_tile)
write_png(os.path.join(out_dir, "AppIcon@720.png"), 256, 152, jf_tile)
write_png(os.path.join(out_dir, "TopRowIcon.png"), 256, 152, jf_tile)
write_png(os.path.join(out_dir, "TopShelf.png"), 320, 190, jf_tile)
print("Generated Jellyfin appliance icons in", out_dir)

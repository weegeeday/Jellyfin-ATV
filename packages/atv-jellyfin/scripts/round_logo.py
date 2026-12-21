#!/usr/bin/env python3
"""Scale lgoo.png cleanly and apply Apple TV rounded-tile corners + subtle rim."""
import math, os, struct, subprocess, sys, zlib

def read_png_rgba(path):
    with open(path, "rb") as f:
        data = f.read()
    pos = 8
    w = h = 0
    idat = bytearray()
    while pos < len(data):
        length = struct.unpack(">I", data[pos:pos+4])[0]
        ctype = data[pos+4:pos+8]
        chunk = data[pos+8:pos+8+length]
        pos += 12 + length
        if ctype == b"IHDR":
            w, h, bit_depth, color_type = struct.unpack(">IIBB", chunk[:10])
            assert bit_depth == 8 and color_type == 6, f"Expected 8-bit RGBA, got {bit_depth}/{color_type}"
        elif ctype == b"IDAT":
            idat.extend(chunk)
        elif ctype == b"IEND":
            break
    raw = zlib.decompress(bytes(idat))
    stride = w * 4
    out = bytearray(h * stride)
    for y in range(h):
        ftype = raw[y * (stride + 1)]
        row = raw[y * (stride + 1) + 1 : (y + 1) * (stride + 1)]
        for x in range(stride):
            val = row[x]
            a = out[y * stride + x - 4] if x >= 4 else 0
            b = out[(y - 1) * stride + x] if y > 0 else 0
            c = out[(y - 1) * stride + x - 4] if (x >= 4 and y > 0) else 0
            if ftype == 1:
                val = (val + a) & 0xff
            elif ftype == 2:
                val = (val + b) & 0xff
            elif ftype == 3:
                val = (val + ((a + b) >> 1)) & 0xff
            elif ftype == 4:
                p = a + b - c
                pa, pb, pc = abs(p - a), abs(p - b), abs(p - c)
                pr = a if (pa <= pb and pa <= pc) else (b if pb <= pc else c)
                val = (val + pr) & 0xff
            out[y * stride + x] = val
    return w, h, out

def write_png_rgba(path, w, h, pixels):
    raw = bytearray()
    stride = w * 4
    for y in range(h):
        raw.append(0)
        raw.extend(pixels[y * stride : (y + 1) * stride])
    def chunk(tag, data):
        return struct.pack(">I", len(data)) + tag + data + struct.pack(">I", zlib.crc32(tag + data) & 0xffffffff)
    ihdr = struct.pack(">IIBBBBB", w, h, 8, 6, 0, 0, 0)
    png = b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", zlib.compress(bytes(raw), 6)) + chunk(b"IEND", b"")
    with open(path, "wb") as f:
        f.write(png)

def apply_rounded_rect(w, h, pixels, radius):
    # Signed distance to rounded rectangle for smooth anti-aliased edges + subtle top bevel
    hx, hy = w / 2.0, h / 2.0
    bx, by = hx - radius, hy - radius
    for y in range(h):
        py = y + 0.5 - hy
        for x in range(w):
            px = x + 0.5 - hx
            qx = abs(px) - bx
            qy = abs(py) - by
            dx = max(qx, 0.0)
            dy = max(qy, 0.0)
            dist = math.hypot(dx, dy) + min(max(qx, qy), 0.0) - radius
            idx = (y * w + x) * 4
            # Anti-aliased alpha coverage
            if dist >= 0.75:
                pixels[idx + 3] = 0
            elif dist > -0.75:
                cov = (0.75 - dist) / 1.5
                pixels[idx + 3] = int(pixels[idx + 3] * max(0.0, min(1.0, cov)))
            # Subtle inner 1.5px glass rim matching Apple TV tiles
            elif dist > -2.0:
                blend = 0.22 if py < 0 else 0.10
                pixels[idx]     = min(255, int(pixels[idx]     * (1 - blend) + 255 * blend))
                pixels[idx + 1] = min(255, int(pixels[idx + 1] * (1 - blend) + 255 * blend))
                pixels[idx + 2] = min(255, int(pixels[idx + 2] * (1 - blend) + 255 * blend))

def make_tile(src, dst, w, h, pad_x, pad_y, radius):
    tmp = dst + ".tmp.png"
    inner_w, inner_h = w - pad_x * 2, h - pad_y * 2
    vf = f"scale={inner_w}:{inner_h}:force_original_aspect_ratio=decrease:flags=lanczos,pad={w}:{h}:(ow-iw)/2:(oh-ih)/2:color=#000B25,format=rgba"
    subprocess.check_call(["ffmpeg", "-hide_banner", "-loglevel", "error", "-y", "-i", src, "-vf", vf, tmp])
    rw, rh, pix = read_png_rgba(tmp)
    os.remove(tmp)
    apply_rounded_rect(rw, rh, pix, radius)
    write_png_rgba(dst, rw, rh, pix)

if __name__ == "__main__":
    src = sys.argv[1]
    out_dir = sys.argv[2]
    os.makedirs(out_dir, exist_ok=True)
    app_icon = os.path.join(out_dir, "AppIcon.png")
    make_tile(src, app_icon, 256, 152, 16, 14, 18.0)
    for name in ("AppIcon@720.png", "TopRowIcon.png"):
        with open(app_icon, "rb") as fin, open(os.path.join(out_dir, name), "wb") as fout:
            fout.write(fin.read())
    make_tile(src, os.path.join(out_dir, "TopShelf.png"), 320, 190, 20, 18, 22.0)
    print("Generated rounded Jellyfin icons in", out_dir)

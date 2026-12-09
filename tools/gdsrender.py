"""Render the GDS as PNG: a die photograph plus zoomed detail views.

Pure Python. The GDSII reader is gdsread.py; the rasteriser is PIL's
own ImageDraw, which is C and fast. Nothing here needs KLayout.

THE TWO THINGS THAT MAKE THIS FAST ENOUGH

  1. Level of detail. The die has 502,000 cell instances. At a full-die
     view a standard cell is one or two pixels across, so drawing its
     30 polygons individually is wasted work. An instance that projects
     to less than LOD_PX pixels is drawn as a single flat patch and its
     subtree is never visited. At full-die scale that collapses almost
     the whole hierarchy into a few hundred thousand cheap rectangles.

  2. PIL for the fill. A pure-Python scanfill over 83,000 polygons runs
     for hours. ImageDraw.polygon is C and runs in seconds.

Each layer is drawn into its own mask and composited with alpha, so the
upper metal reads on top of the diffusion it covers -- the way a real
die photograph reads.
"""

import os
import sys
import time

import numpy as np
from PIL import Image, ImageDraw

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from gdsread import read_gds        # noqa: E402

# The IHP SG13CMOS5L layer map and colours, taken from the PDK's own
# KLayout layer-properties file (tt-pdk-root/.../sg13cmos5l.lyp), so a
# reader who knows the PDK recognises the layers at a glance.
LAYERS = {
    (31, 0):   ("NWell",         "#268c6b", 0.42),
    (1, 0):    ("Activ",         "#00ff00", 0.50),
    (5, 0):    ("GatPoly",       "#bf4026", 0.60),
    (6, 0):    ("Cont",          "#00ffff", 0.55),
    (8, 0):    ("Metal1",        "#39bfff", 0.62),
    (8, 2):    ("Metal1.pin",    "#39bfff", 0.62),
    (10, 0):   ("Metal2",        "#ccccd9", 0.58),
    (14, 0):   ("Via1",          "#9aa0a6", 0.72),
    (30, 0):   ("Metal3",        "#d80000", 0.62),
    (19, 0):   ("Via2",          "#9aa0a6", 0.72),
    (50, 0):   ("Metal4",        "#93e837", 0.62),
    (50, 2):   ("Metal4.pin",    "#93e837", 0.62),
    (29, 0):   ("Via3",          "#9aa0a6", 0.72),
    (126, 0):  ("TopMetal1",     "#ffe6bf", 0.72),
    (126, 2):  ("TopMetal1.pin", "#ffe6bf", 0.72),
    (49, 0):   ("Via4",          "#9aa0a6", 0.72),
    (66, 0):   ("Via5",          "#9aa0a6", 0.72),
    (125, 0):  ("Pad",           "#d9d9d9", 0.75),
    (99, 31):  ("Passiv",        "#8a8a3a", 0.45),
    (189, 4):  ("Text",          "#ffffff", 0.55),
}

# Paint order: diffusion at the bottom, upper metal on top. This is the
# order a die photograph reads in.
#
# TWO LAYERS ARE DELIBERATELY ABSENT.
#
#   189/4  "Text" is not text geometry. The PDK cell library puts a
#          filled rectangle covering the WHOLE of each cell's bounding
#          box on this layer, as an anchor for the cell's name. Painting
#          it covers the die with one flat wall of white -- the first
#          render came out completely blank for exactly this reason.
#
#   8/2, 50/2, 126/2  the ".pin" layers are copies of the drawing layers
#          for the LVS deck. They add nothing to a picture and would
#          double-paint on top of their own metal.
PAINT_ORDER = [
    (31, 0), (1, 0), (5, 0), (6, 0),
    (8, 0), (10, 0), (14, 0),
    (30, 0), (19, 0), (50, 0), (29, 0),
    (126, 0), (49, 0), (66, 0),
    (125, 0), (99, 31),
]

LOD_PX = 2.0        # instances smaller than this become one flat patch


def _rgb(h):
    h = h.lstrip("#")
    return tuple(int(h[i:i + 2], 16) for i in (0, 2, 4))


def render(cells, top_name, out_png, win, px_w, px_h, bg=(10, 10, 14)):
    """Flatten and rasterise one window of the layout."""
    t0 = time.time()
    x0, y0, x1, y1 = win
    sx = px_w / float(x1 - x0)
    sy = px_h / float(y1 - y0)

    base = Image.new("RGBA", (px_w, px_h), bg + (255,))

    top = cells[top_name]
    counts = {}

    # Walk the hierarchy once, collecting shape tuples already in pixel
    # space, grouped by layer. Depth-first with an explicit stack.
    per_layer = {}

    def px(x, y):
        return ((x - x0) * sx, px_h - (y - y0) * sy)

    stack = [(top, 0, 0)]
    guard = 0
    while stack:
        cell, dx, dy = stack.pop()
        guard += 1
        if guard > 6_000_000:
            break
        for e in cell.elements:
            k = e[0]
            if k == "b":
                _, layer, dt, pts = e
                key = (layer, dt)
                if key not in LAYERS:
                    continue
                xs = pts[0::2]; ys = pts[1::2]
                ax = min(xs) + dx; bx = max(xs) + dx
                ay = min(ys) + dy; by = max(ys) + dy
                if bx < x0 or ax > x1 or by < y0 or ay > y1:
                    continue
                pw = (bx - ax) * sx; ph = (by - ay) * sy
                if pw < 0.35 and ph < 0.35:
                    continue                       # sub-pixel: skip
                buf = per_layer.setdefault(key, [])
                if len(pts) == 10 and _is_rect(pts):
                    p0 = px(ax, by); p1 = px(bx, ay)
                    buf.append(("r", p0[0], p0[1], p1[0], p1[1]))
                elif len(pts) == 8:
                    p0 = px(ax, by); p1 = px(bx, ay)
                    buf.append(("r", p0[0], p0[1], p1[0], p1[1]))
                else:
                    buf.append(("p", [px(a, b) for a, b in
                                      zip(pts[0::2], pts[1::2])]))
            elif k == "p":
                _, layer, dt, width, pts = e
                key = (layer, dt)
                if key not in LAYERS:
                    continue
                wpx = max(0.7, (width or 0) * sx)
                buf = per_layer.setdefault(key, [])
                for i in range(0, len(pts) - 2, 2):
                    ax = pts[i] + dx; ay = pts[i + 1] + dy
                    bx = pts[i + 2] + dx; by = pts[i + 3] + dy
                    if max(ax, bx) < x0 or min(ax, bx) > x1:
                        continue
                    if max(ay, by) < y0 or min(ay, by) > y1:
                        continue
                    pa = px(ax, ay); pb = px(bx, by)
                    h = wpx / 2.0
                    buf.append(("r", min(pa[0], pb[0]) - h, min(pa[1], pb[1]) - h,
                                max(pa[0], pb[0]) + h, max(pa[1], pb[1]) + h))
            elif k == "s":
                _, sname, ox, oy = e
                sub = cells.get(sname)
                if sub is None or sub.bbox is None:
                    continue
                sb = sub.bbox
                ax = sb[0] + dx + ox; ay = sb[1] + dy + oy
                bx = sb[2] + dx + ox; by = sb[3] + dy + oy
                if bx < x0 or ax > x1 or by < y0 or ay > y1:
                    continue
                if (bx - ax) * sx < LOD_PX or (by - ay) * sy < LOD_PX:
                    # Too small to resolve: one flat patch, no recursion.
                    counts["lod"] = counts.get("lod", 0) + 1
                    p0 = px(ax, by); p1 = px(bx, ay)
                    per_layer.setdefault((8, 0), []).append(
                        ("r", p0[0], p0[1], p1[0], p1[1]))
                    continue
                counts["recurse"] = counts.get("recurse", 0) + 1
                stack.append((sub, dx + ox, dy + oy))
            elif k == "a":
                _, sname, pts, colrow = e
                sub = cells.get(sname)
                if sub is None or sub.bbox is None or len(pts) < 6:
                    continue
                cols, rows = colrow or (1, 1)
                cols = max(1, cols); rows = max(1, rows)
                ax, ay = pts[0], pts[1]
                bx, by = pts[2], pts[3]
                cx, cy = pts[4], pts[5]
                for r in range(rows):
                    for c in range(cols):
                        ox = ax + int((bx - ax) * c / cols) + int((cx - ax) * r / rows)
                        oy = ay + int((by - ay) * c / cols) + int((cy - ay) * r / rows)
                        stack.append((sub, dx + ox, dy + oy))

    for key in PAINT_ORDER:
        shapes = per_layer.get(key)
        if not shapes:
            continue
        name, col, alpha = LAYERS[key]
        mask = Image.new("L", (px_w, px_h), 0)
        d = ImageDraw.Draw(mask)
        for s in shapes:
            if s[0] == "r":
                _, a, b, c, e2 = s
                d.rectangle([a, b, c, e2], fill=255)
            else:
                d.polygon(s[1], fill=255)
        # OPAQUE, not translucent.
        #
        # Compositing every layer at ~0.5 alpha turned the die into a
        # pink-grey wash: by the time five metal layers had been laid
        # over the diffusion, nothing was identifiable. A die
        # photograph is opaque -- the top layer covers what is under
        # it -- so each layer is painted solid and simply overwrites.
        rgba = Image.new("RGBA", (px_w, px_h), _rgb(col) + (255,))
        base = Image.composite(rgba, base, mask)

    out = Image.new("RGB", (px_w, px_h), bg)
    out.paste(base.convert("RGB"))
    out.save(out_png)
    print(f"  {out_png}  {px_w}x{px_h}  {time.time()-t0:.1f}s  "
          f"lod={counts.get('lod',0)} recurse={counts.get('recurse',0)}")
    return out


def _is_rect(pts):
    """True if the polygon is an axis-aligned rectangle."""
    xs = set(pts[0::2]); ys = set(pts[1::2])
    return len(xs) == 2 and len(ys) == 2


def main():
    gds = sys.argv[1]
    outdir = sys.argv[2] if len(sys.argv) > 2 else "docs/img"
    os.makedirs(outdir, exist_ok=True)

    print("reading", gds)
    t0 = time.time()
    cells = read_gds(gds)
    print(f"  {len(cells)} cells in {time.time()-t0:.1f}s")

    top = "tt_um_jane_street"
    bb = cells[top].bbox
    die_w = bb[2] - bb[0]
    die_h = bb[3] - bb[1]
    print(f"  die {die_w} x {die_h} dbu")

    render(cells, top, os.path.join(outdir, "die-full.png"), bb, 1600, 660)


if __name__ == "__main__":
    main()

"""Build the chip visualisation set for the repo.

Produces, under docs/img/:

    die-full.png          the whole die, every layer
    die-metal.png         the whole die, routing layers only -- reads as
                          the power grid and the signal routing
    die-zoom-<n>.png      detail windows at increasing magnification
    layers.png            one panel per layer, the same window each
    legend.png            the layer key

The point is that a reader can see the chip is real and see WHAT is in
it, without installing KLayout.
"""

import os
import sys
import time

import numpy as np
from PIL import Image, ImageDraw, ImageFont

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from gdsread import read_gds                      # noqa: E402
import gdsrender as R                             # noqa: E402

# The container has no /usr/share/fonts; the CAD suite ships DejaVu.
_FD = "/home/node/.jaisiu/workspace/.fpga-sim/oss-cad-suite/share/fonts/truetype/dejavu"
FONT_REG  = os.path.join(_FD, "DejaVuSans.ttf")
FONT_BOLD = os.path.join(_FD, "DejaVuSans-Bold.ttf")

# Where the streamed-out GDS lives. It is a release asset, not part of
# the repository, so the path is a parameter.
GDS = (sys.argv[1] if len(sys.argv) > 1
       else "/home/node/.jaisiu/workspace/release/"
            "tt_um_jane_street/gds/tt_um_jane_street.gds")
OUT = (sys.argv[2] if len(sys.argv) > 2 else "docs/img")

# Routing-only, in paint order, for the metal view.
METAL = [(8, 0), (10, 0), (14, 0), (30, 0), (19, 0),
         (50, 0), (29, 0), (126, 0), (49, 0), (66, 0)]


def render_with_order(cells, top, path, win, w, h, order, lod=1.2):
    saved = R.PAINT_ORDER
    R.PAINT_ORDER = order
    try:
        return R.render(cells, top, path, win, w, h)
    finally:
        R.PAINT_ORDER = saved


def panel(out, title, sub=None):
    """Add a printed caption under an image."""
    pad_top, pad_bot = 8, (34 if sub else 26)
    W, H = out.size
    canvas = Image.new("RGB", (W, H + pad_top + pad_bot), (16, 16, 20))
    canvas.paste(out, (0, pad_top))
    d = ImageDraw.Draw(canvas)
    try:
        f1 = ImageFont.truetype(
            FONT_BOLD, 15)
        f2 = ImageFont.truetype(
            FONT_REG, 12)
    except Exception:
        f1 = f2 = ImageFont.load_default()
    d.text((10, pad_top + H + 4), title, fill=(235, 235, 240), font=f1)
    if sub:
        d.text((10, pad_top + H + 20), sub, fill=(150, 155, 165), font=f2)
    return canvas


def legend(width=980):
    rows = [(k, v) for k, v in R.LAYERS.items()]
    rows.sort(key=lambda kv: R.PAINT_ORDER.index(kv[0])
              if kv[0] in R.PAINT_ORDER else 99)
    rh = 26
    img = Image.new("RGB", (width, 26 + rh * len(rows)), (16, 16, 20))
    d = ImageDraw.Draw(img)
    try:
        f = ImageFont.truetype(
            FONT_REG, 13)
        fb = ImageFont.truetype(
            FONT_BOLD, 14)
    except Exception:
        f = fb = ImageFont.load_default()
    d.text((12, 8), "IHP SG13CMOS5L layers (numbers from the PDK)",
           fill=(240, 240, 245), font=fb)
    y = 30
    for key, (name, col, alpha) in rows:
        d.rectangle([12, y + 4, 40, y + 18], fill=R._rgb(col))
        d.text((52, y + 4), f"{name}", fill=(230, 230, 235), font=f)
        d.text((230, y + 4), f"GDS {key[0]}/{key[1]}",
               fill=(140, 145, 155), font=f)
        y += rh
    return img


def main():
    os.makedirs(OUT, exist_ok=True)
    print("reading", GDS)
    t0 = time.time()
    cells = read_gds(GDS)
    top = "tt_um_jane_street"
    bb = cells[top].bbox
    print(f"  {len(cells)} cells, die {bb[2]-bb[0]} x {bb[3]-bb[1]} dbu, "
          f"{time.time()-t0:.1f}s")

    # ── the whole die, all layers ────────────────────────────────
    img = R.render(cells, top, os.path.join(OUT, "die-full.png"),
                   bb, 2400, 990)
    panel(img, "Jane Street Protocol Emulator — full die",
          "IHP SG13CMOS5L, 1724.16 x 710.64 µm, 8x4 Tiny Tapeout tiles. "
          "All layers, flattened from the GDS.").save(
        os.path.join(OUT, "die-full.png"))

    # ── routing only: the power grid and the signal mesh ─────────
    img = render_with_order(cells, top, os.path.join(OUT, "die-metal.png"),
                            bb, 2400, 990, METAL)
    panel(img, "The same die, routing layers only",
          "Metal1, Metal2, Metal3, Metal4, TopMetal1. The horizontal "
          "bands are the power grid; the fine mesh is signal routing."
          ).save(os.path.join(OUT, "die-metal.png"))

    # ── detail windows ──────────────────────────────────────────
    # The engine bank sits in the left half; the pads ring the edges.
    cx = bb[0] + (bb[2] - bb[0]) // 2
    cy = bb[1] + (bb[3] - bb[1]) // 2
    zooms = [
        ("zoom-1", 0.22, 700, 520,
         "Detail — 22% of the die",
         "Standard-cell rows, the power straps between them, and the "
         "metal stack above."),
        ("zoom-2", 0.07, 700, 520,
         "Detail — 7% of the die",
         "Individual standard cells are now resolvable: gate, diffusion "
         "and contact on each."),
        ("zoom-3", 0.015, 700, 520,
         "Detail — 1.5% of the die",
         "A single standard-cell cluster. The coloured geometry is the "
         "actual silicon: Activ, GatPoly, Cont, Metal1."),
    ]
    for name, frac, w, h, title, sub in zooms:
        zx = int((bb[2] - bb[0]) * frac)
        zy = int(zx * h / w)
        win = (cx - zx // 2, cy - zy // 2, cx + zx // 2, cy + zy // 2)
        img = render_with_order(cells, top, os.path.join(OUT, f"{name}.png"),
                                win, w, h, R.PAINT_ORDER, lod=0.8)
        panel(img, title, sub).save(os.path.join(OUT, f"{name}.png"))

    # ── one panel per layer, the same window ────────────────────
    frac = 0.05
    zx = int((bb[2] - bb[0]) * frac)
    zy = int(zx * 520 / 700)
    win = (cx - zx // 2, cy - zy // 2, cx + zx // 2, cy + zy // 2)
    # Only the layers that carry visible structure in a small window.
    # The via layers are real, but a via is a scattering of tiny
    # squares and a panel of one reads as an empty box -- which
    # suggests the layer is missing when it is not.
    keys = [(31, 0), (1, 0), (5, 0), (6, 0),
            (8, 0), (10, 0), (30, 0), (50, 0), (126, 0)]
    tiles = []
    for k in keys:
        p = os.path.join(OUT, f"_layer.png")
        render_with_order(cells, top, p, win, 520, 386, [k], lod=0.8)
        t = Image.open(p).convert("RGB")
        name = R.LAYERS[k][0]
        d = ImageDraw.Draw(t)
        try:
            f = ImageFont.truetype(
                FONT_BOLD, 15)
        except Exception:
            f = ImageFont.load_default()
        d.text((8, 6), name, fill=(255, 255, 255), font=f)
        tiles.append(t)
    cols = 3
    rows = (len(tiles) + cols - 1) // cols
    tw, th = tiles[0].size
    sheet = Image.new("RGB", (cols * tw, rows * th), (16, 16, 20))
    for i, t in enumerate(tiles):
        sheet.paste(t, ((i % cols) * tw, (i // cols) * th))
    panel(sheet, "Layer by layer, same window",
          "Each panel is one GDS layer of the same 5%-of-die window, so "
          "the stack can be read layer by layer.").save(
        os.path.join(OUT, "layers.png"))
    os.remove(os.path.join(OUT, "_layer.png"))

    legend().save(os.path.join(OUT, "legend.png"))
    print("done")


if __name__ == "__main__":
    main()

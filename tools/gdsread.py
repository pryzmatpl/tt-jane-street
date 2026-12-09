"""A minimal GDSII reader, enough to inventory and render a die.

GDSII is a stream of records: a 2-byte length, then a 1-byte record
type and a 1-byte data type, then the payload. That is the whole
format. This reads the records that carry geometry (BOUNDARY, PATH,
SREF, AREF) and the cell structure around them.
"""

import struct
from collections import defaultdict

# The record types this cares about.
HEADER, BGNLIB, LIBNAME, UNITS = 0x00, 0x01, 0x02, 0x03
BGNSTR, STRNAME, ENDSTR, ENDLIB = 0x05, 0x06, 0x07, 0x04
BOUNDARY, PATH, SREF, AREF, TEXT, NODE, BOX = 0x08, 0x09, 0x0A, 0x0B, 0x0C, 0x15, 0x2D
LAYER, DATATYPE, XY, WIDTH, SNAME, COLROW, ENDEL = 0x0D, 0x0E, 0x10, 0x0F, 0x12, 0x13, 0x11


class Cell:
    __slots__ = ("name", "elements", "bbox")

    def __init__(self, name):
        self.name = name
        self.elements = []      # (kind, payload)
        self.bbox = None        # (x0, y0, x1, y1) in database units


def read_gds(path, max_cells=None):
    cells = {}
    cur = None
    layer = datatype = 0
    xy = None
    width = 0
    sname = None
    colrow = None
    pending = None

    with open(path, "rb") as f:
        buf = f.read()

    i, n = 0, len(buf)
    while i + 4 <= n:
        (rlen,) = struct.unpack_from(">H", buf, i)
        if rlen < 4:
            break
        rtype, dtype = buf[i + 2], buf[i + 3]
        payload = buf[i + 4: i + rlen]
        i += rlen

        if rtype == BGNSTR:
            cur = None
            pending = "__bgnstr__"
        elif rtype == STRNAME:
            name = payload.rstrip(b"\x00").decode("ascii", "replace")
            cur = Cell(name)
            cells[name] = cur
            pending = None
        elif rtype == ENDSTR:
            cur = None
        elif rtype == ENDLIB:
            break
        elif rtype == LAYER:
            (layer,) = struct.unpack(">h", payload[:2])
        elif rtype == DATATYPE:
            (datatype,) = struct.unpack(">h", payload[:2])
        elif rtype == WIDTH:
            (width,) = struct.unpack(">l", payload[:4])
        elif rtype == SNAME:
            sname = payload.rstrip(b"\x00").decode("ascii", "replace")
        elif rtype == COLROW:
            colrow = struct.unpack(">hh", payload[:4])
        elif rtype == XY:
            cnt = len(payload) // 8
            xy = list(struct.unpack(">%dl" % (cnt * 2), payload))
        elif rtype == BOUNDARY:
            layer = datatype = 0; xy = None; pending = "boundary"
        elif rtype == PATH:
            layer = datatype = 0; xy = None; width = 0; pending = "path"
        elif rtype == BOX:
            layer = datatype = 0; xy = None; pending = "boundary"
        elif rtype == SREF:
            xy = None; sname = None; pending = "sref"
        elif rtype == AREF:
            xy = None; sname = None; colrow = None; pending = "aref"
        elif rtype == ENDEL:
            if cur is not None and xy is not None:
                if pending == "boundary":
                    cur.elements.append(("b", layer, datatype, xy))
                elif pending == "path":
                    cur.elements.append(("p", layer, datatype, width, xy))
                elif pending == "sref" and sname:
                    cur.elements.append(("s", sname, xy[0], xy[1]))
                elif pending == "aref" and sname:
                    cur.elements.append(("a", sname, xy, colrow))
            xy = None; sname = None; colrow = None; pending = None

    # A cell's bounding box, for the renderer's level-of-detail test.
    for c in cells.values():
        xs, ys = [], []
        for e in c.elements:
            if e[0] in ("b", "p"):
                pts = e[-1]
                xs.extend(pts[0::2]); ys.extend(pts[1::2])
        if xs:
            c.bbox = (min(xs), min(ys), max(xs), max(ys))
    return cells


def resolve_bboxes(cells, seen=None, depth=0):
    """Give every cell a bounding box that includes its subcells."""
    seen = seen or {}
    if depth > 64:
        return
    for c in cells.values():
        if c.bbox is not None and c.name in seen:
            continue
        x0 = y0 = None
        x1 = y1 = None
        rects = []
        for e in c.elements:
            if e[0] in ("b", "p"):
                pts = e[-1]
                rects.append((min(pts[0::2]), min(pts[1::2]),
                              max(pts[0::2]), max(pts[1::2])))
            elif e[0] == "s":
                sub = cells.get(e[1])
                sb = seen.get(e[1]) or sub.bbox if sub else None
                if sb:
                    rects.append((sb[0] + e[2], sb[1] + e[3],
                                  sb[2] + e[2], sb[3] + e[3]))
            elif e[0] == "a":
                sub = cells.get(e[1])
                sb = sub.bbox if sub else None
                pts = e[2]; (cols, rows) = e[3] or (1, 1)
                if sb and len(pts) >= 6:
                    x0a, y0a = pts[0], pts[1]
                    x1a, y1a = pts[2], pts[3]
                    xs = [x0a + sb[0], x0a + sb[2]]
                    ys = [y0a + sb[1], y0a + sb[3]]
                    xs2 = [x1a + sb[0], x1a + sb[2]]
                    ys2 = [y1a + sb[1], y1a + sb[3]]
                    rects.append((min(xs + xs2), min(ys + ys2),
                                  max(xs + xs2), max(ys + ys2)))
        if rects:
            x0 = min(r[0] for r in rects); y0 = min(r[1] for r in rects)
            x1 = max(r[2] for r in rects); y1 = max(r[3] for r in rects)
            c.bbox = (x0, y0, x1, y1)
        seen[c.name] = c.bbox


if __name__ == "__main__":
    import sys
    cells = read_gds(sys.argv[1])
    print("cells:", len(cells))
    for c in list(cells.values())[:5]:
        print("  ", c.name, len(c.elements))
    layers = defaultdict(int)
    kinds = defaultdict(int)
    for c in cells.values():
        for e in c.elements:
            kinds[e[0]] += 1
            if e[0] in ("b", "p"):
                layers[(e[1], e[2])] += 1
    print("element kinds:", dict(kinds))
    print("layers (layer, datatype) -> shapes:")
    for k, v in sorted(layers.items()):
        print("   ", k, v)

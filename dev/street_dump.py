# -*- coding: utf-8 -*-
"""临城街区 ASCII 快照（street-fight 自检用）：看清边界 / 后巷 / 街块的实际形状。

用法: python dev/street_dump.py assets/maps/presets/临城街区_large.json [x0 y0 x1 y1]
图例: '#' 建筑占格、'=' 墙段、'.' 空地、'S' 出生点所在格、'?' 未覆盖
"""
import json
import math
import sys

CELL = 4.0
WALL_T = 0.3
FOOTPRINTS = {
    "house_8x4": (2, 1), "house_8x8": (2, 2), "house_3story": (2, 2),
    "house_awning": (2, 1), "roof_awning": (2, 1), "container": (2, 1),
    "bus_wreck": (2, 1),
}


def footprint(tid, rot):
    fp = FOOTPRINTS.get(tid, (1, 1))
    return (fp[1], fp[0]) if rot % 2 == 1 else fp


def main(argv):
    with open(argv[1], encoding="utf-8") as fh:
        d = json.load(fh)
    cols, rows = int(d["cols"]), int(d["rows"])
    cell = float(d.get("cell", CELL))
    width, depth = cols * cell, rows * cell
    ox, oz = -width * 0.5, -depth * 0.5
    grid = [["." for _ in range(cols)] for _ in range(rows)]

    def cell_at(x, z):
        return (min(cols - 1, max(0, int((x - ox) // cell))),
                min(rows - 1, max(0, int((z - oz) // cell))))

    for t in d.get("tiles", []):
        tid, rot = t["id"], int(t.get("rot", 0))
        if not (tid.startswith("house_") or tid in FOOTPRINTS):
            continue
        gx, gy = int(t["x"]), int(t["y"])
        w, dd = footprint(tid, rot)
        for i in range(w):
            for j in range(dd):
                if 0 <= gx + i < cols and 0 <= gy + j < rows:
                    grid[gy + j][gx + i] = "#"
    for e in d.get("fine", []):
        if e.get("kind") != "wall":
            continue
        length = float(e["len"])
        along_x = int(e["rot"]) % 2 == 0
        steps = max(1, int(math.ceil(length / cell)))
        for i in range(steps):
            off = -length * 0.5 + (i + 0.5) * length / steps
            gx, gy = cell_at(e["x"] + off, e["z"]) if along_x else cell_at(e["x"], e["z"] + off)
            grid[gy][gx] = "="
    spawn = d.get("player_spawn")
    if spawn:
        if isinstance(spawn, dict):
            wx, wz = float(spawn["x"]), float(spawn["z"])
        else:
            wx, wz = float(spawn[0]), float(spawn[2])
        sx, sy = cell_at(wx, wz)
        grid[sy][sx] = "S"

    args = argv[2:]
    if len(args) >= 4:
        x0, y0, x1, y1 = (int(v) for v in args[:4])
    else:
        x0, y0, x1, y1 = 0, 0, cols - 1, rows - 1
    x0, y0 = max(0, x0), max(0, y0)
    x1, y1 = min(cols - 1, x1), min(rows - 1, y1)
    print("   " + "".join(str((x // 10) % 10) for x in range(x0, x1 + 1)))
    print("   " + "".join(str(x % 10) for x in range(x0, x1 + 1)))
    for gy in range(y0, y1 + 1):
        print("%2d " % gy + "".join(grid[gy][gx] for gx in range(x0, x1 + 1)))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))

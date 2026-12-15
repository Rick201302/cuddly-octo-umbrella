# -*- coding: utf-8 -*-
"""临城街区统计（street-fight 自检用，不属于游戏运行时代码）。

口径：
- 占格：瓦片建筑按 footprint 标占格；精细墙段按 4 m 一段切格（与 gen_presets 的
  _wall_cells / _reachable_cells 完全一致）。
- 不可达开放格：从玩家出生格 (cols//2, rows-1) 做四邻 BFS，走不到的空格数量。
- 通视：把所有建筑占地与墙段栅格化成 0.5 m 的遮挡栅格（墙厚按 0.3 m），
  在每个可达开放格的格心、0.9 m 高度上，朝 16 个方向每 0.5 m 步进到第一处遮挡，
  取该点的最大通视距离。统计全图最大值、≥60 m 与 ≥40 m 的格心占比。
  门窗洞口按遮挡处理（不计视线穿透），所以数值偏保守。
"""
import json
import math
import sys

CELL = 4.0
FOOTPRINTS = {
    "house_8x4": (2, 1), "house_8x8": (2, 2), "house_3story": (2, 2),
    "house_awning": (2, 1), "roof_awning": (2, 1), "container": (2, 1),
    "bus_wreck": (2, 1),
}
RASTER = 0.5
WALL_T = 0.3


def footprint(tid, rot):
    fp = FOOTPRINTS.get(tid, (1, 1))
    return (fp[1], fp[0]) if rot % 2 == 1 else fp


def load(path):
    with open(path, encoding="utf-8") as f:
        return json.load(f)


def analyze(d):
    cols, rows = int(d["cols"]), int(d["rows"])
    cell = float(d.get("cell", CELL))
    width, depth = cols * cell, rows * cell
    ox, oz = -width * 0.5, -depth * 0.5

    def world(gx, gy):
        return ((gx + 0.5) * cell + ox, (gy + 0.5) * cell + oz)

    def cell_at(x, z):
        return (min(cols - 1, max(0, int((x - ox) // cell))),
                min(rows - 1, max(0, int((z - oz) // cell))))

    taken = {}
    for t in d.get("tiles", []):
        tid, rot = t["id"], int(t.get("rot", 0))
        if tid not in FOOTPRINTS and not tid.startswith("house_") and tid != "container" \
                and tid != "bus_wreck":
            continue
        gx, gy = int(t["x"]), int(t["y"])
        w, dd = footprint(tid, rot)
        for i in range(w):
            for j in range(dd):
                taken[(gx + i, gy + j)] = tid

    wall_cells = set()
    wall_rects = []
    for e in d.get("fine", []):
        if e.get("kind") != "wall":
            continue
        length = float(e["len"])
        along_x = int(e["rot"]) % 2 == 0
        steps = max(1, int(math.ceil(length / cell)))
        for i in range(steps):
            off = -length * 0.5 + (i + 0.5) * length / steps
            if along_x:
                wall_cells.add(cell_at(e["x"] + off, e["z"]))
            else:
                wall_cells.add(cell_at(e["x"], e["z"] + off))
        if along_x:
            wall_rects.append((e["x"] - length * 0.5, e["z"] - WALL_T * 0.5,
                               e["x"] + length * 0.5, e["z"] + WALL_T * 0.5))
        else:
            wall_rects.append((e["x"] - WALL_T * 0.5, e["z"] - length * 0.5,
                               e["x"] + WALL_T * 0.5, e["z"] + length * 0.5))

    blocked = set(taken) | wall_cells
    start = (cols // 2, rows - 1)
    seen = {start}
    stack = [start]
    while stack:
        gx, gy = stack.pop()
        for nx, ny in ((gx + 1, gy), (gx - 1, gy), (gx, gy + 1), (gx, gy - 1)):
            if not (0 <= nx < cols and 0 <= ny < rows):
                continue
            if (nx, ny) in seen or (nx, ny) in blocked:
                continue
            seen.add((nx, ny))
            stack.append((nx, ny))
    open_cells = [(gx, gy) for gy in range(rows) for gx in range(cols)
                  if (gx, gy) not in blocked]
    unreach = [c for c in open_cells if c not in seen]

    # 遮挡栅格：建筑占地按整格、墙段按矩形细化
    gw, gh = int(math.ceil(width / RASTER)), int(math.ceil(depth / RASTER))
    raster = bytearray(gw * gh)

    def mark(x0, z0, x1, z1):
        i0 = max(0, int((x0 - ox) // RASTER))
        i1 = min(gw - 1, int((x1 - ox) // RASTER))
        j0 = max(0, int((z0 - oz) // RASTER))
        j1 = min(gh - 1, int((z1 - oz) // RASTER))
        for j in range(j0, j1 + 1):
            row = j * gw
            for i in range(i0, i1 + 1):
                raster[row + i] = 1

    for (gx, gy), _tid in taken.items():
        mark(ox + gx * cell, oz + gy * cell, ox + (gx + 1) * cell, oz + (gy + 1) * cell)
    for r in wall_rects:
        mark(r[0], r[1], r[2], r[3])

    def is_blocked(x, z):
        i = int((x - ox) // RASTER)
        j = int((z - oz) // RASTER)
        if i < 0 or j < 0 or i >= gw or j >= gh:
            return True
        return raster[j * gw + i] == 1

    dirs = [(math.cos(math.radians(a)), math.sin(math.radians(a)))
            for a in range(0, 360, 22)]
    best = 0.0
    per_point = []
    start_blocked = 0
    for (gx, gy) in seen:
        cx, cz = world(gx, gy)
        if is_blocked(cx, cz):
            start_blocked += 1
            continue
        far = 0.0
        for dx, dz in dirs:
            dist = 0.0
            while dist < width + depth:
                dist += RASTER
                if is_blocked(cx + dx * dist, cz + dz * dist):
                    break
            far = max(far, dist - RASTER)
        per_point.append(far)
        best = max(best, far)

    n = len(per_point)
    over60 = sum(1 for v in per_point if v >= 60.0)
    over40 = sum(1 for v in per_point if v >= 40.0)
    return {
        "cols": cols, "rows": rows, "cell": cell,
        "size": (width, depth),
        "tiles": len(d.get("tiles", [])), "fine": len(d.get("fine", [])),
        "buildings": len(taken), "walls": len(wall_rects),
        "open_cells": len(open_cells), "unreachable": len(unreach),
        "reach_pct": 100.0 * len(seen) / max(1, len(open_cells)),
        "sight_max": round(best, 1),
        "sight_ge60_pct": round(100.0 * over60 / max(1, n), 1),
        "sight_ge40_pct": round(100.0 * over40 / max(1, n), 1),
        "samples": n, "sample_blocked": start_blocked,
    }


def main(argv):
    for path in argv[1:]:
        a = analyze(load(path))
        print("%-34s %dx%d(%.0fx%.0fm) tiles=%d fine=%d buildings=%d(建面格) walls=%d "
              "开放格=%d 不可达=%d 可达=%.1f%% 最长通视=%.1fm ≥60m=%.1f%% ≥40m=%.1f%% 采样=%d(遮挡%d)" % (
                  path.split("/")[-1], a["cols"], a["rows"], a["size"][0], a["size"][1],
                  a["tiles"], a["fine"], a["buildings"], a["walls"],
                  a["open_cells"], a["unreachable"], a["reach_pct"],
                  a["sight_max"], a["sight_ge60_pct"], a["sight_ge40_pct"],
                  a["samples"], a["sample_blocked"]))


if __name__ == "__main__":
    main(sys.argv)

def worst_lines(d, top=6):
    """打印最长的几条通视线：起点格、格心世界坐标、方向角度、长度。"""
    cols, rows = int(d["cols"]), int(d["rows"])
    cell = float(d.get("cell", CELL))
    width, depth = cols * cell, rows * cell
    ox, oz = -width * 0.5, -depth * 0.5
    taken = {}
    for t in d.get("tiles", []):
        tid, rot = t["id"], int(t.get("rot", 0))
        gx, gy = int(t["x"]), int(t["y"])
        w, dd = footprint(tid, rot)
        if tid.startswith("ground_") or tid in ("road_line",) or tid.startswith("marking"):
            continue
        for i in range(w):
            for j in range(dd):
                taken[(gx + i, gy + j)] = tid
    wall_rects = []
    for e in d.get("fine", []):
        if e.get("kind") != "wall":
            continue
        length = float(e["len"])
        if int(e["rot"]) % 2 == 0:
            wall_rects.append((e["x"] - length * 0.5, e["z"] - WALL_T * 0.5,
                               e["x"] + length * 0.5, e["z"] + WALL_T * 0.5))
        else:
            wall_rects.append((e["x"] - WALL_T * 0.5, e["z"] - length * 0.5,
                               e["x"] + WALL_T * 0.5, e["z"] + length * 0.5))
    gw, gh = int(math.ceil(width / RASTER)), int(math.ceil(depth / RASTER))
    raster = bytearray(gw * gh)
    def mark(x0, z0, x1, z1):
        i0 = max(0, int((x0 - ox) // RASTER)); i1 = min(gw - 1, int((x1 - ox) // RASTER))
        j0 = max(0, int((z0 - oz) // RASTER)); j1 = min(gh - 1, int((z1 - oz) // RASTER))
        for j in range(j0, j1 + 1):
            row = j * gw
            for i in range(i0, i1 + 1):
                raster[row + i] = 1
    for (gx, gy) in taken:
        mark(ox + gx * cell, oz + gy * cell, ox + (gx + 1) * cell, oz + (gy + 1) * cell)
    for r in wall_rects:
        mark(r[0], r[1], r[2], r[3])
    def is_blocked(x, z):
        i = int((x - ox) // RASTER); j = int((z - oz) // RASTER)
        if i < 0 or j < 0 or i >= gw or j >= gh:
            return True
        return raster[j * gw + i] == 1
    out = []
    for gy in range(rows):
        for gx in range(cols):
            if (gx, gy) in taken:
                continue
            cx, cz = (gx + 0.5) * cell + ox, (gy + 0.5) * cell + oz
            if is_blocked(cx, cz):
                continue
            for deg in range(0, 360, 11):
                a = math.radians(deg)
                dx, dz = math.cos(a), math.sin(a)
                dist = 0.0
                while dist < width + depth:
                    dist += RASTER
                    if is_blocked(cx + dx * dist, cz + dz * dist):
                        break
                out.append((dist - RASTER, gx, gy, deg))
    out.sort(reverse=True)
    seen = []
    for ln, gx, gy, deg in out:
        if any(abs(gx - s[1]) <= 2 and abs(gy - s[2]) <= 2 for s in seen):
            continue
        seen.append((ln, gx, gy, deg))
        print("  最长通视 %.1f m  起点格=(%d,%d)  角度=%d°" % (ln, gx, gy, deg))
        if len(seen) >= top:
            break

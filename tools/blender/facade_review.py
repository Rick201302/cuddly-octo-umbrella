#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""立面套件合同自检（纯标准库，可直接 python 运行）.

用法:  python tools/blender/facade_review.py [assets/maps/models/facade]

背景: 运行时 scripts/game/tile_kit.gd 的 open_window() 在墙上开洞并调用
_window_glass() 生成可破坏的透明玻璃与可开合窗扇，然后把 _facade_window()
的 GLB 叠在洞口外周。因此 window_surround / shop_front 两个 GLB 只负责
洞口外周的框、线脚、窗台、招牌等固定装饰，不得再带不透明玻璃或固定窗扇，
否则会挡住运行时真玻璃、窗扇也打不开。

检查项:
  1. 14 个契约 GLB 齐全、GLB 结构可解析、三角面有效（面积 > 0）。
  2. 所有材质名以 facade_ 开头（运行时 _model_material 据此保留 GLB 材质）。
  3. window_surround / shop_front 不含任何名字带 glass 的材质，且没有任何顶点
     落进应由运行时填玻璃的留空矩形内（洞口外沿内侧 0.5 mm 容差）:
       window_surround: |x| < 0.60, |y| < 0.75
       shop_front:      |x| < 0.86, 0.51 < y < 1.96
  4. 外形包络在契约范围内（不改变摆放/尺寸/碰撞假设）。
返回码 0 = 全部通过。"""
import json, math, os, struct, sys

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))
DEFAULT_DIR = os.path.join(ROOT, "assets", "maps", "models", "facade")

EXPECTED = [
    "window_surround", "door_surround", "shop_front", "band_4m", "cornice_4m",
    "balcony", "ac_unit", "signboard", "awning", "fire_escape", "downpipe",
    "roof_tank", "wall_panel_4x3", "wall_panel_8x3",
]
# (min_w, max_w), (min_h, max_h), (min_d, max_d)  —— 单位米，x 宽 / y 高 / z 出墙深
BOUNDS = {
    "window_surround": ((1.70, 1.85), (1.95, 2.20), (0.20, 0.35)),
    "door_surround":   ((1.80, 1.95), (2.40, 2.50), (0.30, 0.40)),
    "shop_front":      ((2.39, 2.41), (2.39, 2.41), (0.25, 0.40)),
    "band_4m":         ((3.99, 4.01), (0.16, 0.20), (0.08, 0.15)),
    "cornice_4m":      ((3.99, 4.01), (0.26, 0.30), (0.18, 0.25)),
    "balcony":         ((1.75, 1.85), (1.25, 1.35), (0.30, 0.55)),
    "ac_unit":         ((0.70, 0.74), (0.50, 0.56), (0.30, 0.40)),
    "signboard":       ((1.55, 1.65), (0.36, 0.43), (0.08, 0.16)),
    "awning":          ((2.10, 2.25), (0.65, 0.75), (0.80, 0.95)),
    "fire_escape":     ((1.19, 1.21), (2.95, 3.01), (0.70, 0.82)),
    "downpipe":        ((0.26, 0.33), (2.95, 3.01), (0.26, 0.33)),
    "roof_tank":       ((1.05, 1.21), (1.38, 1.41), (0.90, 1.00)),
    "wall_panel_4x3":  ((3.99, 4.01), (2.99, 3.01), (0.10, 0.13)),
    "wall_panel_8x3":  ((7.99, 8.01), (2.99, 3.01), (0.10, 0.13)),
}
# 运行时真玻璃留空矩形: (x_min, y_min, x_max, y_max)
CLEAR_RECT = {
    "window_surround": (-0.60, -0.75, 0.60, 0.75),
    "shop_front": (-0.86, 0.51, 0.86, 1.96),
}
COMP = {
    "SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4,
    "MAT2": 4, "MAT3": 9, "MAT4": 16,
}
CT = {5120: ("b", 1), 5121: ("B", 1), 5122: ("h", 2), 5123: ("H", 2),
      5125: ("I", 4), 5126: ("f", 4)}


def load_glb(path):
    data = open(path, "rb").read()
    magic, ver, total = struct.unpack_from("<4sII", data, 0)
    if magic != b"glTF" or ver != 2:
        raise ValueError("not a glTF 2 binary")
    off, js, binchunk = 12, None, b""
    while off + 8 <= total:
        clen, ctype = struct.unpack_from("<I4s", data, off)
        chunk = data[off + 8: off + 8 + clen]
        if ctype == b"JSON": js = json.loads(chunk.decode("utf-8"))
        elif ctype == b"BIN\x00": binchunk = chunk
        off += 8 + clen
    if js is None: raise ValueError("missing JSON chunk")
    return js, binchunk


def read_accessor(js, binchunk, idx):
    acc = js["accessors"][idx]
    bv = js["bufferViews"][acc["bufferView"]]
    fmt, esz = CT[acc["componentType"]]
    n = COMP[acc["type"]]
    stride = bv.get("byteStride") or esz * n
    base = bv.get("byteOffset", 0) + acc.get("byteOffset", 0)
    out = []
    for i in range(acc["count"]):
        out.append(struct.unpack_from("<" + fmt * n, binchunk, base + i * stride))
    return out


def node_local(node):
    if "matrix" in node:
        m = node["matrix"]
        return [[m[c * 4 + r] for c in range(4)] for r in range(4)]
    t = node.get("translation", [0, 0, 0])
    q = node.get("rotation", [0, 0, 0, 1])
    s = node.get("scale", [1, 1, 1])
    x, y, z, w = q
    r = [[1 - 2 * (y * y + z * z), 2 * (x * y - z * w), 2 * (x * z + y * w)],
         [2 * (x * y + z * w), 1 - 2 * (x * x + z * z), 2 * (y * z - x * w)],
         [2 * (x * z - y * w), 2 * (y * z + x * w), 1 - 2 * (x * x + y * y)]]
    return [[r[0][0] * s[0], r[0][1] * s[1], r[0][2] * s[2], t[0]],
            [r[1][0] * s[0], r[1][1] * s[1], r[1][2] * s[2], t[1]],
            [r[2][0] * s[0], r[2][1] * s[1], r[2][2] * s[2], t[2]],
            [0, 0, 0, 1]]


def mat_mul(a, b):
    return [[sum(a[r][k] * b[k][c] for k in range(4)) for c in range(4)] for r in range(4)]


def xform(m, p):
    return tuple(m[r][0] * p[0] + m[r][1] * p[1] + m[r][2] * p[2] + m[r][3] for r in range(3))


def check_one(name, path):
    errs = []
    js, binchunk = load_glb(path)
    mats = [m.get("name", "") for m in js.get("materials", [])]
    for m in mats:
        if not m.startswith("facade_"): errs.append("material without facade_ prefix: %r" % m)
    if any("glass" in m for m in mats): errs.append("glass-like material: %r" % mats)
    nodes = js.get("nodes", [])
    scenes = js.get("scenes", [{}])
    roots = scenes[js.get("scene", 0)].get("nodes", list(range(len(nodes))))
    verts, tris = [], 0
    prims = 0

    def walk(ni, parent):
        nonlocal tris, prims
        nd = nodes[ni]
        wm = mat_mul(parent, node_local(nd))
        if "mesh" in nd:
            mesh = js["meshes"][nd["mesh"]]
            for pr in mesh["primitives"]:
                prims += 1
                attr = pr["attributes"]
                if "material" not in pr: errs.append("primitive without material")
                pos = [xform(wm, p) for p in read_accessor(js, binchunk, attr["POSITION"])]
                if "indices" in pr:
                    ind = [i[0] for i in read_accessor(js, binchunk, pr["indices"])]
                else:
                    ind = list(range(len(pos)))
                if len(ind) % 3: errs.append("non-triangle index count")
                tris += len(ind) // 3
                for i in range(0, len(ind) - 2, 3):
                    a, b, c = pos[ind[i]], pos[ind[i + 1]], pos[ind[i + 2]]
                    ux, uy, uz = b[0] - a[0], b[1] - a[1], b[2] - a[2]
                    vx, vy, vz = c[0] - a[0], c[1] - a[1], c[2] - a[2]
                    cx, cy, cz = uy * vz - uz * vy, uz * vx - ux * vz, ux * vy - uy * vx
                    if 0.5 * math.sqrt(cx * cx + cy * cy + cz * cz) < 1e-15:   # 与 tools/check_glb.py EPS_AREA 一致
                        errs.append("zero-area triangle (prim %d tri %d)" % (prims, i // 3))
                        break
                verts.extend(pos)
        for ch in nd.get("children", []): walk(ch, wm)

    for r in roots: walk(r, [[1, 0, 0, 0], [0, 1, 0, 0], [0, 0, 1, 0], [0, 0, 0, 1]])
    if tris == 0: errs.append("no triangles")
    xs = [p[0] for p in verts]; ys = [p[1] for p in verts]; zs = [p[2] for p in verts]
    w, h, d = max(xs) - min(xs), max(ys) - min(ys), max(zs) - min(zs)
    bw, bh, bd = BOUNDS[name]
    for got, (lo, hi), tag in ((w, bw, "width x"), (h, bh, "height y"), (d, bd, "depth z")):
        if not (lo <= got <= hi):
            errs.append("%s %.3f outside [%.2f, %.2f]" % (tag, got, lo, hi))
    if name in CLEAR_RECT:
        x0, y0, x1, y1 = CLEAR_RECT[name]
        eps = 5e-4
        bad = 0
        for x, y, z in verts:
            if x0 + eps < x < x1 - eps and y0 + eps < y < y1 - eps: bad += 1
        if bad: errs.append("%d vertices inside runtime glass opening" % bad)
    return dict(name=name, tris=tris, prims=prims, mats=len(mats), bytes=os.path.getsize(path),
                w=w, h=h, d=d, minz=min(zs), maxz=max(zs), errs=errs)


def main():
    glb_dir = os.path.abspath(sys.argv[1]) if len(sys.argv) > 1 else DEFAULT_DIR
    if not os.path.isdir(glb_dir):
        print("not a directory:", glb_dir); return 2
    present = {f[:-4] for f in os.listdir(glb_dir) if f.endswith(".glb")}
    errs = []
    for extra in sorted(present - set(EXPECTED)):
        errs.append("unexpected glb in facade dir: %s.glb" % extra)
    ok = 0
    for name in EXPECTED:
        path = os.path.join(glb_dir, name + ".glb")
        if not os.path.isfile(path):
            print("MISSING", name); errs.append("missing " + name); continue
        try:
            r = check_one(name, path)
        except Exception as exc:
            print("ERROR", name, repr(exc)); errs.append("%s: %r" % (name, exc)); continue
        status = "PASS" if not r["errs"] else "FAIL"
        if not r["errs"]: ok += 1
        print("%s %-16s tris=%-5d prims=%-2d mats=%-2d %6.1fKB  bbox=%.3fx%.3fx%.3f" % (
            status, name, r["tris"], r["prims"], r["mats"], r["bytes"] / 1024.0,
            r["w"], r["h"], r["d"]))
        if name in CLEAR_RECT:
            print("     clear rect %s: no glass material, no geometry inside opening" % (CLEAR_RECT[name],))
        for e in r["errs"]:
            print("     -", e); errs.append("%s: %s" % (name, e))
    print("FACADE REVIEW: %d/%d passed, %d error(s)" % (ok, len(EXPECTED), len(errs)))
    return 0 if not errs else 1


if __name__ == "__main__":
    sys.exit(main())

#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Remove degenerate/duplicate-index triangles from GLB meshes in place (pure stdlib).

This is a lossless-geometry cleanup for triangle topology only: POSITION/NORMAL,
vertices, nodes, materials and all transforms stay byte-for-byte intact. The kept
indices are written back over the original index region; accessor.count (and
min/max if present) is updated. No Blender required.

Usage:
    python tools/clean_glb_indices.py --apply assets/weapons/qbz95.glb ...
    python tools/clean_glb_indices.py assets/weapons/*.glb        # dry-run
"""
from __future__ import print_function
import argparse
import glob
import json
import math
import os
import struct
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import check_glb as c


def _world_matrices(g):
    nodes = g.get("nodes", [])
    world = {}
    parents = {}
    for i, n in enumerate(nodes):
        for ch in n.get("children", []):
            if isinstance(ch, int) and 0 <= ch < len(nodes):
                parents[ch] = i
    roots = [i for i in range(len(nodes)) if i not in parents]
    def visit(i, parent):
        if i in world:
            return
        world[i] = c._mat_mul(parent, c._trs_matrix(nodes[i]))
        for ch in nodes[i].get("children", []):
            if isinstance(ch, int) and 0 <= ch < len(nodes):
                visit(ch, world[i])
    for r in roots:
        visit(r, c._identity())
    return nodes, world


def clean_glb(path, apply=False):
    """Returns (removed_tris_before, kept_tris_after, changes). Writes only if apply."""
    g, bin_chunk, _ = c._read_glb(path)
    nodes, world = _world_matrices(g)
    accessors = g.get("accessors", [])
    views = g.get("bufferViews", [])
    rep = c.Report(path)
    cache = {}
    new_bin = bytearray(bin_chunk)
    changes = []
    total_before = total_after = 0
    for ni, node in enumerate(nodes):
        if "mesh" not in node or ni not in world:
            continue
        W = world[ni]
        for pi, prim in enumerate(g["meshes"][node["mesh"]].get("primitives", [])):
            if prim.get("mode", 4) != 4 or "indices" not in prim:
                continue
            ia = prim["indices"]
            acc = accessors[ia]
            if acc.get("type") != "SCALAR" or acc.get("componentType") not in c.COMP:
                raise c.GlbError("unsupported index accessor %d" % ia)
            if "sparse" in acc or "bufferView" not in acc:
                raise c.GlbError("sparse/non-bufferView indices unsupported")
            bvi = acc["bufferView"]
            other_users = [j for j, a in enumerate(accessors) if j != ia and a.get("bufferView") == bvi]
            if other_users:
                raise c.GlbError("index accessor %d shares bufferView %d with %s" % (ia, bvi, other_users))
            pos = c._decode_accessor(g, bin_chunk, prim["attributes"]["POSITION"], rep, cache, "pos")
            idx = c._decode_accessor(g, bin_chunk, ia, rep, cache, "idx")
            idx = [v[0] if isinstance(v, tuple) else v for v in idx]
            # world positions (same transform semantics as check_glb)
            wpos = [[W[0][0] * p[0] + W[0][1] * p[1] + W[0][2] * p[2] + W[0][3],
                     W[1][0] * p[0] + W[1][1] * p[1] + W[1][2] * p[2] + W[1][3],
                     W[2][0] * p[0] + W[2][1] * p[1] + W[2][2] * p[2] + W[2][3]] for p in pos]
            ntris = len(idx) // 3
            kept = []
            seen = set()
            for t in range(ntris):
                i0, i1, i2 = idx[3 * t], idx[3 * t + 1], idx[3 * t + 2]
                key = tuple(sorted((i0, i1, i2)))
                if len(set(key)) < 3 or key in seen:
                    continue
                a, b, d = wpos[i0], wpos[i1], wpos[i2]
                ux, uy, uz = b[0] - a[0], b[1] - a[1], b[2] - a[2]
                vx, vy, vz = d[0] - a[0], d[1] - a[1], d[2] - a[2]
                cx, cy, cz = uy * vz - uz * vy, uz * vx - ux * vz, ux * vy - uy * vx
                cross2 = cx * cx + cy * cy + cz * cz
                if cross2 == 0.0 or 0.5 * math.sqrt(cross2) < c.EPS_AREA:
                    continue
                seen.add(key)
                kept.extend((i0, i1, i2))
            total_before += ntris
            total_after += len(kept) // 3
            if len(kept) == len(idx):
                continue
            bv = views[bvi]
            fmt_char, csize = c.COMP[acc["componentType"]]
            stride = bv.get("byteStride", csize)
            start = bv.get("byteOffset", 0) + acc.get("byteOffset", 0)
            for k, val in enumerate(kept):
                struct.pack_into("<" + fmt_char, new_bin, start + k * stride, val)
            acc["count"] = len(kept)
            if "min" in acc:
                acc["min"] = [min(kept)]
            if "max" in acc:
                acc["max"] = [max(kept)]
            changes.append("%s prim%d: %d -> %d tris (removed %d)" % (
                node.get("name"), pi, ntris, len(kept) // 3, ntris - len(kept) // 3))
    if changes and apply:
        js = json.dumps(g, separators=(",", ":"), ensure_ascii=False).encode("utf-8")
        js += b" " * ((4 - len(js) % 4) % 4)
        total = 12 + 8 + len(js) + (8 + len(bin_chunk) if bin_chunk else 0)
        out = bytearray(struct.pack("<III", c.MAGIC, 2, total))
        out += struct.pack("<II", len(js), c.CHUNK_JSON) + js
        if bin_chunk:
            out += struct.pack("<II", len(bin_chunk), c.CHUNK_BIN) + bytes(new_bin)
        tmp = path + ".tmp-clean"
        with open(tmp, "wb") as fh:
            fh.write(out)
        os.replace(tmp, path)
    return total_before - total_after, total_before, total_after, changes


def main(argv=None):
    ap = argparse.ArgumentParser(description="Strip degenerate/duplicate triangles from GLB index buffers (stdlib only).")
    ap.add_argument("paths", nargs="+", help="GLB paths or glob patterns")
    ap.add_argument("--apply", action="store_true", help="rewrite files; without it only report")
    ap.add_argument("--quiet", action="store_true")
    args = ap.parse_args(argv)
    files = []
    for pat in args.paths:
        hits = glob.glob(pat) if any(ch in pat for ch in "*?[") else [pat]
        files.extend(sorted(hits))
    if not files:
        print("no files matched", file=sys.stderr)
        return 2
    grand_removed = 0
    for p in files:
        try:
            removed, before, after, changes = clean_glb(p, apply=args.apply)
        except Exception as exc:
            print("%s: ERROR %s" % (p, exc), file=sys.stderr)
            return 1
        grand_removed += removed
        if not args.quiet or removed:
            print("%s %s: %d -> %d tris, removed %d%s" % (os.path.basename(p), "FIXED" if args.apply and changes else ("WOULD-FIX" if changes else "OK"), before, after, removed, "" if args.apply or not changes else " (dry-run)"))
            if not args.quiet:
                for line in changes:
                    print("  " + line)
    print("TOTAL removed=%d files=%d apply=%s" % (grand_removed, len(files), args.apply))
    return 0


if __name__ == "__main__":
    sys.exit(main())

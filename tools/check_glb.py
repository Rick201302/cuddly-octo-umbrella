#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""Pure-stdlib GLB validator for TacticalStrike models (no Blender required).

Checks the binary container, JSON/buffer/accessor bounds, triangle indices,
zero-area triangles, repeated indexed triangles, weapon node/material contract
and per-kind budgets. Usage:
    python tools/check_glb.py                         # all project GLBs
    python tools/check_glb.py assets/weapons/hk416x.glb
    python tools/check_glb.py --kind weapon --budget 30000 a.glb
    python tools/check_glb.py --json > report.json
Exit code: 0 all selected files pass; 1 at least one error; 2 bad arguments.
"""
from __future__ import print_function
import argparse
import glob
import json
import math
import os
import struct
import sys

MAGIC = 0x46546C67  # glTF
CHUNK_JSON = 0x4E4F534A
CHUNK_BIN = 0x004E4942
COMP = {5120: ("b", 1), 5121: ("B", 1), 5122: ("h", 2), 5123: ("H", 2), 5125: ("I", 4), 5126: ("f", 4)}
NCOMP = {"SCALAR": 1, "VEC2": 2, "VEC3": 3, "VEC4": 4, "MAT2": 4, "MAT3": 9, "MAT4": 16}
WEAPON_ANCHORS = ("Anchor_GripFront", "Anchor_GripRear", "Anchor_Muzzle", "Anchor_Optic")
WEAPON_MATERIALS = {
    "steel", "steel_dark", "polymer", "rubber", "brass", "port", "wood", "carbon",
    "accent", "od_green", "skin_dawn", "skin_hunter", "skin_crow", "skin_blood",
    "skin_desert", "ice",
}
WEAPON_MESH_PREFIXES = ("Base", "Mag_", "Muzzle_", "Stock_", "Grip_")
BASE_ROOM_MAX_PRIM = 24
BASE_ROOM_MAX_MATS = 24
EPS_AREA = 1e-15


class GlbError(Exception):
    pass


def _read_glb(path):
    with open(path, "rb") as fh:
        data = fh.read()
    if len(data) < 20:
        raise GlbError("file too short (%d bytes)" % len(data))
    magic, version, total = struct.unpack_from("<III", data, 0)
    if magic != MAGIC:
        raise GlbError("bad magic 0x%08X (expected glTF)" % magic)
    if version != 2:
        raise GlbError("unsupported GLB version %d" % version)
    if total != len(data):
        raise GlbError("header length %d != file size %d" % (total, len(data)))
    chunks = []
    off = 12
    while off < len(data):
        if off + 8 > len(data):
            raise GlbError("truncated chunk header at %d" % off)
        clen, ctype = struct.unpack_from("<II", data, off)
        start = off + 8
        end = start + clen
        if end > len(data):
            raise GlbError("chunk 0x%08X overruns file (%d > %d)" % (ctype, end, len(data)))
        chunks.append((ctype, data[start:end]))
        off = end
    if not chunks:
        raise GlbError("no chunks")
    if chunks[0][0] != CHUNK_JSON:
        raise GlbError("first chunk is not JSON")
    if len(chunks) > 2 or (len(chunks) == 2 and chunks[1][0] != CHUNK_BIN):
        raise GlbError("unexpected chunk layout: %s" % [hex(c[0]) for c in chunks])
    try:
        gltf = json.loads(chunks[0][1].decode("utf-8"))
    except Exception as exc:
        raise GlbError("invalid JSON chunk: %s" % exc)
    if not isinstance(gltf, dict):
        raise GlbError("JSON root is not an object")
    bin_chunk = chunks[1][1] if len(chunks) == 2 else b""
    return gltf, bin_chunk, len(data)


def _mat_mul(a, b):
    return [[sum(a[i][k] * b[k][j] for k in range(4)) for j in range(4)] for i in range(4)]


def _trs_matrix(node):
    if "matrix" in node:
        m = node["matrix"]
        return [[float(m[c * 4 + r]) for c in range(4)] for r in range(4)]
    tx, ty, tz = (list(node.get("translation", [0.0, 0.0, 0.0])) + [0, 0, 0])[:3]
    qx, qy, qz, qw = (list(node.get("rotation", [0.0, 0.0, 0.0, 1.0])) + [0, 0, 0, 1])[:4]
    sx, sy, sz = (list(node.get("scale", [1.0, 1.0, 1.0])) + [1, 1, 1])[:3]
    xx, yy, zz = qx * qx, qy * qy, qz * qz
    xy, xz, yz = qx * qy, qx * qz, qy * qz
    wx, wy, wz = qw * qx, qw * qy, qw * qz
    return [
        [(1 - 2 * (yy + zz)) * sx, 2 * (xy - wz) * sy, 2 * (xz + wy) * sz, tx],
        [2 * (xy + wz) * sx, (1 - 2 * (xx + zz)) * sy, 2 * (yz - wx) * sz, ty],
        [2 * (xz - wy) * sx, 2 * (yz + wx) * sy, (1 - 2 * (xx + yy)) * sz, tz],
        [0.0, 0.0, 0.0, 1.0],
    ]


def _identity():
    return [[1.0 if i == j else 0.0 for j in range(4)] for i in range(4)]


class Report(object):
    def __init__(self, path):
        self.path = path
        self.errors = []
        self.warnings = []
        self.metrics = {}
        self.ok = False

    def err(self, msg):
        self.errors.append(msg)

    def warn(self, msg):
        self.warnings.append(msg)


def _decode_accessor(g, bin_chunk, idx, rep, cache, label):
    """Decode accessor idx into a list of tuples (or scalars for SCALAR)."""
    if idx in cache:
        return cache[idx]
    accessors = g.get("accessors", [])
    if not isinstance(idx, int) or idx < 0 or idx >= len(accessors):
        raise GlbError("%s: accessor index %r out of range" % (label, idx))
    acc = accessors[idx]
    if acc.get("type") not in NCOMP:
        raise GlbError("%s: accessor %d bad type %r" % (label, idx, acc.get("type")))
    ct = acc.get("componentType")
    if ct not in COMP:
        raise GlbError("%s: accessor %d bad componentType %r" % (label, idx, ct))
    count = acc.get("count")
    if not isinstance(count, int) or count < 0:
        raise GlbError("%s: accessor %d bad count %r" % (label, idx, count))
    if "sparse" in acc:
        raise GlbError("%s: accessor %d uses unsupported sparse storage" % (label, idx))
    ncomp = NCOMP[acc["type"]]
    fmt_char, csize = COMP[ct]
    elem_size = ncomp * csize
    if "bufferView" not in acc:
        values = [tuple([0] * ncomp) if ncomp > 1 else 0 for _ in range(count)]
        cache[idx] = values
        return values
    bv_idx = acc["bufferView"]
    views = g.get("bufferViews", [])
    if not isinstance(bv_idx, int) or bv_idx < 0 or bv_idx >= len(views):
        raise GlbError("%s: accessor %d bufferView %r out of range" % (label, idx, bv_idx))
    bv = views[bv_idx]
    stride = bv.get("byteStride", elem_size)
    if not isinstance(stride, int) or stride < elem_size:
        raise GlbError("%s: accessor %d stride %r < element size %d" % (label, idx, stride, elem_size))
    view_off = bv.get("byteOffset", 0)
    view_len = bv.get("byteLength", 0)
    acc_off = acc.get("byteOffset", 0)
    if not (isinstance(view_off, int) and isinstance(view_len, int) and isinstance(acc_off, int)):
        raise GlbError("%s: accessor %d non-integer offset/length" % (label, idx))
    if view_off < 0 or view_len < 0 or view_off + view_len > len(bin_chunk):
        raise GlbError("%s: accessor %d bufferView %d out of BIN bounds" % (label, idx, bv_idx))
    if acc_off < 0 or (count and acc_off + (count - 1) * stride + elem_size > view_len):
        raise GlbError("%s: accessor %d overruns bufferView (count=%d stride=%d elem=%d viewLen=%d off=%d)" %
                       (label, idx, count, stride, elem_size, view_len, acc_off))
    start = view_off + acc_off
    fmt = "<" + fmt_char * ncomp
    values = []
    if ncomp == 1:
        for i in range(count):
            values.append(struct.unpack_from(fmt, bin_chunk, start + i * stride)[0])
    else:
        for i in range(count):
            values.append(struct.unpack_from(fmt, bin_chunk, start + i * stride))
    cache[idx] = values
    return values


def _infer_kind(path, explicit):
    if explicit and explicit != "auto":
        return explicit
    norm = path.replace("\\", "/").lower()
    if "/assets/weapons/" in norm and norm.endswith(".glb"):
        return "weapon"
    if norm.endswith("/base_room.glb") or norm.endswith("base_room.glb"):
        return "base_room"
    return "generic"


def analyze_glb(path, kind="auto", budget=None, max_primitives=None, max_materials=None, strict=False):
    rep = Report(path)
    kind = _infer_kind(path, kind)
    rep.metrics["kind"] = kind
    try:
        g, bin_chunk, file_size = _read_glb(path)
    except (GlbError, OSError) as exc:
        rep.err(str(exc))
        return rep
    m = rep.metrics
    m["bytes"] = file_size
    m["generator"] = g.get("asset", {}).get("generator", "")
    m["version"] = g.get("asset", {}).get("version", "")
    nodes = g.get("nodes", [])
    meshes = g.get("meshes", [])
    accessors = g.get("accessors", [])
    views = g.get("bufferViews", [])
    materials = g.get("materials", [])
    m["nodes"] = len(nodes)
    m["mesh_nodes"] = sum(1 for n in nodes if "mesh" in n)
    m["meshes"] = len(meshes)
    m["primitives"] = sum(len(me.get("primitives", [])) for me in meshes)
    m["materials"] = len(materials)
    m["textures"] = len(g.get("textures", []))
    m["images"] = len(g.get("images", []))
    m["animations"] = len(g.get("animations", []))
    m["skins"] = len(g.get("skins", []))
    m["extensionsUsed"] = g.get("extensionsUsed", [])
    m["extensionsRequired"] = g.get("extensionsRequired", [])
    if g.get("asset", {}).get("version") != "2.0":
        rep.err("asset.version is not 2.0: %r" % g.get("asset", {}).get("version"))
    buffers = g.get("buffers", [])
    if len(buffers) != 1:
        rep.err("expected exactly 1 buffer in GLB, got %d" % len(buffers))
    else:
        buf = buffers[0]
        if "uri" in buf:
            rep.err("GLB buffer has external uri (unsupported)")
        blen = buf.get("byteLength")
        if not isinstance(blen, int) or blen < len(bin_chunk) or blen - len(bin_chunk) > 3:
            rep.err("buffer byteLength %r inconsistent with BIN chunk %d" % (blen, len(bin_chunk)))
    # buffer views / accessors structural checks
    for i, bv in enumerate(views):
        if bv.get("byteLength", 0) < 0 or bv.get("byteOffset", 0) < 0:
            rep.err("bufferView %d negative offset/length" % i)
        elif bv.get("byteOffset", 0) + bv.get("byteLength", 0) > len(bin_chunk):
            rep.err("bufferView %d overruns BIN chunk" % i)
        st = bv.get("byteStride")
        if st is not None and (not isinstance(st, int) or st < 4 or st > 252 or st % 4):
            rep.err("bufferView %d invalid byteStride %r" % (i, st))
    for i, acc in enumerate(accessors):
        try:
            vals = _decode_accessor(g, bin_chunk, i, rep, {}, "accessor[%d]" % i)
        except GlbError as exc:
            rep.err(str(exc))
            continue
        if acc.get("componentType") == 5126:
            flat = []
            for v in vals:
                flat.extend(v if isinstance(v, tuple) else [v])
            if not all(math.isfinite(x) for x in flat):
                rep.err("accessor %d contains non-finite float" % i)
    # scene graph checks
    scenes = g.get("scenes", [])
    scene_idx = g.get("scene", 0)
    if not scenes or not isinstance(scene_idx, int) or not (0 <= scene_idx < len(scenes)):
        rep.err("missing/invalid default scene")
        scene_roots = []
    else:
        scene_roots = scenes[scene_idx].get("nodes", [])
    if not isinstance(nodes, list):
        rep.err("nodes is not a list")
        nodes = []
    # names and references
    names = []
    seen_names = set()
    for i, n in enumerate(nodes):
        nm = n.get("name")
        names.append(nm)
        if not isinstance(nm, str) or not nm:
            rep.err("node %d has no non-empty name" % i)
        elif nm in seen_names:
            rep.err("duplicate node name %r" % nm)
        seen_names.add(nm)
        if "mesh" in n and (not isinstance(n["mesh"], int) or not (0 <= n["mesh"] < len(meshes))):
            rep.err("node %r references bad mesh %r" % (nm, n.get("mesh")))
        for key in ("children",):
            for c in n.get(key, []):
                if not isinstance(c, int) or not (0 <= c < len(nodes)):
                    rep.err("node %r bad child %r" % (nm, c))
        for key in ("translation", "rotation", "scale", "matrix"):
            if key in n:
                vals = n[key]
                if not isinstance(vals, list) or not all(isinstance(v, (int, float)) and math.isfinite(v) for v in vals):
                    rep.err("node %r bad %s" % (nm, key))
    for r in scene_roots:
        if not isinstance(r, int) or not (0 <= r < len(nodes)):
            rep.err("scene root %r out of range" % r)
    # world matrices via DFS from scene roots; detect cycles and orphans
    world = {}
    state = {}

    def visit(idx, parent):
        st = state.get(idx, 0)
        if st == 1:
            rep.err("node graph cycle at node %d" % idx)
            return
        if st == 2:
            return
        state[idx] = 1
        local = _trs_matrix(nodes[idx])
        world[idx] = _mat_mul(parent, local)
        for c in nodes[idx].get("children", []):
            if isinstance(c, int) and 0 <= c < len(nodes):
                visit(c, world[idx])
        state[idx] = 2
    for r in scene_roots:
        if isinstance(r, int) and 0 <= r < len(nodes):
            visit(r, _identity())
    orphan_mesh_nodes = [i for i, n in enumerate(nodes) if "mesh" in n and i not in world]
    if orphan_mesh_nodes:
        rep.err("mesh nodes not reachable from scene: %s" % [i for i in orphan_mesh_nodes])
    # material validation
    mat_names = []
    for i, mat in enumerate(materials):
        nm = mat.get("name")
        if not isinstance(nm, str) or not nm:
            rep.err("material %d has no name" % i)
        mat_names.append(nm)
    if len(set(mat_names)) != len(mat_names):
        rep.err("duplicate material names")
    # mesh / primitive metrics
    cache = {}
    total_tris = 0
    total_verts = 0
    exact_zero = 0
    tiny_zero = 0
    dup_index_tris = 0
    repeated_index_tris = 0
    dup_pos_instances = 0
    used_mats = set()
    bad_prims = 0
    lo = [float("inf")] * 3
    hi = [float("-inf")] * 3
    tris_by_node = {}
    prim_count_nodes = {}

    def read(gidx, label):
        try:
            return _decode_accessor(g, bin_chunk, gidx, rep, cache, label)
        except GlbError as exc:
            rep.err(str(exc))
            return None
    for ni, node in enumerate(nodes):
        if "mesh" not in node or ni not in world:
            continue
        mi = node["mesh"]
        if not (0 <= mi < len(meshes)):
            continue
        mesh = meshes[mi]
        W = world[ni]
        node_tris = 0
        node_prims = len(mesh.get("primitives", []))
        for pi, prim in enumerate(mesh.get("primitives", [])):
            label = "node %s mesh[%d].prim[%d]" % (node.get("name"), mi, pi)
            mode = prim.get("mode", 4)
            if mode != 4:
                rep.err("%s unsupported primitive mode %r (only TRIANGLES=4)" % (label, mode))
                bad_prims += 1
                continue
            attrs = prim.get("attributes", {})
            if not isinstance(attrs, dict) or "POSITION" not in attrs:
                rep.err("%s missing POSITION attribute" % label)
                bad_prims += 1
                continue
            pos_idx = attrs["POSITION"]
            if not isinstance(pos_idx, int) or not (0 <= pos_idx < len(accessors)):
                rep.err("%s POSITION accessor invalid" % label)
                bad_prims += 1
                continue
            if accessors[pos_idx].get("type") != "VEC3" or accessors[pos_idx].get("componentType") != 5126:
                rep.err("%s POSITION must be VEC3/FLOAT" % label)
                bad_prims += 1
                continue
            pos = read(pos_idx, label + " POSITION")
            if pos is None:
                bad_prims += 1
                continue
            nverts = len(pos)
            total_verts += nverts
            # world bbox + duplicate positions (per primitive positions set; globally counted below)
            unique_pos = set()
            wpos = []
            for p in pos:
                if not all(math.isfinite(x) for x in p):
                    rep.err("%s POSITION has non-finite value" % label)
                wl = [W[0][0] * p[0] + W[0][1] * p[1] + W[0][2] * p[2] + W[0][3],
                      W[1][0] * p[0] + W[1][1] * p[1] + W[1][2] * p[2] + W[1][3],
                      W[2][0] * p[0] + W[2][1] * p[1] + W[2][2] * p[2] + W[2][3]]
                wpos.append(wl)
                for k in range(3):
                    lo[k] = min(lo[k], wl[k])
                    hi[k] = max(hi[k], wl[k])
                unique_pos.add((round(p[0], 5), round(p[1], 5), round(p[2], 5)))
            dup_pos_instances += nverts - len(unique_pos)
            if len(pos) != len(wpos):
                # should not happen; retained for clarity
                rep.err("%s position decode size mismatch" % label)
            if "indices" in prim:
                ia = prim["indices"]
                idx_vals = read(ia, label + " indices")
                if idx_vals is None:
                    bad_prims += 1
                    continue
                if not isinstance(ia, int) or accessors[ia].get("type") != "SCALAR":
                    rep.err("%s indices accessor must be SCALAR" % label)
                    bad_prims += 1
                    continue
                indices = [v[0] if isinstance(v, tuple) else v for v in idx_vals]
                for iv in indices:
                    if not isinstance(iv, int) or iv < 0 or iv >= nverts:
                        rep.err("%s index %r out of range [0,%d)" % (label, iv, nverts))
                        break
                idx = indices
            else:
                idx = list(range(nverts))
            if len(idx) % 3:
                rep.err("%s index count %d not divisible by 3" % (label, len(idx)))
            ntris = len(idx) // 3
            node_tris += ntris
            total_tris += ntris
            seen_tri = set()
            n_exact = n_tiny = n_dup = n_rep = 0
            for t in range(ntris):
                i0, i1, i2 = idx[3 * t], idx[3 * t + 1], idx[3 * t + 2]
                if not all(isinstance(v, int) and 0 <= v < nverts for v in (i0, i1, i2)):
                    continue
                a, b, c = wpos[i0], wpos[i1], wpos[i2]
                ux, uy, uz = b[0] - a[0], b[1] - a[1], b[2] - a[2]
                vx, vy, vz = c[0] - a[0], c[1] - a[1], c[2] - a[2]
                cx, cy, cz = uy * vz - uz * vy, uz * vx - ux * vz, ux * vy - uy * vx
                cross2 = cx * cx + cy * cy + cz * cz
                if cross2 == 0.0:
                    n_exact += 1
                else:
                    area = 0.5 * math.sqrt(cross2)
                    if area < EPS_AREA:
                        n_tiny += 1
                key = tuple(sorted((i0, i1, i2)))
                if len(set(key)) < 3:
                    n_rep += 1
                if key in seen_tri:
                    n_dup += 1
                else:
                    seen_tri.add(key)
            exact_zero += n_exact
            tiny_zero += n_tiny
            dup_index_tris += n_dup
            repeated_index_tris += n_rep
            if prim.get("material") is not None:
                mi_mat = prim.get("material")
                if not isinstance(mi_mat, int) or not (0 <= mi_mat < len(materials)):
                    rep.err("%s bad material index %r" % (label, mi_mat))
                else:
                    used_mats.add(mat_names[mi_mat])
            else:
                rep.err("%s has no material" % label)
            if "NORMAL" not in attrs and kind == "weapon":
                rep.err("%s missing NORMAL attribute" % label)
            if "targets" in prim:
                rep.err("%s has morph targets (unsupported)" % label)
        tris_by_node[node.get("name")] = node_tris
        prim_count_nodes[node.get("name")] = node_prims
    m["tris"] = total_tris
    m["vertices"] = total_verts
    m["duplicate_position_instances"] = dup_pos_instances
    m["zero_area_exact"] = exact_zero
    m["zero_area_tiny"] = tiny_zero
    m["zero_area"] = exact_zero + tiny_zero
    m["duplicate_index_triangles"] = dup_index_tris
    m["repeated_index_triangles"] = repeated_index_tris
    m["used_materials"] = sorted(used_mats)
    m["unused_materials"] = sorted(set(x for x in mat_names if isinstance(x, str)) - used_mats)
    if lo[0] != float("inf"):
        m["bbox_min"] = [round(v, 6) for v in lo]
        m["bbox_max"] = [round(v, 6) for v in hi]
        m["bbox_size"] = [round(hi[k] - lo[k], 6) for k in range(3)]
    m["tris_by_node"] = tris_by_node
    # generic integrity errors
    if total_tris == 0:
        rep.err("no triangles found")
    if exact_zero or tiny_zero:
        rep.err("degenerate triangles: exact=%d tiny=%d" % (exact_zero, tiny_zero))
    if dup_index_tris:
        rep.err("duplicate indexed triangles: %d" % dup_index_tris)
    if repeated_index_tris:
        rep.err("triangles with repeated vertex index: %d" % repeated_index_tris)
    if m.get("unused_materials"):
        rep.warn("unused materials: %s" % m["unused_materials"])
    if any("byteStride" not in bv for bv in views):
        pass
    # kind policies and contracts
    if kind == "weapon":
        node_by_name = {n.get("name"): n for n in nodes}
        base = node_by_name.get("Base")
        if base is None or "mesh" not in base:
            rep.err("weapon contract: missing mesh node Base")
        for an in WEAPON_ANCHORS:
            a = node_by_name.get(an)
            if a is None:
                rep.err("weapon contract: missing anchor %s" % an)
            elif "mesh" in a:
                rep.err("weapon contract: anchor %s must be an empty node" % an)
            elif "translation" not in a or len(a.get("translation", [])) != 3:
                rep.err("weapon contract: anchor %s has no 3D translation" % an)
            elif not all(isinstance(v, (int, float)) and abs(v) < 100 for v in a["translation"]):
                rep.err("weapon contract: anchor %s translation out of range" % an)
        for n in nodes:
            nm = n.get("name", "")
            if "mesh" in n:
                if not nm.startswith(WEAPON_MESH_PREFIXES):
                    rep.err("weapon contract: unknown mesh node prefix %r" % nm)
            else:
                if not (nm.startswith("Anchor_") or nm.startswith("MuzzleTip_") or
                        nm.startswith(("Mag_", "Muzzle_", "Stock_", "Grip_"))):
                    rep.err("weapon contract: unknown empty node name %r" % nm)
        muzzles = set()
        for nm in names:
            if "mesh" in node_by_name.get(nm, {}) and nm.startswith("Muzzle_"):
                base_nm = nm[:-4] if nm.endswith(".001") else nm
                muzzles.add(base_nm[len("Muzzle_"):])
        tips = set(nm[len("MuzzleTip_"):] for nm in names if nm.startswith("MuzzleTip_"))
        missing_tips = sorted(muzzles - tips)
        missing_muzzles = sorted(tips - muzzles)
        if missing_tips:
            rep.warn("weapon contract: muzzle meshes without MuzzleTip empty (runtime falls back to Anchor_Muzzle): %s" % missing_tips)
        if missing_muzzles:
            rep.err("weapon contract: MuzzleTip empties without muzzle mesh: %s" % missing_muzzles)
        for mat in used_mats:
            if mat not in WEAPON_MATERIALS:
                rep.err("weapon contract: material %r not in runtime-supported whitelist" % mat)
        for key in ("textures", "images", "animations", "skins"):
            if m.get(key):
                rep.err("weapon contract: unexpected %s=%d" % (key, m[key]))
        if m.get("extensionsUsed") or m.get("extensionsRequired"):
            rep.warn("weapon has extensionsUsed=%s" % m.get("extensionsUsed"))
        for i, me in enumerate(meshes):
            for pi, prim in enumerate(me.get("primitives", [])):
                if "indices" not in prim:
                    rep.err("weapon mesh[%d].prim[%d] is not indexed" % (i, pi))
        if budget is None:
            budget = 30000
    if budget is not None and total_tris > budget:
        rep.err("triangle budget exceeded: %d > %d" % (total_tris, budget))
    if kind == "base_room":
        if max_primitives is None:
            max_primitives = BASE_ROOM_MAX_PRIM
        if max_materials is None:
            max_materials = BASE_ROOM_MAX_MATS
    if max_primitives is not None and m["primitives"] > max_primitives:
        rep.err("primitive budget exceeded: %d > %d" % (m["primitives"], max_primitives))
    if max_materials is not None and m["materials"] > max_materials:
        rep.err("material budget exceeded: %d > %d" % (m["materials"], max_materials))
    if strict and rep.warnings:
        for w in rep.warnings:
            rep.err("strict: " + w)
    rep.ok = not rep.errors
    return rep


def _default_targets(root):
    pats = [
        os.path.join(root, "assets", "weapons", "*.glb"),
        os.path.join(root, "assets", "maps", "models", "**", "*.glb"),
        os.path.join(root, "assets", "models", "*.glb"),
    ]
    out = []
    for p in pats:
        out.extend(glob.glob(p, recursive=True))
    return sorted(set(out))


def _rel(path, root):
    try:
        return os.path.relpath(path, root).replace("\\", "/")
    except Exception:
        return path


def main(argv=None):
    here = os.path.dirname(os.path.abspath(__file__))
    root = os.path.dirname(here)
    ap = argparse.ArgumentParser(description="TacticalStrike pure-Python stdlib GLB validator")
    ap.add_argument("paths", nargs="*", help="GLB files (default: all project models)")
    ap.add_argument("--kind", choices=("auto", "weapon", "base_room", "generic"), default="auto")
    ap.add_argument("--budget", type=int, default=None, help="override triangle budget")
    ap.add_argument("--max-primitives", type=int, default=None)
    ap.add_argument("--max-materials", type=int, default=None)
    ap.add_argument("--strict", action="store_true", help="treat warnings as errors")
    ap.add_argument("--json", action="store_true", help="machine-readable output")
    ap.add_argument("--quiet", action="store_true", help="only failing files + summary in table mode")
    args = ap.parse_args(argv)
    paths = args.paths or _default_targets(root)
    expanded = []
    for p in paths:
        if os.path.isdir(p):
            expanded.extend(sorted(glob.glob(os.path.join(p, "*.glb"))))
        else:
            expanded.append(p)
    paths = expanded
    if not paths:
        print("no GLB files found", file=sys.stderr)
        return 2
    reports = []
    for p in paths:
        if not os.path.isabs(p):
            p = os.path.join(os.getcwd(), p) if os.path.exists(p) else os.path.join(root, p)
            p = os.path.abspath(p)
        rep = analyze_glb(p, kind=args.kind, budget=args.budget, max_primitives=args.max_primitives,
                          max_materials=args.max_materials, strict=args.strict)
        reports.append(rep)
    if args.json:
        payload = []
        for rep in reports:
            mm = dict(rep.metrics)
            mm.pop("tris_by_node", None)
            payload.append({"path": _rel(rep.path, root), "ok": rep.ok, "errors": rep.errors,
                            "warnings": rep.warnings, "metrics": mm})
        print(json.dumps(payload, ensure_ascii=False, indent=2))
    else:
        for rep in reports:
            mm = rep.metrics
            if args.quiet and rep.ok:
                continue
            status = "PASS" if rep.ok else "FAIL"
            line = "%s %s | %.1f KB | tris=%s verts=%s | nodes=%s meshes=%s prims=%s mats=%s | deg=%s(exact=%s,tiny=%s) repIdx=%s dupTri=%s dupPos=%s" % (
                status, _rel(rep.path, root), mm.get("bytes", 0) / 1024.0,
                mm.get("tris", "?"), mm.get("vertices", "?"), mm.get("nodes", "?"),
                mm.get("meshes", "?"), mm.get("primitives", "?"), mm.get("materials", "?"),
                mm.get("zero_area", "?"), mm.get("zero_area_exact", "?"), mm.get("zero_area_tiny", "?"),
                mm.get("repeated_index_triangles", "?"), mm.get("duplicate_index_triangles", "?"), mm.get("duplicate_position_instances", "?"))
            if "bbox_size" in mm:
                line += " | bbox=%s" % ("x".join("%.3f" % v for v in mm["bbox_size"]))
            print(line)
            for w in rep.warnings:
                print("  WARN: " + w)
            for e in rep.errors:
                print("  ERROR: " + e)
        failed = [r for r in reports if not r.ok]
        print("SUMMARY: %d checked, %d passed, %d failed" % (len(reports), len(reports) - len(failed), len(failed)))
    return 0 if all(r.ok for r in reports) else 1


if __name__ == "__main__":
    sys.exit(main())

# -*- coding: utf-8 -*-
import json, os
snap = r"D:\deepseek\AI_NAS\TacticalStrike\dev\_snap_copy.jsonl"
lines = open(snap, "r", encoding="utf-8", errors="replace").readlines()

def walk(o, out):
    if isinstance(o, dict):
        for v in o.values():
            walk(v, out)
    elif isinstance(o, list):
        for v in o:
            walk(v, out)
    elif isinstance(o, str):
        out.append(o)

def try_unwrap(s):
    cur = s
    for _ in range(5):
        if "class_name OpticModels" not in cur:
            return None
        try:
            obj = json.loads(cur)
        except Exception:
            return cur
        if not isinstance(obj, (dict, list)):
            return cur
        strs = []
        walk(obj, strs)
        best = None
        for t in strs:
            if "class_name OpticModels" in t and len(t) > len(best or ""):
                best = t
        if best is None or best == cur:
            return cur
        cur = best
    return cur

found = []
for i, line in enumerate(lines):
    if "class_name OpticModels" not in line:
        continue
    outer = json.loads(line)
    strs = []
    walk(outer, strs)
    for t in strs:
        if "class_name OpticModels" not in t:
            continue
        c = try_unwrap(t)
        if c and "class_name OpticModels" in c:
            found.append((i, len(c), c))

found.sort(key=lambda x: -x[1])
print("候选数:", len(found))
for i, n, _ in found[:12]:
    print("line", i, "len", n)

if found:
    i, n, content = found[0]
    out = r"D:\deepseek\AI_NAS\TacticalStrike\dev\_optic_models_old.gd"
    with open(out, "w", encoding="utf-8", newline="") as f:
        f.write(content)
    print("写出", out, "长度", len(content), "行数", len(content.splitlines()))
    print("---- 头 4 行 ----")
    print("\n".join(content.splitlines()[:4]))
    print("---- 尾 4 行 ----")
    print("\n".join(content.splitlines()[-4:]))

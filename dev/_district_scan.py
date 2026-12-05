import json, collections

path = r"D:\deepseek\AI_NAS\TacticalStrike\assets\maps\presets\临城街区_medium.json"
d = json.load(open(path, encoding="utf-8"))
tiles = d.get("tiles", [])
FP = {"house_awning": (2, 2), "house_4x4": (1, 1), "house_8x4": (2, 1), "house_8x8": (2, 2),
      "house_2story": (1, 1), "house_3story": (2, 2)}
FRONT = {0: (0, 1), 1: (1, 0), 2: (0, -1), 3: (-1, 0)}

cells = {}
for t in tiles:
    cells[(t["x"], t["y"])] = t.get("id")

def front_cells(t):
    id = t["id"]
    if id not in FP:
        return []
    w, h = FP[id]
    rot = t.get("rot", 0) % 4
    if rot % 2 == 1:
        w, h = h, w
    gx, gy = t["x"], t["y"]
    dx, dy = FRONT[rot]
    out = []
    # 正面边：沿 X 方向铺满正面宽度（未旋转时正面朝 +Z，边长是 w）
    if rot in (0, 2):
        for i in range(w):
            out.append((gx + i, gy + (h if rot == 0 else -1)))
    else:
        for i in range(h):
            out.append((gx + (w if rot == 1 else -1), gy + i))
    return out

stats = collections.Counter()
bad = []
for t in tiles:
    id = t["id"]
    if id not in FP:
        continue
    fc = front_cells(t)
    kinds = [cells.get(c, "空") for c in fc]
    kinds = ["建筑" if k in FP else ("街" if k.startswith("ground") else k) for k in kinds]
    stats[(id, tuple(sorted(set(kinds))))] += 1
    if "建筑" in kinds:
        bad.append((t["x"], t["y"], id, t.get("rot", 0), kinds))

print("各类房屋正面朝向统计：")
for k, v in sorted(stats.items()):
    print("  ", k, v)
print()
print("正面撞上别的建筑的：", len(bad))
for b in bad[:20]:
    print("   ", b)

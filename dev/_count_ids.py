
import json, collections, os
d = r"D:\deepseek\AI_NAS\TacticalStrike\assets\maps\presets"
for fn in sorted(os.listdir(d)):
    if not fn.endswith(".json"): continue
    j = json.load(open(os.path.join(d, fn), encoding="utf-8"))
    c = collections.Counter(t["id"] for t in j.get("tiles", []))
    houses = {k: v for k, v in c.items() if k.startswith("house") or k.startswith("roof")}
    if houses:
        print(fn, "cols", j.get("cols"), "rows", j.get("rows"), "tiles", len(j.get("tiles", [])))
        print("   ", dict(sorted(houses.items())))

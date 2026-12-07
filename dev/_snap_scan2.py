import json, os, re
snap = r"C:\Users\Laptop\.minimax\v2\sessions\2026\12\04\13-40-31-387-session_bXZzX2IzYjE4MjYyZGYzNzQ3NzNhYWE0OGEzM2IyZGEwYWQ5\snapshots\g000000000003--ctx_5c407712-09aa-4ec2-9411-d80f21b2b932.jsonl"
lines = open(snap, "r", encoding="utf-8", errors="replace").readlines()
for i, line in enumerate(lines):
    if "_scope_dims" not in line:
        continue
    k = line.find("static func _scope_dims")
    if k < 0:
        continue
    seg = line[k:k+900]
    seg = seg.replace("\\n", "\n").replace("\\t", " ").replace('\\"', '"')
    tag = "NEW" if ("\u6574\u4f53\u653e\u5927" in seg or "\u955c\u4f53\u6574\u4f53\u653e\u5927" in seg) else "?"
    tube = re.findall(r"tube_r[^\n]{0,40}", seg)
    print("=== line", i, "len", len(line), "tag", tag, "===")
    print("\n".join(tube[:3]))

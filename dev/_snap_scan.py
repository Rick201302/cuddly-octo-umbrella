import json, os, re
snap = r"C:\Users\Laptop\.minimax\v2\sessions\2026\12\04\13-40-31-387-session_bXZzX2IzYjE4MjYyZGYzNzQ3NzNhYWE0OGEzM2IyZGEwYWQ5\snapshots\g000000000003--ctx_5c407712-09aa-4ec2-9411-d80f21b2b932.jsonl"
hits = []
with open(snap, "r", encoding="utf-8", errors="replace") as f:
    for i, line in enumerate(f):
        if "_scope_dims" in line or "tube_r" in line:
            hits.append((i, len(line)))
print("命中行:", len(hits))
for i, n in hits[:40]:
    print(i, n)

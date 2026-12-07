import json
snap = r"C:\Users\Laptop\.minimax\v2\sessions\2026\12\04\13-40-31-387-session_bXZzX2IzYjE4MjYyZGYzNzQ3NzNhYWE0OGEzM2IyZGEwYWQ5\snapshots\g000000000003--ctx_5c407712-09aa-4ec2-9411-d80f21b2b932.jsonl"
lines = open(snap, "r", encoding="utf-8", errors="replace").readlines()
line = lines[9]
print("HEAD:", line[:600].replace("\n","\\n"))
print("......")
print("TAIL:", line[-400:].replace("\n","\\n"))

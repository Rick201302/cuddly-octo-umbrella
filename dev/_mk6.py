import subprocess, re
repo = r"D:\deepseek\AI_NAS"
f = "TacticalStrike/scripts/player/player.gd"
keep = re.compile(r"active_pad|蓝牙手柄可能不在连接列表")
diff = subprocess.run(["git", "-C", repo, "diff", "--", f], capture_output=True, text=True, encoding="utf-8").stdout
lines = diff.splitlines(keepends=True)
i = 0
header = []
while i < len(lines) and not lines[i].startswith("@@"):
    header.append(lines[i]); i += 1
kept = []
cur = []
def flush():
    if cur and any(l.startswith("+") and not l.startswith("+++") and keep.search(l) for l in cur):
        kept.extend(cur)
for line in lines[i:]:
    if line.startswith("@@"):
        flush(); cur = [line]
    else:
        cur.append(line)
flush()
out = "".join(header + kept)
open(r"D:\deepseek\AI_NAS\TacticalStrike\dev\_pad_active.patch", "w", encoding="utf-8", newline="\n").write(out)
print("hunks kept", len(kept))
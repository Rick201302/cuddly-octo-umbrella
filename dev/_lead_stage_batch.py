"""只暂存本轮自己的 hunk（工作区里混着别人未提交的改动）。

用法: python TacticalStrike/dev/_lead_stage_batch.py   （在仓库根目录跑）
"""

import io
import os
import subprocess

ROOT = os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__))))

# 文件 -> 命中关键词（新增行里出现任一即保留该 hunk）
RULES = {
    "TacticalStrike/scripts/game/items.gd": ["carry_size", "max_medical"],
    "TacticalStrike/scripts/game/game_state.gd": [
        "max_medical_carry", "BUILTIN_LOADOUT_PRESETS", "medical_carry", "is_builtin_preset",
        "builtin_preset", "medical_load_mult", "set_medical_count",
    ],
    "TacticalStrike/scripts/combat/loadout.gd": ["medical_carry_weight"],
    "TacticalStrike/scripts/player/player.gd": ["medical_load_mult"],
    "TacticalStrike/scripts/ui/deploy_screen.gd": [
        "medical_carry_used", "can_take_medical", "is_builtin_preset", "内置", "set_medical_count",
    ],
    "TacticalStrike/scripts/net/remote_player.gd": ["手持道具时藏枪", "手里拿着任何道具"],
    "TacticalStrike/scripts/player/gear_hold_view.gd": ["PLATE_W := 0.58"],
}


def git(args, **kw):
    return subprocess.run(["git"] + args, cwd=ROOT, capture_output=True, **kw)


def stage_file(rel, markers):
    out = git(["diff", "-U3", "--", rel])
    text = out.stdout.decode("utf-8", "replace")
    lines = text.splitlines(keepends=True)
    header, hunks = [], []
    for line in lines:
        if line.startswith("@@"):
            hunks.append([line])
        elif hunks:
            hunks[-1].append(line)
        else:
            header.append(line)
    keep = []
    for hunk in hunks:
        added = "".join(l for l in hunk if l.startswith("+"))
        if any(m in added for m in markers):
            keep.append("".join(hunk))
    if not keep:
        print("SKIP", rel, "hunks=%d" % len(hunks))
        return
    patch_path = os.path.join(ROOT, "TacticalStrike", "dev", "_lead_batch.patch")
    io.open(patch_path, "w", encoding="utf-8", newline="\n").write("".join(header) + "".join(keep))
    res = git(["apply", "--cached", patch_path])
    print("APPLY", rel, "keep=%d/%d rc=%d %s" % (len(keep), len(hunks), res.returncode,
        res.stderr.decode("utf-8", "replace").strip()))
    os.remove(patch_path)


def main() -> int:
    for rel, markers in RULES.items():
        stage_file(rel, markers)
    return 0


raise SystemExit(main())

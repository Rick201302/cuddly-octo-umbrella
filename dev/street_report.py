# -*- coding: utf-8 -*-
"""打印临城街区三档 preset 的统计（street-fight 自检用）。"""
import glob
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import street_stats


def main(argv):
    folder = argv[1] if len(argv) > 1 else "assets/maps/presets"
    worst = int(argv[2]) if len(argv) > 2 else 0
    for size in ("small", "medium", "large"):
        path = os.path.join(folder, "临城街区_%s.json" % size)
        d = street_stats.load(path)
        a = street_stats.analyze(d)
        print("%-6s %dx%d(%.0fx%.0fm) tiles=%d fine=%d 建面格=%d walls=%d "
              "开放格=%d 不可达=%d 可达=%.1f%% 最长通视=%.1fm ≥60m=%.1f%% ≥40m=%.1f%% 采样=%d(遮挡%d)" % (
                  size, a["cols"], a["rows"], a["size"][0], a["size"][1],
                  a["tiles"], a["fine"], a["buildings"], a["walls"],
                  a["open_cells"], a["unreachable"], a["reach_pct"],
                  a["sight_max"], a["sight_ge60_pct"], a["sight_ge40_pct"],
                  a["samples"], a["sample_blocked"]))
        if worst:
            street_stats.worst_lines(d, worst)


if __name__ == "__main__":
    main(sys.argv)

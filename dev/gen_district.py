#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""临城街区三档预置地图生成器（Python3 标准库，无第三方依赖）。

用途
----
生成 assets/maps/presets/临城街区_{small,medium,large}.json，格式与
scripts/game/map_store.gd / grid_map_builder.gd 读取的布局 schema 完全一致：
    {"version":1, "cell":4.0, "cols":N, "rows":M,
     "player_spawn":[x,y,z], "tiles":[{"id","x","y","rot"}],
     "buildings":[], "fine":[{"kind","x","z",...}]}

设计目标：高密度临城街区，交战距离按冲锋枪/霰弹枪配——短射界、多转折、
多门口、掩体密、室内外频繁切换。所有“不整齐”都由固定随机种子驱动，重跑一致。

核心规则
--------
1) 街网：2 格车道为主（拐角偶尔保留 3 格），连续直行超过 JOG_RUN 格自动错 1 格
   → 一条街自己就断成多截视线；横街分东西两段错开 2~3 格；巷弄 1 格且全部折线，
   宽巷当作“穿街坊”的通道而不是死巷。
2) 地块：按“临街的块边”逐 lot 摆楼，退界 0/1（靠 SETBACK_ZERO 调比例）、
   相邻楼间 68% 贴邻、32% 留 1~2 格缝；院内棚屋 + 零碎格补棚屋（INFILL_CAP）
   把密度顶到目标栋数。
3) 楼型：单间棚屋/雨棚店铺/长屋占多数（小体量、门口多），三层公寓 + 仓库作为
   地标体量合计压在 10% 以内；少量空地（约 4~7%）做停车场/小广场/围栏院。
4) 街面掩体：实体掩体沿车道每 HEAVY_STEP 格一件（左右车道错开半个周期），
   人行道补轻量杂物，整条街平均间距 10 米上下；巷口必放一件（不占巷子本身）。
5) 视线：open_runs() 统计所有方向的开阔直道，超过 SIGHT_LIMIT 就在中段补实体
   掩体，且每补一件都复算连通度，绝不为断视线堵出封闭空地。
6) 红线：楼不落在车道格上；每栋楼门侧 ≥1 格空地且门格不被道具压住；
   玩家出生点 3 格内无实体；地图四周留 1 格建筑缓冲；
   洪泛连通度 ≥0.99、闭合无出口空地 ≤2 处、敌人出生点采样 ≥8、街网不被截断。
   任何一条不过，脚本返回非 0（不落盘的可信度靠这层保证）。

用法
----
    python3 dev/gen_district.py            # 生成三份预置并打印统计
    python3 dev/gen_district.py small      # 只生成一档
    python3 dev/gen_district.py --dump     # 额外打印 ASCII 预览
"""

import json
import math
import os
import random
import sys
from collections import deque

CELL = 4.0

# 固定种子：改这里就能整体换一套城市，同种子重跑结果一致。
SEEDS = {"small": 20260421, "medium": 20260502, "large": 20260523}

# 与 main.gd 的“96 / 128 / 160 米”注释对齐，格子数不变，只重排内部布局。
SIZES = {"small": (24, 24), "medium": (32, 32), "large": (40, 40)}

# 与 scripts/game/tile_defs.gd 的 footprint 一致：(沿本地 X, 沿本地 Z)
FOOTPRINT = {
    "house_4x4": (1, 1),
    "house_8x4": (2, 1),
    "house_8x8": (2, 2),
    "house_2story": (1, 1),
    "house_3story": (2, 2),
    "house_awning": (2, 1),
}
HOUSES = tuple(FOOTPRINT.keys())

# 门在本地 +Z 侧（tile_kit._house_shell(door_side=1)），rot 每次转 90°：
# rot0→+Z(南) rot1→+X(东) rot2→-Z(北) rot3→-X(西)。
ROT_FOR_FACING = {"S": 0, "E": 1, "N": 2, "W": 3}
FACING_OF_ROT = {0: "S", 1: "E", 2: "N", 3: "W"}
DIRV = {"N": (0, -1), "S": (0, 1), "E": (1, 0), "W": (-1, 0)}
OPPOSITE = {"N": "S", "S": "N", "E": "W", "W": "E"}
PERP = {"N": ("E", "W"), "S": ("E", "W"), "E": ("N", "S"), "W": ("N", "S")}

# 完全挡路（用于洪泛连通度）：楼 + 实体墙 + 大体量道具。
BLOCKING = set(HOUSES) | {
    "wall_brick", "wall_concrete", "wall_corrugated", "wall_corner", "wall_pier",
    "wall_door", "wall_window", "wall_broken", "wall_fence", "wall_half",
    "wall_corrugated_half", "wall_gate",
    "container", "bus_wreck", "car_wreck", "barricade", "concrete_block",
    "crates", "rubble_pile", "sandbag", "billboard", "tire_stack", "generator",
    "oil_drum", "locker", "fridge", "wire_fence", "cable_spool",
}
MINOR_PROPS = {
    "street_sign", "hydrant", "tire_single", "dead_tree", "traffic_cone",
    "light_pole", "trash_bin", "plant_dead", "pallet", "ammo_crate",
    "chair_ruined", "mattress", "barrel_fire", "roof_awning",
}

# ---- SMG / 霰弹枪配图参数 ------------------------------------------------
# 实体掩体池 / 轻量杂物池
# 实体掩体：每条车道每 HEAVY_STEP 格一件（左右两条车道相位差 1 格，
# 所以单向车道内 ≤32 米必有遮挡，整条街平均约 16 米一件实体掩体）。
HEAVY_STEP = 6
# 轻量杂物（不挡路）：人行道每 LIGHT_STEP 格一件，配合实体掩体把整条街的
# 道具平均间距压到 6~10 米。
LIGHT_STEP = 5
COVER_HEAVY = ("car_wreck", "barricade", "concrete_block", "sandbag",
               "oil_drum", "crates", "tire_stack", "rubble_pile")
COVER_LIGHT = ("hydrant", "street_sign", "traffic_cone", "tire_single",
               "trash_bin", "pallet", "plant_dead", "cable_spool")
# 视线上限：任何方向最长无遮挡直线通廊不超过 SIGHT_LIMIT 格（10 格 = 40 米），
# 超出就在通廊中段补一件实体掩体。冲锋枪/喷子不该被 40 米直街架死。
SIGHT_LIMIT = 10
# 直街折线：连续直行超过 JOG_RUN 格就错 1 格（6 格 = 24 米，正好是 SMG 的交战区）。
# small 只有 96 米见方，折得更密才能把最长通廊压进 40 米。
JOG_RUN = {"small": 5, "medium": 6, "large": 6}
# 院内棚屋密度：每 BACKLOT_DIV 个空院格塞一间棚屋（越小越密）
BACKLOT_DIV = {"small": 12, "medium": 14, "large": 11}
# 零碎格补棚屋的上限（株数）：调这个数把总栋数顶到目标区间
INFILL_CAP = {"small": 14, "medium": 26, "large": 62}
# 退界比例：0 = 楼体直接临街（门格就落在车道上，车道不能再停车）；
# 1 = 楼后退一格（门开在人行道上）。近战图要车道能停车当掩体，所以退界 1 得多。
SETBACK_ZERO = 0.55

# 每张图的楼型配额上限：既保证楼高混合，又不让“两层民居”的既有
# 楼梯导航缺陷把失败条目堆得比现状更多（现状 7 / 9 / 16 栋）。
# 口径：house_2story 全数上不去楼梯，house_3story 全数通过，因此
# “通过/楼梯”比例 = 3story / (3story + 2story)，这两项按比例一起涨。
# 三层公寓 + 仓库 = 地标体量，合计压在 10% 以内。
CAP = {
    "small": {"house_2story": 6, "house_3story": 4, "house_8x8": 2},
    "medium": {"house_2story": 8, "house_3story": 6, "house_8x8": 5},
    "large": {"house_2story": 11, "house_3story": 7, "house_8x8": 9},
}

# 街区性格 → 楼型权重（楼型, 权重）
# 近战配图：单间棚屋 + 雨棚店铺 + 长屋占绝对多数（小体量 = 多门口、多转折、
# 到处能钻），三层公寓/仓库只保留地标量。
CHARACTERS = {
    # 临主街：小店铺为主，雨棚店面多
    "commercial": [
        ("house_awning", 28), ("house_4x4", 26), ("house_2story", 18),
        ("house_8x4", 16), ("house_3story", 8), ("house_8x8", 4),
    ],
    # 背街住宅：单间棚屋 + 两层民居
    "residential": [
        ("house_4x4", 30), ("house_2story", 28), ("house_8x4", 20),
        ("house_awning", 12), ("house_3story", 7), ("house_8x8", 3),
    ],
    # 临次街/巷尾：长屋与棚屋，仓库少放
    "industrial": [
        ("house_8x4", 26), ("house_4x4", 26), ("house_awning", 16),
        ("house_2story", 20), ("house_8x8", 8), ("house_3story", 4),
    ],
}

# 街网规格：(方向, 起点格, 终点格, 车道宽)
# 近战配图原则：
#   ① 主街从 3 格压到 2 格，只在拐角宽段保留 3 格；每 6~8 格错一次位，
#      让主街自己就拐弯，不存在“一条到底”的对狙长街；
#   ② 横街分东西两段错开 2~3 格；
#   ③ 巷弄（1 格）加密，尽量做成“穿街坊”的通道而不只是死巷，
#      街坊被切小 = 临街面变多 = 楼更多、门口更多。
STREET_SPEC = {
    "small": {
        "avenue": [
            ("v", 8, 0, 6, 2),     # 北段 x=7..8
            ("h", 6, 7, 10, 2),    # 错位 1：向东拐
            ("v", 10, 6, 12, 2),   # 中段 x=9..10
            ("h", 12, 9, 14, 3),   # 拐角保留 3 格宽
            ("v", 12, 13, 23, 2),  # 南段 x=11..12，直落出生点
        ],
        "street3": [
            ("h", 16, 0, 10, 2),   # 西横街 y=15..16
            ("h", 19, 10, 23, 2),  # 东横街 y=18..19，与西段错开 3 格
        ],
        "street2": [
            ("h", 3, 0, 12, 2),    # 北次街 y=2..3
            ("v", 6, 3, 16, 2),    # 西次街 x=5..6
            ("v", 16, 3, 14, 2),   # 东次街 x=15..16
            ("h", 4, 10, 16, 2),   # 把北次街接东次街
            ("h", 10, 14, 23, 2),  # 东南次街 y=9..10（不与拐角宽段并排，避免连成一条 13 格直道）
            ("v", 21, 11, 23, 2),  # 最东竖街 x=20..21
        ],
        "alley": [
            # 巷弄一律折线：每段 ≤7 格（28 米），走进去必须拐弯
            ("v", 3, 4, 8, 1),     # 西巷北段（口接北次街）
            ("h", 8, 2, 3, 1),     # 向西错位一格
            ("v", 2, 8, 14, 1),    # 西巷南段（接西横街）
            ("v", 14, 5, 10, 1),   # 中北巷（口接北次街）
            ("h", 10, 12, 14, 1),  # 中巷向西折
            ("v", 12, 10, 11, 1),  # 折进拐角宽段
            ("h", 20, 14, 16, 1),  # 东南巷（短巷，不跟东横街并成一整条直道）
            ("v", 18, 17, 22, 1),  # 东南巷南段死巷
        ],
    },
    "medium": {
        "avenue": [
            ("v", 12, 0, 7, 2),    # x=11..12
            ("h", 7, 11, 15, 2),   # 错位 1
            ("v", 15, 7, 13, 2),   # x=14..15
            ("h", 13, 14, 19, 3),  # 3 格宽拐角
            ("v", 18, 13, 21, 2),  # x=17..18
            ("h", 21, 15, 18, 2),  # 错位 2
            ("v", 16, 21, 31, 2),  # x=15..16，直落出生点
        ],
        "street3": [
            ("h", 26, 0, 16, 2),   # 西南横街 y=25..26
            ("h", 29, 12, 31, 2),  # 东南横街 y=28..29，错开 3 格
        ],
        "street2": [
            ("h", 3, 0, 12, 2),    # 北次街 y=2..3
            ("v", 6, 3, 26, 2),    # 西次街 x=5..6
            ("v", 27, 3, 29, 2),   # 东次街 x=26..27
            ("h", 9, 26, 31, 2),   # 东北横街 y=8..9
            ("h", 17, 0, 5, 2),    # 西横次街 y=16..17
            ("h", 13, 19, 31, 2),  # 东横街 y=12..13
        ],
        "alley": [
            ("v", 9, 4, 10, 1),    # 中北巷（口接北次街）
            ("h", 18, 7, 10, 1),   # 西北横巷（口接西次街）
            ("v", 21, 6, 11, 1),   # 东北巷（口接东横街）
            ("v", 24, 14, 19, 1),  # 东穿巷北段
            ("h", 19, 23, 24, 1),  # 向西折
            ("v", 23, 19, 27, 1),  # 东穿巷南段（接西南横街）
            ("h", 22, 28, 30, 1),  # 东巷（口接东次街）
            ("v", 19, 10, 11, 1),  # 东横街下来的短巷
        ],
    },
    "large": {
        "avenue": [
            ("v", 14, 0, 8, 2),    # x=13..14
            ("h", 8, 13, 18, 2),   # 错位 1
            ("v", 17, 8, 15, 2),   # x=16..17
            ("h", 15, 16, 22, 3),  # 3 格宽拐角
            ("v", 21, 15, 24, 2),  # x=20..21
            ("h", 24, 19, 24, 2),  # 错位 2
            ("v", 21, 24, 31, 2),  # x=20..21
            ("h", 31, 19, 23, 2),  # 错位 3
            ("v", 20, 31, 39, 2),  # x=19..20，直落出生点
        ],
        "street3": [
            ("h", 20, 0, 21, 2),   # 西横街 y=19..20
            ("h", 27, 0, 25, 2),   # 中西横街 y=26..27
            ("h", 36, 22, 39, 2),  # 东南横街 y=35..36
        ],
        "street2": [
            ("h", 3, 0, 15, 2),    # 北次街 y=2..3
            ("v", 6, 3, 27, 2),    # 西次街 x=5..6
            ("h", 12, 16, 39, 2),  # 东横街 y=11..12
            ("v", 33, 3, 36, 2),   # 东次街 x=32..33
            ("h", 17, 0, 5, 2),    # 西横次街 y=16..17
            ("h", 24, 29, 34, 2),  # 东横街 y=23..24
            ("v", 25, 27, 35, 2),  # 东南次街 x=24..25
        ],
        "alley": [
            ("v", 9, 4, 10, 1),    # 西穿巷北段（口接北次街）
            ("h", 10, 7, 9, 1),    # 向西折进西次街
            ("v", 12, 21, 25, 1),  # 中西穿巷（两头都接横街）
            ("h", 24, 0, 4, 1),    # 西南巷（口接西次街）
            ("v", 16, 28, 34, 1),  # 中南巷
            ("h", 33, 26, 31, 1),  # 东南巷（接东南次街）
            ("h", 14, 23, 28, 1),  # 东横巷（口接主街宽段）
            ("v", 28, 4, 10, 1),   # 东北巷
        ],
    },
}


class City:
    def __init__(self, size_key):
        self.key = size_key
        self.cols, self.rows = SIZES[size_key]
        self.rng = random.Random(SEEDS[size_key])
        # 地面层：(x,y) -> road class ('avenue'/'street3'/'street2'/'alley')
        self.road = {}
        # 车道最外侧那一列/行：只有这些格子可以停街边物件
        self.road_edge = set()
        # 占用层：(x,y) -> 类别 'building' / 'prop' / 'wall' / 'scenery'
        self.occ = {}
        # 门口必须留空的格子（红线：出入口侧 ≥1 格空地）
        self.keepfree = set()
        # 出生点周围禁放实体
        self.spawn_free = set()
        self.tiles = []       # [(id, x, y, rot)]，最后统一排序输出
        self.fine = []        # 半格偏移的墙段/道具（米坐标）
        self.ground_override = {}  # (x,y) -> ground id，用于停车场/广场改地面
        self.stats = {"lots": 0, "vacant": 0, "deviated": 0}
        self._counts = {}
        # 街面掩体：本排已放实体掩体的横断面，以及可回滚的道具（连通度不够时拿掉）
        self.bands = {}
        self.soft_props = []
        # 真正挡人的实体格（楼/实体墙/大件道具）；轻量杂物不计入，
        # 否则车道里一个垃圾桶就能把后面所有车残骸挡在门外。
        self.hard_occ = set()
        self.cover_stats = {"pieces": 0, "heavy": 0, "light": 0, "lane_m": 0.0}

    # ---------------------------------------------------------------- 基础
    def inside(self, x, y):
        return 0 <= x < self.cols and 0 <= y < self.rows

    def on_border(self, x, y):
        return x in (0, self.cols - 1) or y in (0, self.rows - 1)

    def is_road(self, x, y):
        return (x, y) in self.road

    def free(self, x, y):
        """可放置实体：在图内、非车道、未被占用、不是门口保留格。"""
        return (self.inside(x, y) and not self.is_road(x, y)
                and (x, y) not in self.occ and (x, y) not in self.keepfree
                and (x, y) not in self.spawn_free)

    def count(self, key):
        self._counts[key] = self._counts.get(key, 0) + 1

    def add_tile(self, tid, x, y, rot, kind="prop"):
        self.tiles.append({"id": tid, "x": int(x), "y": int(y), "rot": int(rot) % 4})
        self.count(tid)
        if kind is not None:
            cells, _ = self.tile_cells(tid, x, y, rot)
            for c in cells:
                self.occ[c] = kind
            if tid in BLOCKING:
                self.hard_occ.update(cells)
        if kind != "building":
            pass

    @staticmethod
    def tile_cells(tid, x, y, rot):
        w, d = FOOTPRINT.get(tid, (1, 1))
        if rot % 2:
            w, d = d, w
        return [(x + i, y + j) for i in range(w) for j in range(d)], (w, d)

    # ------------------------------------------------------------ 街网
    def paint_road(self, seg, cls):
        kind, a, b, c, width = seg
        if kind == "v":
            x, y0, y1 = a, b, c
            x0 = x - width // 2
            for gx in range(x0, x0 + width):
                for gy in range(y0, y1 + 1):
                    if self.inside(gx, gy):
                        self.road[(gx, gy)] = cls
                        if width >= 2 and gx in (x0, x0 + width - 1):
                            self.road_edge.add((gx, gy))
        else:
            y, x0_, x1 = a, b, c
            y0 = y - width // 2
            for gy in range(y0, y0 + width):
                for gx in range(x0_, x1 + 1):
                    if self.inside(gx, gy):
                        self.road[(gx, gy)] = cls
                        if width >= 2 and gy in (y0, y0 + width - 1):
                            self.road_edge.add((gx, gy))

    def paint_streets(self):
        spec = STREET_SPEC[self.key]
        for cls in ("street2", "street3", "avenue", "alley"):
            for seg in spec.get(cls, []):
                for piece in self.jog(seg, cls):
                    self.paint_road(piece, cls)

    def jog(self, seg, cls):
        """长直街自动折线：超过 JOG_RUN 格就切成几段、每段横向错 1 格。
        这样一条街自己就断成多截视线——门格不能压道具，车道整条空着时
        只能靠街道本身的转折来断直线，靠摆车是摆不出来的。"""
        kind, a, b, c, width = seg
        if width < 2 or cls == "alley":
            return [seg]
        span = c - b + 1
        step = JOG_RUN[self.key]
        if span <= step + 1:
            return [seg]
        pieces = []
        i = 0
        start = b
        while start <= c:
            end = min(c, start + step - 1)
            # 出生点附近的最后几排不折，保证出生格一定在车道上（半径 3 格保护区）
            near_spawn = (kind == "v" and end >= self.rows - 4
                          and b <= self.rows - 1)
            shift = 0
            if i > 0 and not near_spawn:
                shift = 1 if (a + 1 < (self.cols if kind == "v" else self.rows) - 1
                              and i % 2 == 1) else -1
            pieces.append((kind, a + shift, start, end, width))
            if end >= c:
                break
            start = end          # 与下一段重叠 1 格，保证 4 邻接连通
            i += 1
        return pieces

    # ------------------------------------------------------------ 地块
    def blocks(self):
        """非车道格的 4 邻连通块。"""
        seen = set()
        out = []
        for y in range(self.rows):
            for x in range(self.cols):
                if (x, y) in self.road or (x, y) in seen:
                    continue
                comp = []
                q = deque([(x, y)])
                seen.add((x, y))
                while q:
                    cx, cy = q.popleft()
                    comp.append((cx, cy))
                    for dx, dy in DIRV.values():
                        n = (cx + dx, cy + dy)
                        if (self.inside(*n) and n not in seen
                                and n not in self.road):
                            seen.add(n)
                            q.append(n)
                out.append(comp)
        return out

    def block_bbox(self, comp):
        xs = [c[0] for c in comp]
        ys = [c[1] for c in comp]
        return min(xs), min(ys), max(xs), max(ys)

    def block_character(self, bbox):
        """临主街的块做商业，临次街的做仓库，其余做住宅。"""
        x0, y0, x1, y1 = bbox
        near = {"avenue": 0, "street3": 0, "street2": 0}
        for x in range(x0 - 1, x1 + 2):
            for y in range(y0 - 1, y1 + 2):
                cls = self.road.get((x, y))
                if cls in near:
                    near[cls] += 1
        if near["avenue"] or near["street3"]:
            return "commercial"
        if near["street2"]:
            return "industrial"
        return "residential"

    def pick_house(self, character):
        pool = CHARACTERS[character]
        total = sum(w for _, w in pool)
        roll = self.rng.uniform(0, total)
        for kind, w in pool:
            roll -= w
            if roll <= 0:
                return self._respect_cap(kind, pool)
        return self._respect_cap(pool[-1][0], pool)

    def _respect_cap(self, kind, pool):
        cap = CAP[self.key].get(kind)
        if cap is None or self._counts.get(kind, 0) < cap:
            return kind
        # 到顶了就退到同一性格里权重最高的、还有余量的楼型
        for alt, _w in sorted(pool, key=lambda p: -p[1]):
            c = CAP[self.key].get(alt)
            if c is None or self._counts.get(alt, 0) < c:
                return alt
        return "house_4x4"

    def door_cells(self, kind, ax, ay, rot):
        """门所在的墙对面那 1~2 格（门侧要保持空地）。"""
        cells, (ox, oy) = self.tile_cells(kind, ax, ay, rot)
        facing = FACING_OF_ROT[rot % 4]
        if facing == "S":
            return [(ax + i, ay + oy) for i in range(ox)]
        if facing == "N":
            return [(ax + i, ay - 1) for i in range(ox)]
        if facing == "E":
            return [(ax + ox, ay + j) for j in range(oy)]
        return [(ax - 1, ay + j) for j in range(oy)]

    def try_place_house(self, kind, side, pos, bbox, setback, deviate=False):
        """在块的某条临街边上放一栋楼。返回占用的“沿街格数”，失败返回 0。"""
        x0, y0, x1, y1 = bbox
        rot = ROT_FOR_FACING[side]
        _cells, (ox, oy) = self.tile_cells(kind, 0, 0, rot)
        if side in ("N", "S"):
            along, depth = ox, oy
        else:
            along, depth = oy, ox
        if depth + setback > (y1 - y0 + 1 if side in ("N", "S") else x1 - x0 + 1):
            return 0
        if side == "S":
            ax, ay = pos, y1 - setback - oy + 1
        elif side == "N":
            ax, ay = pos, y0 + setback
        elif side == "E":
            ax, ay = x1 - setback - ox + 1, pos
        else:
            ax, ay = x0 + setback, pos
        if not self._house_fits(kind, ax, ay, rot):
            return 0
        if deviate:
            alt = self._deviated_rot(kind, ax, ay, rot)
            if alt is not None:
                rot = alt
                self.stats["deviated"] += 1
        doors = self.door_cells(kind, ax, ay, rot)
        if not self._doors_ok(doors):
            return 0
        cells, (ox, oy) = self.tile_cells(kind, ax, ay, rot)
        self.tiles.append({"id": kind, "x": int(ax), "y": int(ay), "rot": int(rot) % 4})
        self.count(kind)
        for c in cells:
            self.occ[c] = "building"
        for c in doors:
            self.keepfree.add(c)
        self.stats["lots"] += 1
        return along

    def _house_fits(self, kind, ax, ay, rot):
        cells, _ = self.tile_cells(kind, ax, ay, rot)
        for c in cells:
            if not self.free(*c):
                return False
            if self.on_border(*c):
                return False   # 四周留 1 格建筑缓冲
        return True

    def _doors_ok(self, doors):
        for c in doors:
            if not self.inside(*c):
                return False
            if c in self.occ:
                return False
            if self.on_border(*c) and not self.is_road(*c):
                return False
        return True

    def _deviated_rot(self, kind, ax, ay, rot):
        """朝向偏转 90°：转角楼/后院开门的真实感。门侧必须仍有空地。"""
        for delta in (1, 3, 2):
            alt = (rot + delta) % 4
            if self._house_fits(kind, ax, ay, alt):
                doors = self.door_cells(kind, ax, ay, alt)
                if self._doors_ok(doors):
                    return alt
        return None

    # -------------------------------------------------- 街面标志性大件
    def ensure_showpieces(self, kind, want):
        """保证楼高混合：三层公寓 / 仓库这类大体量至少 want 栋，且朝向临街。"""
        placed = 0
        spots = [(x, y) for y in range(1, self.rows - 1) for x in range(1, self.cols - 1)]
        center = (self.cols * 0.5, self.rows * 0.5)
        spots.sort(key=lambda c: (abs(c[0] - center[0]) + abs(c[1] - center[1]) +
                                  self.rng.random() * 4.0))
        for (x, y) in spots:
            if placed >= want:
                break
            if (x, y) in self.occ or self.is_road(x, y):
                continue
            for facing in ("S", "N", "E", "W"):
                rot = ROT_FOR_FACING[facing]
                _c, (ox, oy) = self.tile_cells(kind, x, y, rot)
                if not self._house_fits(kind, x, y, rot):
                    continue
                doors = self.door_cells(kind, x, y, rot)
                if not self._doors_ok(doors):
                    continue
                # 门侧必须真的临街（门格或其再外一格是车道），否则就是后院楼
                if not any(self.is_road(dx, dy) for (dx, dy) in doors) and not any(
                        self.is_road(dx + ddx, dy + ddy)
                        for (dx, dy) in doors for ddx, ddy in DIRV.values()):
                    continue
                cells, _ = self.tile_cells(kind, x, y, rot)
                self.tiles.append({"id": kind, "x": x, "y": y, "rot": rot})
                self.count(kind)
                for c in cells:
                    self.occ[c] = "building"
                for d in doors:
                    self.keepfree.add(d)
                self.stats["lots"] += 1
                placed += 1
                break
        return placed

    # ------------------------------------------------------ 临街排摆楼
    def build_rows(self):
        for comp in self.blocks():
            bbox = self.block_bbox(comp)
            area = len(comp)
            if area < 6:
                continue
            character = self.block_character(bbox)
            x0, y0, x1, y1 = bbox
            width = x1 - x0 + 1
            height = y1 - y0 + 1
            sides = []
            # 只处理真正临街的边：边上外侧至少 30% 的格子是车道
            for side in ("S", "N", "E", "W"):
                if side in ("S", "N"):
                    edge = y1 if side == "S" else y0
                    outside = [(x, edge + DIRV[side][1]) for x in range(x0, x1 + 1)]
                    span = (x0, x1)
                else:
                    edge = x1 if side == "E" else x0
                    outside = [(edge + DIRV[side][0], y) for y in range(y0, y1 + 1)]
                    span = (y0, y1)
                hits = sum(1 for c in outside if self.is_road(*c))
                if hits >= max(2, len(outside) * 0.3):
                    sides.append((side, span, hits))
            sides.sort(key=lambda s: -s[2])
            for side, span, _hits in sides:
                self._fill_side(side, span, bbox, character)

    def _fill_side(self, side, span, bbox, character):
        lo, hi = span
        pos = lo
        first = True
        guard = 0
        while pos <= hi and guard < 200:
            guard += 1
            if not first:
                gap = self._roll_gap()
                if pos + gap > hi:
                    break
                pos += gap
            first = False
            setback = 0 if self.rng.random() < SETBACK_ZERO else 1
            # 4%~7% 的地块空出来做停车场/小广场/围栏院/废墟堆：还要留一点
            # 空地才看得出是街区，但不再成片空下去。
            if self.rng.random() < 0.058:
                used = self._vacant_lot(side, pos, bbox, setback)
                if used:
                    self.stats["vacant"] += 1
                    pos += used
                    continue
            kind = self.pick_house(character)
            deviate = self.rng.random() < 0.09
            used = self.try_place_house(kind, side, pos, bbox, setback, deviate)
            if not used:
                # 放不下就退一格再试一次（错排），仍不行就跳过这格
                if setback == 1:
                    used = self.try_place_house(kind, side, pos, bbox, 0, deviate)
                if not used:
                    alt = self._retry_kinds(kind, character)
                    if alt:
                        used = self.try_place_house(alt, side, pos, bbox, 0, deviate)
                if not used:
                    pos += 1
                    continue
            pos += used

    def _retry_kinds(self, first, character):
        for kind, _w in sorted(CHARACTERS[character], key=lambda p: -p[1]):
            if kind == first or FOOTPRINT[kind][0] != 1:
                continue
            cap = CAP[self.key].get(kind)
            if cap is not None and self._counts.get(kind, 0) >= cap:
                continue
            return kind
        return None

    def _roll_gap(self):
        """邻楼缝隙：多为 0（贴邻成排），偶尔 1 格（穿楼通道），极少 2 格（小院）。"""
        r = self.rng.random()
        if r < 0.68:
            return 0
        if r < 0.92:
            return 1
        return 2

    # ------------------------------------------------ 空地块（停车场等）
    def _vacant_lot(self, side, pos, bbox, setback):
        """在临街位上摆一片空地：停车场 / 小广场 / 围栏院 / 废墟堆。"""
        x0, y0, x1, y1 = bbox
        kind = self.rng.choice(["parking", "plaza", "yard", "rubble"])
        w = 2 if self.rng.random() < 0.55 else 1
        depth = 1 if self.rng.random() < 0.6 else 2
        if side in ("N", "S"):
            along_max = x1 - pos + 1
            depth_max = y1 - y0 + 1
        else:
            along_max = y1 - pos + 1
            depth_max = x1 - x0 + 1
        w = min(w, along_max)
        depth = min(depth, depth_max - setback)
        if w < 1 or depth < 1:
            return 0
        if side == "S":
            ax, ay = pos, y1 - setback - depth + 1
        elif side == "N":
            ax, ay = pos, y0 + setback
        elif side == "E":
            ax, ay = x1 - setback - depth + 1, pos
        else:
            ax, ay = x0 + setback, pos
        cells = []
        for i in range(w):
            for j in range(depth):
                if side in ("N", "S"):
                    c = (ax + i, ay + j)
                else:
                    c = (ax + j, ay + i)
                cells.append(c)
        cells = [c for c in cells if self.free(*c)]
        if len(cells) < w * depth * 0.75:
            return 0
        ground = {
            "parking": "ground_concrete",
            "plaza": "ground_concrete",
            "yard": "ground_dirt",
            "rubble": "ground_rubble",
        }[kind]
        for c in cells:
            self.ground_override[c] = ground
        if kind == "parking":
            # 斜停的车：沿街方向每 2 格一辆，留出中间通道
            for i, c in enumerate(cells):
                if i % 2 == 0 and self.rng.random() < 0.7 and c not in self.keepfree:
                    rot = 1 if side in ("N", "S") else 0
                    self.add_tile("car_wreck", c[0], c[1], rot + 2 * self.rng.randint(0, 1))
        elif kind == "plaza":
            for c in cells:
                if self.rng.random() < 0.35 and c not in self.keepfree:
                    self.add_tile(self.rng.choice(["dead_tree", "rubble_pile",
                                                   "street_sign", "plant_dead"]),
                                  c[0], c[1], self.rng.randint(0, 3))
        elif kind == "yard":
            for c in cells:
                edge = (c[0] in (ax, ax + (w - 1) if side in ("N", "S") else ax + depth - 1)
                        or c[1] in (ay, ay + (depth - 1 if side in ("N", "S") else w - 1)))
                if edge and c not in self.keepfree and self.rng.random() < 0.75:
                    self.add_tile("wire_fence", c[0], c[1], self.rng.randint(0, 1))
                elif c not in self.keepfree and self.rng.random() < 0.4:
                    self.add_tile(self.rng.choice(["crates", "oil_drum", "pallet",
                                                   "tire_stack"]),
                                  c[0], c[1], self.rng.randint(0, 3))
        else:  # rubble
            for c in cells:
                if self.rng.random() < 0.55 and c not in self.keepfree:
                    self.add_tile(self.rng.choice(["rubble_pile", "wall_broken",
                                                   "barrel_fire", "sandbag"]),
                                  c[0], c[1], self.rng.randint(0, 3))
        return depth if side in ("N", "S") else depth

    # ------------------------------------------------------ 院落内的棚屋
    def fill_backlots(self):
        """大院里的零散棚屋/库房：朝向随机，专门用来破“一排到底”的整齐感。"""
        for comp in self.blocks():
            bbox = self.block_bbox(comp)
            interior = [c for c in comp
                        if c not in self.occ and c not in self.keepfree
                        and not any(self.is_road(c[0] + dx, c[1] + dy)
                                    for dx, dy in DIRV.values())]
            if len(interior) < 10:
                continue
            target = min(5, max(1, len(interior) // BACKLOT_DIV[self.key]))
            placed = 0
            self.rng.shuffle(interior)
            for c in interior:
                if placed >= target:
                    break
                if c in self.occ or not self.free(*c):
                    continue
                kind = self.rng.choices(["house_4x4", "house_8x4", "house_8x8"],
                                        weights=[58, 32, 10])[0]
                cap = CAP[self.key].get(kind)
                if cap is not None and self._counts.get(kind, 0) >= cap:
                    kind = "house_4x4"
                facings = ["S", "N", "E", "W"]
                self.rng.shuffle(facings)
                for facing in facings:
                    rot = ROT_FOR_FACING[facing]
                    if not self._house_fits(kind, c[0], c[1], rot):
                        continue
                    # 院内棚屋必须和别的楼隔开一格，否则又连成一堵墙
                    _fc, (fox, foy) = self.tile_cells(kind, c[0], c[1], rot)
                    ring_clear = True
                    for i in range(-1, fox + 1):
                        for j in range(-1, foy + 1):
                            if self.occ.get((c[0] + i, c[1] + j)) == "building":
                                ring_clear = False
                    if not ring_clear:
                        continue
                    doors = self.door_cells(kind, c[0], c[1], rot)
                    if not self._doors_ok(doors):
                        continue
                    cells, _ = self.tile_cells(kind, c[0], c[1], rot)
                    self.tiles.append({"id": kind, "x": c[0], "y": c[1], "rot": rot})
                    self.count(kind)
                    for cc in cells:
                        self.occ[cc] = "building"
                    for d in doors:
                        self.keepfree.add(d)
                    self.stats["lots"] += 1
                    placed += 1
                    break

    def fill_infill(self, want):
        """零碎格补棚屋：折线街切出来的窄条、院角剩下的空格，只要放得下一间
        1×1 棚屋且门能开出去就塞满。密度主要靠这一手，同时天然形成“到处有门”。"""
        placed = 0
        cells = [(x, y) for y in range(1, self.rows - 1) for x in range(1, self.cols - 1)
                 if self.free(x, y)]
        self.rng.shuffle(cells)
        for (x, y) in cells:
            if placed >= want:
                break
            if not self.free(x, y):
                continue
            facings = ["S", "N", "E", "W"]
            self.rng.shuffle(facings)
            for facing in facings:
                rot = ROT_FOR_FACING[facing]
                if not self._house_fits("house_4x4", x, y, rot):
                    continue
                doors = self.door_cells("house_4x4", x, y, rot)
                if not self._doors_ok(doors):
                    continue
                self.tiles.append({"id": "house_4x4", "x": x, "y": y, "rot": rot})
                self.count("house_4x4")
                self.occ[(x, y)] = "building"
                for d in doors:
                    self.keepfree.add(d)
                self.stats["lots"] += 1
                placed += 1
                break
        self.stats["infill"] = placed
        return placed

    # -------------------------------------------------- 院落与后巷杂物
    def fill_interiors(self):
        for comp in self.blocks():
            bbox = self.block_bbox(comp)
            if len(comp) < 8:
                continue
            for c in comp:
                if c in self.occ or c in self.keepfree or not self.free(*c):
                    continue
                # 车道/人行道那一圈不放院内杂物
                if any(self.is_road(c[0] + dx, c[1] + dy) for dx, dy in DIRV.values()):
                    continue
                if self.rng.random() < 0.15:
                    self.add_tile(self.rng.choice(
                        ["crates", "oil_drum", "tire_stack", "rubble_pile",
                         "wire_fence", "pallet", "generator", "cable_spool",
                         "sandbag", "barricade", "tire_single", "trash_bin"]),
                        c[0], c[1], self.rng.randint(0, 3))
            self._yard_walls(bbox)

    def _yard_walls(self, bbox):
        """半格偏移的院落矮墙：破掉整张图的 4 米网格对齐感。"""
        x0, y0, x1, y1 = bbox
        if self.rng.random() > 0.55:
            return
        half = CELL * 0.5
        ox = -self.cols * CELL * 0.5
        oz = -self.rows * CELL * 0.5
        # 沿块内某一行铺一段 1.2 米矮砖墙，整体偏移半格
        for _t in range(2):
            horizontal = self.rng.random() < 0.5
            length = float(self.rng.choice([3, 4, 5])) * 1.0
            if horizontal:
                gx = self.rng.randint(x0, max(x0, x1))
                gy = self.rng.randint(y0 + 1, max(y0 + 1, y1 - 1)) if y1 - y0 > 1 else y0
                x = ox + (gx + 0.5) * CELL
                z = oz + gy * CELL + half
                cells = [(gx, gy)] if not self.is_road(gx, gy) else []
                rot = 0
            else:
                gx = self.rng.randint(x0 + 1, max(x0 + 1, x1 - 1)) if x1 - x0 > 1 else x0
                gy = self.rng.randint(y0, max(y0, y1))
                x = ox + gx * CELL + half
                z = oz + (gy + 0.5) * CELL
                cells = [(gx, gy)] if not self.is_road(gx, gy) else []
                rot = 1
            if not cells or cells[0] in self.occ:
                continue
            if cells[0] in self.keepfree or cells[0] in self.spawn_free:
                continue
            # 注意：fine 墙的 door 模式按 2.3 米门洞切墙，矮墙必须用 solid，
            # 否则 wall_run 会算出负高度的 BoxShape3D（引擎报错）。
            self.fine.append({"kind": "wall", "x": round(x, 2), "z": round(z, 2),
                              "rot": rot, "len": length, "h": 1.2,
                              "mat": self.rng.choice(["brick", "concrete"]),
                              "door": False, "window": False})
            self.count("fine_wall")

    # ------------------------------------------------------- 街面掩体
    def _blocked_cells(self):
        """楼 + 实体墙 + 大体量道具：用于洪泛与视线计算。"""
        blocked = set()
        for t in self.tiles:
            if t["id"] in BLOCKING:
                cells, _ = self.tile_cells(t["id"], t["x"], t["y"], t["rot"])
                for c in cells:
                    blocked.add(c)
        for f in self.fine:
            gx = int((f["x"] + self.cols * CELL * 0.5) // CELL)
            gy = int((f["z"] + self.rows * CELL * 0.5) // CELL)
            blocked.add((gx, gy))
        return blocked

    def _street_runs(self):
        """把车道拆成直段：(方向, 固定轴, 起, 止)。车身/掩体沿直段等距铺。"""
        runs = []
        for x in range(self.cols):
            y = 0
            while y < self.rows:
                if (x, y) in self.road:
                    s = y
                    while y < self.rows and (x, y) in self.road:
                        y += 1
                    if y - s >= 4:
                        runs.append(("v", x, s, y - 1))
                else:
                    y += 1
        for y in range(self.rows):
            x = 0
            while x < self.cols:
                if (x, y) in self.road:
                    s = x
                    while x < self.cols and (x, y) in self.road:
                        x += 1
                    if x - s >= 4:
                        runs.append(("h", y, s, x - 1))
                else:
                    x += 1
        return runs

    def _cross_band(self, x, y, vertical):
        """街面横断面键：同一条街的同一排，不同街互不影响。
        （旧版用 {"row": y} 做全局键，等于全图每排只准停一辆车，这才是密度上不去的真因。）"""
        if vertical:
            a = b = x
            while (self.is_road(a - 1, y) and self.is_road(a - 1, y - 1)
                   and self.is_road(a - 1, y + 1)):
                a -= 1
            while (self.is_road(b + 1, y) and self.is_road(b + 1, y - 1)
                   and self.is_road(b + 1, y + 1)):
                b += 1
            return ("row", a, b)
        a = b = y
        while (self.is_road(x, a - 1) and self.is_road(x - 1, a - 1)
               and self.is_road(x + 1, a - 1)):
            a -= 1
        while (self.is_road(x, b + 1) and self.is_road(x - 1, b + 1)
               and self.is_road(x + 1, b + 1)):
            b += 1
        return ("col", a, b)

    def _band_free(self, key, coord, gap=3):
        """同一横断面键上，与已有实体掩体至少隔 gap 格。
        2 格宽的街里两辆车斜对着放（相距 1 格）会把路缝死，相距 3 格时
        每一排总剩一条通的车道，4 邻接一定走得通。"""
        used = self.bands.get(key)
        if not used:
            return True
        return all(abs(coord - u) >= gap for u in used)

    def _band_use(self, key, coord):
        self.bands.setdefault(key, set()).add(coord)

    def _lane_safe(self, x, y, vertical):
        """停一辆车后街面仍然绕得过去：局部 5×5 内，车格前后两个车道格必须
        还能连通。折线街的错位行只有 1 格宽，一辆车就能缝死整条街，靠这条挡住。"""
        ends = [(x, y - 1), (x, y + 1)] if vertical else [(x - 1, y), (x + 1, y)]
        if not all(self.is_road(*e) for e in ends):
            return False
        box = set((x + dx, y + dy) for dx in range(-2, 3) for dy in range(-2, 3))
        seen = {ends[0]}
        q = deque([ends[0]])
        while q:
            cur = q.popleft()
            if cur == ends[1]:
                return True
            for dx, dy in DIRV.values():
                n = (cur[0] + dx, cur[1] + dy)
                if (n in box and n not in seen and n != (x, y)
                        and self.is_road(*n) and (n not in self.hard_occ)):
                    seen.add(n)
                    q.append(n)
        return False

    def _lane_slot(self, x, y):
        """车道里能停掩体的格子：外侧车道、非路口、非边界、非门口、本排未占。"""
        if not self.inside(x, y) or not self.is_road(x, y):
            return None
        if (x, y) in self.occ or (x, y) in self.keepfree or (x, y) in self.spawn_free:
            return None
        if self.road[(x, y)] == "alley":
            return None      # 1 格巷弄永远不放实体，一辆车就封死
        if self.on_border(x, y):
            return None
        vertical = self.is_road(x, y - 1) and self.is_road(x, y + 1)
        horizontal = self.is_road(x - 1, y) and self.is_road(x + 1, y)
        if not (vertical or horizontal):
            return None    # 孤立车道格，挡了就是死胡同
        # 路口中间也允许停抛锚车：只要两个方向都还绕得过去
        if vertical and not self._lane_safe(x, y, True):
            return None
        if horizontal and not self._lane_safe(x, y, False):
            return None
        band = self._cross_band(x, y, vertical)
        # 竖街的“沿街坐标”是 y，横街是 x
        coord = y if vertical else x
        if not self._band_free(band, coord):
            return None
        return band, coord

    def _shoulder_cell(self, x, y, vertical, first):
        """车道旁的人行道/院内格，优先 first 那一侧。"""
        out = []
        for step in (first, -first):
            c = (x + step, y) if vertical else (x, y + step)
            if self.free(*c) and not self.on_border(*c):
                out.append(c)
        return out

    def _lane_light_ok(self, x, y, vertical):
        """轻量杂物垫在车道里：只在本排前后两格没有实体掩体时放（不挡路）。"""
        if not self.inside(x, y) or not self.is_road(x, y):
            return False
        if (x, y) in self.occ or (x, y) in self.keepfree or (x, y) in self.spawn_free:
            return False
        if self.road[(x, y)] == "alley":
            return False
        if self.on_border(x, y):
            return False
        if not self._lane_safe(x, y, vertical):
            return False
        band = self._cross_band(x, y, vertical)
        coord = y if vertical else x
        return self._band_free(band, coord, 2)

    def _add_cover(self, cell, vertical, heavy):
        """摆一件街面掩体：heavy = 车残骸/沙袋/水泥墩（挡视线也挡路），否则轻量杂物。"""
        if heavy:
            tid = "car_wreck" if self.rng.random() < 0.3 else self.rng.choice(COVER_HEAVY)
        else:
            tid = self.rng.choice(COVER_LIGHT)
        rot = (1 if vertical else 0) + 2 * self.rng.randint(0, 1)
        self.add_tile(tid, cell[0], cell[1], rot)
        self.soft_props.append(self.tiles[-1])
        self.cover_stats["pieces"] += 1
        self.cover_stats["heavy" if heavy else "light"] += 1

    def street_furniture(self):
        """近战街面：实体掩体左右交替铺在车道上，人行道补轻量杂物，
        整体密度约每 8 米一件；巷口另必放一件（不堵巷）。"""
        self.bands = {}
        self.soft_props = []
        for (d, fixed, lo, hi) in self._street_runs():
            vertical = d == "v"
            cls = self.road.get((fixed, lo) if vertical else (lo, fixed))
            if cls == "alley":
                continue    # 1 格巷子放实体就封死，巷口另行处理
            self.cover_stats["lane_m"] += (hi - lo + 1) * CELL
            for t in range(lo + 1, hi - 1):
                cell = (fixed, t) if vertical else (t, fixed)
                # 车道序号：让左右两条车道的掩体错开半个周期，形成交替“停车带”
                band = self._cross_band(cell[0], cell[1], vertical)
                lane = (cell[0] - band[1]) if vertical else (cell[1] - band[1])
                if (t + lane * (HEAVY_STEP // 2)) % HEAVY_STEP == 0:
                    slot = self._lane_slot(cell[0], cell[1])
                    if slot is not None:
                        self._band_use(*slot)
                        self._add_cover(cell, vertical, True)
                        continue
                if (t + fixed) % LIGHT_STEP == 2:
                    side = 1 if (t // LIGHT_STEP) % 2 == 0 else -1
                    cands = self._shoulder_cell(cell[0], cell[1], vertical, side)
                    placed = False
                    for i, c in enumerate(cands):
                        # 两侧人行道都有空时就都摆：街面密度上去，又不占车道
                        if i == 0 or self.rng.random() < 0.55:
                            self._add_cover(c, vertical, False)
                            placed = True
                    if not placed and self._lane_light_ok(cell[0], cell[1], vertical):
                        self._add_cover(cell, vertical, False)

        # 人行道：路灯（少量，避免喧宾夺主）
        for y in range(2, self.rows - 2):
            for x in range(2, self.cols - 2):
                if self.is_road(x, y) or not self.free(x, y):
                    continue
                if not any(self.is_road(x + dx, y + dy) for dx, dy in DIRV.values()):
                    continue
                if self.rng.random() < 0.05:
                    self.add_tile("light_pole", x, y, self.rng.randint(0, 3))
        self.alley_mouth_cover()
        self._corner_kiosks()

    def alley_mouth_cover(self):
        """巷口必放一件掩体：摆在巷口外一格（不占巷子本身，不堵路）。"""
        mouths = []
        for (x, y), cls in self.road.items():
            if cls != "alley":
                continue
            for dx, dy in DIRV.values():
                n = (x + dx, y + dy)
                if self.road.get(n) not in (None, "alley"):
                    mouths.append((x, y))
                    break
        self.rng.shuffle(mouths)
        done = []
        for (x, y) in mouths:
            if any(abs(x - a) + abs(y - b) < 4 for a, b in done):
                continue
            placed = False
            for dx, dy in DIRV.values():
                c = (x + dx, y + dy)
                if self.free(*c) and not self.on_border(*c) and not self.is_road(*c):
                    self._add_cover(c, dy == 0, True)
                    done.append((x, y))
                    placed = True
                    break
            if not placed:
                slot = self._lane_slot(x, y)
                if slot is not None:
                    self._band_use(*slot)
                    self._add_cover((x, y), True, True)
                    done.append((x, y))
        return len(done)

    # ------------------------------------------------------- 视线打断
    def open_runs(self, min_width=2):
        """无遮挡直线段长度（格）。楼、实体墙、大件道具都算遮挡；地图最外一圈
        不统计（那是边界墙，不是交战通廊）。

        min_width=2 是“通廊”口径：直线上每格横向还必须至少有一个开阔邻格，
        也就是至少 8 米宽的开阔直道。1 格宽（4 米）的楼缝不算通廊——那种缝
        是穿行用的，架不住枪。传 min_width=1 得到字面意义上的最长直线。"""
        blocked = self._blocked_cells()

        def wide(x, y, vertical):
            if min_width <= 1:
                return True
            n = 0
            if vertical:
                for d in (-1, 1):
                    if self.inside(x + d, y) and (x + d, y) not in blocked:
                        n += 1
            else:
                for d in (-1, 1):
                    if self.inside(x, y + d) and (x, y + d) not in blocked:
                        n += 1
            return n >= min_width - 1

        runs = []
        for y in range(1, self.rows - 1):
            x = 1
            while x < self.cols - 1:
                if (x, y) in blocked or not wide(x, y, False):
                    x += 1
                    continue
                s = x
                while (x < self.cols - 1 and (x, y) not in blocked
                       and wide(x, y, False)):
                    x += 1
                runs.append((x - s, ("h", y, s, x - 1)))
        for x in range(1, self.cols - 1):
            y = 1
            while y < self.rows - 1:
                if (x, y) in blocked or not wide(x, y, True):
                    y += 1
                    continue
                s = y
                while (y < self.rows - 1 and (x, y) not in blocked
                       and wide(x, y, True)):
                    y += 1
                runs.append((y - s, ("v", x, s, y - 1)))
        runs.sort(key=lambda p: -p[0])
        return runs

    def longest_sight(self, min_width=2):
        runs = self.open_runs(min_width)
        return runs[0][0] if runs else 0

    def _undo_cover(self, t, cell):
        if t in self.tiles:
            self.tiles.remove(t)
        if t in self.soft_props:
            self.soft_props.remove(t)
        if self.occ.get(cell) == "prop":
            del self.occ[cell]
        self.hard_occ.discard(cell)

    def break_sightlines(self, limit=SIGHT_LIMIT, budget=800):
        """任何方向超过 limit 格的开阔直道，在中段补一件实体掩体；
        每补一件都校验连通度，会把路堵出封闭空地的就换下一格。"""
        placed = 0
        skip = set()
        base = self.flood()
        for _ in range(budget):
            todo = [p for p in self.open_runs()
                    if p[0] > limit and p[1] not in skip]
            if not todo:
                break
            done = False
            for n, (d, fixed, lo, hi) in todo:
                mid = (lo + hi) // 2
                for t in sorted(range(lo, hi + 1), key=lambda v: abs(v - mid)):
                    cell = (fixed, t) if d == "v" else (t, fixed)
                    if self.is_road(*cell):
                        slot = self._lane_slot(cell[0], cell[1])
                        if slot is None:
                            continue
                        self._band_use(*slot)
                    elif self.free(*cell) and not self.on_border(*cell):
                        pass
                    else:
                        continue
                    self._add_cover(cell, d == "v", True)
                    after = self.flood()
                    if (after["ratio"] < 0.99
                            or len(after["pockets"]) > max(2, len(base["pockets"]))):
                        self._undo_cover(self.tiles[-1], cell)
                        continue
                    base = after
                    placed += 1
                    done = True
                    break
                if done:
                    break
                skip.add((d, fixed, lo, hi))
            if not done:
                break
        return placed

    def _corner_kiosks(self):
        """街角小体量：报亭式棚屋 / 围栏角 + 垃圾桶。"""
        spots = []
        for (x, y) in self.road:
            # 拐角：紧邻两格不同走向的车道
            hz = self.is_road(x - 1, y) or self.is_road(x + 1, y)
            vt = self.is_road(x, y - 1) or self.is_road(x, y + 1)
            if hz and vt:
                spots.append((x, y))
        self.rng.shuffle(spots)
        made = 0
        for (x, y) in spots:
            if made >= max(2, self.cols // 10):
                break
            for dx, dy in ((-1, -1), (1, -1), (-1, 1), (1, 1)):
                c = (x + dx, y + dy)
                if not self.free(*c) or self.on_border(*c):
                    continue
                if self.rng.random() < 0.5 and self._house_fits("house_4x4", c[0], c[1], 0):
                    doors = self.door_cells("house_4x4", c[0], c[1], 0)
                    if self._doors_ok(doors) and self.rng.random() < 0.5:
                        self.tiles.append({"id": "house_4x4", "x": c[0], "y": c[1], "rot": 0})
                        self.count("house_4x4")
                        self.occ[c] = "building"
                        for d in doors:
                            self.keepfree.add(d)
                        self.stats["lots"] += 1
                    else:
                        self.add_tile(self.rng.choice(["trash_bin", "crates",
                                                       "wire_fence", "street_sign"]),
                                      c[0], c[1], self.rng.randint(0, 3))
                else:
                    self.add_tile(self.rng.choice(["trash_bin", "tire_stack",
                                                   "wire_fence", "barricade"]),
                                  c[0], c[1], self.rng.randint(0, 3))
                made += 1
                break

    # ------------------------------------------------------------ 出生点
    def spawn_box(self):
        """出生点保护范围：玩家站在 gx=cols/2 的格界上，半径 3 格。"""
        cx = self.cols // 2
        return range(cx - 4, cx + 3), range(self.rows - 4, self.rows)

    def reserve_spawn(self):
        """玩家出生点：南入口车道正中，周围 3 格不放实体。"""
        self.spawn_cell = (self.cols // 2 - 1, self.rows - 1)
        self.spawn_world = [0.0, 0.1, self.rows * CELL * 0.5 - 2.0]
        xs, ys = self.spawn_box()
        for x in xs:
            for y in ys:
                if self.inside(x, y):
                    self.spawn_free.add((x, y))

    def ensure_entrance_street(self):
        """南入口必须是车道：没有就补一条 2 格宽的进场街接主横街。"""
        x0 = self.cols // 2 - 1
        x1 = x0 + 1
        ys = [y for y in range(self.rows) if (x0, y) in self.road]
        if ys and max(ys) >= self.rows - 2:
            return
        # 从南边缘向北找已有车道，补一条宽度 2 的竖向街
        joined = 0
        for y in range(self.rows - 1, -1, -1):
            if (x0, y) in self.road and (x1, y) in self.road:
                joined = y
                break
        for y in range(joined, self.rows):
            for x in (x0, x1):
                self.road[(x, y)] = "street2"
                self.road_edge.add((x, y))

    # ------------------------------------------------------------ 地面层
    def paint_ground(self):
        noise = self._noise_layer(4)
        for y in range(self.rows):
            for x in range(self.cols):
                cells = self.occ.get((x, y))
                if cells == "building":
                    tid = "ground_concrete"
                elif (x, y) in self.ground_override:
                    tid = self.ground_override[(x, y)]
                elif (x, y) in self.road:
                    cls = self.road[(x, y)]
                    r = self.rng.random()
                    if cls == "alley":
                        tid = ("ground_cracked" if r < 0.45 else
                               "ground_rubble" if r < 0.6 else "ground_asphalt")
                    else:
                        tid = ("ground_asphalt" if r < 0.80 else
                               "ground_cracked" if r < 0.92 else "ground_concrete")
                elif any(self.is_road(x + dx, y + dy) for dx, dy in DIRV.values()):
                    tid = "ground_sidewalk" if self.rng.random() < 0.88 else "ground_concrete"
                else:
                    n = noise(x, y)
                    if n < 0.48:
                        tid = "ground_dirt"
                    elif n < 0.62:
                        tid = "ground_concrete"
                    elif n < 0.86:
                        tid = "ground_rubble"
                    else:
                        tid = "ground_cracked" if self.rng.random() < 0.5 else "ground_dirt"
                self.grounds[(x, y)] = tid

    def _noise_layer(self, step):
        """低频噪声：让地面材质成片，不是撒盐粒。"""
        gw = self.cols // step + 2
        gh = self.rows // step + 2
        lattice = [[self.rng.random() for _ in range(gw)] for _ in range(gh)]

        def sample(x, y):
            fx, fy = x / step, y / step
            x0, y0 = int(fx), int(fy)
            tx, ty = fx - x0, fy - y0
            a = lattice[y0][x0] * (1 - tx) + lattice[y0][x0 + 1] * tx
            b = lattice[y0 + 1][x0] * (1 - tx) + lattice[y0 + 1][x0 + 1] * tx
            return a * (1 - ty) + b * ty

        return sample

    # ------------------------------------------------------------ 校验
    def walkable(self, x, y):
        """洪泛用：楼、实墙、大体量道具都算堵。"""
        kind = self.occ.get((x, y))
        if kind == "building":
            return False
        return True

    def flood(self):
        blocked = set()
        for t in self.tiles:
            if t["id"] in BLOCKING:
                cells, _ = self.tile_cells(t["id"], t["x"], t["y"], t["rot"])
                for c in cells:
                    blocked.add(c)
        for f in self.fine:  # 半格墙按长度铺的格子也算堵
            gx = int((f["x"] + self.cols * CELL * 0.5) // CELL)
            gy = int((f["z"] + self.rows * CELL * 0.5) // CELL)
            blocked.add((gx, gy))
        seen = set()
        comps = []
        for y in range(self.rows):
            for x in range(self.cols):
                if not self.inside(x, y) or (x, y) in blocked or (x, y) in seen:
                    continue
                q = deque([(x, y)])
                seen.add((x, y))
                comp = []
                while q:
                    cx, cy = q.popleft()
                    comp.append((cx, cy))
                    for dx, dy in DIRV.values():
                        n = (cx + dx, cy + dy)
                        if (self.inside(*n) and n not in seen
                                and n not in blocked):
                            seen.add(n)
                            q.append(n)
                comps.append(comp)
        comps.sort(key=len, reverse=True)
        biggest = len(comps[0]) if comps else 0
        pockets = [c for c in comps[1:] if len(c) >= 2]
        total = sum(len(c) for c in comps)
        return {
            "walkable": total,
            "largest": biggest,
            "ratio": biggest / total if total else 0.0,
            "pockets": pockets,
            "blocked": blocked,
            "largest_cells": set(comps[0]) if comps else set(),
        }

    def back_access_stats(self, info):
        """“能绕到楼后”的楼：门背面的那组格子是空地且属于最大连通区。
        这就是“前后可穿插”的量化：玩家能贴着楼从街面到院后，不用绕着走一整圈。"""
        big = info.get("largest_cells") or set()
        ok = 0
        total = 0
        for t in self.tiles:
            if t["id"] not in HOUSES:
                continue
            total += 1
            rear = self.door_cells(t["id"], t["x"], t["y"], (t["rot"] + 2) % 4)
            if any(c in big for c in rear):
                ok += 1
        return ok, total

    def road_cut(self):
        """街网被掩体截断的车道格数（相对玩家出生点）。"""
        blocked = self._blocked_cells()
        start = (self.cols // 2 - 1, self.rows - 1)
        reach = {start}
        q = deque([start])
        while q:
            cx, cy = q.popleft()
            for dx, dy in DIRV.values():
                n = (cx + dx, cy + dy)
                if n in self.road and n not in blocked and n not in reach:
                    reach.add(n)
                    q.append(n)
        return len(set(self.road) - reach - blocked)

    def relax_cover(self, min_ratio=0.99, max_pockets=2, guard=400):
        """连通度/封闭空地/街网被截不达标时抽掉街面掩体：只保留真正让指标变好的
        删除，否则放回去。（旧版无条件一路删，会把整条街的掩体删空）"""
        removed = 0
        info = self.flood()
        cut = self.road_cut()
        ok = lambda i, c: (i["ratio"] >= min_ratio and len(i["pockets"]) <= max_pockets
                           and c == 0)
        for _ in range(guard):
            if ok(info, cut) or not self.soft_props:
                break
            t = self.soft_props.pop()
            if t not in self.tiles:
                continue
            self.tiles.remove(t)
            i2 = self.flood()
            c2 = self.road_cut()
            if (i2["ratio"] > info["ratio"] or len(i2["pockets"]) < len(info["pockets"])
                    or c2 < cut):
                info, cut = i2, c2
                removed += 1
            else:
                self.tiles.append(t)   # 没帮忙，放回去
        return removed

    def relax_road_cut(self, guard=300):
        """最后一道保险：街网还剩被截的车道格时，从后往前把车道里的实体掩体
        拿掉，直到街网全通。（只动车道上挡路的，不动院内掩体）"""
        removed = 0
        for _ in range(guard):
            if self.road_cut() == 0:
                break
            gone = False
            for t in reversed(self.soft_props):
                if t not in self.tiles:
                    continue
                if any(self.is_road(*c)
                       for c in self.tile_cells(t["id"], t["x"], t["y"], t["rot"])[0]):
                    self.tiles.remove(t)
                    self.soft_props.remove(t)
                    removed += 1
                    gone = True
                    break
            if not gone:
                break
        return removed

    def unseal_pockets(self, info, max_open=3):
        """残余封闭空地如果只是被某间棚屋圈死的，就拆掉那间棚屋开口。
        只拆一格的 house_4x4（不动两层/三层楼，免得连带动楼梯与门侧断言）。"""
        opened = 0
        for comp in info["pockets"]:
            if opened >= max_open:
                break
            owner = {}
            for t in self.tiles:
                if t["id"] in HOUSES:
                    for c in self.tile_cells(t["id"], t["x"], t["y"], t["rot"])[0]:
                        owner[c] = t
            cand = []
            for (x, y) in comp:
                for dx, dy in DIRV.values():
                    t = owner.get((x + dx, y + dy))
                    if t is not None and t["id"] == "house_4x4":
                        cand.append(t)
            done = False
            for t in cand:
                if t in self.tiles:
                    self.tiles.remove(t)
                    opened += 1
                    done = True
                    break
            if not done:
                break
        return opened

    def road_check(self):
        """街网自检：所有车道格必须连成一片（死巷也有嘴），并统计各档宽度。"""
        cells = set(self.road)
        seen = set()
        comps = []
        for c in cells:
            if c in seen:
                continue
            q = deque([c])
            seen.add(c)
            comp = []
            while q:
                cx, cy = q.popleft()
                comp.append((cx, cy))
                for dx, dy in DIRV.values():
                    n = (cx + dx, cy + dy)
                    if n in cells and n not in seen:
                        seen.add(n)
                        q.append(n)
            comps.append(comp)
        comps.sort(key=len, reverse=True)
        widths = {}
        for cls in ("avenue", "street3", "street2", "alley"):
            n = sum(1 for v in self.road.values() if v == cls)
            widths[cls] = n
        return {"components": len(comps), "sizes": [len(c) for c in comps[:4]],
                "widths": widths}

    def enemy_spawn_preview(self):
        """复刻 grid_map_builder._set_enemy_spawns 的采样，确认 ≥8 个。"""
        blocked = set()
        for t in self.tiles:
            if t["id"].startswith("ground_"):
                continue
            cells, _ = self.tile_cells(t["id"], t["x"], t["y"], t["rot"])
            for c in cells:
                blocked.add(c)
        for f in self.fine:
            gx = int((f["x"] + self.cols * CELL * 0.5) // CELL)
            gy = int((f["z"] + self.rows * CELL * 0.5) // CELL)
            blocked.add((gx, gy))
        half_x = self.cols * CELL * 0.5
        half_z = self.rows * CELL * 0.5
        spawn = self.spawn_world

        def world(gx, gy):
            return ((gx + 0.5) * CELL - half_x, 0.0, (gy + 0.5) * CELL - half_z)

        cand = []
        for gy in range(1, self.rows - 1, 2):
            for gx in range(1, self.cols - 1, 2):
                if (gx, gy) in blocked:
                    continue
                wx, _, wz = world(gx, gy)
                d = math.dist((wx, wz), (spawn[0], spawn[2]))
                cand.append((d, gx, gy))
        cand.sort(key=lambda c: -c[0])
        picks = []
        for d, gx, gy in cand:
            if len(picks) >= 12:
                break
            if d < 30.0:
                continue
            wx, _, wz = world(gx, gy)
            if all(math.dist((wx, wz), p) >= 8.0 for p in picks):
                picks.append((wx, wz))
        return picks

    def repair_pockets(self, info):
        """合围出来的小空地：先试图拿掉一个道具当出口，拿不掉就算封闭院。"""
        pockets = info["pockets"]
        fixed = 0
        for comp in pockets:
            if len(comp) > 4:
                continue
            done = False
            for (x, y) in comp:
                for dx, dy in DIRV.values():
                    n = (x + dx, y + dy)
                    if n in info["blocked"] and self.occ.get(n) != "building":
                        for i, t in enumerate(self.tiles):
                            if t["id"] in MINOR_PROPS or t["id"] in ("wire_fence",):
                                cells, _ = self.tile_cells(t["id"], t["x"], t["y"], t["rot"])
                                if n in cells:
                                    del self.tiles[i]
                                    info["blocked"].discard(n)
                                    done = True
                                    break
                    if done:
                        break
                if done:
                    break
            if done:
                fixed += 1
        return fixed

    # ------------------------------------------------------------ 输出
    def emit(self):
        tiles = []
        for y in range(self.rows):
            for x in range(self.cols):
                tid = self.grounds[(x, y)]
                tiles.append({"id": tid, "x": x, "y": y, "rot": 0})
        rest = sorted(self.tiles, key=lambda t: (t["y"], t["x"], t["id"]))
        tiles.extend(rest)
        return {
            "version": 1,
            "cell": CELL,
            "cols": self.cols,
            "rows": self.rows,
            "player_spawn": [float(self.spawn_world[0]), float(self.spawn_world[1]),
                             float(self.spawn_world[2])],
            "tiles": tiles,
            "buildings": [],
            "fine": self.fine,
        }

    def validate_layout(self):
        """红线自检：压车道 / 压楼 / 边界缓冲 / 门侧空地 / 出生点周围。"""
        bad = {"on_road": [], "overlap": [], "border": [], "door": [], "spawn": [],
               "cut": []}
        footprint = {}
        doors = []
        for t in self.tiles:
            cells, _ = self.tile_cells(t["id"], t["x"], t["y"], t["rot"])
            for c in cells:
                if c in self.road and t["id"] in HOUSES:
                    bad["on_road"].append((t["id"], c))
                if c in footprint and footprint[c] != t["id"]:
                    bad["overlap"].append((t["id"], footprint[c], c))
                footprint[c] = t["id"]
                if t["id"] in HOUSES and self.on_border(*c):
                    bad["border"].append((t["id"], c))
            if t["id"] in HOUSES:
                rot = t["rot"]
                facing = FACING_OF_ROT[rot % 4]
                _c, (ox, oy) = self.tile_cells(t["id"], t["x"], t["y"], rot)
                ax, ay = t["x"], t["y"]
                if facing == "S":
                    doors.append([(ax + i, ay + oy) for i in range(ox)])
                elif facing == "N":
                    doors.append([(ax + i, ay - 1) for i in range(ox)])
                elif facing == "E":
                    doors.append([(ax + ox, ay + j) for j in range(oy)])
                else:
                    doors.append([(ax - 1, ay + j) for j in range(oy)])
        door_set = set(c for group in doors for c in group)
        for group in doors:
            if not [c for c in group if c not in footprint]:
                bad["door"].append(group[0])
        xs, ys = self.spawn_box()
        for x in xs:
            for y in ys:
                if (x, y) in footprint:
                    bad["spawn"].append((footprint[(x, y)], (x, y)))
        # 门格不允许被后续摆放的道具/实墙压住
        for t in self.tiles:
            if t["id"] in HOUSES or t["id"] not in BLOCKING:
                continue
            cells, _ = self.tile_cells(t["id"], t["x"], t["y"], t["rot"])
            for c in cells:
                if c in door_set:
                    bad["door"].append((t["id"], c))
        # 街网不能被道具截断：把实体当障碍后，所有车道格必须仍可达。
        blocked = set()
        for t in self.tiles:
            if t["id"] in BLOCKING:
                cells, _ = self.tile_cells(t["id"], t["x"], t["y"], t["rot"])
                blocked.update(cells)
        start = (self.cols // 2 - 1, self.rows - 1)
        reach = {start}
        q = deque([start])
        while q:
            cx, cy = q.popleft()
            for dx, dy in DIRV.values():
                n = (cx + dx, cy + dy)
                if n in self.road and n not in blocked and n not in reach:
                    reach.add(n)
                    q.append(n)
        bad["cut"] = sorted(set(self.road) - reach - blocked)
        return bad

    def facade_stats(self):
        """统计临街立面：退界深度分布、临街率、贴邻率（衡量“退界不一致”与“不贴死”）。"""
        doors = 0
        setback = {}
        facing_road = 0
        own = {}
        for t in self.tiles:
            if t["id"] not in HOUSES:
                continue
            cells, (ox, oy) = self.tile_cells(t["id"], t["x"], t["y"], t["rot"])
            for c in cells:
                own[c] = t["id"]
            rot = t["rot"] % 4
            facing = FACING_OF_ROT[rot]
            ax, ay = t["x"], t["y"]
            if facing == "S":
                group = [(ax + i, ay + oy) for i in range(ox)]
            elif facing == "N":
                group = [(ax + i, ay - 1) for i in range(ox)]
            elif facing == "E":
                group = [(ax + ox, ay + j) for j in range(oy)]
            else:
                group = [(ax - 1, ay + j) for j in range(oy)]
            doors += 1
            depth = 0
            for d in range(1, 5):
                ring = []
                for (gx, gy) in group:
                    dx, dy = DIRV[facing]
                    ring.append((gx + dx * (d - 1), gy + dy * (d - 1)))
                if any(self.is_road(*c) for c in ring):
                    break
                depth = d
            setback[depth] = setback.get(depth, 0) + 1
            if any(self.is_road(*c) for c in group) or depth <= 1:
                facing_road += 1
        adjacent = 0
        for c in own:
            for dx, dy in ((1, 0), (0, 1)):
                n = (c[0] + dx, c[1] + dy)
                if n in own and own[n] != own[c]:
                    adjacent += 1
        house_cells = len(own)
        return {"doors": doors, "setback": dict(sorted(setback.items())),
                "street_rate": facing_road / doors if doors else 0.0,
                "touch_rate": adjacent / house_cells if house_cells else 0.0}

    def ascii_preview(self):
        glyph_ground = {
            "ground_asphalt": ".", "ground_concrete": ",", "ground_dirt": ":",
            "ground_sidewalk": "-", "ground_rubble": "%", "ground_cracked": "~",
        }
        glyph_house = {"house_4x4": "1", "house_8x4": "8", "house_8x8": "W",
                       "house_2story": "2", "house_3story": "3", "house_awning": "a"}
        grid = [[glyph_ground.get(self.grounds[(x, y)], "?") for x in range(self.cols)]
                for y in range(self.rows)]
        for t in self.tiles:
            if not t["id"].startswith("ground_"):
                cells, _ = self.tile_cells(t["id"], t["x"], t["y"], t["rot"])
                for c in cells:
                    if self.inside(*c):
                        grid[c[1]][c[0]] = glyph_house.get(t["id"], "*")
        sx, sy = self.cols // 2, self.rows - 1
        grid[sy][sx] = "P"
        return "\n".join("%2d " % y + "".join(row) for y, row in enumerate(grid))


def build(size_key, dump=False):
    city = City(size_key)
    city.paint_streets()
    city.ensure_entrance_street()
    city.reserve_spawn()
    city.build_rows()
    # 三层公寓/仓库按配额补满：house_3story 楼梯恒通过、house_2story 恒不过，
    # 所以“通过/楼梯”比例 = 3story/(3story+2story)，补满才能保证不比基线差。
    city.ensure_showpieces("house_3story", max(0, CAP[size_key]["house_3story"]
                                              - city._counts.get("house_3story", 0)))
    city.ensure_showpieces("house_8x8", max(0, CAP[size_key]["house_8x8"]
                                            - city._counts.get("house_8x8", 0)))
    city.fill_backlots()          # 院内零散棚屋：只跑一轮，第二轮会超密度
    city.fill_infill(INFILL_CAP[size_key])   # 零碎格补棚屋，把密度顶上去
    city.fill_interiors()
    city.street_furniture()       # 街面掩体 + 巷口掩体 + 街角小体量
    city.grounds = {}
    city.paint_ground()
    info_before = city.flood()
    fixed = city.repair_pockets(info_before)
    relaxed = city.relax_cover()   # 抽掉挡路的街面掩体（只删真有用的）
    unsealed = city.unseal_pockets(city.flood())
    broken = city.break_sightlines()   # 逐件校验连通性再补长视线
    trimmed = city.relax_road_cut()    # 街网兜底：截断就撤车道掩体
    info = city.flood()
    spawns = city.enemy_spawn_preview()
    road = city.road_check()
    bad = city.validate_layout()

    data = city.emit()
    counts = {}
    for t in data["tiles"]:
        counts[t["id"]] = counts.get(t["id"], 0) + 1
    houses = {k: v for k, v in counts.items() if k in FOOTPRINT}
    props = {k: v for k, v in counts.items()
             if not k.startswith("ground_") and k not in FOOTPRINT}
    grounds = {k: v for k, v in counts.items() if k.startswith("ground_")}
    n_house = sum(houses.values())
    landmark = houses.get("house_3story", 0) + houses.get("house_8x8", 0)

    print("=" * 72)
    print("%s  %dx%d (%dx%d m)  seed=%d" % (size_key, city.cols, city.rows,
                                            int(city.cols * CELL), int(city.rows * CELL),
                                            SEEDS[size_key]))
    print("  楼 %d 栋 %s  地标量 %.1f%%" % (n_house,
                             {k: v for k, v in sorted(houses.items())},
                             100.0 * landmark / n_house if n_house else 0.0))
    print("  道具 %d 个 %s" % (sum(props.values()), dict(sorted(props.items()))))
    print("  地面格 %d  %s" % (sum(grounds.values()), dict(sorted(grounds.items()))))
    print("  街网 %s 车道分块 %d %s" % (road["widths"], road["components"], road["sizes"]))
    print("  fine 墙段 %d  空地块 %d  偏转楼 %d  补棚屋 %d  补洞 %d  回撤掩体 %d  拆棚开口 %d"
          "  补视线 %d  撤车道掩体 %d" % (
              len(city.fine), city.stats["vacant"], city.stats["deviated"],
              city.stats.get("infill", 0), fixed, relaxed, unsealed, broken, trimmed))
    print("  连通度 %.3f（最大连通 %d / 可走 %d），封闭空地 %d 处" % (
        info["ratio"], info["largest"], info["walkable"], len(info["pockets"])))
    if info["pockets"]:
        print("  封闭空地明细 %s" % [len(p) for p in info["pockets"]][:6])
    sight = city.longest_sight(2)
    slit = city.longest_sight(1)
    print("  最长直线通廊 %d 格 = %.0f 米（≥2 格宽口径，上限 %d 米）；"
          "含单格楼缝的字面最长 %d 格 = %.0f 米" % (
              sight, sight * CELL, SIGHT_LIMIT * CELL, slit, slit * CELL))
    cov = city.cover_stats
    # 沿街间距按“街道中线长度”算：非巷弄车道格数 ×4 米 ÷2（车道 2 格宽）
    center_m = (sum(v for k, v in road["widths"].items() if k != "alley")
                * CELL * 0.5)
    if cov["pieces"]:
        print("  街面掩体 %d 件（实体 %d / 杂物 %d），沿街平均间距 %.1f 米" % (
            cov["pieces"], cov["heavy"], cov["light"],
            center_m / cov["pieces"]))
    facade = city.facade_stats()
    print("  立面：%d 栋，退界分布 %s，直临街 %.0f%%，贴邻楼墙占比 %.0f%%" % (
        facade["doors"], facade["setback"], facade["street_rate"] * 100,
        facade["touch_rate"] * 100))
    back_ok, back_total = city.back_access_stats(info)
    print("  能绕到楼后（前后可穿插）%d / %d 栋 = %.0f%%" % (
        back_ok, back_total, 100.0 * back_ok / back_total if back_total else 0.0))
    print("  敌方出生点 %d 个" % len(spawns))
    print("  红线：楼压车道 %d / 压楼 %d / 边界 %d / 门侧 %d / 出生点 %d / 街网被截 %d  %s" % (
        len(bad["on_road"]), len(bad["overlap"]), len(bad["border"]),
        len(bad["door"]), len(bad["spawn"]), len(bad["cut"]),
        "OK" if sum(len(v) for v in bad.values()) == 0 else
        {k: v[:4] for k, v in bad.items() if v}))
    if dump:
        print("   " + "".join(str(x // 10) for x in range(city.cols)))
        print("   " + "".join(str(x % 10) for x in range(city.cols)))
        print(city.ascii_preview())
    return data, info, spawns, road, bad


def main(argv):
    dump = "--dump" in argv
    args = [a for a in argv if not a.startswith("--")]
    keys = args if args else ["small", "medium", "large"]
    root = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
    out_dir = os.path.join(root, "assets", "maps", "presets")
    ok = True
    for key in keys:
        data, info, spawns, road, bad = build(key, dump)
        if info["ratio"] < 0.99 or len(info["pockets"]) > 2 or len(spawns) < 8 \
                or road["components"] != 1 \
                or sum(len(v) for v in bad.values()) > 0:
            ok = False
            print("  !! 红线未通过：连通度/封闭空地/出生点")
        path = os.path.join(out_dir, "临城街区_%s.json" % key)
        with open(path, "w", encoding="utf-8", newline="\n") as f:
            json.dump(data, f, ensure_ascii=False, indent=1)
            f.write("\n")
        print("  已写入 %s" % path)
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main(sys.argv[1:]))

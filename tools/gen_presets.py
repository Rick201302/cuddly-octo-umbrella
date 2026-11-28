#!/usr/bin/env python3
# -*- coding: utf-8 -*-
"""TacticalStrike 预设地图生成器。

按现实原型生成瓦片地图 JSON，输出到 assets/maps/presets/。
格边 4 米；格坐标 (gx, gy) → 世界 (gx+0.5)*4-cols*2, (gy+0.5)*4-rows*2，
gy 越大越靠南，玩家出生点固定在南侧中心（和 map_editor._save 写死的一致）。

所有布局都按 cols/rows 推导，改尺寸只要改每个 build_* 里的两行常量。

两条硬约束（照抄 grid_map_builder.gd）：
1. 敌人出生点只在奇数格 (gx%2==1 and gy%2==1) 取样，需离玩家 ≥30m、彼此 ≥8m、最多 12 个，
   并会跳过被瓦片占住的格子。所以街道与空地要覆盖足够多的奇数格。
2. 多格瓦片（8×4 房屋、集装箱、公交车）锚点取占格区域中心，rot 为奇数时 w/d 互换。

用法：
    python tools/gen_presets.py            # 生成全部四张
    python tools/gen_presets.py mogadishu  # 只生成一张
"""

import json
import math
import os
import sys

CELL = 4.0
OUT_DIR = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
                       "assets", "maps", "presets")

GROUNDS = {
    "ground_asphalt", "ground_concrete", "ground_dirt",
    "ground_sidewalk", "ground_rubble", "ground_cracked",
}

FOOTPRINTS = {
    "house_8x4": (2, 1),
    "house_8x8": (2, 2),
    "house_3story": (2, 2),
    "house_awning": (2, 1),
    "roof_awning": (2, 1),
    "container": (2, 1),
    "bus_wreck": (2, 1),
}


def footprint(tile_id, rot):
    fp = FOOTPRINTS.get(tile_id, (1, 1))
    if rot % 2 == 1:
        return fp[1], fp[0]
    return fp


def jitter(gx, gy):
    """确定性伪随机 0..1：同一格永远同一个值，布局能打散又可复现。"""
    h = (gx * 73856093) ^ (gy * 19349663)
    return ((h >> 3) & 1023) / 1023.0


class TileMap:
    """一张瓦片地图的中间表示：地面层 + 物件层 + 精细层。"""

    def __init__(self, cols, rows):
        self.cols = cols
        self.rows = rows
        self.ground = {}
        self.cells = {}
        self.taken = {}
        self.no_build = set()
        self.spawn_zone = set()   # 出生点周围：精细物件也不许压
        self.fine = []
        # 玩家出生格及其邻格强制禁建：出生点写死在南侧中心，不能靠运气空着。
        spawn_cell = (cols // 2, rows - 1)
        for dx in (-1, 0, 1):
            for dy in (-1, 0, 1):
                gx, gy = spawn_cell[0] + dx, spawn_cell[1] + dy
                if 0 <= gx < cols and 0 <= gy < rows:
                    self.no_build.add((gx, gy))
                    self.spawn_zone.add((gx, gy))

    # ---- 坐标 ----
    def world(self, gx, gy):
        return ((gx + 0.5) * CELL - self.cols * CELL * 0.5,
                (gy + 0.5) * CELL - self.rows * CELL * 0.5)

    def player_spawn(self):
        return (0.0, 0.1, self.rows * CELL * 0.5 - 2.0)

    # ---- 地面 ----
    def fill(self, tile_id):
        for gy in range(self.rows):
            for gx in range(self.cols):
                self.ground[(gx, gy)] = tile_id

    def paint(self, tile_id, x0, y0, x1, y1):
        for gy in range(max(0, y0), min(self.rows, y1 + 1)):
            for gx in range(max(0, x0), min(self.cols, x1 + 1)):
                self.ground[(gx, gy)] = tile_id

    def street(self, tile_id, x0, y0, x1, y1):
        """铺一条街道：改地面材质并标成禁建区。"""
        self.paint(tile_id, x0, y0, x1, y1)
        for gy in range(max(0, y0), min(self.rows, y1 + 1)):
            for gx in range(max(0, x0), min(self.cols, x1 + 1)):
                self.no_build.add((gx, gy))

    # ---- 瓦片 ----
    def place(self, tile_id, gx, gy, rot=0):
        w, d = footprint(tile_id, rot)
        if gx < 0 or gy < 0 or gx + w > self.cols or gy + d > self.rows:
            return False
        cells = [(gx + i, gy + j) for i in range(w) for j in range(d)]
        if any(c in self.no_build for c in cells):
            return False
        if any(c in self.taken for c in cells):
            return False
        self.cells[(gx, gy)] = (tile_id, rot)
        for c in cells:
            self.taken[c] = (gx, gy)
        return True

    def free(self, gx, gy):
        return (gx, gy) not in self.taken

    # ---- 精细层（格坐标进来，米坐标写出）----
    def wall_at(self, gx, gy, n_cells=1, height=3.5, along_x=True,
                mat="concrete", door=False, window=False):
        wx, wz = self.world(gx, gy)
        self._check(wx, wz)
        self.fine.append({
            "kind": "wall", "x": round(wx, 2), "z": round(wz, 2),
            "rot": 0 if along_x else 1, "len": round(n_cells * CELL, 2),
            "h": round(height, 2), "mat": mat,
            "door": door, "window": window,
        })

    def prop_at(self, tile_id, gx, gy, rot=0):
        # 精细物件压到玩家出生格上会让出生点被判定为"被建筑占住"。
        if (gx, gy) in self.spawn_zone:
            return
        wx, wz = self.world(gx, gy)
        self._check(wx, wz)
        self.fine.append({"kind": "prop", "id": tile_id,
                          "x": round(wx, 2), "z": round(wz, 2), "rot": rot})

    def _check(self, x, z):
        half_x = self.cols * CELL * 0.5
        half_z = self.rows * CELL * 0.5
        if abs(x) > half_x - 0.5 or abs(z) > half_z - 0.5:
            raise ValueError("精细物件越界: (%.1f, %.1f) 超出 %.0f×%.0f"
                             % (x, z, half_x * 2, half_z * 2))

    # ---- 敌人出生点 ----
    def blocked_cells(self):
        """复刻 grid_map_builder 的禁刷格：非地面瓦片的占格 + 精细物件压住的格。"""
        blocked = set()
        for (gx, gy), (tile_id, rot) in self.cells.items():
            w, d = footprint(tile_id, rot)
            for i in range(w):
                for j in range(d):
                    blocked.add((gx + i, gy + j))
        for entry in self.fine:
            x, z = entry["x"], entry["z"]
            if entry["kind"] == "wall":
                length = entry["len"]
                along_x = entry["rot"] % 2 == 0
                steps = max(1, int(math.ceil(length / CELL)))
                for i in range(steps):
                    off = -length * 0.5 + (i + 0.5) * length / steps
                    blocked.add(self.cell_at(x + off, z) if along_x else self.cell_at(x, z + off))
            else:
                blocked.add(self.cell_at(x, z))
        return blocked

    def cell_at(self, x, z):
        return (int(math.floor((x + self.cols * CELL * 0.5) / CELL)),
                int(math.floor((z + self.rows * CELL * 0.5) / CELL)))

    def enemy_spawns(self):
        """完全复刻 grid_map_builder._set_enemy_spawns（含禁刷格过滤）。"""
        spawn = self.player_spawn()
        blocked = self.blocked_cells()
        cands = []
        for gz in range(1, self.rows - 1, 2):
            for gx in range(1, self.cols - 1, 2):
                if (gx, gz) in blocked:
                    continue
                wx, wz = self.world(gx, gz)
                cands.append(((wx, 0.0, wz), gx, gz))
        cands.sort(key=lambda c: -math.dist((c[0][0], c[0][2]), (spawn[0], spawn[2])))
        picked = []
        for p, gx, gz in cands:
            if len(picked) >= 12:
                break
            if math.dist((p[0], p[2]), (spawn[0], spawn[2])) < 30.0:
                continue
            if any(math.dist((p[0], p[2]), (q[0][0], q[0][2])) < 8.0 for q in picked):
                continue
            picked.append((p, gx, gz))
        return picked

    # ---- 输出 ----
    def to_dict(self):
        tiles = []
        for (gx, gy), tile_id in sorted(self.ground.items(), key=lambda kv: (kv[0][1], kv[0][0])):
            tiles.append({"id": tile_id, "x": gx, "y": gy, "rot": 0})
        for (gx, gy), (tile_id, rot) in sorted(self.cells.items(),
                                               key=lambda kv: (kv[0][1], kv[0][0])):
            tiles.append({"id": tile_id, "x": gx, "y": gy, "rot": rot})
        sp = self.player_spawn()
        return {
            "version": 1,
            "cell": CELL,
            "cols": self.cols,
            "rows": self.rows,
            "player_spawn": [sp[0], sp[1], sp[2]],
            "tiles": tiles,
            "buildings": [],
            "fine": self.fine,
        }


# ---------------------------------------------------------------- 摩加迪沙
def build_mogadishu():
    """1993 索马里摩加迪沙：窄巷迷宫 + 贴邻平顶棚屋 + 瓦楞铁皮 + 车辆堵巷。

    每 6 格一条巷道切出街区，街区里按 2 格步长塞 4×4 棚屋（哈希跳过一部分留院子），
    每个十字路口都放烧毁车辆，拐角必有遮挡。
    """
    cols, rows = 30, 30          # 120×120 m
    m = TileMap(cols, rows)
    m.fill("ground_dirt")
    lane_x = list(range(4, cols - 1, 6))
    lane_y = list(range(4, rows - 1, 6))
    for x in lane_x:
        m.street("ground_cracked", x, 0, x, rows - 1)
    for y in lane_y:
        m.street("ground_cracked", 0, y, cols - 1, y)
    mid_x = lane_x[len(lane_x) // 2]
    mid_y = lane_y[len(lane_y) // 2]
    m.street("ground_asphalt", mid_x, 0, mid_x, rows - 1)
    m.street("ground_asphalt", 0, mid_y, cols - 1, mid_y)
    m.paint("ground_rubble", 1, rows - 6, 3, rows - 3)
    m.paint("ground_rubble", cols - 5, 1, cols - 2, 4)

    # 街区：相邻巷道之间的矩形
    x_edges = [-1] + lane_x + [cols]
    y_edges = [-1] + lane_y + [rows]
    for i in range(len(x_edges) - 1):
        x0, x1 = x_edges[i] + 1, x_edges[i + 1] - 1
        for j in range(len(y_edges) - 1):
            y0, y1 = y_edges[j] + 1, y_edges[j + 1] - 1
            if x1 - x0 < 1 or y1 - y0 < 1:
                continue
            for gy in range(y0, y1 + 1, 2):
                for gx in range(x0, x1 + 1, 2):
                    if jitter(gx, gy) < 0.40:
                        continue
                    two_story = jitter(gy, gx) > 0.94
                    m.place("house_2story" if two_story else "house_4x4",
                            gx, gy, (gx + gy) % 2)

    # 长屋补进街区，市集雨棚留在南侧
    for i, y in enumerate(lane_y):
        m.place("house_8x4", lane_x[0] + 1, y + 1, 0)
        if i % 2 == 0:
            m.place("house_8x4", lane_x[-2] + 1, y + 1, 1)
    for gx in (lane_x[-2] - 3, lane_x[-2] - 1):
        m.place("house_awning", gx, rows - 2, 0)

    # 院墙：沿巷道断断续续拉瓦楞铁皮与砖矮墙
    for y in lane_y:
        for gx in range(1, cols - 1, 3):
            if jitter(gx, y) > 0.55:
                m.wall_at(gx, y + 1, 1, 3.2, False, "corrugated")
    for x in lane_x:
        for gy in range(1, rows - 1, 3):
            if jitter(gy, x) > 0.6:
                m.wall_at(x + 1, gy, 1, 2.4, True, "brick")

    # 每个十字路口都堵：车 + 沙袋/路障
    idx = 0
    for x in lane_x:
        for y in lane_y:
            m.prop_at("car_wreck", x, y, idx % 4)
            if idx % 2 == 0:
                m.prop_at("sandbag", x, max(0, y - 2), 0)
            else:
                m.prop_at("barricade", x, max(0, y - 2), 0)
            idx += 1
    m.prop_at("bus_wreck", lane_x[1], lane_y[-2], 0)
    m.prop_at("billboard", lane_x[2], lane_y[1], 1)
    for i, x in enumerate(lane_x):
        for y in (1, rows - 2):
            if i % 2 == 0:
                m.prop_at("light_pole", x + 1, y, 0)
    scatter = [
        (lane_x[0] + 1, 2, "tire_stack"),
        (lane_x[1] + 1, lane_y[0] + 3, "barrel_fire"),
        (lane_x[2] + 2, lane_y[1] + 2, "crates"),
        (lane_x[3] + 1, lane_y[2] + 4, "rubble_pile"),
        (lane_x[-1] - 1, lane_y[-1] - 3, "barrel_fire"),
        (lane_x[0] + 2, lane_y[-1] - 1, "tire_stack"),
        (lane_x[0], 2, "mattress"),
        (lane_x[1], lane_y[1] + 1, "trash_bin"),
        (lane_x[2], lane_y[2] + 2, "pallet"),
        (lane_x[3], lane_y[0] + 2, "oil_drum"),
    ]
    for gx, gy, tid in scatter:
        m.prop_at(tid, gx, gy, 0)
    return m, "摩加迪沙巷战"


# ---------------------------------------------------------------- 普里皮亚季
def build_prypiat():
    """切尔诺贝利普里皮亚季：行列式板楼住宅区。

    每 6 行一栋板楼、每 8 列一列，每栋 = 3 个 8×4 长屋连排（24 米长）。
    楼前 16 米通道 + 两侧人行道，中央留开阔广场；行列越整齐越像原址。
    """
    cols, rows = 36, 36          # 144×144 m
    m = TileMap(cols, rows)
    m.fill("ground_concrete")
    building_rows = list(range(3, rows - 2, 6))
    lane_rows = [y + 3 for y in building_rows[:-1]]
    bases = list(range(1, cols - 6, 8))
    for y in lane_rows:
        m.street("ground_asphalt", 0, y, cols - 1, y)
    for b in bases[:-1]:
        m.street("ground_asphalt", b + 6, 0, b + 6, rows - 1)
    for y in building_rows:
        m.paint("ground_sidewalk", 0, max(0, y - 1), cols - 1, max(0, y - 1))
        m.paint("ground_sidewalk", 0, min(rows - 1, y + 1), cols - 1, min(rows - 1, y + 1))
    plaza_y = lane_rows[len(lane_rows) // 2]
    plaza_x0 = bases[1]
    m.street("ground_sidewalk", plaza_x0, plaza_y - 1, plaza_x0 + 7, plaza_y + 2)
    m.paint("ground_cracked", plaza_x0 + 2, plaza_y, plaza_x0 + 5, plaza_y + 1)
    m.paint("ground_rubble", cols - 5, rows - 6, cols - 2, rows - 3)

    # 板楼：每排每列一栋，第三排中间缺一栋（被放弃的街区）
    for ri, y in enumerate(building_rows):
        for bi, base in enumerate(bases):
            if ri == 2 and bi == len(bases) // 2:
                continue
            for i in range(3):
                m.place("house_8x4", base + i * 2, y, 0)
    for gx in (2, 10, 18, 26):
        m.place("house_2story", gx, 1, 0)
        m.place("house_2story", gx, rows - 2, 0)
    m.place("house_8x8", plaza_x0 + 9, plaza_y - 1, 0)

    # 每排板楼前整排停车
    for y in building_rows:
        for i, gx in enumerate(range(2, cols - 2, 4)):
            m.prop_at("car_wreck", gx, y + 2, 0 if i % 2 == 0 else 2)
    m.prop_at("bus_wreck", plaza_x0 + 3, plaza_y, 0)
    for gx in range(plaza_x0, plaza_x0 + 6, 2):
        m.prop_at("concrete_block", gx, plaza_y + 2, 0)
    for gx in range(3, cols - 2, 5):
        m.prop_at("dead_tree", gx, plaza_y + 1, 0)
    for y in lane_rows:
        for gx in range(1, cols - 1, 5):
            m.prop_at("light_pole", gx, y + 1, 0)
    for gx, gy, tid in [(2, lane_rows[0], "cable_spool"),
                        (cols - 3, lane_rows[-1], "cable_spool"),
                        (max(0, plaza_x0 - 3), plaza_y, "billboard"),
                        (4, lane_rows[1], "trash_bin"),
                        (12, lane_rows[-1], "trash_bin")]:
        m.prop_at(tid, gx, gy, 0)
    return m, "普里皮亚季板楼"


# ---------------------------------------------------------------- 港口堆场
def build_portyard():
    """吉布提/鹿特丹式集装箱堆场：纯格网通道、没有垂直空间。

    2×2 箱块 + 2 格通道的周期铺满，视线永远只有通道尽头；
    主通道铺沥青，仓库、龙门架立柱、围栏按尺寸等距布置。
    """
    cols, rows = 30, 30          # 120×120 m
    m = TileMap(cols, rows)
    m.fill("ground_concrete")
    period = 6
    # 主通道要落在箱块之间的空隙上（箱块起点是 1,7,13…，空隙在 4,10,16…），
    # 否则通道会盖住半个箱块、集装箱数量少一半。
    for x in range(period - 1, cols - 1, period):
        m.street("ground_asphalt", x, 0, x, rows - 1)
    for y in range(period - 1, rows - 1, period):
        m.street("ground_asphalt", 0, y, cols - 1, y)
    m.paint("ground_cracked", 8, rows - 5, 13, rows - 2)

    # 每块 2 列 × 4 行 = 8 个 8×4 集装箱密堆，块间留 2 格通道（真实堆场就是这个密度）
    for gy in range(1, rows - 1, period):
        for gx in range(1, cols - 1, period):
            for dy in range(4):
                for dx in (0, 2):
                    m.place("container", gx + dx, gy + dy, 0)
    for gx in range(3, cols - 2, 9):
        m.place("container", gx, rows - 8, 1)
    m.place("house_8x8", period + 2, period + 2, 0)
    m.place("house_8x8", cols - period - 4, period + 2, 1)
    for gx in range(2, cols - 2, period):
        m.place("wall_pier", gx, 2, 0)
        m.place("wall_pier", gx, rows - 3, 0)
    # 围栏走在箱块之间的空隙行上，不压箱子
    for gx in range(0, cols):
        if gx % period in (0, 1):
            continue
        m.place("wall_fence", gx, period, 0)
    for gx, gy, tid in [(2, 5, "crates"), (cols - 4, 5, "crates"),
                        (3, rows - 4, "crates"), (11, 9, "pallet"),
                        (10, 13, "pallet"), (8, 12, "oil_drum"),
                        (13, period + 4, "barrel_fire"), (5, 13, "tire_stack"),
                        (cols - 4, 13, "tire_stack"), (period + 1, 13, "barricade"),
                        (cols - 3, rows - 4, "bus_wreck"), (2, rows - 4, "car_wreck"),
                        (period + 2, 3, "sandbag"), (period + 3, 3, "sandbag"),
                        (14, 8, "wire_fence"), (9, period + 5, "wire_fence")]:
        m.prop_at(tid, gx, gy, 0)
    for gx in (2, cols - 3):
        for gy in (2, rows - 3):
            m.prop_at("light_pole", gx, gy, 0)
    m.prop_at("billboard", 1, 2, 1)
    return m, "港口集装箱堆场"


# ---------------------------------------------------------------- 中西部主街
def build_mainstreet():
    """美国中西部小镇 Main Street：一条沥青主街贯穿全镇。

    主街沿长边贯通，两侧连续店面（雨棚店铺 / 两层楼交替）+ 人行道，
    每三分之一开一条南北支路，后排住宅把街区填实；街道走向就是交火轴线。
    """
    cols, rows = 36, 26          # 144×104 m
    m = TileMap(cols, rows)
    m.fill("ground_dirt")
    street_y = rows // 2
    m.street("ground_asphalt", 0, street_y, cols - 1, street_y + 1)
    m.paint("ground_sidewalk", 0, street_y - 1, cols - 1, street_y - 1)
    m.paint("ground_sidewalk", 0, street_y + 2, cols - 1, street_y + 2)
    cross_x = [cols // 3, cols * 2 // 3]
    for x in cross_x:
        m.street("ground_asphalt", x, 0, x + 1, rows - 1)
    m.paint("ground_cracked", 0, street_y, 3, street_y + 1)
    m.paint("ground_cracked", cols - 4, street_y, cols - 1, street_y + 1)
    m.paint("ground_concrete", 1, rows - 6, 7, rows - 2)
    m.paint("ground_dirt", cols - 9, rows - 6, cols - 2, rows - 2)

    north = street_y - 2
    south = street_y + 3
    for i, gx in enumerate(range(1, cols - 1, 2)):
        if any(abs(gx - c) <= 1 for c in cross_x):
            continue
        if i % 3 == 0:
            m.place("house_awning", gx, north, 0)
        else:
            m.place("house_2story", gx, north, 0)
        m.place("house_awning", gx, south, 0)
    # 后排住宅：把街区填实，避免主街背面全空
    for i, gx in enumerate(range(2, cols - 1, 4)):
        m.place("house_4x4" if i % 2 else "house_2story", gx, north - 3, 0)
        m.place("house_4x4" if i % 2 == 0 else "house_2story", gx, south + 3, 0)
    m.place("house_8x8", cols - 8, 1, 0)
    m.place("house_8x4", 1, rows - 9, 0)
    m.place("house_8x4", cross_x[0] + 3, rows - 5, 0)

    for gx in range(2, cols - 1, 3):
        m.wall_at(gx, north, 1, 3.5, True, "brick", door=True)
        m.wall_at(gx, south, 1, 2.2, True, "wood")
    for gx in range(1, cols - 1, 4):
        m.wall_at(gx, north - 4, 1, 1.2, True, "wood")

    for i, gx in enumerate(range(2, cols - 2, 3)):
        m.prop_at("car_wreck", gx, street_y if i % 2 == 0 else street_y + 1,
                  0 if i % 2 == 0 else 2)
    m.prop_at("bus_wreck", cross_x[1] + 3, street_y + 1, 0)
    m.prop_at("billboard", 0, max(0, north - 2), 0)
    m.prop_at("billboard", cols - 1, max(0, north - 3), 0)
    for gx in range(3, cols - 1, 4):
        m.prop_at("street_sign", gx, street_y - 1, 0)
        m.prop_at("hydrant", gx + 2, street_y + 2, 0)
    for gx in range(6, cols - 1, 6):
        m.prop_at("light_pole", gx, south, 0)
    for gx in (cross_x[0] + 2, cross_x[0] + 3, cross_x[0] + 4):
        m.prop_at("traffic_cone", gx, street_y + 1, 0)
    m.prop_at("crates", cols - 4, rows - 4, 0)
    m.prop_at("tire_stack", 2, rows - 3, 0)
    m.prop_at("barrel_fire", max(0, cross_x[0] - 3), street_y + 2, 0)
    return m, "中西部主街"


# ---------------------------------------------------------------- 临城街区
## 三档尺寸：小 96 米、中 128 米、大 160 米。部署台的「地图大小」直接选这三档。
## 建筑审计：逐栋检查重叠、压街、越界、能否进出。返回问题列表（空 = 无瑕疵）。
def audit_buildings(tm):
    problems = []
    cover = {}
    for (gx, gy), (tid, rot) in tm.cells.items():
        w, d = footprint(tid, rot)
        for i in range(w):
            for j in range(d):
                c = (gx + i, gy + j)
                if c in cover:
                    problems.append("%s@%s 与 %s 重叠" % (tid, (gx, gy), cover[c]))
                cover[c] = (gx, gy)
    for c in cover:
        if c in tm.no_build:
            problems.append("%s 压到街道 %s" % (cover[c], c))
    for (gx, gy), (tid, rot) in tm.cells.items():
        w, d = footprint(tid, rot)
        if gx < 1 or gy < 1 or gx + w > tm.cols - 1 or gy + d > tm.rows - 1:
            problems.append("%s@%s 贴到地图边界" % (tid, (gx, gy)))
        open_sides = 0
        for side in range(4):
            cells = []
            if side == 0:
                cells = [(gx + i, gy - 1) for i in range(w)]
            elif side == 1:
                cells = [(gx + i, gy + d) for i in range(w)]
            elif side == 2:
                cells = [(gx - 1, gy + j) for j in range(d)]
            else:
                cells = [(gx + w, gy + j) for j in range(d)]
            if any(c not in cover and 0 <= c[0] < tm.cols and 0 <= c[1] < tm.rows for c in cells):
                open_sides += 1
        if open_sides < 2:
            problems.append("%s@%s 只有 %d 面临空，门可能被堵" % (tid, (gx, gy), open_sides))
    return problems


DISTRICT_SIZES = {"small": 24, "medium": 32, "large": 40}


def build_district(size_id):
    """临城街区：一座被战火停摆的中小城市街区，主街商业带 + 支路生活块 + 两处废墟。

    布局原则（对标真实城市）：
    - 主街 = 商业街：1 车道沥青 + 两侧人行道，沿街连续店铺（雨棚店铺为主、两层楼点缀），
      路口有路牌、消防栓，残车与路障沿街散落——这是全图的主要交火轴线。
    - 支路 = 生活街：8 格周期（32m 街块），街块内 4 格周期摆住宅（两层楼 + 小院），
      院墙（矮铁丝网 + 砖矮墙）断续围着，院里停车。
    - 两处特色地块：西北停车场（整排残车 + 水泥墩）、东北加油站（油桶 + 发电机 + 枯树）；
      废墟地块（东南 + 西南）用瓦砾 + 破墙 + 枯盆栽打破规整。
    - 三层公寓（house_3story，CQB 大型建筑）：每图 2~5 栋，挑贴主街的街块放，
      是全图最硬的据点。
    - 街道家具按真实城市节奏：路灯每 24m、残车每 40m、沙袋/路障每 80m。
    """
    side = DISTRICT_SIZES.get(size_id, 32)
    cols = rows = side
    m = TileMap(cols, rows)
    m.fill("ground_dirt")
    mid = side // 2

    # 主街（商业街）：1 车道沥青贯通 + 两侧人行道
    m.street("ground_asphalt", mid, 0, mid, rows - 1)
    m.street("ground_asphalt", 0, mid, cols - 1, mid)
    m.paint("ground_sidewalk", 0, mid - 1, cols - 1, mid - 1)
    m.paint("ground_sidewalk", 0, mid + 1, cols - 1, mid + 1)
    m.paint("ground_cracked", 0, mid, 3, mid)
    m.paint("ground_cracked", cols - 4, mid, cols - 1, mid)

    # 支路（生活街）：8 格周期，跳过主街两侧
    for x in range(4, cols - 4, 8):
        if abs(x - mid) <= 2:
            continue
        m.street("ground_asphalt", x, 0, x, rows - 1)
    for y in range(4, rows - 4, 8):
        if abs(y - mid) <= 2:
            continue
        m.street("ground_asphalt", 0, y, cols - 1, y)

    # 特色地块
    # 西北停车场：整片碎石 + 整排残车
    m.paint("ground_concrete", 1, 1, cols // 4, 5)
    # 东北加油站：油桶 + 发电机 + 枯树
    m.paint("ground_concrete", cols - cols // 4, 1, cols - 2, 4)
    # 两处废墟地块（东南 + 西南）：瓦砾 + 破墙 + 枯盆栽
    m.paint("ground_rubble", cols - 8, rows - 7, cols - 3, rows - 3)
    m.paint("ground_rubble", 2, rows - 7, 6, rows - 3)

    # ---- 沿街店铺：主街两侧人行道内侧，雨棚为主、两层楼点缀 ----
    for gx in range(2, cols - 2, 2):
        if any(abs(gx - x) <= 1 for x in range(4, cols - 4, 8)):
            continue
        if jitter(gx, mid - 1) < 0.75:
            m.place("house_awning", gx, mid - 2, 0)
        else:
            m.place("house_2story", gx, mid - 2, 0)
        if jitter(gx, mid + 1) < 0.75:
            m.place("house_awning", gx, mid + 2, 0)
        else:
            m.place("house_2story", gx, mid + 2, 0)

    # ---- 生活街块：支路之间的街区，4 格周期摆住宅 + 院墙 ----
    kinds = ["house_4x4", "house_2story", "house_8x4"]
    block = 4
    placed = 0
    for by in range(2, rows - 4, block):
        if abs(by - mid) <= 2:
            continue
        for bx in range(2, cols - 4, block):
            if abs(bx - mid) <= 2:
                continue
            if any(abs(bx - x) <= 1 for x in range(4, cols - 4, 8)):
                continue
            if any(abs(by - y) <= 1 for y in range(4, rows - 4, 8)):
                continue
            kind = kinds[int(jitter(bx, by) * float(len(kinds))) % len(kinds)]
            rot = 0 if jitter(by, bx) < 0.5 else 1
            if m.place(kind, bx, by, rot):
                placed += 1
                # 街角补一栋小院，让街区不是整齐的棋盘
                if jitter(bx + 1, by + 1) > 0.72:
                    m.place("house_4x4", bx + 2, by + 2, (bx + by) % 2)
    # 院墙：沿支路内侧断续拉矮铁丝网与砖矮墙，围出院落
    for x in range(4, cols - 4, 8):
        for gy in range(2, rows - 4, 4):
            if any(abs(gy - y) <= 1 for y in range(4, rows - 4, 8)):
                continue
            if jitter(x, gy) > 0.45:
                m.wall_at(x + 1, gy, 1, 1.2, True, "brick")
            elif jitter(gy, x) > 0.5:
                m.prop_at("wire_fence", x - 1, gy, 0)
    for y in range(4, rows - 4, 8):
        for gx in range(2, cols - 4, 4):
            if any(abs(gx - x) <= 1 for x in range(4, cols - 4, 8)):
                continue
            if jitter(gx, y) > 0.45:
                m.wall_at(gx, y + 1, 1, 1.2, False, "brick")
            elif jitter(y, gx) > 0.5:
                m.prop_at("wire_fence", gx, y - 1, 0)

    # ---- 三层公寓：贴主街的街块放 CQB 大型建筑，每图至少 2 栋 ----
    if size_id == "small":
        big_spots = [(2, mid - 7), (cols - 4, mid + 3), (mid + 3, 6)]
    elif size_id == "medium":
        big_spots = [(6, mid - 9), (cols - 6, mid + 5), (mid + 9, 8), (mid - 9, rows - 6)]
    else:
        big_spots = [(6, mid - 13), (cols - 8, mid + 5), (mid + 13, 8),
                     (mid - 11, rows - 8), (mid + 5, rows - 6)]
    big_placed = 0
    for bx, by in big_spots:
        if m.place("house_3story", bx, by, 0):
            big_placed += 1

    # ---- 停车场：整排残车 + 水泥墩挡道 ----
    for i in range(3):
        m.prop_at("car_wreck", 2 + i * 2, 2 + i, 0 if i % 2 == 0 else 2)
        m.prop_at("car_wreck", 2 + i * 2, 4, 1)
        if i == 1:
            m.prop_at("bus_wreck", 8, 2, 0)
    for gx in range(1, cols // 4, 3):
        m.prop_at("concrete_block", gx, 5, 0)

    # ---- 加油站：油桶 + 发电机 + 枯树，夜里是热成像的明点 ----
    m.prop_at("oil_drum", cols - cols // 4, 2, 0)
    m.prop_at("oil_drum", cols - cols // 4 - 1, 3, 0)
    m.prop_at("generator", cols - 4, 2, 0)
    m.prop_at("dead_tree", cols - 3, 4, 0)
    m.prop_at("billboard", cols - 5, 3, 1)

    # ---- 废墟地块：破墙 + 瓦砾 + 枯盆栽 + 油桶 ----
    for gx in range(cols - 7, cols - 3, 2):
        m.wall_at(gx, rows - 6, 1, 2.2, True, "concrete", door=False, window=False)
    m.prop_at("rubble_pile", cols - 5, rows - 5, 0)
    m.prop_at("plant_dead", cols - 4, rows - 4, 0)
    m.prop_at("tire_stack", cols - 6, rows - 3, 0)
    for gx in range(3, 7, 2):
        m.wall_at(gx, rows - 6, 1, 2.2, False, "concrete")
    m.prop_at("rubble_pile", 4, rows - 5, 0)
    m.prop_at("oil_drum", 5, rows - 4, 0)

    # ---- 街道家具：路灯每 24m、残车每 40m、沙袋/路障每 80m ----
    for x in range(3, cols - 3, 6):
        m.prop_at("light_pole", x, mid - 1, 0)
        m.prop_at("light_pole", x, mid + 1, 0)
    for y in range(3, rows - 3, 6):
        m.prop_at("light_pole", mid - 1, y, 0)
        m.prop_at("light_pole", mid + 1, y, 0)
    for i, y in enumerate(range(5, rows - 5, 10)):
        m.prop_at("car_wreck", mid - 2 if i % 2 == 0 else mid + 2, y,
                  0 if i % 2 == 0 else 2)
    for i, x in enumerate(range(5, cols - 5, 10)):
        m.prop_at("car_wreck", x, mid - 2 if i % 2 == 0 else mid + 2,
                  0 if i % 2 == 0 else 2)
    for i, y in enumerate(range(8, rows - 8, 20)):
        if i % 2 == 0:
            m.prop_at("sandbag", mid - 3, y, 0)
        else:
            m.prop_at("barricade", mid + 3, y, 0)
    for i, x in enumerate(range(8, cols - 8, 20)):
        if i % 2 == 0:
            m.prop_at("barrel_fire", x, mid + 3, 0)
        else:
            m.prop_at("trash_bin", x, mid - 3, 0)
    # 路口街道家具：路牌、消防栓、枯树
    for x in range(4, cols - 4, 8):
        if abs(x - mid) <= 2:
            continue
        m.prop_at("street_sign", x, mid + 2, 0)
        m.prop_at("hydrant", x + 1, mid + 2, 0)
    m.prop_at("dead_tree", 2, 2, 0)
    m.prop_at("dead_tree", cols - 2, rows - 2, 0)
    m.prop_at("traffic_cone", mid + 1, 2, 0)
    m.prop_at("tire_stack", 2, rows - 3, 0)
    m.prop_at("crates", cols - 4, rows - 4, 0)
    return m, "临城街区_%s" % size_id, placed + big_placed


# ---------------------------------------------------------------- 汇总
def build_oldtown():
    """老城窄巷：从「摩加迪沙巷战」抽出来的加长版。

    同一套骨架（6 格一条巷 + 2 格步长棚屋），放大到 144×144、巷网更密，
    并在每个街区中心立一栋三层楼当地标——原作一局只走 3 个街区，
    这张图要跑满整片，靠三层楼和死胡同院子制造高低差。
    """
    cols, rows = 36, 36          # 144×144 m
    m = TileMap(cols, rows)
    m.fill("ground_dirt")
    lane_x = list(range(4, cols - 1, 6))
    lane_y = list(range(4, rows - 1, 6))
    for x in lane_x:
        m.street("ground_cracked", x, 0, x, rows - 1)
    for y in lane_y:
        m.street("ground_cracked", 0, y, cols - 1, y)
    # 两条主街：沥青 + 人行道，作为唯一的长射界
    mid_x = lane_x[len(lane_x) // 2]
    mid_y = lane_y[len(lane_y) // 2]
    m.street("ground_asphalt", mid_x, 0, mid_x, rows - 1)
    m.street("ground_asphalt", 0, mid_y, cols - 1, mid_y)
    m.street("ground_sidewalk", mid_x - 1, 0, mid_x - 1, rows - 1)
    m.street("ground_sidewalk", mid_x + 1, 0, mid_x + 1, rows - 1)
    m.street("ground_sidewalk", 0, mid_y - 1, cols - 1, mid_y - 1)
    m.street("ground_sidewalk", 0, mid_y + 1, cols - 1, mid_y + 1)

    x_edges = [-1] + lane_x + [cols]
    y_edges = [-1] + lane_y + [rows]
    for i in range(len(x_edges) - 1):
        x0, x1 = x_edges[i] + 1, x_edges[i + 1] - 1
        for j in range(len(y_edges) - 1):
            y0, y1 = y_edges[j] + 1, y_edges[j + 1] - 1
            if x1 - x0 < 1 or y1 - y0 < 1:
                continue
            for gy in range(y0, y1 + 1, 2):
                for gx in range(x0, x1 + 1, 2):
                    h = jitter(gx, gy)
                    # 34% 留院子：老城的院子是天然的近距离交火空间
                    if h < 0.34:
                        continue
                    if h > 0.88:
                        m.place("house_2story", gx, gy, (gx + gy) % 2)
                    else:
                        m.place("house_4x4", gx, gy, (gx + gy) % 2)
            # 街区中心的地标三楼：占 2×2 格，只放一栋，别把街区塞满
            cx = (x0 + x1) // 2
            cy = (y0 + y1) // 2
            if jitter(cx, cy) > 0.45:
                m.place("house_3story", cx, cy, (cx + cy) % 2)

    # 市集长廊：南侧一整排雨棚店铺
    for gx in range(1, cols - 1, 2):
        if jitter(gx, rows - 3) > 0.3:
            m.place("house_awning", gx, rows - 2, 0)

    # 每个路口都堵：烧毁的车 + 沙袋/路障，拐角必有遮挡
    idx = 0
    for x in lane_x:
        for y in lane_y:
            m.prop_at("car_wreck", x, y, idx % 4)
            if idx % 2 == 0:
                m.prop_at("sandbag", x, max(0, y - 2), 0)
            else:
                m.prop_at("barricade", x, max(0, y - 2), 0)
            idx += 1
    m.prop_at("bus_wreck", lane_x[1], lane_y[-2], 0)
    m.prop_at("billboard", lane_x[2], lane_y[1], 1)
    for i, x in enumerate(lane_x):
        for y in (1, rows - 2):
            if i % 2 == 0:
                m.prop_at("light_pole", x + 1, y, 0)
    scatter = [
        (lane_x[0] + 1, 2, "tire_stack"),
        (lane_x[1] + 1, lane_y[0] + 3, "barrel_fire"),
        (lane_x[2] + 2, lane_y[1] + 2, "crates"),
        (lane_x[3] + 1, lane_y[2] + 4, "rubble_pile"),
        (lane_x[-1] - 1, lane_y[-1] - 3, "barrel_fire"),
        (lane_x[0] + 2, lane_y[-1] - 1, "tire_stack"),
        (lane_x[0], 2, "mattress"),
        (lane_x[1], lane_y[1] + 1, "trash_bin"),
        (lane_x[2], lane_y[2] + 2, "pallet"),
        (lane_x[3], lane_y[0] + 2, "oil_drum"),
        (lane_x[-2] + 1, lane_y[0] + 1, "generator"),
        (lane_x[0] + 1, lane_y[-2] + 1, "ammo_crate"),
    ]
    for gx, gy, tid in scatter:
        m.prop_at(tid, gx, gy, 0)
    return m, "老城窄巷"


def build_checkpoint():
    """公路检查站：一条 16 米双车道横贯全图，两端设卡。

    原型是伊拉克/阿富汗公路上的临时检查站：混凝土隔离墩摆成 S 形逼车辆减速，
    两侧是荒地、集装箱堆和零星民房——交火全压在公路与卡口这两个平面上，
    中间的公路是整张图唯一的长射界，其余都被沙袋和货柜切碎。
    """
    cols, rows = 40, 24          # 160×96 m
    m = TileMap(cols, rows)
    m.fill("ground_dirt")
    road_y = rows // 2
    # 公路：4 格宽（16 米）沥青 + 两侧路肩
    m.street("ground_asphalt", 0, road_y - 2, cols - 1, road_y + 2)
    m.street("ground_sidewalk", 0, road_y - 3, cols - 1, road_y - 3)
    m.street("ground_sidewalk", 0, road_y + 3, cols - 1, road_y + 3)

    for cx in (7, cols - 8):
        # 岗亭 + 沙袋工事
        m.place("house_4x4", cx, road_y - 6, 0)
        m.prop_at("sandbag", cx + 1, road_y - 4, 0)
        m.prop_at("sandbag", cx + 1, road_y + 4, 0)
        # 隔离墩 S 形：车辆要蛇形通过，步兵也得绕着走
        for i in range(4):
            gy = road_y - 2 + (i % 2) * 3
            m.prop_at("concrete_block", cx - 2 + i, gy, 0)
        m.prop_at("barricade", cx - 1, road_y + 1, 0)
        m.prop_at("light_pole", cx, road_y - 5, 0)
        m.prop_at("traffic_cone", cx + 2, road_y - 1, 0)
        m.prop_at("traffic_cone", cx + 2, road_y + 1, 0)
        m.prop_at("street_sign", cx - 3, road_y - 5, 0)
        m.prop_at("billboard", cx + 3, road_y - 6, 1)

    # 北侧：集装箱堆场（两排，错位摆放，形成巷道）
    for gx in range(3, cols - 3, 6):
        m.place("container", gx, 2, 0)
        if jitter(gx, 3) > 0.45:
            m.place("container", gx + 2, 2, 1)
        if jitter(gx, 5) > 0.5:
            m.place("container", gx, 5, 0)
    # 南侧：零星民房 + 油桶
    for gx in range(5, cols - 6, 9):
        m.place("house_4x4", gx, rows - 4, 0)
        if jitter(gx, rows - 3) > 0.5:
            m.place("house_2story", gx + 3, rows - 5, 0)
    # 荒野散件
    scatter = [
        (2, 8, "tire_stack"),
        (cols - 4, 9, "rubble_pile"),
        (2, rows - 6, "oil_drum"),
        (cols - 3, rows - 7, "crates"),
        (cols // 2, 2, "generator"),
        (cols // 2 + 1, rows - 2, "pallet"),
        (4, road_y, "car_wreck"),
        (cols - 5, road_y, "car_wreck"),
        (cols // 2, road_y, "bus_wreck"),
    ]
    for gx, gy, tid in scatter:
        m.prop_at(tid, gx, gy, 0)
    return m, "公路检查站"


def build_school():
    """废弃校园：U 形三层教学楼围出中央操场，外加围墙与体育馆。

    学区战的经典地形：中央操场是唯一开阔的长射界，走廊教室是近距离绞肉，
    围墙留南北两道门（也是 AI 迂回的必经点），体育馆是全图唯一的封闭大空间。
    """
    cols, rows = 32, 32          # 128×128 m
    m = TileMap(cols, rows)
    m.fill("ground_concrete")
    # 操场：中央沥青球场 + 两侧看台边线
    m.paint("ground_asphalt", 9, 11, 22, 22)
    m.paint("ground_rubble", 11, 13, 20, 20)

    # 北教学楼：4 栋三层，间隔 4 格
    for gx in range(6, 28, 5):
        m.place("house_3story", gx, 5, 0)
    # 西、东教学楼：竖排
    for gy in range(10, 24, 5):
        m.place("house_3story", 4, gy, 1)
        m.place("house_3story", 28, gy, 1)

    # 体育馆（8×8）+ 食堂（8×4）
    m.place("house_8x8", 7, 27, 0)
    m.place("house_8x4", 20, 27, 0)
    m.place("house_awning", 26, 27, 0)

    # 围墙：贴地图内缘一圈，南北各留 4 格宽的大门
    gate_x0, gate_x1 = cols // 2 - 2, cols // 2 + 2
    for gx in range(1, cols - 1):
        if gate_x0 <= gx <= gate_x1:
            continue
        m.wall_at(gx, 1, 1, 2.4, False, "concrete")
        m.wall_at(gx, rows - 2, 1, 2.4, False, "concrete")
    for gy in range(2, rows - 2):
        m.wall_at(1, gy, 1, 2.4, True, "concrete")
        m.wall_at(cols - 2, gy, 1, 2.4, True, "concrete")

    # 操场边的散件：看台沙袋、单杠区、垃圾桶
    scatter = [
        (8, 12, "sandbag"),
        (8, 21, "sandbag"),
        (23, 12, "sandbag"),
        (23, 21, "sandbag"),
        (10, 10, "crates"),
        (21, 23, "barrel_fire"),
        (6, 17, "tire_stack"),
        (26, 18, "pallet"),
        (15, 25, "traffic_cone"),
        (16, 25, "traffic_cone"),
    ]
    for gx, gy, tid in scatter:
        m.prop_at(tid, gx, gy, 0)
    return m, "废弃校园"




# ---------------------------------------------------------------- 远郊长街
## 三档高度的沙丘件：矮 1.2 / 中 2.0 / 高 2.8 米。
DUNE_CLASSES = {
    "low": ("dune_crest_low", "dune_slope_low"),
    "mid": ("dune_crest", "dune_slope"),
    "high": ("dune_crest_high", "dune_slope_high"),
}


def _dune_segment(m, x0, y, length, kind):
    """一小段断开的土坎：脊顶 length 格 + 南北两条陡坡 + 两端收坡。

    朝向规则（和 tile_kit._dune_slope 一致）：rot0 向北抬、rot1 向西抬、
    rot2 向南抬、rot3 向东抬。坡件永远"脚朝外、肩朝脊"。
    """
    crest, slope = DUNE_CLASSES[kind]
    placed = 0
    for x in range(x0, x0 + length):
        if m.place(crest, x, y, 0):
            placed += 1
    if placed == 0:
        return
    for x in range(x0, x0 + length):
        m.place(slope, x, y - 1, 2)      # 北侧：向南抬
        m.place(slope, x, y + 1, 0)      # 南侧：向北抬
    m.place(slope, x0 - 1, y, 3)         # 西端：向东抬
    m.place(slope, x0 + length, y, 1)    # 东端：向西抬


def _dune_field(m, bands, x0, x1):
    """一条带子上摆一串断开的土坎：长短不一、断口不等、三档高度、上下错位。

    刻意不规整：靠 jitter() 的确定性伪随机决定断口宽度、每段长度、纵向错位与高度档，
    同一格永远同一结果，所以地图可复现；但整体看起来是"沙丘被风切成一截一截"，
    而不是一条从头贯到尾的等高坝。
    """
    for y in bands:
        x = x0
        while x < x1:
            j = jitter(x, y)
            x += 1 + int(j * 3)                      # 断口 1~3 格
            if x >= x1:
                break
            length = 2 + int(jitter(x, y + 17) * 4)  # 每段 2~5 格
            yoff = -1 + int(jitter(x, y + 31) * 3)   # 纵向错位 -1/0/+1
            r = jitter(x, y + 53)
            kind = "low" if r < 0.4 else ("mid" if r < 0.75 else "high")
            _dune_segment(m, x, y + yoff, length, kind)
            x += length + 1


def build_longstreet():
    """远郊长街：256 米长的荒漠公路，专供狙击与精确步枪。

    南北一条 8 米宽柏油路直穿全图（出生点在南端，正对 230+ 米射界），
    路两侧是横向沙丘带（2 米高：能趴着架枪、也能挡住视线绕行），
    南北各一座小村落做近距离区，中段一栋三层塔楼与一栋两层民房当制高点。
    cols=32（128 m）× rows=64（256 m）。
    """
    cols, rows = 32, 64
    m = TileMap(cols, rows)
    m.fill("ground_sand")

    # ---- 公路：贯穿南北的主射界骨架 ----
    m.street("ground_cracked", 15, 1, 16, rows - 2)
    # 路肩：沙地被压实成土路，和公路做过渡，避免一条黑路直接切在沙里。
    m.paint("ground_dirt", 14, 1, 14, rows - 2)
    m.paint("ground_dirt", 17, 1, 17, rows - 2)
    # 南端出生点广场与北端村落空地
    m.paint("ground_concrete", 12, rows - 8, 19, rows - 2)
    m.paint("ground_concrete", 11, 2, 20, 9)


    # ---- 南北两座小村落：近距离区，逼人离开长射界 ----
    south_houses = [
        (3, 56, "house_2story", 0), (7, 57, "house_4x4", 0),
        (23, 56, "house_2story", 0), (27, 57, "house_awning", 1),
        (4, 61, "house_8x4", 0), (24, 61, "house_8x4", 0),
    ]
    north_houses = [
        (3, 3, "house_2story", 0), (8, 2, "house_4x4", 0),
        (23, 3, "house_2story", 0), (27, 2, "house_awning", 1),
        (4, 8, "house_4x4", 0), (25, 8, "house_4x4", 0),
    ]
    for gx, gy, tid, rot in south_houses + north_houses:
        m.place(tid, gx, gy, rot)

    # ---- 中段制高点：西侧三层塔楼（全图最好的狙位）、东侧两层民房 ----
    m.place("house_3story", 30, 29, 0)
    m.place("house_2story", 2, 30, 0)
    m.place("house_8x8", 27, 44, 0)      # 路东中段仓库：可绕后可架枪
    m.place("house_8x4", 3, 46, 0)

    # ---- 土坎（沙丘）：只在路两侧，断断续续、高低不一 ----
    # 路肩（gx13~18）一律空着，主射界 248 米不能断；土坎是掩体与挡视线，
    # 坡面刻意做成 48°+ 上不去（见 tile_kit._dune_slope）。
    bands = [6, 11, 16, 21, 26, 31, 36, 41, 46, 51, 56]
    _dune_field(m, bands, 2, 12)     # 西侧带
    _dune_field(m, bands, 19, 30)    # 东侧带
    # 中段再撒几坨孤立的小土包，破掉"两条平行带"的规整感。
    for gy, gx, kind in [(24, 9, "low"), (33, 22, "mid"), (44, 10, "high"),
                         (14, 21, "low"), (50, 22, "mid"), (29, 8, "low")]:
        _dune_segment(m, gx, gy, 2, kind)


    # ---- 公路边掩体：交替左右，间距 4~6 格，绝不压在路中央 ----
    cover_line = [
        (14, 58, "sandbag", 0), (17, 55, "barricade", 0),
        (14, 51, "car_wreck", 2), (18, 47, "container", 0),
        (13, 43, "bus_wreck", 0), (18, 39, "sandbag", 0),
        (14, 35, "barricade", 0), (18, 31, "car_wreck", 0),
        (13, 27, "crates", 0), (18, 23, "container", 0),
        (14, 19, "sandbag", 0), (18, 15, "bus_wreck", 0),
        (13, 11, "barricade", 0), (18, 7, "car_wreck", 2),
        (14, 4, "sandbag", 0),
    ]
    for gx, gy, tid, rot in cover_line:
        m.prop_at(tid, gx, gy, rot)

    # ---- 细节：路牌、枯树、油桶、村口围墙 ----
    for gy in range(6, rows - 4, 7):
        m.prop_at("dead_tree", 9, gy, 0)
        m.prop_at("dead_tree", 22, gy + 3, 0)
    # 路牌与灯杆一律放在路肩外（路是 gx15~16）：立在路面上会变成 30 米处的
    # 一堵小墙，把 248 米的主射界撕成两段。
    for gy in (12, 26, 40, 54):
        m.prop_at("street_sign", 14, gy, 0)
        m.prop_at("light_pole", 17, gy, 0)
    m.prop_at("billboard", 12, rows - 6, 0)
    m.prop_at("billboard", 19, 5, 0)
    m.prop_at("barrel_fire", 12, 45, 0)
    m.prop_at("tire_stack", 19, 33, 0)
    m.prop_at("traffic_cone", 14, 12, 0)
    m.prop_at("traffic_cone", 17, 12, 0)
    # 村口各留一道断墙：既是掩体，也提示"这里开始进村了"。
    for gx in (12, 13, 14, 17, 18, 19):
        m.wall_at(gx, rows - 9, 1, 1.2, True, "concrete")
    for gx in (11, 12, 19, 20):
        m.wall_at(gx, 10, 1, 1.2, True, "brick")

    return m, "远郊长街"


BUILDERS = {
    "longstreet": build_longstreet,
    "mogadishu": build_mogadishu,
    "prypiat": build_prypiat,
    "portyard": build_portyard,
    "mainstreet": build_mainstreet,
    "oldtown": build_oldtown,
    "checkpoint": build_checkpoint,
    "school": build_school,
}


def _write(tilemap, label):
    """写出一张地图的 JSON（4 空格风格与编辑器一致）。"""
    data = tilemap.to_dict()
    path = os.path.join(OUT_DIR, "%s.json" % label)
    with open(path, "w", encoding="utf-8", newline="\n") as fh:
        json.dump(data, fh, ensure_ascii=False, indent=1)
        fh.write("\n")
    return data


def main(argv):
    wanted = argv[1:] or list(BUILDERS)
    os.makedirs(OUT_DIR, exist_ok=True)
    # 瓦片街区按三档尺寸各出一份，部署台「地图大小」切换加载哪一份。
    if "district" in wanted:
        for size_id in DISTRICT_SIZES:
            tilemap, label, placed = build_district(size_id)
            _write(tilemap, label)
            issues = audit_buildings(tilemap)
            print("district-%-7s %s %dx%d (%.0f×%.0f m) 楼=%d 瑕疵=%d" % (
                size_id, label, tilemap.cols, tilemap.rows,
                tilemap.cols * CELL, tilemap.rows * CELL, placed, len(issues)))
            for issue in issues[:6]:
                print("              ! " + issue)
        wanted = [k for k in wanted if k != "district"]
        if not wanted:
            return 0
    for key in wanted:
        builder = BUILDERS.get(key)
        if builder is None:
            print("未知地图: %s（可选 %s）" % (key, ", ".join(BUILDERS)))
            return 2
        tilemap, label = builder()
        _write(tilemap, label)
        picked = tilemap.enemy_spawns()
        data = tilemap.to_dict()
        counts = {}
        for entry in data["tiles"]:
            counts[entry["id"]] = counts.get(entry["id"], 0) + 1
        print("%-10s %s  %dx%d (%.0f×%.0f m)  tiles=%d fine=%d spawns=%d" % (
            key, label, tilemap.cols, tilemap.rows, tilemap.cols * CELL,
            tilemap.rows * CELL, len(data["tiles"]), len(data["fine"]), len(picked)))
        print("           建筑: " + ", ".join(
            "%s×%d" % kv for kv in sorted(counts.items(), key=lambda kv: -kv[1])
            if kv[0].startswith(("house", "container", "wall_"))))
        if len(picked) < 8:
            print("           ⚠ 出生点只有 %d 个，敌人数会被压到 %d" % (len(picked), len(picked)))
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))

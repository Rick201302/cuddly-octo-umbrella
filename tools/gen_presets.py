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
    "house_shopflat": (2, 1),
    "house_cornerstore": (2, 1),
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

    def marking(self, x, z, length, along_x=True, style="dash", w=0.15):
        """路面标线：纯视觉贴花，不占格、不进导航。坐标是米（世界坐标）。

        style: dash 虚线 / solid 实线 / yellow 黄色实线。
        """
        self._check(x, z)
        self.fine.append({"kind": "marking", "x": round(x, 2), "z": round(z, 2),
                          "rot": 0 if along_x else 1, "len": round(length, 2),
                          "style": style, "w": w})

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
            if entry["kind"] == "marking":
                continue  # 标线不占格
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


# ---------------------------------------------------------------- 临城街区
#
# 定位：4 m 巷战网 + 12~24 m 小街块，专给冲锋枪 / 霰弹枪打的 CQB 图。
# 上一版按"真实城市"做 16 m 干道 + 24~40 m 街块，射界均值 66 m、六成格子能
# 看 60 m 以上——那是步枪图。这一版按下面几条重排：
#
# 1. 路网窄而密：只留一条 12 m 主街（两侧人行道夹 4 m 车道）和一条同样宽的
#    横街，其余全是 4 m 后巷；街块 12~24 m 见方，不再有 40 m 大院。
# 2. 街块四面贴楼：南北沿街连续排店铺/民房，够宽时东西也排，中间只留 1~2 格
#    天井；天井从后巷或立面上的缺口进出，形成"楼—巷—院—巷—楼"的贴身距离。
# 3. 后巷打断：横向后巷每隔几格塞一间过街小屋，把 4 m 巷子切成 S 形，
#    全图没有一条能从头看到尾的直线。
# 4. 干道设卡：主街/横街每隔 8 格用公交、残车、隔离墩占掉三格路幅里的两格，
#    只留一侧能过人，长射界被切成 30 m 以内。
# 5. 地标收敛：广场/停车场/加油站只占少数街块，数量按尺寸给，不再让每张图
#    都有四五个空场子。
#
# 与建图器的硬约束保持一致：建筑不贴地图边界（≤ n-2），街道与院子留够
# 奇数格给敌人出生点（建图器只在 gx/gy 都为奇数的格取样）。

## 沿街立面首选雨棚店铺，混两层楼与一间小门面。
DISTRICT_SHOP_POOL = [
    "house_awning", "house_awning", "house_awning",
    "house_2story", "house_4x4", "house_awning",
    "house_shopflat", "house_cornerstore",
]
## 院内/后排住宅，不再出现雨棚。
DISTRICT_HOUSE_POOL = [
    "house_4x4", "house_4x4", "house_2story", "house_4x4", "house_8x4",
]
## 院子里的杂物：视觉 + 低位掩体。
DISTRICT_YARD_PROPS = [
    "crates", "trash_bin", "pallet", "cable_spool", "tire_stack",
    "rubble_pile", "fridge", "mattress", "chair_ruined", "table_ruined",
    "dead_tree", "plant_dead",
    "dumpster", "vending_machine", "phone_booth", "utility_transformer",
]
## 废墟地块里散落的构件。
DISTRICT_RUIN_PROPS = [
    "rubble_pile", "rubble_pile", "tire_stack", "oil_drum", "crates",
    "dead_tree", "plant_dead", "mattress", "fridge",
    "dumpster", "utility_transformer",
]


def _dh(*parts):
    """确定性哈希：同一组输入永远同一个值，地图完全可复现（联机两端必须一致）。"""
    h = 2166136261
    for part in parts:
        h ^= int(part) & 0xFFFFFFFF
        h = (h * 16777619) & 0xFFFFFFFF
    return h


def _hr(*parts):
    """哈希出来的 0..1，替代不可复现的随机。"""
    return (_dh(*parts) & 0xFFFF) / 65535.0


def _pick(pool, *parts):
    return pool[int(_dh(*parts) % len(pool))]


def _road(m, x0, y0, x1, y1):
    m.street("ground_asphalt", x0, y0, x1, y1)


def _walk_v(m, x, y0, y1):
    """竖向人行道：换地面材质并禁建——paint 不禁建，人行道上不能长楼。"""
    if x < 0 or x >= m.cols:
        return
    m.paint("ground_sidewalk", x, y0, x, y1)
    for gy in range(max(0, y0), min(m.rows, y1 + 1)):
        m.no_build.add((x, gy))


def _walk_h(m, x0, x1, y):
    if y < 0 or y >= m.rows:
        return
    m.paint("ground_sidewalk", x0, y, x1, y)
    for gx in range(max(0, x0), min(m.cols, x1 + 1)):
        m.no_build.add((gx, y))


def _axis_layout(n, mid):
    """一条轴上的街区划分：中间一条 3 格主街，两侧交替铺 3~6 格小街块与 1 格后巷。

    返回 (blocks, corridors)。主街走廊是 3 格（人行道 + 车道 + 人行道），
    支巷一律 1 格（4 m），街块之间只隔一条两人并行的窄巷。
    """
    blocks = []
    corrs = [(mid - 1, mid + 1)]
    cursor = mid - 2
    while cursor >= 1:
        bw = 3 + int(_hr(cursor, n, 63) * 4)     # 3~6 格 = 12~24 m
        start = max(1, cursor - bw + 1)
        if cursor - start + 1 < 2:
            break
        blocks.append((start, cursor))
        cursor = start - 1
        if cursor < 1:
            break
        corrs.append((cursor, cursor))           # 1 格后巷
        cursor -= 1
    cursor = mid + 2
    while cursor <= n - 2:
        bw = 3 + int(_hr(cursor, n, 64) * 4)
        end = min(n - 2, cursor + bw - 1)
        if end - cursor + 1 < 2:
            break
        blocks.append((cursor, end))
        nxt = end + 1
        if nxt > n - 2:
            break
        corrs.append((nxt, nxt))
        cursor = nxt + 1
    return sorted(blocks), sorted(corrs)


def _corridor_cells(s, e):
    """把走廊拆成（人行道格, 车行道格）：3 格主街两侧人行道，1 格后巷全是路面。"""
    if e - s >= 2:
        return [s, e], list(range(s + 1, e))
    if e - s == 1:
        return [s], [e]
    return [], [s]


def _front_h(m, x0, x1, edge, downward, pool, placed, skip=0.08, seed=0):
    """沿东西向街道摆一排在 edge 行起步的临街建筑（进深 1 格）。

    downward=True ：edge 是街块最北一排，建筑往下排（面朝北街）；
    downward=False：edge 是最南一排，建筑往上排（面朝南街）。
    """
    gx = x0
    while gx <= x1:
        if _hr(gx, edge, seed) < skip:
            gx += 1                      # 空一格 = 门洞 / 过道 / 空地
            continue
        tile_id = _pick(pool, gx, edge, seed + 1)
        bw, bd = footprint(tile_id, 0)
        if gx + bw - 1 > x1:
            # 尾巴上塞一间小门面（1 格），别让街尾空出缺口
            tile_id = "house_4x4"
            bw, bd = footprint(tile_id, 0)
            if gx + bw - 1 > x1:
                break
        gy = edge if downward else edge - bd + 1
        if gx < 1 or gy < 1 or gx + bw > m.cols - 1 or gy + bd > m.rows - 1:
            tile_id = "house_4x4"
            bw, bd = footprint(tile_id, 0)
            gy = edge if downward else edge - bd + 1
            if gx < 1 or gy < 1 or gx + bw > m.cols - 1 or gy + bd > m.rows - 1:
                gx += 1
                continue
        if m.place(tile_id, gx, gy, 0):
            placed += 1
            gx += bw
        else:
            gx += 1
    return placed


def _front_v(m, y0, y1, edge, rightward, pool, placed, skip=0.12, seed=0):
    """沿南北向后巷摆临街建筑：rot=1，面宽 1 格、进深 2 格。"""
    gy = y0
    while gy <= y1:
        if _hr(edge, gy, seed) < skip:
            gy += 1
            continue
        tile_id = _pick(pool, edge, gy, seed + 1)
        bw, bd = footprint(tile_id, 1)
        if gy + bd - 1 > y1:
            tile_id = "house_4x4"
            bw, bd = footprint(tile_id, 1)
            if gy + bd - 1 > y1:
                break
        gx = edge if rightward else edge - bw + 1
        if gx < 1 or gy < 1 or gx + bw > m.cols - 1 or gy + bd > m.rows - 1:
            tile_id = "house_4x4"
            bw, bd = footprint(tile_id, 1)
            gx = edge if rightward else edge - bw + 1
            if gx < 1 or gy < 1 or gx + bw > m.cols - 1 or gy + bd > m.rows - 1:
                gy += 1
                continue
        if m.place(tile_id, gx, gy, 1):
            placed += 1
            gy += bd
        else:
            gy += 1
    return placed


def _scatter_yard(m, x0, y0, x1, y1, seed=9, chance=0.2):
    """在还空着的院子里撒杂物：一格一件，不压建筑。"""
    for gy in range(y0, y1 + 1):
        for gx in range(x0, x1 + 1):
            if not m.free(gx, gy):
                continue
            if _hr(gx, gy, seed) >= chance:
                continue
            m.prop_at(_pick(DISTRICT_YARD_PROPS, gx, gy, seed + 1), gx, gy,
                      int(_dh(gx, gy, seed) % 4))


def _inner_rect(x0, y0, x1, y1):
    """立面之后剩下的天井：南北各让 1 排；够宽时东西各让 2 列（竖排进深 2 格）。"""
    inset_x = 2 if (x1 - x0 + 1) >= 6 else 1
    return x0 + inset_x, y0 + 1, x1 - inset_x, y1 - 1


def _perimeter(m, x0, y0, x1, y1, pool, placed, skip=0.08, seed=1):
    """四面贴街的街块：南北连续排楼，够宽时东西也排，中间只留 1~2 格天井。"""
    w = x1 - x0 + 1
    h = y1 - y0 + 1
    placed = _front_h(m, x0, x1, y0, True, pool, placed, skip=skip, seed=seed)
    if h >= 3:
        placed = _front_h(m, x0, x1, y1, False, pool, placed, skip=skip,
                          seed=seed + 1)
    if w >= 6:
        placed = _front_v(m, y0, y1, x0, True, pool, placed, skip=0.16,
                          seed=seed + 2)
        placed = _front_v(m, y0, y1, x1, False, pool, placed, skip=0.16,
                          seed=seed + 3)
    return placed


def _block_cover(m, x0, y0, x1, y1, seed):
    """天井里的隔墙与杂物：把「院子—院墙—院子」这一整条东西向通视切断。

    同一个街块行里的所有院子 y 范围相同，如果院子里空着，站在一个院里能
    顺着整排院子看到地图另一头（大图中实测有 160 m 直线）。所以在每个院子的
    某一列立一道贯通整个院深的南北向隔墙，把这条线截断；墙两侧仍各自通后巷。
    """
    ix0, iy0, ix1, iy1 = _inner_rect(x0, y0, x1, y1)
    w = ix1 - ix0 + 1
    h = iy1 - iy0 + 1
    if w >= 1 and h >= 1:
        # 隔墙位置按街块哈希抖动，别让所有院子的墙排成一条直线。
        order = [ix0 + (i + int(_hr(x0, y0, seed) * w)) % w for i in range(w)]
        mat = "brick" if _hr(x0, y0, seed + 2) > 0.4 else "concrete"
        for gx in order:
            # 逐行补墙：院子里可能已经摆了一间小屋，屋子上下的空行仍要堵住，
            # 否则同一条院子行上还能一路看到地图另一头。
            any_row = False
            for gy in range(iy0, iy1 + 1):
                if m.free(gx, gy):
                    any_row = True
                    break
            if not any_row:
                continue
            for gy in range(iy0, iy1 + 1):
                if m.free(gx, gy):
                    m.wall_at(gx, gy, 1, 2.6, False, mat)
            break
    _scatter_yard(m, ix0, iy0, ix1, iy1, seed=seed, chance=0.5)


def _plaza(m, x0, y0, x1, y1, placed):
    """被楼围住的小广场：水泥铺装 + 纪念碑 + 四角工事（只占天井，不碰立面）。"""
    m.paint("ground_concrete", x0, y0, x1, y1)
    cx = (x0 + x1) // 2
    cy = (y0 + y1) // 2
    if x1 - x0 >= 2 and y1 - y0 >= 2:
        if m.free(cx, cy):
            m.prop_at("billboard", cx, cy, 0)
        for dx, dy, prop in ((-1, 0, "concrete_block"), (1, 0, "concrete_block"),
                             (0, -1, "barrel_fire"), (0, 1, "sandbag")):
            gx, gy = cx + dx, cy + dy
            if x0 <= gx <= x1 and y0 <= gy <= y1 and m.free(gx, gy):
                m.prop_at(prop, gx, gy, 0)
    elif m.free(cx, cy):
        m.prop_at("billboard", cx, cy, 0)
    return placed


def _parking_block(m, x0, y0, x1, y1, placed):
    """停车场：两排车位夹一条车道，边角放水泥墩。"""
    m.paint("ground_concrete", x0, y0, x1, y1)
    lanes = (y0, y1) if y1 - y0 >= 2 else (y0,)
    for gy in lanes:
        for gx in range(x0, x1 + 1, 2):
            if m.free(gx, gy):
                m.prop_at("car_wreck", gx, gy, 0 if gy == y0 else 2)
    lane = (y0 + y1) // 2
    if lane not in lanes:
        for gx in range(x0, x1 + 1, 3):
            if m.free(gx, lane):
                m.prop_at("concrete_block", gx, lane, 0)
    return placed


def _gas_station(m, x0, y0, x1, y1, placed):
    """加油站场地：油桶 + 发电机 + 广告牌，夜里是热成像的明点。"""
    m.paint("ground_concrete", x0, y0, x1, y1)
    for gx in range(x0, x1 + 1, 2):
        if m.free(gx, y0):
            m.prop_at("oil_drum", gx, y0, 0)
    for gx, gy, prop, rot in ((x1, y1, "generator", 0), (x0, y1, "billboard", 1),
                              (x1, y0, "crates", 0), (x0, y0, "dead_tree", 0)):
        if gx != x1 or gy != y0:
            if m.free(gx, gy):
                m.prop_at(prop, gx, gy, rot)
    return placed


def _service_block(m, x0, y0, x1, y1, placed):
    """集装箱堆场：混凝土台面 + 交错堆放的货柜，硬掩体最密的一块。"""
    m.paint("ground_concrete", x0, y0, x1, y1)
    for gy in range(y0, y1 + 1, 2):
        for gx in range(x0, x1 + 1, 2):
            if m.free(gx, gy):
                m.prop_at("container", gx, gy, int(_dh(gx, gy, 51) % 2))
    return placed


def _ruin_block(m, x0, y0, x1, y1, placed):
    """废墟地块：塌了一半的楼，只剩几段承重墙，墙间是瓦砾与杂物。"""
    m.paint("ground_rubble", x0, y0, x1, y1)
    placed = _perimeter(m, x0, y0, x1, y1, DISTRICT_SHOP_POOL, placed,
                        skip=0.3, seed=21)
    ix0, iy0, ix1, iy1 = _inner_rect(x0, y0, x1, y1)
    for gy in range(iy0, iy1 + 1):
        for gx in range(ix0, ix1 + 1):
            if not m.free(gx, gy):
                continue
            r = _hr(gx, gy, 31)
            if r < 0.42:
                m.wall_at(gx, gy, 1, 2.2 if r < 0.15 else 1.2,
                          (gx + gy) % 2 == 0, "concrete")
            else:
                m.prop_at(_pick(DISTRICT_RUIN_PROPS, gx, gy, 32), gx, gy,
                          int(_dh(gx, gy, 33) % 4))
    return placed


def _apartment_block(m, x0, y0, x1, y1, placed):
    """公寓街块：四周贴街，天井正中立一栋三层公寓（CQB 主据点）。"""
    placed = _perimeter(m, x0, y0, x1, y1, DISTRICT_SHOP_POOL, placed, seed=1)
    cx = x0 + (x1 - x0 + 1) // 2 - 1
    cy = y0 + (y1 - y0 + 1) // 2 - 1
    for tile_id in ("house_3story", "house_2story"):
        for gx, gy in ((cx, cy), (x0 + 1, y0 + 1), (x0, y0 + 1), (x0 + 1, y0)):
            if gx < x0 or gy < y0:
                continue
            w, d = footprint(tile_id, 0)
            if gx + w - 1 > x1 or gy + d - 1 > y1:
                continue
            if m.place(tile_id, gx, gy, 0):
                placed += 1
                return placed
    return placed


def _fill_block(m, x0, y0, x1, y1, kind, placed):
    w = x1 - x0 + 1
    h = y1 - y0 + 1
    if w < 2 or h < 2:
        return placed

    if kind in ("plaza", "parking", "gas", "service"):
        # 地标不是一个空场子：先四面贴楼，地标只占中间那 1~2 格天井。
        placed = _perimeter(m, x0, y0, x1, y1, DISTRICT_SHOP_POOL, placed,
                            skip=0.06, seed=1)
        ix0, iy0, ix1, iy1 = _inner_rect(x0, y0, x1, y1)
        if ix1 - ix0 < 1 or iy1 - iy0 < 1:
            return _block_cover(m, x0, y0, x1, y1, 7)
        if kind == "plaza":
            return _plaza(m, ix0, iy0, ix1, iy1, placed)
        if kind == "parking":
            return _parking_block(m, ix0, iy0, ix1, iy1, placed)
        if kind == "gas":
            return _gas_station(m, ix0, iy0, ix1, iy1, placed)
        return _service_block(m, ix0, iy0, ix1, iy1, placed)

    if kind == "ruin":
        return _ruin_block(m, x0, y0, x1, y1, placed)
    if kind == "apartment":
        return _apartment_block(m, x0, y0, x1, y1, placed)

    placed = _perimeter(m, x0, y0, x1, y1, DISTRICT_SHOP_POOL, placed,
                        skip=0.05, seed=1 + int(_hr(x0, y0, 7) * 7))
    # 天井里再塞一间窄屋：小街块也能两排房子贴背，把巷战距离拉长
    ix0, iy0, ix1, iy1 = _inner_rect(x0, y0, x1, y1)
    if ix1 >= ix0 and iy1 - iy0 >= 1 and _hr(x0, y0, 17) > 0.45:
        gx = ix0 + (ix1 - ix0) // 2
        gy = iy0 + (iy1 - iy0) // 2
        tile_id = "house_2story" if _hr(gx, gy, 18) > 0.62 else "house_4x4"
        if m.place(tile_id, gx, gy, 0):
            placed += 1
    _block_cover(m, x0, y0, x1, y1, 23 + int(_hr(x0, y0, 29) * 11))
    return placed


def _drop_sealed(m):
    """拆掉被三面夹死的 1×1 小屋：门口全被邻居堵住，只会变成走不进的死格。

    拆掉后原地留一个 4 m 缺口，既通院子，也把连排楼切成能穿的门洞。
    """
    removed = 0
    for (gx, gy), (tid, rot) in list(m.cells.items()):
        w, d = footprint(tid, rot)
        if w != 1 or d != 1:
            continue
        open_sides = 0
        for c in ((gx + 1, gy), (gx - 1, gy), (gx, gy + 1), (gx, gy - 1)):
            if m.taken.get(c, None) is None and 0 <= c[0] < m.cols and 0 <= c[1] < m.rows:
                open_sides += 1
        if open_sides >= 2:
            continue
        del m.cells[(gx, gy)]
        m.taken.pop((gx, gy), None)
        removed += 1
    return removed


## 各民居的门朝哪一面（面号顺时针：0 北 / 1 东 / 2 南 / 3 西，未旋转时）。
DOOR_SIDES = {
    "house_4x4": (2,), "house_awning": (2,), "house_2story": (2,),
    "house_8x4": (2, 3),
    "house_shopflat": (1,), "house_cornerstore": (1, 3),
}


def _wall_cells(m):
    """精细墙段占住的格：一段 4 m 墙正好封死一格，BFS 必须把它当墙。"""
    cells = set()
    for e in m.fine:
        if e["kind"] != "wall":
            continue
        length = float(e["len"])
        along_x = int(e["rot"]) % 2 == 0
        steps = max(1, int(math.ceil(length / CELL)))
        for i in range(steps):
            off = -length * 0.5 + (i + 0.5) * length / steps
            if along_x:
                cells.add(m.cell_at(e["x"] + off, e["z"]))
            else:
                cells.add(m.cell_at(e["x"], e["z"] + off))
    return cells


def _reachable_cells(m):
    """从玩家出生点做四邻 BFS，返回所有能走到的空地格（瓦片与墙都算障碍）。"""
    blocked = set(m.taken) | _wall_cells(m)
    start = (m.cols // 2, m.rows - 1)
    seen = {start}
    stack = [start]
    while stack:
        gx, gy = stack.pop()
        for nx, ny in ((gx + 1, gy), (gx - 1, gy), (gx, gy + 1), (gx, gy - 1)):
            if not (0 <= nx < m.cols and 0 <= ny < m.rows):
                continue
            if (nx, ny) in seen or (nx, ny) in blocked:
                continue
            seen.add((nx, ny))
            stack.append((nx, ny))
    return seen


def _door_cells(gx, gy, tid, rot):
    """一栋楼的门洞外侧格：门朝哪面由 DOOR_SIDES 给，再按 rot 旋转。"""
    w, d = footprint(tid, rot)
    out = []
    for side in DOOR_SIDES.get(tid, ()):
        world_side = (side - rot) % 4
        if world_side == 0:
            out += [(gx + i, gy - 1) for i in range(w)]
        elif world_side == 2:
            out += [(gx + i, gy + d) for i in range(w)]
        elif world_side == 1:
            out += [(gx + w, gy + j) for j in range(d)]
        else:
            out += [(gx - 1, gy + j) for j in range(d)]
    return out


def _reseat_sealed(m):
    """门被堵死的楼先原地转个身：把门转到临巷/临院的一侧，尽量少拆楼。

    1×1、2×1 的民居转 90/180 度不改变占地，原地就能转；转完门还堵才交给
    _prune_sealed 拆掉。
    """
    for _round in range(3):
        reach = _reachable_cells(m)
        turned = 0
        for (gx, gy), (tid, rot) in list(m.cells.items()):
            if tid not in DOOR_SIDES:
                continue
            if any(c in reach for c in _door_cells(gx, gy, tid, rot)):
                continue
            w, d = footprint(tid, rot)
            del m.cells[(gx, gy)]
            for i in range(w):
                for j in range(d):
                    m.taken.pop((gx + i, gy + j), None)
            done = False
            for alt in ((rot + 2) % 4, (rot + 1) % 4, (rot + 3) % 4):
                aw, ad = footprint(tid, alt)
                if gx < 1 or gy < 1 or gx + aw > m.cols - 1 or gy + ad > m.rows - 1:
                    continue                    # 原地转身也不能转出地图边界
                if not m.place(tid, gx, gy, alt):
                    continue
                if any(c in reach for c in _door_cells(gx, gy, tid, alt)):
                    done = True
                    turned += 1
                    break
                del m.cells[(gx, gy)]
                for i in range(aw):
                    for j in range(ad):
                        m.taken.pop((gx + i, gy + j), None)
            if not done:
                m.place(tid, gx, gy, rot)      # 转不动就放回原位，交给 prune
        if turned == 0:
            break
    return turned


def _prune_sealed(m):
    """拆掉门口全部被堵死的楼：门开在别人墙上、或开进封死的后院，进去也没用。

    每拆一栋就重新算一次连通（拆楼只会让更多门露出来），最多三轮。
    """
    for _round in range(3):
        reach = _reachable_cells(m)
        removed = 0
        for (gx, gy), (tid, rot) in list(m.cells.items()):
            if tid not in DOOR_SIDES:
                continue
            w, d = footprint(tid, rot)
            doors = _door_cells(gx, gy, tid, rot)
            if any(c in reach for c in doors):
                continue
            del m.cells[(gx, gy)]
            for i in range(w):
                for j in range(d):
                    m.taken.pop((gx + i, gy + j), None)
            removed += 1
        if removed == 0:
            break
    return removed


def _clear_building(m, gx, gy):
    """整栋拆掉：cells 里删主格，taken 里清掉占格。"""
    tid, rot = m.cells.pop((gx, gy))
    w, d = footprint(tid, rot)
    for i in range(w):
        for j in range(d):
            m.taken.pop((gx + i, gy + j), None)


def _unreachable_cells(m, reach):
    """BFS 没走到的开放格：这些就是要拆通道的院子/夹缝。"""
    blocked = set(m.taken) | _wall_cells(m)
    out = set()
    for gy in range(m.rows):
        for gx in range(m.cols):
            c = (gx, gy)
            if c in blocked or c in reach:
                continue
            out.add(c)
    return out


def _wall_owner(m):
    """墙段占格 -> 该墙段在 m.fine 里的下标；拆墙时按整段算。"""
    owners = {}
    for idx, e in enumerate(m.fine):
        if e["kind"] != "wall":
            continue
        along_x = int(e["rot"]) % 2 == 0
        steps = max(1, int(math.ceil(float(e["len"]) / CELL)))
        for i in range(steps):
            off = -float(e["len"]) * 0.5 + (i + 0.5) * float(e["len"]) / steps
            cell = (m.cell_at(e["x"] + off, e["z"]) if along_x
                    else m.cell_at(e["x"], e["z"] + off))
            owners[cell] = idx
    return owners


def _dig_to_unreachable(m, reach, unreach):
    """从可达区往最近的孤岛挖一条最省的通道，返回要拆的楼/墙。

    0-1 权重的 Dijkstra：空地 0 代价，1×1/2×1 民居 1 代价/格，大件（公寓、
    废墟、地标）6 代价/格——绕开它们，实在只有大件能过才动。墙同样是 1。
    这样「拆一栋楼接回院子」和「隔着两栋楼才够得着」都能自动处理。
    """
    import heapq

    blocked = set(m.taken) | _wall_cells(m)
    wall_owner = _wall_owner(m)
    big = set()
    for (gx, gy), (tid, rot) in m.cells.items():
        w, d = footprint(tid, rot)
        if w * d > 4:
            for i in range(w):
                for j in range(d):
                    big.add((gx + i, gy + j))

    dist = {c: 0 for c in reach}
    prev = {}
    pq = [(0, c) for c in reach]
    heapq.heapify(pq)
    target = None
    limit = 1 << 30
    while pq:
        d, c = heapq.heappop(pq)
        if d > dist.get(c, limit):
            continue
        if c in unreach:
            target = c
            break
        for nb in ((c[0] + 1, c[1]), (c[0] - 1, c[1]),
                   (c[0], c[1] + 1), (c[0], c[1] - 1)):
            if not (0 <= nb[0] < m.cols and 0 <= nb[1] < m.rows):
                continue
            step = 0 if nb not in blocked else (6 if nb in big else 1)
            nd = d + step
            if nd >= dist.get(nb, limit):
                continue
            dist[nb] = nd
            prev[nb] = c
            heapq.heappush(pq, (nd, nb))
    if target is None:
        return []

    path = []
    cur = target
    while cur in prev:
        path.append(cur)
        cur = prev[cur]
    walls = set()
    buildings = set()
    for cell in path:
        if cell in m.taken:
            buildings.add(m.taken[cell])       # 拆整栋：taken 存的是主格
        elif cell in wall_owner:
            walls.add(wall_owner[cell])
    return [("building", key) for key in sorted(buildings)] + \
           [("wall", idx) for idx in sorted(walls)]


def _link_pockets(m):
    """把走不到的院子、4 m 夹缝拆出一条能进的门洞。

    离线度量：巷道本身是通的，走不到的全部是被连排楼四面围死的天井——小/中/
    大三张图原本分别有 21%/38%/28% 的开放格进不去，玩家看见「很挤」却找不到
    缝隙。每轮挑代价最低的一条挖掘路径（优先 1×1 民居，其次 2×1，大件尽量
    绕开），拆完重算连通，直到没有孤岛。
    """
    removed = 0
    for _round in range(120):
        reach = _reachable_cells(m)
        unreach = _unreachable_cells(m, reach)
        if not unreach:
            break
        plan = _dig_to_unreachable(m, reach, unreach)
        if not plan:
            break
        drop_walls = set()
        for kind, key in plan:
            if kind == "building":
                if key in m.cells:
                    _clear_building(m, key[0], key[1])
                    removed += 1
            else:
                drop_walls.add(key)
        if drop_walls:
            keep = [e for idx, e in enumerate(m.fine) if idx not in drop_walls]
            m.fine = keep
            removed += len(drop_walls)
    return removed


def _alley_chicanes(m, y_corrs, x_corrs, mid):
    """后巷按段封堵：每 3~5 格必有一道横墙，4 m 直巷变成一串口袋。

    旧版按 62% 概率撒墙，某些 y 上哈希连续不中，整条 160 m 巷子会一根墙都没有。
    现在改成按段推进：段长 3~5 格（哈希抖动），段尾必砌墙，巷口让开一格；
    这样最长的连续通视也就 20 m 左右，整张图没有能一眼看穿的巷子。
    """
    xs = {s for s, _e in x_corrs}
    ys = {s for s, _e in y_corrs}
    for s, _e in y_corrs:
        if abs(s - mid) <= 2:
            continue                     # 主街 / 横街不堵
        gx = 3
        while gx < m.cols - 3:
            gx += 3 + int(_hr(gx, s, 71) * 3)
            if gx >= m.cols - 3:
                break
            if gx in xs:                 # 巷口让开一格
                gx += 1
                if gx >= m.cols - 3:
                    break
            if (gx, s) in m.taken:
                continue
            m.wall_at(gx, s, 1, 2.8 if _hr(gx, s, 74) > 0.3 else 2.2,
                      False, "concrete" if _hr(gx, s, 73) > 0.45 else "brick")
    for s, _e in x_corrs:
        if abs(s - mid) <= 2:
            continue
        gy = 3
        while gy < m.rows - 3:
            gy += 3 + int(_hr(s, gy, 72) * 3)
            if gy >= m.rows - 3:
                break
            if gy in ys:
                gy += 1
                if gy >= m.rows - 3:
                    break
            if (s, gy) in m.taken:
                continue
            m.wall_at(s, gy, 1, 2.8 if _hr(s, gy, 76) > 0.3 else 2.2,
                      True, "concrete" if _hr(s, gy, 75) > 0.45 else "brick")


def _street_choke(m, lane, walk_a, walk_b, y, idx, along_x=False):
    """干道设卡：三格路幅占两格，只留一侧人行道，长射界被切成 30 m 以内。

    along_x=False 是南北主街（车道 + 东西两条人行道），True 是东西横街。
    """
    free_walk = walk_a if idx % 2 == 0 else walk_b
    blocked_walk = walk_b if idx % 2 == 0 else walk_a
    if along_x:
        m.prop_at("bus_wreck" if idx % 3 == 0 else "car_wreck", y, lane, 1)
        m.prop_at("concrete_block", y, blocked_walk, 0)
        m.prop_at("sandbag", y + 1, blocked_walk, 0)
        m.prop_at("traffic_cone", y - 1, free_walk, 0)
    else:
        m.prop_at("bus_wreck" if idx % 3 == 0 else "car_wreck", lane, y, 0)
        m.prop_at("concrete_block", blocked_walk, y, 0)
        m.prop_at("sandbag", blocked_walk, y + 1, 0)
        m.prop_at("traffic_cone", free_walk, y - 1, 0)


def _border_barriers(m, mid):
    """地图边缘那圈 4 m 空地也是百多米直通视：沿边拉一道塌了一半的围墙。

    每 6 格留 2 格豁口，人还能沿边绕行、也能从缺口打出去，但视线走不了直线；
    南侧出生点正对的一段留空，免得一出生就贴脸墙。
    """
    cols, rows = m.cols, m.rows
    for gx in range(0, cols):
        if gx % 6 in (0, 1):
            continue
        for gy in (0, rows - 1):
            if gy == rows - 1 and abs(gx - mid) <= 3:
                continue
            m.wall_at(gx, gy, 1, 2.6 if (gx + gy) % 3 else 1.4,
                      True, "concrete" if (gx // 3) % 2 == 0 else "brick")
    for gy in range(0, rows):
        if gy % 6 in (0, 1):
            continue
        for gx in (0, cols - 1):
            m.wall_at(gx, gy, 1, 2.6 if (gx + gy) % 3 else 1.4,
                      False, "concrete" if (gy // 3) % 2 == 0 else "brick")


def _crossing_cover(m, y_corrs, x_corrs):
    """每个巷口的转角补一件掩体：贴墙的箱子/沙袋，给拐角交火一个依托。"""
    for s, _e in y_corrs:
        for s2, _e2 in x_corrs:
            for gx, gy, prop in ((s2 - 1, s - 1, "crates"),
                                 (s2 + 1, s + 1, "sandbag"),
                                 (s2 - 1, s + 1, "tire_stack"),
                                 (s2 + 1, s - 1, "trash_bin")):
                if not (0 <= gx < m.cols and 0 <= gy < m.rows):
                    continue
                if not m.free(gx, gy):
                    continue
                if _hr(gx, gy, 111) < 0.45:
                    continue
                m.prop_at(prop, gx, gy, int(_dh(gx, gy, 112) % 2))


def _district_sealed(m, hard):
    """hard 里再添一格墙以后，是不是还有走不到的开放格（会和 _reachable_cells 一样算）。"""
    start = (m.cols // 2, m.rows - 1)
    seen = {start}
    stack = [start]
    while stack:
        gx, gy = stack.pop()
        for nx, ny in ((gx + 1, gy), (gx - 1, gy), (gx, gy + 1), (gx, gy - 1)):
            if not (0 <= nx < m.cols and 0 <= ny < m.rows):
                continue
            if (nx, ny) in seen or (nx, ny) in hard:
                continue
            seen.add((nx, ny))
            stack.append((nx, ny))
    return len(seen) < m.cols * m.rows - len(hard)


def _district_cut(m, hard, gx, gy, along_x, height, mat):
    """在直通道的空格上砌一格墙，切断通视；会把院子封死就放弃这一刀。

    hard 是已挡视线的格（楼 + 已有墙）的可变副本：压着楼/墙的格子不再砌；
    出生区也不砌（否则玩家出生点会被判定成被占住）。放弃的那一刀不拆楼、
    不拆墙，交给下一格重试，所以不会出现"拆掉一段墙又漏出长射界"。
    """
    if not (0 <= gx < m.cols and 0 <= gy < m.rows):
        return False
    c = (gx, gy)
    if c in hard or c in m.spawn_zone:
        return False
    hard.add(c)
    if _district_sealed(m, hard):
        hard.discard(c)
        return False
    m.wall_at(gx, gy, 1, height, along_x, mat)
    return True


def _district_break_run(m, hard, soft, cells, along_x, height):
    """一段直通道（一行或一列的空格）每隔 6 格（24 m）砌一格横墙。

    墙正好 4 m 长，一格的巷道就被封住；落在残车/箱子上的位置往旁边挪，
    封死院子的位置直接放弃、顺延到下一格重试，所以墙距不会超过 24 m。
    """
    n = len(cells)
    if n < 10:
        return 0
    made = 0
    last = -10
    for k in range(2, n - 1):
        if k - last < 6:
            continue
        kk = k
        for d in (0, -1, 1, -2, 2, -3, 3):
            if 2 <= k + d <= n - 2 and cells[k + d] not in soft:
                kk = k + d
                break
        gx, gy = cells[kk]
        if _district_cut(m, hard, gx, gy, along_x, height,
                         "brick" if (gx + gy) % 3 else "concrete"):
            made += 1
            last = kk
    return made


def _district_weave(m, mid):
    """贴脸化：把干道和长直后巷都打成折线/丁字口，砍掉 60 m 以上的射界。

    1) 主街/横街错缝设墙：每 4 格以上来一道 8 m 横墙，左右交替占两条车行道，
       永远只留一条 4 m 车道能走 —— 干道视线最远只到下一道墙。
    2) 全图扫描每行/每列的连续空格（只按楼和墙断句，公交车/箱子这类矮掩体
       不算遮挡），超过 12 格（48 m）就每 8 格砌一格墙：外围环巷、街块之间
       那些整行直通的 4 m 巷子都被切成 30 m 以内的段。
    只砌墙，不动楼；砌完 _link_pockets 还会把新生成的死角拆开。
    """
    cols, rows = m.cols, m.rows
    hard = set(m.taken) | _wall_cells(m)
    soft = m.blocked_cells() - hard
    lane_a, lane_b = mid - 1, mid + 1
    made = 0

    # ---- 1. 主街（南北）与横街（东西）：错缝横墙 ----
    side = 0
    last = -99
    for gy in range(5, rows - 5):
        if abs(gy - mid) <= 3 or gy - last < 4:
            continue
        pair = (lane_a, mid) if side == 0 else (mid, lane_b)
        busy = [gx for gx in pair
                if (gx, gy) in hard or (gx, gy) in soft or (gx, gy) in m.spawn_zone]
        if busy:
            continue                        # 这一行有残车/锥筒，换下一行砌
        for gx in pair:
            if _district_cut(m, hard, gx, gy, True, 2.8,
                             "concrete" if side == 0 else "brick"):
                made += 1
        last = gy
        side ^= 1

    side = 0
    last = -99
    for gx in range(5, cols - 5):
        if abs(gx - mid) <= 3 or gx - last < 4:
            continue
        pair = (lane_a, mid) if side == 0 else (mid, lane_b)
        busy = [gy for gy in pair
                if (gx, gy) in hard or (gx, gy) in soft or (gx, gy) in m.spawn_zone]
        if busy:
            continue
        for gy in pair:
            if _district_cut(m, hard, gx, gy, False, 2.8,
                             "concrete" if side == 0 else "brick"):
                made += 1
        last = gx
        side ^= 1

    # ---- 2. 长直后巷/外围环巷：每 32 m 砌一格墙 ----
    for gy in range(1, rows - 1):
        cells = []
        for gx in range(cols):
            if (gx, gy) in hard:
                made += _district_break_run(m, hard, soft, cells, False, 2.6)
                cells = []
            else:
                cells.append((gx, gy))
        made += _district_break_run(m, hard, soft, cells, False, 2.6)
    for gx in range(1, cols - 1):
        cells = []
        for gy in range(rows):
            if (gx, gy) in hard:
                made += _district_break_run(m, hard, soft, cells, True, 2.6)
                cells = []
            else:
                cells.append((gx, gy))
        made += _district_break_run(m, hard, soft, cells, True, 2.6)
    return made


def _low_wall_or_prop(m, gx, gy, along_x, mat="concrete"):
    """在空格上放一段 0.6 m 矮墙（低掩体）：已有墙/家具/建筑的格跳过。"""
    if (gx, gy) in m.spawn_zone or (gx, gy) in m.blocked_cells():
        return False
    m.wall_at(gx, gy, 1, 0.6, along_x, mat)
    return True


def _place_prop_if_clear(m, tid, candidates):
    """依次试候选格，在第一个空格放 1x1 街景 prop（避开出生区和已有物件/墙）。"""
    blocked = m.blocked_cells()
    for gx, gy in candidates:
        if (gx, gy) in m.spawn_zone or (gx, gy) in blocked:
            continue
        m.prop_at(tid, gx, gy, 0)
        return True
    return False


def _district_low_cover(m, mid):
    """人行道/横街两侧的低矮路障与花坛墙：补高低掩体分层，不占楼和主车道。"""
    made = 0
    for i, gy in enumerate(range(4, m.rows - 4, 2)):
        if abs(gy - mid) <= 3:
            continue
        gx = mid - 1 if i % 2 == 0 else mid + 1
        if _low_wall_or_prop(m, gx, gy + (i % 2), False,
                             "concrete" if i % 2 == 0 else "brick"):
            made += 1
    for i, gx in enumerate(range(4, m.cols - 4, 2)):
        if abs(gx - mid) <= 3:
            continue
        gy = mid - 1 if i % 2 == 0 else mid + 1
        if _low_wall_or_prop(m, gx + (i % 2), gy, True,
                             "brick" if i % 2 == 0 else "concrete"):
            made += 1
    # 巷口/广场边的矮花台再添几段横向低掩体，给贴墙推进多一层选择。
    for i in range(6):
        gy = mid + (4 if i < 3 else -4)
        gx = mid - (5 + i * 2 if i < 3 else 5 + (i - 3) * 2)
        if 1 <= gx < m.cols - 1:
            if _low_wall_or_prop(m, gx, gy, True, "brick"):
                made += 1
    return made


def build_district(size_id):
    """临城街区：4 m 后巷 + 12~24 m 小街块的老城密集街区（CQB 图）。

    读法：
    - 一条 12 m 主街和一条 12 m 横街是仅有的两条"宽"路，路口是第一处交火焦点；
    - 其余全是 4 m 后巷，街块之间只隔一条巷子，贴脸距离 4~8 m；
    - 每个街块四面贴楼，中间 1~2 格天井，天井与后巷之间是连续的院墙/杂物；
    - 横向后巷被过街小屋截成口袋，干道被公交车/残车设卡，全图没有长直射界；
    - 广场、停车场、加油站只占少数街块，其余都是住宅/店铺/公寓。
    """
    side = DISTRICT_SIZES.get(size_id, 32)
    cols = rows = side
    m = TileMap(cols, rows)
    m.fill("ground_dirt")
    mid = side // 2

    # ---- 1. 路网：一条主街 + 一条横街 + 满图的 4 m 后巷 ----
    x_blocks, x_corrs = _axis_layout(cols, mid)
    y_blocks, y_corrs = _axis_layout(rows, mid)
    for s, e in x_corrs:
        walks, roads = _corridor_cells(s, e)
        for x in walks:
            _walk_v(m, x, 0, rows - 1)
        for x in roads:
            _road(m, x, 0, x, rows - 1)
    for s, e in y_corrs:
        walks, roads = _corridor_cells(s, e)
        for y in walks:
            _walk_h(m, 0, cols - 1, y)
        for y in roads:
            _road(m, 0, y, cols - 1, y)

    # 路面补丁：沥青被炸开的地方露碎石，纯视觉
    for i in range(4):
        py = 3 + i * max(4, rows // 4)
        if abs(py - mid) <= 2:
            continue
        m.paint("ground_cracked", max(0, mid - 1), py, min(cols - 1, mid + 1),
                min(rows - 1, py + 1))

    # ---- 2. 街块与地块类型 ----
    blocks = [(bx0, by0, bx1, by1)
              for bx0, bx1 in x_blocks for by0, by1 in y_blocks]

    # 地标按街块面积挑：广场占最大的靠中街块，其余按尺寸依次加入。
    def area(b):
        return (b[2] - b[0] + 1) * (b[3] - b[1] + 1)

    def center_dist(b):
        return abs((b[0] + b[2]) * 0.5 - mid) + abs((b[1] + b[3]) * 0.5 - mid)

    kinds = {}
    pool = sorted(blocks, key=lambda b: (-area(b), center_dist(b)))
    plan: list = []
    if pool:
        plan.append("plaza")
    if len(pool) >= 12:
        plan.append("parking")
    if len(pool) >= 22:
        plan.append("gas")
    if len(pool) >= 30:
        plan.append("service")
    used = set()
    for kind in plan:
        for b in pool:
            if b in used or area(b) < 6:
                continue
            kinds[b] = kind
            used.add(b)
            break
    # 废墟：挑离中心最远的街块，边缘破一点更像被战火扫过
    far = sorted((b for b in blocks if b not in used),
                 key=lambda b: -center_dist(b))
    if len(far) > 4:
        kinds[far[0]] = "ruin"
        used.add(far[0])
    # 三层公寓：CQB 主据点，中/大图各 1~2 栋，都要 4×4 以上的街块
    flats = [b for b in sorted(blocks, key=lambda b: -area(b))
             if b not in kinds and area(b) >= 16]
    for i, b in enumerate(flats[:1 if size_id == "small" else (2 if size_id == "medium" else 3)]):
        kinds[b] = "apartment"

    placed = 0
    for b in blocks:
        kind = kinds.get(b)
        if kind is None:
            # 窄街块只做连排，够宽才做带天井的院宅
            narrow = (b[2] - b[0] + 1) < 4
            r = _hr(b[0], b[1], 5)
            kind = "row" if narrow or r < 0.55 else "court"
        placed = _fill_block(m, b[0], b[1], b[2], b[3], kind, placed)

    # ---- 3. 后巷打断：过街小屋把 4 m 直巷切成口袋 ----
    _alley_chicanes(m, y_corrs, x_corrs, mid)
    _drop_sealed(m)
    _reseat_sealed(m)
    _drop_sealed(m)

    # ---- 4. 路面标线：主街/横街中线 ----
    halfx = cols * CELL * 0.5
    halfz = rows * CELL * 0.5
    lane_x = m.world(mid, 0)[0]
    lane_z = m.world(0, mid)[1]
    if rows * CELL > 24.0:
        m.marking(lane_x, 2.0, rows * CELL - 24.0, along_x=False, style="dash")
        m.marking(2.0, lane_z, cols * CELL - 24.0, along_x=True, style="yellow")

    # ---- 5. 干道设卡：每 8 格一处，只留一侧能过人 ----
    for i, gy in enumerate(range(4, rows - 4, 6)):
        if abs(gy - mid) <= 3:
            continue
        _street_choke(m, mid, mid - 1, mid + 1, gy, i)
    for i, gx in enumerate(range(4, cols - 4, 6)):
        if abs(gx - mid) <= 3:
            continue
        _street_choke(m, mid, mid - 1, mid + 1, gx, i, along_x=True)

    # 主街/横街上的抛锚车与锥筒：在设卡之间再补几处，别让两卡之间空成 32 m 直线
    for gy in range(6, rows - 5, 10):
        if abs(gy - mid) <= 3:
            continue
        m.prop_at("traffic_cone", mid + 1, gy, 0)
        if _hr(gy, 9, 83) > 0.5:
            m.prop_at("barrel_fire", mid - 1, gy + 2, 0)
    for gx in range(6, cols - 5, 10):
        if abs(gx - mid) <= 3:
            continue
        m.prop_at("traffic_cone", gx, mid + 1, 0)
        if _hr(gx, 9, 84) > 0.5:
            m.prop_at("barrel_fire", gx + 2, mid - 1, 0)

    # ---- 6. 街道家具：路口消防栓/路牌/垃圾桶，主街人行道路灯 ----
    corners = []
    for s, _e in y_corrs:
        for s2, _e2 in x_corrs:
            corners.append((s2, s))
    for i, (gx, gy) in enumerate(corners[:10]):
        if i % 3 == 0:
            m.prop_at("hydrant", gx, gy, 0)
        elif i % 3 == 1:
            m.prop_at("street_sign", gx, gy, 0)
        else:
            m.prop_at("trash_bin", gx, gy, 0)
    for i, gy in enumerate(range(3, rows - 3, 6)):
        m.prop_at("light_pole", mid - 1 if i % 2 == 0 else mid + 1, gy, 0)
    for i, gx in enumerate(range(3, cols - 3, 6)):
        m.prop_at("light_pole", gx, mid - 1 if i % 2 == 0 else mid + 1, 0)
    _crossing_cover(m, y_corrs, x_corrs)
    _border_barriers(m, mid)

    # ---- 7. 收尾可通行：街道家具/边墙都摆完后，把仍进不去的院子拆出缺口 ----
    _link_pockets(m)

    # ---- 8. 贴脸化：干道错缝设墙 + 长直巷每 32 m 断开（砍 60 m 以上射界）----
    # 放在 _link_pockets 之后：每一刀先验证不会封死院子，所以不需要再拆墙补路。
    _district_weave(m, mid)
    # ---- 9. 贴脸墙之后再做一次含 prop 的连通修复，并补低掩体分层 ----
    _district_low_cover(m, mid)
    _link_pockets(m)
    return m, "临城街区_%s" % size_id, placed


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

## 段末收口件：脊背在土坎末端收平（收口方向朝瓦片本地 -X）。
## 不收口的话脊背会悬在段末成一堵竖墙，从侧面看就是一块黑板。
DUNE_CAP_CLASSES = {
    "low": "dune_crest_cap_low",
    "mid": "dune_crest_cap",
    "high": "dune_crest_cap_high",
}


def _dune_segment(m, x0, y, length, kind):
    """一小段断开的土坎：脊顶 length 格 + 南北两条陡坡 + 两端收坡。

    朝向规则（和 tile_kit._dune_slope 一致）：rot0 向北抬、rot1 向西抬、
    rot2 向南抬、rot3 向东抬。坡件永远"脚朝外、肩朝脊"。
    """
    crest, slope = DUNE_CLASSES[kind]
    cap = DUNE_CAP_CLASSES[kind]
    placed = 0
    for x in range(x0, x0 + length):
        if x == x0:
            # 西端收口：本地 -X 朝西
            ok = m.place(cap, x, y, 0)
        elif x == x0 + length - 1:
            # 东端收口：rot 2 把本地 -X 翻到东边
            ok = m.place(cap, x, y, 2)
        else:
            ok = m.place(crest, x, y, 0)
        if ok:
            placed += 1
    if placed == 0:
        return
    for x in range(x0, x0 + length):
        m.place(slope, x, y - 1, 2)      # 北侧：向南抬
        m.place(slope, x, y + 1, 0)      # 南侧：向北抬
    m.place(slope, x0 - 1, y, 3)         # 西端：向东抬
    m.place(slope, x0 + length, y, 1)    # 东端：向西抬


def _dune_segment_ns(m, x, y0, length, kind, blocked=()):
    """南北走向的一小段土坎：脊顶 length 格 + 东西两条陡坡 + 两端收坡。

    横向土坎（_dune_segment）之间的断口会留出东西向的直视线；用几段纵向的
    把断口错开补上，视线就被切成几十米一段，人还是能从断口绕过去。
    blocked：精细物件压住的格——纵向土坎不往那上面压（压上去物件会埋进沙里）。
    """
    crest, slope = DUNE_CLASSES[kind]
    cap = DUNE_CAP_CLASSES[kind]

    def put(tile_id, gx, gy, rot):
        if (gx, gy) in blocked:
            return False
        return m.place(tile_id, gx, gy, rot)

    placed = 0
    for y in range(y0, y0 + length):
        if y == y0:
            # 南端收口：rot 3 把本地 -X 翻到南边
            ok = put(cap, x, y, 3)
        elif y == y0 + length - 1:
            # 北端收口：rot 1 让本地 -X 朝北
            ok = put(cap, x, y, 1)
        else:
            # 脊顶 rot 3：本地 X 轴指向南北，脊线才沿着土坎走
            # （rot 0 时脊线横着穿过去，一段土坎变成一排梳齿）。
            ok = put(crest, x, y, 3)
        if ok:
            placed += 1
    if placed == 0:
        return
    for y in range(y0, y0 + length):
        put(slope, x - 1, y, 3)      # 西侧：向东抬
        put(slope, x + 1, y, 1)      # 东侧：向西抬
    put(slope, x, y0 - 1, 2)         # 北端：向南抬
    put(slope, x, y0 + length, 0)    # 南端：向北抬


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
            # 沙丘带一律 2.0 / 2.8 米：矮坎只有 1.2 米，挡不住 1.5 米的平视，
            # 留一条带子全是矮坎就等于整条带子不挡视线。矮坎只放在下面单独摆的
            # 那几坨孤立小土包里（趴着架枪用）。
            r = jitter(x, y + 53)
            kind = "mid" if r < 0.55 else "high"
            _dune_segment(m, x, y + yoff, length, kind)
            x += length + 1


def build_longstreet(rows=64):
    """远郊长街：荒漠公路，专供狙击与精确步枪。

    南北一条 8 米宽柏油路直穿全图，路两侧是横向沙丘带（2 米高：能趴着架枪、
    也能挡住视线绕行），南北各一座小村落做近距离区，中段一栋三层塔楼与一栋
    两层民房当制高点。cols=32（128 m 固定），rows 按档位变（192 / 256 / 384 m）。

    纵向只改长度：北村与北段锚在 y=0 一侧、南村与出生广场锚在 rows-1 一侧，
    中段（21≤y≤55）按比例拉开；rows=64 时 sy() 原样返回，所以「中」档与
    改造前逐格一致，只有「小」「大」两档变长变短。

    视线按「主射界保留狙击距离、其余方向一律压进 AI 的交战距离」设计（改造前
    90% 的格子有 ≥60 米直视线，公路 248 米一条通到底，出生点一出生就对着 230 米
    外的敌人；而 AI 的视距只有 34~61 米，200 米的射界是纯单向狙杀）：
      - 沙丘带一律 2.0 / 2.8 米，切断南北向的直视线；
      - 公路北段、南段各一道错缝路障墙（每格一段 4 米墙、两排交错），把主射界
        切成 96 / 84 / 64 米三段——仍然是狙击距离，但不再是 248 米一条通到底；
      - 沙丘带的断口用纵向土坎错缝补上；沙丘脚下那条东西向走廊（坡件
        在格中心只有几十厘米高，挡不住平视）每隔十几格立一段南北向围挡或横一辆
        大巴，全部压到 60 米以内——每条视线都在 AI 能还手的距离里。
    """
    cols = 32
    m = TileMap(cols, rows)
    m.fill("ground_sand")

    # 纵向锚点：北段固定，南段贴南沿，中段线性拉伸。rows == 64 时恒等。
    north_anchor, south_anchor = 21, 55
    stretch = float(rows - 9 - north_anchor) / float(south_anchor - north_anchor)

    def sy(y):
        if rows == 64:
            return y
        if y < north_anchor:
            return y
        if y >= south_anchor:
            return y + (rows - 64)
        return int(round(north_anchor + (y - north_anchor) * stretch))


    # ---- 公路：贯穿南北的主射界骨架 ----
    m.street("ground_cracked", 15, 1, 16, rows - 2)
    # 路肩：沙地被压实成土路，和公路做过渡，避免一条黑路直接切在沙里。
    m.paint("ground_dirt", 14, 1, 14, rows - 2)
    m.paint("ground_dirt", 17, 1, 17, rows - 2)
    # 路面标线：路中虚线 + 两侧实线（纯视觉贴花，不占格、不进导航）。
    # 公路占 gx15~16 两格 = 世界 x -4..4，中线正好在 x=0。
    road_z0 = 1 * CELL - rows * CELL * 0.5
    road_z1 = (rows - 1) * CELL - rows * CELL * 0.5
    road_mid = (road_z0 + road_z1) * 0.5
    road_len = road_z1 - road_z0
    m.marking(0.0, road_mid, road_len, along_x=False, style="dash", w=0.16)
    for edge_x in (-3.7, 3.7):
        m.marking(edge_x, road_mid, road_len, along_x=False, style="solid", w=0.14)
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
        m.place(tid, gx, sy(gy), rot)

    # ---- 中段制高点：西侧三层塔楼（全图最好的狙位）、东侧两层民房 ----
    m.place("house_3story", 30, sy(29), 0)
    m.place("house_2story", 2, sy(30), 0)
    m.place("house_8x8", 27, sy(44), 0)      # 路东中段仓库：可绕后可架枪
    m.place("house_8x4", 3, sy(46), 0)

    # ---- 中段路侧聚落：把中段空档填成有节点的村子（两村补房、中段增添棚屋）----
    # 东侧 y34 原方案位于横向沙丘带上：_dune_segment 的坡件会铺到门前，
    # 经真实引擎验证会把整簇房屋封成孤岛。四栋改到南北村口铺装广场的空地，
    # 沙丘带 (y≈6/56) 的坡脚够不到，既保留店铺数量也把村口做成真正的街区节点。
    extra_houses = [
        (17, 4, "house_shopflat", 0), (17, 2, "house_shopflat", 0),
        (13, 59, "house_cornerstore", 0), (17, 60, "house_4x4", 0),
        (3, 33, "house_awning", 0),
        (6, 34, "house_8x4", 0), (10, 37, "house_4x4", 0),
        (11, 57, "house_awning", 0), (18, 57, "house_4x4", 0),
        (12, 3, "house_4x4", 0), (19, 3, "house_4x4", 0),
        (13, 5, "house_cornerstore", 0),
    ]
    for gx, gy, tid, rot in extra_houses:
        m.place(tid, gx, sy(gy), rot)

    # ---- 土坎（沙丘）：只在路两侧，断断续续、高低不一 ----
    # 路肩（gx13~18）一律空着，主射界不能被断；土坎是掩体与挡视线，
    # 坡面刻意做成 48°+ 上不去（见 tile_kit._dune_slope）。
    # ---- 沙丘（横向横档）：只在公路两侧，纵向间距恒定 5 格 ----
    # 路肩（gx13~18）一律空着：横档不能封路，只能在大沙丘上开缺口让人绕。
    # 间距用固定步长而不是 sy() 拉伸：图拉长时中段不能变成 60 米一道沙丘的
    # 空地（那样中段就彻底没掩体了），密度跟中档保持一致。
    bands = list(range(6, rows - 7, 5))
    _dune_field(m, bands, 2, 12)     # 西侧带
    _dune_field(m, bands, 19, 30)    # 东侧带
    # 中段再撒几坨孤立的小土包，破掉"两条平行带"的规整感。
    for gy, gx, kind in [(24, 9, "low"), (33, 22, "mid"), (44, 10, "high"),
                         (14, 21, "low"), (50, 22, "mid"), (29, 8, "low")]:
        _dune_segment(m, gx, sy(gy), 2, kind)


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
        m.prop_at(tid, gx, sy(gy), rot)

    # ---- 细节：路牌、枯树、油桶、村口围墙 ----
    for gy in range(6, rows - 4, 7):
        m.prop_at("dead_tree", 9, gy, 0)
        m.prop_at("dead_tree", 22, gy + 3, 0)
    # 路牌与灯杆一律放在路肩外（路是 gx15~16）：立在路面上会变成 30 米处的
    # 一堵小墙，把主射界撕成两段。
    for gy in range(12, rows - 8, 14):
        m.prop_at("street_sign", 14, gy, 0)
        m.prop_at("light_pole", 17, gy, 0)
    m.prop_at("billboard", 12, rows - 6, 0)
    m.prop_at("billboard", 19, 5, 0)
    m.prop_at("barrel_fire", 12, sy(45), 0)
    m.prop_at("tire_stack", 19, sy(33), 0)
    m.prop_at("traffic_cone", 14, sy(12), 0)
    m.prop_at("traffic_cone", 17, sy(12), 0)
    # 村口各留一道断墙：既是掩体，也提示"这里开始进村了"。
    for gx in (12, 13, 14, 17, 18, 19):
        m.wall_at(gx, rows - 9, 1, 1.2, True, "concrete")
    for gx in (11, 12, 19, 20):
        m.wall_at(gx, 10, 1, 1.2, True, "brick")

    # ---- 打断超长视线 ----
    fine_cells = m.blocked_cells() - set(m.taken)
    # 1) 公路两道错缝路障墙：每格一段 4 米墙、两排交错——每一列都至少被一排挡住，
    #    南北向直视线全断；人从两排之间 3.7 米宽的夹缝横着绕过去。
    for gx in (12, 14, 16, 18):                       # 北道
        m.wall_at(gx, sy(24), 1, 2.6, True, "corrugated")
    for gx in (13, 15, 17, 19):
        m.wall_at(gx, sy(25), 1, 2.6, True, "corrugated")
    for gx in (15, 17, 19):                           # 南道
        m.wall_at(gx, sy(46), 1, 2.6, True, "corrugated")
    for gx in (16, 20):                               # (18,47) 的集装箱顶替一段
        m.wall_at(gx, sy(47), 1, 2.6, True, "corrugated")
    # 2) 纵向土坎：把沙丘带的断口错缝补上，东西向通视切成 30~50 米一段。
    #    （脊顶不压在公路格 gx15~16 上：公路是禁建区，压上去坡件会被丢掉只剩立面。）
    berms = [
        (6, 0, 3, "mid"), (20, 0, 3, "mid"),            # 北缘
        (12, 7, 3, "mid"), (21, 7, 3, "high"),          # 北村口两侧
        (6, 9, 2, "mid"),
        (3, 18, 2, "mid"), (18, 18, 2, "mid"), (27, 18, 2, "high"),
        (4, 27, 2, "high"), (13, 27, 2, "mid"), (24, 27, 2, "mid"),
        (18, 29, 2, "mid"), (20, 27, 2, "mid"),
        (5, 32, 2, "mid"), (13, 32, 2, "mid"), (18, 33, 2, "mid"),
        (26, 33, 2, "mid"),
        (2, 37, 3, "mid"), (12, 37, 3, "high"), (24, 37, 3, "mid"),
        (20, 43, 3, "mid"),
        (13, 48, 2, "mid"), (27, 48, 2, "high"),
        (8, 50, 2, "mid"), (18, 50, 2, "mid"),
        (13, 52, 2, "mid"), (26, 52, 3, "mid"),
        (18, 57, 2, "mid"),
        (8, 58, 6, "mid"), (20, 58, 6, "mid"),          # 南端出生广场两侧
    ]
    for x, y0, length, kind in berms:
        _dune_segment_ns(m, x, sy(y0), length, kind, fine_cells)
    # 3) 西侧地图边缘：cols 0~2 原来从北到南一条通视，补几坨横向土坎。
    #    南沿那几坨按 sy() 跟着南村走，rows 变长时自动往下散开。
    for y, length, kind in ((12, 3, "high"), (20, 3, "mid"), (30, 2, "mid"),
                            (40, 2, "mid"), (48, 3, "mid")):
        _dune_segment(m, 0, sy(y), length, kind)
    # 4) 沙丘脚下的东西向通视：坡件在格中心只有几十厘米高（3 米坡脚沉在地面下、
    #    1 米陡坎贴着脊顶），挡不住平视，于是每条沙丘带南北两侧各留一条 128 米的
    #    走廊。沿坡脚每隔十几格立一段南北向的铁皮围挡，或者横一辆大巴（占两格）。
    for gx, gy in ((13, 3), (9, 4), (17, 4), (25, 4), (2, 6), (17, 6), (17, 10),
                   (25, 12), (12, 14), (1, 16), (14, 16), (19, 20), (8, 23),
                   (13, 24), (26, 24), (11, 26), (18, 26), (3, 29), (27, 32),
                   (3, 34), (5, 40), (8, 45), (6, 54), (15, 56)):
        m.wall_at(gx, sy(gy), 1, 2.6, False, "corrugated")
    for gx, gy in ((14, 13), (26, 13), (14, 20), (14, 22), (12, 30), (17, 35),
                   (19, 40), (15, 54)):
        m.prop_at("bus_wreck", gx, sy(gy), 1)
    # 5) 沙丘带之间的南北向通视（断口上下对齐的那些列）再各补一段东西向的围挡。
    for gx, gy in ((13, 12), (7, 13), (26, 22), (3, 30), (14, 30), (25, 30),
                   (8, 40), (9, 46), (14, 50), (21, 50), (19, 52)):
        m.wall_at(gx, sy(gy), 1, 2.6, True, "corrugated")

    # ---- 路肩低护墙 + 村落/聚落院前发电机：补 low 掩体层，不压路心 ----
    for i, gy in enumerate(range(6, rows - 6, 7)):
        gx = 14 if i % 2 == 0 else 17
        _low_wall_or_prop(m, gx, gy + (i % 3), False, "concrete")
    for i, gy in enumerate(range(9, rows - 7, 9)):
        gx = 13 if i % 2 == 0 else 18
        _low_wall_or_prop(m, gx, gy, False, "brick")
    for i, (gx, gy) in enumerate(((13, 4), (18, 4), (12, 58), (19, 58),
                                  (4, 34), (10, 35), (26, 36), (22, 38))):
        _low_wall_or_prop(m, gx, sy(gy), True, "brick" if i % 2 else "concrete")
    for gx, gy in ((13, 7), (18, 8), (6, 36), (29, 36), (24, 39), (20, 58)):
        cy = sy(gy)
        if (gx, cy) in m.spawn_zone or (gx, cy) in m.blocked_cells():
            continue
        m.prop_at("generator", gx, cy, 0)

    # ---- 新街景物件：售货机/电话亭/垃圾斗/箱变，落在村口广场和聚落院前 ----
    _place_prop_if_clear(m, "vending_machine",
        [(12, 7), (19, 7), (13, 7), (18, sy(35)), (26, sy(36)), (5, sy(35))])
    _place_prop_if_clear(m, "phone_booth",
        [(13, 8), (18, 8), (12, 6), (20, sy(36)), (27, sy(37)), (4, sy(35))])
    _place_prop_if_clear(m, "dumpster",
        [(11, sy(58)), (20, sy(57)), (26, sy(37)), (5, sy(35)), (19, 8)])
    _place_prop_if_clear(m, "utility_transformer",
        [(10, 7), (21, 8), (9, sy(34)), (26, sy(36)), (4, sy(36)), (20, sy(59))])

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


## 远郊长街三档：只改长度（行数），列数固定 32 格。uint8 版本号不变，
## GridMapBuilder 按 rows 自动居中，出生点跟着南沿走。
LONGSTREET_ROWS = {"small": 48, "medium": 64, "large": 96}


def _write_longstreet():
    """远郊长街按三档长度各出一份预设，另外保留无后缀那份给旧代码兜底。"""
    for size_id, rows in LONGSTREET_ROWS.items():
        tilemap, _label = build_longstreet(rows)
        _write(tilemap, "远郊长街_%s" % size_id)
        picked = tilemap.enemy_spawns()
        print("longstreet-%-7s %dx%d (%.0f×%.0f m)  tiles=%d fine=%d spawns=%d" % (
            size_id, tilemap.cols, tilemap.rows, tilemap.cols * CELL,
            tilemap.rows * CELL, len(tilemap.to_dict()["tiles"]),
            len(tilemap.fine), len(picked)))
    medium, _label = build_longstreet(LONGSTREET_ROWS["medium"])
    _write(medium, "远郊长街")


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
    if "longstreet" in wanted:
        _write_longstreet()
        wanted = [k for k in wanted if k != "longstreet"]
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

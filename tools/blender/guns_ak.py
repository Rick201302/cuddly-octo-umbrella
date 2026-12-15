"""AK 系 / 精确射手 / 轻机枪的 GLB 建模：ak74 / rpk / svd / m249 / m24 / m40a5。

和 tools/blender/gen_weapons.py 里的试点四把枪（M4A1 / AKM / MP5A3 / M9）同一套写法：

  · 坐标全部用 Godot 坐标（x 右、y 上、z 朝后，枪口朝 -z，单位米）
  · 节点名契约：
        Base                                          固定件
        Mag_<id> / Muzzle_<id> / Stock_<id> / Grip_<id>  每个配件一个独立节点
        Anchor_Muzzle / Anchor_GripRear / Anchor_GripFront / Anchor_Optic  空物体
        MuzzleTip_<id>                                每个枪口装置一个出弹口标记
  · 材质只写名字：steel / steel_dark / polymer / rubber / brass / port / wood /
    carbon / accent，颜色与细节贴图在 Godot 侧按名字统一覆盖
  · 开孔一律"这块几何先单独建成一个 Part，在它上面 cut()，再 merge 回主体"。
    绝不对已经拼了十几块的 Base 做布尔 —— 那样会把整块几何删掉、把材质压成一种。
  · 长度照旧程序化模型（weapon_model.gd）的基础尺寸建模，不乘 def.model_len：
    Godot 侧会把整把枪沿 z 拉伸 model_len，所以导轨高度、枪管轴高度、枪口 z、
    弹匣井位置、握点都按旧模型对齐（瞄具与双手 IK 靠这些数）。

尺寸基准（weapon_model.gd 的旧程序化模型）：
  _build_ak     AKM / AK-74 共用：机匣 z ±0.160、导轨 y 0.052、枪口 -0.540、弯匣
  _build_rpk    机匣 z ±0.180、导轨 y 0.055、枪管到 -0.680、原厂弹鼓 + 两脚架
  _build_sniper svd / m24 / m40a5 共用：机匣 z ±0.180、导轨 y 0.046、枪管到 -0.710、
                脚架在 -0.400、枪托到 0.415
  _build_lmg    m249：机匣 z ±0.200、导轨 y 0.058、枪管到 -0.680、弹链箱 + 两脚架
"""

import math

import bmesh
from mathutils import Vector

from gen_weapons import (Anchor, Part, add_pistol_grip, add_rail, add_screw,
                         add_trigger_group, box, build_grip_variants,
                         build_muzzle_variants, cyl, fixed_stock_variants, lathe,
                         mag_drum, mag_stick, place, prism, rounded_rect, tube)


# ================================================================ 小工具
def _bar_xy(part, x0, y0, x1, y1, z, half_w, depth, mat, bevel=0.0015):
    """x-y 平面里两点之间拉一根方料（沿 z 有厚度）：脚架腿、连杆用。"""
    dx = x1 - x0
    dy = y1 - y0
    length = math.hypot(dx, dy)
    ux = dx / length
    uy = dy / length
    px = -uy * half_w
    py = ux * half_w
    prof = [(x0 + px, y0 + py), (x1 + px, y1 + py), (x1 - px, y1 - py), (x0 - px, y0 - py)]
    part.add(prism(prof, depth, axis="z", at=z, bevel=bevel), mat)


def _bipod(part, z, x_top, y_top, x_foot, y_foot, mat="steel", width=0.009,
           half=0.0045):
    """两脚架：两条腿从枪管下方斜撑出去，底下垫一块橡胶脚垫。"""
    for s in (-1.0, 1.0):
        _bar_xy(part, s * x_top, y_top, s * x_foot, y_foot, z, half, width, mat)
        part.add(box((s * x_foot, y_foot - 0.004, z), (0.018, 0.009, 0.024),
                     bevel=0.002), "rubber")


def _scale_radial(part, factor, y_center):
    """把零件的横截面绕枪管轴线缩放（枪口装置要跟枪管粗细匹配）。"""
    bmesh.ops.translate(part.bm, vec=Vector((0.0, -y_center, 0.0)), verts=part.bm.verts)
    bmesh.ops.scale(part.bm, vec=Vector((factor, factor, 1.0)), verts=part.bm.verts)
    bmesh.ops.translate(part.bm, vec=Vector((0.0, y_center, 0.0)), verts=part.bm.verts)


def _stock_part(name, prof, width, mat, cheek=None, pad=None, hole=None,
                monopod=False, sling=None, pad_mat="rubber", cheek_mat=None):
    """通用固定托：侧视轮廓 + 贴腮 + 托垫。拇指孔用 hole 真开出来。"""
    p = Part("Stock_" + name)
    body = Part("body")
    body.add(prism(prof, width, axis="x", bevel=0.004, segs=2), mat)
    if hole is not None:
        cut = Part("cut")
        cut.add(prism(hole, width + 0.02, axis="x", bevel=0.0), "port")
        body.cut(cut, min_vol=0.5)
    p.merge(body)
    if cheek is not None:
        p.add(box(cheek[0], cheek[1], bevel=0.003), cheek_mat or mat)
    if monopod:
        p.add(box((0.0, -0.052, 0.330), (0.020, 0.040, 0.020), bevel=0.002), "steel")
    if pad is not None:
        p.add(box(pad[0], pad[1], bevel=0.003), pad_mat)
    if sling is not None:
        p.add(tube(sling, 0.0070, 0.0042, 0.003, axis="x", segs=14), "steel")
    return p


def _ammo_box(name, center, size, mat="polymer", lid_mat="steel_dark"):
    """M249 的弹链箱：箱体 + 顶盖 + 两侧扣件 + 侧面加强筋。"""
    p = Part("Mag_" + name)
    x, y, z = center
    w, h, d = size
    p.add(box((x, y, z), (w, h, d), bevel=0.006, segs=2), mat)
    p.add(box((x, y + h * 0.5 + 0.004, z), (w * 0.94, 0.010, d * 0.94), bevel=0.003),
          lid_mat)
    for s in (-1.0, 1.0):
        p.add(box((x + s * (w * 0.5 + 0.002), y + h * 0.22, z), (0.006, 0.028, 0.030),
                  bevel=0.002), lid_mat)
        for i in range(3):
            p.add(box((x + s * (w * 0.5 + 0.001), y - h * 0.26 + 0.026 * i, z),
                      (0.003, 0.012, d * 0.70), bevel=0.001), lid_mat)
    return p


def _brake_none(name, z0, y, r, length, slots=3, mat="steel", side_ports=True):
    """原厂枪口制退器：从 z0 往前 length 长，顶上开槽 + 两侧泄气孔。"""
    p = Part(name)
    # 后段往后多包 10mm 套在枪管上，避免端面共面打架
    p.add(cyl((0.0, y, z0 - length * 0.5 + 0.005), r, length + 0.010, axis="z", segs=24),
          mat)
    p.add(tube((0.0, y, z0 - length + 0.006), r * 1.08, r * 0.42, 0.012, axis="z",
               segs=24), mat)
    cut = Part("cut")
    for i in range(slots):
        cut.add(box((0.0, y + r * 0.90, z0 - 0.012 - 0.016 * i),
                    (r * 2.1, 0.005, 0.006), bevel=0.0), "port")
    if side_ports:
        for s in (-1.0, 1.0):
            cut.add(box((s * r * 0.90, y, z0 - 0.018), (0.005, r * 1.6, 0.010),
                        bevel=0.0), "port")
    p.cut(cut, min_vol=0.5)
    return p


def _sniper_chassis(base, rail_end=-0.175):
    """精确射手步枪的共用机匣部分（对齐旧模型 _build_sniper）。"""
    # 上机匣：右侧抛壳窗（只在这块几何上开孔，别对拼好的 Base 做布尔）
    recv = Part("recv")
    recv.add(prism([(0.180, 0.042), (0.180, -0.026), (-0.180, -0.026), (-0.180, 0.042)],
                   0.050, axis="x", bevel=0.0025, segs=2), "steel")
    cut = Part("cut")
    cut.add(box((0.024, 0.020, 0.010), (0.010, 0.014, 0.046), bevel=0.001), "port")
    recv.cut(cut, min_vol=0.6)
    base.merge(recv)
    # 下机匣
    base.add(prism([(-0.130, -0.006), (0.170, -0.006), (0.170, -0.050), (-0.130, -0.050)],
                   0.048, axis="x", bevel=0.0025, segs=2), "steel")
    # 底板（握把下面的金属底座）
    base.add(box((0.0, -0.054, 0.045), (0.050, 0.022, 0.090), bevel=0.0025), "steel")
    # 扳机组 + 握把
    add_trigger_group(base, 0.030, 0.100, -0.048, -0.084)
    add_pistol_grip(base, (0.0, -0.090, 0.140), (0.034, 0.095, 0.046), 14.0,
                    mat="polymer", reach=0.012)
    # 顶部导轨（瞄具座）
    add_rail(base, 0.145, rail_end, 0.046)
    # 左侧：空仓挂机 / 弹匣释放钮
    base.add(box((-0.0265, -0.020, 0.055), (0.006, 0.010, 0.022), bevel=0.001),
              "steel_dark")
    base.add(cyl((-0.0265, -0.030, 0.020), 0.0055, 0.008, axis="x", segs=12), "steel_dark")
    # QD 背带座
    base.add(tube((-0.026, -0.014, 0.160), 0.0075, 0.0045, 0.003, axis="x", segs=14),
              "steel")
    # 托颈
    base.add(box((0.0, 0.008, 0.190), (0.046, 0.060, 0.055), bevel=0.002), "steel")


# ================================================================ AK-74
def build_ak74():
    parts = []
    anchors = []
    BY = 0.016          # 枪管轴线高度
    RAIL_Y = 0.052      # 机匣顶面
    MUZZLE_Z = -0.540   # 枪管末端

    base = Part("Base")
    # ---- 机匣：冲压钢件，右侧开抛壳窗（只在机匣这一块几何上开孔）
    recv = Part("recv")
    recv.add(prism([(0.160, 0.037), (0.160, -0.025), (-0.160, -0.025), (-0.160, 0.037)],
                   0.050, axis="x", bevel=0.0025, segs=2), "steel")
    cut = Part("cut")
    cut.add(box((0.024, 0.022, 0.000), (0.010, 0.014, 0.050), bevel=0.001), "port")
    recv.cut(cut, min_vol=0.6)
    base.merge(recv)
    # ---- 防尘盖：AK-74 是平顶盖，没有 AKM 那样的加强筋
    base.add(prism([(-0.022, 0.035), (0.022, 0.035), (0.021, 0.045), (0.012, 0.050),
                    (-0.012, 0.050), (-0.021, 0.045)], 0.280, axis="z", at=0.010,
                   bevel=0.0015, segs=2), "steel")
    # ---- 弹匣井
    base.add(prism([(-0.030, -0.015), (0.086, -0.015), (0.086, -0.046), (-0.030, -0.046)],
                   0.046, axis="x", bevel=0.002), "steel")
    # ---- 铆钉
    for z in (-0.120, -0.060, 0.050, 0.120):
        for s in (-1.0, 1.0):
            add_screw(base, (s * 0.0252, 0.010, z), axis="x", r=0.003, h=0.002)
    # ---- 右侧：长条快慢机 + 拉机柄
    base.add(box((0.0255, 0.004, 0.055), (0.005, 0.014, 0.120), bevel=0.001), "steel_dark")
    base.add(cyl((0.030, 0.030, 0.010), 0.005, 0.020, axis="x", segs=12), "steel_dark")
    base.add(box((0.042, 0.030, 0.010), (0.010, 0.010, 0.012), bevel=0.0015), "steel_dark")
    # ---- 扳机组 + 握把
    add_trigger_group(base, 0.012, 0.082, -0.045, -0.082)
    add_pistol_grip(base, (0.0, -0.088, 0.115), (0.034, 0.094, 0.046), 20.0,
                    mat="polymer", reach=0.032)
    # ---- 顶部导轨
    add_rail(base, 0.100, -0.170, RAIL_Y)
    # ---- 上护木：AK-74 的层压木护木，把导气管整个罩住
    base.add(prism([(-0.021, 0.016), (0.021, 0.016), (0.020, 0.044), (0.011, 0.053),
                    (-0.011, 0.053), (-0.020, 0.044)], 0.240, axis="z", at=-0.270,
                   bevel=0.002), "wood")
    # ---- 下护木：聚合物（AK-74M 那种），侧面散热孔 + 底部三道指槽都是真开孔
    hg = Part("hg")
    hg.add(prism([(-0.022, -0.024), (0.022, -0.024), (0.022, 0.016), (-0.022, 0.016)],
                 0.230, axis="z", at=-0.265, bevel=0.003, segs=2), "polymer")
    slots = Part("slots")
    for i in range(3):
        for s in (-1.0, 1.0):
            slots.add(box((s * 0.022, -0.004, -0.220 - 0.045 * i),
                          (0.006, 0.014, 0.026), bevel=0.0), "port")
    for z in (-0.212, -0.262, -0.312):
        slots.add(box((0.0, -0.026, z), (0.030, 0.010, 0.016), bevel=0.0), "port")
    hg.cut(slots, min_vol=0.6)
    base.merge(hg)
    # ---- 导气管 + 导气箍 + 准星柱
    base.add(cyl((0.0, 0.044, -0.290), 0.0075, 0.240, axis="z", segs=16), "steel")
    base.add(prism([(-0.014, -0.012), (0.014, -0.012), (0.014, 0.036), (0.008, 0.049),
                    (-0.008, 0.049), (-0.014, 0.036)], 0.034, axis="z", at=-0.420,
                   bevel=0.002), "steel")
    base.add(box((0.0, 0.055, -0.420), (0.005, 0.012, 0.008), bevel=0.001), "steel_dark")
    # ---- 枪管：5.45 的细膛机匣段
    barrel = [(-0.150, 0.0105), (-0.330, 0.0105), (-0.334, 0.0090), (MUZZLE_Z, 0.0090),
              (MUZZLE_Z, 0.0040), (MUZZLE_Z + 0.026, 0.0040)]
    base.add(lathe(barrel, segs=24, axis="z", origin=(0.0, BY), cap_end=False), "steel")
    # ---- 背带环（挂在下护木左侧）
    base.add(tube((-0.024, -0.006, -0.360), 0.0070, 0.0042, 0.003, axis="x", segs=14),
              "steel")
    parts.append(base)

    # ---- 弹匣：5.45 弯匣，比 7.62 匣窄一截、弯得更狠
    mag_top = (0.0, -0.029, 0.012)
    m = Part("Mag_standard")
    mag_stick(m, mag_top, (0.036, 0.140, 0.062), 10.0, curve=20.0, mat="polymer",
              plate_mat="polymer", ribs=4)
    parts.append(m)
    m = Part("Mag_quick")
    mag_stick(m, mag_top, (0.034, 0.108, 0.060), 10.0, curve=16.0, mat="polymer",
              plate_mat="polymer", ribs=3)
    parts.append(m)
    m = Part("Mag_extended")
    mag_stick(m, mag_top, (0.036, 0.172, 0.062), 10.0, curve=24.0, mat="polymer",
              plate_mat="polymer", ribs=5)
    parts.append(m)
    m = Part("Mag_drum_45")
    mag_drum(m, mag_top, 0.045, 0.050, tower_h=0.048, tower_d=0.052, mat="polymer",
             axis="z")
    parts.append(m)
    m = Part("Mag_drum_60")
    mag_drum(m, mag_top, 0.060, 0.056, tower_h=0.056, tower_d=0.056, mat="polymer",
             axis="z")
    parts.append(m)

    # ---- 枪口装置（原厂是 AK-74 的斜切制退器）
    for key, (p, tip) in build_muzzle_variants(MUZZLE_Z, BY, barrel_r=0.0090,
                                              none_style="slant").items():
        parts.append(p)
        anchors.append(Anchor("MuzzleTip_" + key, (0.0, BY, tip)))

    # ---- 枪托：AK-74 的层压木固定托
    ak74_stock = [(0.158, 0.038), (0.158, -0.026), (0.235, -0.032), (0.348, -0.050),
                  (0.372, -0.050), (0.372, 0.028), (0.332, 0.038), (0.200, 0.036)]
    for key, p in fixed_stock_variants(0.158, ak74_stock, 0.040, "wood").items():
        parts.append(p)

    # ---- 前握把
    for key, p in build_grip_variants(-0.265, -0.024).items():
        parts.append(p)

    anchors.append(Anchor("Anchor_Muzzle", (0.0, BY, MUZZLE_Z - 0.028)))
    anchors.append(Anchor("Anchor_GripRear", (0.0, -0.09, 0.10)))
    anchors.append(Anchor("Anchor_GripFront", (0.0, -0.04, -0.26)))
    anchors.append(Anchor("Anchor_Optic", (0.0, RAIL_Y + 0.0072, -0.05)))
    return parts, anchors


# ================================================================ RPK
def build_rpk():
    parts = []
    anchors = []
    BY = 0.016
    RAIL_Y = 0.055
    MUZZLE_Z = -0.690

    base = Part("Base")
    # ---- 机匣（比 AKM 长 20mm）+ 抛壳窗
    recv = Part("recv")
    recv.add(prism([(0.180, 0.041), (0.180, -0.029), (-0.180, -0.029), (-0.180, 0.041)],
                   0.052, axis="x", bevel=0.0025, segs=2), "steel")
    cut = Part("cut")
    cut.add(box((0.025, 0.022, 0.000), (0.010, 0.014, 0.050), bevel=0.001), "port")
    recv.cut(cut, min_vol=0.6)
    base.merge(recv)
    # ---- 防尘盖
    base.add(prism([(-0.024, 0.037), (0.024, 0.037), (0.023, 0.047), (0.014, 0.053),
                    (-0.014, 0.053), (-0.023, 0.047)], 0.300, axis="z", at=0.010,
                   bevel=0.0015, segs=2), "steel")
    # ---- 弹匣井
    base.add(prism([(-0.020, -0.015), (0.080, -0.015), (0.080, -0.045), (-0.020, -0.045)],
                   0.048, axis="x", bevel=0.002), "steel")
    # ---- 铆钉
    for z in (-0.130, -0.070, 0.060, 0.130):
        for s in (-1.0, 1.0):
            add_screw(base, (s * 0.0262, 0.010, z), axis="x", r=0.003, h=0.002)
    # ---- 右侧：长条快慢机 + 拉机柄
    base.add(box((0.0265, 0.004, 0.055), (0.005, 0.014, 0.120), bevel=0.001), "steel_dark")
    base.add(cyl((0.031, 0.030, 0.010), 0.005, 0.020, axis="x", segs=12), "steel_dark")
    base.add(box((0.043, 0.030, 0.010), (0.010, 0.010, 0.012), bevel=0.0015), "steel_dark")
    # ---- 扳机组 + 握把
    add_trigger_group(base, 0.012, 0.082, -0.045, -0.082)
    add_pistol_grip(base, (0.0, -0.088, 0.115), (0.034, 0.094, 0.046), 20.0,
                    mat="polymer", reach=0.032)
    # ---- 顶部导轨
    add_rail(base, 0.110, -0.190, RAIL_Y)
    # ---- 上护木（层压木，把导气管罩住）
    base.add(prism([(-0.022, 0.014), (0.022, 0.014), (0.021, 0.046), (0.012, 0.055),
                    (-0.012, 0.055), (-0.021, 0.046)], 0.230, axis="z", at=-0.285,
                   bevel=0.002), "wood")
    # ---- 下护木：侧面散热孔 + 底部指槽真开孔
    hg = Part("hg")
    hg.add(prism([(-0.023, -0.025), (0.023, -0.025), (0.023, 0.012), (-0.023, 0.012)],
                 0.230, axis="z", at=-0.285, bevel=0.003, segs=2), "wood")
    slots = Part("slots")
    for i in range(3):
        for s in (-1.0, 1.0):
            slots.add(box((s * 0.023, -0.004, -0.230 - 0.045 * i),
                          (0.006, 0.016, 0.026), bevel=0.0), "port")
    for z in (-0.215, -0.270, -0.325):
        slots.add(box((0.0, -0.027, z), (0.030, 0.010, 0.016), bevel=0.0), "port")
    hg.cut(slots, min_vol=0.6)
    base.merge(hg)
    # ---- 导气管 + 导气箍
    base.add(cyl((0.0, 0.046, -0.300), 0.008, 0.280, axis="z", segs=16), "steel")
    base.add(prism([(-0.014, -0.012), (0.014, -0.012), (0.014, 0.036), (0.008, 0.049),
                    (-0.008, 0.049), (-0.014, 0.036)], 0.034, axis="z", at=-0.450,
                   bevel=0.002), "steel")
    # ---- 枪管：RPK 的长重枪管
    barrel = [(-0.170, 0.0125), (-0.430, 0.0125), (-0.434, 0.0110), (MUZZLE_Z, 0.0110),
              (MUZZLE_Z, 0.0050), (MUZZLE_Z + 0.030, 0.0050)]
    base.add(lathe(barrel, segs=24, axis="z", origin=(0.0, BY), cap_end=False), "steel")
    # ---- 背带环
    base.add(tube((-0.025, -0.006, -0.350), 0.0070, 0.0042, 0.003, axis="x", segs=14),
              "steel")
    # ---- 两脚架（枪管下的支架 + 两条腿）
    base.add(box((0.0, 0.000, -0.480), (0.030, 0.014, 0.020), bevel=0.002), "steel")
    _bipod(base, -0.480, 0.016, -0.004, 0.060, -0.140)
    parts.append(base)

    # ---- 弹匣：原厂是弹鼓（旧模型里就是 _add_drum）
    drum_top = (0.0, -0.030, 0.030)
    m = Part("Mag_standard")
    mag_drum(m, drum_top, 0.070, 0.075, tower_h=0.050, tower_d=0.060, mat="steel",
             axis="z")
    parts.append(m)
    m = Part("Mag_quick")
    mag_stick(m, (0.0, -0.029, 0.030), (0.038, 0.120, 0.062), 10.0, curve=18.0,
              mat="polymer", plate_mat="polymer", ribs=3)
    parts.append(m)
    m = Part("Mag_extended")
    mag_stick(m, (0.0, -0.029, 0.030), (0.038, 0.150, 0.062), 10.0, curve=22.0,
              mat="polymer", plate_mat="polymer", ribs=4)
    parts.append(m)
    m = Part("Mag_drum_45")
    mag_drum(m, drum_top, 0.052, 0.060, tower_h=0.046, tower_d=0.056, mat="steel",
             axis="z")
    parts.append(m)
    m = Part("Mag_drum_60")
    mag_drum(m, drum_top, 0.064, 0.068, tower_h=0.052, tower_d=0.058, mat="steel",
             axis="z")
    parts.append(m)

    # ---- 枪口装置：原厂是带顶槽的圆柱套筒（AK 家族枪口，不走 slant）
    muzzles = build_muzzle_variants(MUZZLE_Z, BY, barrel_r=0.0110, none_style="slant")
    p = Part("Muzzle_none")
    p.add(cyl((0.0, BY, MUZZLE_Z - 0.005), 0.016, 0.030, axis="z", segs=24), "steel")
    cut = Part("cut")
    cut.add(box((0.0, BY + 0.016, MUZZLE_Z - 0.006), (0.026, 0.012, 0.018), bevel=0.0),
             "port")
    p.cut(cut, min_vol=0.5)
    muzzles["none"] = (p, MUZZLE_Z - 0.020)
    for key, (p, tip) in muzzles.items():
        parts.append(p)
        anchors.append(Anchor("MuzzleTip_" + key, (0.0, BY, tip)))

    # ---- 枪托：RPK 的木固定托
    rpk_stock = [(0.178, 0.040), (0.178, -0.030), (0.250, -0.034), (0.372, -0.050),
                 (0.396, -0.050), (0.396, 0.030), (0.352, 0.040), (0.220, 0.038)]
    for key, p in fixed_stock_variants(0.178, rpk_stock, 0.042, "wood").items():
        parts.append(p)

    # ---- 前握把
    for key, p in build_grip_variants(-0.285, -0.025).items():
        parts.append(p)

    anchors.append(Anchor("Anchor_Muzzle", (0.0, BY, MUZZLE_Z - 0.020)))
    anchors.append(Anchor("Anchor_GripRear", (0.0, -0.10, 0.08)))
    anchors.append(Anchor("Anchor_GripFront", (0.0, -0.05, -0.30)))
    anchors.append(Anchor("Anchor_Optic", (0.0, RAIL_Y + 0.0072, -0.05)))
    return parts, anchors


# ================================================================ SVD
def _svd_stocks():
    """SVD 的骨架枪托：上下横梁 + 尾板 + 可调贴腮 + 托垫（中间是空的骨架窗）。"""
    out = {}

    def skel(name, w, mat, cheek=True, lower=True, monopod=False):
        p = Part("Stock_" + name)
        p.add(box((0.0, 0.030, 0.310), (w, 0.026, 0.190), bevel=0.004), mat)
        if lower:
            p.add(box((0.0, -0.020, 0.255), (w, 0.026, 0.080), bevel=0.004), mat)
            p.add(box((0.0, -0.004, 0.300), (w * 0.72, 0.044, 0.030), bevel=0.004), mat)
        p.add(box((0.0, 0.000, 0.392), (w + 0.004, 0.070, 0.026), bevel=0.004), mat)
        if cheek:
            p.add(box((0.0, 0.052, 0.300), (w * 0.86, 0.022, 0.130), bevel=0.003), mat)
        p.add(box((0.0, 0.000, 0.412), (w + 0.006, 0.086, 0.024), bevel=0.004), "rubber")
        if monopod:
            p.add(box((0.0, -0.052, 0.330), (0.020, 0.040, 0.020), bevel=0.002), "steel")
        return p

    out["standard"] = skel("standard", 0.044, "polymer")
    out["light"] = skel("light", 0.036, "steel", cheek=False)
    out["heavy"] = skel("heavy", 0.050, "polymer")
    out["stock_carbon"] = skel("stock_carbon", 0.036, "carbon", cheek=False)
    prof = [(0.212, 0.042), (0.212, -0.030), (0.260, -0.042), (0.350, -0.040),
            (0.400, -0.026), (0.418, -0.030), (0.418, 0.032), (0.330, 0.042)]
    out["stock_precision"] = _stock_part("stock_precision", prof, 0.044, "polymer",
        cheek=((0.0, 0.056, 0.290), (0.038, 0.024, 0.120)),
        pad=((0.0, 0.000, 0.424), (0.046, 0.084, 0.020)))
    out["stock_sniper"] = _stock_part("stock_sniper", prof, 0.048, "polymer",
        cheek=((0.0, 0.060, 0.290), (0.040, 0.028, 0.130)),
        pad=((0.0, 0.000, 0.424), (0.050, 0.088, 0.020)), monopod=True)
    return out


def build_svd():
    parts = []
    anchors = []
    BY = 0.016
    RAIL_Y = 0.046
    MUZZLE_Z = -0.710

    base = Part("Base")
    _sniper_chassis(base, rail_end=-0.175)
    # ---- 右侧拉栓（球头）
    base.add(cyl((0.030, 0.026, 0.100), 0.006, 0.026, axis="x", segs=12), "steel")
    base.add(cyl((0.046, 0.026, 0.100), 0.009, 0.013, axis="x", segs=14), "steel_dark")
    # ---- 木制长护木：一直罩到脚架前方
    base.add(prism([(-0.022, -0.020), (0.022, -0.020), (0.022, 0.028), (0.012, 0.041),
                    (-0.012, 0.041), (-0.022, 0.028)], 0.260, axis="z", at=-0.295,
                   bevel=0.003), "wood")
    # ---- 枪管：机匣段粗、前段细
    barrel = [(-0.170, 0.0140), (-0.300, 0.0140), (-0.304, 0.0105), (MUZZLE_Z, 0.0105),
              (MUZZLE_Z, 0.0050), (MUZZLE_Z + 0.030, 0.0050)]
    base.add(lathe(barrel, segs=24, axis="z", origin=(0.0, BY), cap_end=False), "steel")
    # ---- 两脚架
    base.add(box((0.0, 0.000, -0.400), (0.030, 0.014, 0.020), bevel=0.002), "steel")
    _bipod(base, -0.400, 0.016, -0.005, 0.052, -0.130)
    parts.append(base)

    # ---- 弹匣：10 发直弹匣（items.gd 里 svd 不许装扩容匣与弹鼓）
    mag_top = (0.0, -0.0495, 0.045)
    m = Part("Mag_standard")
    mag_stick(m, mag_top, (0.040, 0.125, 0.070), 4.0, curve=6.0, mat="steel", ribs=2)
    parts.append(m)
    m = Part("Mag_quick")
    mag_stick(m, mag_top, (0.038, 0.118, 0.064), 4.0, curve=5.0, mat="polymer",
              plate_mat="polymer", ribs=3)
    parts.append(m)

    # ---- 枪口装置：原厂是圆柱制退器
    muzzles = build_muzzle_variants(MUZZLE_Z, BY, barrel_r=0.0105)
    muzzles["none"] = (_brake_none("Muzzle_none", MUZZLE_Z, BY, 0.015, 0.040),
                        MUZZLE_Z - 0.040)
    for key, (p, tip) in muzzles.items():
        parts.append(p)
        anchors.append(Anchor("MuzzleTip_" + key, (0.0, BY, tip)))

    # ---- 枪托
    for key, p in _svd_stocks().items():
        parts.append(p)

    # ---- 前握把（挂在木护木下面）
    for key, p in build_grip_variants(-0.300, -0.020).items():
        parts.append(p)

    anchors.append(Anchor("Anchor_Muzzle", (0.0, BY, MUZZLE_Z - 0.040)))
    anchors.append(Anchor("Anchor_GripRear", (0.0, -0.09, 0.10)))
    anchors.append(Anchor("Anchor_GripFront", (0.0, -0.04, -0.34)))
    anchors.append(Anchor("Anchor_Optic", (0.0, RAIL_Y + 0.0072, -0.05)))
    return parts, anchors


# ================================================================ M40A5
def _m40_stocks():
    """M40A5 的麦克米伦式枪托：实心托体 + 可调贴腮 + 橡胶托垫。"""
    out = {}
    prof = [(0.212, 0.042), (0.212, -0.030), (0.252, -0.042), (0.320, -0.040),
            (0.352, -0.024), (0.402, -0.028), (0.418, -0.040), (0.418, 0.030),
            (0.340, 0.042)]
    out["standard"] = _stock_part("standard", prof, 0.046, "polymer",
        cheek=((0.0, 0.052, 0.300), (0.040, 0.020, 0.130)),
        pad=((0.0, 0.000, 0.424), (0.048, 0.086, 0.020)))
    out["light"] = _stock_part("light", prof, 0.038, "polymer",
        cheek=((0.0, 0.050, 0.300), (0.034, 0.018, 0.130)),
        pad=((0.0, 0.000, 0.424), (0.040, 0.082, 0.020)))
    out["heavy"] = _stock_part("heavy", prof, 0.052, "polymer",
        cheek=((0.0, 0.056, 0.300), (0.044, 0.024, 0.140)),
        pad=((0.0, 0.000, 0.424), (0.054, 0.090, 0.020)))
    out["stock_carbon"] = _stock_part("stock_carbon", prof, 0.040, "carbon",
        cheek=((0.0, 0.052, 0.300), (0.036, 0.020, 0.130)),
        pad=((0.0, 0.000, 0.424), (0.042, 0.084, 0.020)))
    out["stock_precision"] = _stock_part("stock_precision", prof, 0.044, "polymer",
        cheek=((0.0, 0.058, 0.290), (0.038, 0.026, 0.120)),
        pad=((0.0, 0.000, 0.424), (0.046, 0.086, 0.020)))
    out["stock_sniper"] = _stock_part("stock_sniper", prof, 0.050, "polymer",
        cheek=((0.0, 0.062, 0.290), (0.042, 0.030, 0.130)),
        pad=((0.0, 0.000, 0.424), (0.052, 0.090, 0.020)), monopod=True)
    return out


def build_m40a5():
    parts = []
    anchors = []
    BY = 0.016
    RAIL_Y = 0.046
    MUZZLE_Z = -0.710

    base = Part("Base")
    _sniper_chassis(base, rail_end=-0.175)
    # ---- 栓动枪机：右侧大球头拉栓
    base.add(cyl((0.030, 0.026, 0.100), 0.006, 0.026, axis="x", segs=12), "steel")
    base.add(cyl((0.048, 0.026, 0.100), 0.011, 0.015, axis="x", segs=16), "steel_dark")
    # ---- 短护木
    base.add(prism([(-0.020, -0.020), (0.020, -0.020), (0.022, 0.016), (0.014, 0.030),
                    (-0.014, 0.030), (-0.020, 0.016)], 0.160, axis="z", at=-0.250,
                   bevel=0.003), "polymer")
    # ---- 重型长枪管
    barrel = [(-0.170, 0.0150), (-0.300, 0.0150), (-0.304, 0.0125), (MUZZLE_Z, 0.0125),
              (MUZZLE_Z, 0.0060), (MUZZLE_Z + 0.030, 0.0060)]
    base.add(lathe(barrel, segs=24, axis="z", origin=(0.0, BY), cap_end=False), "steel")
    # ---- 两脚架
    base.add(box((0.0, 0.000, -0.400), (0.030, 0.014, 0.020), bevel=0.002), "steel")
    _bipod(base, -0.400, 0.016, -0.005, 0.052, -0.130)
    parts.append(base)

    # ---- 弹匣：5 发（items.gd 没禁 m40a5 的扩容匣与弹鼓，所以都建出来）
    mag_top = (0.0, -0.0495, 0.045)
    m = Part("Mag_standard")
    mag_stick(m, mag_top, (0.038, 0.095, 0.058), 4.0, curve=4.0, mat="steel", ribs=2)
    parts.append(m)
    m = Part("Mag_quick")
    mag_stick(m, mag_top, (0.036, 0.092, 0.056), 4.0, curve=3.0, mat="polymer",
              plate_mat="polymer", ribs=3)
    parts.append(m)
    m = Part("Mag_extended")
    mag_stick(m, mag_top, (0.038, 0.135, 0.058), 4.0, curve=5.0, mat="polymer",
              plate_mat="polymer", ribs=4)
    parts.append(m)
    m = Part("Mag_drum_45")
    mag_drum(m, mag_top, 0.042, 0.046, tower_h=0.040, tower_d=0.050, mat="steel",
             axis="z")
    parts.append(m)
    m = Part("Mag_drum_60")
    mag_drum(m, mag_top, 0.056, 0.054, tower_h=0.050, tower_d=0.056, mat="steel",
             axis="z")
    parts.append(m)

    # ---- 枪口装置：原厂制退器比 SVD 的细，通用枪口装置按枪管粗细放大一圈
    muzzles = build_muzzle_variants(MUZZLE_Z, BY, barrel_r=0.0125)
    for key, (p, tip) in muzzles.items():
        if key != "none":
            _scale_radial(p, 1.25, BY)
    muzzles["none"] = (_brake_none("Muzzle_none", MUZZLE_Z, BY, 0.014, 0.035),
                        MUZZLE_Z - 0.035)
    for key, (p, tip) in muzzles.items():
        parts.append(p)
        anchors.append(Anchor("MuzzleTip_" + key, (0.0, BY, tip)))

    # ---- 枪托
    for key, p in _m40_stocks().items():
        parts.append(p)

    # ---- 前握把
    for key, p in build_grip_variants(-0.250, -0.020).items():
        parts.append(p)

    anchors.append(Anchor("Anchor_Muzzle", (0.0, BY, MUZZLE_Z - 0.035)))
    anchors.append(Anchor("Anchor_GripRear", (0.0, -0.09, 0.10)))
    anchors.append(Anchor("Anchor_GripFront", (0.0, -0.04, -0.34)))
    anchors.append(Anchor("Anchor_Optic", (0.0, RAIL_Y + 0.0072, -0.05)))
    return parts, anchors


# ================================================================ AW50（内部 id 仍是 m24）
def _aw50_stocks():
    """AW50 的骨架底盘枪托：托体上开一个拇指孔。"""
    out = {}
    prof = [(0.212, 0.044), (0.212, -0.034), (0.258, -0.046), (0.340, -0.044),
            (0.372, -0.028), (0.418, -0.032), (0.418, 0.036), (0.340, 0.044)]
    hole = [(0.240, 0.018), (0.292, 0.018), (0.292, -0.024), (0.240, -0.024)]
    out["standard"] = _stock_part("standard", prof, 0.048, "polymer", hole=hole,
        cheek=((0.0, 0.056, 0.300), (0.042, 0.022, 0.130)),
        pad=((0.0, 0.000, 0.424), (0.050, 0.088, 0.020)))
    out["light"] = _stock_part("light", prof, 0.040, "polymer", hole=hole,
        cheek=((0.0, 0.052, 0.300), (0.036, 0.020, 0.130)),
        pad=((0.0, 0.000, 0.424), (0.042, 0.084, 0.020)))
    out["heavy"] = _stock_part("heavy", prof, 0.054, "polymer", hole=hole,
        cheek=((0.0, 0.060, 0.300), (0.046, 0.026, 0.140)),
        pad=((0.0, 0.000, 0.424), (0.056, 0.092, 0.020)))
    out["stock_carbon"] = _stock_part("stock_carbon", prof, 0.042, "carbon", hole=hole,
        cheek=((0.0, 0.056, 0.300), (0.038, 0.022, 0.130)),
        pad=((0.0, 0.000, 0.424), (0.044, 0.086, 0.020)))
    out["stock_precision"] = _stock_part("stock_precision", prof, 0.046, "polymer",
        hole=hole,
        cheek=((0.0, 0.060, 0.290), (0.040, 0.026, 0.120)),
        pad=((0.0, 0.000, 0.424), (0.048, 0.088, 0.020)))
    out["stock_sniper"] = _stock_part("stock_sniper", prof, 0.052, "polymer", hole=hole,
        cheek=((0.0, 0.064, 0.290), (0.044, 0.030, 0.130)),
        pad=((0.0, 0.000, 0.424), (0.054, 0.092, 0.020)), monopod=True)
    return out


def build_m24():
    parts = []
    anchors = []
    BY = 0.016
    RAIL_Y = 0.046
    MUZZLE_Z = -0.710

    base = Part("Base")
    _sniper_chassis(base, rail_end=-0.175)
    # ---- 栓动枪机：右侧大杠杆 + 大球头
    base.add(cyl((0.032, 0.024, 0.100), 0.007, 0.030, axis="x", segs=12), "steel")
    base.add(cyl((0.052, 0.024, 0.100), 0.013, 0.016, axis="x", segs=16), "steel_dark")
    # ---- 超重枪管
    barrel = [(-0.170, 0.0175), (-0.300, 0.0175), (-0.304, 0.0140), (MUZZLE_Z, 0.0140),
              (MUZZLE_Z, 0.0070), (MUZZLE_Z + 0.030, 0.0070)]
    base.add(lathe(barrel, segs=24, axis="z", origin=(0.0, BY), cap_end=False), "steel")
    # ---- 两脚架
    base.add(box((0.0, 0.000, -0.400), (0.034, 0.016, 0.022), bevel=0.002), "steel")
    _bipod(base, -0.400, 0.018, -0.005, 0.056, -0.135)
    parts.append(base)

    # ---- 弹匣：5 发（items.gd 禁了 m24 的扩容匣与弹鼓）
    mag_top = (0.0, -0.0495, 0.045)
    m = Part("Mag_standard")
    mag_stick(m, mag_top, (0.040, 0.100, 0.062), 4.0, curve=4.0, mat="steel", ribs=2)
    parts.append(m)
    m = Part("Mag_quick")
    mag_stick(m, mag_top, (0.038, 0.096, 0.058), 4.0, curve=3.0, mat="polymer",
              plate_mat="polymer", ribs=3)
    parts.append(m)

    # ---- 枪口装置：12.99mm 的大口径制退器
    muzzles = build_muzzle_variants(MUZZLE_Z, BY, barrel_r=0.0140)
    for key, (p, tip) in muzzles.items():
        if key != "none":
            _scale_radial(p, 1.45, BY)
    muzzles["none"] = (_brake_none("Muzzle_none", MUZZLE_Z, BY, 0.019, 0.045),
                        MUZZLE_Z - 0.045)
    for key, (p, tip) in muzzles.items():
        parts.append(p)
        anchors.append(Anchor("MuzzleTip_" + key, (0.0, BY, tip)))

    # ---- 枪托
    for key, p in _aw50_stocks().items():
        parts.append(p)

    anchors.append(Anchor("Anchor_Muzzle", (0.0, BY, MUZZLE_Z - 0.045)))
    anchors.append(Anchor("Anchor_GripRear", (0.0, -0.09, 0.10)))
    anchors.append(Anchor("Anchor_GripFront", (0.0, -0.04, -0.34)))
    anchors.append(Anchor("Anchor_Optic", (0.0, RAIL_Y + 0.0072, -0.05)))
    return parts, anchors


# ================================================================ M249 SAW
def build_m249():
    parts = []
    anchors = []
    BY = 0.016
    RAIL_Y = 0.058
    MUZZLE_Z = -0.680

    base = Part("Base")
    # ---- 方形机匣 + 受弹机盖
    base.add(box((0.0, 0.000, 0.000), (0.070, 0.100, 0.400), bevel=0.004, segs=2), "steel")
    base.add(box((0.0, 0.045, 0.010), (0.064, 0.020, 0.240), bevel=0.003), "steel")
    # ---- 提把：左侧长杆 + 前后两个支脚
    base.add(cyl((-0.030, 0.058, 0.010), 0.005, 0.250, axis="z", segs=14), "steel")
    for z in (-0.110, 0.130):
        base.add(box((-0.030, 0.052, z), (0.012, 0.016, 0.016), bevel=0.002), "steel")
    # ---- 下机匣 + 供弹座
    base.add(box((0.0, -0.028, 0.020), (0.066, 0.040, 0.320), bevel=0.003), "steel")
    base.add(box((0.0, -0.060, -0.020), (0.060, 0.045, 0.140), bevel=0.002), "steel")
    # ---- 扳机组 + 握把
    add_trigger_group(base, 0.030, 0.095, -0.050, -0.086)
    add_pistol_grip(base, (0.0, -0.090, 0.130), (0.036, 0.100, 0.048), 18.0,
                    mat="polymer", reach=0.010)
    # ---- 顶部导轨
    add_rail(base, 0.100, -0.120, RAIL_Y)
    # ---- 散热罩：单独建一块，里面挖通枪管，再开散热槽，最后并回主体
    hs = Part("hs")
    hs.add(prism([(-0.030, -0.020), (0.030, -0.020), (0.030, 0.040), (-0.030, 0.040)],
                 0.240, axis="z", at=-0.300, bevel=0.003, segs=2), "steel")
    bore = Part("bore")
    bore.add(cyl((0.0, BY, -0.300), 0.0155, 0.260, axis="z", segs=20, bevel=0.0), "port")
    hs.cut(bore, min_vol=0.5)
    slots = Part("slots")
    for i in range(5):
        z = -0.230 - 0.035 * i
        for s in (-1.0, 1.0):
            slots.add(box((s * 0.0295, 0.010, z), (0.005, 0.016, 0.022), bevel=0.0),
                    "port")
    hs.cut(slots, min_vol=0.6)
    base.merge(hs)
    # ---- 导气箍 + 准星柱
    base.add(box((0.0, 0.036, -0.430), (0.036, 0.036, 0.032), bevel=0.002), "steel")
    base.add(box((0.0, 0.046, -0.412), (0.005, 0.014, 0.008), bevel=0.001), "steel_dark")
    # ---- 枪管
    barrel = [(-0.190, 0.0125), (-0.430, 0.0125), (-0.434, 0.0110), (MUZZLE_Z, 0.0110),
              (MUZZLE_Z, 0.0050), (MUZZLE_Z + 0.030, 0.0050)]
    base.add(lathe(barrel, segs=24, axis="z", origin=(0.0, BY), cap_end=False), "steel")
    # ---- 背带环 + 两脚架
    base.add(tube((0.0, -0.024, -0.410), 0.0070, 0.0042, 0.003, axis="z", segs=14),
              "steel")
    _bipod(base, -0.400, 0.024, -0.016, 0.062, -0.145)
    parts.append(base)

    # ---- 弹匣：原厂是 100 发弹链箱，其余是不同大小的弹链箱与弹鼓
    parts.append(_ammo_box("standard", (0.0, -0.145, -0.020), (0.100, 0.135, 0.160)))
    parts.append(_ammo_box("quick", (0.0, -0.132, -0.020), (0.088, 0.108, 0.138)))
    parts.append(_ammo_box("extended", (0.0, -0.162, -0.020), (0.110, 0.170, 0.185)))
    m = Part("Mag_drum_45")
    mag_drum(m, (0.0, -0.086, -0.020), 0.058, 0.064, tower_h=0.035, tower_d=0.070,
             mat="steel", axis="z")
    parts.append(m)
    m = Part("Mag_drum_60")
    mag_drum(m, (0.0, -0.086, -0.020), 0.070, 0.072, tower_h=0.040, tower_d=0.072,
             mat="steel", axis="z")
    parts.append(m)

    # ---- 枪口装置：原厂就带 A2 鸟笼消焰器
    muzzles = build_muzzle_variants(MUZZLE_Z, BY, barrel_r=0.0110)
    p = Part("Muzzle_none")
    p.add(tube((0.0, BY, MUZZLE_Z - 0.016), 0.014, 0.0115, 0.036, axis="z", segs=24),
          "steel")
    p.add(tube((0.0, BY, MUZZLE_Z + 0.002), 0.0157, 0.0115, 0.010, axis="z", segs=24),
          "steel")
    cut = Part("cut")
    for i in range(3):
        a = math.radians(90.0 + 120.0 * i)
        cut.add(box((0.0135 * math.cos(a), BY + 0.0135 * math.sin(a), MUZZLE_Z - 0.018),
                    (0.004, 0.010, 0.026), bevel=0.0,
                    rot=(0.0, 0.0, math.degrees(a))), "port")
    p.cut(cut, min_vol=0.5)
    muzzles["none"] = (p, MUZZLE_Z - 0.034)
    for key, (p, tip) in muzzles.items():
        parts.append(p)
        anchors.append(Anchor("MuzzleTip_" + key, (0.0, BY, tip)))

    # ---- 枪托
    m249_stock = [(0.196, 0.040), (0.196, -0.046), (0.250, -0.050), (0.376, -0.048),
                  (0.398, -0.044), (0.398, 0.038), (0.350, 0.048), (0.240, 0.046)]
    for key, p in fixed_stock_variants(0.196, m249_stock, 0.052, "polymer").items():
        parts.append(p)

    # ---- 前握把（挂在散热罩下面）
    for key, p in build_grip_variants(-0.300, -0.020).items():
        parts.append(p)

    anchors.append(Anchor("Anchor_Muzzle", (0.0, BY, MUZZLE_Z - 0.034)))
    anchors.append(Anchor("Anchor_GripRear", (0.0, -0.10, 0.08)))
    anchors.append(Anchor("Anchor_GripFront", (0.0, -0.05, -0.30)))
    anchors.append(Anchor("Anchor_Optic", (0.0, RAIL_Y + 0.0072, -0.05)))
    return parts, anchors




# ================================================================ AK 三型（ak47 / ak74m / ak12）
def _release(part):
    """扔掉一个用不上的 Part，免得它作为空节点被导进 GLB。"""
    import bpy
    if part is None:
        return
    me = part.obj.data
    part.bm.free()
    bpy.data.objects.remove(part.obj, do_unlink=True)
    if me is not None and me.users == 0:
        bpy.data.meshes.remove(me)


def _ak_screw(part, pos, r=0.0026, h=0.0018, axis="x", mat="steel_dark"):
    """铆钉头：六边形够用（48 面）。库函数的 add_screw 是 80 面，一枪十几颗。"""
    part.add(cyl(pos, r, h, axis=axis, segs=6, bevel=0.0004), mat)


def _ak_rail(part, z0, z1, y, mat="steel", step=0.0105):
    """皮卡汀尼导轨（本地版）。齿改成无倒角的盒子（12 面一颗），
    顶面仍在 y+0.0072 —— 瞄具靠这个高度对齐，不能动。"""
    z_lo, z_hi = min(z0, z1), max(z0, z1)
    length = z_hi - z_lo
    if length <= 0.008:
        return
    prof = [(-0.0078, -0.006), (0.0078, -0.006), (0.0078, 0.0004), (0.0106, 0.0030),
            (0.0106, 0.0046), (-0.0106, 0.0046), (-0.0106, 0.0030), (-0.0078, 0.0004)]
    part.add(prism([(x, y + dy) for (x, dy) in prof], length, axis="z",
                   at=(z_lo + z_hi) * 0.5, bevel=0.0003, segs=1), mat)
    count = int((length - 0.012) / step)
    if count <= 0:
        return
    start = z_lo + (length - step * (count - 1)) * 0.5
    for i in range(count):
        part.add(box((0.0, y + 0.0059, start + step * i), (0.0212, 0.0026, 0.0055),
                     bevel=0.0), mat)


def _ak_top_dovetail(part, z0, z1, y, mat="steel", half_bot=0.0125,
                      half_top=0.0075, h=0.014, embed=0.008):
    """顶部燕尾导轨：横截面是上窄下宽的梯形（燕尾），沿 z 拉伸。
    底面要沉进机匣/防尘盖里 embed，否则导轨浮在盖子上方。"""
    y0 = y - embed
    y1 = y0 + h
    prof = [(-half_bot, y0), (half_bot, y0), (half_top, y1), (-half_top, y1)]
    part.add(prism(prof, z1 - z0, axis="z", at=(z0 + z1) * 0.5, bevel=0.0008, segs=1),
             mat)


def _ak_side_rail(part, z0, z1, side, y0=0.0124, y1=0.0308,
                  mat="steel", face_mat="steel_dark"):
    """机匣侧面的燕尾光学导轨。side=-1 左侧，+1 右侧。"""
    z_lo, z_hi = min(z0, z1), max(z0, z1)
    length = z_hi - z_lo
    mid = (z_lo + z_hi) * 0.5
    x_out = side * 0.0340
    x_in = side * 0.0294
    part.add(prism([(side * 0.0250, y0), (side * 0.0250, y1),
                    (x_in, y1), (x_in, y0)],
                   length, axis="z", at=mid, bevel=0.0008, segs=1), mat)
    part.add(prism([(x_out, y0 + 0.0026), (x_out, y1 - 0.0026),
                    (x_in, y1), (x_in, y0)],
                   length * 0.90, axis="z", at=mid, bevel=0.0006, segs=1), face_mat)


def _ak_trigger_guard(part, front_z, rear_z, top_y, bottom_y, mat="steel"):
    """AK 式扳机护圈：外轮廓 + 真开孔（U 形，顶部挂在弹匣井下面）。
    开孔必须在这块单独几何上做布尔 —— 对拼好的主体做布尔会把整块删光。"""
    outer = [(front_z - 0.002, top_y), (front_z - 0.008, top_y - 0.009),
             (front_z - 0.011, top_y - 0.019), (front_z - 0.008, bottom_y + 0.015),
             (front_z + 0.001, bottom_y + 0.004), (front_z + 0.010, bottom_y),
             (rear_z - 0.015, bottom_y), (rear_z - 0.002, bottom_y + 0.007),
             (rear_z + 0.004, bottom_y + 0.016), (rear_z + 0.005, top_y - 0.013),
             (rear_z + 0.004, top_y)]
    inner = [(front_z + 0.005, top_y + 0.006), (front_z + 0.002, top_y - 0.010),
             (front_z - 0.001, top_y - 0.019), (front_z + 0.002, bottom_y + 0.015),
             (front_z + 0.011, bottom_y + 0.010), (front_z + 0.020, bottom_y + 0.010),
             (rear_z - 0.018, bottom_y + 0.010), (rear_z - 0.009, bottom_y + 0.012),
             (rear_z - 0.003, bottom_y + 0.018), (rear_z - 0.003, top_y + 0.006)]
    g = Part("guard")
    g.add(prism(outer, 0.0095, axis="x", bevel=0.0012, segs=2), mat)
    cut = Part("cut")
    cut.add(prism(inner, 0.030, axis="x", bevel=0.0), "port")
    g.cut(cut, min_vol=0.20)
    part.merge(g)
    # 扳机片：弯的带钩，不是方盒子
    ty = top_y - 0.002
    by = bottom_y + 0.014
    trig = Part("trig")
    trig.add(prism([(front_z + 0.018, ty), (front_z + 0.025, ty - 0.004),
                    (front_z + 0.031, ty - 0.020), (front_z + 0.028, by + 0.003),
                    (front_z + 0.022, by), (front_z + 0.021, ty - 0.012)],
                   0.0062, axis="x", bevel=0.0008, segs=1), "steel_dark")
    part.merge(trig)


def _ak_pistol_grip(part, pos, size, angle, mat="polymer", reach=0.0, grooves=3,
                    cap_mat="steel_dark", strip_mat="rubber"):
    """握把（本地版）：形体和库函数一致，但侧面防滑纹改成无倒角的薄片（12 面一条），
    库函数那边一条 108 面，一枪就两千多面。"""
    w, h, d = size
    rad = math.radians(angle)
    axis = Vector((0.0, math.cos(rad), -math.sin(rad)))
    center = Vector(pos) + axis * (reach * 0.5)
    body_h = h + reach
    prof = []
    n = 10
    for i in range(n + 1):
        t = i / n
        y = body_h * 0.5 - body_h * t
        bulge = 0.0035 * math.sin(t * math.pi)
        prof.append((d * 0.5 + bulge, y))
    for i in range(n + 1):
        t = 1.0 - i / n
        y = body_h * 0.5 - body_h * t
        wave = 0.0022 * math.sin(t * math.pi * grooves * 2.0) if 0.12 < t < 0.88 else 0.0
        prof.append((-d * 0.5 - wave, y))
    bm = prism(prof, w, axis="x", bevel=0.0035, segs=3)
    place(bm, rot=(-angle, 0.0, 0.0), move=tuple(center))
    part.add(bm, mat)
    base = Vector(pos) - axis * (h * 0.5)
    bm = box((0.0, 0.0, 0.0), (w + 0.004, 0.007, d + 0.005), bevel=0.0015, segs=1)
    place(bm, rot=(-angle, 0.0, 0.0), move=tuple(base))
    part.add(bm, cap_mat)
    for s in (-1.0, 1.0):
        for i in range(grooves + 2):
            t = -0.30 + 0.60 * i / (grooves + 1)
            p = Vector(pos) + axis * (h * t)
            bm = box((s * (w * 0.5 + 0.0002), 0.0, 0.0), (0.0016, 0.0035, d * 0.72),
                     bevel=0.0)
            place(bm, rot=(-angle, 0.0, 0.0), move=tuple(p))
            part.add(bm, strip_mat)


def _ak_mag_curve(part, top, size, angle, curve=0.0, insert=0.016, mat="polymer",
                  plate_mat="steel_dark", ribs=4, rib_mat=None, sections=11):
    """弯弹匣（本地版）。截面切角成八边形，轮廓比方截面准；
    加强筋是无倒角的薄片（12 面一条，库函数是 108 面）；
    另外把匣口的进弹唇做出来，库函数没有。"""
    w, h, d = size
    hw, hd = w * 0.5, d * 0.5
    ch = min(0.005, hd * 0.35)
    seg_h = (h + insert) / sections
    p = Vector(top)
    rings = []
    sect = [(hw, hd - ch), (hw - ch, hd), (-hw + ch, hd), (-hw, hd - ch),
            (-hw, -hd + ch), (-hw + ch, -hd), (hw - ch, -hd), (hw, -hd + ch)]
    for i in range(sections + 1):
        a = math.radians(angle + curve * i / sections)
        up = Vector((0.0, math.cos(a), math.sin(a)))
        fwd = Vector((1.0, 0.0, 0.0)).cross(up).normalized()
        ring = [part.bm.verts.new(p + Vector((sx, 0.0, 0.0)) + fwd * sz)
                for (sx, sz) in sect]
        rings.append((ring, p, up, fwd))
        p = p - up * seg_h
    idx = part._mi(mat)
    faces = []
    for i in range(sections):
        a = rings[i][0]
        b = rings[i + 1][0]
        for k in range(8):
            j = (k + 1) % 8
            faces.append(part.bm.faces.new((a[k], a[j], b[j], b[k])))
    faces.append(part.bm.faces.new(rings[0][0]))
    faces.append(part.bm.faces.new(list(reversed(rings[-1][0]))))
    for f in faces:
        f.material_index = idx
        f.smooth = True
    bmesh.ops.recalc_face_normals(part.bm, faces=faces)
    ring, o, up, fwd = rings[-1]
    bm = box((0.0, 0.0, 0.0), (w + 0.005, 0.009, d + 0.006), bevel=0.002, segs=1)
    place(bm, rot=(math.degrees(math.atan2(up.z, up.y)), 0.0, 0.0),
          move=tuple(o - up * 0.003))
    part.add(bm, plate_mat)
    ring, o, up, fwd = rings[0]
    bm = box((0.0, 0.0, 0.0), (w * 0.70, 0.009, 0.008), bevel=0.0)
    place(bm, rot=(math.degrees(math.atan2(up.z, up.y)), 0.0, 0.0),
          move=tuple(o + fwd * (hd * 0.50) + up * 0.005))
    part.add(bm, plate_mat)
    if ribs > 0:
        rm = rib_mat or mat
        for i in range(ribs):
            t = (i + 1) / (ribs + 1)
            fi = t * sections
            i0 = min(int(fi), sections - 1)
            frac = fi - i0
            _, pa, ua, _ = rings[i0]
            _, pb, ub, _ = rings[i0 + 1]
            pos = pa.lerp(pb, frac)
            upv = ua.lerp(ub, frac).normalized()
            a_deg = math.degrees(math.atan2(upv.z, upv.y))
            for s in (-1.0, 1.0):
                bm = box((0.0, 0.0, 0.0), (0.0018, seg_h * 0.55, d * 0.62),
                         bevel=0.0)
                place(bm, rot=(a_deg, 0.0, 0.0),
                      move=tuple(pos + Vector((s * (hw + 0.0004), 0.0, 0.0))))
                part.add(bm, rm)


def _ak_mag_drum(part, top, radius, width, tower_h=0.05, tower_d=0.05, mat="polymer",
                 plate_mat="steel_dark", axis="z"):
    """弹鼓（本地版）。鼓身用 20 段而不是 32 段 —— 圆盘本来就是平的，
    库函数那一千面全花在看不见的圆周细分上；端盖改成带凹碟的车削面，
    正面再加一圈分辐条。"""
    t = Vector(top)
    # 颈座顶面要缩到匣口以下 6mm（原来几乎齐平井口，看着像挂在下面而不是插进去）
    part.add(box((0.0, t.y - tower_h * 0.5 - 0.007, t.z),
                 (tower_d * 0.9, tower_h + 0.002, tower_d), bevel=0.003, segs=1), mat)
    half = width * 0.5 if axis == "y" else radius
    c = Vector((0.0, t.y - tower_h - half + 0.010, t.z))
    ax = {"x": Vector((1.0, 0.0, 0.0)), "y": Vector((0.0, 1.0, 0.0)),
          "z": Vector((0.0, 0.0, 1.0))}[axis]
    part.add(cyl(tuple(c), radius, width, axis=axis, segs=24, bevel=0.004), mat)
    for s in (-1.0, 1.0):
        cc = c + ax * (s * (width * 0.5))
        part.add(cyl(tuple(cc), radius * 0.90, 0.005, axis=axis, segs=20,
                      bevel=0.0012), plate_mat)
        part.add(cyl(tuple(cc + ax * (s * 0.003)), radius * 0.22, 0.004, axis=axis,
                      segs=12, bevel=0.001), "accent")
    part.add(tube(tuple(c), radius + 0.002, radius - 0.004, width * 0.34,
                  axis=axis, segs=20, bevel=0.001), mat)
    if axis == "z":
        for i in range(6):
            a = math.radians(60.0 * i)
            part.add(box((c.x + radius * 0.44 * math.cos(a),
                          c.y + radius * 0.44 * math.sin(a),
                          c.z + width * 0.5 + 0.0035),
                         (0.0034, radius * 0.52, 0.003), bevel=0.0,
                         rot=(0.0, 0.0, math.degrees(a) + 90.0)), plate_mat)


def _ak_muzzles(z0, y, barrel_r=0.0095, none_style="thread"):
    """枪口装置全集（本地版）。节点名与出弹口位置跟库函数完全一样 ——
    枪口火光位置靠这个数，不能动；只有细分段数降下来了：
    消焰器/消音器那些圆筒库函数用 32 段，这里 14~20 段。"""
    out = {}

    def collar(p, r):
        # 抱箍必须套住枪管本身：往后压进枪管 10mm，内径扎进管壁约 4mm。
        # 原来只跟枪管端面共面接触，重叠深度是 0，等于整个枪口装置悬在前面。
        p.add(tube((0.0, y, z0 - 0.001), r * 1.18, r * 0.55, 0.022, axis="z",
                   segs=20), "steel")

    # A2 鸟笼消焰器
    # 布尔只在一块单独实体上做：先在本体开孔，再跟护圈/抱箍拼。
    # 对互相压住的实体直接做 EXACT 布尔会把抱箍整块判成"在外面"删掉，
    # 枪口装置就变成悬在枪管前面的空壳。
    b = Part("body")
    b.add(tube((0.0, y, z0 - 0.030), 0.0112, 0.0042, 0.044, axis="z", segs=20), "steel")
    cut = Part("cut")
    for i in range(4):
        a = math.radians(90.0 + 90.0 * i)
        cut.add(box((0.0126 * math.cos(a), y + 0.0126 * math.sin(a), z0 - 0.030),
                    (0.0038, 0.0052, 0.028), bevel=0.0,
                    rot=(0.0, 0.0, math.degrees(a) - 90.0)), "port")
    b.cut(cut)
    p = Part("Muzzle_flash_hider")
    p.merge(b)
    p.add(tube((0.0, y, z0 - 0.053), 0.0124, 0.0042, 0.006, axis="z", segs=20), "steel")
    collar(p, barrel_r)
    out["flash_hider"] = (p, z0 - 0.056)

    # SureFire SFMB 制退器
    b = Part("body")
    b.add(prism(rounded_rect(0.026, 0.024, 0.005, n=3), 0.050, axis="z",
                at=z0 - 0.031, bevel=0.001, segs=2), "steel")
    cut = Part("cut")
    for i in range(3):
        cut.add(box((0.0, y, z0 - 0.018 - 0.011 * i), (0.040, 0.012, 0.0055),
                    bevel=0.0), "port")
    for i in range(2):
        cut.add(box((0.0, y + 0.013, z0 - 0.023 - 0.011 * i), (0.010, 0.010, 0.0045),
                    bevel=0.0), "port")
    b.cut(cut)
    p = Part("Muzzle_compensator")
    p.merge(b)
    p.add(tube((0.0, y, z0 - 0.058), 0.0098, 0.0042, 0.008, axis="z", segs=20), "steel")
    collar(p, barrel_r)
    out["compensator"] = (p, z0 - 0.062)

    # 轻型补偿器
    b = Part("body")
    b.add(tube((0.0, y, z0 - 0.020), 0.0118, 0.0042, 0.030, axis="z", segs=20), "steel")
    cut = Part("cut")
    for i in range(2):
        cut.add(box((0.0, y + 0.012, z0 - 0.015 - 0.010 * i), (0.0085, 0.010, 0.0045),
                    bevel=0.0), "port")
        cut.add(box((0.0, y, z0 - 0.015 - 0.010 * i), (0.034, 0.0050, 0.0040),
                    bevel=0.0), "port")
    b.cut(cut)
    p = Part("Muzzle_comp_light")
    p.merge(b)
    collar(p, barrel_r)
    out["comp_light"] = (p, z0 - 0.035)

    # 三室制退器
    b = Part("body")
    b.add(prism(rounded_rect(0.030, 0.026, 0.004, n=3), 0.058, axis="z", at=z0 - 0.035,
                bevel=0.001, segs=2), "steel")
    cut = Part("cut")
    for i in range(3):
        cut.add(box((0.0, y, z0 - 0.018 - 0.014 * i), (0.050, 0.015, 0.008),
                    bevel=0.0), "port")
    b.cut(cut)
    p = Part("Muzzle_muzzle_brake")
    p.merge(b)
    p.add(tube((0.0, y, z0 - 0.062), 0.0098, 0.0042, 0.008, axis="z", segs=20), "steel")
    collar(p, barrel_r)
    out["muzzle_brake"] = (p, z0 - 0.064)

    # 四叉消焰器
    b = Part("body")
    b.add(tube((0.0, y, z0 - 0.036), 0.0108, 0.0042, 0.030, axis="z", segs=16), "steel")
    cut = Part("cut")
    cut.add(box((0.0, y, z0 - 0.040), (0.030, 0.0050, 0.030), bevel=0.0), "port")
    cut.add(box((0.0, y, z0 - 0.040), (0.0050, 0.030, 0.030), bevel=0.0), "port")
    b.cut(cut)
    p = Part("Muzzle_muzzle_flash_hd")
    p.merge(b)
    p.add(tube((0.0, y, z0 - 0.013), 0.0118, 0.0042, 0.020, axis="z", segs=16), "steel")
    collar(p, barrel_r)
    out["muzzle_flash_hd"] = (p, z0 - 0.052)

    # SureFire SOCOM 消音器
    p = Part("Muzzle_suppressor")
    collar(p, barrel_r)
    prof = [(z0 - 0.006, 0.0100), (z0 - 0.010, 0.0165), (z0 - 0.030, 0.0165),
            (z0 - 0.034, 0.0185), (z0 - 0.046, 0.0185), (z0 - 0.050, 0.0175),
            (z0 - 0.150, 0.0175), (z0 - 0.154, 0.0160), (z0 - 0.158, 0.0160)]
    p.add(lathe(prof, segs=24, axis="z", origin=(0.0, y), closed=False,
                cap_start=True, cap_end=False), "steel_dark")
    p.add(tube((0.0, y, z0 - 0.156), 0.0160, 0.0050, 0.006, axis="z", segs=24),
          "steel_dark")
    for i in range(8):
        a = math.radians(45.0 * i)
        p.add(box((0.0186 * math.cos(a), y + 0.0186 * math.sin(a), z0 - 0.040),
                  (0.0030, 0.0030, 0.010), bevel=0.0,
                  rot=(0.0, 0.0, math.degrees(a))), "steel")
    out["suppressor"] = (p, z0 - 0.160)

    # 重型消音器：加强环直接做进车削轮廓里，不用另外套管
    p = Part("Muzzle_muzzle_supp_heavy")
    collar(p, barrel_r)
    prof = [(z0 - 0.006, 0.0105), (z0 - 0.012, 0.0190), (z0 - 0.036, 0.0190),
            (z0 - 0.040, 0.0215), (z0 - 0.058, 0.0215), (z0 - 0.062, 0.0205),
            (z0 - 0.088, 0.0205), (z0 - 0.092, 0.0218), (z0 - 0.098, 0.0218),
            (z0 - 0.102, 0.0205), (z0 - 0.128, 0.0205), (z0 - 0.132, 0.0218),
            (z0 - 0.138, 0.0218), (z0 - 0.142, 0.0205), (z0 - 0.210, 0.0205),
            (z0 - 0.214, 0.0190), (z0 - 0.220, 0.0190)]
    p.add(lathe(prof, segs=24, axis="z", origin=(0.0, y), cap_start=True,
                cap_end=False), "steel_dark")
    p.add(tube((0.0, y, z0 - 0.218), 0.0190, 0.0055, 0.006, axis="z", segs=24),
          "steel_dark")
    for i in range(8):
        a = math.radians(45.0 * i + 22.0)
        p.add(box((0.0204 * math.cos(a), y + 0.0204 * math.sin(a), z0 - 0.120),
                  (0.0032, 0.0032, 0.012), bevel=0.0,
                  rot=(0.0, 0.0, math.degrees(a))), "steel")
    out["muzzle_supp_heavy"] = (p, z0 - 0.222)

    # 原厂枪口：螺纹保护环，或 AK 的斜切制退器
    p = Part("Muzzle_none")
    if none_style == "slant":
        # 往后压进枪管 14mm（原来只跟枪管端面共面接触，重叠为 0）
        p.add(tube((0.0, y, z0 - 0.007), 0.0125, 0.0042, 0.042, axis="z", segs=20),
              "steel")
        c = Part("cut")
        c.add(box((0.0, y + 0.012, z0 - 0.030), (0.040, 0.024, 0.024), bevel=0.0,
                  rot=(32.0, 0.0, 0.0)), "port")
        p.cut(c)
        out["none"] = (p, z0 - 0.028)
    else:
        p.add(tube((0.0, y, z0 - 0.006), 0.0100, 0.0042, 0.012, axis="z", segs=20),
              "steel")
        out["none"] = (p, z0 - 0.012)
    return out


def _ak_stocks(z0, prof_std, width, mat, plate_mat="steel_dark"):
    """固定托的六个变体（本地版）。杆件用薄片（12 面）而不是带倒角的方料，
    库函数那边一根杆 108 面；托腮、托垫全部保留。"""
    out = {}
    z_max = max(z for (z, _) in prof_std)
    y_lo = min(y for (_, y) in prof_std)
    y_hi = max(y for (_, y) in prof_std)

    def plate(p, w, pad_mat):
        p.add(box((0.0, (y_lo + y_hi) * 0.5, z_max + 0.005),
                  (w + 0.004, y_hi - y_lo + 0.004, 0.014), bevel=0.003, segs=1), pad_mat)

    p = Part("Stock_standard")
    p.add(prism(prof_std, width, axis="x", bevel=0.005, segs=3), mat)
    plate(p, width, plate_mat)
    out["standard"] = p

    def skeleton(name, rod_mat, w):
        q = Part("Stock_" + name)
        for s in (-1.0, 1.0):
            q.add(box((s * 0.011, (y_lo + y_hi) * 0.5 + 0.012, (z0 + z_max) * 0.5),
                      (0.006, 0.012, z_max - z0), bevel=0.0), rod_mat)
        q.add(box((0.0, (y_lo + y_hi) * 0.5, z_max - 0.004), (w, y_hi - y_lo, 0.012),
                  bevel=0.0), rod_mat)
        plate(q, w, "rubber")
        return q

    out["light"] = skeleton("light", "steel", 0.036)
    out["stock_carbon"] = skeleton("stock_carbon", "carbon", 0.034)

    p = Part("Stock_heavy")
    p.add(prism(prof_std, width + 0.006, axis="x", bevel=0.006, segs=3), "polymer")
    p.add(box((0.0, y_hi + 0.004, (z0 + z_max) * 0.5),
              (width * 0.8, 0.012, (z_max - z0) * 0.6), bevel=0.0), "polymer")
    plate(p, width + 0.006, "rubber")
    out["heavy"] = p

    p = Part("Stock_stock_precision")
    p.add(prism(prof_std, width + 0.002, axis="x", bevel=0.005, segs=3), "polymer")
    p.add(box((0.0, y_hi + 0.012, (z0 + z_max) * 0.5 - 0.01),
              (width * 0.75, 0.024, (z_max - z0) * 0.55), bevel=0.0), "polymer")
    plate(p, width + 0.002, "rubber")
    out["stock_precision"] = p

    p = Part("Stock_stock_sniper")
    p.add(prism(prof_std, width + 0.008, axis="x", bevel=0.006, segs=3), "polymer")
    p.add(box((0.0, y_hi + 0.014, (z0 + z_max) * 0.5 - 0.01),
              (width * 0.8, 0.028, (z_max - z0) * 0.6), bevel=0.0), "polymer")
    p.add(box((0.0, y_lo - 0.006, z_max - 0.03), (width * 0.7, 0.016, 0.05),
              bevel=0.0), "steel_dark")
    plate(p, width + 0.008, "rubber")
    out["stock_sniper"] = p
    return out


def _ak_grips(z, y_top):
    """前握把的五个变体（本地版）。手指槽是薄片（12 面），库函数那边
    每条带倒角 108 面；外形和尺寸不变。"""
    out = {}

    def clamp(p, zc, length, mat="steel_dark"):
        # 夹座要沉进护木里（重叠 5mm）。原来只搭 1mm，肉眼能看出前握把是吊在护木下面的。
        p.add(box((0.0, y_top - 0.002, zc), (0.030, 0.014, length), bevel=0.0), mat)
        for s in (-1.0, 1.0):
            _ak_screw(p, (s * 0.0155, y_top - 0.004, zc), r=0.0035, h=0.003)

    p = Part("Grip_vertical")
    clamp(p, z, 0.040)
    prof = [(0.016, 0.0), (0.017, -0.030), (0.015, -0.070), (0.017, -0.078),
            (-0.015, -0.078), (-0.016, -0.060), (-0.014, -0.020), (-0.017, 0.0)]
    p.add(prism([(z + dz, y_top - 0.008 + dy) for (dz, dy) in prof], 0.030, axis="x",
                bevel=0.005, segs=2), "polymer")
    for i in range(4):
        p.add(box((0.0, y_top - 0.030 - 0.011 * i, z - 0.0165), (0.026, 0.004, 0.002),
                  bevel=0.0), "rubber")
    out["vertical"] = p

    p = Part("Grip_angled")
    clamp(p, z - 0.012, 0.070)
    prof = [(0.045, 0.0), (0.040, -0.012), (0.010, -0.040), (-0.030, -0.046),
            (-0.040, -0.036), (-0.038, -0.014), (-0.045, 0.0)]
    p.add(prism([(z + dz, y_top - 0.006 + dy) for (dz, dy) in prof], 0.032, axis="x",
                bevel=0.005, segs=2), "polymer")
    out["angled"] = p

    p = Part("Grip_grip_ergo")
    clamp(p, z, 0.055)
    prof = [(0.026, 0.0), (0.024, -0.022), (0.016, -0.052), (0.006, -0.072),
            (-0.012, -0.074), (-0.022, -0.058), (-0.024, -0.028), (-0.027, 0.0)]
    p.add(prism([(z + dz, y_top - 0.006 + dy) for (dz, dy) in prof], 0.034, axis="x",
                bevel=0.006, segs=2), "polymer")
    for i in range(3):
        p.add(box((0.0, y_top - 0.026 - 0.014 * i, z + 0.020 - 0.003 * i),
                  (0.030, 0.004, 0.002), bevel=0.0), "rubber")
    out["grip_ergo"] = p

    p = Part("Grip_grip_stubby")
    clamp(p, z, 0.036)
    prof = [(0.015, 0.0), (0.016, -0.024), (0.015, -0.046), (0.016, -0.052),
            (-0.014, -0.052), (-0.015, -0.030), (-0.016, 0.0)]
    p.add(prism([(z + dz, y_top - 0.008 + dy) for (dz, dy) in prof], 0.030, axis="x",
                bevel=0.005, segs=2), "polymer")
    out["grip_stubby"] = p

    p = Part("Grip_grip_handstop")
    clamp(p, z - 0.010, 0.045)
    prof = [(0.020, 0.0), (0.016, -0.010), (0.004, -0.026), (-0.012, -0.028),
            (-0.020, -0.018), (-0.022, 0.0)]
    p.add(prism([(z + dz, y_top - 0.006 + dy) for (dz, dy) in prof], 0.028, axis="x",
                bevel=0.004, segs=2), "polymer")
    out["grip_handstop"] = p
    return out



def _ak74_muzzle(name, z0, y, r=0.0112):
    """AK-74 式制退器：后室 + 前室两段，两室侧面各开一对泄压孔，前端是出弹口环。

    不能是一光秃秃一截：从后往前是 螺纹座 -> 后室（侧孔）-> 前室（侧孔）-> 出弹口环，
    侧面能看出两级台阶和四个泄压孔，和实枪的 74 式制退器一个形。
    """
    p = Part("Muzzle_" + name)
    # 整体是**一个**车削出来的空心体（外壁走完再从内孔绕回来）：
    # 螺纹座 -> 后室 -> 台阶 -> 前室 -> 出弹口环。用一根管拼几段会自相交，
    # 后面开侧孔的布尔会把整块几何算废（库函数 cut() 的失败保护会挡下来）。
    prof = [(z0 + dz, rr) for (dz, rr) in
            ((0.015, 0.0132), (0.001, 0.0132), (0.001, 0.0112),
             (-0.022, 0.0112), (-0.022, 0.0128), (-0.054, 0.0128),
             (-0.054, 0.0136), (-0.060, 0.0136), (-0.060, 0.0110),
             (-0.054, 0.0110), (-0.054, 0.0090), (0.001, 0.0066),
             (0.015, 0.0066))]
    p.add(lathe(prof, segs=20, axis="z", origin=(0.0, y), closed=True), "steel")
    # 两室侧面各开一对泄压孔
    cut = Part("cut")
    for zc, depth, height, zsize in ((z0 - 0.011, 0.012, 0.013, 0.014),
                                     (z0 - 0.038, 0.013, 0.016, 0.016)):
        for s in (-1.0, 1.0):
            cut.add(box((s * (r - 0.0008), y, zc), (depth, height, zsize), bevel=0.0),
                   "port")
    p.cut(cut, min_vol=0.5)
    return p, z0 - 0.060


def _ak12_muzzle(name, z0, y, r=0.0108):
    """AK-12 开槽制退器：方形外套 + 三对侧窗 + 前端环形座。

    外径贴着枪管（枪管 18mm 直径，制退器 21.6mm），不能是突然冒出来一个大块。
    """
    p = Part("Muzzle_" + name)
    # 方形外套单独开孔（开完再拼套管，别对互相压住的实体直接做布尔）
    b = Part("body")
    b.add(box((0.0, y, z0 - 0.026), (0.022, 0.020, 0.050), bevel=0.0025, segs=2), "steel")
    cut = Part("cut")
    for i in range(3):
        for s in (-1.0, 1.0):
            cut.add(box((s * 0.0112, y, z0 - 0.012 - 0.014 * i), (0.009, 0.011, 0.007),
                        bevel=0.0), "port")
    b.cut(cut, min_vol=0.5)
    p.merge(b)
    # 套管往后压进枪管 20mm、内径扎进枪管 2.4mm（原来只跟枪管端面共面接触）
    p.add(tube((0.0, y, z0 - 0.016), r, 0.0066, 0.072, axis="z", segs=20), "steel")
    p.add(tube((0.0, y, z0 + 0.002), r + 0.0012, 0.0070, 0.014, axis="z", segs=20),
          "steel_dark")
    return p, z0 - 0.054


def build_ak47():
    """AK-47 第三型：铣削机匣（两侧长条减重槽 + 抛壳窗）、木质护木 + 木质固定枪托、
    裸露的导气管（上护木是圆顶的、只盖住靠枪口那一段，AKM 是整条盖住）、
    30 发钢制弯匣（比 AKM 更弯）、斜切枪口制退器、圆筒护耳准星 + 盖上的后照门。
    机匣上没有侧导轨 —— 这是它跟 AK-74M 最大的区别。"""
    parts = []
    anchors = []
    BY = 0.016
    RAIL_Y = 0.052
    # 整枪总长按 1.02 m 校准：托底 +0.384、原厂斜切制退器末端 -0.636 → 全长 1.020 m。
    # 枪管末端 MUZZLE_Z 往前推 68mm，导气箍/准星/上下护木同步前移（保持实枪比例），
    # Anchor_Muzzle 与各 MuzzleTip_* 都由 MUZZLE_Z 推导，自动跟着枪口末端走。
    MUZZLE_Z = -0.608

    base = Part("Base")

    # ---- 铣削机匣：侧面轮廓带台阶与前后倒角
    recv = Part("recv")
    recv.add(prism([(0.160, 0.038), (0.160, -0.018), (0.118, -0.022),
                    (0.118, -0.026), (-0.050, -0.026), (-0.050, -0.022),
                    (-0.132, -0.022), (-0.146, -0.016), (-0.152, -0.008),
                    (-0.152, 0.016), (-0.146, 0.030), (-0.136, 0.038)],
                   0.052, axis="x", bevel=0.003, segs=3), "steel")
    # 两侧长条减重槽（铣削件的标志，是浅槽不是通孔）
    cut = Part("cut")
    for s in (-1.0, 1.0):
        cut.add(box((s * 0.0262, -0.002, -0.052), (0.010, 0.020, 0.126),
                    bevel=0.0012, segs=1), "steel_dark")
    recv.cut(cut, min_vol=0.6)
    # 抛壳窗：在减重槽上方，两边分开
    cut = Part("cut")
    cut.add(box((0.0255, 0.022, 0.008), (0.012, 0.014, 0.046), bevel=0.0012), "port")
    recv.cut(cut, min_vol=0.6)
    base.merge(recv)

    # ---- 防尘盖：AK-47 是圆弧顶光面（加强筋是 AKM 才有）
    base.add(prism([(-0.023, 0.036), (0.023, 0.036), (0.022, 0.046), (0.013, 0.052),
                    (-0.013, 0.052), (-0.022, 0.046)], 0.276, axis="z", at=0.008,
                   bevel=0.0018, segs=2), "steel")
    # 防尘盖后端铰链座 + 前端插销
    base.add(box((0.0, 0.043, 0.138), (0.028, 0.010, 0.010), bevel=0.0), "steel_dark")
    base.add(box((0.0, 0.050, -0.128), (0.018, 0.006, 0.008), bevel=0.0), "steel_dark")
    # ---- 后照门：底座 + 叶片 + 两侧护耳 + 调节旋钮
    base.add(box((0.0, 0.052, 0.104), (0.030, 0.006, 0.022), bevel=0.0), "steel_dark")
    base.add(box((0.0, 0.057, 0.104), (0.020, 0.010, 0.006), bevel=0.0), "steel")
    for s in (-1.0, 1.0):
        base.add(box((s * 0.009, 0.062, 0.104), (0.004, 0.008, 0.006), bevel=0.0),
                 "steel")
    base.add(cyl((0.0, 0.056, 0.119), 0.0052, 0.010, axis="y", segs=10), "steel_dark")

    # ---- 弹匣井：AK 的斜切前端
    base.add(prism([(0.086, -0.012), (0.086, -0.048), (0.030, -0.048),
                    (-0.012, -0.046), (-0.034, -0.030), (-0.032, -0.012)],
                   0.046, axis="x", bevel=0.002, segs=2), "steel")
    # 弹匣卡笋 + 释放钮
    base.add(box((0.0250, -0.026, 0.082), (0.008, 0.016, 0.014), bevel=0.0012),
             "steel_dark")
    base.add(cyl((0.0272, -0.034, 0.082), 0.0042, 0.006, axis="x", segs=8),
             "steel_dark")

    # ---- 铆钉 + 机匣上棱压线
    for z in (-0.118, -0.068, 0.052, 0.112):
        for s in (-1.0, 1.0):
            _ak_screw(base, (s * 0.0258, 0.008, z), r=0.0028, h=0.0018)
    for s in (-1.0, 1.0):
        base.add(box((s * 0.0258, 0.031, -0.030), (0.0022, 0.006, 0.236), bevel=0.0),
                 "steel_dark")

    # ---- 右侧快慢机 + 拉机柄
    base.add(box((0.0266, 0.006, 0.058), (0.005, 0.014, 0.112), bevel=0.0012),
             "steel_dark")
    base.add(box((0.0274, -0.008, 0.102), (0.006, 0.020, 0.018), bevel=0.0012),
             "steel_dark")
    base.add(cyl((0.0300, 0.030, 0.010), 0.0052, 0.022, axis="x", segs=10),
             "steel_dark")
    base.add(box((0.0428, 0.030, 0.010), (0.012, 0.011, 0.013), bevel=0.0012),
             "steel_dark")

    # ---- 机匣铭牌：底板 + 凸起的亮牌
    base.add(box((0.0265, -0.004, -0.104), (0.0020, 0.013, 0.028), bevel=0.0),
             "steel_dark")
    base.add(box((0.0278, -0.004, -0.104), (0.0022, 0.009, 0.024), bevel=0.0),
             "accent")

    # ---- 扳机组（弧形护圈，真开孔）+ 木质握把
    _ak_trigger_guard(base, 0.012, 0.082, -0.044, -0.086)
    _ak_pistol_grip(base, (0.0, -0.092, 0.116), (0.034, 0.096, 0.046), 22.0,
                    mat="wood", reach=0.032, strip_mat="wood")

    # ---- 木下护木：从弹匣井正前方一直包到导气箍（实枪就是这样一整条木壳，
    #      原来只在 -0.152 以后，导致机匣和木护木之间空一大段，像悬空的粗块）
    hg = Part("hg")
    hg.add(prism([(-0.050, -0.028), (-0.430, -0.028), (-0.438, -0.020),
                  (-0.438, 0.006), (-0.428, 0.013), (-0.050, 0.014)],
                 0.046, axis="x", bevel=0.004, segs=3), "wood")
    cut = Part("cut")
    for z in (-0.366, -0.390, -0.414):
        cut.add(box((0.0, -0.030, z), (0.030, 0.010, 0.013), bevel=0.0), "port")
    hg.cut(cut, min_vol=0.7)
    base.merge(hg)
    # 护木前后钢箍 + 前端固定螺钉
    base.add(box((0.0, -0.005, -0.434), (0.048, 0.044, 0.012), bevel=0.0012, segs=1),
             "steel")
    base.add(box((0.0, -0.005, -0.052), (0.050, 0.046, 0.012), bevel=0.0012, segs=1),
             "steel")
    _ak_screw(base, (0.0, -0.028, -0.434), r=0.0036, h=0.003, axis="y",
              mat="steel_dark")

    # ---- 上护木：圆顶截面，只盖住靠枪口那一段（后半段导气管裸露）
    base.add(prism([(-0.021, 0.026), (-0.021, 0.032), (-0.0195, 0.039),
                    (-0.0155, 0.0455), (-0.0100, 0.0495), (-0.0035, 0.0512),
                    (0.0035, 0.0512), (0.0100, 0.0495), (0.0155, 0.0455),
                    (0.0195, 0.039), (0.021, 0.032), (0.021, 0.026)],
                   0.156, axis="z", at=-0.400, bevel=0.0015, segs=2), "wood")
    for i in range(3):
        base.add(box((0.0, 0.0508, -0.336 - 0.040 * i), (0.026, 0.003, 0.007),
                     bevel=0.0), "wood")
    # 裸露的导气管：后端插进机匣，前端顶到导气箍
    base.add(cyl((0.0, 0.0400, -0.3105), 0.0082, 0.323, axis="z", segs=20), "steel")

    # ---- 导气箍 + 圆筒护耳准星（AK-47 的圆罩，不是 74 的两片护耳）
    base.add(prism([(-0.472, -0.012), (-0.500, -0.012), (-0.500, 0.030),
                    (-0.488, 0.044), (-0.472, 0.044)],
                   0.036, axis="x", bevel=0.002, segs=2), "steel")
    base.add(box((0.0, 0.046, -0.486), (0.012, 0.010, 0.012), bevel=0.0), "steel")
    base.add(tube((0.0, 0.054, -0.486), 0.0092, 0.0052, 0.011, axis="z", segs=20),
             "steel")
    base.add(cyl((0.0, 0.054, -0.486), 0.0050, 0.018, axis="z", segs=10), "steel_dark")
    for s in (-1.0, 1.0):
        _ak_screw(base, (s * 0.0152, 0.020, -0.486), r=0.0026, h=0.0016)

    # ---- 枪管：机匣段粗，导气箍前收细
    barrel = [(-0.150, 0.0122), (-0.150, 0.0132), (-0.472, 0.0132),
              (-0.472, 0.0104), (-0.486, 0.0100), (-0.588, 0.0100),
              (-0.594, 0.0094), (MUZZLE_Z, 0.0094), (MUZZLE_Z, 0.0046),
              (MUZZLE_Z + 0.028, 0.0046)]
    base.add(lathe(barrel, segs=28, axis="z", origin=(0.0, BY), cap_end=False), "steel")

    # ---- 托座 + 背带环
    base.add(prism([(0.148, 0.036), (0.172, 0.030), (0.172, -0.022), (0.148, -0.026)],
                   0.046, axis="x", bevel=0.002, segs=2), "steel")
    base.add(tube((-0.0262, -0.004, -0.400), 0.0072, 0.0044, 0.003, axis="x",
                  segs=14), "steel")
    # 后背带环（机匣左后）
    base.add(tube((-0.0252, -0.014, 0.120), 0.0078, 0.0050, 0.003, axis="x",
                  segs=16), "steel")
    # 枪口螺纹座
    base.add(tube((0.0, BY, MUZZLE_Z + 0.010), 0.0104, 0.0070, 0.020, axis="z",
                  segs=20), "steel_dark")
    parts.append(base)

    # ---- 30 发钢制弯匣：比 AKM 更弯（匣口沉到机匣底面以下，才算插进弹匣井）
    mag_top = (0.0, -0.038, 0.012)
    for name, h, ribs, curve in (("standard", 0.152, 5, 26.0), ("quick", 0.108, 3, 22.0),
                                 ("extended", 0.190, 6, 30.0)):
        m = Part("Mag_" + name)
        _ak_mag_curve(m, mag_top, (0.038, h, 0.064), 8.0, curve=curve, mat="steel",
                      plate_mat="steel_dark", ribs=ribs, rib_mat="steel")
        parts.append(m)
    for name, radius, width in (("drum_45", 0.045, 0.048), ("drum_60", 0.060, 0.058)):
        m = Part("Mag_" + name)
        _ak_mag_drum(m, mag_top, radius, width, tower_h=0.050, tower_d=0.056,
                     mat="steel", plate_mat="steel_dark", axis="z")
        parts.append(m)

    # ---- 枪口装置（原厂是 AK-47 的斜切制退器）
    for key, (p, tip) in _ak_muzzles(MUZZLE_Z, BY, barrel_r=0.0094,
                                     none_style="slant").items():
        parts.append(p)
        anchors.append(Anchor("MuzzleTip_" + key, (0.0, BY, tip)))

    # ---- 木质固定枪托
    ak47_stock = [(0.156, 0.038), (0.156, -0.028), (0.236, -0.034), (0.348, -0.052),
                  (0.372, -0.052), (0.372, 0.032), (0.334, 0.042), (0.204, 0.040)]
    for key, p in _ak_stocks(0.156, ak47_stock, 0.042, "wood").items():
        parts.append(p)

    # ---- 前握把
    for key, p in _ak_grips(-0.258, -0.028).items():
        parts.append(p)

    anchors.append(Anchor("Anchor_Muzzle", (0.0, BY, MUZZLE_Z - 0.028)))
    anchors.append(Anchor("Anchor_GripRear", (0.0, -0.09, 0.10)))
    anchors.append(Anchor("Anchor_GripFront", (0.0, -0.05, -0.258)))
    anchors.append(Anchor("Anchor_Optic", (0.0, RAIL_Y + 0.0072, -0.10)))
    return parts, anchors


def build_ak74m():
    """AK-74M：冲压机匣（没有铣削减重槽，靠铆钉拼）、黑色聚合物护木 + 侧折叠枪托
    （折叠态、贴在机匣右侧）、机匣左侧燕尾光学导轨、顶部皮卡汀尼、
    5.45 弯匣（更窄更弯）、74 式长条制退器、两片护耳的 74 式准星。"""
    parts = []
    anchors = []
    BY = 0.016
    RAIL_Y = 0.052
    MUZZLE_Z = -0.540

    base = Part("Base")

    # ---- 冲压机匣：比 AK-47 薄、顶面平直，侧面是压筋不是铣槽
    recv = Part("recv")
    recv.add(prism([(0.158, 0.037), (0.158, -0.016), (0.116, -0.020),
                    (0.116, -0.024), (-0.048, -0.024), (-0.048, -0.020),
                    (-0.130, -0.020), (-0.144, -0.014), (-0.150, -0.006),
                    (-0.150, 0.016), (-0.144, 0.028), (-0.132, 0.037)],
                   0.050, axis="x", bevel=0.0025, segs=3), "steel")
    # 抛壳窗
    cut = Part("cut")
    cut.add(box((0.0245, 0.021, 0.008), (0.012, 0.016, 0.046), bevel=0.0012), "port")
    recv.cut(cut, min_vol=0.6)
    base.merge(recv)

    # ---- 平顶防尘盖（74 是平顶，没有加强筋）
    base.add(prism([(-0.022, 0.035), (0.022, 0.035), (0.021, 0.045), (0.012, 0.052),
                    (-0.012, 0.052), (-0.021, 0.045)], 0.282, axis="z", at=0.008,
                   bevel=0.0015, segs=2), "steel")
    base.add(box((0.0, 0.043, 0.138), (0.026, 0.010, 0.010), bevel=0.0), "steel_dark")
    # 74 式后照门：坐在机匣尾部的燕尾导轨上（导轨顶面 y=0.058）
    base.add(box((0.0, 0.058, 0.106), (0.026, 0.008, 0.020), bevel=0.0), "steel_dark")
    base.add(box((0.0, 0.064, 0.106), (0.016, 0.008, 0.006), bevel=0.0), "steel")
    for s in (-1.0, 1.0):
        base.add(box((s * 0.009, 0.066, 0.104), (0.004, 0.008, 0.006), bevel=0.0),
                 "steel")
    base.add(cyl((0.0, 0.062, 0.118), 0.0052, 0.010, axis="y", segs=10), "steel_dark")

    # ---- 弹匣井
    base.add(prism([(0.084, -0.012), (0.084, -0.046), (0.028, -0.046),
                    (-0.012, -0.044), (-0.032, -0.030), (-0.030, -0.012)],
                   0.046, axis="x", bevel=0.002, segs=2), "steel")
    base.add(box((0.0250, -0.026, 0.080), (0.008, 0.016, 0.014), bevel=0.0012),
             "steel_dark")
    base.add(cyl((0.0272, -0.034, 0.080), 0.0042, 0.006, axis="x", segs=8),
             "steel_dark")

    # ---- 铆钉：冲压件靠这些铆钉拼装
    for z in (-0.120, -0.060, 0.050, 0.120):
        for s in (-1.0, 1.0):
            _ak_screw(base, (s * 0.0254, 0.010, z), r=0.0028, h=0.0018)
    for s in (-1.0, 1.0):
        base.add(box((s * 0.0254, 0.031, -0.030), (0.0022, 0.006, 0.226), bevel=0.0),
                 "steel_dark")

    # ---- 机匣左侧燕尾光学导轨（74M 的标志）
    _ak_side_rail(base, -0.002, 0.122, -1.0)

    # ---- 右侧快慢机 + 拉机柄
    base.add(box((0.0262, 0.004, 0.055), (0.005, 0.014, 0.120), bevel=0.0012),
             "steel_dark")
    base.add(box((0.0270, -0.006, 0.116), (0.006, 0.022, 0.020), bevel=0.0012),
             "steel_dark")
    base.add(cyl((0.0300, 0.030, 0.010), 0.0055, 0.022, axis="x", segs=10),
             "steel_dark")
    base.add(box((0.0430, 0.030, 0.010), (0.012, 0.011, 0.013), bevel=0.0012),
             "steel_dark")
    # 左侧空仓挂机
    base.add(box((-0.0262, -0.020, 0.052), (0.006, 0.010, 0.022), bevel=0.0012),
             "steel_dark")
    base.add(cyl((-0.0262, -0.030, 0.018), 0.0055, 0.006, axis="x", segs=8),
             "steel_dark")

    # ---- 扳机组（弧形护圈）+ 黑色聚合物握把
    _ak_trigger_guard(base, 0.012, 0.082, -0.044, -0.086)
    _ak_pistol_grip(base, (0.0, -0.088, 0.116), (0.034, 0.094, 0.046), 18.0,
                    mat="polymer", reach=0.036)

    # ---- 顶部导轨：实枪是"机匣尾部燕尾导轨（后照门装在上面）+ 防尘盖上的短导轨"，
    #      不是从前到后一条全长导轨。短导轨正好压在 Anchor_Optic(z=-0.05) 下方。
    _ak_top_dovetail(base, 0.018, 0.146, RAIL_Y)
    _ak_rail(base, -0.100, -0.020, RAIL_Y)

    # ---- 下护木：聚合物，侧面散热孔（真开孔）+ 底部横向加强筋
    hg = Part("hgbody")
    hg.add(prism([(-0.140, -0.026), (-0.378, -0.026), (-0.384, -0.018),
                  (-0.384, 0.008), (-0.374, 0.014), (-0.140, 0.014)],
                 0.044, axis="x", bevel=0.004, segs=3), "polymer")
    slots = Part("slots")
    for i in range(3):
        for s in (-1.0, 1.0):
            slots.add(box((s * 0.0225, -0.002, -0.204 - 0.052 * i),
                          (0.008, 0.013, 0.026), bevel=0.0), "port")
    hg.cut(slots, min_vol=0.6)
    base.merge(hg)
    for i in range(5):
        base.add(box((0.0, -0.006, -0.182 - 0.043 * i), (0.046, 0.040, 0.007),
                     bevel=0.0012, segs=1), "polymer")

    # ---- 上护木：聚合物圆顶，把导气管整条罩住
    base.add(prism([(-0.021, 0.026), (-0.021, 0.032), (-0.0195, 0.039),
                    (-0.0155, 0.0455), (-0.0100, 0.0495), (-0.0035, 0.0512),
                    (0.0035, 0.0512), (0.0100, 0.0495), (0.0155, 0.0455),
                    (0.0195, 0.039), (0.021, 0.032), (0.021, 0.026)],
                   0.275, axis="z", at=-0.2775, bevel=0.0015, segs=2), "polymer")
    # 上护木顶面的横向防滑棱
    for i in range(6):
        base.add(box((0.0, 0.0508, -0.180 - 0.040 * i), (0.026, 0.003, 0.007),
                     bevel=0.0), "polymer")
    for i in range(2):
        base.add(box((0.0, 0.032, -0.212 - 0.058 * i), (0.042, 0.006, 0.008),
                     bevel=0.0), "polymer")
    # 护木前后箍
    base.add(box((0.0, -0.004, -0.380), (0.046, 0.044, 0.012), bevel=0.0012, segs=1),
             "steel")
    base.add(box((0.0, -0.004, -0.146), (0.048, 0.046, 0.012), bevel=0.0012, segs=1),
             "steel")

    # ---- 导气箍 + 74 式准星（两片护耳）
    base.add(prism([(-0.404, -0.012), (-0.436, -0.012), (-0.436, 0.030),
                    (-0.424, 0.046), (-0.404, 0.046)],
                   0.034, axis="x", bevel=0.002, segs=2), "steel")
    base.add(box((0.0, 0.046, -0.428), (0.012, 0.012, 0.014), bevel=0.0), "steel")
    for s in (-1.0, 1.0):
        base.add(box((s * 0.0092, 0.052, -0.428), (0.004, 0.020, 0.012), bevel=0.0),
                 "steel")
    base.add(box((0.0, 0.046, -0.428), (0.024, 0.006, 0.012), bevel=0.0), "steel")
    base.add(box((0.0, 0.058, -0.428), (0.004, 0.014, 0.005), bevel=0.0), "steel_dark")

    # ---- 枪管：5.45 细膛
    barrel = [(-0.150, 0.0112), (-0.150, 0.0120), (-0.404, 0.0120),
              (-0.404, 0.0096), (-0.418, 0.0092), (-0.520, 0.0092),
              (-0.526, 0.0088), (MUZZLE_Z, 0.0088), (MUZZLE_Z, 0.0042),
              (MUZZLE_Z + 0.026, 0.0042)]
    base.add(lathe(barrel, segs=28, axis="z", origin=(0.0, BY), cap_end=False), "steel")

    # ---- 托座 + 背带环
    base.add(prism([(0.146, 0.035), (0.170, 0.028), (0.170, -0.022), (0.146, -0.026)],
                   0.046, axis="x", bevel=0.002, segs=2), "steel")
    base.add(tube((-0.0262, -0.006, -0.356), 0.0070, 0.0042, 0.003, axis="x",
                  segs=14), "steel")
    base.add(tube((-0.0252, -0.014, 0.120), 0.0078, 0.0050, 0.003, axis="x",
                  segs=16), "steel")
    parts.append(base)

    # ---- 5.45 弯匣：更窄、弯得更狠（匣口沉到机匣底面以下，才算插进弹匣井）
    mag_top = (0.0, -0.038, 0.012)
    for name, h, ribs, curve in (("standard", 0.146, 4, 20.0), ("quick", 0.110, 3, 17.0),
                                 ("extended", 0.180, 5, 24.0)):
        m = Part("Mag_" + name)
        _ak_mag_curve(m, mag_top, (0.034, h, 0.058), 10.0, curve=curve, mat="polymer",
                      plate_mat="polymer", ribs=ribs, rib_mat="steel_dark")
        parts.append(m)
    for name, radius, width in (("drum_45", 0.045, 0.048), ("drum_60", 0.060, 0.058)):
        m = Part("Mag_" + name)
        _ak_mag_drum(m, mag_top, radius, width, tower_h=0.048, tower_d=0.054,
                     mat="polymer", plate_mat="steel_dark", axis="z")
        parts.append(m)

    # ---- 枪口：74 式长条制退器
    muzzles = _ak_muzzles(MUZZLE_Z, BY, barrel_r=0.0088, none_style="thread")
    _release(muzzles["none"][0])
    muzzles["none"] = _ak74_muzzle("none", MUZZLE_Z, BY, r=0.0112)
    for key, (p, tip) in muzzles.items():
        parts.append(p)
        anchors.append(Anchor("MuzzleTip_" + key, (0.0, BY, tip)))

    # ---- 枪托：黑色聚合物侧折叠托（折叠态，贴在机匣右侧）
    ak74m_prof = [(0.158, 0.032), (0.158, -0.026), (0.244, -0.034), (0.352, -0.058),
                  (0.380, -0.058), (0.380, 0.024), (0.338, 0.036), (0.202, 0.036)]
    stocks = _ak_stocks(0.158, ak74m_prof, 0.040, "polymer")
    _release(stocks["standard"])
    fold = Part("Stock_standard")
    # 铰链座：贴在机匣右侧后端
    fold.add(box((0.030, 0.004, 0.148), (0.018, 0.050, 0.032), bevel=0.0012, segs=1),
             "steel_dark")
    fold.add(cyl((0.034, 0.004, 0.148), 0.0078, 0.052, axis="y", segs=14), "steel")
    # 折叠下来的托身：贴住机匣右侧，从铰链往前伸
    fold.add(box((0.029, -0.002, 0.020), (0.014, 0.026, 0.234), bevel=0.0012, segs=1),
             "polymer")
    fold.add(box((0.029, -0.018, 0.012), (0.014, 0.014, 0.196), bevel=0.0012, segs=1),
             "polymer")
    # 托垫（竖着挡在前面）+ 底板 + 折叠弹簧片
    fold.add(box((0.029, 0.004, -0.100), (0.015, 0.070, 0.016), bevel=0.0012, segs=1),
             "rubber")
    fold.add(box((0.029, 0.004, -0.080), (0.015, 0.052, 0.012), bevel=0.0),
             "steel_dark")
    fold.add(box((0.038, 0.004, 0.140), (0.003, 0.030, 0.044), bevel=0.0),
             "steel_dark")
    stocks["standard"] = fold
    for key, p in stocks.items():
        parts.append(p)

    # ---- 前握把
    for key, p in _ak_grips(-0.268, -0.026).items():
        parts.append(p)

    anchors.append(Anchor("Anchor_Muzzle", (0.0, BY, MUZZLE_Z - 0.060)))
    anchors.append(Anchor("Anchor_GripRear", (0.0, -0.09, 0.10)))
    anchors.append(Anchor("Anchor_GripFront", (0.0, -0.04, -0.268)))
    anchors.append(Anchor("Anchor_Optic", (0.0, RAIL_Y + 0.0072, -0.05)))
    return parts, anchors


def build_ak12():
    """AK-12：现代化方形机匣（上下分体、棱角分明）、两段式全长顶部皮卡汀尼
    （中间留机械照门缺口）、左右两条侧导轨、聚合物护木（侧面散热槽 +
    底部配件导轨 + 防滑棱）、缓冲管式伸缩枪托（托腮 + 橡胶托垫）、
    人体工学握把、开槽制退器、双侧快慢机。"""
    parts = []
    anchors = []
    BY = 0.016
    RAIL_Y = 0.052
    MUZZLE_Z = -0.600      # AK-12 枪管略长

    base = Part("Base")

    # ---- 现代方形机匣 + 抛壳窗
    recv = Part("recv")
    recv.add(prism([(0.160, 0.040), (0.160, -0.012), (0.120, -0.020),
                    (0.120, -0.030), (-0.060, -0.030), (-0.060, -0.022),
                    (-0.148, -0.022), (-0.158, -0.014), (-0.160, -0.004),
                    (-0.160, 0.026), (-0.150, 0.038), (-0.142, 0.040)],
                   0.050, axis="x", bevel=0.003, segs=3), "steel")
    cut = Part("cut")
    cut.add(box((0.0245, 0.024, 0.006), (0.012, 0.018, 0.052), bevel=0.0012), "port")
    recv.cut(cut, min_vol=0.6)
    # 前段抛壳口
    cut = Part("cut")
    cut.add(box((0.0245, 0.020, -0.104), (0.012, 0.014, 0.030), bevel=0.0012), "port")
    recv.cut(cut, min_vol=0.7)
    base.merge(recv)

    # ---- 方形防尘盖
    base.add(prism([(-0.024, 0.038), (0.024, 0.038), (0.024, 0.052), (-0.024, 0.052)],
                   0.300, axis="z", at=0.006, bevel=0.002, segs=2), "steel")
    base.add(box((0.0, 0.046, 0.146), (0.030, 0.008, 0.010), bevel=0.0), "steel_dark")
    # 机匣两侧的加强棱
    for s in (-1.0, 1.0):
        base.add(box((s * 0.0252, 0.030, -0.020), (0.0022, 0.006, 0.230), bevel=0.0),
                 "steel_dark")

    # ---- 导轨底板：机匣段 + 护木段连成一条，中间留照门缺口
    base.add(box((0.0, 0.044, -0.108), (0.030, 0.008, 0.516), bevel=0.0), "steel_dark")
    _ak_rail(base, 0.150, 0.022, RAIL_Y)
    _ak_rail(base, -0.032, -0.330, RAIL_Y)
    # ---- 缺口里的机械照门
    base.add(box((0.0, 0.052, -0.004), (0.034, 0.010, 0.026), bevel=0.0012, segs=1),
             "steel_dark")
    for s in (-1.0, 1.0):
        base.add(box((s * 0.011, 0.058, -0.004), (0.006, 0.016, 0.010), bevel=0.0),
                 "steel_dark")

    # ---- 左右两条侧导轨（AK-12 的特征）
    _ak_side_rail(base, -0.100, 0.090, -1.0)
    _ak_side_rail(base, -0.100, 0.090, 1.0)

    # ---- 弹匣井
    base.add(prism([(-0.032, -0.024), (0.084, -0.024), (0.084, -0.054),
                    (-0.032, -0.054)], 0.048, axis="x", bevel=0.0025, segs=2), "steel")
    base.add(box((0.0252, -0.030, 0.082), (0.008, 0.016, 0.014), bevel=0.0012),
             "steel_dark")
    base.add(cyl((0.0274, -0.038, 0.082), 0.0042, 0.006, axis="x", segs=8),
             "steel_dark")

    # ---- 销钉
    for z in (-0.110, 0.060):
        for s in (-1.0, 1.0):
            _ak_screw(base, (s * 0.0264, 0.006, z), r=0.0028, h=0.0018)

    # ---- 双侧快慢机
    for s in (-1.0, 1.0):
        base.add(box((s * 0.0272, 0.004, 0.058), (0.005, 0.016, 0.104), bevel=0.0),
                 "steel_dark")
        base.add(box((s * 0.0276, -0.006, 0.112), (0.006, 0.024, 0.020), bevel=0.0),
                 "steel_dark")
    # ---- 右侧拉机柄 + 拉机柄导槽
    base.add(cyl((0.032, 0.032, 0.010), 0.0060, 0.024, axis="x", segs=10),
             "steel_dark")
    base.add(box((0.048, 0.032, 0.010), (0.014, 0.012, 0.014), bevel=0.0012, segs=1),
             "steel_dark")
    base.add(box((0.0256, 0.032, 0.010), (0.0022, 0.010, 0.062), bevel=0.0),
             "steel_dark")

    # ---- 扳机组（弧形护圈）+ 人体工学握把
    _ak_trigger_guard(base, 0.014, 0.086, -0.046, -0.088)
    _ak_pistol_grip(base, (0.0, -0.092, 0.120), (0.036, 0.100, 0.048), 26.0,
                    mat="polymer", reach=0.038, grooves=4)
    base.add(box((0.0, -0.074, 0.126), (0.036, 0.016, 0.022), bevel=0.0012, segs=1),
             "polymer")

    # ---- 护木：聚合物一体式，侧面散热槽（真开孔）
    hg = Part("hgbody")
    hg.add(prism([(-0.140, -0.028), (-0.376, -0.028), (-0.382, -0.020),
                  (-0.382, 0.030), (-0.368, 0.043), (-0.140, 0.043)],
                 0.046, axis="x", bevel=0.004, segs=3), "polymer")
    slots = Part("slots")
    for i in range(4):
        for s in (-1.0, 1.0):
            slots.add(box((s * 0.0235, 0.004, -0.188 - 0.048 * i),
                          (0.007, 0.018, 0.032), bevel=0.0), "port")
    hg.cut(slots, min_vol=0.6)
    base.merge(hg)
    # ---- 防滑纹：两侧横向细棱
    for i in range(4):
        for s in (-1.0, 1.0):
            base.add(box((s * 0.0244, -0.006, -0.172 - 0.046 * i),
                         (0.005, 0.030, 0.014), bevel=0.0), "polymer")
    # ---- 底部前握把接口：短导轨板 + 三道横向槽
    base.add(box((0.0, -0.030, -0.235), (0.030, 0.008, 0.090), bevel=0.0), "steel_dark")
    for i in range(3):
        base.add(box((0.0, -0.034, -0.205 - 0.028 * i), (0.034, 0.006, 0.010),
                     bevel=0.0), "steel_dark")

    # ---- 导气箍 / 折叠前准星
    base.add(prism([(-0.404, -0.012), (-0.436, -0.012), (-0.436, 0.030),
                    (-0.424, 0.046), (-0.404, 0.046)],
                   0.038, axis="x", bevel=0.002, segs=2), "steel")
    base.add(box((0.0, 0.050, -0.406), (0.020, 0.014, 0.024), bevel=0.0012, segs=1),
             "steel_dark")
    base.add(box((0.0, 0.061, -0.406), (0.004, 0.012, 0.006), bevel=0.0), "steel_dark")

    # ---- 枪管
    barrel = [(-0.150, 0.0112), (-0.150, 0.0120), (-0.404, 0.0120),
              (-0.404, 0.0098), (-0.418, 0.0094), (-0.560, 0.0094),
              (-0.566, 0.0090), (MUZZLE_Z, 0.0090), (MUZZLE_Z, 0.0044),
              (MUZZLE_Z + 0.030, 0.0044)]
    base.add(lathe(barrel, segs=28, axis="z", origin=(0.0, BY), cap_end=False), "steel")

    # ---- 托座 / 背带环
    base.add(box((0.0, 0.010, 0.162), (0.046, 0.054, 0.018), bevel=0.0012, segs=1),
             "steel")
    base.add(tube((-0.026, -0.004, -0.330), 0.0070, 0.0042, 0.003, axis="x",
                  segs=14), "steel")
    base.add(tube((-0.0252, -0.014, 0.120), 0.0078, 0.0050, 0.003, axis="x",
                  segs=16), "steel")
    parts.append(base)

    # ---- 30 发聚合物弹匣（匣口沉到机匣底面以下，才算插进弹匣井）
    mag_top = (0.0, -0.042, 0.012)
    for name, h, ribs, curve in (("standard", 0.156, 4, 20.0), ("quick", 0.116, 3, 17.0),
                                 ("extended", 0.192, 5, 24.0)):
        m = Part("Mag_" + name)
        _ak_mag_curve(m, mag_top, (0.038, h, 0.062), 9.0, curve=curve, mat="polymer",
                      plate_mat="polymer", ribs=ribs, rib_mat="polymer")
        parts.append(m)
    for name, radius, width in (("drum_45", 0.045, 0.048), ("drum_60", 0.060, 0.058)):
        m = Part("Mag_" + name)
        _ak_mag_drum(m, mag_top, radius, width, tower_h=0.050, tower_d=0.056,
                     mat="polymer", plate_mat="steel_dark", axis="z")
        parts.append(m)

    # ---- 枪口：开槽制退器
    muzzles = _ak_muzzles(MUZZLE_Z, BY, barrel_r=0.0090, none_style="thread")
    _release(muzzles["none"][0])
    muzzles["none"] = _ak12_muzzle("none", MUZZLE_Z, BY, r=0.0108)
    for key, (p, tip) in muzzles.items():
        parts.append(p)
        anchors.append(Anchor("MuzzleTip_" + key, (0.0, BY, tip)))

    # ---- 枪托：伸缩聚合物托（缓冲管 + 抱箍 + 滑动托身 + 托腮 + 托垫）
    ak12_prof = [(0.158, 0.033), (0.158, -0.028), (0.250, -0.036), (0.330, -0.042),
                 (0.392, -0.042), (0.392, 0.028), (0.330, 0.032), (0.230, 0.034)]
    stocks = _ak_stocks(0.158, ak12_prof, 0.040, "polymer")
    _release(stocks["standard"])
    tel = Part("Stock_standard")
    # 缓冲管：从机匣后端一直伸到托身里
    tel.add(cyl((0.0, 0.010, 0.228), 0.0145, 0.172, axis="z", segs=20), "steel_dark")
    # 管与机匣之间的抱箍
    tel.add(tube((0.0, 0.010, 0.172), 0.0185, 0.0140, 0.020, axis="z", segs=20), "steel")
    # 托身前端套在缓冲管上
    # 托身前端套在缓冲管上的滑座：要跟机匣托座搭上，中间不能空一段
    tel.add(box((0.0, 0.008, 0.192), (0.040, 0.040, 0.048), bevel=0.0025, segs=2),
             "polymer")
    body = [(0.212, 0.030), (0.212, -0.034), (0.288, -0.040), (0.398, -0.044),
            (0.398, 0.032), (0.320, 0.036), (0.240, 0.034)]
    tel.add(prism(body, 0.040, axis="x", bevel=0.005, segs=3), "polymer")
    # 托身与缓冲管之间的钩形连接 + 快拆杆
    tel.add(box((0.0, -0.028, 0.216), (0.030, 0.024, 0.032), bevel=0.0012, segs=1),
             "polymer")
    tel.add(cyl((0.0, -0.030, 0.198), 0.0078, 0.016, axis="z", segs=12), "steel_dark")
    # 可调托腮（带防滑齿）
    tel.add(box((0.0, 0.040, 0.320), (0.034, 0.022, 0.116), bevel=0.0012, segs=1),
             "polymer")
    tel.add(box((0.0, 0.027, 0.320), (0.038, 0.008, 0.120), bevel=0.0), "steel_dark")
    for i in range(4):
        tel.add(box((0.0, 0.0515, 0.278 + 0.028 * i), (0.026, 0.003, 0.008),
                    bevel=0.0), "polymer")
    # 橡胶托垫
    tel.add(box((0.0, -0.006, 0.404), (0.040, 0.080, 0.014), bevel=0.0012, segs=1),
             "rubber")
    # 托底调节按钮 + 背带环
    tel.add(box((0.0, -0.042, 0.276), (0.016, 0.012, 0.052), bevel=0.0012, segs=1),
             "steel_dark")
    tel.add(tube((0.0, 0.006, 0.390), 0.0070, 0.0042, 0.003, axis="x", segs=14),
             "steel")
    stocks["standard"] = tel
    for key, p in stocks.items():
        parts.append(p)

    # ---- 前握把
    for key, p in _ak_grips(-0.222, -0.028).items():
        parts.append(p)

    anchors.append(Anchor("Anchor_Muzzle", (0.0, BY, MUZZLE_Z - 0.054)))
    anchors.append(Anchor("Anchor_GripRear", (0.0, -0.09, 0.10)))
    anchors.append(Anchor("Anchor_GripFront", (0.0, -0.04, -0.222)))
    anchors.append(Anchor("Anchor_Optic", (0.0, RAIL_Y + 0.0072, -0.10)))
    return parts, anchors


# ================================================================ 导出
BUILDERS = {
    "ak74": build_ak74,
    "rpk": build_rpk,
    "svd": build_svd,
    "m249": build_m249,
    "m24": build_m24,
    "m40a5": build_m40a5,
    "ak47": build_ak47,
    "ak74m": build_ak74m,
    "ak12": build_ak12,
}

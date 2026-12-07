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
                         mag_drum, mag_stick, prism, tube)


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


# ================================================================ 导出
BUILDERS = {
    "ak74": build_ak74,
    "rpk": build_rpk,
    "svd": build_svd,
    "m249": build_m249,
    "m24": build_m24,
    "m40a5": build_m40a5,
}

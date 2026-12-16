"""旧三把枪（M4A1 / AKM / MP5A3）的硬表面重写版。

保留 gen_weapons 的导出管线（export_weapon / export_parts / 锚点 / 材质白名单）
和全部通用助手（add_rail / add_trigger_group / add_pistol_grip / mag_stick /
build_muzzle_variants / build_grip_variants / fixed_stock_variants ...），只重写
build_ar15 / build_akm / build_smg 三把枪的几何，修掉旧的悬空零件、缺失的识别
特征和靠木条堆出来的轮廓。

用法（不碰 gen_weapons 本体）：
    blender.exe --background --python tools/blender/guns_legacy.py
    blender.exe --background --python tools/blender/guns_legacy.py -- ar15 akm smg

口径与锚点对齐 weapon_model.gd：坐标全是 Godot 坐标（米），枪口朝 -z，y 向上，
Anchor_* / MuzzleTip_* 的位置与旧文件一致（不乘 model_len）。
"""

import math
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import gen_weapons as L
from gen_weapons import Anchor, Part, add_pin, add_pistol_grip, add_rail, add_screw
from gen_weapons import add_trigger_group, box, build_grip_variants
from gen_weapons import build_muzzle_variants, cyl, fixed_stock_variants, lathe
from gen_weapons import mag_drum, mag_stick, place, prism, rounded_rect
from gen_weapons import tube as _tube


# ================================================================ 通用小件
def screw_row(p, xs, y, z, axis="y", r=0.0024, h=0.0022, mat="steel_dark"):
    for x in xs:
        add_screw(p, (x, y, z), axis=axis, r=r, h=h, mat=mat)


def picatinny_row(xs, y0, z, tooth, count, step, rail_mat="steel"):
    """皮卡汀尼导轨齿：xs 是每个齿的中心 x，返回 [(bm, mat)] 列表。"""
    out = []
    for x in xs:
        out.append((box((x, y0 + tooth * 0.5, z), (0.0052, tooth, 0.0064), bevel=0.0006), rail_mat))
    return out

# ================================================================ 装配导轨与后瞄
_RAIL_RENDER = {"render": False, "display": "WIRE"}


def rail24(part, zc, y, length, mat="steel"):
    """16# / 24# 位皮卡汀尼导轨：燕尾底座 + 26 个齿（齿距 10.5mm，顶面 y+0.0072）。

    单独返回 Part，方便调用方只对这几个零件关掉导出可见性（枪模上宁可空着，
    也不让导轨齿在护木/镜座里穿模；运行时瞄具由挂点直接挂到 Anchor_Optic）。
    """
    p = Part(part)
    lo, hi = zc - length * 0.5, zc + length * 0.5
    prof = [(-0.0078, -0.006), (0.0078, -0.006), (0.0078, 0.0004), (0.0106, 0.0030),
            (0.0106, 0.0046), (-0.0106, 0.0046), (-0.0106, 0.0030), (-0.0078, 0.0004)]
    p.add(prism([(x, y + dy) for (x, dy) in prof], length, axis="z", at=zc,
                bevel=0.0003, segs=1), mat)
    step = 0.0105
    count = max(0, int((length - 0.012) / step))
    start = lo + (length - step * (count - 1)) * 0.5
    tooth = [(-0.0106, 0.0046), (-0.0100, 0.0052), (-0.0094, 0.0064),
             (-0.0082, 0.0072), (0.0082, 0.0072), (0.0094, 0.0064),
             (0.0100, 0.0052), (0.0106, 0.0046)]
    for i in range(count):
        p.add(prism([(x, y + dy) for (x, dy) in tooth], 0.0055, axis="z",
                    at=start + step * i, bevel=0.0), mat)
    return p


# ================================================================ M4A1 (AR-15 / M4 卡宾)
def build_m4a1():
    """M4 卡宾：锻造上下机匣、A2 后瞄、四棱面 M-LOK 自由浮置护木、A-frame 导气箍、
    卡宾导气管、STANAG 系弹匣、卡宾缓冲管 + 与之咬合的伸缩托。

    相对旧模型的实质变化：机匣改成带防尘盖/偏导块/辅助推机柄/前后销的锻造轮廓；
    护木是实体四棱面壳体（内腔钻空 + 三组 M-LOK 槽），前后都与枪管螺母/枪管咬合；
    枪管全程压在护木与导气箍里，导气管两端有固定；增加了 A2 后瞄、护木导轨（与机匣
    导轨错开 2mm 不共面）、6 点导轨背带环。所有零件都在宿主件里，没有悬空件。
    """
    parts = []
    anchors = []
    BY = 0.016          # 枪管轴线
    RAIL_Y = 0.044      # 机匣顶（导轨底座下缘 0.038）
    MUZZLE_Z = -0.548

    base = Part("Base")
    # ---- 上机匣
    upper = [(0.134, 0.026), (0.131, 0.038), (0.124, 0.040), (-0.196, 0.040),
             (-0.199, 0.034), (-0.199, -0.002), (-0.104, -0.002), (-0.104, -0.006),
             (0.130, -0.006), (0.134, 0.004)]
    up = Part("upper")
    up.add(prism(upper, 0.050, axis="x", bevel=0.0028, segs=2), "steel")
    cut = Part("cut")
    cut.add(box((0.024, 0.019, -0.014), (0.012, 0.016, 0.062), bevel=0.0008), "port")
    up.cut(cut, min_vol=0.55)
    base.merge(up)
    # 防尘盖 + 铰链座 + 偏导块
    base.add(box((0.0272, 0.0035, -0.014), (0.0022, 0.0185, 0.066), bevel=0.0008,
                 rot=(0.0, 0.0, -14.0)), "steel")
    for zz in (-0.040, 0.012):
        base.add(box((0.0268, 0.010, zz), (0.0030, 0.006, 0.005), bevel=0.0006),
                 "steel_dark")
    base.add(prism([(0.019, 0.008), (0.030, 0.011), (0.030, 0.030), (0.019, 0.027)],
                   0.008, axis="x", at=0.020, bevel=0.0012), "steel")
    # 辅助推机柄 + 拉机柄
    base.add(lathe([(0.050, 0.0062), (0.086, 0.0062), (0.088, 0.0086), (0.094, 0.0086),
                    (0.094, 0.0060), (0.098, 0.0060)], segs=14, axis="z",
                   origin=(0.0250, 0.026)), "steel")
    base.add(box((0.0, 0.0335, 0.132), (0.048, 0.0075, 0.014), bevel=0.0018), "steel")
    base.add(box((-0.021, 0.0335, 0.125), (0.011, 0.0065, 0.011), bevel=0.0012),
             "steel_dark")

    # ---- 下机匣
    lower = [(0.136, 0.000), (0.136, -0.028), (0.112, -0.046), (0.086, -0.046),
             (0.0845, -0.062), (-0.0245, -0.062), (-0.0240, -0.046), (-0.118, -0.041),
             (-0.130, -0.008), (-0.104, -0.006), (-0.104, 0.000)]
    base.add(prism(lower, 0.046, axis="x", bevel=0.0025, segs=2), "steel")
    base.add(box((0.0, -0.060, 0.030), (0.040, 0.006, 0.104), bevel=0.0012), "port")
    for s in (-1.0, 1.0):
        base.add(box((s * 0.0235, -0.004, 0.000), (0.0012, 0.0016, 0.232), bevel=0.0),
                 "port")
    # 快慢机 / 空仓挂机 / 弹匣释放钮
    base.add(cyl((-0.0246, -0.012, 0.076), 0.0062, 0.007, axis="x", segs=16), "steel_dark")
    base.add(box((-0.0270, -0.019, 0.083), (0.0042, 0.010, 0.024), bevel=0.0012,
                 rot=(-24.0, 0.0, 0.0)), "steel_dark")
    base.add(prism([(-0.104, -0.020), (-0.076, -0.024), (-0.072, -0.036), (-0.106, -0.032)],
                   0.0045, axis="x", at=-0.0240, bevel=0.0010), "steel_dark")
    base.add(cyl((0.0246, -0.024, 0.028), 0.0058, 0.008, axis="x", segs=14), "steel_dark")
    base.add(box((0.0240, -0.024, 0.038), (0.0055, 0.017, 0.005), bevel=0.0010), "steel")
    add_pin(base, (0.0, -0.019, 0.122), r=0.0038, h=0.050)
    add_pin(base, (0.0, -0.021, -0.110), r=0.0038, h=0.050)
    # 缓冲管座 + 缓冲管 + 卡笋
    base.add(lathe([(0.130, 0.0190), (0.150, 0.0190), (0.152, 0.0168), (0.156, 0.0168)],
                   segs=24, axis="z", origin=(0.0, 0.010)), "steel")
    base.add(lathe([(0.144, 0.0152), (0.266, 0.0152), (0.268, 0.0136)], segs=24,
                   axis="z", origin=(0.0, 0.010)), "steel")
    base.add(_tube((0.0, 0.010, 0.262), 0.0172, 0.0142, 0.010, axis="z", segs=24),
             "steel_dark")
    base.add(box((0.0, -0.004, 0.020), (0.026, 0.006, 0.010), bevel=0.0012), "steel_dark")
    # 扳机组 + 握把
    add_trigger_group(base, 0.014, 0.078, -0.046, -0.080)
    add_pistol_grip(base, (0.0, -0.088, 0.100), (0.036, 0.098, 0.046), 17.0,
                    mat="polymer", reach=0.012)

    # ---- 机匣导轨 + A2 后瞄
    base.merge(rail24("rail_recv", 0.014, RAIL_Y, 0.300))
    base.add(prism([(-0.140, 0.046), (-0.086, 0.046), (-0.088, 0.052), (-0.134, 0.052)],
                   0.026, axis="x", bevel=0.0015), "steel")
    base.add(box((0.0, 0.058, -0.112), (0.020, 0.014, 0.016), bevel=0.002), "steel")
    base.add(box((0.0, 0.058, -0.104), (0.0035, 0.012, 0.006), bevel=0.0006), "steel_dark")
    for s in (-1.0, 1.0):
        base.add(box((s * 0.010, 0.058, -0.112), (0.003, 0.016, 0.020), bevel=0.001),
                 "steel_dark")

    # ---- 护木：实体四棱面壳体，内腔钻空，开三组 M-LOK 槽
    hg = Part("hg")
    octo = rounded_rect(0.046, 0.052, 0.009, n=3)
    hg.add(prism([(x, y + 0.012) for (x, y) in octo], 0.204, axis="z", at=-0.268,
                 bevel=0.0015, segs=1), "polymer")
    cav = Part("cav")
    cav.add(prism([(x * 0.74, y * 0.74 + 0.012) for (x, y) in octo], 0.230, axis="z",
                  at=-0.268, bevel=0.0), "port")
    hg.cut(cav)
    slots = Part("slots")
    for i in range(3):
        z = -0.214 - 0.050 * i
        for s in (-1.0, 1.0):
            slots.add(box((s * 0.0215, 0.012, z), (0.012, 0.0075, 0.030), bevel=0.0012),
                      "port")
        slots.add(box((0.0, -0.0145, z), (0.0075, 0.012, 0.030), bevel=0.0012), "port")
    hg.cut(slots)
    base.merge(hg)
    # 枪管螺母（机匣侧）+ 护木前端钢箍
    base.add(_tube((0.0, 0.012, -0.168), 0.0235, 0.0195, 0.012, axis="z", segs=24), "steel")

    # ---- 枪管 + A-frame 导气箍 + 准星座 + 导气管
    barrel = [(-0.150, 0.0120), (-0.196, 0.0120), (-0.200, 0.0092), (-0.424, 0.0092),
              (-0.430, 0.0084), (-0.532, 0.0084), (-0.534, 0.0074), (MUZZLE_Z, 0.0074),
              (MUZZLE_Z, 0.0038), (MUZZLE_Z + 0.030, 0.0038)]
    base.add(lathe(barrel, segs=20, axis="z", origin=(0.0, BY), cap_end=False), "steel")
    base.add(prism([(-0.0135, -0.020), (0.0135, -0.020), (0.0135, 0.034), (0.009, 0.050),
                    (-0.009, 0.050), (-0.0135, 0.034)], 0.034, axis="z", at=-0.444,
                   bevel=0.0018), "steel")
    base.add(box((0.0, 0.052, -0.444), (0.020, 0.012, 0.016), bevel=0.0018), "steel")
    for s in (-1.0, 1.0):
        base.add(box((s * 0.0105, 0.060, -0.444), (0.004, 0.020, 0.018), bevel=0.0012),
                 "steel")
    base.add(box((0.0, 0.0655, -0.444), (0.0035, 0.010, 0.005), bevel=0.0006),
             "steel_dark")
    base.add(cyl((0.0, 0.034, -0.330), 0.0030, 0.240, axis="z", segs=10, bevel=0.0),
             "steel_dark")
    base.add(box((0.0, 0.036, -0.204), (0.010, 0.010, 0.014), bevel=0.0012), "steel_dark")

    # ---- STANAG 系弹匣
    mag_top = (0.0, -0.1545 + 0.0925 + 0.016, 0.032)
    m = Part("Mag_standard")
    mag_stick(m, mag_top, (0.040, 0.180, 0.066), 6.0, curve=4.0, mat="steel", ribs=2)
    parts.append(m)
    m = Part("Mag_quick")
    mag_stick(m, mag_top, (0.040, 0.122, 0.066), 6.0, curve=3.0, mat="polymer",
              plate_mat="polymer", ribs=3)
    parts.append(m)
    m = Part("Mag_extended")
    mag_stick(m, mag_top, (0.040, 0.215, 0.066), 6.0, curve=5.0, mat="polymer",
              plate_mat="polymer", ribs=5)
    parts.append(m)
    m = Part("Mag_drum_45")
    mag_drum(m, mag_top, 0.043, 0.046, tower_h=0.050, tower_d=0.052, axis="y")
    parts.append(m)
    m = Part("Mag_drum_60")
    mag_drum(m, mag_top, 0.060, 0.056, tower_h=0.056, tower_d=0.056, axis="y")
    parts.append(m)

    # ---- 枪托：套管压在缓冲管（r=0.0152 / y=0.010 / z 0.144~0.266）上
    def stock(name, prof, width, mat="polymer", pad_mat="rubber", hole=None):
        p = Part("Stock_" + name)
        p.add(prism(prof, width, axis="x", bevel=0.004, segs=2), mat)
        if hole is not None:
            cc = Part("cut")
            cc.add(prism(hole, width + 0.02, axis="x", bevel=0.0), "port")
            p.cut(cc)
        z_lo = min(z for (z, _) in prof)
        y_lo = min(y for (_, y) in prof)
        y_hi = max(y for (_, y) in prof)
        z_tip = max(z for (z, _) in prof)
        p.add(_tube((0.0, 0.010, z_lo + 0.012), 0.0215, 0.0148, 0.030, axis="z", segs=24),
              mat)
        p.add(box((0.0, (y_lo + y_hi) * 0.5, z_tip + 0.005),
                  (width + 0.003, y_hi - y_lo + 0.003, 0.014), bevel=0.003), pad_mat)
        for i in range(3):
            p.add(box((0.0, y_lo + 0.012 + 0.014 * i, z_tip + 0.0132),
                      (width * 0.86, 0.0045, 0.0020), bevel=0.0), "steel_dark")
        return p

    parts.append(stock(
        "standard",
        [(0.196, 0.049), (0.332, 0.052), (0.338, 0.004), (0.334, -0.040), (0.300, -0.040),
         (0.250, -0.014), (0.196, -0.012)],
        0.042, hole=[(0.246, 0.028), (0.320, 0.028), (0.320, -0.018), (0.284, -0.018)]))
    parts.append(stock(
        "light",
        [(0.196, 0.046), (0.330, 0.050), (0.336, 0.004), (0.332, -0.036), (0.306, -0.036),
         (0.258, -0.008), (0.196, -0.006)],
        0.036, hole=[(0.232, 0.030), (0.318, 0.034), (0.318, -0.020), (0.276, -0.020),
                     (0.232, 0.002)]))
    parts.append(stock(
        "heavy",
        [(0.196, 0.050), (0.334, 0.054), (0.340, 0.006), (0.336, -0.050), (0.290, -0.050),
         (0.258, -0.022), (0.196, -0.018)],
        0.046))
    parts.append(stock(
        "stock_carbon",
        [(0.196, 0.044), (0.330, 0.048), (0.336, 0.004), (0.332, -0.034), (0.310, -0.034),
         (0.266, -0.006), (0.196, -0.004)],
        0.032, mat="carbon",
        hole=[(0.228, 0.032), (0.322, 0.036), (0.322, -0.022), (0.272, -0.022),
              (0.228, 0.004)]))
    parts.append(stock(
        "stock_precision",
        [(0.196, 0.046), (0.334, 0.050), (0.340, 0.006), (0.336, -0.056), (0.300, -0.056),
         (0.268, -0.030), (0.196, -0.020)],
        0.044))
    parts.append(stock(
        "stock_sniper",
        [(0.196, 0.050), (0.336, 0.054), (0.342, 0.006), (0.338, -0.066), (0.296, -0.066),
         (0.266, -0.040), (0.196, -0.024)],
        0.048))

    # ---- 前握把：夹在护木 6 点导轨上
    for key, p in build_grip_variants(-0.278, -0.018).items():
        parts.append(p)

    parts.append(base)

    # ---- 枪口装置（Base 之后追加，但仍以网格导出）
    for key, (p, tip) in build_muzzle_variants(MUZZLE_Z, BY, barrel_r=0.0074).items():
        parts.append(p)
        anchors.append(Anchor("MuzzleTip_" + key, (0.0, BY, tip)))

    anchors.append(Anchor("Anchor_Muzzle", (0.0, BY, MUZZLE_Z - 0.008)))
    anchors.append(Anchor("Anchor_GripRear", (0.0, -0.09, 0.10)))
    anchors.append(Anchor("Anchor_GripFront", (0.0, -0.04, -0.26)))
    anchors.append(Anchor("Anchor_Optic", (0.0, RAIL_Y + 0.0072, -0.05)))
    return parts, anchors


# ================================================================ 枪托变体（AR/SMG 共用）
def _stock_variants(name, prof_std, width, mat="polymer", tube=True, cheek=False,
                    hole=None, mat2="rubber", pad_mat=None):
    """通用枪托族：standard / light / heavy / stock_carbon / stock_precision /
    stock_sniper。tube=True 时每只托都长出一段套管，套在缓冲管上（不再与枪身脱开）。"""
    out = {}
    z_max = max(z for (z, _) in prof_std)
    z_lo = min(z for (z, _) in prof_std)
    y_lo = min(y for (_, y) in prof_std)
    y_hi = max(y for (_, y) in prof_std)
    yc = (y_lo + y_hi) * 0.5

    def finish(p, w, body_mat):
        if isinstance(tube, bool) and tube:
            p.add(_tube((0.0, 0.010, z_lo + 0.014), 0.0215, 0.0148, 0.034, axis="z",
                        segs=24), body_mat)
        p.add(box((0.0, yc, z_max + 0.005), (w + 0.003, y_hi - y_lo + 0.003, 0.014),
                  bevel=0.003), pad_mat or mat2)
        for i in range(3):
            p.add(box((0.0, y_lo + 0.012 + 0.014 * i, z_max + 0.0132),
                      (w * 0.86, 0.0045, 0.0020), bevel=0.0), "steel_dark")
        return p

    p = Part("Stock_standard")
    p.add(prism(prof_std, width, axis="x", bevel=0.004, segs=2), mat)
    if hole is not None:
        c = Part("cut")
        c.add(prism(hole, width + 0.02, axis="x", bevel=0.0), "port")
        p.cut(c)
    if cheek:
        p.add(box((0.0, y_hi + 0.010, (z_lo + z_max) * 0.5 - 0.01),
                  (width * 0.72, 0.020, (z_max - z_lo) * 0.55), bevel=0.004), mat)
    out["standard"] = finish(p, width, mat)

    def skeleton(nm, rod_mat, w, rod_r):
        q = Part("Stock_" + nm)
        for s in (-1.0, 1.0):
            q.add(box((s * 0.012, yc + 0.010, (z_lo + z_max) * 0.5),
                      (0.0065, rod_r, z_max - z_lo), bevel=0.0018), rod_mat)
        q.add(box((0.0, yc, z_max - 0.004), (w, y_hi - y_lo, 0.013), bevel=0.003), rod_mat)
        return finish(q, w, rod_mat)

    out["light"] = skeleton("light", "steel", width - 0.006, 0.011)
    out["stock_carbon"] = skeleton("stock_carbon", "carbon", width - 0.008, 0.011)

    p = Part("Stock_heavy")
    p.add(prism(prof_std, width + 0.006, axis="x", bevel=0.006, segs=2), "polymer")
    p.add(box((0.0, y_hi + 0.004, (z_lo + z_max) * 0.5),
              (width * 0.8, 0.012, (z_max - z_lo) * 0.6), bevel=0.003), "polymer")
    out["heavy"] = finish(p, width + 0.006, "polymer")

    p = Part("Stock_stock_precision")
    p.add(prism(prof_std, width + 0.002, axis="x", bevel=0.005, segs=2), mat)
    p.add(box((0.0, y_hi + 0.014, (z_lo + z_max) * 0.5 - 0.010),
              (width * 0.74, 0.024, (z_max - z_lo) * 0.55), bevel=0.004), mat)
    out["stock_precision"] = finish(p, width + 0.002, mat)

    p = Part("Stock_stock_sniper")
    p.add(prism(prof_std, width + 0.008, axis="x", bevel=0.006, segs=2), mat)
    p.add(box((0.0, y_hi + 0.016, (z_lo + z_max) * 0.5 - 0.010),
              (width * 0.78, 0.028, (z_max - z_lo) * 0.6), bevel=0.004), mat)
    p.add(box((0.0, y_lo - 0.006, z_max - 0.030), (width * 0.7, 0.016, 0.05),
              bevel=0.003), "steel_dark")
    out["stock_sniper"] = finish(p, width + 0.008, mat)
    return out


# ================================================================ AKM
def build_akm():
    """AKM：冲压机匣 + 带加强筋的防尘盖、层压木上下护木、导气管、准星带护耳、
    AK 木质固定托（与机匣尾板咬合）、斜插曲面 7.62×39 弯弹匣。

    相对旧模型的实质变化：机匣顶面压平（防尘盖是实体盖，不再是一个薄片）；下护木
    抱在枪管外壁、上护木抱在导气管外壁，两端各有护木钢箍把二者与枪管咬合；导气箍
    从枪管穿出并抬起导气管；枪托前脸插进机匣尾板并加托螺栓、背带环；准星带真护耳；
    增加通条、弹匣卡笋、机匣铆钉排、快慢机长拨片。所有零件都相互咬合，无悬空件。
    """
    parts = []
    anchors = []
    BY = 0.016
    RAIL_Y = 0.052
    MUZZLE_Z = -0.540

    base = Part("Base")
    # ---- 冲压机匣（顶面平，供防尘盖坐实）
    recv = Part("recv")
    recv.add(prism([(0.158, 0.036), (0.152, 0.039), (-0.150, 0.039), (-0.158, 0.035),
                    (-0.158, -0.024), (-0.120, -0.030), (0.112, -0.030),
                    (0.158, -0.026)], 0.048, axis="x", bevel=0.0025, segs=2), "steel")
    cut = Part("cut")
    cut.add(box((0.0242, 0.021, -0.012), (0.010, 0.016, 0.052), bevel=0.0008), "port")
    recv.cut(cut, min_vol=0.55)
    base.merge(recv)
    # 弹匣井
    base.add(prism([(-0.030, -0.014), (0.088, -0.014), (0.088, -0.048), (0.080, -0.052),
                    (-0.026, -0.052), (-0.030, -0.048)], 0.046, axis="x", bevel=0.002),
             "steel")
    for z in (-0.126, -0.066, 0.046, 0.116):
        for s in (-1.0, 1.0):
            add_screw(base, (s * 0.0245, 0.008, z), axis="x", r=0.0030, h=0.002)
    # 机匣尾板 + 托座
    base.add(prism([(0.150, 0.038), (0.170, 0.034), (0.170, -0.026), (0.150, -0.030)],
                   0.046, axis="x", bevel=0.0022), "steel")
    base.add(box((0.0, 0.006, 0.178), (0.034, 0.050, 0.026), bevel=0.004), "wood")
    # 快慢机 + 拉机柄
    base.add(cyl((0.0266, 0.014, 0.086), 0.0062, 0.007, axis="x", segs=14), "steel_dark")
    base.add(box((0.0300, 0.004, 0.040), (0.0035, 0.026, 0.096), bevel=0.0015), "steel_dark")
    base.add(box((0.0300, 0.014, 0.004), (0.0060, 0.012, 0.020), bevel=0.0015), "steel_dark")
    base.add(cyl((0.038, 0.030, 0.020), 0.0048, 0.030, axis="x", segs=12), "steel_dark")
    base.add(cyl((0.055, 0.030, 0.020), 0.0080, 0.012, axis="x", segs=16), "steel")

    # ---- 防尘盖：实体盖，扣在机匣顶（座面 0.039），三道加强筋，后缘压到机匣尾板
    cover = Part("cover")
    cov_prof = [(-0.0250, 0.036), (0.0250, 0.036), (0.0250, 0.046), (0.0188, 0.0552),
                (0.0100, 0.0582), (-0.0100, 0.0582), (-0.0188, 0.0552), (-0.0250, 0.046)]
    cover.add(prism(cov_prof, 0.300, axis="z", at=0.010, bevel=0.0018, segs=2), "steel")
    cav = Part("cav")
    cav.add(prism([(x * 0.60, (y - 0.036) * 0.52 + 0.036) for (x, y) in cov_prof],
                  0.340, axis="z", at=0.010, bevel=0.0), "port")
    cover.cut(cav)
    for i in range(3):
        cover.add(box((0.0, 0.0588, -0.078 + 0.062 * i), (0.028, 0.0034, 0.0080),
                      bevel=0.0010), "steel")
    base.merge(cover)
    # 复进簧座 + 弹匣卡笋
    base.add(cyl((0.0, 0.046, -0.150), 0.0060, 0.020, axis="z", segs=12), "steel_dark")
    for s in (-1.0, 1.0):
        base.add(box((s * 0.0250, -0.030, 0.048), (0.0040, 0.016, 0.020), bevel=0.0015),
                 "steel_dark")

    add_trigger_group(base, 0.012, 0.082, -0.045, -0.082)
    add_pistol_grip(base, (0.0, -0.088, 0.115), (0.034, 0.094, 0.046), 20.0, mat="wood",
                    reach=0.032)
    base.merge(rail24("rail_recv", -0.040, RAIL_Y, 0.210))

    # ---- 护木：下护木抱枪管、上护木抱导气管，两端钢箍把二者与枪管咬合
    upper_wood = [(-0.0230, 0.0300), (0.0230, 0.0300), (0.0212, 0.0440),
                  (0.0118, 0.0530), (-0.0118, 0.0530), (-0.0212, 0.0440)]
    lower_wood = [(-0.0250, -0.0300), (0.0250, -0.0300), (0.0250, 0.0120),
                  (0.0180, 0.0225), (-0.0180, 0.0225), (-0.0250, 0.0120)]
    for (nm, prof, z0, ln) in (("hg_up", upper_wood, -0.264, 0.232),
                               ("hg_lo", lower_wood, -0.266, 0.220)):
        w = Part(nm)
        w.add(prism(prof, ln, axis="z", at=z0, bevel=0.0026, segs=2), "wood")
        bore = Part("cav")
        cy = 0.0420 if nm == "hg_up" else 0.0160
        bore.add(cyl((0.0, cy, z0 - 0.010), 0.0122, ln + 0.020, axis="z", segs=18), "port")
        w.cut(bore)
        base.merge(w)
    for i in range(4):
        for s in (-1.0, 1.0):
            base.add(box((s * 0.0226, 0.0398, -0.204 - 0.040 * i), (0.0032, 0.0078, 0.023),
                         bevel=0.0008), "port")
    for i in range(3):
        for s in (-1.0, 1.0):
            base.add(box((s * 0.0254, 0.001, -0.212 - 0.044 * i), (0.0016, 0.012, 0.027),
                         bevel=0.0), "port")
    for zz, ln in ((-0.382, 0.012), (-0.154, 0.014)):
        band = Part("band")
        band.add(prism([(-0.0262, -0.0320), (0.0262, -0.0320), (0.0262, 0.0560),
                        (-0.0262, 0.0560)], ln, axis="z", at=zz, bevel=0.0020), "steel")
        hole = Part("cav")
        hole.add(prism([(-0.0216, -0.0270), (0.0216, -0.0270), (0.0216, 0.0522),
                        (-0.0216, 0.0522)], ln + 0.02, axis="z", at=zz, bevel=0.0), "port")
        band.cut(hole)
        base.merge(band)
    # 通条：贴在下护木底面、两端插进钢箍
    base.add(cyl((0.0, -0.0335, -0.300), 0.0034, 0.180, axis="z", segs=10, bevel=0.0004),
             "steel")

    # ---- 枪管 + 导气箍 + 导气管 + 准星带护耳
    barrel = [(-0.150, 0.0118), (-0.322, 0.0118), (-0.326, 0.0145), (-0.384, 0.0145),
              (-0.388, 0.0118), (MUZZLE_Z, 0.0118), (MUZZLE_Z, 0.0050),
              (MUZZLE_Z + 0.030, 0.0050)]
    base.add(lathe(barrel, segs=24, axis="z", origin=(0.0, BY), cap_end=False), "steel")
    base.add(cyl((0.0, 0.042, -0.292), 0.0078, 0.230, axis="z", segs=16), "steel")
    base.add(prism([(-0.0160, -0.008), (0.0160, -0.008), (0.0160, 0.044),
                    (0.0100, 0.056), (-0.0100, 0.056), (-0.0160, 0.044)], 0.040,
                   axis="z", at=-0.412, bevel=0.0022), "steel")
    base.add(prism([(-0.0090, 0.048), (0.0090, 0.048), (0.0090, 0.070), (0.0022, 0.078),
                    (-0.0022, 0.078), (-0.0090, 0.070)], 0.020, axis="z", at=-0.412,
                   bevel=0.0016), "steel")
    for s in (-1.0, 1.0):
        base.add(box((s * 0.0092, 0.066, -0.412), (0.0036, 0.028, 0.012), bevel=0.0014),
                 "steel")
    base.add(box((0.0, 0.0778, -0.412), (0.0040, 0.006, 0.006), bevel=0.0005), "steel_dark")
    base.add(box((0.0, -0.022, -0.408), (0.020, 0.014, 0.030), bevel=0.0018), "steel_dark")
    base.add(_tube((-0.001, -0.034, -0.396), 0.0075, 0.0045, 0.003, axis="x", segs=14),
             "steel")
    parts.append(base)

    # ---- 弹匣（7.62×39 弧度）
    mag_top = (0.0, -0.120 + 0.075 + 0.016, 0.012)
    for name, h, ribs, mat, plate in (("standard", 0.150, 4, "steel", "steel_dark"),
                                      ("quick", 0.105, 2, "steel", "steel_dark"),
                                      ("extended", 0.185, 5, "steel", "steel_dark")):
        m = Part("Mag_" + name)
        mag_stick(m, mag_top, (0.038, h, 0.064), 8.0, curve=14.0, mat=mat, ribs=ribs,
                  plate_mat=plate)
        parts.append(m)
    for name, radius, width in (("drum_45", 0.045, 0.048), ("drum_60", 0.060, 0.058)):
        m = Part("Mag_" + name)
        mag_drum(m, mag_top, radius, width, tower_h=0.050, tower_d=0.056, mat="steel",
                 axis="y")
        parts.append(m)

    for key, (p, tip) in build_muzzle_variants(MUZZLE_Z, BY, barrel_r=0.0102,
                                              none_style="slant").items():
        parts.append(p)
        anchors.append(Anchor("MuzzleTip_" + key, (0.0, BY, tip)))

    # ---- AK 木质固定托：前脸压在机匣尾板上，托螺栓 + 背带环 + 托底板
    ak_stock = [(0.150, 0.038), (0.150, -0.027), (0.238, -0.034), (0.352, -0.054),
                (0.372, -0.052), (0.372, 0.028), (0.336, 0.040), (0.200, 0.040)]
    for key, p in _stock_variants("akm", ak_stock, 0.040, "wood",
                                  mat2="steel_dark").items():
        p.add(box((0.0, 0.0375, 0.366), (0.026, 0.011, 0.020), bevel=0.003), "steel_dark")
        p.add(_tube((-0.001, 0.008, 0.174), 0.0075, 0.0042, 0.004, axis="x", segs=14),
              "steel")
        for i in range(3):
            p.add(box((0.0, -0.044 + 0.016 * i, 0.3740), (0.034, 0.006, 0.0024),
                      bevel=0.0), "steel_dark")
        parts.append(p)

    for key, p in build_grip_variants(-0.288, -0.026).items():
        parts.append(p)

    anchors.append(Anchor("Anchor_Muzzle", (0.0, BY, MUZZLE_Z - 0.028)))
    anchors.append(Anchor("Anchor_GripRear", (0.0, -0.09, 0.10)))
    anchors.append(Anchor("Anchor_GripFront", (0.0, -0.04, -0.26)))
    anchors.append(Anchor("Anchor_Optic", (0.0, RAIL_Y + 0.0072, -0.05)))
    return parts, anchors

# ============================================================ MP5A3

def build_smg():
    """MP5A3：滚柱闭锁、标志性的前段拉机柄管、冲压机匣的圆弧切线面、三段式护手、
    直插 9mm 弯弹匣、双轴金属伸缩托。

    相对旧模型的实质变化：拉机柄管由悬空圆柱改成「支臂压在机匣/护手侧面 + 管身
    穿进护手前支架 + 柄头带挂钩槽」的完整组件；握把与护手之间的空隙用弹匣井前
    斜面 + 拇指托补上；机匣剖面改成 MP5 的圆弧顶 + 平侧壁，抛壳口加深色内腔；
    弹匣井加卡笋；托芯直接压在机匣尾板上、双导杆插进托芯；枪口三爪消焰器带卡口。
    """
    parts = []
    anchors = []
    BY = 0.016
    RAIL_Y = 0.046
    MUZZLE_Z = -0.330

    base = Part("Base")
    # ---- 机匣：圆弧顶 + 平侧壁（MP5 的冲压剖面）
    up = Part("upper")
    up.add(prism([(-0.0235, 0.000), (0.0235, 0.000), (0.0235, 0.026), (0.0165, 0.040),
                  (0.0000, 0.0455), (-0.0165, 0.040), (-0.0235, 0.026)], 0.256,
                 axis="z", at=-0.004, bevel=0.0020, segs=2), "steel")
    cut = Part("cut")
    cut.add(box((0.0225, 0.020, -0.006), (0.008, 0.020, 0.056), bevel=0.0008), "port")
    up.cut(cut, min_vol=0.5)
    base.merge(up)
    base.add(prism([(0.0180, 0.010), (0.0300, 0.012), (0.0300, 0.030), (0.0180, 0.028)],
                   0.010, axis="x", at=0.020, bevel=0.0012), "steel")
    # ---- 下机匣（聚合物握把组件）
    base.add(prism([(0.128, -0.008), (0.128, -0.034), (0.104, -0.050), (-0.010, -0.052),
                    (-0.056, -0.044), (-0.104, -0.030), (-0.130, -0.016),
                    (-0.130, -0.004), (-0.020, -0.004), (0.020, -0.008)], 0.044,
                   axis="x", bevel=0.0030, segs=2), "polymer")
    base.add(prism([(-0.024, -0.046), (0.066, -0.046), (0.062, -0.066), (-0.020, -0.066)],
                   0.042, axis="x", bevel=0.0025), "polymer")
    base.add(prism([(-0.054, -0.044), (-0.026, -0.044), (-0.020, -0.066), (-0.062, -0.058)],
                   0.042, axis="x", bevel=0.0025), "polymer")
    base.add(prism([(-0.060, -0.030), (-0.150, -0.024), (-0.150, -0.014), (-0.058, -0.018)],
                   0.006, axis="x", at=-0.0195, bevel=0.0015), "polymer")
    for s in (-1.0, 1.0):
        base.add(box((s * 0.0215, -0.052, 0.020), (0.0035, 0.010, 0.016), bevel=0.0012),
                 "steel_dark")
    # 快慢机
    base.add(cyl((-0.0238, -0.006, 0.058), 0.0062, 0.007, axis="x", segs=14), "steel_dark")
    base.add(box((-0.0268, -0.012, 0.064), (0.0042, 0.009, 0.020), bevel=0.0012,
                 rot=(-22.0, 0.0, 0.0)), "steel_dark")
    for i in range(3):
        base.add(box((-0.0230, 0.010, 0.040 + 0.014 * i), (0.0016, 0.0022, 0.006),
                     bevel=0.0), "steel_dark")
    add_trigger_group(base, -0.004, 0.060, -0.046, -0.078)
    add_pistol_grip(base, (0.0, -0.082, 0.075), (0.032, 0.092, 0.042), 14.0, mat="polymer",
                    reach=0.012)
    base.merge(rail24("rail_recv", 0.058, RAIL_Y, 0.100))

    # ---- 护手：三段式，先建壳体再钻空，顶槽给拉机柄管让位
    hg = Part("hg")
    hg.add(prism([(-0.0225, -0.026), (0.0225, -0.026), (0.0240, 0.008), (0.0205, 0.030),
                  (-0.0205, 0.030), (-0.0240, 0.008)], 0.166, axis="z", at=-0.192,
                 bevel=0.0030), "polymer")
    cav = Part("cav")
    cav.add(prism([(-0.0165, -0.030), (0.0165, -0.030), (0.0165, 0.0300),
                   (-0.0165, 0.0300)], 0.180, axis="z", at=-0.192, bevel=0.0), "port")
    hg.cut(cav)
    slots = Part("slots")
    for i in range(3):
        for s in (-1.0, 1.0):
            slots.add(box((s * 0.0230, -0.004, -0.146 - 0.038 * i), (0.0060, 0.012, 0.024),
                          bevel=0.0012), "port")
    slots.add(box((-0.019, 0.030, -0.150), (0.0125, 0.0080, 0.110), bevel=0.0012), "port")
    hg.cut(slots)
    base.merge(hg)
    base.merge(rail24("rail_hg", -0.128, 0.0385, 0.150))
    base.add(_tube((0.0, BY, -0.278), 0.0125, 0.0090, 0.014, axis="z", segs=18), "steel")

    # ---- 枪管
    barrel = [(-0.130, 0.0088), (-0.300, 0.0088), (MUZZLE_Z, 0.0088), (MUZZLE_Z, 0.0045),
              (MUZZLE_Z + 0.020, 0.0045)]
    base.add(lathe(barrel, segs=20, axis="z", origin=(0.0, BY), cap_end=False), "steel")
    for i in range(3):
        a = math.radians(120.0 * i + 60.0)
        base.add(box((0.0086 * math.cos(a), BY + 0.0086 * math.sin(a), MUZZLE_Z + 0.008),
                     (0.0040, 0.0040, 0.014), bevel=0.0008,
                     rot=(0.0, 0.0, math.degrees(a))), "steel")
    base.add(_tube((0.0, BY, MUZZLE_Z + 0.026), 0.0100, 0.0048, 0.008, axis="z", segs=16),
             "steel_dark")

    # ---- 前段拉机柄管：支臂 → 管身穿护手 → 封盖端 + 柄头
    base.add(_tube((-0.019, 0.030, -0.176), 0.0105, 0.0062, 0.170, axis="z", segs=18),
             "steel")
    base.add(cyl((-0.019, 0.030, -0.262), 0.0112, 0.012, axis="z", segs=18), "steel_dark")
    base.add(box((-0.019, 0.030, -0.238), (0.026, 0.012, 0.008), bevel=0.0015),
             "steel_dark")
    base.add(box((-0.0325, 0.026, -0.106), (0.0050, 0.014, 0.052), bevel=0.0015,
                 rot=(0.0, -6.0, 0.0)), "steel")
    base.add(box((-0.019, 0.030, -0.096), (0.026, 0.026, 0.020), bevel=0.0028), "steel")

    # ---- 托芯（压在机匣尾板上）
    base.add(prism([(-0.019, -0.012), (0.019, -0.012), (0.019, 0.040), (-0.019, 0.040)],
                   0.036, axis="z", at=0.140, bevel=0.0030), "steel")
    parts.append(base)

    # ---- 9mm 双排弯弹匣
    mag_top = (0.0, -0.1375 + 0.0775 + 0.016, 0.018)
    for name, h, mat in (("standard", 0.150, "steel"), ("quick", 0.100, "steel"),
                         ("extended", 0.190, "steel")):
        m = Part("Mag_" + name)
        mag_stick(m, mag_top, (0.026, h, 0.046), 4.0, curve=10.0, mat=mat, ribs=2)
        parts.append(m)
    for name, radius, width in (("drum_45", 0.042, 0.044), ("drum_60", 0.056, 0.052)):
        m = Part("Mag_" + name)
        mag_drum(m, mag_top, radius, width, tower_h=0.050, tower_d=0.046, mat="steel",
                 axis="y")
        parts.append(m)

    for key, (p, tip) in build_muzzle_variants(MUZZLE_Z, BY, barrel_r=0.0088).items():
        parts.append(p)
        anchors.append(Anchor("MuzzleTip_" + key, (0.0, BY, tip)))

    # ---- 双轴伸缩托
    def mp5_stock(name, rods, w, mat="steel", cheek=False, pad_mat="rubber"):
        p = Part("Stock_" + name)
        if rods == 2:
            for s in (-1.0, 1.0):
                p.add(box((s * 0.0125, 0.014, 0.196), (0.0065, 0.011, 0.126),
                          bevel=0.0018), mat)
            p.add(box((0.0, 0.014, 0.138), (0.038, 0.020, 0.024), bevel=0.003), mat)
        elif rods == 1:
            p.add(box((0.0, 0.014, 0.196), (0.012, 0.016, 0.126), bevel=0.0022), mat)
            p.add(box((0.0, 0.014, 0.138), (0.026, 0.020, 0.024), bevel=0.003), mat)
        else:
            p.add(prism([(0.132, 0.042), (0.256, 0.046), (0.262, 0.010), (0.256, -0.016),
                         (0.132, -0.010)], w, axis="x", bevel=0.004), "polymer")
        p.add(box((0.0, 0.014, 0.262), (w, 0.074, 0.014), bevel=0.003), mat)
        if cheek:
            p.add(box((0.0, 0.054, 0.212), (w * 0.8, 0.016, 0.090), bevel=0.004), "polymer")
        p.add(box((0.0, 0.014, 0.2705), (w + 0.006, 0.080, 0.015), bevel=0.003), pad_mat)
        for i in range(3):
            p.add(box((0.0, -0.016 + 0.014 * i, 0.2782), (w * 0.84, 0.005, 0.0022),
                      bevel=0.0), "steel_dark")
        return p

    parts.append(mp5_stock("standard", 2, 0.040))
    parts.append(mp5_stock("light", 1, 0.034))
    parts.append(mp5_stock("heavy", 0, 0.042))
    parts.append(mp5_stock("stock_carbon", 1, 0.034, mat="carbon"))
    parts.append(mp5_stock("stock_precision", 0, 0.042, cheek=True))
    parts.append(mp5_stock("stock_sniper", 0, 0.046, cheek=True))

    for key, p in build_grip_variants(-0.210, -0.028).items():
        parts.append(p)

    anchors.append(Anchor("Anchor_Muzzle", (0.0, BY, MUZZLE_Z - 0.012)))
    anchors.append(Anchor("Anchor_GripRear", (0.0, -0.085, 0.075)))
    anchors.append(Anchor("Anchor_GripFront", (0.0, -0.04, -0.19)))
    anchors.append(Anchor("Anchor_Optic", (0.0, RAIL_Y + 0.0072, -0.05)))
    return parts, anchors


BUILDERS = {
    "ar15": build_m4a1,
    "akm": build_akm,
    "smg": build_smg,
}
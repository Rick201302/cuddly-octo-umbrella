"""冲锋枪家族（MP7A1 / UMP45 / UMP45·玄鸦）的建模代码。

由 tools/blender/gen_all.py 统一调用：
    blender.exe --background --python tools/blender/gen_all.py -- mp7 ump45 ump45x

坐标、节点命名、材质名全部沿用 tools/blender/gen_weapons.py 的约定：
x 右、y 上、z 朝后，枪口朝 -z，单位米。

长度按旧程序化模型（scripts/weapons/weapon_model.gd 的 _build_smg）建模，**不乘
def.model_len** —— Godot 侧会把整把枪沿 z 拉伸（weapon_model._build_glb），
所以导轨高度、枪管轴高度、枪口 z、弹匣井位置、握把位置、握点全部照旧模型抄，
瞄具与双手 IK 才不会错位。

旧模型基准（三把枪共用，一个数都不改）：
    导轨顶面        0.046     （旧 _rail(b, 0.100, -0.100, 0.046)）
    枪管轴线        0.016     （旧枪管 cylinder 的 y）
    枪管末端       -0.330     （旧枪管 cylinder 的前端面）
    原厂枪口前端   -0.320     （旧 _muzzle_z("smg")，曳光弹/枪口标记从这儿出发）
    握把            (0, -0.082, 0.075)，尺寸 (0.032, 0.092, 0.042)，后倾 14°
    弹匣井          z ∈ [-0.020, 0.060]，y ∈ [-0.060, -0.040]，宽 0.0426
    匣口顶面        (0, -0.044, 0.018)（含 16mm 插入段，正好藏进井里）
    扳机护圈        z -0.005 ~ 0.062，y -0.046 ~ -0.078
    握点            后 (0, -0.085, 0.075) / 前 (0, -0.04, -0.19)

有意继承的旧模型毛病：旧模型把弹匣井放在扳机护圈正上方（弹匣从护圈底下穿过去），
这里照抄同一个位置，扳机片与匣体的轻微穿插也一并继承 —— 弹匣节点的 z 不参与 IK
与换弹动画（控制器只按 meta base_y 上下移动它），所以不影响手感。

三把枪的外形区分：
    MP7A1   细钢机匣 + 细长开槽护木 + 钢丝伸缩托
    UMP45   大块聚合物机匣 + 圆筒散热护罩 + 实心折叠托 + 直弹匣
    UMP45x  UMP45 机身 + 一体式消音管（把锁死的 suppressor 配件整个罩住）+ accent 标记
"""

import math
import os
import sys

import bpy
from mathutils import Matrix, Vector

# 单独跑本文件（blender --python tools/blender/guns_smg.py -- vector）时，
# 脚本目录不在 sys.path 里，gen_weapons / guns_ar 会 import 不到。
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

from gen_weapons import (Anchor, Part, add_pistol_grip, add_rail, add_screw,
                         add_trigger_group, build_grip_variants, box, cyl,
                         lathe, mag_stick, place, prism, rounded_rect, tube)
from guns_ar import _mags, _muzzles


BY = 0.016          # 枪管轴线高度（旧模型枪管 cylinder 的 y）
RAIL_Y = 0.046      # 机匣顶面 = 导轨高度（旧模型 _rail 的 y）
MUZZLE_Z = -0.330   # 枪管末端（旧模型枪管 cylinder 的前端面）
TIP_Z = -0.320      # 原厂枪口前端 = 旧模型 _muzzle_z("smg")

GRIP_POS = (0.0, -0.082, 0.075)
GRIP_SIZE = (0.032, 0.092, 0.042)
GRIP_ANGLE = 14.0

MAG_TOP = (0.0, -0.044, 0.018)   # 匣口顶面（含 16mm 插入段）
WELL_Z = (-0.020, 0.060)         # 弹匣井前后
WELL_Y = (-0.060, -0.040)        # 弹匣井上下
WELL_W = 0.0426                  # 弹匣井宽（比下机匣窄 1.4mm，侧壁不共面）


# ================================================================ 通用零件
def _mag_well(mat="polymer"):
    """弹匣井：外壳 + 真插匣槽（匣口从下面插进去，槽壁是 port 材质）。"""
    w = Part("well")
    w.add(prism([(WELL_Z[0], WELL_Y[1]), (WELL_Z[1], WELL_Y[1]),
                 (WELL_Z[1], WELL_Y[0]), (WELL_Z[0], WELL_Y[0])],
                WELL_W, axis="x", bevel=0.002), mat)
    ch = Part("cut")
    ch.add(box((0.0, -0.055, 0.020), (0.0355, 0.026, 0.068), bevel=0.0), "port")
    w.cut(ch, min_vol=0.2)
    return w


def _none_collar(z0, y, r_out, r_in, tip=TIP_Z):
    """原厂枪口：套在枪管末端的螺口环，前端正好落在旧模型的枪口标记 z 上。

    枪管端面（z0）与环的后端错开 1mm，避免两个端面共面打架。
    """
    p = Part("Muzzle_none")
    back = z0 + 0.001
    p.add(tube((0.0, y, (back + tip) * 0.5), r_out, r_in, back - tip,
               axis="z", segs=20), "steel")
    return p, tip


def _wire_stock(name, arms, w, mat, cheek=None):
    """骨架/钢丝伸缩托：细杆 + 托板 + 橡胶托垫。"""
    p = Part("Stock_" + name)
    for x in arms:
        p.add(box((x, 0.016, 0.199), (0.006, 0.010, 0.118), bevel=0.0015), mat)
    if cheek is not None:
        p.add(box(cheek[0], cheek[1], bevel=0.003), "polymer")
    p.add(box((0.0, 0.016, 0.262), (w, 0.070, 0.014), bevel=0.003), "polymer")
    p.add(box((0.0, 0.016, 0.267), (w + 0.006, 0.076, 0.016), bevel=0.003), "rubber")
    return p


def _solid_stock(name, prof, w, mat, cheek=None, hole=None, hook=False):
    """实心折叠托（UMP45 一族）：托体 + 托板 + 橡胶托垫，拇指孔是真开孔。"""
    p = Part("Stock_" + name)
    p.add(prism(prof, w, axis="x", bevel=0.004, segs=2), mat)
    if hole is not None:
        c = Part("cut")
        c.add(prism(hole, w + 0.02, axis="x", bevel=0.0), "port")
        p.cut(c)
    if cheek is not None:
        p.add(box(cheek[0], cheek[1], bevel=0.003), "polymer")
    if hook:
        p.add(box((0.0, -0.023, 0.220), (w * 0.7, 0.016, 0.050), bevel=0.003),
              "steel_dark")
    p.add(box((0.0, 0.016, 0.262), (w, 0.070, 0.014), bevel=0.003), "polymer")
    p.add(box((0.0, 0.016, 0.267), (w + 0.006, 0.076, 0.016), bevel=0.003), "rubber")
    return p



# ================================================================ 造型工具（只给 vector / ump45 量产型用）
# mp7 与 ump45x 仍然走原来那套库函数，几何一个点都没动。
# 思路：把圆截面段数降下来、把藏在里面的大平面省掉，省出来的面数花在
# 真正看得见的倒角、开孔、散热槽、铆钉、铭牌上。

def _screw(part, pos, axis="x", r=0.0026, h=0.0022, mat="steel_dark", segs=8):
    """螺钉头：三圈 lathe 做出圆顶，比 cyl 少一半三角面。"""
    if axis == "x":
        origin, t0 = (pos[1], pos[2]), pos[0]
    elif axis == "y":
        origin, t0 = (pos[0], pos[2]), pos[1]
    else:
        origin, t0 = (pos[0], pos[1]), pos[2]
    part.add(lathe([(t0 - h * 0.5, r * 0.72), (t0, r), (t0 + h * 0.5, r * 0.72)],
                   segs=segs, axis=axis, origin=origin), mat)


def _rail(part, z0, z1, y, mat="steel", step=0.0105, width=0.0212):
    """皮卡汀尼导轨：燕尾底座 + 凸齿。齿改用无倒角方块（库函数用倒角盒，多花一倍面）。"""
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
        part.add(box((0.0, y + 0.0059, start + step * i), (width, 0.0026, 0.0055),
                     bevel=0.0), mat)


def _grip(part, pos, size, angle, mat="polymer", reach=0.0, grooves=3,
          cap_mat="steel_dark"):
    """手枪握把：指槽直接做进侧廓里。

    库函数 add_pistol_grip 还要另外贴 10 片橡胶防滑纹，那 10 片要 900 多个
    三角面，而且贴在握把侧面斜着看基本分不清 —— 改成把纹理做进侧廓。
    """
    w, h, d = size
    rad = math.radians(angle)
    axis = Vector((0.0, math.cos(rad), -math.sin(rad)))
    center = Vector(pos) + axis * (reach * 0.5)
    body_h = h + reach
    prof = []
    n = 8
    for i in range(n + 1):
        t = i / n
        y = body_h * 0.5 - body_h * t
        bulge = 0.0035 * math.sin(t * math.pi)
        prof.append((d * 0.5 + bulge, y))
    for i in range(n + 1):
        t = 1.0 - i / n
        y = body_h * 0.5 - body_h * t
        wave = 0.0026 * math.sin(t * math.pi * grooves * 2.0) if 0.12 < t < 0.88 else 0.0
        prof.append((-d * 0.5 - wave, y))
    bm = prism(prof, w, axis="x", bevel=0.0035, segs=2)
    place(bm, rot=(-angle, 0.0, 0.0), move=tuple(center))
    part.add(bm, mat)
    base = Vector(pos) - axis * (h * 0.5)
    bm = box((0.0, 0.0, 0.0), (w + 0.004, 0.007, d + 0.005), bevel=0.0015)
    place(bm, rot=(-angle, 0.0, 0.0), move=tuple(base))
    part.add(bm, cap_mat)
    # 握把腰上两颗沉头螺钉（真看得见的小细节）
    for s in (-1.0, 1.0):
        p = Vector(pos) + axis * (h * 0.28)
        _screw(part, (s * (w * 0.5 + 0.0006), p.y, p.z), axis="x", r=0.0030, h=0.0020)


def _placed_box(part, center, size, rot_deg=(0.0, 0.0, 0.0), pivot=(0.0, 0.0, 0.0),
                mat="polymer", bevel=0.0010):
    """绕 pivot 转过再落到 center 的方块（做斜面零件用）。"""
    bm = box((0.0, 0.0, 0.0), size, bevel=bevel)
    rx, ry, rz = (math.radians(a) for a in rot_deg)
    r = (Matrix.Rotation(rz, 4, "Z") @ Matrix.Rotation(ry, 4, "Y")
         @ Matrix.Rotation(rx, 4, "X"))
    p = Vector(pivot)
    move = Vector(center) - p + r @ p
    place(bm, rot=rot_deg, pivot=tuple(p), move=tuple(move))
    part.add(bm, mat)


def _drum(part, top, radius=0.043, width=0.046, tower_h=0.052, tower_d=0.054,
          mat="polymer", plate_mat="steel_dark", segs=20):
    """弹鼓（轴朝前后，侧面看是一块竖着的厚板）。

    库函数那块鼓身是实心的；这里前面开一圈观察窗，露出一排弹壳底火。
    """
    t = Vector(top)
    part.add(box((0.0, t.y - tower_h * 0.5 + 0.008, t.z),
                 (tower_d * 0.9, tower_h + 0.016, tower_d), bevel=0.003), mat)
    half = width * 0.5
    cy = t.y - tower_h - radius + 0.010
    # 鼓身：空心筒
    part.add(lathe([(t.z - half, radius * 0.62), (t.z - half, radius),
                    (t.z + half, radius), (t.z + half, radius * 0.62)],
                   segs=segs, axis="z", origin=(0.0, cy), closed=True), mat)
    # 前盖：中间掏空成观察窗
    zf = t.z - half - 0.0016
    part.add(lathe([(zf - 0.0016, radius * 0.58), (zf - 0.0016, radius * 0.94),
                    (zf + 0.0016, radius * 0.94), (zf + 0.0016, radius * 0.58)],
                   segs=segs, axis="z", origin=(0.0, cy), closed=True), plate_mat)
    # 后盖：实心
    zb = t.z + half + 0.0016
    part.add(lathe([(zb - 0.0016, radius * 0.94), (zb + 0.0016, radius * 0.94)],
                   segs=segs, axis="z", origin=(0.0, cy)), plate_mat)
    # 观察窗里的一圈弹壳底火
    for i in range(5):
        a = math.radians(72.0 * i)
        r = radius * 0.40
        part.add(lathe([(t.z - half + 0.0010, 0.0040),
                        (t.z - half + 0.0035, 0.0040)],
                       segs=8, axis="z",
                       origin=(r * math.cos(a), cy + r * math.sin(a))), "brass")


def _mags_local(mag_top, standard, quick, extended, drum_mat="polymer",
                front_rib=True):
    """五个弹匣变体（名字与库函数完全一样）：直匣 ×3 + 两种弹鼓。

    直匣前面加一道加强筋；弹鼓换成带观察窗的版本。
    """
    out = []
    for name, spec in (("standard", standard), ("quick", quick),
                       ("extended", extended)):
        w, h, d, angle, curve, mat, nribs = spec
        m = Part("Mag_" + name)
        mag_stick(m, mag_top, (w, h, d), angle, curve=curve, mat=mat, ribs=nribs)
        if front_rib:
            a = math.radians(angle)
            up = Vector((0.0, math.cos(a), math.sin(a)))
            fwd = Vector((1.0, 0.0, 0.0)).cross(up).normalized()
            c = Vector(mag_top) - fwd * (d * 0.5 + 0.0018) - up * ((h + 0.016) * 0.5)
            _placed_box(m, tuple(c), (w * 0.84, (h + 0.016) * 0.90, 0.0034),
                        rot_deg=(math.degrees(math.atan2(up.z, up.y)), 0.0, 0.0),
                        pivot=mag_top, mat=mat, bevel=0.0010)
        out.append(m)
    for name, radius, width in (("drum_45", 0.043, 0.046), ("drum_60", 0.060, 0.056)):
        m = Part("Mag_" + name)
        _drum(m, mag_top, radius, width, tower_h=0.052, tower_d=0.054, mat=drum_mat)
        out.append(m)
    return out


def _muzzle_base(part, z0, by, r, mat="steel"):
    """枪口装置尾部的接环（盖住螺纹）。"""
    part.add(lathe([(z0 + 0.002, r * 0.58), (z0 + 0.002, r * 1.18),
                    (z0 - 0.006, r * 1.18), (z0 - 0.006, r * 0.58)],
                   segs=14, axis="z", origin=(0.0, by), closed=True), mat)


def _hex_collar(part, z0, by, r, length, mat="steel"):
    """六角螺接套：机加工件特有的棱角读感，比多一圈圆环便宜。"""
    pts = [(r * math.cos(math.radians(60.0 * i)),
            r * math.sin(math.radians(60.0 * i)) + by) for i in range(6)]
    part.add(prism(pts, length, axis="z", at=z0, bevel=0.0012, segs=1), mat)


def _muzzles_local(z0, by, barrel_r, none_part, none_tip):
    """七种枪口装置 + 出弹口位置（位置与库函数 build_muzzle_variants 完全一致）。

    面数重新分配：圆截面从 24 段降到 14~20 段，省出来的面数花在
    通孔、泄气槽、螺纹环、六角棱这些真正看得见的地方。
    """
    out = {}

    # ---- A2 鸟笼消焰器：四道通槽
    p = Part("Muzzle_flash_hider")
    _muzzle_base(p, z0, by, barrel_r)
    p.add(lathe([(z0 + 0.002, 0.0120), (z0 - 0.006, 0.0120),
                 (z0 - 0.044, 0.0120), (z0 - 0.050, 0.0138),
                 (z0 - 0.056, 0.0138), (z0 - 0.056, 0.0048),
                 (z0 + 0.002, 0.0048)],
                segs=16, axis="z", origin=(0.0, by), closed=True), "steel")
    cut = Part("cut")
    for i in range(4):
        a = math.radians(90.0 * i + 45.0)
        cut.add(box((0.0118 * math.cos(a), by + 0.0118 * math.sin(a), z0 - 0.028),
                    (0.0058, 0.0062, 0.030), bevel=0.0,
                    rot=(0.0, 0.0, math.degrees(a))), "port")
    p.cut(cut, min_vol=0.55)
    # 前端压圈
    p.add(lathe([(z0 - 0.0516, 0.0122), (z0 - 0.0516, 0.0144),
                 (z0 - 0.0560, 0.0144), (z0 - 0.0560, 0.0122)],
                segs=16, axis="z", origin=(0.0, by), closed=True), "steel_dark")
    # 后段两圈细槽
    for i in range(2):
        zg = z0 - 0.010 - 0.005 * i
        p.add(lathe([(zg, 0.0120), (zg, 0.0127),
                     (zg - 0.0022, 0.0127), (zg - 0.0022, 0.0120)],
                    segs=16, axis="z", origin=(0.0, by), closed=True), "steel_dark")
    out["flash_hider"] = (p, z0 - 0.056)

    # ---- SureFire 制退器：圆角方体 + 三道侧槽 + 两个顶部排气孔
    p = Part("Muzzle_compensator")
    _muzzle_base(p, z0, by, barrel_r)
    p.add(prism([(x, y + by) for (x, y) in rounded_rect(0.026, 0.024, 0.005, n=2)],
                0.050, axis="z", at=z0 - 0.031, bevel=0.0012, segs=1), "steel")
    bore = Part("cut")
    bore.add(lathe([(z0 - 0.062, 0.0050), (z0 + 0.002, 0.0050)], segs=16,
                    axis="z", origin=(0.0, by)), "port")
    p.cut(bore, min_vol=0.55)
    p.add(lathe([(z0 - 0.054, 0.0100), (z0 - 0.062, 0.0100),
                 (z0 - 0.062, 0.0050), (z0 - 0.054, 0.0050)],
                segs=16, axis="z", origin=(0.0, by), closed=True), "steel")
    cut = Part("cut")
    for i in range(3):
        cut.add(box((0.0, by, z0 - 0.018 - 0.011 * i), (0.040, 0.012, 0.0055),
                    bevel=0.0), "port")
    for i in range(2):
        cut.add(box((0.0, by + 0.013, z0 - 0.023 - 0.011 * i), (0.010, 0.010, 0.0045),
                    bevel=0.0), "port")
    p.cut(cut, min_vol=0.5)
    _hex_collar(p, z0 - 0.010, by, 0.0148, 0.013)
    out["compensator"] = (p, z0 - 0.062)

    # ---- 轻型补偿器：细管 + 两道十字排气槽
    p = Part("Muzzle_comp_light")
    _muzzle_base(p, z0, by, barrel_r)
    p.add(lathe([(z0 + 0.002, 0.0116), (z0 - 0.033, 0.0116),
                 (z0 - 0.035, 0.0106), (z0 - 0.035, 0.0048),
                 (z0 + 0.002, 0.0048)],
                segs=16, axis="z", origin=(0.0, by), closed=True), "steel")
    cut = Part("cut")
    for i in range(2):
        cut.add(box((0.0, by + 0.0116, z0 - 0.015 - 0.010 * i), (0.0090, 0.010, 0.0045),
                    bevel=0.0), "port")
        cut.add(box((0.0, by, z0 - 0.015 - 0.010 * i), (0.034, 0.0050, 0.0040),
                    bevel=0.0), "port")
    p.cut(cut, min_vol=0.5)
    _hex_collar(p, z0 - 0.009, by, 0.0132, 0.010)
    out["comp_light"] = (p, z0 - 0.035)

    # ---- 三室制退器：方体 + 三道大侧槽
    p = Part("Muzzle_muzzle_brake")
    _muzzle_base(p, z0, by, barrel_r)
    p.add(prism([(x, y + by) for (x, y) in rounded_rect(0.030, 0.026, 0.004, n=2)],
                0.058, axis="z", at=z0 - 0.035, bevel=0.0012, segs=1), "steel")
    bore = Part("cut")
    bore.add(lathe([(z0 - 0.066, 0.0050), (z0 + 0.002, 0.0050)], segs=16,
                    axis="z", origin=(0.0, by)), "port")
    p.cut(bore, min_vol=0.55)
    cut = Part("cut")
    for i in range(3):
        cut.add(box((0.0, by, z0 - 0.018 - 0.014 * i), (0.050, 0.015, 0.008),
                    bevel=0.0), "port")
    p.cut(cut, min_vol=0.45)
    _hex_collar(p, z0 - 0.010, by, 0.0168, 0.014)
    out["muzzle_brake"] = (p, z0 - 0.064)

    # ---- 四叉消焰器：十字形通槽
    p = Part("Muzzle_muzzle_flash_hd")
    _muzzle_base(p, z0, by, barrel_r)
    p.add(lathe([(z0 + 0.002, 0.0118), (z0 - 0.018, 0.0118),
                 (z0 - 0.018, 0.0100), (z0 - 0.052, 0.0100),
                 (z0 - 0.052, 0.0048), (z0 + 0.002, 0.0048)],
                segs=16, axis="z", origin=(0.0, by), closed=True), "steel")
    cut = Part("cut")
    cut.add(box((0.0, by, z0 - 0.038), (0.030, 0.0050, 0.028), bevel=0.0), "port")
    cut.add(box((0.0, by, z0 - 0.038), (0.0050, 0.030, 0.028), bevel=0.0), "port")
    p.cut(cut, min_vol=0.30)
    for i in range(4):
        a = math.radians(90.0 * i + 45.0)
        p.add(box((0.0086 * math.cos(a), by + 0.0086 * math.sin(a), z0 - 0.048),
                  (0.0044, 0.0044, 0.0090), bevel=0.0008,
                  rot=(0.0, 0.0, math.degrees(a))), "steel")
    out["muzzle_flash_hd"] = (p, z0 - 0.052)

    # ---- SOCOM 消音器：阶梯筒身 + 一圈滚花
    p = Part("Muzzle_suppressor")
    _muzzle_base(p, z0, by, barrel_r)
    p.add(lathe([(z0 - 0.006, 0.0100), (z0 - 0.010, 0.0165),
                 (z0 - 0.030, 0.0165), (z0 - 0.034, 0.0185),
                 (z0 - 0.046, 0.0185), (z0 - 0.050, 0.0175),
                 (z0 - 0.150, 0.0175), (z0 - 0.156, 0.0160),
                 (z0 - 0.160, 0.0160), (z0 - 0.160, 0.0050),
                 (z0 - 0.006, 0.0050)],
                segs=20, axis="z", origin=(0.0, by), closed=True), "steel_dark")
    for i in range(12):
        a = math.radians(30.0 * i)
        p.add(box((0.0180 * math.cos(a), by + 0.0180 * math.sin(a), z0 - 0.040),
                  (0.0030, 0.0030, 0.010), bevel=0.0), "steel")
    for i in range(2):
        zg = z0 - 0.100 - 0.030 * i
        p.add(lathe([(zg, 0.0175), (zg, 0.0181),
                     (zg - 0.0035, 0.0181), (zg - 0.0035, 0.0175)],
                    segs=20, axis="z", origin=(0.0, by), closed=True), "steel")
    out["suppressor"] = (p, z0 - 0.160)

    # ---- 重型消音器：粗筒 + 三道加强环（环直接做进侧廓里，不另开网格）
    p = Part("Muzzle_muzzle_supp_heavy")
    _muzzle_base(p, z0, by, barrel_r)
    p.add(lathe([(z0 - 0.006, 0.0105), (z0 - 0.012, 0.0190),
                 (z0 - 0.036, 0.0190), (z0 - 0.040, 0.0215),
                 (z0 - 0.058, 0.0215), (z0 - 0.062, 0.0205),
                 (z0 - 0.090, 0.0205), (z0 - 0.093, 0.0222),
                 (z0 - 0.099, 0.0222), (z0 - 0.102, 0.0205),
                 (z0 - 0.130, 0.0205), (z0 - 0.133, 0.0222),
                 (z0 - 0.139, 0.0222), (z0 - 0.142, 0.0205),
                 (z0 - 0.170, 0.0205), (z0 - 0.173, 0.0222),
                 (z0 - 0.179, 0.0222), (z0 - 0.182, 0.0205),
                 (z0 - 0.218, 0.0190), (z0 - 0.222, 0.0190),
                 (z0 - 0.222, 0.0055), (z0 - 0.006, 0.0055)],
                segs=20, axis="z", origin=(0.0, by), closed=True), "steel_dark")
    for i in range(12):
        a = math.radians(30.0 * i)
        p.add(box((0.0206 * math.cos(a), by + 0.0206 * math.sin(a), z0 - 0.070),
                  (0.0032, 0.0032, 0.012), bevel=0.0), "steel")
    out["muzzle_supp_heavy"] = (p, z0 - 0.222)

    # ---- 原厂枪口（各自枪自己的）
    out["none"] = (none_part, none_tip)
    return out

# ================================================================ MP7A1
def build_mp7():
    """MP7A1：紧凑 PDW —— 细钢机匣 + 细长开槽护木 + 直弹匣 + 钢丝伸缩托。"""
    parts = []
    anchors = []
    base = Part("Base")

    # ---- 上机匣（钢）：细长管状机匣，抛壳窗真开孔
    upper = Part("upper")
    upper.add(prism([(0.114, 0.044), (0.114, -0.016), (0.098, -0.026),
                     (-0.104, -0.026), (-0.118, -0.012), (-0.118, 0.044)],
                    0.046, axis="x", bevel=0.0025, segs=2), "steel")
    cut = Part("cut")
    cut.add(box((0.0230, 0.020, 0.000), (0.012, 0.013, 0.038), bevel=0.001), "port")
    upper.cut(cut, min_vol=0.6)
    base.merge(upper)
    # 抛壳窗里的机匣 + 半露出的弹壳
    base.add(box((0.0155, 0.020, 0.000), (0.007, 0.012, 0.034), bevel=0.001),
             "steel_dark")
    base.add(cyl((0.0175, 0.020, 0.012), 0.0045, 0.010, axis="x", segs=12), "brass")

    # ---- 下机匣（聚合物）+ 弹匣井（位置照旧模型）
    base.add(prism([(0.104, -0.008), (0.104, -0.036), (0.070, -0.046),
                    (-0.026, -0.046), (-0.038, -0.034), (-0.038, -0.008)],
                   0.044, axis="x", bevel=0.003), "polymer")
    base.merge(_mag_well())

    # 左侧拉机柄（MP7 的标志件）+ 保险拨片
    base.add(cyl((-0.0265, 0.026, -0.052), 0.0060, 0.026, axis="x", segs=14), "steel")
    base.add(box((-0.041, 0.026, -0.052), (0.012, 0.012, 0.013), bevel=0.002),
             "steel_dark")
    base.add(cyl((-0.0235, -0.008, 0.055), 0.0060, 0.006, axis="x", segs=12),
             "steel_dark")
    base.add(box((-0.0265, -0.014, 0.062), (0.005, 0.010, 0.016), bevel=0.001),
             "steel_dark")

    # 扳机组 + 握把（旧模型位置）
    add_trigger_group(base, -0.005, 0.062, -0.046, -0.078)
    add_pistol_grip(base, GRIP_POS, GRIP_SIZE, GRIP_ANGLE, mat="polymer", reach=0.012)

    # 顶部导轨
    add_rail(base, 0.100, -0.100, RAIL_Y)

    # ---- 护木：细长聚合物护套 + 真散热槽
    hg = Part("hg")
    hg.add(prism([(-0.105, 0.030), (-0.105, -0.026), (-0.285, -0.026),
                  (-0.285, 0.030)], 0.040, axis="x", bevel=0.004, segs=2), "polymer")
    cav = Part("cav")
    cav.add(cyl((0.0, BY, -0.195), 0.0090, 0.200, axis="z", segs=20, bevel=0.0), "port")
    hg.cut(cav, min_vol=0.5)
    slots = Part("slots")
    for i in range(4):
        z = -0.140 - 0.036 * i
        for s in (-1.0, 1.0):
            slots.add(box((s * 0.0205, 0.002, z), (0.012, 0.028, 0.014),
                          bevel=0.002), "port")
    hg.cut(slots, min_vol=0.5)
    base.merge(hg)
    # 护木前端枪管螺母
    base.add(tube((0.0, BY, -0.290), 0.0125, 0.0085, 0.014, axis="z", segs=20), "steel")

    # ---- 枪管
    barrel = [(-0.110, 0.0080), (MUZZLE_Z, 0.0080), (MUZZLE_Z, 0.0042),
              (MUZZLE_Z + 0.030, 0.0042)]
    base.add(lathe(barrel, segs=20, axis="z", origin=(0.0, BY), cap_end=False), "steel")
    # 背带环
    base.add(tube((-0.0225, -0.010, -0.180), 0.0075, 0.0045, 0.003, axis="x", segs=14),
             "steel")

    # ---- 枪托座
    base.add(prism([(-0.021, -0.012), (-0.021, 0.044), (0.021, 0.044),
                    (0.021, -0.012)], 0.040, axis="z", at=0.128, bevel=0.0025),
             "steel")
    parts.append(base)

    # ---- 弹匣（4.6x30 直匣，细长）
    parts.extend(_mags(MAG_TOP,
                       standard=(0.028, 0.185, 0.038, 0.0, 0.0, "steel", 2),
                       quick=(0.028, 0.130, 0.038, 0.0, 0.0, "polymer", 1),
                       extended=(0.028, 0.215, 0.038, 0.0, 0.0, "steel", 3),
                       drum_mat="steel"))

    # ---- 枪口装置（原厂件 = 套在枪管末端的螺口环）
    none_part, none_tip = _none_collar(MUZZLE_Z, BY, 0.0115, 0.0075)
    for key, (p, tip) in _muzzles(MUZZLE_Z, BY, 0.0080, none_part, none_tip).items():
        parts.append(p)
        anchors.append(Anchor("MuzzleTip_" + key, (0.0, BY, tip)))

    # ---- 伸缩钢丝托
    parts.append(_wire_stock("standard", (-0.012, 0.012), 0.040, "steel"))
    parts.append(_wire_stock("light", (0.0,), 0.034, "steel"))
    parts.append(_wire_stock("heavy", (-0.014, 0.014), 0.044, "steel",
                              cheek=((0.0, 0.046, 0.205), (0.030, 0.018, 0.090))))
    parts.append(_wire_stock("stock_carbon", (-0.012, 0.012), 0.036, "carbon"))
    parts.append(_wire_stock("stock_precision", (-0.012, 0.012), 0.040, "steel",
                              cheek=((0.0, 0.050, 0.200), (0.028, 0.020, 0.080))))
    parts.append(_wire_stock("stock_sniper", (-0.013, 0.013), 0.044, "steel",
                              cheek=((0.0, 0.052, 0.200), (0.030, 0.022, 0.085))))

    # ---- 前握把
    parts.extend(build_grip_variants(-0.200, -0.026).values())

    anchors.append(Anchor("Anchor_Muzzle", (0.0, BY, TIP_Z)))
    anchors.append(Anchor("Anchor_GripRear", (0.0, -0.085, 0.075)))
    anchors.append(Anchor("Anchor_GripFront", (0.0, -0.04, -0.19)))
    anchors.append(Anchor("Anchor_Optic", (0.0, RAIL_Y + 0.0072, -0.05)))
    return parts, anchors


# ================================================================ UMP45
def build_ump45(accent=False):
    """UMP45：大块聚合物机匣 + 圆筒散热护罩 + 直弹匣 + 实心折叠托。

    accent=True 是 "UMP45 · 玄鸦"（ump45x）：一体式消音管 + 加长弹匣 +
    短握把（配件锁死，见 WeaponDefs.SPECIAL_ATTACHMENTS），整枪黑化，冷钢色识别环。
    """
    parts = []
    anchors = []
    base = Part("Base")

    # ---- 机身（大块聚合物）：弹匣插槽 + 抛壳窗都真开孔
    body = Part("body")
    body.add(prism([(0.126, 0.044), (0.126, -0.048), (0.100, -0.058),
                    (-0.100, -0.058), (-0.132, -0.042), (-0.132, 0.044)],
                   0.056, axis="x", bevel=0.006, segs=3),
                   "skin_crow" if accent else "polymer")
    ch = Part("cut")
    ch.add(box((0.0, -0.054, 0.020), (0.0355, 0.030, 0.068), bevel=0.0), "port")
    body.cut(ch, min_vol=0.5)
    cut = Part("cut")
    cut.add(box((0.0280, 0.018, 0.000), (0.014, 0.016, 0.046), bevel=0.001), "port")
    body.cut(cut, min_vol=0.6)
    base.merge(body)
    # 抛壳窗里的机匣 + 半露出的弹壳
    base.add(box((0.0195, 0.018, 0.000), (0.008, 0.015, 0.042), bevel=0.001),
             "steel_dark")
    base.add(cyl((0.0215, 0.018, 0.008), 0.0048, 0.010, axis="x", segs=12), "brass")

    # 顶部导轨
    add_rail(base, 0.110, -0.120, RAIL_Y)

    # 左侧拉机柄（UMP45 的标志件）+ 保险拨片
    base.add(cyl((-0.030, 0.026, 0.040), 0.0060, 0.028, axis="x", segs=14), "steel")
    base.add(box((-0.045, 0.026, 0.040), (0.012, 0.012, 0.013), bevel=0.002),
             "steel_dark")
    base.add(cyl((-0.0285, -0.008, 0.055), 0.0060, 0.006, axis="x", segs=12),
             "steel_dark")
    base.add(box((-0.0315, -0.014, 0.062), (0.005, 0.010, 0.016), bevel=0.001),
             "steel_dark")

    # 扳机组 + 握把（旧模型位置）
    add_trigger_group(base, -0.005, 0.062, -0.046, -0.078)
    add_pistol_grip(base, GRIP_POS, GRIP_SIZE, GRIP_ANGLE, mat="polymer", reach=0.012)

    # ---- 枪管护罩：圆筒聚合物壳 + 散热槽（玄鸦版改成封闭的消音管外壳）
    shroud = Part("shroud")
    # 两端都要封口：开口网格（cap_end=False）不是流形，EXACT 布尔会算崩
    shroud.add(lathe([(-0.120, 0.0195), (-0.290, 0.0195), (-0.300, 0.0180)],
                     segs=28, axis="z", origin=(0.0, BY)),
                 "skin_crow" if accent else "polymer")
    cav = Part("cav")
    cav.add(cyl((0.0, BY, -0.205), 0.0125, 0.200, axis="z", segs=24, bevel=0.0), "port")
    shroud.cut(cav, min_vol=0.4)
    if not accent:
        slots = Part("slots")
        for i in range(6):
            a = math.radians(60.0 * i + 30.0)
            slots.add(box((0.0170 * math.cos(a), BY + 0.0170 * math.sin(a),
                           -0.160 - 0.022 * i),
                          (0.0090, 0.0090, 0.012), bevel=0.001,
                          rot=(0.0, 0.0, math.degrees(a))), "port")
        shroud.cut(slots, min_vol=0.5)
    base.merge(shroud)

    # 护罩下方的握把安装座（外挂前握把装在这里）
    base.add(prism([(-0.285, 0.002), (-0.285, -0.034), (-0.135, -0.034),
                    (-0.135, 0.002)], 0.048, axis="x", bevel=0.004),
             "skin_crow" if accent else "polymer")

    # ---- 枪管
    barrel = [(-0.110, 0.0115), (MUZZLE_Z, 0.0115), (MUZZLE_Z, 0.0060),
              (MUZZLE_Z + 0.030, 0.0060)]
    base.add(lathe(barrel, segs=24, axis="z", origin=(0.0, BY), cap_end=False), "steel")
    # 背带环
    base.add(tube((-0.0285, -0.010, -0.190), 0.0075, 0.0045, 0.003, axis="x", segs=14),
             "steel")

    # ---- 枪托座
    base.add(prism([(-0.021, -0.012), (-0.021, 0.044), (0.021, 0.044),
                    (0.021, -0.012)], 0.044, axis="z", at=0.128, bevel=0.0025),
             "steel")

    if accent:
        # ---- 玄鸦：一体式消音管（把锁死的 suppressor 配件整个罩在里面）
        can = Part("can")
        can.add(lathe([(-0.296, 0.0210), (-0.484, 0.0210), (-0.490, 0.0200),
                       (-0.490, 0.0060), (-0.486, 0.0060), (-0.486, 0.0170),
                       (-0.300, 0.0170)],
                      segs=32, axis="z", origin=(0.0, BY)), "skin_crow")
        base.merge(can)
        # 消音管上的三道细槽：全是黑的会看不出体积，靠槽的阴影拉开层次
        for i, z in enumerate((-0.330, -0.372, -0.414)):
            base.add(tube((0.0, BY, z), 0.0214, 0.0198, 0.0055, axis="z", segs=32),
                     "port")
        # 冷钢色标记：机身铭牌 + 护罩识别环 + 消音管端环
        base.add(box((0.0306, 0.004, 0.070), (0.0018, 0.013, 0.062), bevel=0.0006),
                 "ice")
        base.add(box((-0.0306, 0.004, 0.070), (0.0018, 0.013, 0.062), bevel=0.0006),
                 "ice")
        base.add(tube((0.0, BY, -0.268), 0.0206, 0.0194, 0.0045, axis="z", segs=28),
                 "ice")
        base.add(tube((0.0, BY, -0.470), 0.0219, 0.0198, 0.010, axis="z", segs=32),
                 "ice")
        # 机匣两侧贴碳板：黑化后的侧影，斜面在灯下有冷光边
        for s in (-1.0, 1.0):
            base.add(prism([(0.104, -0.030), (0.104, 0.030), (-0.052, 0.030),
                            (-0.052, -0.030)], 0.0026, axis="x", at=s * 0.0292,
                           bevel=0.0008), "skin_crow")
        # 抛壳窗上方的散热片，侧看是一排细齿
        for i in range(3):
            base.add(box((0.0212, 0.030, 0.030 - 0.016 * i), (0.0035, 0.006, 0.008),
                         bevel=0.0006), "ice")
        # ---- 第二版外形：六角枪口 + 斜切排气槽
        # 圆管侧面看是死的；开三道斜槽之后，斜光下能看出柱体的转向，
        # 又不至于像旧版那样在管身上堆一排"齿轮"。
        for sgn in (-1.0, 1.0):
            for i, z in enumerate((-0.318, -0.366, -0.414)):
                base.add(box((sgn * 0.0204, BY + 0.0075, z),
                             (0.0030, 0.0062, 0.052), bevel=0.0004,
                             rot=(math.radians(-26.0 * sgn), 0.0, 0.0)), "port")
            # 尾段两道冷钢细环，替代长条反光
        # 六角端盖：外圈埋在枪口阴影里，只有内孔边缘留一道冷钢
        base.add(tube((0.0, BY, -0.494), 0.0236, 0.0092, 0.022, axis="z", segs=6,
                      bevel=0.0006), "steel_dark")
        base.add(tube((0.0, BY, -0.480), 0.0229, 0.0211, 0.006, axis="z", segs=6,
                      bevel=0.0003), "ice")
        # 拉机柄：左侧一小截折角柄，补上机匣前段的空白
        base.add(box((-0.0335, 0.031, 0.028), (0.006, 0.007, 0.026), bevel=0.0006),
                 "steel_dark")
        base.add(cyl((-0.0405, 0.031, 0.028), 0.0052, 0.012, axis="x", segs=16),
                 "ice")

    parts.append(base)

    # ---- 弹匣（.45 直匣）
    parts.extend(_mags(MAG_TOP,
                       standard=(0.034, 0.150, 0.042, 2.0, 0.0, "steel", 3),
                       quick=(0.034, 0.105, 0.042, 2.0, 0.0, "polymer", 1),
                       extended=(0.034, 0.215 if accent else 0.185, 0.042, 2.0, 0.0,
                                 "steel", 4),
                       drum_mat="polymer"))

    # ---- 枪口装置（原厂件 = 套在枪管末端的螺口环）
    none_part, none_tip = _none_collar(MUZZLE_Z, BY, 0.0150, 0.0110)
    for key, (p, tip) in _muzzles(MUZZLE_Z, BY, 0.0115, none_part, none_tip).items():
        parts.append(p)
        anchors.append(Anchor("MuzzleTip_" + key, (0.0, BY, tip)))

    # ---- 折叠枪托
    prof = [(0.143, 0.045), (0.257, 0.045), (0.257, -0.017), (0.143, -0.017)]
    parts.append(_solid_stock("standard", prof, 0.040, "polymer"))
    parts.append(_wire_stock("light", (-0.011, 0.011), 0.036, "steel"))
    parts.append(_solid_stock("heavy", prof, 0.046, "polymer",
                              cheek=((0.0, 0.050, 0.200), (0.034, 0.018, 0.100))))
    parts.append(_solid_stock("stock_carbon", prof, 0.038, "carbon"))
    parts.append(_solid_stock("stock_precision", prof, 0.042, "polymer",
                              cheek=((0.0, 0.052, 0.198), (0.030, 0.022, 0.090)),
                              hole=[(0.170, 0.014), (0.240, 0.014), (0.240, -0.012),
                                    (0.170, -0.012)]))
    parts.append(_solid_stock("stock_sniper", prof, 0.048, "polymer",
                              cheek=((0.0, 0.054, 0.198), (0.032, 0.024, 0.095)),
                              hook=True))

    # ---- 前握把
    parts.extend(build_grip_variants(-0.210, -0.034).values())

    anchors.append(Anchor("Anchor_Muzzle", (0.0, BY, TIP_Z)))
    anchors.append(Anchor("Anchor_GripRear", (0.0, -0.085, 0.075)))
    anchors.append(Anchor("Anchor_GripFront", (0.0, -0.04, -0.19)))
    anchors.append(Anchor("Anchor_Optic", (0.0, RAIL_Y + 0.0072, -0.05)))
    return parts, anchors


def build_ump45x():
    """UMP45 · 玄鸦：全黑涂装 + 一体式消音管 + 加长弹匣 + 冷钢色识别环。"""
    return build_ump45(accent=True)


# ================================================================ 通用小零件（Vector / UMP45 量产型）
def _square_guard(part, z_front, z_back, y_top, y_bottom, width=0.012,
                  mat="polymer", hook=False, bevel=0.002):
    """方形宽扳机护圈：前立柱 + 底边 + 后立柱（后柱直接并入机身）。"""
    h = abs(y_top - y_bottom)
    part.add(box((0.0, y_bottom, (z_front + z_back) * 0.5),
                 (width, 0.009, abs(z_back - z_front)), bevel=bevel), mat)
    part.add(box((0.0, (y_top + y_bottom) * 0.5, z_front),
                 (width, h, 0.009), bevel=bevel), mat)
    part.add(box((0.0, (y_top + y_bottom) * 0.5, z_back),
                 (width, h, 0.009), bevel=bevel), mat)
    if hook:
        # 前伸的护圈唇（UMP 的大方口护圈前缘有一道加厚）
        part.add(prism([(z_front + 0.030, y_bottom - 0.002),
                        (z_front + 0.004, y_bottom - 0.002),
                        (z_front + 0.004, y_bottom - 0.011),
                        (z_front + 0.030, y_bottom - 0.011)],
                       width, axis="x", bevel=0.0015, segs=2), mat)


def _trigger_blade(part, z, y_top, length, angle=14.0, mat="steel_dark"):
    """扳机片：从机身底面往下伸的一小条，略微前倾。"""
    part.add(box((0.0, y_top - length * 0.5, z),
                 (0.0062, length, 0.008), bevel=0.0008,
                 rot=(angle, 0.0, 0.0)), mat)


def _bottom_rail(part, z0, z1, y, width=0.030, mat="steel_dark"):
    """护木下方的短导轨（前握把夹座就装在这上面）。y 是护木底面高度。

    导轨本体要扎进护木 5mm（y+0.005），前握把的夹座才不是浮在护木底下。
    """
    part.add(box((0.0, y - 0.0015, (z0 + z1) * 0.5), (width, 0.013, abs(z1 - z0)),
                 bevel=0.0015), mat)
    n = max(2, int(abs(z1 - z0) / 0.017))
    for i in range(n):
        t = (i + 0.5) / n
        part.add(box((0.0, y - 0.0085, z0 + (z1 - z0) * t),
                     (width * 0.84, 0.0032, 0.0062), bevel=0.0), mat)


def _oval_vents(part, xs, y, z_list, w, h, depth, r=0.005, n=2):
    """护木两侧的椭圆散热孔（圆角比方槽好看，面数差不多）。

    注意：prism 的轮廓坐标是绝对 (z, y)，只有沿 x 的挤出中心由 at 决定，
    所以这里的偏移必须写进轮廓里。
    """
    c = Part("cut")
    for x in xs:
        for z in z_list:
            c.add(prism([(z + dz, y + dy)
                         for (dz, dy) in rounded_rect(w, h, r, n=n)],
                        depth, axis="x", at=x, bevel=0.0), "port")
    part.cut(c, min_vol=0.35)


def _fold_stock(name, hinge, tip, w, plate_h, bar_w, bar_h, rail_mat,
                plate_mat="polymer", rails=(-0.019, 0.019), cheek=None,
                hook=False, pad_mat="rubber", comb=None, boss=True,
                side_panel=None):
    """折叠托（展开态）：扁钢杆 + 托板 + 橡胶托垫。hinge/tip 是 (z, y)。

    杆子做成转轴端粗、托板端细的扁楔，转轴处再加一块铰链座 ——
    比原来那根等截面方条更像折叠托。
    """
    hz, hy = hinge
    tz, ty = tip
    p = Part("Stock_" + name)
    for x in rails:
        p.add(prism([(hz, hy - bar_h), (hz + 0.026, hy - bar_h * 0.88),
                     (tz, ty - bar_h * 0.74), (tz, ty + bar_h * 0.74),
                     (hz + 0.026, hy + bar_h * 0.88), (hz, hy + bar_h)],
                    bar_w, axis="x", at=x, bevel=0.0012, segs=1), rail_mat)
    if boss and rails:
        p.add(prism([(hz - 0.014, hy - 0.013), (hz + 0.008, hy - 0.013),
                     (hz + 0.008, hy + 0.013), (hz - 0.014, hy + 0.013)],
                    bar_w * 2.4, axis="x", at=rails[0], bevel=0.0012, segs=1),
              rail_mat)
    if side_panel is not None:
        # 侧板：UMP 的折叠托是一整块朝左折的实心板（贴住左边那根扁杆）
        px, panel = side_panel
        p.add(prism(panel, 0.009, axis="x", at=px, bevel=0.0015, segs=2), plate_mat)
    # 托板：竖着的板 + 后侧橡胶垫（板心对准导杆轴线，杆从板正中穿进去）
    p.add(box((0.0, ty, tz + 0.008), (w, plate_h, 0.013), bevel=0.003),
          plate_mat)
    p.add(box((0.0, ty, tz + 0.016), (w + 0.004, plate_h + 0.004, 0.012),
              bevel=0.003), pad_mat)
    if comb is not None:
        p.add(box((0.0, ty + comb[0], tz + comb[1]), comb[2], bevel=0.003),
              plate_mat)
    if cheek is not None:
        p.add(box((0.0, cheek[0], cheek[1]), cheek[2], bevel=0.004), "rubber")
    if hook:
        p.add(box((0.0, ty - plate_h * 0.5 - 0.004, tz + 0.004),
                  (w * 0.62, 0.016, 0.030), bevel=0.003), "steel_dark")
    return p


# ================================================================ KRISS Vector
# 第三轮：整枪缩短（枪口端往回收 26mm、折叠托缩短 30mm），
# Anchor_Muzzle 与各 MuzzleTip_* 跟着 VEC_TIP_Z 走。
VEC_END_Z = -0.316      # 枪管末端
VEC_TIP_Z = -0.324      # 原厂短粗枪口前端
VEC_HG_Y = -0.014       # 护木底面
VEC_HINGE = (0.164, -0.030)   # 折叠托铰点（托根扎进机匣尾端面 6mm）
VEC_MZ_SLEEVE = 0.022   # 枪口套往回套住枪管的长度（硬配合，实重叠）

# 机匣侧廓（z, y）。Vector 是个方盒子：上下一样宽、前后一样方，
# 顶面一条导轨从机尾一路连到前托。
VEC_REC = [
    (0.1020,  0.0415),
    (-0.1080, 0.0415),
    (-0.1180, 0.0318),
    (-0.1180, -0.0170),
    (-0.0980, -0.0300),
    (0.1020, -0.0330),
]

# 机匣后段的缓冲塔：Vector 的机匣尾部是一块往下扎实的方塔，
# 折叠托的转轴压在它最下面，所以托比枪管轴线低了一大截。
VEC_REAR = [
    (0.1700,  0.0415),
    (0.1700, -0.0340),
    (0.1580, -0.0560),
    (0.1320, -0.0760),
    (0.1060, -0.0760),
    (0.0900, -0.0620),
    (0.0860, -0.0330),
    (0.0860,  0.0415),
]

# Vector 的"下巴"：机匣底下往前下方斜出去的一块，里头是短行程后坐的
# 枪机与缓冲筒。别的冲锋枪机匣底下是平的 —— 这一块是它最好认的轮廓。
VEC_CHIN = [
    (-0.0880, -0.0300),
    (-0.1520, -0.0300),
    (-0.1665, -0.0450),
    (-0.1560, -0.0672),
    (-0.1160, -0.0692),
    (-0.0880, -0.0490),
]

# 弹匣井外壳（真插匣槽的外形）。匣口顶面 MAG_TOP 在井里。
VEC_WELL = [(0.004, -0.028), (0.004, -0.070), (-0.084, -0.070), (-0.092, -0.028)]
VEC_WELL_W = 0.050
VEC_WELL_CUT = ((0.0, -0.052, -0.042), (0.0372, 0.044, 0.072))

# 护木（方筒护套）：顶面和机匣一样高，导轨一路连过来。
VEC_HG = [
    (-0.1100,  0.0415),
    (-0.1100, -0.0140),
    (-0.2520, -0.0140),
    (-0.2680, -0.0030),
    (-0.2680,  0.0280),
    (-0.2580,  0.0415),
]


# 第四轮：托体做成实心的。原来只有两根 8x12mm 的扁杆从机匣尾端伸到托板，中间
# 整段是空的 —— 侧视看过去就是一截空气（用户渲染图里那根"悬空的立柱"）。
# 托体从机匣尾端面里面 14mm 起、一直连到托板：前端整块埋在机匣里（机匣尾端面
# y ∈ [-0.034, 0.0415]、宽 52mm，托体前端 y ∈ [-0.034, 0.018]、宽 34mm），
# 后端与托板重叠 2.5mm，中间不再有任何空隙。
VEC_STOCK_BODY = [
    (0.1560, -0.0340),
    (0.1560,  0.0180),
    (0.2620,  0.0200),
    (0.2620, -0.0620),
    (0.2100, -0.0620),
    (0.1700, -0.0340),
]


def _vector_stock(name, w, rails, rail_mat, plate_h=0.092, cheek=None,
                  hook=False, comb=None, plate_mat="polymer"):
    """Vector 的折叠托：实心托体 + 两根扁钢杆 + 托板 + 橡胶托垫。

    扁杆根部直接扎进机匣尾端块 6mm（不再靠一个悬空的转轴座搭着），
    展开时贴在机匣后面，折叠时绕 (0.164, -0.030) 转 90° 收到机匣侧面。
    """
    p = _fold_stock(name, VEC_HINGE, (0.258, -0.020), w, plate_h, 0.008, 0.006,
                    rail_mat, plate_mat=plate_mat, rails=rails, cheek=cheek,
                    hook=hook, comb=comb, boss=False)
    p.add(prism(VEC_STOCK_BODY, 0.034, axis="x", bevel=0.003, segs=2), plate_mat)
    return p


def build_vector():
    """KRISS Vector：短行程后坐、枪机偏置的 .45 冲锋枪。

    外形要点（和 MP7 / UMP45 完全不同的几何）：
      · 方盒子机匣 + 从机尾一路连到前托的整条顶部导轨
      · 机匣底下那块往前下方斜出去的"下巴"——偏置的枪机与缓冲筒在里面
      · 弹匣井在扳机正前方，握把在扳机后方，两者贴得很紧
      · 折叠托的转轴压在机匣后下方，比枪管轴线低一大截
      · 抛壳口朝下
    """
    parts = []
    anchors = []
    base = Part("Base")

    # ---- 机匣主体：方盒子，顶面接导轨
    rec = Part("rec")
    rec.add(prism(VEC_REC, 0.056, axis="x", bevel=0.0022, segs=4), "polymer")
    # 向下抛壳口（Vector 从下面排壳）：机匣底面开一道真槽
    cut = Part("cut")
    cut.add(box((0.0, -0.026, -0.055), (0.032, 0.024, 0.048), bevel=0.0), "port")
    rec.cut(cut, min_vol=0.55)
    base.merge(rec)
    # 抛壳槽里的枪机底面 + 一颗待排的弹壳
    base.add(box((0.0, -0.0212, -0.055), (0.028, 0.0055, 0.042), bevel=0.0008),
             "steel_dark")
    # 枪机上的两道抽壳槽（抛壳口里能看见）
    for i in range(2):
        base.add(box((0.0, -0.0178, -0.066 + 0.016 * i), (0.024, 0.0022, 0.0035),
                     bevel=0.0), "port")
    base.add(lathe([(-0.0260, 0.0048), (-0.0390, 0.0048)], segs=12, axis="y",
                   origin=(0.0, -0.040)), "brass")
    # 抛壳口里露出的抽壳钩
    base.add(box((0.0150, -0.0180, -0.0700), (0.0090, 0.0030, 0.0080),
                 bevel=0.0008), "steel_dark")

    # ---- 机匣后段的缓冲塔 + 两侧加强板
    rear = Part("rear")
    rear.add(prism(VEC_REAR, 0.052, axis="x", bevel=0.0035, segs=4), "polymer")
    base.merge(rear)
    for s in (-1.0, 1.0):
        base.add(prism([(0.100, 0.030), (0.160, 0.030), (0.160, -0.030),
                        (0.134, -0.054), (0.100, -0.040)],
                       0.0026, axis="x", at=s * 0.0272, bevel=0.0008), "polymer")
        base.add(prism([(0.150, 0.024), (0.108, 0.024), (0.108, 0.006),
                        (0.150, 0.006)], 0.0022, axis="x", at=s * 0.0286,
                       bevel=0.0005), "steel_dark")
        _screw(base, (s * 0.0282, 0.012, 0.140), axis="x", r=0.0032, h=0.0030)
        _screw(base, (s * 0.0282, -0.030, 0.150), axis="x", r=0.0032, h=0.0030)

    # ---- 机匣两侧：抬起的模压侧板 + 分型缝 + 铭牌 + 固定螺钉
    for s in (-1.0, 1.0):
        base.add(prism([(0.0860, 0.0250), (-0.0700, 0.0250), (-0.0920, 0.0090),
                        (-0.0920, -0.0120), (0.0860, -0.0120)],
                       0.0026, axis="x", at=s * 0.0290, bevel=0.0008), "polymer")
        base.add(box((s * 0.0294, -0.0158, -0.0100), (0.0020, 0.0024, 0.148),
                     bevel=0.0), "port")
        base.add(prism([(0.0640, 0.0180), (-0.0340, 0.0180), (-0.0410, 0.0070),
                        (0.0640, 0.0070)], 0.0024, axis="x", at=s * 0.0300,
                       bevel=0.0006), "accent")
        for i in range(3):
            _screw(base, (s * 0.0298, 0.0248, 0.070 - 0.058 * i), axis="x",
                   r=0.0026, h=0.0024)

    # ---- 顶部导轨：从前托一路连到机尾
    _rail(base, 0.150, -0.256, RAIL_Y)

    # ---- 弹匣井（方壳 + 真插匣槽），井口在扳机护圈正前方
    well = Part("well")
    well.add(prism(VEC_WELL, VEC_WELL_W, axis="x", bevel=0.003, segs=2),
             "polymer")
    ch = Part("cut")
    ch.add(box(VEC_WELL_CUT[0], VEC_WELL_CUT[1], bevel=0.0), "port")
    well.cut(ch, min_vol=0.25)
    base.merge(well)
    # 井口喇叭边 + 弹匣释放钮（左右各一）
    base.add(box((0.0, -0.070, -0.042), (0.052, 0.007, 0.084), bevel=0.002),
             "polymer")
    for s in (-1.0, 1.0):
        base.add(box((s * 0.0286, -0.048, -0.052), (0.006, 0.020, 0.026),
                     bevel=0.002), "steel_dark")

    # ---- 扳机护圈（宽方形，夹在弹匣井与握把之间）+ 扳机
    _square_guard(base, 0.007, 0.056, -0.028, -0.078, width=0.013,
                  mat="polymer", hook=False)
    _trigger_blade(base, 0.032, -0.028, 0.030)

    # ---- 保险拨片：左边一支大拨杆（Vector 的保险在左），右边一个小旋钮
    base.add(lathe([(-0.0330, 0.0075), (-0.0230, 0.0075)], segs=12, axis="x",
                   origin=(-0.010, 0.058)), "steel_dark")
    _placed_box(base, (-0.0290, -0.0240, 0.0540), (0.0050, 0.0300, 0.0120),
                rot_deg=(-14.0, 0.0, 0.0), pivot=(-0.0280, -0.0090, 0.0590),
                mat="steel_dark", bevel=0.0012)
    base.add(lathe([(0.0230, 0.0060), (0.0330, 0.0060)], segs=12, axis="x",
                   origin=(-0.010, 0.058)), "steel_dark")

    # ---- 握把：在扳机后下方，后倾 14°
    _grip(base, GRIP_POS, (0.034, 0.094, 0.044), GRIP_ANGLE,
          mat="polymer", reach=0.014)

    # ---- "下巴"：机匣底下往前下方斜出去的枪机 / 缓冲块
    chin = Part("chin")
    chin.add(prism(VEC_CHIN, 0.052, axis="x", bevel=0.0028, segs=4), "polymer")
    base.merge(chin)
    # 两侧露出的缓冲筒盖板 + 固定螺钉
    for s in (-1.0, 1.0):
        base.add(prism([(-0.0960, -0.0350), (-0.1480, -0.0350),
                        (-0.1560, -0.0490), (-0.1210, -0.0590),
                        (-0.0960, -0.0430)],
                       0.0026, axis="x", at=s * 0.0266, bevel=0.0006), "steel_dark")
        _screw(base, (s * 0.0288, -0.0470, -0.1320), axis="x", r=0.0030, h=0.0026)

    # ---- 护木：方筒护套 + 一排椭圆散热孔
    hg = Part("hg")
    hg.add(prism(VEC_HG, 0.046, axis="x", bevel=0.0038, segs=4), "polymer")
    _oval_vents(hg, (-0.0234, 0.0234), 0.006,
                (-0.140, -0.163, -0.186, -0.209, -0.232), 0.015, 0.020,
                0.012, r=0.006)
    base.merge(hg)
    # 护木前端的加强箍（比护木本体宽 2mm，一眼能看出分层）
    base.add(prism([(-0.2440, 0.0300), (-0.2440, -0.0120), (-0.2700, -0.0020),
                    (-0.2700, 0.0250)], 0.050, axis="x", bevel=0.0018, segs=2),
             "polymer")
    # 护木下沿的前握把安装导轨
    _bottom_rail(base, -0.160, -0.246, VEC_HG_Y)
    # 前端枪管螺母
    base.add(tube((0.0, BY, -0.282), 0.0168, 0.0112, 0.014, axis="z", segs=20),
             "steel")

    # ---- 枪管（.45 口径，比 9mm 粗一大截）
    base.add(lathe([(-0.095, 0.0112), (VEC_END_Z, 0.0112), (VEC_END_Z, 0.0060),
                    (VEC_END_Z + 0.024, 0.0060)],
                   segs=20, axis="z", origin=(0.0, BY), cap_end=False), "steel")
    # 超气体系统的导气筒
    base.add(lathe([(-0.2560, 0.0132), (-0.2720, 0.0132)], segs=20, axis="z",
                   origin=(0.0, BY)), "steel_dark")

    # ---- 右侧拉机柄（Vector 的拉机柄在右边，quarter 视角看得见）
    base.add(lathe([(0.0180, 0.0092), (0.0330, 0.0092)], segs=14, axis="x",
                   origin=(0.0180, -0.0180)), "steel")
    _placed_box(base, (0.0360, 0.0160, -0.0180), (0.0220, 0.0330, 0.0240),
                rot_deg=(-10.0, 0.0, 0.0), pivot=(0.0330, 0.0180, -0.0180),
                mat="steel_dark", bevel=0.0024)

    # ---- 左侧 QD 背带孔
    base.add(tube((-0.0300, -0.040, 0.128), 0.0082, 0.0050, 0.0035, axis="x",
                  segs=12), "steel")

    # ---- 折叠托铰座（托轴线压到 y=-0.030，明显低于枪管轴线）
    # 铰座埋进机匣 14mm，只在尾端露 4mm；托杆根部从铰座里伸出来。
    base.add(prism([(0.1560, -0.0180), (0.1740, -0.0240), (0.1740, -0.0380),
                    (0.1560, -0.0420)], 0.050, axis="x", bevel=0.0018), "polymer")
    base.add(lathe([(-0.0260, 0.0098), (0.0260, 0.0098)], segs=14, axis="x",
                   origin=(-0.0300, 0.164)), "steel_dark")
    for s in (-1.0, 1.0):
        base.add(lathe([(s * 0.0285 - 0.0030, 0.0116), (s * 0.0285 + 0.0030, 0.0116)],
                       segs=14, axis="x", origin=(-0.0300, 0.164)), "steel")

    parts.append(base)

    # ---- 弹匣（.45 25 发直匣，长而方）
    parts.extend(_mags_local((0.0, -0.044, -0.040),
                              standard=(0.034, 0.172, 0.040, 0.0, 0.0, "polymer", 3),
                              quick=(0.034, 0.118, 0.040, 0.0, 0.0, "polymer", 1),
                              extended=(0.034, 0.212, 0.040, 0.0, 0.0, "polymer", 4),
                              drum_mat="polymer"))

    # ---- 枪口装置（原厂件 = 短粗的枪口套）
    # 套筒从 z=VEC_END_Z+VEC_MZ_SLEEVE 往回套住枪管，内孔比枪管细 0.2mm（硬配合），
    # 所以枪口套与枪管在几何上真的重叠 22mm，不是贴边。
    none_part = Part("Muzzle_none")
    zr = VEC_END_Z + VEC_MZ_SLEEVE      # 套筒根部（回套在枪管上）
    zn = VEC_TIP_Z                     # 前端口
    none_part.add(lathe([
        (zr, 0.0110),
        (zr, 0.0158),
        (zr - 0.004, 0.0158),
        (zr - 0.007, 0.0146),
        (zr - 0.010, 0.0146),
        (zr - 0.013, 0.0158),
        (VEC_END_Z, 0.0158),
        (zn, 0.0158),
        (zn, 0.0132),
        (zn, 0.0050),
        (VEC_END_Z - 0.002, 0.0050),
        (VEC_END_Z - 0.002, 0.0110),
    ], segs=20, axis="z", origin=(0.0, BY), closed=True), "steel")
    none_tip = VEC_TIP_Z
    for key, (p, tip) in _muzzles_local(VEC_END_Z, BY, 0.0112, none_part,
                                        none_tip).items():
        parts.append(p)
        anchors.append(Anchor("MuzzleTip_" + key, (0.0, BY, tip)))

    # ---- 折叠短枪托：两根导轨 + 托板
    parts.append(_vector_stock("standard", 0.046, (-0.019, 0.019), "steel"))
    parts.append(_vector_stock("light", 0.032, (0.0,), "steel"))
    parts.append(_vector_stock("heavy", 0.052, (-0.021, 0.0, 0.021), "steel",
                               plate_h=0.098,
                               cheek=(0.030, 0.200, (0.034, 0.018, 0.070))))
    parts.append(_vector_stock("stock_carbon", 0.040, (-0.018, 0.018), "carbon",
                               plate_h=0.088))
    parts.append(_vector_stock("stock_precision", 0.048, (-0.020, 0.020), "steel",
                               plate_h=0.096,
                               comb=(0.048, -0.052, (0.026, 0.020, 0.076))))
    parts.append(_vector_stock("stock_sniper", 0.052, (-0.022, 0.022), "steel",
                               plate_h=0.100, hook=True,
                               comb=(0.052, -0.052, (0.030, 0.024, 0.070))))

    # ---- 前握把
    parts.extend(build_grip_variants(-0.205, VEC_HG_Y).values())

    anchors.append(Anchor("Anchor_Muzzle", (0.0, BY, VEC_TIP_Z)))
    anchors.append(Anchor("Anchor_GripRear", (0.0, -0.085, 0.075)))
    anchors.append(Anchor("Anchor_GripFront", (0.0, -0.030, -0.200)))
    anchors.append(Anchor("Anchor_Optic", (0.0, RAIL_Y + 0.0072, -0.050)))
    return parts, anchors


# ================================================================ HK UMP45（量产型）
UMP_END_Z = -0.352      # 枪管末端
UMP_TIP_Z = -0.390      # 螺纹枪口保护帽前端
UMP_HG_Y = -0.020       # 护木底面
UMP_HINGE = (0.116, 0.000)    # 折叠托铰点（托根扎进机匣尾端面 6mm）

# UMP 的折叠托是一整块朝左折的实心侧板 + 两根扁杆。
UMP_STOCK_PANEL = [
    (0.1460, 0.0220),
    (0.2700, 0.0220),
    (0.2700, -0.0250),
    (0.1900, -0.0250),
    (0.1460, -0.0060),
]

# 机身侧廓（z, y）与弹匣井外壳。
# 尾端下缘往后下方斜出去一块"握把根部座"：握把上端扎进这块座里，
# 握把与机匣下缘平顺相接（和 Vector 的机匣后塔一个道理）。
UMP_REAR = [(0.1220, 0.0415), (0.1220, -0.0480), (0.1060, -0.0680),
            (0.0800, -0.0680), (0.0500, -0.0580), (-0.0860, -0.0580),
            (-0.1100, -0.0420), (-0.1240, -0.0140), (-0.1240, 0.0260),
            (-0.1080, 0.0415)]
UMP_WELL = [(0.009, -0.028), (0.009, -0.072), (-0.085, -0.072), (-0.093, -0.028)]
UMP_WELL_W = 0.050
UMP_WELL_CUT = ((0.0, -0.054, -0.037), (0.0372, 0.046, 0.074))

# 方形护木侧廓（z, y）：上下一样方，前端收口。
# 前端面抬到 0.0300，把 .45 枪管（0.005~0.027）整个包住，不再从护木上沿穿出去。
UMP_HG = [
    (-0.1200,  0.0300),
    (-0.1200, -0.0200),
    (-0.2480, -0.0200),
    (-0.2660, -0.0090),
    (-0.2660,  0.0300),
    (-0.2600,  0.0300),
]


def _ump_stock(name, w, rails, rail_mat, plate_h=0.094, cheek=None, hook=False,
               comb=None, plate_mat="polymer"):
    """量产 UMP45 的折叠托：往左折的实心侧板 + 两根扁杆 + 托垫。

    扁杆根部直接扎进机匣尾端面（不再靠一个悬空的转轴座搭着）。
    """
    px = min(rails) - 0.007 * 0.5 - 0.004
    return _fold_stock(name, UMP_HINGE, (0.276, 0.008), w, plate_h, 0.007, 0.006,
                       rail_mat, plate_mat=plate_mat, rails=rails, cheek=cheek,
                       hook=hook, comb=comb, side_panel=(px, UMP_STOCK_PANEL),
                       boss=False)


def build_ump45_mil():
    """HK UMP45 量产型：聚合物机匣 + 方形护木 + 展开态折叠托 + 25 发直弹匣。

    与 "UMP45 · 玄鸦"（ump45x，一体消音管 + 加长匣）的几何完全分开：
    这里做的是普通黑量产枪 —— 短导轨、宽扳机护圈、细长螺纹枪口、
    往左侧折的骨架托。
    """
    parts = []
    anchors = []
    base = Part("Base")

    # ---- 机身（整块聚合物）：抛壳窗与弹匣口都真开孔
    body = Part("body")
    body.add(prism(UMP_REAR, 0.054, axis="x", bevel=0.005, segs=4), "polymer")
    ch = Part("cut")
    ch.add(box((0.0, -0.056, 0.020), (0.0372, 0.048, 0.072), bevel=0.0), "port")
    body.cut(ch, min_vol=0.45)
    cut = Part("cut")
    cut.add(box((0.0270, 0.014, -0.008), (0.014, 0.019, 0.052), bevel=0.001), "port")
    body.cut(cut, min_vol=0.6)
    base.merge(body)
    # 抛壳窗里的枪机 + 半露出的弹壳
    base.add(box((0.0205, 0.014, -0.008), (0.008, 0.017, 0.048), bevel=0.001),
             "steel_dark")
    base.add(lathe([(0.0173, 0.0048), (0.0283, 0.0048)], segs=12, axis="x",
                   origin=(0.014, 0.004)), "brass")

    # ---- 顶部短导轨（只盖住机匣中段，UMP 的导轨很短）
    _rail(base, 0.078, -0.046, RAIL_Y)

    # ---- 机匣上沿的一道棱线 + 两侧铭牌 + 分型缝 + 固定螺钉
    base.add(box((0.0, 0.0418, 0.000), (0.048, 0.0035, 0.204), bevel=0.001),
             "steel_dark")
    for s in (-1.0, 1.0):
        # 铭牌：抛壳窗下方的一块金属铭牌
        base.add(prism([(0.034, -0.017), (-0.034, -0.017), (-0.039, -0.025),
                        (0.029, -0.025)], 0.0024, axis="x",
                       at=s * 0.0274, bevel=0.0006), "accent")
        # 上下的分型缝
        base.add(box((s * 0.0282, 0.0165, 0.000), (0.0020, 0.0022, 0.200),
                     bevel=0.0), "port")
        for i in range(2):
            _screw(base, (s * 0.0286, 0.000, 0.044 - 0.084 * i), axis="x",
                   r=0.0026, h=0.0024)
        _screw(base, (s * 0.0286, -0.044, 0.084), axis="x", r=0.0026, h=0.0024)

    # ---- 弹匣井（井口 + 喇叭边）
    well = Part("well")
    well.add(prism(UMP_WELL, UMP_WELL_W, axis="x", bevel=0.003, segs=2),
             "polymer")
    ch = Part("cut")
    ch.add(box(UMP_WELL_CUT[0], UMP_WELL_CUT[1], bevel=0.0), "port")
    well.cut(ch, min_vol=0.25)
    base.merge(well)
    base.add(box((0.0, -0.072, -0.037), (0.052, 0.007, 0.086), bevel=0.002),
             "polymer")
    # 弹匣释放钮
    for s in (-1.0, 1.0):
        base.add(box((s * 0.0280, -0.050, -0.020), (0.006, 0.018, 0.024),
                     bevel=0.002), "steel_dark")

    # ---- 宽扳机护圈（UMP 的大方口护圈）+ 扳机
    _square_guard(base, 0.012, 0.056, -0.050, -0.094, width=0.014,
                  mat="polymer", hook=True)
    _trigger_blade(base, 0.034, -0.050, 0.034, angle=12.0)

    # ---- 握把（量产版的长握把，指槽更深）
    _grip(base, GRIP_POS, (0.034, 0.096, 0.046), GRIP_ANGLE,
          mat="polymer", reach=0.016, grooves=4)

    # ---- 护木：方壳 + 两侧一排椭圆通气槽 + 前端枪管螺母
    hg = Part("hg")
    hg.add(prism(UMP_HG, 0.048, axis="x", bevel=0.004, segs=4), "polymer")
    # 前端先镗出枪管孔：护木前端是套在枪管上的方管，不是敞开的方壁
    cav = Part("cav")
    cav.add(cyl((0.0, BY, -0.253), 0.0128, 0.034, axis="z", segs=20, bevel=0.0),
            "port")
    hg.cut(cav, min_vol=0.5)
    _oval_vents(hg, (-0.0244, 0.0244), 0.004,
                (-0.148, -0.180, -0.212, -0.244), 0.016, 0.020, 0.010,
                r=0.006)
    base.merge(hg)
    # 护木底面的防滑棱
    for i in range(4):
        base.add(box((0.0, UMP_HG_Y - 0.004, -0.140 - 0.028 * i),
                     (0.034, 0.006, 0.010), bevel=0.0015), "polymer")
    _bottom_rail(base, -0.156, -0.246, UMP_HG_Y)
    # 护木前端的收口护圈：套住枪管，同时压在护木前端面上
    base.add(tube((0.0, BY, -0.266), 0.0140, 0.0108, 0.016, axis="z", segs=20),
             "steel")

    # ---- 枪管 + 导气箍 + 可翻起的准星
    base.add(lathe([(-0.095, 0.0110), (UMP_END_Z, 0.0110), (UMP_END_Z, 0.0058),
                    (UMP_END_Z + 0.026, 0.0058)],
                   segs=20, axis="z", origin=(0.0, BY), cap_end=False), "steel")
    base.add(prism([(-0.0090, -0.0120), (0.0090, -0.0120), (0.0090, 0.0060),
                    (0.0050, 0.0150), (-0.0050, 0.0150), (-0.0090, 0.0060)],
                   0.030, axis="z", at=-0.238, bevel=0.0015), "steel")
    base.add(box((0.0, 0.0290, -0.3020), (0.0080, 0.0130, 0.0110),
                 bevel=0.0015), "steel_dark")

    # ---- 机匣前部的固定耳（装在护木上）
    for s in (-1.0, 1.0):
        base.add(lathe([(s * 0.0240, 0.0088), (s * 0.0330, 0.0088)], segs=12,
                       axis="x", origin=(-0.0080, -0.1000)), "steel_dark")
    # ---- 左侧拉机柄（UMP 的标志件）+ 保险拨片
    base.add(lathe([(-0.0420, 0.0062), (-0.0270, 0.0062)], segs=12, axis="x",
                   origin=(0.0240, 0.0640)), "steel")
    base.add(box((-0.0455, 0.0240, 0.0640), (0.012, 0.012, 0.013), bevel=0.002),
             "steel_dark")
    for s in (-1.0, 1.0):
        base.add(lathe([(s * 0.0250, 0.0062), (s * 0.0330, 0.0062)], segs=12,
                       axis="x", origin=(-0.012, 0.052)), "steel_dark")
        base.add(box((s * 0.0314, -0.018, 0.040), (0.005, 0.010, 0.018),
                     bevel=0.001), "steel_dark")

    # ---- 背带环 + 折叠托铰座
    base.add(tube((-0.0300, -0.008, -0.150), 0.0078, 0.0046, 0.0035, axis="x",
                  segs=12), "steel")
    base.add(prism([(0.1040, 0.0220), (0.1260, 0.0180), (0.1260, -0.0180),
                    (0.1040, -0.0220)], 0.044, axis="x", bevel=0.0025),
             "steel_dark")
    base.add(lathe([(-0.0240, 0.0098), (0.0240, 0.0098)], segs=14, axis="x",
                   origin=(0.000, 0.116)), "steel")
    for s in (-1.0, 1.0):
        base.add(lathe([(s * 0.0272 - 0.0030, 0.0116), (s * 0.0272 + 0.0030, 0.0116)],
                       segs=14, axis="x", origin=(0.000, 0.116)), "steel_dark")

    parts.append(base)

    # ---- 弹匣（.45 25 发直匣）
    parts.extend(_mags_local((0.0, -0.044, -0.037),
                              standard=(0.036, 0.168, 0.038, 2.0, 0.0, "polymer", 3),
                              quick=(0.036, 0.116, 0.038, 2.0, 0.0, "polymer", 1),
                              extended=(0.036, 0.208, 0.038, 2.0, 0.0, "polymer", 4),
                              drum_mat="polymer"))

    # ---- 枪口：螺纹保护帽（原厂件）。套筒从 z=UMP_END_Z+0.022 往回套住枪管，
    # 内孔比枪管细 0.2mm（硬配合），所以与枪管真的重叠 22mm，不是浮在前面。
    none_part = Part("Muzzle_none")
    zr = UMP_END_Z + 0.022
    none_part.add(lathe([
        (zr, 0.0098),
        (zr, 0.0132),
        (zr - 0.004, 0.0132),
        (zr - 0.007, 0.0143),
        (zr - 0.0105, 0.0143),
        (zr - 0.011, 0.0132),
        (zr - 0.0145, 0.0132),
        (zr - 0.018, 0.0143),
        (zr - 0.0215, 0.0143),
        (zr - 0.022, 0.0132),
        (zr - 0.028, 0.0122),
        (UMP_TIP_Z, 0.0122),
        (UMP_TIP_Z, 0.0050),
        (UMP_END_Z - 0.002, 0.0050),
        (UMP_END_Z - 0.002, 0.0098),
    ], segs=16, axis="z", origin=(0.0, BY), closed=True), "steel")
    none_tip = UMP_TIP_Z
    for key, (p, tip) in _muzzles_local(UMP_END_Z, BY, 0.0110, none_part,
                                        none_tip).items():
        parts.append(p)
        anchors.append(Anchor("MuzzleTip_" + key, (0.0, BY, tip)))

    # ---- 折叠托（展开态）：两根金属杆 + 左侧板 + 托板
    parts.append(_ump_stock("standard", 0.046, (-0.018, 0.018), "steel"))
    parts.append(_ump_stock("light", 0.032, (0.0,), "steel"))
    parts.append(_ump_stock("heavy", 0.052, (-0.020, 0.0, 0.020), "steel",
                            plate_h=0.100,
                            cheek=(0.006, 0.232, (0.036, 0.020, 0.074))))
    parts.append(_ump_stock("stock_carbon", 0.040, (-0.017, 0.017), "carbon",
                            plate_h=0.090))
    parts.append(_ump_stock("stock_precision", 0.048, (-0.019, 0.019), "steel",
                            plate_h=0.098,
                            comb=(0.026, -0.050, (0.028, 0.022, 0.080))))
    parts.append(_ump_stock("stock_sniper", 0.052, (-0.021, 0.021), "steel",
                            plate_h=0.104, hook=True,
                            comb=(0.030, -0.050, (0.032, 0.026, 0.074))))

    # ---- 前握把
    parts.extend(build_grip_variants(-0.200, UMP_HG_Y).values())

    anchors.append(Anchor("Anchor_Muzzle", (0.0, BY, UMP_TIP_Z)))
    anchors.append(Anchor("Anchor_GripRear", (0.0, -0.085, 0.075)))
    anchors.append(Anchor("Anchor_GripFront", (0.0, -0.034, -0.196)))
    anchors.append(Anchor("Anchor_Optic", (0.0, RAIL_Y + 0.0072, -0.030)))
    return parts, anchors


BUILDERS = {
    "mp7": build_mp7,
    "ump45": build_ump45_mil,
    "ump45x": build_ump45x,
    "vector": build_vector,
}


if __name__ == "__main__":
    import gen_weapons as L
    L.BUILDERS.update(BUILDERS)
    L.main()


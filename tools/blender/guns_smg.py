"""冲锋枪家族（MP7A1 / UMP45 / UMP45·寒鸦）的建模代码。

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

import bpy

from gen_weapons import (Anchor, Part, add_pistol_grip, add_rail, add_screw,
                         add_trigger_group, build_grip_variants, box, cyl,
                         lathe, place, prism, tube)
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

    accent=True 是 "UMP45 · 寒鸦"（ump45x）：一体式消音管 + 加长弹匣 +
    短握把（配件锁死，见 WeaponDefs.SPECIAL_ATTACHMENTS），机身加几处 accent 标记。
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

    # ---- 枪管护罩：圆筒聚合物壳 + 散热槽（寒鸦版改成封闭的消音管外壳）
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
                    (-0.135, 0.002)], 0.048, axis="x", bevel=0.004), "polymer")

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
        # ---- 寒鸦：一体式消音管（把锁死的 suppressor 配件整个罩在里面）
        can = Part("can")
        can.add(lathe([(-0.296, 0.0210), (-0.484, 0.0210), (-0.490, 0.0200),
                       (-0.490, 0.0060), (-0.486, 0.0060), (-0.486, 0.0170),
                       (-0.300, 0.0170)],
                      segs=32, axis="z", origin=(0.0, BY)), "steel_dark")
        base.merge(can)
        # 醒目标记：机身铭牌 + 护罩识别环 + 消音管识别环
        base.add(box((0.0286, 0.004, 0.070), (0.0018, 0.013, 0.062), bevel=0.0006),
                 "accent")
        base.add(box((-0.0286, 0.004, 0.070), (0.0018, 0.013, 0.062), bevel=0.0006),
                 "accent")
        base.add(tube((0.0, BY, -0.268), 0.0206, 0.0190, 0.008, axis="z", segs=28),
                 "accent")
        base.add(tube((0.0, BY, -0.470), 0.0219, 0.0198, 0.010, axis="z", segs=32),
                 "accent")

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
    """UMP45 · 寒鸦：一体式消音管 + 加长弹匣 + 短握把 + accent 标记。"""
    return build_ump45(accent=True)


BUILDERS = {
    "mp7": build_mp7,
    "ump45": build_ump45,
    "ump45x": build_ump45x,
}

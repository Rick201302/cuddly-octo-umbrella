"""霰弹枪家族（Benelli M4 / SPAS-12）的建模代码。

由 tools/blender/gen_all.py 统一调用：
    blender.exe --background --python tools/blender/gen_all.py -- m4s90 spas12

坐标、节点命名、材质名全部沿用 tools/blender/gen_weapons.py 的约定：
x 右、y 上、z 朝后，枪口朝 -z，单位米。

长度按旧程序化模型（scripts/weapons/weapon_model.gd 的 _build_shotgun）建模，
**不乘 def.model_len** —— Godot 侧会把整把枪沿 z 拉伸（weapon_model._build_glb）。
所以托桥高度、枪管轴高度、枪管末端 z、握把位置、握点全部照旧模型抄。

旧模型基准（style "shotgun"，两把枪共用同一套锚点）：
    机匣      z -0.130..0.170，顶面 y 0.048
    枪管轴    y 0.020（机匣段 r=0.017，要托住前准星座），枪管末端 z -0.560
    枪口标记  z -0.580（_muzzle_z("shotgun")）
    托桥      顶面 y 0.065 —— iron_ak 的后照门底座在 y=0.058，没有托桥瞄具就悬空
    握把      (0,-0.090,0.118)，尺寸 (0.034,0.095,0.044)，后倾 16°
    握点      (0,-0.09,0.10) / (0,-0.035,-0.24)
    前准星座  z -0.40，底面 y 0.036 —— 那一段枪管顶面必须够高托住它

与旧模型的一处有意差别：旧模型把抛壳窗和底部装填口画成贴在外壳上的黑片，
这里改成真开孔（单独建 Part → cut → merge 回主体）。

霰弹枪不建 Mag_* / Grip_* 节点：管仓供弹、没有可换弹匣，前握把就是泵动护木。
"""

import math

from gen_weapons import (Anchor, Part, add_pistol_grip, add_screw,
                         add_trigger_group, box, build_muzzle_variants, cyl,
                         fixed_stock_variants, lathe, place, prism, rounded_rect,
                         tube)
from guns_ak import _scale_radial
from guns_ar import _muzzles


# ================================================================ 公共件
def _shell_bridge(part, x=-0.033, z0=0.030):
    """左侧弹壳桥：托板 + 四发露在外面的黄铜弹壳（旧模型同款）。"""
    part.add(box((x, -0.001, z0), (0.006, 0.030, 0.150), bevel=0.001), "polymer")
    for i in range(4):
        part.add(cyl((x - 0.003, 0.002, z0 - 0.055 + 0.036 * i), 0.0075, 0.034,
                     axis="z", segs=12), "brass")


def _sling_swivel(part, pos):
    """背带环：孔轴朝 X。"""
    part.add(tube(pos, 0.0075, 0.0045, 0.003, axis="x", segs=14), "steel")


def _m4_muzzle(z0, by):
    """M4 原厂枪口：螺纹保护环 + 出弹口内孔（照旧模型：外径 38mm）。"""
    p = Part("Muzzle_none")
    p.add(tube((0.0, by, z0 - 0.006), 0.0190, 0.0062, 0.020, axis="z", segs=24),
          "steel")
    p.add(tube((0.0, by, z0 + 0.008), 0.0165, 0.0062, 0.010, axis="z", segs=24),
          "steel_dark")
    return p


def _spas_muzzle(z0, by):
    """SPAS-12 原厂制退器：粗筒 + 四条竖向泄压槽 + 前端出弹口环。"""
    p = Part("Muzzle_none")
    # 一整段闭合回转体（外壁 + 前端倒角 + 内孔壁）。不能用两段管子叠：
    # 两段共用同一个内孔半径会做出重合面，EXACT 布尔会直接把这件东西吃掉。
    p.add(lathe([(z0 - 0.036, 0.0092), (z0 - 0.036, 0.0180), (z0 - 0.030, 0.0215),
                 (z0 - 0.008, 0.0215), (z0, 0.0195), (z0, 0.0092)],
                segs=24, axis="z", origin=(0.0, by), closed=True), "steel")
    cut = Part("cut")
    for i in range(4):
        a = math.radians(45.0 + 90.0 * i)
        cut.add(box((0.0170 * math.cos(a), by + 0.0170 * math.sin(a), z0 - 0.018),
                    (0.018, 0.005, 0.022), bevel=0.0,
                    rot=(0.0, 0.0, math.degrees(a))), "port")
    p.cut(cut, min_vol=0.5)
    return p


def _muzzle_set(muzzle_z, by, barrel_r, scale, factory_part, factory_tip):
    """枪口装置全集：库函数生成 8 种，再按枪管粗细径向放大一圈。"""
    out = _muzzles(muzzle_z, by, barrel_r, factory_part, factory_tip)
    for key, (p, _tip) in out.items():
        if key != "none":
            _scale_radial(p, scale, by)
    return out


# ================================================================ Benelli M4
def build_m4s90():
    """Benelli M4：长枪管 + 下挂弹管 + 泵动护木 + 固定托 + 侧弹壳桥。"""
    parts = []
    anchors = []
    BY = 0.020          # 枪管轴线高度（旧模型 barrel center y=0.020）
    MUZZLE_Z = -0.560   # 枪管末端（旧模型枪管前端 -0.560）

    base = Part("Base")

    # ---- 机匣（钢）：右侧抛壳窗真开孔
    recv = Part("recv")
    recv.add(prism([(0.170, 0.030), (0.166, 0.048), (-0.126, 0.048), (-0.130, 0.038),
                    (-0.130, -0.006), (0.166, -0.006), (0.170, 0.014)],
                   0.058, axis="x", bevel=0.003, segs=2), "steel")
    cut = Part("cut")
    cut.add(box((0.029, 0.020, 0.020), (0.014, 0.020, 0.070), bevel=0.001), "port")
    recv.cut(cut, min_vol=0.6)
    base.merge(recv)
    # 抛壳窗里的机匣 + 半露出的黄铜弹壳
    base.add(box((0.0205, 0.020, 0.020), (0.008, 0.016, 0.060), bevel=0.001),
             "steel_dark")
    base.add(cyl((0.0225, 0.020, 0.040), 0.0050, 0.012, axis="x", segs=12), "brass")
    # 机匣铆钉
    for z in (-0.100, -0.040, 0.090, 0.140):
        for s in (-1.0, 1.0):
            add_screw(base, (s * 0.0295, 0.010, z), axis="x", r=0.003, h=0.002)

    # ---- 下机匣 + 底部装填口（真开孔）
    lower = Part("lower")
    lower.add(prism([(0.162, -0.004), (0.162, -0.048), (-0.100, -0.048),
                     (-0.100, -0.004)], 0.052, axis="x", bevel=0.0025, segs=2),
              "steel")
    cut = Part("cut")
    cut.add(box((0.0, -0.048, 0.030), (0.026, 0.008, 0.080), bevel=0.0), "port")
    lower.cut(cut, min_vol=0.6)
    base.merge(lower)

    # ---- 后照门托桥：iron_ak 的后照门底座在 y=0.058，没有它瞄具就悬空
    base.add(prism([(0.146, 0.065), (0.030, 0.065), (0.025, 0.058), (0.025, 0.045),
                    (0.146, 0.045)], 0.030, axis="x", bevel=0.002), "steel")

    # ---- 扳机组 + 握把（旧模型基准，不能挪）
    add_trigger_group(base, 0.005, 0.085, -0.048, -0.082)
    add_pistol_grip(base, (0.0, -0.090, 0.118), (0.034, 0.095, 0.044), 16.0,
                    mat="polymer", reach=0.012)
    # 左侧快慢机
    base.add(cyl((-0.0285, -0.014, 0.108), 0.0060, 0.006, axis="x", segs=12),
             "steel_dark")
    base.add(box((-0.0310, -0.020, 0.117), (0.004, 0.008, 0.020), bevel=0.0012,
                 rot=(-20.0, 0.0, 0.0)), "steel_dark")

    # ---- 左侧弹壳桥 + 四发黄铜弹壳
    _shell_bridge(base)

    # ---- 枪管：机匣段 r=0.017（托住前准星座），穿过枪管箍后收细到 0.013。
    # 收细的台阶挪到 z=-0.452（箍内），箍本身不再露在外面的枪管上下虚浮
    barrel = [(-0.112, 0.0170), (-0.444, 0.0170), (-0.452, 0.0130),
              (MUZZLE_Z, 0.0130), (MUZZLE_Z, 0.0060), (MUZZLE_Z + 0.030, 0.0060)]
    base.add(lathe(barrel, segs=24, axis="z", origin=(0.0, BY), cap_end=False),
             "steel")

    # ---- 下挂弹管（管仓）：后端插进机匣，前端圆头；弹管帽（散热刻度）
    mag_tube = [(-0.120, 0.0130), (-0.496, 0.0130), (-0.512, 0.0090), (-0.520, 0.0)]
    base.add(lathe(mag_tube, segs=20, axis="z", origin=(0.0, -0.020),
                   cap_end=False), "steel")
    # 弹管帽：带 3 道环槽的端帽，泵动到最前时正好顶住它（真枪的定位点）
    base.add(lathe([(-0.486, 0.0126), (-0.486, 0.0152), (-0.497, 0.0152),
                    (-0.497, 0.0120), (-0.505, 0.0120), (-0.505, 0.0088)],
                   segs=16, axis="z", origin=(0.0, -0.020), cap_end=False), "steel_dark")

    # ---- 枪管箍：横截面贴合枪管与弹管的外形（上圆下圆、中间收腰），
    # 不再是一个罩在上面的圆角方块——旧版正因为它比两根管都大又没对齐，
    # 侧视看起来整块悬在弹管下方。
    band = Part("band")
    band.add(prism([(-0.0162, 0.0200), (-0.0162, 0.0085), (-0.0130, 0.0005),
                    (0.0130, 0.0005), (0.0162, 0.0085), (0.0162, 0.0200),
                    (0.0130, 0.0280), (-0.0130, 0.0280)],
                   0.042, axis="z", at=-0.440, bevel=0.0012), "steel")
    base.merge(band)

    # ---- 泵动护木：包住枪管与弹管的聚合物护木。
    # 截面上肩贴合枪管、下肩贴合弹管，中间收腰，两侧带指槽——泵动护木跟两根管
    # 有明确的贴合关系，不再是"一块塑料套在枪上"。
    hg = Part("hg")
    hp = [(-0.030, 0.014), (-0.030, -0.022), (-0.026, -0.042), (-0.015, -0.052),
          (0.015, -0.052), (0.026, -0.042), (0.030, -0.022), (0.030, 0.014),
          (0.014, 0.034), (-0.014, 0.034)]
    hg.add(prism(hp, 0.184, axis="z", at=-0.288, bevel=0.004, segs=2), "polymer")
    cav = Part("cav")
    cav.add(prism([(-0.021, 0.010), (-0.021, -0.018), (-0.018, -0.034),
                   (-0.010, -0.042), (0.010, -0.042), (0.018, -0.034),
                   (0.021, -0.018), (0.021, 0.010), (0.010, 0.026), (-0.010, 0.026)],
                  0.208, axis="z", at=-0.288, bevel=0.0), "port")
    hg.cut(cav, min_vol=0.2)
    # 侧面 5 组指槽（真开孔）+ 底部 5 条抓握槽
    slots = Part("slots")
    for i in range(5):
        z = -0.222 - 0.030 * i
        for s in (-1.0, 1.0):
            slots.add(box((s * 0.031, -0.012, z), (0.012, 0.030, 0.016),
                          bevel=0.0035), "port")
        slots.add(box((0.0, -0.050, z), (0.030, 0.010, 0.014), bevel=0.003),
                  "port")
    hg.cut(slots, min_vol=0.5)
    # 护木顶端两道防滑凸棱（泵动时手掌压住的位置）：横跨顶面、贴着两侧肩部，
    # 不能比护木本身宽，否则从上方看像两根浮空的横杆
    for z in (-0.212, -0.362):
        hg.add(box((0.0, 0.0330, z), (0.056, 0.0038, 0.009), bevel=0.0012),
               "polymer")
    base.merge(hg)

    # ---- 聚合物托护罩（机匣后上方那段覆铜拖尾，M4 的标志性轮廓）
    base.add(prism([(0.170, 0.048), (0.170, 0.040), (0.196, 0.030), (0.214, 0.030),
                    (0.222, 0.036), (0.222, 0.048)], 0.044, axis="x", at=0.0,
                   bevel=0.002), "polymer")

    # 护木前端的钢箍 + 前背带环
    base.add(tube((0.0, -0.004, -0.382), 0.0264, 0.0180, 0.008, axis="z", segs=20),
             "steel")
    _sling_swivel(base, (-0.026, -0.014, -0.400))
    parts.append(base)

    # ---- 枪口装置（原厂件 = 螺纹保护环）
    muzzles = _muzzle_set(MUZZLE_Z, BY, 0.0130, 1.25,
                           _m4_muzzle(MUZZLE_Z, BY), MUZZLE_Z - 0.020)
    for key, (p, tip) in muzzles.items():
        parts.append(p)
        anchors.append(Anchor("MuzzleTip_" + key, (0.0, BY, tip)))

    # ---- 固定托：标准/轻/重/碳纤/精准/狙击 六个变体
    m4_stock = [(0.156, 0.040), (0.156, -0.020), (0.196, -0.024), (0.206, -0.033),
                (0.358, -0.033), (0.366, -0.024), (0.366, 0.040), (0.330, 0.043),
                (0.206, 0.043)]
    for key, p in fixed_stock_variants(0.156, m4_stock, 0.044, "polymer",
                                       plate_mat="rubber").items():
        # 钢制托颈（照旧模型）+ 贴腮（标准托才有，其余变体库函数自带）
        p.add(box((0.0, 0.010, 0.180), (0.040, 0.060, 0.050), bevel=0.002), "steel")
        if key == "standard":
            p.add(box((0.0, 0.045, 0.300), (0.036, 0.018, 0.110), bevel=0.003),
                  "polymer")
        parts.append(p)

    anchors.append(Anchor("Anchor_Muzzle", (0.0, BY, -0.580)))
    anchors.append(Anchor("Anchor_GripRear", (0.0, -0.09, 0.10)))
    anchors.append(Anchor("Anchor_GripFront", (0.0, -0.035, -0.24)))
    anchors.append(Anchor("Anchor_Optic", (0.0, 0.070, 0.08)))
    return parts, anchors


# ================================================================ SPAS-12
def build_spas12():
    """SPAS-12：粗壮机匣 + 通风护罩 + 竖槽制退器 + 折叠框枪托。"""
    parts = []
    anchors = []
    BY = 0.020          # 枪管轴线高度（同 M4，前准星座要托在同一高度上）
    MUZZLE_Z = -0.546   # 枪管末端（比 M4 短，护罩更靠前）

    base = Part("Base")

    # ---- 机匣（钢）：比 M4 更粗壮，右侧抛壳窗真开孔
    recv = Part("recv")
    recv.add(prism([(0.176, 0.032), (0.172, 0.048), (-0.128, 0.048), (-0.132, 0.038),
                    (-0.132, -0.004), (0.172, -0.004), (0.176, 0.014)],
                   0.062, axis="x", bevel=0.003, segs=2), "steel")
    cut = Part("cut")
    cut.add(box((0.031, 0.020, 0.024), (0.014, 0.020, 0.064), bevel=0.001), "port")
    recv.cut(cut, min_vol=0.6)
    base.merge(recv)
    base.add(box((0.0225, 0.020, 0.024), (0.008, 0.016, 0.054), bevel=0.001),
             "steel_dark")
    base.add(cyl((0.0245, 0.020, 0.040), 0.0050, 0.012, axis="x", segs=12), "brass")
    for z in (-0.104, -0.040, 0.096, 0.146):
        for s in (-1.0, 1.0):
            add_screw(base, (s * 0.0315, 0.010, z), axis="x", r=0.003, h=0.002)

    # ---- 顶部受弹机盖（SPAS 的大盖板 + 三道加强筋）
    base.add(prism([(-0.026, 0.046), (-0.025, 0.054), (-0.012, 0.058), (0.012, 0.058),
                    (0.025, 0.054), (0.026, 0.046)], 0.250, axis="z", at=0.020,
                   bevel=0.0015, segs=2), "steel")
    for i in range(3):
        base.add(box((0.0, 0.0585, -0.060 + 0.060 * i), (0.030, 0.0022, 0.006),
                     bevel=0.0006), "steel")

    # ---- 下机匣 + 底部装填闸门（真开孔）
    lower = Part("lower")
    lower.add(prism([(0.168, -0.004), (0.168, -0.048), (-0.106, -0.048),
                     (-0.106, -0.004)], 0.056, axis="x", bevel=0.003, segs=2),
              "steel")
    cut = Part("cut")
    cut.add(box((0.0, -0.048, 0.030), (0.030, 0.008, 0.084), bevel=0.0), "port")
    lower.cut(cut, min_vol=0.6)
    base.merge(lower)

    # ---- 后照门托桥（和 M4 同一个高度基准，iron_ak 后照门底座在 y=0.058）
    base.add(prism([(0.146, 0.065), (0.030, 0.065), (0.025, 0.058), (0.025, 0.045),
                    (0.146, 0.045)], 0.034, axis="x", bevel=0.002), "steel")

    # ---- 转轮式切换杆：SPAS-12 的辨识特征之一（泵动 / 半自动导气切换），
    # 盖板右侧一个带指示缺口的钢盘 + 连杆，机械结构一眼可见。
    base.add(cyl((0.0, 0.050, -0.020), 0.0175, 0.012, axis="y", segs=18), "steel")
    base.add(cyl((0.0, 0.057, -0.020), 0.0105, 0.010, axis="y", segs=14),
             "steel_dark")
    base.add(box((0.0, 0.0625, -0.020), (0.0035, 0.0025, 0.0155), bevel=0.0),
             "accent")
    base.add(box((0.014, 0.047, -0.052), (0.006, 0.006, 0.048), bevel=0.0012),
             "steel_dark")

    # ---- 扳机组 + 握把（旧模型基准，不能挪）
    add_trigger_group(base, 0.005, 0.085, -0.048, -0.082)
    add_pistol_grip(base, (0.0, -0.090, 0.118), (0.034, 0.095, 0.044), 16.0,
                    mat="polymer", reach=0.012)
    # 左侧快慢机（SPAS 的选择杆更大）
    base.add(cyl((-0.0305, -0.014, 0.104), 0.0065, 0.006, axis="x", segs=12),
             "steel_dark")
    base.add(box((-0.0335, -0.022, 0.114), (0.004, 0.010, 0.026), bevel=0.0012,
                 rot=(-20.0, 0.0, 0.0)), "steel_dark")

    # ---- 折叠托铰链座（在机匣后端左侧，托折起来时贴这上面）
    base.add(box((0.0, 0.008, 0.172), (0.050, 0.052, 0.030), bevel=0.002),
             "steel_dark")

    # ---- 枪管 + 弹管（都在护罩里面）
    barrel = [(-0.112, 0.0145), (MUZZLE_Z, 0.0145), (MUZZLE_Z, 0.0060),
              (MUZZLE_Z + 0.030, 0.0060)]
    base.add(lathe(barrel, segs=24, axis="z", origin=(0.0, BY), cap_end=False),
             "steel")
    mag_tube = [(-0.120, 0.0100), (-0.486, 0.0100), (-0.500, 0.0070), (-0.506, 0.0)]
    base.add(lathe(mag_tube, segs=18, axis="z", origin=(0.0, -0.017),
                   cap_end=False), "steel")
    # 弹管帽 + 帽上的卡环（管仓前端，护罩外面能看见）
    base.add(lathe([(-0.478, 0.0096), (-0.478, 0.0122), (-0.492, 0.0122),
                    (-0.492, 0.0092), (-0.506, 0.0092)], segs=16, axis="z",
                   origin=(0.0, -0.017), cap_end=False), "steel_dark")

    # ---- 散热护罩：八点截面，把枪管与弹管一起罩住；
    # 每侧 4×3 个长条散热孔真开孔，从前段的大孔到后段的小孔逐级收窄。
    shr = Part("shr")
    shr.add(prism([(-0.026, -0.030), (-0.019, -0.036), (0.019, -0.036), (0.026, -0.030),
                   (0.026, 0.030), (0.019, 0.037), (-0.019, 0.037), (-0.026, 0.030)],
                  0.404, axis="z", at=-0.338, bevel=0.0025, segs=2), "steel")
    cav = Part("cav")
    cav.add(prism([(-0.020, -0.026), (-0.015, -0.030), (0.015, -0.030), (0.020, -0.026),
                   (0.020, 0.026), (0.015, 0.031), (-0.015, 0.031), (-0.020, 0.026)],
                  0.420, axis="z", at=-0.338, bevel=0.0), "port")
    # 同上：护罩掏空后体积剩三成，阈值放到 0.2
    shr.cut(cav, min_vol=0.2)
    slots = Part("slots")
    for i, gz in enumerate((-0.190, -0.270, -0.350, -0.455)):
        ln = 0.050 if i < 3 else 0.040
        for sy in (0.019, 0.002, -0.014):
            for s in (-1.0, 1.0):
                slots.add(box((s * 0.026, sy, gz), (0.014, 0.009, ln),
                              bevel=0.0025), "port")
    shr.cut(slots, min_vol=0.5)
    # 护罩顶部 3 组对穿孔（真枪护罩的散热孔，从正上方能看见底下的枪管）
    tops = Part("tops")
    for gz in (-0.210, -0.290, -0.370):
        tops.add(box((0.0, 0.036, gz), (0.026, 0.008, 0.026), bevel=0.004), "port")
    shr.cut(tops, min_vol=0.5)
    base.merge(shr)
    # 护罩前后端的加强钢环 + 供弹管与弹管之间的连杆
    base.add(tube((0.0, 0.002, -0.530), 0.0250, 0.0165, 0.009, axis="z", segs=20),
             "steel")
    base.add(tube((0.0, 0.002, -0.144), 0.0250, 0.0165, 0.008, axis="z", segs=20),
             "steel")
    _sling_swivel(base, (-0.026, -0.020, -0.180))
    parts.append(base)

    # ---- 枪口装置（原厂件 = 竖槽制退器）
    muzzles = _muzzle_set(MUZZLE_Z, BY, 0.0145, 1.35,
                           _spas_muzzle(MUZZLE_Z, BY), MUZZLE_Z - 0.034)
    for key, (p, tip) in muzzles.items():
        parts.append(p)
        anchors.append(Anchor("MuzzleTip_" + key, (0.0, BY, tip)))

    # ---- 可折叠枪托：标准/轻/重/碳纤/精准/狙击 六个变体
    spas_stock = [(0.166, 0.036), (0.166, -0.012), (0.200, -0.018), (0.330, -0.018),
                  (0.346, -0.010), (0.346, 0.026), (0.320, 0.032), (0.200, 0.032)]
    for key, p in fixed_stock_variants(0.166, spas_stock, 0.040, "steel",
                                       plate_mat="rubber").items():
        # 折叠框的横向连杆（各变体共用，标出"可折叠"的骨架造型）
        p.add(box((0.0, 0.010, 0.250), (0.030, 0.010, 0.150), bevel=0.002),
              "steel_dark")
        parts.append(p)

    anchors.append(Anchor("Anchor_Muzzle", (0.0, BY, -0.580)))
    anchors.append(Anchor("Anchor_GripRear", (0.0, -0.09, 0.10)))
    anchors.append(Anchor("Anchor_GripFront", (0.0, -0.035, -0.24)))
    anchors.append(Anchor("Anchor_Optic", (0.0, 0.070, 0.08)))
    return parts, anchors


# ================================================================ 导出
BUILDERS = {
    "m4s90": build_m4s90,
    "spas12": build_spas12,
}

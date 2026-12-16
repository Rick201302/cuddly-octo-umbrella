"""精确射手步枪家族（M110 SASS / MK14 / MK14·猎手）的建模代码。

由 tools/blender/gen_all.py 统一调用：
    blender.exe --background --python tools/blender/gen_all.py -- m110 dmr dmrx

坐标、节点命名、材质名全部沿用 tools/blender/gen_weapons.py 的约定：
x 右、y 上、z 朝后，枪口朝 -z，单位米。

长度按旧程序化模型（scripts/weapons/weapon_model.gd 的 _build_sniper）建模，**不乘
def.model_len** —— Godot 侧会把整把枪沿 z 拉伸（weapon_model._build_glb）。
所以导轨高度、枪管轴高度、枪口 z、握把位置、握点全部照旧模型抄，瞄具和双手 IK 才不会错位。

旧模型基准：导轨 0.046、枪管轴 0.016、枪管末端 -0.694、制退器前端 -0.750、
握把 (0,-0.09,0.14)、握点 (0,-0.09,0.10) / (0,-0.04,-0.34)。

与旧模型的一处有意差别：旧模型把弹匣井放在了扳机护圈正上方（弹匣穿过护圈），
这里把弹匣井挪到扳机护圈前面。弹匣节点的 z 不参与任何 IK 与换弹动画
（控制器只按 meta base_y 上下移动它），所以不影响手感。
"""

import math

import bpy

from gen_weapons import (Anchor, Part, add_pin, add_pistol_grip, add_rail,
                         add_screw, add_trigger_group, build_grip_variants,
                         build_muzzle_variants, box, cyl, lathe, mag_drum,
                         mag_stick, place, prism, tube)
from guns_ar import _mags, _muzzles


BY = 0.016          # 枪管轴线高度
RAIL_Y = 0.046      # 机匣顶面
MUZZLE_Z = -0.694   # 枪管末端
TIP_Z = -0.750      # 原厂枪口装置的出弹口

GRIP_POS = (0.0, -0.090, 0.140)
GRIP_SIZE = (0.034, 0.095, 0.046)
GRIP_ANGLE = 14.0
MAG_Z = 0.002       # 弹匣井中心（扳机护圈前面）
MAG_TOP_Y = -0.049  # 匣口顶面（含 16mm 插入段）


# ================================================================ 通用小工具
def _bipod(part, z, y_top, mat="steel"):
    """折收式两脚架：导轨夹座 + 铰链 + 两段外撇的内外腿 + 橡胶脚垫 + 收纳时的并腿位置。

    y_top 是护木底面高度。内腿细、外腿粗（像真枪的内外伸缩管），腿间有横撑，
    夹座下有短导轨块把腿根和护木连起来，避免腿根悬空。
    """
    # 夹座（压在护木底面上的皮卡汀尼夹块，内侧一块伸进护木底面）
    part.add(box((0.0, y_top - 0.007, z), (0.032, 0.014, 0.042), bevel=0.002), "steel_dark")
    part.add(box((0.0, y_top + 0.001, z), (0.020, 0.004, 0.052), bevel=0.001), mat)
    # 铰链横轴
    part.add(cyl((0.0, y_top - 0.018, z), 0.0052, 0.038, axis="x", segs=10), "steel_dark")
    for s in (-1.0, 1.0):
        # 内腿（细）：从铰链往下外撇 12°
        inner = box((0.0, 0.0, 0.0), (0.0050, 0.058, 0.0050), bevel=0.0008, segs=1)
        place(inner, rot=(0.0, 0.0, s * 12.0), move=(s * 0.0135, y_top - 0.046, z))
        part.add(inner, mat)
        # 外腿（粗）：接内腿，再外撇到 24°
        outer = box((0.0, 0.0, 0.0), (0.0075, 0.052, 0.0075), bevel=0.0010, segs=1)
        place(outer, rot=(0.0, 0.0, s * 24.0), move=(s * 0.0300, y_top - 0.098, z))
        part.add(outer, mat)
        # 内外腿套接管箍
        part.add(tube((s * 0.0295, y_top - 0.0720, z), 0.0058, 0.0040, 0.008, axis="y",
                      segs=10), "steel_dark")
        # 脚垫：橡胶块 + 底面钢片
        part.add(box((s * 0.0425, y_top - 0.1275, z), (0.014, 0.009, 0.020), bevel=0.002,
                     segs=1), "rubber")
        part.add(box((s * 0.0425, y_top - 0.1330, z), (0.013, 0.003, 0.018), bevel=0.0008,
                     segs=1), "steel_dark")
        # 腿上的限位卡箍
        part.add(box((s * 0.0210, y_top - 0.0620, z), (0.010, 0.005, 0.006), bevel=0.0008,
                     segs=1), "steel_dark")
    # 腿间横撑（收拢时把两腿并住的弹簧杆）
    part.add(cyl((0.0, y_top - 0.0800, z + 0.007), 0.0024, 0.032, axis="x", segs=8),
             "steel_dark")


def _stocks(prof, width, hole=None, mat="polymer", plate_mat="steel_dark", skin=None):
    """固定枪托的六个变体。prof 是标准托的侧视轮廓 (z, y)；hole 是拇指孔轮廓。"""
    out = {}
    z0 = min(z for (z, _) in prof)
    z_max = max(z for (z, _) in prof)
    y_lo = min(y for (_, y) in prof)
    y_hi = max(y for (_, y) in prof)
    mid_z = (z0 + z_max) * 0.5
    mid_y = (y_lo + y_hi) * 0.5

    def plate(p, w, pad):
        p.add(box((0.0, mid_y, z_max + 0.005), (w + 0.004, y_hi - y_lo + 0.004, 0.014),
                  bevel=0.003), pad)

    def body(name, w, m, hol=None, cheek=None, hook=False):
        p = Part("Stock_" + name)
        p.add(prism(prof, w, axis="x", bevel=0.005, segs=2), m)
        if hol is not None:
            c = Part("cut")
            c.add(prism(hol, w + 0.02, axis="x", bevel=0.0), "port")
            p.cut(c)
        if cheek is not None:
            p.add(box(cheek[0], cheek[1], bevel=0.004), skin or "polymer")
        if hook:
            p.add(box((0.0, y_lo - 0.006, z_max - 0.030), (w * 0.7, 0.016, 0.050),
                      bevel=0.003), "steel_dark")
        return p

    def skeleton(name, rod_mat, w):
        q = Part("Stock_" + name)
        for s in (-1.0, 1.0):
            q.add(box((s * 0.012, mid_y + 0.014, mid_z), (0.006, 0.014, z_max - z0),
                      bevel=0.0015), rod_mat)
        q.add(box((0.0, mid_y, z_max - 0.004), (w, y_hi - y_lo, 0.012), bevel=0.003),
              rod_mat)
        plate(q, w, "rubber")
        return q

    p = body("standard", width, mat, hole)
    plate(p, width, plate_mat)
    out["standard"] = p
    out["light"] = skeleton("light", "steel", 0.038)
    out["stock_carbon"] = skeleton("stock_carbon", "carbon", 0.036)

    p = body("heavy", width + 0.006, skin or "polymer", None,
             cheek=((0.0, y_hi + 0.006, mid_z), (width * 0.8, 0.014, (z_max - z0) * 0.6)))
    plate(p, width + 0.6e-2 + 0.0, "rubber")
    out["heavy"] = p

    p = body("stock_precision", width + 0.002, skin or "polymer", None,
             cheek=((0.0, y_hi + 0.012, mid_z - 0.01),
                    (width * 0.75, 0.024, (z_max - z0) * 0.55)))
    plate(p, width + 0.002, "rubber")
    out["stock_precision"] = p

    p = body("stock_sniper", width + 0.008, skin or "polymer", None,
             cheek=((0.0, y_hi + 0.014, mid_z - 0.01),
                    (width * 0.8, 0.028, (z_max - z0) * 0.6)), hook=True)
    plate(p, width + 0.008, "rubber")
    out["stock_sniper"] = p
    return out


def _anchors(parts, anchors, muzzle_variants):
    for key, (p, tip) in muzzle_variants.items():
        parts.append(p)
        anchors.append(Anchor("MuzzleTip_" + key, (0.0, BY, tip)))
    anchors.append(Anchor("Anchor_Muzzle", (0.0, BY, TIP_Z)))
    anchors.append(Anchor("Anchor_GripRear", (0.0, -0.09, 0.10)))
    anchors.append(Anchor("Anchor_GripFront", (0.0, -0.04, -0.34)))
    anchors.append(Anchor("Anchor_Optic", (0.0, RAIL_Y + 0.0072, -0.05)))


def _lower_receiver(base, width=0.048, mag_front=-0.0405, mag_rear=0.0445):
    """下机匣 + 弹匣井（弹匣井在扳机护圈前面）。"""
    base.add(prism([(0.184, 0.000), (0.184, -0.026), (0.160, -0.046), (0.046, -0.046),
                    (mag_rear, -0.065), (mag_front, -0.065), (mag_front - 0.002, -0.046),
                    (-0.130, -0.040), (-0.136, -0.006), (-0.110, -0.006), (-0.110, 0.000)],
                   width, axis="x", bevel=0.0025, segs=2), "steel")
    # 弹匣井口加强圈
    base.add(prism([(mag_rear + 0.002, -0.058), (mag_rear, -0.066),
                    (mag_front, -0.066), (mag_front - 0.002, -0.058)],
                   width + 0.002, axis="x", bevel=0.002), "steel")


def _fire_controls(base, width=0.048):
    """扳机组 + 握把 + 两侧快慢机 + 弹匣释放钮 + 前后销。"""
    add_trigger_group(base, 0.052, 0.112, -0.046, -0.084)
    add_pistol_grip(base, GRIP_POS, GRIP_SIZE, GRIP_ANGLE, mat="polymer", reach=0.012)
    for s in (-1.0, 1.0):
        base.add(cyl((s * (width * 0.5 + 0.0025), -0.010, 0.150), 0.0065, 0.006,
                     axis="x", segs=14), "steel_dark")
        base.add(box((s * (width * 0.5 + 0.005), -0.016, 0.159), (0.004, 0.008, 0.022),
                     bevel=0.0012, rot=(-20.0, 0.0, 0.0)), "steel_dark")
        # 上下机匣接缝暗线
        base.add(box((s * (width * 0.5 + 0.0005), -0.005, 0.020), (0.0012, 0.0018, 0.280),
                     bevel=0.0), "port")
    base.add(cyl((-(width * 0.5 + 0.0025), -0.022, 0.062), 0.0058, 0.006, axis="x",
                 segs=14), "steel_dark")
    add_pin(base, (0.0, -0.018, 0.168), r=0.0038, h=width + 0.004)
    add_pin(base, (0.0, -0.020, -0.118), r=0.0038, h=width + 0.004)


# ================================================================ M110 SASS
def _m110_brake(z0, by):
    """M110 原厂制退器：粗筒 + 三道环面加强圈 + 两侧各三个大泄气口 + 顶部泄气槽。

    体积和出弹口位置不变（锚点 z0-0.056 不动），只是把外壳做出环带起伏与
    真正的通孔，近景不再是一根光滑管子。
    """
    p = Part("Muzzle_none")
    p.add(lathe([(z0 - 0.056, 0.0142), (z0 - 0.050, 0.0152), (z0 - 0.008, 0.0152),
                 (z0, 0.0142)], segs=24, axis="z", origin=(0.0, by),
                cap_start=True, cap_end=True), "steel")
    # 环面加强圈（让筒身有起伏；必须落在两道泄气口之间，压在口上会让
    # EXACT 布尔把结果判成零体积而退回未开孔几何）
    for z in (z0 - 0.028,):
        p.add(tube((0.0, by, z), 0.0166, 0.0148, 0.005, axis="z", segs=20), "steel")
    c = Part("cut")
    for s in (-1.0, 1.0):
        for i in range(2):
            c.add(box((s * 0.0120, by, z0 - 0.020 - 0.016 * i), (0.010, 0.019, 0.0095),
                      bevel=0.0), "port")
    for i in range(2):
        c.add(box((0.0, by + 0.0120, z0 - 0.020 - 0.016 * i), (0.015, 0.009, 0.007),
                  bevel=0.0), "port")
    p.cut(c)
    return p, z0 - 0.056


def build_m110():
    """M110 SASS：AR-10 骨架 + 全长四面导轨护木 + PRS 固定托 + 两脚架。"""
    parts = []
    anchors = []
    base = Part("Base")

    # ---- 上机匣（钢）：平顶 + 尾部圆角，抛壳窗真开孔
    upper = Part("upper")
    upper.add(prism([(0.180, 0.026), (0.176, 0.040), (0.166, 0.042), (-0.190, 0.042),
                     (-0.190, -0.004), (-0.110, -0.004), (-0.110, -0.008), (0.172, -0.008),
                     (0.180, 0.000)], 0.052, axis="x", bevel=0.003, segs=2), "steel")
    cut = Part("cut")
    cut.add(box((0.0265, 0.020, 0.030), (0.014, 0.018, 0.070), bevel=0.001), "port")
    upper.cut(cut, min_vol=0.6)
    base.merge(upper)
    # 抛壳窗里的机匣 + 半露出的弹壳
    base.add(box((0.0195, 0.020, 0.022), (0.009, 0.016, 0.058), bevel=0.001), "steel_dark")
    base.add(cyl((0.0215, 0.020, 0.056), 0.0050, 0.012, axis="x", segs=12), "brass")
    # 防尘盖（打开挂在下面）+ 挡壳板
    base.add(box((0.0290, 0.004, 0.030), (0.003, 0.020, 0.072), bevel=0.001,
                 rot=(0.0, 0.0, -18.0)), "steel")
    base.add(prism([(0.068, 0.012), (0.092, 0.016), (0.092, 0.030), (0.068, 0.034)],
                   0.010, axis="x", at=0.027, bevel=0.002), "steel")
    # 辅助推机柄
    base.add(lathe([(0.100, 0.0075), (0.140, 0.0075), (0.142, 0.0060), (0.152, 0.0060)],
                   segs=14, axis="z", origin=(0.0285, 0.024)), "steel")
    # T 形拉机柄
    base.add(box((0.0, 0.037, 0.178), (0.052, 0.008, 0.016), bevel=0.002), "steel")
    base.add(box((-0.023, 0.037, 0.172), (0.012, 0.007, 0.012), bevel=0.0015), "steel_dark")

    _lower_receiver(base)
    _fire_controls(base)

    # ---- 机匣延伸段（固定托的接口）
    base.add(lathe([(0.176, 0.0185), (0.196, 0.0185), (0.198, 0.0165), (0.206, 0.0165)],
                   segs=24, axis="z", origin=(0.0, 0.010)), "steel")

    # ---- 枪管：机匣段粗、前段细（自由浮置：护木里整根露着）
    barrel = [(-0.170, 0.0150), (-0.420, 0.0150), (-0.424, 0.0110), (MUZZLE_Z, 0.0110),
              (MUZZLE_Z, 0.0050), (MUZZLE_Z + 0.030, 0.0050)]
    base.add(lathe(barrel, segs=24, axis="z", origin=(0.0, BY), cap_end=False), "steel")
    # 枪管上的导气箍（护木前端外露段，托住护木端面）
    base.add(tube((0.0, BY, -0.474), 0.0148, 0.0108, 0.014, axis="z", segs=16), "steel_dark")
    base.add(box((0.0, BY + 0.0190, -0.474), (0.020, 0.014, 0.016), bevel=0.002), "steel_dark")

    # ---- 顶部导轨：机匣尾到护木前端一整条（贯通，双瞄串联）
    add_rail(base, 0.166, -0.560, RAIL_Y)

    # ---- 护木：自由浮置八边形筒 + 0/90/180/270 四向散热孔 + 斜肩反光棱
    # 八点截面：上下左右四条平面 + 四条 45° 斜肩，灯下比圆角方块更有机关枪味。
    hg_prof = [(0.0230, -0.0300), (0.0230, 0.0140), (0.0160, 0.0340), (-0.0160, 0.0340),
               (-0.0230, 0.0140), (-0.0230, -0.0300), (-0.0160, -0.0460), (0.0160, -0.0460)]
    hg = Part("hg")
    hg.add(prism(hg_prof, 0.372, axis="z", at=-0.372, bevel=0.0025, segs=1), "polymer")
    cav = Part("cav")
    cav.add(prism([(x * 0.80, y * 0.72) for (x, y) in hg_prof], 0.392, axis="z",
                  at=-0.372, bevel=0.0), "port")
    hg.cut(cav, min_vol=0.25)
    slots = Part("slots")
    # 侧面每边 7 个修长横孔（孔里直接看见枪管）、顶面 6 个、底面 6 个贯通风孔
    for i in range(7):
        z = -0.234 - 0.0470 * i
        for s in (-1.0, 1.0):
            slots.add(box((s * 0.0215, -0.008, z), (0.012, 0.016, 0.026), bevel=0.0025),
                      "port")
        if i < 6:
            slots.add(box((0.0, 0.0335, z), (0.0130, 0.012, 0.024), bevel=0.0025), "port")
    for i in range(6):
        z = -0.244 - 0.0470 * i
        slots.add(box((0.0, -0.0450, z), (0.0150, 0.012, 0.026), bevel=0.0025), "port")
    hg.cut(slots)
    base.merge(hg)
    # 护木前端枪管螺母 + 后端接机匣的圆角过渡环
    base.add(tube((0.0, BY, -0.556), 0.0200, 0.0115, 0.010, axis="z", segs=16), "steel")
    base.add(tube((0.0, -0.006, -0.190), 0.0245, 0.0175, 0.010, axis="z", segs=14), "steel_dark")
    # 护木侧面两侧小螺钉（固定手挡）
    for s in (-1.0, 1.0):
        for z in (-0.232, -0.501):
            add_screw(base, (s * 0.0234, 0.014, z), axis="x", r=0.0028, h=0.0016)

    # ---- 两脚架：护木前端下方，折收式（含内外腿、套筒、脚垫）
    _bipod(base, -0.430, -0.046)

    # ---- 机匣细节：弹匣井前的锁扣 + 侧面铭牌 + 枪管根部的加强环
    base.add(box((0.0315, -0.030, 0.010), (0.004, 0.016, 0.030), bevel=0.0015, segs=1),
             "steel_dark")
    base.add(cyl((0.0338, -0.030, 0.010), 0.0055, 0.005, axis="x", segs=10), "steel")
    for s in (-1.0, 1.0):
        base.add(box((s * 0.0262, 0.016, -0.086), (0.0012, 0.010, 0.056), bevel=0.0004,
                     segs=1), "steel_dark")
    base.add(tube((0.0, BY, -0.168), 0.0166, 0.0148, 0.008, axis="z", segs=14), "steel_dark")
    parts.append(base)

    # ---- 弹匣（20 发 7.62x51 直匣）
    parts.extend(_mags((0.0, MAG_TOP_Y, MAG_Z),
                       standard=(0.040, 0.125, 0.072, 4.0, 0.0, "steel", 2),
                       quick=(0.040, 0.100, 0.072, 4.0, 0.0, "polymer", 1),
                       extended=(0.040, 0.165, 0.072, 4.0, 0.0, "polymer", 3),
                       drum_mat="steel"))

    none_part, none_tip = _m110_brake(MUZZLE_Z, BY)
    _anchors(parts, anchors, _muzzles(MUZZLE_Z, BY, 0.0110, none_part, none_tip))

    # ---- PRS 固定托
    parts.extend(_stocks([(0.180, 0.034), (0.180, -0.026), (0.250, -0.034),
                          (0.405, -0.046), (0.415, -0.030), (0.415, 0.030),
                          (0.330, 0.040), (0.230, 0.036)], 0.046).values())

    parts.extend(build_grip_variants(-0.340, -0.014).values())
    return parts, anchors


# ================================================================ MK14 / MK14·猎手
def _mk14_flash_hider(z0, by):
    """M14 原厂槽式消焰器：粗筒 + 五条纵向槽 + 尾部接环。"""
    p = Part("Muzzle_none")
    p.add(tube((0.0, by, z0 - 0.028), 0.0150, 0.0055, 0.056, axis="z", segs=24), "steel")
    p.add(tube((0.0, by, z0 - 0.004), 0.0168, 0.0055, 0.008, axis="z", segs=24), "steel")
    c = Part("cut")
    for i in range(5):
        a = math.radians(90.0 + 72.0 * i)
        c.add(box((0.0135 * math.cos(a), by + 0.0135 * math.sin(a), z0 - 0.032),
                  (0.0040, 0.0052, 0.030), bevel=0.0,
                  rot=(0.0, 0.0, math.degrees(a) - 90.0)), "port")
    p.cut(c)
    return p, z0 - 0.056


def build_mk14(accent=False):
    """MK14 EBR：长机匣 + 右侧拉机柄 + 短护木 + 外露导气筒 + 骨架托 + 两脚架。

    accent=True 是 "MK14 · 猎手"（dmrx）：加重枪管、机匣铭牌与护木端盖换成 accent 材质。
    """
    parts = []
    anchors = []
    base = Part("Base")
    body_mat = "skin_hunter" if accent else "steel"

    # ---- 机匣（钢）：M14 的高机匣，抛壳窗真开孔
    recv = Part("recv")
    recv.add(prism([(0.180, 0.020), (0.176, 0.038), (0.150, 0.042), (-0.190, 0.042),
                    (-0.190, -0.010), (0.172, -0.010), (0.180, -0.004)],
                   0.050, axis="x", bevel=0.003, segs=2), body_mat)
    cut = Part("cut")
    cut.add(box((0.0255, 0.020, 0.020), (0.014, 0.018, 0.060), bevel=0.001), "port")
    recv.cut(cut, min_vol=0.6)
    base.merge(recv)
    base.add(box((0.0185, 0.020, 0.014), (0.009, 0.016, 0.048), bevel=0.001), "steel_dark")
    base.add(cyl((0.0205, 0.020, 0.044), 0.0050, 0.012, axis="x", segs=12), "brass")

    # ---- 右侧拉机柄（M14 的招牌）+ 活塞杆槽
    base.add(cyl((0.030, 0.026, 0.100), 0.006, 0.026, axis="x", segs=12), "steel")
    base.add(box((0.046, 0.026, 0.100), (0.014, 0.014, 0.014), bevel=0.005), "steel_dark")
    base.add(box((0.0262, 0.006, -0.060), (0.004, 0.012, 0.220), bevel=0.001), "steel_dark")
    # 机匣两侧铆钉
    for z in (-0.150, -0.070, 0.050, 0.130):
        for s in (-1.0, 1.0):
            add_screw(base, (s * 0.0252, 0.010, z), axis="x", r=0.003, h=0.002)

    _lower_receiver(base, width=0.048, mag_front=-0.0445, mag_rear=0.0465)
    _fire_controls(base)

    # ---- 顶部导轨：机匣 + 护木一整条
    add_rail(base, 0.150, -0.470, RAIL_Y)

    # ---- 护木：M14 EBR 的镂空筒式护木（八点截面）+ 四排真开孔散热槽
    hg_prof = [(0.0240, -0.0300), (0.0240, 0.0140), (0.0170, 0.0340), (-0.0170, 0.0340),
               (-0.0240, 0.0140), (-0.0240, -0.0300), (-0.0170, -0.0460), (0.0170, -0.0460)]
    hg = Part("hg")
    hg.add(prism(hg_prof, 0.282, axis="z", at=-0.330, bevel=0.0025, segs=1),
           "skin_hunter" if accent else "polymer")
    cav = Part("cav")
    cav.add(prism([(x * 0.80, y * 0.72) for (x, y) in hg_prof], 0.300, axis="z",
                  at=-0.330, bevel=0.0), "port")
    hg.cut(cav, min_vol=0.25)
    slots = Part("slots")
    # 侧面每边 4 个长圆散热孔（孔里看得见枪管）+ 底面 4 个贯通风孔
    for i in range(4):
        z = -0.222 - 0.060 * i
        for s in (-1.0, 1.0):
            slots.add(box((s * 0.0232, 0.002, z), (0.013, 0.025, 0.030), bevel=0.006),
                      "port")
        slots.add(box((0.0, -0.0465, z), (0.019, 0.012, 0.032), bevel=0.005), "port")
    hg.cut(slots)
    base.merge(hg)
    # 护木前端斜坡端盖（M14 的斜切口端帽）
    base.add(prism([(-0.0240, -0.0320), (-0.0240, 0.0160), (-0.0170, 0.0360),
                    (-0.0170, -0.0480)], 0.014, axis="z", at=-0.474, bevel=0.002),
             "accent" if accent else "steel_dark")
    base.add(tube((0.0, BY, -0.470), 0.0200, 0.0115, 0.012, axis="z", segs=16),
             "accent" if accent else "steel")
    # 护木后端接机匣的过渡圈 + 侧面固定螺钉
    base.add(tube((0.0, -0.006, -0.192), 0.0250, 0.0180, 0.012, axis="z", segs=14),
             "steel_dark")
    for s in (-1.0, 1.0):
        add_screw(base, (s * 0.0244, 0.014, -0.214), axis="x", r=0.0032, h=0.0018)

    # ---- 导气筒 + 导气箍（M14 外露在护木前面的标志件）
    base.add(cyl((0.0, BY - 0.019, -0.535), 0.0085, 0.130, axis="z", segs=18), "steel_dark")
    base.add(box((0.0, BY - 0.009, -0.598), (0.024, 0.038, 0.018), bevel=0.003), "steel")
    base.add(tube((0.0, BY - 0.019, -0.470), 0.0100, 0.0080, 0.008, axis="z", segs=18),
             "steel")

    # ---- 枪管：加重枪管（猎手版更粗）
    r_thick = 0.0150 if accent else 0.0135
    r_thin = 0.0120 if accent else 0.0110
    barrel = [(-0.170, r_thick), (-0.520, r_thick), (-0.524, r_thin), (MUZZLE_Z, r_thin),
              (MUZZLE_Z, 0.0050), (MUZZLE_Z + 0.030, 0.0050)]
    base.add(lathe(barrel, segs=24, axis="z", origin=(0.0, BY), cap_end=False), "steel")
    if accent:
        # 加重枪管的散热环 + 机匣铭牌
        for z in (-0.560, -0.610, -0.660):
            base.add(tube((0.0, BY, z), r_thin + 0.0022, r_thin - 0.002, 0.006, axis="z",
                          segs=24), "steel_dark")
        for s in (-1.0, 1.0):
            base.add(box((s * 0.0256, 0.022, -0.040), (0.0016, 0.012, 0.090), bevel=0.0006),
                     "accent")
        # 护木顶面已有的导轨就是瞄准具座；这里只给前端加一块护木托（不越过导轨顶）
        base.add(box((0.0, 0.030, -0.360), (0.026, 0.004, 0.060), bevel=0.001), "accent")

    # ---- 两脚架：护木前端下方
    _bipod(base, -0.412, -0.048)
    parts.append(base)

    # ---- 弹匣（20 发 7.62x51 宽匣）
    parts.extend(_mags((0.0, MAG_TOP_Y, MAG_Z),
                       standard=(0.042, 0.118, 0.076, 3.0, 0.0, "steel", 2),
                       quick=(0.042, 0.095, 0.076, 3.0, 0.0, "polymer", 1),
                       extended=(0.042, 0.155, 0.076, 3.0, 0.0, "steel", 3),
                       drum_mat="steel"))

    none_part, none_tip = _mk14_flash_hider(MUZZLE_Z, BY)
    _anchors(parts, anchors, _muzzles(MUZZLE_Z, BY, r_thin, none_part, none_tip))

    # ---- 骨架托（带拇指孔）
    parts.extend(_stocks([(0.180, 0.036), (0.180, -0.028), (0.240, -0.036),
                          (0.405, -0.050), (0.415, -0.034), (0.415, 0.032),
                          (0.330, 0.044), (0.220, 0.040)], 0.048,
                         hole=[(0.250, -0.012), (0.250, 0.014), (0.340, 0.018),
                               (0.345, -0.018)],
                         mat=("skin_hunter" if accent else "polymer"),
                         skin=("skin_hunter" if accent else None)).values())

    parts.extend(build_grip_variants(-0.340, -0.018).values())
    return parts, anchors


def build_dmrx():
    return build_mk14(accent=True)


BUILDERS = {
    "m110": build_m110,
    "dmr": build_mk14,
    "dmrx": build_dmrx,
}

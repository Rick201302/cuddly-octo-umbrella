"""AR / 精确射手步枪家族的建模代码（HK416 / SCAR-L / G36C / FN FAL / M110 / MK14）。

由 tools/blender/gen_all.py 统一调用：
    blender.exe --background --python tools/blender/gen_all.py -- hk416 scar_l

坐标、节点命名、材质名全部沿用 tools/blender/gen_weapons.py 的约定：
x 右、y 上、z 朝后，枪口朝 -z，单位米。

长度按旧程序化模型（scripts/weapons/weapon_model.gd）的基准长度建模，**不乘
def.model_len** —— Godot 侧会把整把枪沿 z 拉伸（weapon_model._build_glb）。
所以导轨高度、枪管轴高度、枪口 z、弹匣井位置、握点全部照旧模型抄，
瞄具和双手 IK 才不会错位。

各枪基准（来自 weapon_model.gd）：
    hk416 / scar_l  _build_ar      导轨 0.044  枪管轴 0.016  枪口 -0.548
    g36c            _build_g36     导轨 0.0555 枪管轴 0.016  枪口 -0.548
    fal             _build_fal     导轨 0.055  枪管轴 0.016  枪口 -0.600
    m110 / dmr      _build_sniper  导轨 0.046  枪管轴 0.016  枪口 -0.694
"""

import math

import bpy

import gen_weapons as L
from gen_weapons import (Anchor, Part, add_pin, add_pistol_grip, add_rail,
                         add_screw, add_trigger_group, build_grip_variants,
                         build_muzzle_variants, box, cyl, fixed_stock_variants,
                         lathe, mag_drum, mag_stick, place, prism, rounded_rect,
                         tube)


# ================================================================ 通用小工具
def _dispose(part):
    """把一个不用的 Part 从场景里彻底删掉（否则会被 glTF 导出成多余节点）。"""
    part.bm.free()
    bpy.data.objects.remove(part.obj, do_unlink=True)


def _muzzles(z0, by, barrel_r, none_part=None, none_tip=None, none_style="thread"):
    """枪口变体全集。

    库函数生成全套；"none"（原厂枪口）可以换成这把枪自己的 —— FAL 的槽式消焰器、
    M14 的槽式抑制器、M110 的制退器都不是通用的螺纹保护环。
    """
    out = build_muzzle_variants(z0, by, barrel_r=barrel_r, none_style=none_style)
    if none_part is not None:
        old = out.pop("none", None)
        if old is not None:
            _dispose(old[0])
        out["none"] = (none_part, none_tip)
    return out


def _tube_stocks(prof_std, width, mat="polymer", hole=None, cheeks=None,
                 collar=None, extra=None, skin=None):
    """AR 系伸缩枪托的六个变体（standard/light/heavy/stock_carbon/
    stock_precision/stock_sniper）。

    prof_std 是标准托的侧视轮廓 (z, y)；hole 是拇指孔轮廓；
    cheeks 是 {"heavy": (中心, 尺寸), "precision": ..., "sniper": ...}；
    collar 是套在缓冲管上的环 (r_out, r_in, len, z, y)；
    extra 是给每个变体追加零件的回调（一脚架、单脚架之类）。
    """
    out = {}
    z_max = max(z for (z, _) in prof_std)
    y_lo = min(y for (_, y) in prof_std)
    y_hi = max(y for (_, y) in prof_std)
    cheeks = cheeks or {}

    def make(name, prof, w, body_mat, hol=None, cheek_key=None):
        p = Part("Stock_" + name)
        p.add(prism(prof, w, axis="x", bevel=0.004, segs=2), body_mat)
        if hol is not None:
            c = Part("cut")
            c.add(prism(hol, w + 0.02, axis="x", bevel=0.0), "port")
            p.cut(c)
        if cheek_key is not None and cheek_key in cheeks:
            ctr, size = cheeks[cheek_key]
            p.add(box(ctr, size, bevel=0.003), body_mat)
        p.add(box((0.0, (y_lo + y_hi) * 0.5, z_max + 0.005),
                  (w + 0.005, y_hi - y_lo + 0.005, 0.016), bevel=0.004), "rubber")
        if collar is not None:
            p.add(tube((0.0, collar[4], collar[3]), collar[0], collar[1], collar[2],
                       axis="z", segs=24), body_mat)
        if extra is not None:
            extra(p)
        return p

    out["standard"] = make("standard", prof_std, width, mat, hole)
    out["light"] = make("light", prof_std, width - 0.006, mat, hole)
    out["heavy"] = make("heavy", prof_std, width + 0.005, skin or "polymer", None, "heavy")
    out["stock_carbon"] = make("stock_carbon", prof_std, width - 0.008, "carbon", hole)
    out["stock_precision"] = make("stock_precision", prof_std, width, skin or "polymer",
                                  None, "precision")
    out["stock_sniper"] = make("stock_sniper", prof_std, width + 0.006, skin or "polymer",
                               None, "sniper")
    return out


def _mags(mag_top, standard, quick, extended, drum_mat="polymer"):
    """五个弹匣变体：标准 / 快拔 / 扩容 / 两种弹鼓（鼓身轴线朝前后）。

    每个规格是 (宽, 高, 前后深, 倾角, 弯角, 材质, 筋数)。
    """
    out = []
    for name, spec in (("standard", standard), ("quick", quick),
                       ("extended", extended)):
        w, h, d, angle, curve, mat, ribs = spec
        m = Part("Mag_" + name)
        mag_stick(m, mag_top, (w, h, d), angle, curve=curve, mat=mat, ribs=ribs)
        out.append(m)
    for name, radius, width in (("drum_45", 0.043, 0.046), ("drum_60", 0.060, 0.056)):
        m = Part("Mag_" + name)
        mag_drum(m, mag_top, radius, width, tower_h=0.052, tower_d=0.054,
                 mat=drum_mat, axis="z")
        out.append(m)
    return out


def _slot_rail(part, center, size, z_list, half_z, mat="steel"):
    """一条开了槽的侧/底导轨：先单独建几何再 cut，最后并回主体。"""
    r = Part("rail")
    r.add(box(center, size, bevel=0.0006), mat)
    c = Part("cut")
    for z in z_list:
        c.add(box((center[0], center[1], z),
                  (size[0] + 0.02, size[1] + 0.02, half_z), bevel=0.0), "port")
    r.cut(c)
    part.merge(r)


def _bipod(part, z, mat="steel"):
    """两脚架：夹座 + 两条外撇的腿 + 脚垫。"""
    part.add(box((0.0, -0.002, z), (0.028, 0.016, 0.034), bevel=0.003), "steel_dark")
    for s in (-1.0, 1.0):
        bm = box((0.0, 0.0, 0.0), (0.007, 0.100, 0.007), bevel=0.001)
        place(bm, rot=(0.0, 0.0, s * 20.0), move=(s * 0.014, -0.060, z))
        part.add(bm, mat)
        part.add(box((s * 0.031, -0.107, z), (0.014, 0.008, 0.020), bevel=0.002),
                 "rubber")


# ================================================================ HK416
def build_hk416(accent=False):
    """HK416：四面导轨护木 + 活塞导气 + 左侧拉机柄。

    accent=True 是 "HK416 · 破晓"（hk416x）：同一套几何，机匣侧面加铭牌、
    护木端盖换成 accent 材质，一眼能认出来。
    """
    parts = []
    anchors = []
    BY = 0.016
    RAIL_Y = 0.044
    MUZZLE_Z = -0.548

    base = Part("Base")

    # ---- 上机匣（钢）：平顶 + 尾部圆角，抛壳窗真开孔
    upper = Part("upper")
    upper.add(prism([(0.132, 0.030), (0.130, 0.040), (0.122, 0.042),
                     (-0.166, 0.042), (-0.166, -0.004), (-0.070, -0.004),
                     (-0.070, -0.008), (0.126, -0.008), (0.132, 0.000)],
                    0.050, axis="x", bevel=0.003, segs=2),
             "skin_dawn" if accent else "steel")
    cut = Part("cut")
    cut.add(box((0.0255, 0.020, 0.022), (0.014, 0.018, 0.056), bevel=0.001), "port")
    upper.cut(cut, min_vol=0.6)
    base.merge(upper)
    # 抛壳窗里的机匣 + 半露出的黄铜弹壳
    base.add(box((0.0185, 0.020, 0.014), (0.009, 0.016, 0.044), bevel=0.001),
             "steel_dark")
    base.add(cyl((0.0205, 0.020, 0.042), 0.0048, 0.012, axis="x", segs=12), "brass")
    # 左侧拉机柄（HK416 在左后）
    base.add(cyl((-0.030, 0.030, 0.118), 0.0055, 0.030, axis="x", segs=12), "steel")
    base.add(box((-0.046, 0.030, 0.118), (0.014, 0.012, 0.014), bevel=0.002),
             "steel_dark")
    base.add(box((0.0, 0.030, 0.1315), (0.026, 0.012, 0.002), bevel=0.0), "port")

    # ---- 下机匣 + 弹匣井
    base.add(prism([(0.136, 0.000), (0.136, -0.026), (0.112, -0.045), (0.084, -0.045),
                    (0.0825, -0.063), (-0.0245, -0.063), (-0.0225, -0.045),
                    (-0.122, -0.040), (-0.128, -0.006), (-0.100, -0.006),
                    (-0.100, 0.000)], 0.046, axis="x", bevel=0.0025, segs=2),
             "skin_dawn" if accent else "steel")
    base.add(prism([(0.086, -0.058), (0.084, -0.066), (-0.026, -0.066), (-0.024, -0.058)],
                   0.050, axis="x", bevel=0.002),
             "skin_dawn" if accent else "steel")
    # 上下机匣接缝暗线
    for s in (-1.0, 1.0):
        base.add(box((s * 0.0235, -0.005, 0.000), (0.0012, 0.0018, 0.230),
                     bevel=0.0), "port")
    # 左右快慢机（HK416 双手通用）
    for s in (-1.0, 1.0):
        base.add(cyl((s * 0.0265, -0.010, 0.076), 0.0065, 0.006, axis="x", segs=14),
                 "steel_dark")
        base.add(box((s * 0.0290, -0.016, 0.085), (0.004, 0.008, 0.022), bevel=0.0012,
                     rot=(-20.0, 0.0, 0.0)), "steel_dark")
    # 左侧弹匣释放钮
    base.add(cyl((-0.0265, -0.022, 0.068), 0.0058, 0.006, axis="x", segs=14),
             "steel_dark")
    # 前后销
    add_pin(base, (0.0, -0.018, 0.120), r=0.0038, h=0.050)
    add_pin(base, (0.0, -0.020, -0.108), r=0.0038, h=0.050)
    # 缓冲管 + 座环
    base.add(lathe([(0.128, 0.0185), (0.146, 0.0185), (0.148, 0.0165), (0.152, 0.0165)],
                   segs=24, axis="z", origin=(0.0, 0.010)), "steel")
    base.add(lathe([(0.140, 0.0150), (0.262, 0.0150), (0.264, 0.0135)], segs=24,
                   axis="z", origin=(0.0, 0.010)), "steel")
    base.add(tube((0.0, 0.010, 0.258), 0.0170, 0.0140, 0.010, axis="z", segs=24),
             "steel_dark")

    # ---- 扳机组 + 握把
    add_trigger_group(base, 0.013, 0.078, -0.045, -0.080)
    add_pistol_grip(base, (0.0, -0.086, 0.100), (0.036, 0.098, 0.046), 17.0,
                    mat="polymer", reach=0.012)

    # ---- 顶部导轨：机匣尾到护木前端一整条
    add_rail(base, 0.128, -0.362, RAIL_Y)

    # ---- 护木：聚合物壳体 + 四面导轨（侧轨、底轨都是真开槽的钢条）
    hg = Part("hg")
    hg.add(box((0.0, 0.01175, -0.255), (0.046, 0.0575, 0.200), bevel=0.009, segs=3),
             "skin_dawn" if accent else "polymer")
    cav = Part("cav")
    cav.add(cyl((0.0, 0.013, -0.255), 0.0185, 0.230, axis="z", segs=24, bevel=0.0), "port")
    hg.cut(cav)
    slots = Part("slots")
    for i in range(4):
        z = -0.190 - 0.042 * i
        for s in (-1.0, 1.0):
            slots.add(box((s * 0.0235, 0.012, z), (0.016, 0.0075, 0.032), bevel=0.0015),
                      "port")
        slots.add(box((0.0, -0.017, z), (0.0075, 0.014, 0.032), bevel=0.0015), "port")
    hg.cut(slots)
    base.merge(hg)
    # 左右侧导轨（贴在上半段，别压住 M-LOK 槽）+ 底导轨
    for s in (-1.0, 1.0):
        _slot_rail(base, (s * 0.0255, 0.028, -0.250), (0.007, 0.014, 0.190),
                   [-0.185 - 0.028 * i for i in range(6)], 0.006)
    _slot_rail(base, (0.0, -0.0185, -0.250), (0.024, 0.006, 0.170),
               [-0.192 - 0.032 * i for i in range(5)], 0.005)
    # 护木前端钢箍
    base.add(tube((0.0, 0.013, -0.356), 0.0215, 0.0115, 0.008, axis="z", segs=24),
             "accent" if accent else "steel")
    # 枪管螺母
    base.add(tube((0.0, 0.016, -0.166), 0.0215, 0.0120, 0.022, axis="z", segs=24), "steel")

    # ---- 枪管 + 活塞导气箍 + 导管
    barrel = [(-0.150, 0.0125), (-0.200, 0.0125), (-0.204, 0.0098), (-0.424, 0.0098),
              (-0.428, 0.0090), (-0.530, 0.0090), (-0.532, 0.0080), (MUZZLE_Z, 0.0080),
              (MUZZLE_Z, 0.0040), (MUZZLE_Z + 0.030, 0.0040)]
    base.add(lathe(barrel, segs=24, axis="z", origin=(0.0, BY), cap_end=False), "steel")
    base.add(prism([(-0.014, -0.012), (0.014, -0.012), (0.014, 0.032), (0.007, 0.042),
                    (-0.007, 0.042), (-0.014, 0.032)], 0.032, axis="z", at=-0.420,
                   bevel=0.0015), "steel")
    base.add(cyl((0.0, 0.034, -0.295), 0.0050, 0.250, axis="z", segs=12), "steel_dark")
    # 背带环
    base.add(tube((-0.026, -0.004, -0.330), 0.0075, 0.0045, 0.003, axis="x", segs=14),
             "steel")

    if accent:
        # 破晓：机匣侧面铭牌 + 护木前端识别环
        base.add(box((-0.0262, 0.014, 0.044), (0.0026, 0.013, 0.052), bevel=0.0008),
                 "accent")
        base.add(tube((0.0, 0.013, -0.344), 0.0222, 0.0205, 0.004, axis="z", segs=24),
                 "accent")
    parts.append(base)

    # ---- 弹匣（STANAG 系）
    parts.extend(_mags((0.0, -0.046, 0.032),
                       standard=(0.040, 0.180, 0.066, 6.0, 4.0, "steel", 2),
                       quick=(0.040, 0.122, 0.066, 6.0, 3.0, "polymer", 3),
                       extended=(0.040, 0.215, 0.066, 6.0, 5.0, "polymer", 5)))

    # ---- 枪口装置（原厂件 = 螺纹保护环）
    for key, (p, tip) in _muzzles(MUZZLE_Z, BY, 0.0095).items():
        parts.append(p)
        anchors.append(Anchor("MuzzleTip_" + key, (0.0, BY, tip)))

    # ---- 枪托（套在缓冲管上）
    parts.extend(_tube_stocks(
        [(0.205, 0.048), (0.332, 0.052), (0.338, 0.004), (0.334, -0.040),
         (0.300, -0.040), (0.250, -0.014), (0.205, -0.010)],
        0.042, mat=("skin_dawn" if accent else "polymer"),
        skin=("skin_dawn" if accent else None),
        hole=[(0.262, 0.026), (0.320, 0.026), (0.320, -0.018), (0.292, -0.018)],
        cheeks={"heavy": ((0.0, 0.046, 0.268), (0.036, 0.018, 0.120)),
                "precision": ((0.0, 0.056, 0.264), (0.034, 0.022, 0.110)),
                "sniper": ((0.0, 0.060, 0.266), (0.036, 0.024, 0.120))},
        collar=(0.0200, 0.0148, 0.030, 0.218, 0.010)).values())

    # ---- 前握把
    parts.extend(build_grip_variants(-0.285, -0.018).values())

    anchors.append(Anchor("Anchor_Muzzle", (0.0, BY, MUZZLE_Z - 0.008)))
    anchors.append(Anchor("Anchor_GripRear", (0.0, -0.09, 0.10)))
    anchors.append(Anchor("Anchor_GripFront", (0.0, -0.04, -0.26)))
    anchors.append(Anchor("Anchor_Optic", (0.0, RAIL_Y + 0.0072, -0.05)))
    return parts, anchors


def build_hk416x():
    """HK416 · 破晓：HK416 的机身 + accent 铭牌与端盖。"""
    return build_hk416(accent=True)


# ================================================================ SCAR-L
def build_scar_l():
    """SCAR-L：聚合物下机匣 + 侧导轨护木 + 右侧拉机柄。"""
    parts = []
    anchors = []
    BY = 0.016
    RAIL_Y = 0.044
    MUZZLE_Z = -0.548

    base = Part("Base")

    # ---- 上机匣（钢）：平顶 + SCAR 特有的前脸斜面
    upper = Part("upper")
    upper.add(prism([(0.128, 0.030), (0.126, 0.040), (0.118, 0.042),
                     (-0.118, 0.042), (-0.152, 0.033), (-0.168, 0.016),
                     (-0.168, 0.002), (-0.086, 0.002), (-0.086, -0.006),
                     (0.120, -0.006), (0.128, 0.000)],
                    0.050, axis="x", bevel=0.003, segs=2), "steel")
    cut = Part("cut")
    cut.add(box((0.0255, 0.018, 0.018), (0.014, 0.020, 0.058), bevel=0.001), "port")
    upper.cut(cut, min_vol=0.6)
    base.merge(upper)
    # 抛壳窗里的机匣 + 弹壳
    base.add(box((0.0185, 0.018, 0.012), (0.009, 0.017, 0.046), bevel=0.001),
             "steel_dark")
    base.add(cyl((0.0205, 0.018, 0.040), 0.0048, 0.012, axis="x", segs=12), "brass")
    # 右侧拉机柄（SCAR-L 在右侧）
    base.add(cyl((0.030, 0.026, 0.086), 0.0060, 0.028, axis="x", segs=12), "steel")
    base.add(box((0.045, 0.026, 0.086), (0.012, 0.013, 0.014), bevel=0.002),
             "steel_dark")
    base.add(box((0.0, 0.026, 0.1275), (0.024, 0.012, 0.002), bevel=0.0), "port")

    # ---- 下机匣（聚合物）+ 弹匣井
    base.add(prism([(0.132, 0.000), (0.132, -0.024), (0.106, -0.044), (0.078, -0.044),
                    (0.0765, -0.062), (-0.0285, -0.062), (-0.0265, -0.044),
                    (-0.118, -0.040), (-0.124, -0.006), (-0.096, -0.006),
                    (-0.096, 0.000)], 0.046, axis="x", bevel=0.0025, segs=2), "polymer")
    base.add(prism([(0.086, -0.056), (0.082, -0.066), (-0.028, -0.066), (-0.024, -0.058)],
                   0.050, axis="x", bevel=0.002), "polymer")
    for s in (-1.0, 1.0):
        base.add(box((s * 0.0235, -0.005, 0.000), (0.0012, 0.0018, 0.230),
                     bevel=0.0), "port")
    # 左右保险拨片 + 弹匣释放拨片
    for s in (-1.0, 1.0):
        base.add(cyl((s * 0.0245, -0.012, 0.096), 0.0060, 0.006, axis="x", segs=12),
                 "steel_dark")
        base.add(prism([(0.006, -0.002), (0.024, -0.008), (0.026, -0.024),
                        (0.008, -0.028)], 0.006, axis="x", at=s * 0.0245, bevel=0.0012),
                 "steel_dark")
    # 前后销
    add_pin(base, (0.0, -0.018, 0.118), r=0.0038, h=0.050)
    add_pin(base, (0.0, -0.020, -0.108), r=0.0038, h=0.050)
    # 缓冲管
    base.add(lathe([(0.140, 0.0150), (0.262, 0.0150), (0.264, 0.0135)], segs=24,
                   axis="z", origin=(0.0, 0.010)), "steel")
    base.add(tube((0.0, 0.010, 0.258), 0.0170, 0.0140, 0.010, axis="z", segs=24),
             "steel_dark")

    # ---- 扳机组 + 握把
    add_trigger_group(base, 0.012, 0.086, -0.044, -0.082)
    add_pistol_grip(base, (0.0, -0.086, 0.100), (0.036, 0.098, 0.046), 17.0,
                    mat="polymer", reach=0.012)

    # ---- 顶部导轨
    add_rail(base, 0.128, -0.362, RAIL_Y)

    # ---- 护木：聚合物壳 + 侧导轨 + 三段散热槽（真开孔，能看见枪管）
    hg = Part("hg")
    hg.add(box((0.0, 0.01175, -0.255), (0.046, 0.0575, 0.200), bevel=0.009, segs=3),
             "polymer")
    cav = Part("cav")
    cav.add(cyl((0.0, 0.013, -0.255), 0.0185, 0.230, axis="z", segs=24, bevel=0.0), "port")
    hg.cut(cav)
    slots = Part("slots")
    for i in range(3):
        z = -0.205 - 0.052 * i
        for s in (-1.0, 1.0):
            slots.add(box((s * 0.0235, 0.014, z), (0.016, 0.020, 0.038), bevel=0.006),
                      "port")
    hg.cut(slots)
    base.merge(hg)
    for s in (-1.0, 1.0):
        _slot_rail(base, (s * 0.0250, 0.012, -0.250), (0.006, 0.020, 0.190),
                   [-0.190 - 0.030 * i for i in range(6)], 0.007)
    _slot_rail(base, (0.0, -0.0195, -0.250), (0.024, 0.006, 0.170),
               [-0.190 - 0.032 * i for i in range(4)], 0.007)
    # 护木前端钢箍 + 枪管螺母
    base.add(tube((0.0, 0.013, -0.356), 0.0215, 0.0115, 0.008, axis="z", segs=24),
             "steel")
    base.add(tube((0.0, 0.016, -0.166), 0.0215, 0.0120, 0.022, axis="z", segs=24), "steel")

    # ---- 枪管
    barrel = [(-0.150, 0.0125), (-0.200, 0.0125), (-0.204, 0.0098), (-0.424, 0.0098),
              (-0.428, 0.0090), (-0.530, 0.0090), (-0.532, 0.0080), (MUZZLE_Z, 0.0080),
              (MUZZLE_Z, 0.0040), (MUZZLE_Z + 0.030, 0.0040)]
    base.add(lathe(barrel, segs=24, axis="z", origin=(0.0, BY), cap_end=False), "steel")
    base.add(tube((-0.026, -0.004, -0.330), 0.0075, 0.0045, 0.003, axis="x", segs=14),
             "steel")

    parts.append(base)

    # ---- 弹匣
    parts.extend(_mags((0.0, -0.046, 0.032),
                       standard=(0.040, 0.180, 0.066, 6.0, 4.0, "steel", 2),
                       quick=(0.040, 0.122, 0.066, 6.0, 3.0, "polymer", 3),
                       extended=(0.040, 0.215, 0.066, 6.0, 5.0, "polymer", 5)))

    for key, (p, tip) in _muzzles(MUZZLE_Z, BY, 0.0095).items():
        parts.append(p)
        anchors.append(Anchor("MuzzleTip_" + key, (0.0, BY, tip)))

    # ---- 枪托
    parts.extend(_tube_stocks(
        [(0.205, 0.048), (0.330, 0.052), (0.336, 0.004), (0.332, -0.042),
         (0.298, -0.042), (0.248, -0.014), (0.205, -0.010)],
        0.044, mat="polymer",
        hole=[(0.258, 0.026), (0.318, 0.026), (0.318, -0.018), (0.288, -0.018)],
        cheeks={"heavy": ((0.0, 0.046, 0.266), (0.036, 0.018, 0.120)),
                "precision": ((0.0, 0.056, 0.262), (0.034, 0.022, 0.110)),
                "sniper": ((0.0, 0.060, 0.264), (0.036, 0.024, 0.120))},
        collar=(0.0200, 0.0148, 0.030, 0.218, 0.010)).values())

    parts.extend(build_grip_variants(-0.270, -0.018).values())

    anchors.append(Anchor("Anchor_Muzzle", (0.0, BY, MUZZLE_Z - 0.008)))
    anchors.append(Anchor("Anchor_GripRear", (0.0, -0.09, 0.10)))
    anchors.append(Anchor("Anchor_GripFront", (0.0, -0.04, -0.26)))
    anchors.append(Anchor("Anchor_Optic", (0.0, RAIL_Y + 0.0072, -0.05)))
    return parts, anchors



# ================================================================ G36C
def _g36_stocks():
    """G36C 的六个折叠托变体：铰链座 + 两片骨架 + 托板 + 橡胶垫。"""
    out = {}

    def make(name, arm, plate_w, plate_h, mat="polymer", cheek=None):
        p = Part("Stock_" + name)
        p.add(box((0.0, 0.012, 0.168), (0.040, 0.050, 0.056), bevel=0.003), "steel")
        for s in (-1.0, 1.0):
            p.add(box((s * 0.014, 0.016, 0.272), (arm, 0.012, 0.150), bevel=0.0015), mat)
        p.add(box((0.0, 0.016, 0.350), (plate_w, plate_h, 0.014), bevel=0.003), mat)
        p.add(box((0.0, 0.016, 0.352), (plate_w + 0.006, plate_h + 0.006, 0.024),
                  bevel=0.003), "rubber")
        if cheek is not None:
            p.add(box(cheek[0], cheek[1], bevel=0.003), mat)
        return p

    out["standard"] = make("standard", 0.008, 0.042, 0.074)
    out["light"] = make("light", 0.006, 0.036, 0.068)
    out["heavy"] = make("heavy", 0.010, 0.048, 0.080)
    out["stock_carbon"] = make("stock_carbon", 0.007, 0.038, 0.070, mat="carbon")
    out["stock_precision"] = make("stock_precision", 0.008, 0.042, 0.074,
                                  cheek=((0.0, 0.048, 0.300), (0.030, 0.018, 0.090)))
    out["stock_sniper"] = make("stock_sniper", 0.010, 0.048, 0.080,
                               cheek=((0.0, 0.052, 0.302), (0.032, 0.022, 0.100)))
    return out


def build_g36c():
    """G36C：提把式聚合物机匣 + 圆筒护木 + 一体式垂直握把 + 折叠托。

    G36C 的垂直前握把是枪身上长出来的一体件（不是配件），所以这把枪不建
    Grip_* 变体节点：配件槽选什么都不动，避免一体握把和外挂握把叠在一起。
    """
    parts = []
    anchors = []
    BY = 0.016
    RAIL_Y = 0.0555
    MUZZLE_Z = -0.548

    base = Part("Base")

    # ---- 上机身（聚合物）：G36 的一体式外壳，右侧真开抛壳窗
    body = Part("body")
    body.add(prism([(0.150, 0.030), (0.150, -0.026), (0.126, -0.034), (0.020, -0.034),
                    (-0.040, -0.028), (-0.150, -0.026), (-0.150, 0.020),
                    (-0.132, 0.036), (-0.100, 0.046), (0.090, 0.046), (0.150, 0.044)],
                   0.056, axis="x", bevel=0.006, segs=3), "polymer")
    cut = Part("cut")
    cut.add(box((0.0285, 0.012, 0.068), (0.016, 0.020, 0.052), bevel=0.001), "port")
    body.cut(cut, min_vol=0.6)
    base.merge(body)
    # 抛壳窗里的机匣 + 半露出的弹壳
    base.add(box((0.0205, 0.012, 0.062), (0.009, 0.017, 0.044), bevel=0.001),
             "steel_dark")
    base.add(cyl((0.0225, 0.012, 0.090), 0.0048, 0.012, axis="x", segs=12), "brass")

    # ---- 提把：底梁 + 两根立柱 + 顶部导轨
    base.add(box((0.0, 0.053, -0.020), (0.022, 0.016, 0.230), bevel=0.002), "steel")
    base.add(box((0.0, 0.042, 0.070), (0.014, 0.020, 0.014), bevel=0.001), "steel")
    base.add(box((0.0, 0.042, -0.115), (0.014, 0.020, 0.014), bevel=0.001), "steel")
    add_rail(base, 0.085, -0.125, RAIL_Y)

    # ---- 下机身（钢）+ 弹匣井
    base.add(prism([(0.145, -0.006), (0.145, -0.026), (0.118, -0.044), (0.082, -0.044),
                    (0.0805, -0.062), (-0.0245, -0.062), (-0.0225, -0.044),
                    (-0.105, -0.040), (-0.105, -0.006)], 0.048, axis="x",
                   bevel=0.003, segs=2), "steel")
    base.add(prism([(0.090, -0.056), (0.088, -0.066), (-0.026, -0.066), (-0.024, -0.058)],
                   0.048, axis="x", bevel=0.0025), "steel")
    # 左右保险钮
    for s in (-1.0, 1.0):
        base.add(cyl((s * 0.0285, 0.006, 0.112), 0.0055, 0.005, axis="x", segs=12),
                 "steel_dark")
    add_pin(base, (0.0, -0.020, 0.132), r=0.0036, h=0.048)

    # ---- 扳机组 + 握把
    add_trigger_group(base, 0.010, 0.080, -0.054, -0.086)
    add_pistol_grip(base, (0.0, -0.095, 0.110), (0.034, 0.094, 0.044), 15.0,
                    mat="polymer", reach=0.012)

    # ---- 枪管护木：圆筒 + 四个大散热孔（真开孔，能看见枪管）
    shroud = Part("shroud")
    shroud.add(box((0.0, 0.010, -0.285), (0.048, 0.052, 0.290), bevel=0.012, segs=3),
                "polymer")
    cav = Part("cav")
    cav.add(cyl((0.0, 0.014, -0.285), 0.0155, 0.320, axis="z", segs=24, bevel=0.0), "port")
    shroud.cut(cav)
    slots = Part("slots")
    for i in range(4):
        z = -0.200 - 0.050 * i
        for s in (-1.0, 1.0):
            slots.add(box((s * 0.0245, 0.014, z), (0.016, 0.020, 0.038), bevel=0.007),
                      "port")
    for i in range(3):
        slots.add(box((0.0, -0.016, -0.230 - 0.052 * i), (0.016, 0.014, 0.034),
                      bevel=0.005), "port")
    shroud.cut(slots)
    base.merge(shroud)
    # 护木前端枪管螺母
    base.add(tube((0.0, 0.014, -0.428), 0.0195, 0.0110, 0.010, axis="z", segs=24), "steel")

    # ---- 一体式垂直握把（G36 的标志件）
    gz = -0.235
    gprof = [(0.016, 0.0), (0.018, -0.030), (0.014, -0.068), (0.016, -0.082),
             (-0.014, -0.082), (-0.016, -0.058), (-0.014, -0.020), (-0.016, 0.0)]
    base.add(prism([(gz + dz, -0.016 + dy) for (dz, dy) in gprof], 0.030, axis="x",
                   bevel=0.005, segs=3), "polymer")
    for i in range(4):
        base.add(box((0.0, -0.038 - 0.013 * i, gz + 0.016), (0.024, 0.004, 0.002),
                     bevel=0.0006), "rubber")

    # ---- 枪管
    barrel = [(-0.150, 0.0120), (-0.200, 0.0120), (-0.204, 0.0100), (MUZZLE_Z, 0.0100),
              (MUZZLE_Z, 0.0050), (MUZZLE_Z + 0.030, 0.0050)]
    base.add(lathe(barrel, segs=24, axis="z", origin=(0.0, BY), cap_end=False), "steel")
    base.add(tube((0.0, 0.000, -0.330), 0.0075, 0.0045, 0.003, axis="x", segs=14), "steel")
    parts.append(base)

    # ---- 弹匣（30 发聚合物匣）
    parts.extend(_mags((0.0, -0.049, 0.020),
                       standard=(0.038, 0.160, 0.064, 4.0, 2.0, "polymer", 2),
                       quick=(0.038, 0.112, 0.064, 4.0, 1.0, "polymer", 1),
                       extended=(0.038, 0.195, 0.064, 4.0, 3.0, "polymer", 3)))

    for key, (p, tip) in _muzzles(MUZZLE_Z, BY, 0.0100).items():
        parts.append(p)
        anchors.append(Anchor("MuzzleTip_" + key, (0.0, BY, tip)))

    # ---- 折叠枪托
    parts.extend(_g36_stocks().values())

    anchors.append(Anchor("Anchor_Muzzle", (0.0, BY, MUZZLE_Z - 0.008)))
    anchors.append(Anchor("Anchor_GripRear", (0.0, -0.09, 0.10)))
    anchors.append(Anchor("Anchor_GripFront", (0.0, -0.04, -0.26)))
    anchors.append(Anchor("Anchor_Optic", (0.0, RAIL_Y + 0.0072, -0.05)))
    return parts, anchors


# ================================================================ FN FAL
def _fal_flash_hider(z0, by):
    """FAL 原厂槽式消焰器：粗筒 + 三道横槽 + 两侧泄气孔。"""
    p = Part("Muzzle_none")
    p.add(tube((0.0, by, z0 - 0.011), 0.0140, 0.0055, 0.022, axis="z", segs=24), "steel")
    p.add(tube((0.0, by, z0 - 0.001), 0.0152, 0.0055, 0.006, axis="z", segs=24), "steel")
    c = Part("cut")
    for i in range(3):
        c.add(box((0.0, by, z0 - 0.006 - 0.006 * i), (0.040, 0.011, 0.0040), bevel=0.0),
              "port")
    for s in (-1.0, 1.0):
        c.add(box((s * 0.0125, by, z0 - 0.014), (0.007, 0.026, 0.008), bevel=0.0), "port")
    p.cut(c)
    return p, z0 - 0.022


def build_fal():
    """FN FAL：高机匣 + 防尘盖 + 左侧拉机柄 + 长护木 + 固定托。"""
    parts = []
    anchors = []
    BY = 0.016
    RAIL_Y = 0.055
    MUZZLE_Z = -0.600

    base = Part("Base")

    # ---- 机匣（钢）：高机匣 + 后端圆角，抛壳窗真开孔
    recv = Part("recv")
    recv.add(prism([(0.160, 0.026), (0.156, 0.044), (0.120, 0.047), (-0.120, 0.047),
                    (-0.160, 0.038), (-0.160, -0.023), (0.140, -0.023), (0.160, -0.014)],
                   0.052, axis="x", bevel=0.003, segs=2), "steel")
    cut = Part("cut")
    cut.add(box((0.0275, 0.016, 0.030), (0.013, 0.018, 0.060), bevel=0.001), "port")
    recv.cut(cut, min_vol=0.6)
    base.merge(recv)
    # 抛壳窗里的机匣 + 弹壳
    base.add(box((0.0205, 0.016, 0.024), (0.009, 0.016, 0.048), bevel=0.001),
             "steel_dark")
    base.add(cyl((0.0225, 0.016, 0.052), 0.0048, 0.012, axis="x", segs=12), "brass")

    # ---- 防尘盖：拱形截面 + 三道加强筋
    cover = [(-0.024, 0.044), (-0.023, 0.052), (-0.012, 0.056), (0.012, 0.056),
             (0.023, 0.052), (0.024, 0.044)]
    base.add(prism(cover, 0.290, axis="z", at=0.010, bevel=0.0015, segs=2), "steel")
    for i in range(3):
        base.add(box((0.0, 0.0565, -0.070 + 0.060 * i), (0.030, 0.0022, 0.006),
                     bevel=0.0006), "steel")

    # ---- 左侧拉机柄（FAL 的招牌）+ 三段保险
    base.add(cyl((-0.030, 0.012, 0.000), 0.008, 0.024, axis="x", segs=12), "steel")
    base.add(box((-0.046, 0.012, 0.000), (0.014, 0.014, 0.016), bevel=0.001), "steel")
    base.add(box((-0.0275, 0.006, 0.078), (0.005, 0.014, 0.046), bevel=0.001),
             "steel_dark")
    for z in (-0.120, -0.060, 0.050, 0.120):
        for s in (-1.0, 1.0):
            add_screw(base, (s * 0.0262, 0.010, z), axis="x", r=0.003, h=0.002)

    # ---- 下机匣 + 弹匣井
    base.add(prism([(0.158, -0.006), (0.158, -0.026), (0.130, -0.046), (0.086, -0.046),
                    (0.0845, -0.063), (-0.0205, -0.063), (-0.0185, -0.046),
                    (-0.118, -0.040), (-0.124, -0.006), (-0.096, -0.006)],
                   0.048, axis="x", bevel=0.0025, segs=2), "steel")
    base.add(prism([(0.090, -0.058), (0.088, -0.066), (-0.024, -0.066), (-0.022, -0.058)],
                   0.050, axis="x", bevel=0.002), "steel")
    for s in (-1.0, 1.0):
        base.add(box((s * 0.0245, -0.006, 0.000), (0.0012, 0.0018, 0.230), bevel=0.0),
                 "port")

    # ---- 扳机组 + 握把
    add_trigger_group(base, 0.020, 0.095, -0.048, -0.084)
    add_pistol_grip(base, (0.0, -0.090, 0.120), (0.034, 0.096, 0.046), 16.0,
                    mat="polymer", reach=0.012)

    # ---- 顶部导轨
    add_rail(base, 0.120, -0.170, RAIL_Y)

    # ---- 护木：聚合物壳 + 三段大散热孔（真开孔）
    hg = Part("hg")
    hg.add(box((0.0, 0.004, -0.260), (0.050, 0.062, 0.220), bevel=0.010, segs=3),
             "polymer")
    cav = Part("cav")
    cav.add(cyl((0.0, 0.012, -0.260), 0.0170, 0.250, axis="z", segs=24, bevel=0.0), "port")
    hg.cut(cav)
    slots = Part("slots")
    for i in range(3):
        z = -0.200 - 0.055 * i
        for s in (-1.0, 1.0):
            slots.add(box((s * 0.0255, 0.008, z), (0.016, 0.026, 0.040), bevel=0.008),
                      "port")
    hg.cut(slots)
    base.merge(hg)

    # ---- 提把（两根支柱 + 横梁）
    base.add(box((0.0, 0.064, -0.160), (0.014, 0.008, 0.140), bevel=0.002), "steel")
    base.add(box((0.0, 0.048, -0.095), (0.010, 0.026, 0.010), bevel=0.001), "steel")
    base.add(box((0.0, 0.048, -0.225), (0.010, 0.026, 0.010), bevel=0.001), "steel")

    # ---- 枪管
    barrel = [(-0.150, 0.0115), (-0.370, 0.0115), (-0.374, 0.0100), (MUZZLE_Z, 0.0100),
              (MUZZLE_Z, 0.0045), (MUZZLE_Z + 0.030, 0.0045)]
    base.add(lathe(barrel, segs=24, axis="z", origin=(0.0, BY), cap_end=False), "steel")
    base.add(tube((0.0, -0.016, -0.350), 0.0075, 0.0045, 0.003, axis="x", segs=14),
             "steel")
    parts.append(base)

    # ---- 弹匣（20 发 7.62x51）
    parts.extend(_mags((0.0, -0.047, 0.045),
                       standard=(0.042, 0.168, 0.070, 6.0, 6.0, "steel", 3),
                       quick=(0.042, 0.120, 0.070, 6.0, 4.0, "polymer", 2),
                       extended=(0.042, 0.200, 0.070, 6.0, 8.0, "polymer", 4),
                       drum_mat="steel"))

    none_part, none_tip = _fal_flash_hider(MUZZLE_Z, BY)
    for key, (p, tip) in _muzzles(MUZZLE_Z, BY, 0.0100, none_part, none_tip).items():
        parts.append(p)
        anchors.append(Anchor("MuzzleTip_" + key, (0.0, BY, tip)))

    # ---- 固定枪托
    parts.extend(fixed_stock_variants(
        0.145,
        [(0.145, 0.034), (0.145, -0.026), (0.250, -0.032), (0.392, -0.044),
         (0.398, -0.014), (0.398, 0.028), (0.330, 0.042), (0.200, 0.038)],
        0.044, "polymer").values())

    parts.extend(build_grip_variants(-0.260, -0.027).values())

    anchors.append(Anchor("Anchor_Muzzle", (0.0, BY, MUZZLE_Z - 0.028)))
    anchors.append(Anchor("Anchor_GripRear", (0.0, -0.09, 0.10)))
    anchors.append(Anchor("Anchor_GripFront", (0.0, -0.04, -0.26)))
    anchors.append(Anchor("Anchor_Optic", (0.0, RAIL_Y + 0.0072, -0.05)))
    return parts, anchors


BUILDERS = {
    "hk416": build_hk416,
    "hk416x": build_hk416x,
    "scar_l": build_scar_l,
    "g36c": build_g36c,
    "fal": build_fal,
}

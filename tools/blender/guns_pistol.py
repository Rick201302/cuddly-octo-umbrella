"""手枪家族（Glock 17 / M1911A1 / P320 / 沙漠之鹰）的建模代码。

由 tools/blender/gen_all.py 统一调用：
    blender.exe --background --python tools/blender/gen_all.py -- glock17 m1911 p320 deagle

坐标、节点命名、材质名全部沿用 tools/blender/gen_weapons.py 的约定：
x 右、y 上、z 朝后，枪口朝 -z，单位米。

尺寸照旧程序化模型（scripts/weapons/weapon_model.gd 的 _build_pistol / _build_p320 /
_build_deagle）抄：套筒顶面高度决定机瞄光轴，枪管末端决定枪口标记，握把位置决定握点。
手枪只建弹匣变体（Mag_standard / quick / extended），不建枪口、枪托、握把节点。

注意弹匣的倾斜方向：add_pistol_grip 的 angle 是"顶部朝前"（握把底朝后），
而 mag_stick 的 angle 是"底部朝前"，所以手枪弹匣要传 **-angle** 才和握把同向。
"""

import math

from gen_weapons import (Anchor, Part, add_pistol_grip, add_trigger_group, box, cyl,
                         lathe, mag_stick, prism, tube)


# ================================================================ 通用
def _pistol_mags(parts, top, size, angle, mat="steel", plate_mat="polymer",
                 plate_size=None,
                 plates=(("standard", 0.100, 0.006), ("quick", 0.100, 0.016),
                         ("extended", 0.118, 0.010))):
    """手枪弹匣：匣身插在握把里，只露出底板。angle 与握把一致（底朝后）。"""
    w, _h, d = size
    a = math.radians(angle)
    for name, h, plate in plates:
        m = Part("Mag_" + name)
        mag_stick(m, top, (w, h, d), -angle, curve=0.0, mat=mat, insert=0.004)
        m.add(box((0.0, top[1] - h * math.cos(a) - plate * 0.5,
                   top[2] + h * math.sin(a)),
                  plate_size or (w + 0.006, plate, d + 0.008), bevel=0.002,
                  rot=(-angle, 0.0, 0.0)), plate_mat)
        parts.append(m)


def _serrations(base, x, y, z0, step, count, height, mat="port"):
    """套筒两侧的防滑纹。"""
    for s in (-1.0, 1.0):
        for i in range(count):
            base.add(box((s * x, y, z0 - step * i), (0.0012, height, 0.003),
                         bevel=0.0), mat)


def _barrel(base, by, z_start, z_end, r, bore=0.0045, mat="steel"):
    prof = [(z_start, r), (z_end, r), (z_end, bore), (z_end + 0.020, bore)]
    base.add(lathe(prof, segs=18, axis="z", origin=(0.0, by), cap_end=False), mat)


def _anchors(anchors, by, muzzle_z, optic_y):
    anchors.append(Anchor("Anchor_Muzzle", (0.0, by, muzzle_z)))
    anchors.append(Anchor("Anchor_GripRear", (0.0, -0.075, 0.055)))
    anchors.append(Anchor("Anchor_GripFront", (0.0, -0.035, -0.09)))
    anchors.append(Anchor("Anchor_Optic", (0.0, optic_y, -0.02)))


# ================================================================ Glock 17
def build_glock17():
    """Glock 17：方棱套筒 + 聚合物套筒座 + 无击锤 + 握把背拱。"""
    parts = []
    anchors = []
    BY = 0.026
    MUZZLE_Z = -0.121    # 套筒前端 -0.115，枪管只探出 6mm
    base = Part("Base")

    # 套筒：钢（黑氮化），前段方棱，抛壳窗真开孔
    slide = Part("slide")
    slide.add(prism([(0.075, 0.047), (-0.115, 0.047), (-0.115, 0.016), (0.075, 0.016)],
                    0.030, axis="x", bevel=0.0025, segs=2), "steel_dark")
    cut = Part("cut")
    cut.add(box((0.0152, 0.040, -0.012), (0.006, 0.012, 0.036), bevel=0.001), "port")
    slide.cut(cut, min_vol=0.6)
    base.merge(slide)
    base.add(box((0.0112, 0.038, -0.016), (0.006, 0.010, 0.030), bevel=0.001), "steel")
    _serrations(base, 0.0152, 0.030, 0.056, 0.006, 6, 0.026)
    # 套筒后端击针板
    base.add(box((0.0, 0.030, 0.0755), (0.020, 0.022, 0.002), bevel=0.0006), "steel")
    # 套筒座：聚合物，前段带方形防尘盖 + 一小段导轨
    base.add(prism([(0.080, -0.015), (0.080, 0.016), (-0.113, 0.016), (-0.113, 0.000),
                    (-0.062, -0.015)], 0.027, axis="x", bevel=0.002), "polymer")
    base.add(box((0.0, -0.0170, -0.088), (0.020, 0.005, 0.040), bevel=0.001), "polymer")
    for i in range(3):
        base.add(box((0.0, -0.0200, -0.074 - 0.012 * i), (0.021, 0.003, 0.006),
                     bevel=0.0006), "polymer")
    # 左侧套筒止动杆 / 分解卡笋
    base.add(box((-0.0148, 0.012, 0.022), (0.002, 0.006, 0.028), bevel=0.0008),
             "steel_dark")
    base.add(box((-0.0140, 0.007, -0.030), (0.002, 0.005, 0.010), bevel=0.0006),
             "steel_dark")
    _barrel(base, BY, -0.0975, MUZZLE_Z, 0.0075)
    add_trigger_group(base, -0.030, 0.036, -0.015, -0.060)
    add_pistol_grip(base, (0.0, -0.062, 0.056), (0.029, 0.098, 0.044), 12.0,
                    mat="polymer", reach=0.010, cap_mat="polymer")
    parts.append(base)

    _pistol_mags(parts, (0.0, -0.014, 0.046), (0.021, 0.100, 0.034), 12.0,
                 mat="steel", plate_mat="polymer")
    _anchors(anchors, BY, MUZZLE_Z, 0.047)
    return parts, anchors


# ================================================================ M1911A1
def build_m1911():
    """M1911A1：钢制套筒与套筒座 + 外露击锤 + 护尾 + 木质握把护板。"""
    parts = []
    anchors = []
    BY = 0.026
    MUZZLE_Z = -0.124    # 套筒前端 -0.118，枪管只探出 6mm
    base = Part("Base")

    slide = Part("slide")
    slide.add(prism([(0.078, 0.047), (-0.118, 0.047), (-0.118, 0.016), (0.078, 0.016)],
                    0.028, axis="x", bevel=0.0025, segs=2), "steel")
    cut = Part("cut")
    cut.add(box((0.0142, 0.040, -0.010), (0.006, 0.012, 0.038), bevel=0.001), "port")
    slide.cut(cut, min_vol=0.6)
    base.merge(slide)
    base.add(box((0.0102, 0.038, -0.014), (0.006, 0.010, 0.032), bevel=0.001),
             "steel_dark")
    _serrations(base, 0.0142, 0.030, 0.058, 0.005, 8, 0.026)
    # 枪管套筒（bushing）+ 枪管
    base.add(tube((0.0, BY, -0.1195), 0.0098, 0.0058, 0.006, axis="z", segs=18), "steel")
    # 套筒座：钢
    base.add(prism([(0.082, -0.014), (0.082, 0.016), (-0.116, 0.016), (-0.116, 0.004),
                    (-0.058, -0.014)], 0.026, axis="x", bevel=0.002), "steel")
    # 护尾（握把保险）
    base.add(prism([(0.070, 0.014), (0.106, 0.026), (0.106, 0.006), (0.082, -0.014),
                    (0.070, -0.014)], 0.0266, axis="x", bevel=0.003), "steel")
    # 击锤（马刺式）
    base.add(box((0.0, 0.034, 0.092), (0.008, 0.018, 0.012), bevel=0.001,
                 rot=(-25.0, 0.0, 0.0)), "steel_dark")
    # 左侧：套筒止动杆 + 拇指保险 + 弹匣释放钮
    base.add(box((-0.0140, 0.018, 0.030), (0.002, 0.006, 0.030), bevel=0.0008),
             "steel_dark")
    base.add(box((-0.0142, 0.022, 0.064), (0.003, 0.008, 0.016), bevel=0.001),
             "steel_dark")
    base.add(cyl((-0.0140, 0.004, 0.050), 0.0040, 0.004, axis="x", segs=12), "steel_dark")
    _barrel(base, BY, -0.0975, MUZZLE_Z, 0.0072)
    add_trigger_group(base, -0.030, 0.036, -0.015, -0.058)
    add_pistol_grip(base, (0.0, -0.062, 0.056), (0.028, 0.098, 0.044), 12.0,
                    mat="steel", reach=0.010, cap_mat="steel_dark")
    # 木质握把护板（盖住防滑纹）
    for s in (-1.0, 1.0):
        base.add(box((s * 0.0148, -0.066, 0.056), (0.0024, 0.072, 0.034), bevel=0.001,
                     rot=(-12.0, 0.0, 0.0)), "wood")
    parts.append(base)

    _pistol_mags(parts, (0.0, -0.014, 0.046), (0.016, 0.100, 0.034), 12.0,
                 mat="steel", plate_mat="steel_dark", plate_size=(0.024, 0.006, 0.040))
    _anchors(anchors, BY, MUZZLE_Z, 0.047)
    return parts, anchors


# ================================================================ P320
def build_p320():
    """SIG P320：方正短套筒（枪口端斜切）+ 聚合物套筒座 + 皮卡汀尼导轨。"""
    parts = []
    anchors = []
    BY = 0.026
    MUZZLE_Z = -0.112    # 套筒前端 -0.106，枪管只探出 6mm
    base = Part("Base")

    slide = Part("slide")
    slide.add(prism([(0.070, 0.048), (-0.106, 0.048), (-0.106, 0.016), (0.070, 0.016)],
                    0.031, axis="x", bevel=0.0025, segs=2), "steel")
    cut = Part("cut")
    cut.add(box((0.0158, 0.040, -0.008), (0.006, 0.012, 0.032), bevel=0.001), "port")
    # 枪口端顶部的斜切
    cut.add(box((0.0, 0.052, -0.112), (0.040, 0.016, 0.030), bevel=0.0,
                rot=(28.0, 0.0, 0.0)), "port")
    slide.cut(cut, min_vol=0.6)
    base.merge(slide)
    base.add(box((0.0118, 0.038, -0.012), (0.006, 0.010, 0.026), bevel=0.001),
             "steel_dark")
    _serrations(base, 0.0158, 0.031, 0.052, 0.008, 4, 0.028)
    _serrations(base, 0.0158, 0.031, -0.064, 0.008, 4, 0.026)
    # 套筒座：聚合物 + 防尘盖下的三段导轨齿
    base.add(prism([(0.078, -0.014), (0.078, 0.016), (-0.108, 0.016), (-0.108, 0.002),
                    (-0.060, -0.014)], 0.027, axis="x", bevel=0.002), "polymer")
    base.add(box((0.0, -0.0165, -0.078), (0.022, 0.007, 0.056), bevel=0.0015), "polymer")
    for i in range(3):
        base.add(box((0.0, -0.0210, -0.058 - 0.014 * i), (0.021, 0.004, 0.006),
                     bevel=0.0006), "polymer")
    base.add(box((-0.0150, 0.022, 0.022), (0.002, 0.007, 0.018), bevel=0.0008),
             "steel_dark")
    _barrel(base, BY, -0.091, MUZZLE_Z, 0.0078)
    add_trigger_group(base, -0.034, 0.040, -0.016, -0.062)
    add_pistol_grip(base, (0.0, -0.064, 0.058), (0.028, 0.100, 0.045), 10.0,
                    mat="polymer", reach=0.012)
    parts.append(base)

    _pistol_mags(parts, (0.0, -0.014, 0.048), (0.021, 0.100, 0.034), 10.0,
                 mat="steel", plate_mat="polymer")
    _anchors(anchors, BY, MUZZLE_Z, 0.048)
    return parts, anchors


# ================================================================ 沙漠之鹰
def build_deagle():
    """Desert Eagle：军绿涂装的 .50 AE 导气式手枪。宽套筒、顶部加强筋、
    前伸的枪管罩与双侧导气管是它最大的外形差别。"""
    parts = []
    anchors = []
    BY = 0.030
    MUZZLE_Z = -0.224
    base = Part("Base")

    # 套筒：宽 38mm，顶面 0.048（压在机瞄光轴下面），抛壳窗真开孔
    slide = Part("slide")
    slide.add(prism([(0.090, 0.048), (-0.142, 0.048), (-0.142, 0.012), (0.090, 0.012)],
                    0.038, axis="x", bevel=0.003, segs=2), "od_green")
    cut = Part("cut")
    cut.add(box((0.0195, 0.040, -0.010), (0.006, 0.013, 0.038), bevel=0.001), "port")
    slide.cut(cut, min_vol=0.6)
    base.merge(slide)
    base.add(box((0.0150, 0.038, -0.014), (0.006, 0.010, 0.032), bevel=0.001),
             "steel_dark")
    # 顶部纵向加强筋（德鹰标志性的方棱顶面）
    base.add(box((0.0, 0.0465, -0.030), (0.030, 0.005, 0.206), bevel=0.0012), "od_green")
    # 前段枪管罩：比套筒窄，一直伸到枪口
    base.add(box((0.0, 0.034, -0.156), (0.030, 0.028, 0.062), bevel=0.0025), "od_green")
    # 双侧导气管
    for s in (-1.0, 1.0):
        base.add(box((s * 0.0198, 0.022, -0.116), (0.011, 0.016, 0.066), bevel=0.0015),
                 "steel")
    _serrations(base, 0.0195, 0.030, 0.052, 0.009, 5, 0.030)
    # 外露击锤 + 套筒后端板
    base.add(box((0.0, 0.036, 0.104), (0.008, 0.018, 0.012), bevel=0.001,
                 rot=(-22.0, 0.0, 0.0)), "steel")
    base.add(box((0.0, 0.028, 0.104), (0.032, 0.030, 0.012), bevel=0.0015), "od_green")
    # 枪管 + 枪口制退器（顶部三道泄压槽）
    base.add(lathe([(-0.176, 0.0115), (-0.206, 0.0115), (-0.206, 0.0060),
                    (-0.186, 0.0060)], segs=20, axis="z", origin=(0.0, BY),
                   cap_end=False), "steel")
    brake = Part("brake")
    brake.add(tube((0.0, BY, -0.214), 0.0128, 0.0060, 0.020, axis="z", segs=20), "steel")
    c = Part("cut")
    for i in range(3):
        c.add(box((0.0, BY + 0.0125, -0.206 - 0.007 * i), (0.016, 0.006, 0.004),
                  bevel=0.0), "port")
    brake.cut(c)
    base.merge(brake)
    # 套筒座 + 防尘盖
    base.add(box((0.0, 0.000, 0.014), (0.034, 0.034, 0.180), bevel=0.003), "od_green")
    base.add(box((0.0, -0.014, -0.070), (0.030, 0.012, 0.062), bevel=0.002), "od_green")
    add_trigger_group(base, -0.030, 0.048, -0.010, -0.078)
    add_pistol_grip(base, (0.0, -0.070, 0.066), (0.034, 0.108, 0.052), 15.0,
                    mat="od_green", reach=0.014)
    parts.append(base)

    _pistol_mags(parts, (0.0, -0.016, 0.050), (0.024, 0.108, 0.040), 15.0,
                 mat="steel", plate_mat="steel_dark", plate_size=(0.038, 0.010, 0.058))
    _anchors(anchors, BY, MUZZLE_Z, 0.049)
    return parts, anchors


BUILDERS = {
    "glock17": build_glock17,
    "m1911": build_m1911,
    "p320": build_p320,
    "deagle": build_deagle,
}

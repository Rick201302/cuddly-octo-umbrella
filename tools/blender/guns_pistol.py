"""手枪家族（M9 / Glock 17 / M1911A1 / P320 / 沙漠之鹰）的高精度程序化建模。

由 tools/blender/gen_all.py 统一调用：
    blender.exe --background --python tools/blender/gen_all.py -- pistol glock17 m1911 p320 deagle

坐标、节点命名、材质名沿用 tools/blender/gen_weapons.py 的约定：
x 右、y 上、z 朝后，枪口朝 -z，单位米；锚点位置和弹匣节点契约保持不变。
本文件只做几何与材质槽分配，材质调色仍走 gen_weapons._MAT_COLORS；运行时
weapon_glb.gd 会按材质名重建 StandardMaterial3D，不读取 GLB 内嵌的 PBR 因数。

手枪只建 Base + Mag_standard / Mag_quick / Mag_extended；不建枪口、枪托、握把节点。
"""
import math

from gen_weapons import (Anchor, Part, box, cyl, lathe, mag_stick, prism, tube,
                         _trigger_blade, _trigger_guard_bow)

# ================================================================ 通用细节件
def _local_to_world(center, angle, x, y, z):
    """握把局部坐标（y 沿握把向上）转到世界坐标，angle 是后倾角（度）。"""
    a = math.radians(-angle)
    c, s = math.cos(a), math.sin(a)
    return (center[0] + x, center[1] + y * c - z * s, center[2] + y * s + z * c)


def _oct(z, y, hz, hy, c):
    """侧视八边形（z,y 平面），中心 (z,y)，半宽 hz、半高 hy、切角 c。"""
    c = min(c, hz * 0.9, hy * 0.9)
    return [(z + hz - c, y + hy), (z + hz, y + hy - c), (z + hz, y - hy + c),
            (z + hz - c, y - hy), (z - hz + c, y - hy), (z - hz, y - hy + c),
            (z - hz, y + hy - c), (z - hz + c, y + hy)]


def _side_cyl(base, s, x_surface, y, z, r, thick, mat, segs=16, bevel=0.00035):
    """贴在左右侧面上的圆钮/销钉头；x_surface 是本体外表面，略嵌入。"""
    c = (s * (x_surface + thick * 0.5 - 0.0003), y, z)
    base.add(cyl(c, r, thick, axis="x", segs=segs, bevel=min(bevel, r * 0.3, thick * 0.3)), mat)


def _screw(base, s, x_surface, y, z, r=0.0019, depth=0.0012, mat="steel_dark",
           slot_mat="port", slot_angle=35.0):
    """带一字槽的埋头螺钉（用于握把/护板/套筒座外露销钉）。"""
    _side_cyl(base, s, x_surface, y, z, r, depth, mat, segs=14, bevel=r * 0.22)
    outer = x_surface + depth - 0.0002
    c = (s * (outer + 0.00008), y, z)
    base.add(box(c, (0.00032, r * 1.05, r * 0.24), bevel=0.0, rot=(slot_angle, 0.0, 0.0)), slot_mat)


def _side_plate(base, s, x_surface, cz, cy, hz, hy, thick, mat, chamfer=0.0014,
                bevel=0.00075, segs=2):
    """在侧面贴一块有切角的凸起控制件/按钮（z,y 尺寸 hz,hy）。"""
    prof = _oct(cz, cy, hz, hy, chamfer)
    at = s * (x_surface + thick * 0.5 - 0.00035)
    base.add(prism(prof, thick, axis="x", at=at, bevel=bevel, segs=segs), mat)


def _front_sight(base, z, slide_top, top_y, width=0.0046, mat="steel_dark", dot_mat="accent"):
    """低矮的斜坡前准星，顶部不超过 top_y；背部嵌一颗亮色瞄准点。"""
    fh = top_y - slide_top
    prof = [(z + 0.0075, slide_top - 0.0010), (z + 0.0068, slide_top + fh * 0.28),
            (z + 0.0042, top_y), (z - 0.0024, top_y - 0.00012),
            (z - 0.0050, slide_top + fh * 0.38), (z - 0.0070, slide_top - 0.0010)]
    base.add(prism(prof, width, axis="x", bevel=0.00055, segs=1), mat)
    base.add(cyl((0.0, slide_top + fh * 0.62, z + 0.0049), min(0.00105, width * 0.23),
                 0.0012, axis="z", segs=12, bevel=0.00028), dot_mat)


def _rear_sight(base, z, slide_top, top_y, width=0.020, gap=0.0030, ear_w=0.0062,
                mat="steel_dark", dot_mat="accent"):
    """燕尾底座 + 左右两耳构成真实 U 形缺口，两耳背面各一颗亮色点。"""
    base.add(prism([(z + 0.0080, slide_top - 0.0010), (z + 0.0068, slide_top + 0.0015),
                    (z + 0.0046, slide_top + 0.0021), (z - 0.0056, slide_top + 0.0022),
                    (z - 0.0082, slide_top + 0.0003), (z - 0.0082, slide_top - 0.0010)],
                   width, axis="x", bevel=0.00055, segs=1), mat)
    ear_w = min(ear_w, (width - gap) * 0.5 - 0.0004)
    prof = [(z + 0.0054, slide_top + 0.0006), (z + 0.0036, top_y - 0.00065),
            (z + 0.0024, top_y), (z - 0.0038, top_y), (z - 0.0068, slide_top + 0.0008)]
    for s in (-1.0, 1.0):
        cx = s * (gap + ear_w) * 0.5
        base.add(prism(prof, ear_w, axis="x", at=cx, bevel=0.0005, segs=1), mat)
        base.add(cyl((cx, slide_top + (top_y - slide_top) * 0.55, z + 0.0041),
                     min(0.00095, ear_w * 0.18), 0.0011, axis="z", segs=12, bevel=0.00025), dot_mat)


def _sights(base, slide_top, front_z, rear_z, top_y, mat="steel_dark",
            front_mat=None, rear_mat=None, dot_mat="accent", rear_width=0.020,
            rear_gap=0.0030, rear_ear=0.0062, front_width=0.0046):
    _front_sight(base, front_z, slide_top, top_y, front_width, front_mat or mat, dot_mat)
    _rear_sight(base, rear_z, slide_top, top_y, rear_width, rear_gap, rear_ear, rear_mat or mat, dot_mat)


def _cocking_serrations(base, half_w, y, z0, count, step, height, rib_mat, slot_mat="carbon",
                         rib_w=0.0020, depth=0.0015, slant=0.0, backing=True, back_t=0.0010, bevel=0.00052):
    """真实凸起的斜向防滑肋：深色嵌槽底 + 两侧有厚度的倒角金属肋。

    z0 是最靠后的一根中心；其余向枪口方向等距排布。肋完全落在套筒侧面之上，
    不再像旧版那样用几片零厚度黑色贴片假装沟槽。
    """
    zc = z0 - step * (count - 1) * 0.5
    span = (count - 1) * step + rib_w * 2.4
    for s in (-1.0, 1.0):
        if backing:
            base.add(box((s * (half_w + back_t * 0.5 - 0.0002), y, zc),
                         (back_t, height * 0.94, span), bevel=0.00032, segs=1), slot_mat)
            rx = half_w + back_t + depth * 0.5 - 0.0002
        else:
            rx = half_w + depth * 0.5 - 0.00045
        for i in range(count):
            z = z0 - step * i
            base.add(box((s * rx, y, z), (depth, height, rib_w), bevel=bevel, segs=1,
                         rot=(slant, 0.0, 0.0)), rib_mat)


def _trigger_group(base, front_z, rear_z, top_y, bottom_y, guard_mat="polymer",
                   trigger_mat="steel_dark", trigger_width=0.0064, guard_width=0.0090,
                   safety_mat=None, safety_width=0.0024, trigger_bevel=0.00065):
    """沿用整弓护圈/弧形扳机轮廓，但按枪型分别指定护圈/扳机材质并加扳机保险片。"""
    base.add(prism(_trigger_guard_bow(front_z, rear_z, top_y, bottom_y), guard_width,
                   axis="x", bevel=0.0), guard_mat)
    base.add(prism(_trigger_blade(front_z, bottom_y), trigger_width, axis="x",
                   bevel=trigger_bevel, segs=1), trigger_mat)
    if safety_mat:
        base.add(prism(_trigger_blade(front_z - 0.00085, bottom_y + 0.0017), safety_width,
                       axis="x", bevel=0.00042, segs=1), safety_mat)


def _pistol_mags(parts, top, size, angle, mat="steel", plate_mat="polymer", plate_size=None,
                 plates=(("standard", 0.100, 0.012), ("quick", 0.100, 0.017),
                         ("extended", 0.118, 0.012))):
    """手枪弹匣：隐藏 mag_stick 自带小底板，外面套一只更大的圆角精加工底板。

    旧版 mag_stick 已建一块底板，_pistol_mags 又叠一块，预览底部出现三层台阶；
    这里把外层底板做成完全包住内层的最小厚度/宽度，固定件不再重复加底盖。
    """
    w, h, d = size
    a = math.radians(angle)
    for name, h, plate in plates:
        m = Part("Mag_" + name)
        mag_stick(m, top, (w, h, d), -angle, curve=0.0, mat=mat, insert=0.004,
                  plate_mat=plate_mat)
        # mag_stick 的最后一块底板中心在 top - up*(h + insert + 0.003)。
        bottom_y = top[1] - (h + 0.007) * math.cos(a)
        bottom_z = top[2] + (h + 0.007) * math.sin(a)
        outer = plate_size or (w + 0.011, plate, d + 0.013)
        psw = max(plate[0] if isinstance(plate, tuple) else outer[0], w + 0.007)
        psh = max(plate[1] if isinstance(plate, tuple) else plate, 0.013)
        psd = max(plate[2] if isinstance(plate, tuple) else outer[2], d + 0.009)
        # 精加工底板：侧视带前唇的扁梯形，沿 x 拉宽，整体随弹匣后倾角旋转。
        dz = psd * 0.5
        dy = psh * 0.5
        prof = [(dz - 0.0012, dy), (dz - 0.0018, -dy), (-dz + 0.0030, -dy),
                (-dz, -dy + 0.0022), (-dz, dy - 0.0030), (-dz + 0.0030, dy)]
        m.add(prism(prof, psw, axis="x", at=0.0, bevel=0.0019, segs=2,
                    rot=(-angle, 0.0, 0.0), move=(0.0, bottom_y, bottom_z)), plate_mat)
        parts.append(m)


def _pistol_grip(base, pos, size, angle, mat="polymer", reach=0.0, panel_mat="rubber",
                 pip_mat="polymer", pip_size=0.0016, pip_rows=13, pip_cols=10,
                 grooves=3, collar_mat=None, panel_thick=0.0024, panel_h=0.31, panel_d=0.36,
                 medallion_mat=None, medallion_r=0.0052, medallion_dark="steel_dark",
                 panel=True):
    """人体工学握把：曲面指槽骨架 + 八边倒角嵌片 + 真实凸起防滑菱纹 + 底缘收口。

    保留旧的 pos/size/angle/reach 语义（顶部沿握把轴多伸 reach，底端仍由弹匣盖收尾），
    去掉旧版重复底盖，侧面不再是矩形贴片 + 几根悬空横条。
    """
    w, h, d = size
    rad = math.radians(angle)
    axis = (0.0, math.cos(rad), -math.sin(rad))
    center = (pos[0] + axis[0] * reach * 0.5, pos[1] + axis[1] * reach * 0.5,
              pos[2] + axis[2] * reach * 0.5)
    body_h = h + reach
    # 骨架侧视轮廓：+z 是掌托/后背带，-z 是虎口前缘指槽。
    prof = []
    n = 14
    for i in range(n + 1):
        t = i / n
        y = body_h * 0.5 - body_h * t
        bulge = 0.0034 * (math.sin(t * math.pi) ** 1.15)
        heel = 0.0014 * (t ** 5)
        prof.append((d * 0.5 + bulge + heel, y))
    for i in range(n + 1):
        t = 1.0 - i / n
        y = body_h * 0.5 - body_h * t
        swell = 0.0012 * math.sin(t * math.pi)
        wave = 0.0020 * math.sin(t * math.pi * grooves * 2.0) if 0.09 < t < 0.91 else 0.0
        prof.append((-(d * 0.5 + swell + max(wave, -0.0007)), y))
    bm = prism(prof, w, axis="x", bevel=0.0032, segs=2, rot=(-angle, 0.0, 0.0), move=tuple(center))
    base.add(bm, mat)

    if panel:
        hp = h * panel_h
        dp = d * panel_d
        cy = -reach * 0.5
        thick = panel_thick
        p_at = w * 0.5 + thick * 0.5 - 0.00045
        c = min(hp, dp) * 0.26
        octp = [(dp - c + 0.0, cy + hp), (dp, cy + hp - c), (dp, cy - hp + c),
                (dp - c, cy - hp), (-dp + c, cy - hp), (-dp, cy - hp + c),
                (-dp, cy + hp - c), (-dp + c, cy + hp)]
        x_out = w * 0.5 + thick - 0.00045
        med_cy = cy + hp * 0.08
        exclude_r = medallion_r * 1.34 if medallion_mat else 0.0
        for s in (-1.0, 1.0):
            base.add(prism(octp, thick, axis="x", at=s * p_at, bevel=0.0010, segs=2,
                           rot=(-angle, 0.0, 0.0), move=tuple(center)), panel_mat)
            if medallion_mat:
                mx, my, mz = _local_to_world(center, angle, s * (x_out + 0.00035), med_cy, 0.0)
                base.add(cyl((mx, my, mz), medallion_r, 0.0013, axis="x", segs=22, bevel=0.00032),
                         medallion_mat)
                mx2, my2, mz2 = _local_to_world(center, angle, s * (x_out + 0.00105), med_cy, 0.0)
                base.add(cyl((mx2, my2, mz2), medallion_r * 0.57, 0.0007, axis="x", segs=16,
                             bevel=0.00020), medallion_dark)
                # 内芯的一字槽，让握把徽章看起来是真实拧进去的螺钉。
                _screw(base, s, x_out + 0.00105, my2, mz2, r=medallion_r * 0.34, depth=0.00055,
                       mat=medallion_dark, slot_mat="port", slot_angle=18.0)
            if pip_rows > 0 and pip_cols > 0 and pip_mat:
                sy = hp * 1.56 / max(pip_rows - 1, 2)
                sz = dp * 1.56 / max(pip_cols - 1, 2)
                depth = pip_size * 0.72
                for r in range(pip_rows):
                    ly = cy + (r - (pip_rows - 1) * 0.5) * sy
                    shift = 0.5 * sz if (r % 2) else 0.0
                    for cidx in range(pip_cols):
                        lz = (cidx - (pip_cols - 1) * 0.5) * sz + shift
                        ny = (ly - cy) / (hp * 0.86)
                        nz = lz / (dp * 0.86)
                        if ny * ny + nz * nz > 1.0:
                            continue
                        if medallion_mat and ((ly - med_cy) ** 2 + lz * lz) < exclude_r ** 2:
                            continue
                        wx, wy, wz = _local_to_world(center, angle,
                                                    s * (x_out + depth * 0.5 - 0.0002), ly, lz)
                        base.add(box((wx, wy, wz), (depth, pip_size, pip_size), bevel=0.0,
                                     rot=(45.0 - angle, 0.0, 0.0)), pip_mat)
    if collar_mat:
        ly = -body_h * 0.5 + 0.0034
        cw = _local_to_world(center, angle, 0.0, ly, 0.0)
        base.add(box(cw, (w + 0.0032, 0.0062, d + 0.0032), bevel=0.0017, segs=2,
                     rot=(-angle, 0.0, 0.0)), collar_mat)
    return center


def _lever(base, s, x_surface, y, z, length, height, mat, thick=0.0022, bevel=0.0011,
           pivot_r=0.0030, pivot_dz=0.0, pivot_dy=0.0, tilt=0.0, pad=True):
    """有圆形枢轴 + 圆角长臂 + 拇指垫的侧面控制杆（空仓挂机/保险等）。"""
    cx = s * (x_surface + thick * 0.5 - 0.00035)
    # 长臂：从枢轴向后延伸；tilt 绕 x 轴微倾，使尾端略抬离枪身。
    base.add(box((cx, y, z + length * 0.36), (thick, height * 0.68, length), bevel=bevel, segs=2,
                 rot=(tilt, 0.0, 0.0)), mat)
    _side_cyl(base, s, x_surface, y + pivot_dy, z + pivot_dz, pivot_r, thick * 1.15, mat, segs=16, bevel=0.00045)
    if pad:
        base.add(box((s * (x_surface + thick * 0.80), y + height * 0.12, z + length * 0.88),
                     (thick * 1.15, height, length * 0.30), bevel=bevel * 1.1, segs=2,
                     rot=(tilt, 0.0, 0.0)), mat)


def _pin_through(base, x_half, y, z, r, mat="steel_dark", proud=0.0011):
    """贯穿两侧的圆销，两端略凸出，侧面渲染能看到圆形销头。"""
    base.add(cyl((0.0, y, z), r, 2.0 * (x_half + proud), axis="x", segs=16, bevel=0.00045), mat)


def _hammer(base, prof, width, mat="steel", bevel=0.0011, pin_y=0.016, pin_z=0.080,
            pin_r=0.0028, x_half=0.0132, pin_mat="steel_dark"):
    """外露击锤：侧视弯曲轮廓拉成窄片，圆角倒边；枢轴销贯穿机匣。"""
    base.add(prism(prof, width, axis="x", bevel=bevel, segs=1), mat)
    _pin_through(base, x_half, pin_y, pin_z, pin_r, pin_mat, proud=0.0014)


# ================================================================ M9（旧 pistol.glb）
def build_m9():
    """M9：磨白的开放式钢套筒（露出枪管）+ 发黑合金套筒座 + 外露击锤 + 格纹握把。

    参考 Beretta 92 的辨识轮廓：套筒顶部中段开放露出深色枪管，后段大抛壳窗、
    前后倒角，双侧保险/空仓挂机、拆卸钮、弹匣释放钮，尾部圆弧击锤与金属底板。
    """
    parts, anchors = [], []
    BY, MUZZLE_Z = 0.026, -0.121
    base = Part("Base")
    W = 0.0305

    # 下套筒轨梁：贯穿全长，中段顶面 .032，让裸露枪管（顶 .0365）高出可见。
    spine = [( -0.114, 0.0322), (0.070, 0.0322), (0.070, 0.0205), (0.064, 0.0142),
             (-0.110, 0.0142), (-0.114, 0.0205)]
    base.add(prism(spine, W, axis="x", bevel=0.0021, segs=2), "steel")
    # 后段上套筒（明亮磨白钢）：前后斜切 + 实开抛壳窗。
    rear_slide = Part("slide_rear")
    rear_prof = [(0.0715, 0.0375), (0.0685, 0.0420), (-0.0260, 0.0420), (-0.0325, 0.0392),
                 (-0.0340, 0.0310), (0.0715, 0.0310)]
    rear_slide.add(prism(rear_prof, 0.0308, axis="x", bevel=0.0023, segs=2), "steel")
    cut = Part("cut")
    cut.add(box((0.0160, 0.0376, -0.0100), (0.0066, 0.0108, 0.0405), bevel=0.0009), "port")
    rear_slide.cut(cut, min_vol=0.6)
    base.merge(rear_slide)
    # 空腔中的枪管闭锁块与右侧抛壳挺。
    base.add(box((0.0112, 0.0368, -0.0130), (0.0065, 0.0090, 0.0335), bevel=0.00095), "steel_dark")
    base.add(box((0.0158, 0.0396, -0.0320), (0.0015, 0.0025, 0.0155), bevel=0.00055), "steel_dark")
    # 前段套筒（带鼻部斜切与一体式准星座）。
    front_prof = [(-0.0935, 0.0320), (-0.0940, 0.0420), (-0.1045, 0.0420),
                  (-0.1125, 0.0378), (-0.1140, 0.0315), (-0.1115, 0.0145), (-0.1040, 0.0145),
                  (-0.0980, 0.0210)]
    base.add(prism(front_prof, 0.0308, axis="x", bevel=0.0021, segs=2), "steel")
    # 裸露枪管：较深色枪钢 + 多段台阶外径，前端出弹口有真实倒角内孔。
    barrel_prof = [(-0.0290, 0.0104), (-0.0470, 0.0104), (-0.0482, 0.0097), (-0.0585, 0.0097),
                   (-0.0598, 0.0090), (-0.0910, 0.0086), (-0.0935, 0.0094), (-0.1060, 0.0094),
                   (-0.1080, 0.0085), (-0.1165, 0.0085), (-0.1190, 0.0080), (MUZZLE_Z, 0.0080),
                   (MUZZLE_Z, 0.0053), (MUZZLE_Z + 0.022, 0.0053)]
    base.add(lathe(barrel_prof, segs=24, axis="z", origin=(0.0, BY), cap_end=False), "steel_dark")
    # 枪口冠圈：一圈亮钢细环，近看形成明暗边。
    base.add(lathe([(MUZZLE_Z - 0.0003, 0.0062), (MUZZLE_Z - 0.0003, 0.0083),
                    (MUZZLE_Z + 0.0014, 0.0083), (MUZZLE_Z + 0.0014, 0.0062)], segs=24,
                   axis="z", origin=(0.0, BY), closed=True), "steel")

    # 前后防滑肋：后主段 8 条，前段 4 条短肋。
    _cocking_serrations(base, 0.0154, 0.0340, 0.0535, 8, 0.00425, 0.0158, "steel",
                         slot_mat="carbon", rib_w=0.0019, depth=0.00135, slant=-7.0)
    _cocking_serrations(base, 0.0154, 0.0352, -0.1000, 4, 0.0041, 0.0100, "steel",
                         slot_mat="carbon", rib_w=0.0017, depth=0.00115, slant=-7.0)
    _sights(base, 0.0420, -0.1025, 0.0610, 0.0470, mat="steel_dark", front_mat="steel_dark",
            rear_mat="steel_dark", dot_mat="accent", rear_width=0.0205, rear_gap=0.0032,
            rear_ear=0.0063)

    # 套筒座：发黑合金，前部斜切/收腰，尾部单独做圆润护尾。
    FRAME_HALF = 0.0134
    frame_prof = [(0.078, 0.008), (0.075, 0.0150), (-0.108, 0.0150), (-0.1125, 0.0105),
                  (-0.1125, -0.0015), (-0.1040, -0.0090), (-0.0640, -0.0110),
                  (-0.0500, -0.0155), (0.0590, -0.0155), (0.0740, -0.0120), (0.0800, -0.0035)]
    base.add(prism(frame_prof, 0.0268, axis="x", bevel=0.0021, segs=2), "steel_dark")
    base.add(prism([(0.069, 0.0145), (0.084, 0.0200), (0.092, 0.0180), (0.092, 0.0105),
                    (0.084, 0.0015), (0.070, 0.0000)], 0.0268, axis="x", bevel=0.0028, segs=2), "steel_dark")
    # 后部击锤（圆弧战斗锤）+ 贯穿枢轴销。
    hammer_prof = [(0.0748, 0.0085), (0.0750, 0.0190), (0.0810, 0.0255), (0.0900, 0.0315),
                   (0.0980, 0.0350), (0.0995, 0.0315), (0.0970, 0.0280), (0.0915, 0.0240),
                   (0.0860, 0.0180), (0.0840, 0.0100), (0.0820, 0.0070)]
    _hammer(base, hammer_prof, 0.0098, mat="steel_dark", bevel=0.00115, pin_y=0.0130, pin_z=0.0780,
            pin_r=0.0030, x_half=FRAME_HALF, pin_mat="steel")

    # 套筒两侧保险/待击解脱杆（深钢，磨亮枢轴）、前后销钉。
    for s in (-1.0, 1.0):
        sx = 0.0154
        _side_cyl(base, s, sx, 0.0325, 0.0592, 0.0050, 0.0030, "steel_dark", segs=20, bevel=0.00065)
        # 上翘的解脱杆手柄：后细前圆，让侧面有层次。
        base.add(box((s * (sx + 0.0021), 0.0342, 0.0642), (0.0028, 0.0048, 0.0140),
                     bevel=0.0012, segs=2, rot=(-15.0, 0.0, 0.0)), "steel_dark")
        base.add(cyl((s * (sx + 0.0037), 0.0325, 0.0592), 0.00145, 0.0012, axis="x", segs=12,
                     bevel=0.0003), "accent")
        # 空仓挂机/释放杆：亮钢搭配深色枢轴。
        _lever(base, s, FRAME_HALF, 0.0070, 0.0130, 0.0270, 0.0066, "steel",
               thick=0.0024, bevel=0.00115, pivot_r=0.0036)
        # 分解钮/杠杆（双侧给到对称的机件细节）。
        _side_cyl(base, s, FRAME_HALF, -0.0015, -0.0315, 0.0042, 0.0025, "steel_dark", segs=18, bevel=0.00055)
        base.add(box((s * (FRAME_HALF + 0.00135), -0.0030, -0.0245), (0.0025, 0.0042, 0.0125),
                     bevel=0.0010, segs=2, rot=(12.0, 0.0, 0.0)), "steel")
        # 小销钉：分解杆座附近与扳机上方各一颗。
        _screw(base, s, FRAME_HALF, -0.0070, 0.0470, r=0.0019, depth=0.0012, mat="steel")
        _screw(base, s, FRAME_HALF, 0.0040, 0.0410, r=0.0016, depth=0.0011, mat="steel_dark")

    _trigger_group(base, -0.030, 0.036, -0.015, -0.060, guard_mat="steel_dark",
                   trigger_mat="steel", trigger_width=0.0064, guard_width=0.0092)
    _pistol_grip(base, (0.0, -0.062, 0.056), (0.029, 0.098, 0.044), 12.0, mat="polymer",
                 reach=0.010, panel_mat="rubber", pip_mat="steel_dark", pip_size=0.00165,
                 pip_rows=13, pip_cols=10, grooves=3, collar_mat="steel_dark")
    # 握把两侧的金属包胶螺钉（上后/下前）。
    gc = (0.0, -0.062 + 0.005 * math.cos(math.radians(12)), 0.056 - 0.005 * math.sin(math.radians(12)))
    for s in (-1.0, 1.0):
        for (lx, ly, lz, rr) in ((0.01625, -0.001, 0.0178, 0.0018), (0.01625, -0.001, -0.0178, 0.0016)):
            pass
    # 弹匣释放钮：左右高位椭圆按钮 + 中心小亮钉。
    for s in (-1.0, 1.0):
        _side_cyl(base, s, 0.0145, -0.0085, 0.0320, 0.0044, 0.0030, "steel_dark", segs=20, bevel=0.00055)
        base.add(cyl((s * (0.0145 + 0.0029), -0.0085, 0.0320), 0.0016, 0.0009, axis="x", segs=12,
                     bevel=0.00024), "accent")
    # 握把护板螺钉：沿握把倾角贴在橡胶嵌片两端。
    for s in (-1.0, 1.0):
        for ly, lz, rr in ((0.0310, 0.0140, 0.0018), (-0.0390, -0.0115, 0.0016)):
            wx, wy, wz = _local_to_world(gc, 12.0, s * 0.01678, ly, lz)
            _screw(base, s, 0.01643, wy, wz, r=rr, depth=0.0011, mat="steel_dark", slot_angle=25.0)
    parts.append(base)
    _pistol_mags(parts, (0.0, -0.014, 0.046), (0.021, 0.100, 0.034), 12.0, mat="steel",
                 plate_mat="steel_dark", plate_size=(0.029, 0.013, 0.045))
    _anchors(anchors, BY, MUZZLE_Z, 0.047)
    return parts, anchors


def _anchors(anchors, by, muzzle_z, optic_y):
    anchors.append(Anchor("Anchor_Muzzle", (0.0, by, muzzle_z)))
    anchors.append(Anchor("Anchor_GripRear", (0.0, -0.075, 0.055)))
    anchors.append(Anchor("Anchor_GripFront", (0.0, -0.035, -0.09)))
    anchors.append(Anchor("Anchor_Optic", (0.0, optic_y, -0.02)))



# ================================================================ Glock 17
def build_glock17():
    """Glock 17 Gen5 风格：发黑滑套、前后斜肋、U 形照门；哑光聚合物框架带纹理握把。"""
    parts, anchors = [], []
    BY, MUZZLE_Z = 0.026, -0.121
    base = Part("Base")
    # 套筒：深色渗氮钢，鼻部双斜面、尾部倒角；右侧实开抛壳窗。
    slide = Part("slide")
    prof = [(0.0735, 0.0155), (0.0735, 0.0378), (0.0695, 0.0420), (-0.1030, 0.0420),
            (-0.1090, 0.0390), (-0.1150, 0.0300), (-0.1150, 0.0155)]
    slide.add(prism(prof, 0.0302, axis="x", bevel=0.0026, segs=2), "steel_dark")
    cut = Part("cut")
    cut.add(box((0.0156, 0.0382, -0.0095), (0.0064, 0.0098, 0.0370), bevel=0.0010), "port")
    slide.cut(cut, min_vol=0.6)
    base.merge(slide)
    base.add(box((0.0110, 0.0368, -0.0140), (0.0064, 0.0090, 0.0305), bevel=0.0010), "steel")
    base.add(box((0.0152, 0.0396, -0.0325), (0.0014, 0.0025, 0.0150), bevel=0.00055), "steel")
    # 后盖板 + 击针指示器。
    base.add(box((0.0, 0.0288, 0.0738), (0.0200, 0.0218, 0.0022), bevel=0.0007, segs=1), "steel_dark")
    base.add(cyl((0.0, 0.0345, 0.0748), 0.0019, 0.0018, axis="z", segs=14, bevel=0.00035), "steel")
    # 前后防滑肋：深色槽底、稍亮的钢色凸肋，前短后长。
    _cocking_serrations(base, 0.0151, 0.0295, 0.0555, 9, 0.00415, 0.0170, "steel",
                         slot_mat="port", rib_w=0.0019, depth=0.00145, slant=-9.0)
    _cocking_serrations(base, 0.0151, 0.0300, -0.0715, 5, 0.00415, 0.0135, "steel",
                         slot_mat="port", rib_w=0.0018, depth=0.00125, slant=-9.0)
    _sights(base, 0.0420, -0.1015, 0.0600, 0.0470, mat="steel", front_mat="steel_dark",
            rear_mat="steel_dark", dot_mat="accent", rear_width=0.0200, rear_gap=0.0030,
            rear_ear=0.0058, front_width=0.0042)

    # 聚合物框架：上部受弹/防尘盖一体轮廓，尾端上翘成护手尾。
    FRAME_HALF = 0.01375
    frame_prof = [(0.0800, 0.0100), (0.0760, 0.0152), (-0.1090, 0.0152), (-0.1120, 0.0115),
                  (-0.1120, -0.0020), (-0.1060, -0.0070), (-0.0640, -0.0160),
                  (0.0740, -0.0160), (0.0800, -0.0100)]
    base.add(prism(frame_prof, 0.0275, axis="x", bevel=0.0022, segs=2), "polymer")
    # 后护手尾/海狸尾：前细后宽，向尾部伸出套筒之外。
    base.add(prism([(0.0700, 0.0140), (0.0870, 0.0140), (0.0930, 0.0100), (0.0940, 0.0050),
                    (0.0900, 0.0000), (0.0800, -0.0030), (0.0660, -0.0100), (0.0600, -0.0100),
                    (0.0600, 0.0010)], 0.0280, axis="x", bevel=0.0024, segs=2), "polymer")
    # 防尘盖下战术导轨：底座 + 4 个真实凸齿。
    base.add(box((0.0, -0.0118, -0.0830), (0.0195, 0.0080, 0.0540), bevel=0.0013, segs=2), "polymer")
    for z in (-0.0610, -0.0730, -0.0850, -0.0970):
        base.add(box((0.0, -0.0165, z), (0.0210, 0.0034, 0.0074), bevel=0.00065, segs=1), "polymer")

    # 握把：聚合物骨架 + 深色橡胶嵌片 + 聚合物细菱纹 + 底缘聚合物收口。
    _pistol_grip(base, (0.0, -0.062, 0.056), (0.0295, 0.098, 0.045), 12.0, mat="polymer",
                 reach=0.010, panel_mat="rubber", pip_mat="polymer", pip_size=0.00165,
                 pip_rows=14, pip_cols=11, grooves=3, collar_mat="polymer")
    # 弹匣释放钮、空仓挂机、分解片、贯穿销钉（两侧可见，便于第一/第三人称）。
    for s in (-1.0, 1.0):
        _side_plate(base, s, 0.0149, 0.0325, -0.0200, 0.0060, 0.0044, 0.0028, "steel",
                    chamfer=0.0015, bevel=0.0007)
        # 释放钮上两道细防滑槽。
        for dz in (-0.0018, 0.0018):
            base.add(box((s * 0.0176, -0.0200, 0.0325 + dz), (0.00045, 0.0052, 0.00055), bevel=0.0), "steel_dark")
        _lever(base, s, FRAME_HALF, 0.0065, 0.0065, 0.0290, 0.0070, "steel_dark",
               thick=0.0024, bevel=0.00105, pivot_r=0.0035, pad=True)
        # 空仓挂机尾部拇指垫上的短防滑齿。
        for i in range(3):
            base.add(box((s * (FRAME_HALF + 0.00225), 0.0085, 0.0368 + i * 0.0019),
                         (0.00055, 0.0050, 0.00065), bevel=0.0), "steel")
        # 分解片：小圆枢轴 + 斜向前的小扳片。
        _side_cyl(base, s, FRAME_HALF, -0.0040, -0.0455, 0.0030, 0.0023, "steel_dark", segs=16, bevel=0.00045)
        base.add(box((s * (FRAME_HALF + 0.00135), -0.0046, -0.0500), (0.0025, 0.0040, 0.0080),
                     bevel=0.0009, segs=1, rot=(-22.0, 0.0, 0.0)), "steel")
        _screw(base, s, FRAME_HALF, -0.0010, -0.0185, r=0.0021, depth=0.0012, mat="steel_dark")
        _screw(base, s, FRAME_HALF, -0.0070, 0.0390, r=0.0024, depth=0.0012, mat="steel_dark")
    _pin_through(base, FRAME_HALF, 0.0040, 0.0215, 0.0022, "steel", proud=0.0010)
    # 扳机护圈与保险片：聚合物护圈，钢制扳机，亮色中央扳机保险。
    _trigger_group(base, -0.028, 0.037, -0.015, -0.058, guard_mat="polymer",
                   trigger_mat="steel_dark", trigger_width=0.0066, guard_width=0.0094,
                   safety_mat="steel", safety_width=0.0025, trigger_bevel=0.00075)
    parts.append(base)
    _pistol_mags(parts, (0.0, -0.014, 0.046), (0.021, 0.100, 0.034), 12.0, mat="steel_dark",
                 plate_mat="polymer", plate_size=(0.032, 0.013, 0.047))
    _anchors(anchors, BY, MUZZLE_Z, 0.047)
    return parts, anchors


# ================================================================ P320
def build_p320():
    """P320 风格：亮面拉丝不锈钢套筒 + 碳纤纹理握把模块 + 双侧现代控制件。

    与 Glock 的哑黑滑套拉开材质层次：亮钢滑套做长斜切鼻部、深碳色前后斜肋、
    深色准星照门配暖色夜光点，框架为聚合物 + 碳纤维嵌片 + 浅色凸粒。
    """
    parts, anchors = [], []
    BY, MUZZLE_Z = 0.026, -0.112
    base = Part("Base")
    slide = Part("slide")
    prof = [(0.0715, 0.0158), (0.0715, 0.0385), (0.0680, 0.0420), (-0.0835, 0.0420),
            (-0.0930, 0.0395), (-0.1055, 0.0310), (-0.1055, 0.0180), (-0.1015, 0.0158)]
    slide.add(prism(prof, 0.0310, axis="x", bevel=0.0027, segs=3), "steel")
    cut = Part("cut")
    cut.add(box((0.0160, 0.0378, -0.0075), (0.0066, 0.0098, 0.0345), bevel=0.0010), "port")
    slide.cut(cut, min_vol=0.6)
    base.merge(slide)
    base.add(box((0.0114, 0.0365, -0.0105), (0.0064, 0.0090, 0.0290), bevel=0.0010), "steel_dark")
    base.add(box((0.0156, 0.0397, -0.0300), (0.0015, 0.0025, 0.0150), bevel=0.00055), "steel_dark")
    # 尾板与击针指示器。
    base.add(box((0.0, 0.0288, 0.0720), (0.0220, 0.0225, 0.0024), bevel=0.0008, segs=1), "steel_dark")
    base.add(cyl((0.0, 0.0338, 0.0733), 0.0020, 0.0018, axis="z", segs=14, bevel=0.00035), "accent")
    # 前后防滑肋：深色槽底+亮钢凸肋。
    _cocking_serrations(base, 0.0155, 0.0300, 0.0570, 8, 0.00425, 0.0170, "steel",
                         slot_mat="carbon", rib_w=0.0020, depth=0.00155, slant=-10.0)
    _cocking_serrations(base, 0.0155, 0.0300, -0.0610, 7, 0.00425, 0.0140, "steel",
                         slot_mat="carbon", rib_w=0.0019, depth=0.00135, slant=-10.0)
    _sights(base, 0.0420, -0.0815, 0.0610, 0.0480, mat="steel_dark", front_mat="steel_dark",
            rear_mat="steel_dark", dot_mat="accent", rear_width=0.0205, rear_gap=0.0030,
            rear_ear=0.0058, front_width=0.0044)

    FRAME_HALF = 0.0138
    frame_prof = [(0.0790, 0.0080), (0.0750, 0.0152), (-0.1010, 0.0152), (-0.1055, 0.0115),
                  (-0.1055, 0.0020), (-0.0980, -0.0050), (-0.0620, -0.0160),
                  (0.0720, -0.0160), (0.0790, -0.0100)]
    base.add(prism(frame_prof, 0.0276, axis="x", bevel=0.0022, segs=2), "polymer")
    # 高切海狸尾 + 防尘盖前端斜面。
    base.add(prism([(0.0660, 0.0140), (0.0860, 0.0140), (0.0920, 0.0100), (0.0940, 0.0050),
                    (0.0900, 0.0010), (0.0800, -0.0020), (0.0720, -0.0100), (0.0620, -0.0100),
                    (0.0600, 0.0020)], 0.0282, axis="x", bevel=0.0024, segs=2), "polymer")
    # 战术导轨底座 + 4 个梯形截面凸齿。
    base.add(box((0.0, -0.0115, -0.0770), (0.0210, 0.0090, 0.0550), bevel=0.0015, segs=2), "polymer")
    for z in (-0.0550, -0.0675, -0.0800, -0.0925):
        base.add(box((0.0, -0.0170, z), (0.0220, 0.0038, 0.0078), bevel=0.00075, segs=1), "polymer")

    # 握把：角度更直立；碳纤维嵌片 + 聚合物浅色防滑菱纹。
    _pistol_grip(base, (0.0, -0.064, 0.058), (0.030, 0.100, 0.046), 10.0, mat="polymer",
                 reach=0.012, panel_mat="carbon", pip_mat="polymer", pip_size=0.00170,
                 pip_rows=14, pip_cols=11, grooves=3, collar_mat="steel_dark")
    # 左右控制件：空仓挂机（大杠杆+圆形枢轴）、分解杆、释放钮、销钉。
    for s in (-1.0, 1.0):
        _lever(base, s, FRAME_HALF, 0.0060, 0.0090, 0.0285, 0.0078, "steel_dark",
               thick=0.0025, bevel=0.00115, pivot_r=0.0040, pad=True)
        # 挂机杆前段镂空槽的深色嵌条。
        base.add(box((s * (FRAME_HALF + 0.00115), 0.0068, 0.0185), (0.00065, 0.0032, 0.0120),
                     bevel=0.0005, segs=1), "carbon")
        # 旋转分解杆：圆盘 + 前伸短臂。
        _side_cyl(base, s, FRAME_HALF, -0.0035, -0.0430, 0.0041, 0.0029, "steel_dark", segs=20, bevel=0.0006)
        base.add(box((s * (FRAME_HALF + 0.00115), -0.0042, -0.0510), (0.0025, 0.0048, 0.0135),
                     bevel=0.0011, segs=2, rot=(-16.0, 0.0, 0.0)), "steel_dark")
        # 可逆弹匣释放钮：切角矩形，带中心小亮钉。
        _side_plate(base, s, 0.0152, 0.0328, -0.0190, 0.0068, 0.0036, 0.0028, "steel",
                    chamfer=0.0013, bevel=0.0007)
        _side_cyl(base, s, 0.0178, -0.0190, 0.0328, 0.00135, 0.00085, "steel_dark", segs=12, bevel=0.00022)
        _screw(base, s, FRAME_HALF, -0.0020, -0.0180, r=0.0021, depth=0.0012, mat="steel")
        _screw(base, s, FRAME_HALF, -0.0090, 0.0235, r=0.0024, depth=0.0012, mat="steel_dark")
        _screw(base, s, FRAME_HALF, -0.0050, 0.0390, r=0.0020, depth=0.0011, mat="steel")
    _pin_through(base, FRAME_HALF, 0.0050, 0.0200, 0.0022, "steel", proud=0.0010)
    # 扳机护圈：深色聚合物、弧面扳机 + 突出的亮钢扳机保险片。
    _trigger_group(base, -0.034, 0.040, -0.015, -0.061, guard_mat="polymer",
                   trigger_mat="steel_dark", trigger_width=0.0066, guard_width=0.0092,
                   safety_mat="steel", safety_width=0.0025, trigger_bevel=0.00075)
    parts.append(base)
    _pistol_mags(parts, (0.0, -0.014, 0.048), (0.021, 0.100, 0.034), 10.0, mat="steel_dark",
                 plate_mat="steel_dark", plate_size=(0.033, 0.013, 0.048))
    _anchors(anchors, BY, MUZZLE_Z, 0.048)
    return parts, anchors



# ================================================================ M1911A1
def build_m1911():
    """M1911A1 定制版：拉丝不锈钢圆顶套筒 + 发黑下节套 + 胡桃木格纹握把 + 黄铜徽章。

    保留 1911 的细长轮廓：亮钢套筒/发黑框架两色分区、黑色准星照门、尾端外露
    上翘击锤与握把保险尾、双侧保险/空仓挂机、木握把菱形格纹和铜质徽章。
    """
    parts, anchors = [], []
    BY, MUZZLE_Z = 0.026, -0.124
    base = Part("Base")
    # 圆顶拉丝钢套筒（三阶倒圆边 + 前后斜切）。
    slide = Part("slide")
    prof = [(0.0770, 0.0165), (0.0770, 0.0340), (0.0735, 0.0372), (0.0705, 0.0415),
            (-0.0940, 0.0415), (-0.1015, 0.0396), (-0.1180, 0.0275), (-0.1180, 0.0200),
            (-0.1135, 0.0165)]
    slide.add(prism(prof, 0.0290, axis="x", bevel=0.0025, segs=3), "steel")
    cut = Part("cut")
    cut.add(box((0.0150, 0.0380, -0.0075), (0.0066, 0.0110, 0.0375), bevel=0.0009), "port")
    slide.cut(cut, min_vol=0.6)
    base.merge(slide)
    base.add(box((0.0107, 0.0368, -0.0105), (0.0062, 0.0094, 0.0315), bevel=0.00095), "steel_dark")
    base.add(box((0.0148, 0.0398, -0.0330), (0.0014, 0.0025, 0.0165), bevel=0.00055), "steel_dark")
    # 套筒后端板与击针盖。
    base.add(box((0.0, 0.0290, 0.0775), (0.0190, 0.0190, 0.0022), bevel=0.00075, segs=1), "steel_dark")
    # 前后防滑肋（亮钢肋条 + 深槽底）；后长 10 条、前短 5 条。
    _cocking_serrations(base, 0.0145, 0.0295, 0.0540, 10, 0.00375, 0.0190, "steel",
                         slot_mat="carbon", rib_w=0.0017, depth=0.00130, slant=-8.0)
    _cocking_serrations(base, 0.0145, 0.0300, -0.0745, 5, 0.00375, 0.0140, "steel",
                         slot_mat="carbon", rib_w=0.0016, depth=0.00120, slant=-8.0)
    _sights(base, 0.0415, -0.0920, 0.0615, 0.0470, mat="steel_dark", front_mat="steel_dark",
            rear_mat="steel_dark", dot_mat="brass", rear_width=0.0185, rear_gap=0.0028,
            rear_ear=0.0048, front_width=0.0042)
    # 1911 标志性枪口衬套：发黑钢环套在亮钢枪管外，口部形成深/亮同心圆。
    base.add(tube((0.0, BY, -0.1194), 0.0104, 0.0077, 0.0042, axis="z", segs=28, bevel=0.00055), "steel_dark")
    base.add(lathe([(-0.1020, 0.0070), (-0.1170, 0.0070), (-0.1178, 0.0067), (MUZZLE_Z, 0.0067),
                    (MUZZLE_Z, 0.0046), (MUZZLE_Z + 0.0240, 0.0046)], segs=28, axis="z",
                   origin=(0.0, BY), cap_end=False), "steel")
    base.add(lathe([(MUZZLE_Z - 0.0002, 0.0050), (MUZZLE_Z - 0.0002, 0.0069),
                    (MUZZLE_Z + 0.0011, 0.0069), (MUZZLE_Z + 0.0011, 0.0050)], segs=28,
                   axis="z", origin=(0.0, BY), closed=True), "accent")

    # 发黑钢下节套：细长防尘盖 + 前部斜切；与亮钢套筒形成经典 custom 双色。
    FRAME_HALF = 0.0133
    frame_prof = [(0.0860, 0.0100), (0.0825, 0.0152), (-0.1075, 0.0152), (-0.1160, 0.0100),
                  (-0.1160, 0.0045), (-0.1085, -0.0030), (-0.0680, -0.0105), (-0.0540, -0.0160),
                  (0.0600, -0.0160), (0.0780, -0.0115), (0.0870, -0.0060)]
    base.add(prism(frame_prof, 0.0266, axis="x", bevel=0.0021, segs=2), "steel_dark")
    # 握把保险/海狸尾：后伸包住击锤根部，顶部有记忆凸点。
    base.add(prism([(0.0660, 0.0110), (0.0880, 0.0210), (0.1010, 0.0250), (0.1035, 0.0190),
                    (0.1000, 0.0110), (0.0900, -0.0020), (0.0780, -0.0120), (0.0670, -0.0100),
                    (0.0640, 0.0030)], 0.0272, axis="x", bevel=0.0029, segs=2), "steel_dark")
    base.add(cyl((0.0, 0.0263, 0.0990), 0.0024, 0.0120, axis="x", segs=14, bevel=0.00045), "steel_dark")
    # 外露宽尾击锤：加厚弯颈与勺形尾，亮钢抛光；贯穿圆销。
    hammer_prof = [(0.0745, 0.0080), (0.0735, 0.0190), (0.0790, 0.0270), (0.0880, 0.0325),
                   (0.0960, 0.0385), (0.1025, 0.0405), (0.1050, 0.0375), (0.1025, 0.0330),
                   (0.0940, 0.0265), (0.0880, 0.0190), (0.0855, 0.0100), (0.0815, 0.0060)]
    _hammer(base, hammer_prof, 0.0086, mat="steel", bevel=0.00125, pin_y=0.0135, pin_z=0.0795,
            pin_r=0.0031, x_half=FRAME_HALF, pin_mat="steel")
    # 尾部套筒导轨防尘尾板。
    base.add(box((0.0, 0.0190, 0.0840), (0.0230, 0.0062, 0.0100), bevel=0.0012, segs=1), "steel_dark")

    # 胡桃木握把：钢制骨架 + 木纹八边嵌片 + 菱形格纹 + 黄铜徽章内嵌深钢一字槽螺钉。
    gc = _pistol_grip(base, (0.0, -0.062, 0.056), (0.028, 0.098, 0.044), 12.0, mat="steel_dark",
                      reach=0.010, panel_mat="wood", pip_mat="wood", pip_size=0.00172,
                      pip_rows=15, pip_cols=10, grooves=3, collar_mat="steel_dark",
                      panel_thick=0.0028, panel_h=0.31, panel_d=0.36, medallion_mat="brass",
                      medallion_r=0.0054, medallion_dark="steel_dark")
    XOUT = 0.028 * 0.5 + 0.0028 - 0.00045
    # 木握把上下两颗黄铜/钢质固定螺钉（避开中心徽章）。
    for s in (-1.0, 1.0):
        # 握把下半部的钢质一字槽螺钉。
        wx, wy, wz = _local_to_world(gc, 12.0, s * (XOUT + 0.0008), -0.0385, 0.0)
        _screw(base, s, wx - s * 0.0008, wy, wz, r=0.0020, depth=0.0011, mat="steel_dark", slot_angle=28.0)
        # 两侧大型拇指保险：抛光亮钢，圆枢轴 + 后伸拇指托。
        _side_cyl(base, s, FRAME_HALF, 0.0070, 0.0435, 0.0044, 0.0029, "steel", segs=20, bevel=0.0006)
        base.add(box((s * (FRAME_HALF + 0.00165), 0.0082, 0.0370), (0.0029, 0.0070, 0.0220),
                     bevel=0.00135, segs=2, rot=(10.0, 0.0, 0.0)), "steel")
        # 抛壳挺/挂机柄：亮钢长杆，尾端拇指垫略上翘。
        _lever(base, s, FRAME_HALF, 0.0030, 0.0100, 0.0275, 0.0062, "steel",
               thick=0.0024, bevel=0.00110, pivot_r=0.0036, pad=True, tilt=-5.0)
        # 空仓挂机枢轴外圈深色内塞与击锤/扳机销钉。
        base.add(cyl((s * (FRAME_HALF + 0.00125), 0.0030, 0.0100), 0.00155, 0.0010, axis="x", segs=12,
                     bevel=0.00025), "steel_dark")
        # 双色节套上的细亮销钉。
        _screw(base, s, FRAME_HALF, -0.0020, -0.0260, r=0.0021, depth=0.0011, mat="steel", slot_angle=15.0)
        _screw(base, s, FRAME_HALF, -0.0040, 0.0540, r=0.0015, depth=0.0010, mat="steel_dark", slot_angle=40.0)
        # 弹匣卡笋（两侧可见的圆形亮钢按钮，中心带深色一字槽）。
        _side_cyl(base, s, 0.0140, -0.0150, 0.0490, 0.0043, 0.0031, "steel", segs=20, bevel=0.00055)
        base.add(box((s * (0.0140 + 0.0028), -0.0150, 0.0490), (0.00065, 0.0048, 0.00085), bevel=0.0,
                     rot=(32.0, 0.0, 0.0)), "steel_dark")
    # 扳机组：钢制弧面扳机（亮面）+ 发黑钢护圈，无击针式扳机保险片（由握把保险/拇指保险保险）。
    _trigger_group(base, -0.024, 0.044, -0.0155, -0.061, guard_mat="steel_dark",
                   trigger_mat="steel", trigger_width=0.0066, guard_width=0.0094,
                   trigger_bevel=0.00070)
    # 扳机侧面两道减重槽阴影（贴合弧面扳机的深色椭圆浅嵌片）。
    for s in (-1.0, 1.0):
        for (ty, tz) in ((-0.0285, 0.0038), (-0.0365, 0.0058)):
            base.add(cyl((s * 0.00325, ty, tz), 0.0016, 0.0007, axis="x", segs=12, bevel=0.00018), "carbon")
    parts.append(base)
    _pistol_mags(parts, (0.0, -0.014, 0.046), (0.016, 0.100, 0.034), 12.0, mat="steel",
                 plate_mat="steel_dark", plate_size=(0.027, 0.013, 0.044))
    _anchors(anchors, BY, MUZZLE_Z, 0.047)
    return parts, anchors


# ================================================================ 沙漠之鹰
def build_deagle():
    """Desert Eagle 定制版：军绿多边形枪身 + 深钢下机匣 + 亮钢导气活塞/制退器。

    重新设计宽套筒轮廓、独立梯形顶部加强筋与整段战术导轨、真实开槽制退器、
    双圆管导气活塞、发黑钢下节套/导轨、硫化橡胶握把上的军绿防滑凸粒、外露钢击锤。
    """
    parts, anchors = [], []
    BY, MUZZLE_Z = 0.030, -0.224
    base = Part("Base")
    # 宽大后套筒（军绿）：前后斜切 + 三阶倒角；右侧真实开大抛壳窗。
    slide = Part("slide")
    prof = [(0.0920, 0.0160), (0.0920, 0.0390), (0.0860, 0.0445), (-0.1260, 0.0445),
            (-0.1400, 0.0385), (-0.1400, 0.0145), (-0.1340, 0.0120), (0.0860, 0.0120)]
    slide.add(prism(prof, 0.0380, axis="x", bevel=0.0030, segs=3), "od_green")
    cut = Part("cut")
    cut.add(box((0.0197, 0.0378, -0.0065), (0.0072, 0.0120, 0.0450), bevel=0.0010), "port")
    slide.cut(cut, min_vol=0.6)
    base.merge(slide)
    base.add(box((0.0142, 0.0368, -0.0090), (0.0074, 0.0100, 0.0390), bevel=0.0011), "steel")
    base.add(box((0.0193, 0.0400, -0.0340), (0.0015, 0.0026, 0.0180), bevel=0.0006), "steel_dark")
    # 顶部加强筋：真正梯形的横截面沿全长拉伸，顶面 .0468。
    rib_prof = [(-0.0140, 0.0420), (0.0140, 0.0420), (0.0102, 0.0468), (-0.0102, 0.0468)]
    base.add(prism(rib_prof, 0.2640, axis="z", at=-0.0460, bevel=0.0015, segs=2), "od_green")
    # 顶部整段导轨：22 个横向倒角凸齿，嵌在加强筋上，顶面 .04855。
    for i in range(22):
        z = 0.0550 - 0.00930 * i
        base.add(box((0.0, 0.04695, z), (0.0168, 0.0032, 0.0052), bevel=0.00072, segs=1), "steel_dark")
    # 前段军绿枪管罩/导气块：更窄、前下斜切，顶接加强筋。
    shroud_prof = [(-0.1340, 0.0190), (-0.1340, 0.0445), (-0.1500, 0.0445), (-0.1640, 0.0390),
                   (-0.1720, 0.0310), (-0.1720, 0.0240), (-0.1640, 0.0190)]
    base.add(prism(shroud_prof, 0.0340, axis="x", bevel=0.0025, segs=2), "od_green")
    # 双侧导气活塞：有真实圆形截面的抛光钢筒（带环形浅槽/端倒角），前后深钢套环。
    for s in (-1.0, 1.0):
        ox, oy = s * 0.0198, 0.0238
        r = 0.0050
        tp = [(-0.1640, r - 0.0010), (-0.1620, r), (-0.1540, r), (-0.1535, r - 0.0006),
              (-0.1525, r - 0.0006), (-0.1520, r), (-0.0740, r), (-0.0715, r - 0.0014)]
        base.add(lathe(tp, segs=20, axis="z", origin=(ox, oy), cap_start=True, cap_end=True), "steel")
        base.add(cyl((ox, oy, -0.1350), r + 0.0011, 0.0060, axis="z", segs=20, bevel=0.00065), "steel_dark")
        base.add(cyl((ox, oy, -0.0790), r + 0.00075, 0.0038, axis="z", segs=20, bevel=0.00045), "steel_dark")
    # 大口径露出的拉丝钢枪管：台阶外径 + 两道环槽。
    barrel = [(-0.1650, 0.0108), (-0.1700, 0.0118), (-0.1785, 0.0118), (-0.1792, 0.0110),
              (-0.1810, 0.0110), (-0.1817, 0.0118), (-0.1900, 0.0118), (-0.1920, 0.0124),
              (-0.1970, 0.0124)]
    base.add(lathe(barrel, segs=28, axis="z", origin=(0.0, BY), cap_start=True, cap_end=True), "steel")
    # 大型枪口制退器：车削空腔管 + 顶面三道真正切穿的泄压槽 + 后缘深钢锁环。
    brake = Part("brake")
    brake.add(tube((0.0, BY, -0.2078), 0.0146, 0.0064, 0.0324, axis="z", segs=28, bevel=0.0011), "steel")
    c = Part("cut")
    for i in range(3):
        c.add(box((0.0, BY + 0.0145, -0.1985 - 0.0090 * i), (0.0170, 0.0080, 0.0050), bevel=0.0), "port")
    brake.cut(c)
    base.merge(brake)
    base.add(tube((0.0, BY, -0.1920), 0.0152, 0.0066, 0.0048, axis="z", segs=28, bevel=0.0006), "steel_dark")
    base.add(tube((0.0, BY, -0.2230), 0.0149, 0.0064, 0.0014, axis="z", segs=28, bevel=0.00045), "accent")

    # 前后防滑肋：军绿凸肋 + 深碳槽底，后8条、前6条粗犷肋条。
    _cocking_serrations(base, 0.0190, 0.0306, 0.0595, 8, 0.00465, 0.0210, "od_green",
                         slot_mat="carbon", rib_w=0.0023, depth=0.00185, slant=-8.0, bevel=0.0007)
    _cocking_serrations(base, 0.0190, 0.0300, -0.0760, 6, 0.00465, 0.0160, "od_green",
                         slot_mat="carbon", rib_w=0.0022, depth=0.00165, slant=-8.0, bevel=0.00065)
    _sights(base, 0.0468, -0.1540, 0.0710, 0.0512, mat="steel_dark", front_mat="steel_dark",
            rear_mat="steel_dark", dot_mat="accent", rear_width=0.0210, rear_gap=0.0032,
            rear_ear=0.0058, front_width=0.0052)

    # 军绿上节套主体：切角八边厚块，前窄后宽。
    FRAME_HALF = 0.0179
    frame_prof = [(0.1010, 0.0120), (0.1010, -0.0020), (0.0940, -0.0120), (0.0600, -0.0180),
                  (-0.0480, -0.0180), (-0.0620, -0.0100), (-0.0700, -0.0020), (-0.0700, 0.0120),
                  (-0.0620, 0.0160), (0.0940, 0.0160)]
    base.add(prism(frame_prof, 0.0360, axis="x", bevel=0.0028, segs=2), "od_green")
    # 军绿弧形护尾/虎口护手。
    base.add(prism([(0.0660, 0.0140), (0.0940, 0.0140), (0.1030, 0.0125), (0.1080, 0.0080),
                    (0.1080, 0.0040), (0.1040, 0.0008), (0.0840, -0.0040), (0.0670, -0.0040)],
                   0.0340, axis="x", bevel=0.0028, segs=2), "od_green")
    # 外露大号亮钢击锤：厚勺形尾，带深钢贯穿枢轴。
    hammer_prof = [(0.0930, 0.0070), (0.0900, 0.0160), (0.0945, 0.0245), (0.1020, 0.0320),
                   (0.1090, 0.0380), (0.1125, 0.0395), (0.1140, 0.0365), (0.1120, 0.0325),
                   (0.1050, 0.0270), (0.1000, 0.0190), (0.0975, 0.0090), (0.0960, 0.0060)]
    _hammer(base, hammer_prof, 0.0094, mat="steel", bevel=0.0013, pin_y=0.0160, pin_z=0.0970,
            pin_r=0.0031, x_half=FRAME_HALF, pin_mat="steel_dark")
    # 发黑钢防尘盖/下导轨座：从军绿框架下方伸向前部，前鼻斜切。
    base.add(prism([(-0.0600, 0.0100), (-0.0600, -0.0120), (-0.0720, -0.0160), (-0.1260, -0.0160),
                    (-0.1340, -0.0100), (-0.1340, 0.0020), (-0.1280, 0.0100)], 0.0300,
                   axis="x", bevel=0.0024, segs=3), "steel_dark")
    for z in (-0.0835, -0.0990, -0.1145, -0.1270):
        base.add(box((0.0, -0.0180, z), (0.0210, 0.0036, 0.0080), bevel=0.0008, segs=1), "steel_dark")

    # 握把：发黑钢骨架 + 硫化橡胶嵌片 + 军绿菱形防滑凸粒 + 钢制底缘收口。
    gc = _pistol_grip(base, (0.0, -0.070, 0.066), (0.034, 0.108, 0.052), 15.0, mat="steel_dark",
                      reach=0.014, panel_mat="rubber", pip_mat="od_green", pip_size=0.00180,
                      pip_rows=15, pip_cols=11, grooves=3, collar_mat="steel_dark",
                      panel_h=0.31, panel_d=0.35)
    # 两侧开关与销钉：滑套式保险、机匣空仓挂机、弹匣释放钮、分解销。
    for s in (-1.0, 1.0):
        # 后部滑套保险：深钢圆枢轴 + 后伸上下对称翼片，点缀暖色销芯。
        _side_cyl(base, s, 0.0190, 0.0310, 0.0800, 0.0044, 0.0030, "steel_dark", segs=20, bevel=0.0006)
        base.add(box((s * (0.0190 + 0.00205), 0.0328, 0.0860), (0.0034, 0.0062, 0.0145),
                     bevel=0.0013, segs=2, rot=(-18.0, 0.0, 0.0)), "steel_dark")
        base.add(cyl((s * (0.0190 + 0.00375), 0.0310, 0.0800), 0.00130, 0.0010, axis="x", segs=12,
                     bevel=0.00025), "accent")
        # 空仓挂机/释放杆：发黑钢长臂 + 发亮枢轴。
        _lever(base, s, FRAME_HALF, 0.0040, 0.0110, 0.0310, 0.0076, "steel_dark",
               thick=0.0026, bevel=0.00115, pivot_r=0.0041, pad=True)
        base.add(cyl((s * (FRAME_HALF + 0.00155), 0.0040, 0.0110), 0.00155, 0.0010, axis="x", segs=12,
                     bevel=0.00025), "steel")
        # 军绿框架上的钢质圆销钉。
        _screw(base, s, FRAME_HALF, -0.0030, -0.0410, r=0.0022, depth=0.0013, mat="steel")
        _screw(base, s, FRAME_HALF, -0.0060, 0.0610, r=0.0021, depth=0.0012, mat="steel_dark")
        # 大型圆弹匣释放钮：亮钢圆钮、深色一字槽，位于握把上端前缘。
        _side_cyl(base, s, 0.0170, -0.0245, 0.0450, 0.0047, 0.0031, "steel", segs=20, bevel=0.00055)
        base.add(box((s * (0.0170 + 0.00280), -0.0245, 0.0450), (0.00065, 0.0052, 0.0009), bevel=0.0,
                     rot=(28.0, 0.0, 0.0)), "steel_dark")
    # 扳机护圈：发黑钢，弧面深钢扳机带亮钢前脸加强片。
    _trigger_group(base, -0.029, 0.047, -0.0110, -0.077, guard_mat="steel_dark",
                   trigger_mat="steel_dark", trigger_width=0.0074, guard_width=0.0102,
                   trigger_bevel=0.0008)
    parts.append(base)
    _pistol_mags(parts, (0.0, -0.016, 0.050), (0.024, 0.108, 0.040), 15.0, mat="steel",
                 plate_mat="steel_dark", plate_size=(0.038, 0.013, 0.057))
    _anchors(anchors, BY, MUZZLE_Z, 0.049)
    return parts, anchors


BUILDERS = {"pistol": build_m9, "glock17": build_glock17, "p320": build_p320,
            "m1911": build_m1911, "deagle": build_deagle}

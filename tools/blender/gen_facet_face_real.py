"""拟真面部与皮肤几何（暗影小队与终局 Boss 共用建模辅助）。

特征：光滑着色的真实人皮头部（眉脊、眼窝、颧骨、鼻梁/鼻翼、凹陷面颊），
分区材质 MatShadowSkin / MatShadowEye / MatShadowIris / MatShadowBrow / MatShadowScar，
Boss 使用 MatBossSkin / MatBossEye / MatBossIris / MatBossTeeth / MatBossGum / MatBossSocket / MatBossScar。
运行时由 CharacterMaterials 覆写成带程序化色斑、毛孔法线与粗糙度变化的皮肤材质。
"""
import math

import bmesh
import bpy

import gen_soldier_glb as G
import gen_characters as C
import gen_facet_head as F


def _g(v, c, w):
    return math.exp(-((v - c) / w) ** 2)


def make_mat(name, color, metallic=0.0, roughness=0.6, emission=None, strength=1.0):
    mat = bpy.data.materials.get(name)
    if mat is not None:
        return mat
    mat = C.make_material(name, color, metallic, roughness)
    if emission is not None:
        bsdf = mat.node_tree.nodes.get("Principled BSDF")
        if bsdf:
            for key in ("Emission Color", "Emission"):
                if key in bsdf.inputs:
                    bsdf.inputs[key].default_value = (emission[0], emission[1], emission[2], 1.0)
                    break
            if "Emission Strength" in bsdf.inputs:
                bsdf.inputs["Emission Strength"].default_value = strength
    return mat


def _interp(table, z):
    if z <= table[0][0]:
        return table[0][1], table[0][2]
    if z >= table[-1][0]:
        return table[-1][1], table[-1][2]
    for i in range(len(table) - 1):
        z0, rx0, ry0 = table[i]
        z1, rx1, ry1 = table[i + 1]
        if z0 <= z <= z1:
            t = (z - z0) / (z1 - z0)
            return rx0 + (rx1 - rx0) * t, ry0 + (ry1 - ry0) * t
    return table[-1][1], table[-1][2]


def _grid_mesh(name, table, zs, mat, d_fn, cy=0.004, segs=44, smooth=True, caps=True):
    """沿 z 环生成闭合头部；d_fn(x,z) 返回前脸 y 方向位移（正=后退/凹，负=前凸）。"""
    bm = bmesh.new()
    rings = []
    for z in zs:
        rx, ry = _interp(table, z)
        ring = []
        for i in range(segs):
            th = 2.0 * math.pi * i / segs
            ca = math.cos(th)
            sa = math.sin(th)
            x = rx * ca
            y = cy + ry * sa
            front = max(0.0, -sa)
            if front > 0.0 and d_fn is not None:
                y += d_fn(x, z) * front
            ring.append(bm.verts.new((x, y, z)))
        rings.append(ring)
    for r in range(len(rings) - 1):
        for i in range(segs):
            j = (i + 1) % segs
            bm.faces.new((rings[r][i], rings[r][j], rings[r + 1][j], rings[r + 1][i]))
    if caps:
        bm.faces.new(list(reversed(rings[0])))
        bm.faces.new(rings[-1])
    bmesh.ops.remove_doubles(bm, verts=bm.verts[:], dist=1e-6)
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces[:])
    vol = 0.0
    for f in bm.faces:
        if len(f.verts) >= 3:
            vol += f.verts[0].co.dot(f.verts[1].co.cross(f.verts[2].co))
    if vol < 0.0:
        bmesh.ops.reverse_faces(bm, faces=bm.faces[:])
    mesh = bpy.data.meshes.new(name)
    bm.to_mesh(mesh)
    bm.free()
    mesh.update()
    obj = bpy.data.objects.new(name, mesh)
    bpy.context.collection.objects.link(obj)
    obj.data.materials.append(mat)
    for p in obj.data.polygons:
        p.use_smooth = smooth
    return obj


def _partial_shell(name, table, z0, z1, mat, th0=0.04, th1=math.pi - 0.04,
                   rings=16, segs=22, scale=1.065, thickness=0.008, cy=0.004):
    """后脑/顶部半壳（只包侧后，不遮前脸），闭合有厚度，法线朝外。"""
    verts = []
    outer = []
    inner = []
    for r in range(rings):
        z = z0 + (z1 - z0) * r / float(rings - 1)
        rx, ry = _interp(table, z)
        ro = []
        ri = []
        for s in range(segs):
            th = th0 + (th1 - th0) * s / float(segs - 1)
            xo = math.cos(th) * rx * scale
            yo = cy + math.sin(th) * ry * scale
            xi = math.cos(th) * rx * (scale - thickness / max(rx, 1e-4))
            yi = cy + math.sin(th) * ry * (scale - thickness / max(ry, 1e-4))
            ro.append(len(verts)); verts.append((xo, yo, z))
            ri.append(len(verts)); verts.append((xi, yi, z))
        outer.append(ro)
        inner.append(ri)
    faces = []
    for r in range(rings - 1):
        for s in range(segs - 1):
            faces.append((outer[r][s], outer[r][s + 1], outer[r + 1][s + 1], outer[r + 1][s]))
            faces.append((inner[r][s], inner[r + 1][s], inner[r + 1][s + 1], inner[r][s + 1]))
    # 四周封边
    for s in range(segs - 1):
        faces.append((outer[0][s], inner[0][s], inner[0][s + 1], outer[0][s + 1]))
        faces.append((outer[-1][s], outer[-1][s + 1], inner[-1][s + 1], inner[-1][s]))
    for r in range(rings - 1):
        faces.append((outer[r][0], outer[r + 1][0], inner[r + 1][0], inner[r][0]))
        faces.append((outer[r][-1], inner[r][-1], inner[r + 1][-1], outer[r + 1][-1]))
    return F._pydata(name, verts, faces, mat)


# ============================================================ 暗影小队

SHADOW_PROFILE = [
    (1.5020, 0.050, 0.058),
    (1.5300, 0.064, 0.072),
    (1.5600, 0.074, 0.082),
    (1.6000, 0.079, 0.087),
    (1.6350, 0.079, 0.088),
    (1.6650, 0.077, 0.088),
    (1.6950, 0.071, 0.083),
    (1.7200, 0.056, 0.066),
    (1.7420, 0.026, 0.032),
]


def shadow_dy(x, z):
    ax = abs(x)
    dy = 0.0
    dy += 0.0076 * _g(ax, 0.0315, 0.0135) * _g(z, 1.635, 0.0098)
    dy -= 0.0044 * _g(ax, 0.030, 0.021) * _g(z, 1.655, 0.0078)
    dy -= 0.0018 * _g(x, 0.0, 0.012) * _g(z, 1.652, 0.009)
    dy -= 0.0036 * _g(ax, 0.052, 0.017) * _g(z, 1.607, 0.013)
    dy += 0.0026 * _g(ax, 0.048, 0.016) * _g(z, 1.565, 0.015)
    dy -= (0.0185 * _g(z, 1.601, 0.009) + 0.011 * _g(z, 1.620, 0.015)
           + 0.005 * _g(z, 1.650, 0.018)) * _g(x, 0.0, 0.0115)
    dy -= 0.0062 * _g(ax, 0.014, 0.0055) * _g(z, 1.601, 0.006)
    return dy


def shadow_surface_y(x, z):
    rx, ry = _interp(SHADOW_PROFILE, z)
    if abs(x) >= rx * 0.98:
        return 0.004
    front = math.sqrt(max(0.0, 1.0 - (x / rx) ** 2))
    return 0.004 - ry * front + shadow_dy(x, z) * front


SHADOW_MASK_ROWS = [
    (1.4920, 0.030, -0.054, -0.098, -0.114),
    (1.5160, 0.046, -0.058, -0.110, -0.132),
    (1.5440, 0.060, -0.057, -0.117, -0.142),
    (1.5720, 0.070, -0.050, -0.110, -0.134),
    (1.5980, 0.072, -0.043, -0.100, -0.122),
]


def _shadow_eye(add, sgn, mat_eye, mat_iris, mat_pupil):
    ex = sgn * 0.0315
    ez = 1.6350
    ys = shadow_surface_y(ex, ez)
    tag = "S" if sgn > 0 else "N"
    add(G.create_ellipsoid("ShadowEyeBall_" + tag, (ex, ys - 0.0015, ez),
                           (0.0108, 0.0108, 0.0108), mat_eye, segs=24, rings=16))
    add(G.create_ellipsoid("ShadowIris_" + tag, (ex, ys - 0.0118, ez),
                           (0.0055, 0.0015, 0.0055), mat_iris, segs=20, rings=10))
    add(G.create_ellipsoid("ShadowPupil_" + tag, (ex, ys - 0.0130, ez),
                           (0.0024, 0.0009, 0.0024), mat_pupil, segs=16, rings=8))


def build_shadow_head(style, mat_gear, mat_goggle, mat_metal, mat_uniform):
    """暗影小队露肤头：高切盔 + 黑色半脸呼吸器/面巾 + 写实人皮上半脸与真眼。"""
    mat_skin = make_mat("MatShadowSkin", (0.50, 0.36, 0.27), 0.0, 0.58)
    mat_eye = make_mat("MatShadowEye", (0.78, 0.74, 0.68), 0.0, 0.18)
    mat_iris = make_mat("MatShadowIris", (0.30, 0.17, 0.065), 0.0, 0.22)
    mat_pupil = make_mat("MatShadowPupil", (0.012, 0.010, 0.008), 0.0, 0.20)
    mat_brow = make_mat("MatShadowBrow", (0.035, 0.028, 0.022), 0.0, 0.86)
    mat_scar = make_mat("MatShadowScar", (0.56, 0.33, 0.28), 0.0, 0.52)
    parts = []

    def add(obj, rule="head", tint=None):
        obj["ts_rule"] = rule
        if tint is not None:
            G._ensure_tint_layer(obj, tint)
        parts.append(obj)
        return obj

    zs = [1.502 + i * (1.742 - 1.502) / 40.0 for i in range(41)]
    add(_grid_mesh("ShadowSkinHead", SHADOW_PROFILE, zs, mat_skin, shadow_dy,
                   cy=0.004, segs=44, smooth=True), tint=(0.98, 0.96, 0.94))

    # 黑色后脑/颈后包布（只包侧后，不遮前脸）
    wrap = _partial_shell("ShadowHeadWrap", SHADOW_PROFILE, 1.585, 1.705, mat_gear,
                          th0=0.06, th1=math.pi - 0.06, rings=12, segs=20,
                          scale=1.10, thickness=0.008, cy=0.004)
    add(wrap, tint=(0.72, 0.72, 0.70))

    if style == "facet_b":
        G.build_helmet(add, mat_gear, mat_metal, cut="high", chin_strap=False, strobe=False)
        F._heavy_ear_armor(add, mat_gear, mat_metal)
    else:
        G.build_helmet(add, mat_gear, mat_metal, cut="high", chin_strap=True, strobe=False)
        G.build_ear_pro(add, mat_gear, mat_metal, boom=True)

    # 眼睛 / 眼睑 / 眉毛 / 疤痕
    for sgn in (-1.0, 1.0):
        _shadow_eye(add, sgn, mat_eye, mat_iris, mat_pupil)
        ex = sgn * 0.0315
        ez = 1.6350
        ys = shadow_surface_y(ex, ez)
        tag = "S" if sgn > 0 else "N"
        upper = []
        lower = []
        lash = []
        for k in range(5):
            t = k / 4.0
            x = ex + sgn * (t - 0.5) * 0.0260
            sn = math.sin(math.pi * t)
            upper.append((x, ys - 0.0062 - 0.0048 * sn, ez + 0.0078 * sn - 0.0008))
            lower.append((x, ys - 0.0062 - 0.0038 * sn, ez - 0.0074 * sn + 0.0008))
            lash.append((x, ys - 0.0080 - 0.0052 * sn, ez + 0.0068 * sn - 0.0012))
        add(G.create_tube("ShadowLidUp_" + tag, upper, 0.0028, mat_skin, sides=8))
        add(G.create_tube("ShadowLidLow_" + tag, lower, 0.0024, mat_skin, sides=8))
        add(G.create_tube("ShadowLash_" + tag, lash, 0.0011, mat_brow, sides=6))
        brow = []
        # 皱眉：内低、中高、外压，四条点让眉形更粗更自然（老兵的凶相）
        for bx, bz in ((0.010, 1.6512), (0.024, 1.6556), (0.040, 1.6558), (0.055, 1.6498)):
            x = sgn * bx
            brow.append((x, shadow_surface_y(x, bz) - 0.0024, bz))
        add(G.create_tube("ShadowBrow_" + tag, brow, 0.0040, mat_brow, sides=8, end_radius=0.0018))

    # 面部疤痕：右眉到颧骨一条旧刀疤
    scar_pts = []
    for sx, sz in ((0.017, 1.671), (0.032, 1.654), (0.046, 1.634), (0.056, 1.612)):
        scar_pts.append((sx, shadow_surface_y(sx, sz) - 0.0013, sz))
    add(G.create_tube("ShadowScarFace", scar_pts, 0.0016, mat_scar, sides=6, end_radius=0.0007))

    # 下脸面罩：只到鼻梁下缘（1.598），上半张脸完全露肤
    add(F._shell_rows("ShadowHalfMaskShell", SHADOW_MASK_ROWS, 0.0, 0.015,
                      mat_gear, (0.86, 0.86, 0.82)))
    if style == "facet_c":
        # 侦察：布质下半脸面巾 + 折痕 + 小排气口
        add(F._beam("ShadowMaskNoseSeam", (0.0, -0.126, 1.598), (0.0, -0.144, 1.544),
                    0.016, 0.010, mat_gear, (0.58, 0.58, 0.55)))
        for sgn in (-1.0, 1.0):
            add(F._beam("ShadowMaskCheekStrap_%d" % int(sgn),
                        (sgn * 0.064, -0.052, 1.589), (sgn * 0.086, -0.010, 1.606),
                        0.011, 0.007, mat_gear, (0.46, 0.46, 0.44)))
            add(F._beam("ShadowMaskCheekStrapB_%d" % int(sgn),
                        (sgn * 0.086, -0.010, 1.606), (sgn * 0.090, 0.032, 1.606),
                        0.010, 0.006, mat_gear, (0.44, 0.44, 0.42)))
    else:
        scale = 1.12 if style == "facet_b" else 0.95
        F._respirator_core(add, mat_gear, mat_metal, -0.142, 1.548, scale)
        for sgn in (-1.0, 1.0):
            F._filter_pod(add, "Sh_%s_%d" % (style[-1], int(sgn)), sgn, 0.050, 1.540, -0.106,
                          (sgn * 0.62, -0.72, -0.30), 0.022 * scale, 0.020 * scale,
                          mat_gear, mat_metal, 8)
            add(F._beam("ShadowMaskCheekStrap_%d" % int(sgn),
                        (sgn * 0.064, -0.054, 1.586), (sgn * 0.086, -0.010, 1.604),
                        0.011, 0.007, mat_gear, (0.46, 0.46, 0.44)))
            add(F._beam("ShadowMaskCheekStrapB_%d" % int(sgn),
                        (sgn * 0.086, -0.010, 1.604), (sgn * 0.090, 0.034, 1.606),
                        0.010, 0.006, mat_gear, (0.44, 0.44, 0.42)))
    bpy.context.view_layer.update()
    return parts


# ============================================================ 终局 Boss

BOSS_PROFILE = [
    (1.4750, 0.050, 0.066),
    (1.5000, 0.065, 0.080),
    (1.5350, 0.074, 0.090),
    (1.5750, 0.080, 0.097),
    (1.6250, 0.085, 0.102),
    (1.6750, 0.085, 0.103),
    (1.7200, 0.083, 0.102),
    (1.7650, 0.078, 0.098),
    (1.8100, 0.066, 0.084),
    (1.8450, 0.044, 0.056),
    (1.8650, 0.018, 0.024),
]


def boss_dy(x, z):
    ax = abs(x)
    dy = 0.0
    dy += 0.0105 * _g(ax, 0.044, 0.020) * _g(z, 1.677, 0.013)
    dy -= 0.0075 * _g(ax, 0.038, 0.030) * _g(z, 1.712, 0.011)
    dy -= 0.0032 * _g(x, 0.0, 0.016) * _g(z, 1.705, 0.012)
    dy -= 0.0062 * _g(ax, 0.062, 0.020) * _g(z, 1.622, 0.016)
    dy += 0.0078 * _g(ax, 0.050, 0.020) * _g(z, 1.562, 0.022)
    dy += 0.0030 * _g(ax, 0.070, 0.016) * _g(z, 1.700, 0.030)
    dy -= (0.0180 * _g(z, 1.628, 0.013) + 0.0110 * _g(z, 1.655, 0.018)
           + 0.0060 * _g(z, 1.690, 0.018)) * _g(x, 0.0, 0.014)
    dy -= 0.0068 * _g(ax, 0.016, 0.006) * _g(z, 1.618, 0.008)
    dy -= 0.0048 * _g(x, 0.0, 0.036) * _g(z, 1.548, 0.022)
    dy -= 0.0022 * _g(ax, 0.056, 0.020) * _g(z, 1.505, 0.016)
    return dy


def boss_surface_y(x, z):
    rx, ry = _interp(BOSS_PROFILE, z)
    if abs(x) >= rx * 0.98:
        return 0.004
    front = math.sqrt(max(0.0, 1.0 - (x / rx) ** 2))
    return 0.004 - ry * front + boss_dy(x, z) * front


def _boss_eye(add, tag, x, z, radius, mat_eye, mat_iris, mat_pupil, mat_socket, mat_lid=None):
    ys = boss_surface_y(x, z)
    add(G.create_ellipsoid(tag + "Socket", (x, ys + 0.0015, z),
                           (radius * 1.42, 0.0060, radius * 1.16), mat_socket, segs=18, rings=10))
    add(G.create_ellipsoid(tag + "Ball", (x, ys - 0.0015, z),
                           (radius, radius, radius), mat_eye, segs=20, rings=14))
    add(G.create_ellipsoid(tag + "Iris", (x, ys - radius * 0.94, z),
                           (radius * 0.52, radius * 0.16, radius * 0.52), mat_iris, segs=18, rings=10))
    add(G.create_ellipsoid(tag + "Pupil", (x, ys - radius * 1.05, z),
                           (radius * 0.22, radius * 0.09, radius * 0.24), mat_pupil, segs=14, rings=8))
    if mat_lid is not None:
        up = []
        low = []
        for k in range(5):
            t = k / 4.0
            sn = math.sin(math.pi * t)
            xx = x + (t - 0.5) * radius * 2.6
            up.append((xx, ys - 0.0045 - radius * 0.40 * sn, z + radius * 0.82 * sn))
            low.append((xx, ys - 0.0045 - radius * 0.35 * sn, z - radius * 0.78 * sn))
        add(G.create_tube(tag + "LidUp", up, radius * 0.24, mat_lid, sides=8))
        add(G.create_tube(tag + "LidLow", low, radius * 0.20, mat_socket, sides=8))


def build_boss_face(m):
    """终局 Boss 的拟真面部与局部护甲：剥掉黑面甲，换成枯瘦苍白的人皮脸、
    2 只主眼 + 4 只颊/颞副眼 + 额头竖眼，露龈尖牙；保留尖冠、獠牙滤罐、颞甲与下颌侧甲。"""
    skin = m["skin"]
    eye = m["eye"]
    iris = m["iris"]
    teeth = m["teeth"]
    gum = m["gum"]
    socket = m["socket"]
    scar = m["scar"]
    plate, panel, metal, mask_m, accent = m["plate"], m["panel"], m["metal"], m["mask"], m["accent"]
    parts = []

    def add(obj, rule="head", tint=None):
        obj["ts_rule"] = rule
        if tint is not None:
            G._ensure_tint_layer(obj, tint)
        parts.append(obj)
        return obj

    # 1) 颈部与脸部皮肤本体
    add(_grid_mesh("EliteNeckSkin", [
        (1.445, 0.060, 0.064),
        (1.480, 0.066, 0.070),
        (1.515, 0.070, 0.074),
    ], [1.445, 1.460, 1.475, 1.490, 1.505, 1.520], skin, None, cy=0.004, segs=28, smooth=True),
        rule="spine", tint=(0.92, 0.90, 0.88))
    zs = [1.475 + i * (1.865 - 1.475) / 56.0 for i in range(57)]
    add(_grid_mesh("EliteFaceSkin", BOSS_PROFILE, zs, skin, boss_dy, cy=0.004,
                   segs=48, smooth=True), tint=(0.98, 0.96, 0.94))

    # 2) 后脑与头顶半罩（露出前额皮肤，尖冠从 1.82 起接在上面）
    add(_partial_shell("EliteSkullCap", BOSS_PROFILE, 1.700, 1.862, plate,
                       th0=0.05, th1=math.pi - 0.05, rings=16, segs=24,
                       scale=1.075, thickness=0.010, cy=0.004), tint=(0.88, 0.88, 0.86))
    add(F._flat_box("EliteBrowPlateCenter", (0.0, -0.101, 1.815), (0.055, 0.022, 0.030),
                    metal, (-18.0, 0.0, 0.0), 0.004), tint=(0.76, 0.76, 0.74))
    for sgn in (-1.0, 1.0):
        add(F._flat_box("EliteBrowPlate_%d" % int(sgn), (sgn * 0.048, -0.094, 1.822),
                        (0.070, 0.020, 0.024), plate, (-16.0, 0.0, -sgn * 16.0), 0.004),
            tint=(0.78, 0.78, 0.76))

    # 3) 主眼（2 只，熔红虹膜）
    for sgn in (-1.0, 1.0):
        s = int(sgn)
        _boss_eye(add, "EliteMainEye_%d" % s, sgn * 0.044, 1.677, 0.0128,
                  eye, iris, socket, socket, skin)
        # 主眼上方粗眉（稀疏黑硬毛束）
        brow_pts = []
        for bx, bz in ((0.012, 1.7115), (0.034, 1.7155), (0.058, 1.7105), (0.074, 1.7020)):
            x = sgn * bx
            brow_pts.append((x, boss_surface_y(x, bz) - 0.0030, bz))
        add(G.create_tube("EliteBrowHair_%d" % s, brow_pts, 0.0032, socket, sides=7,
                          end_radius=0.0014))

    # 4) 副眼（颞上 2 + 颧骨 2，稍小，同样红瞳）
    for sgn in (-1.0, 1.0):
        s = int(sgn)
        _boss_eye(add, "EliteTempleEye_%d" % s, sgn * 0.072, 1.706, 0.0068,
                  eye, iris, socket, socket)
        _boss_eye(add, "EliteCheekEye_%d" % s, sgn * 0.063, 1.640, 0.0062,
                  eye, iris, socket, socket)

    # 5) 额头第三只竖眼（裂缝状）
    fy = boss_surface_y(0.0, 1.762)
    add(G.create_ellipsoid("EliteThirdEyeSocket", (0.0, fy + 0.001, 1.762),
                           (0.0098, 0.0060, 0.0225), socket, segs=18, rings=10))
    add(G.create_ellipsoid("EliteThirdEyeBall", (0.0, fy - 0.0035, 1.762),
                           (0.0062, 0.0068, 0.0160), eye, segs=18, rings=12))
    add(G.create_ellipsoid("EliteThirdEyeIris", (0.0, fy - 0.0095, 1.762),
                           (0.0030, 0.0015, 0.0120), iris, segs=16, rings=10))
    add(G.create_ellipsoid("EliteThirdEyePupil", (0.0, fy - 0.0106, 1.762),
                           (0.0010, 0.0008, 0.0092), socket, segs=12, rings=8))
    for sgn in (-1.0, 1.0):
        lid = [(sgn * 0.0085, fy - 0.0035, 1.742), (sgn * 0.0105, fy - 0.0050, 1.762),
               (sgn * 0.0080, fy - 0.0035, 1.782)]
        add(G.create_tube("EliteThirdEyeLid_%d" % int(sgn), lid, 0.0026, skin, sides=7))

    # 6) 鼻孔、鼻梁旧伤与面部缝合疤
    for sgn in (-1.0, 1.0):
        ny = boss_surface_y(sgn * 0.012, 1.612)
        add(G.create_ellipsoid("EliteNostril_%d" % int(sgn), (sgn * 0.012, ny - 0.0028, 1.612),
                               (0.0052, 0.0032, 0.0038), socket, segs=12, rings=8))
    scar_pts = []
    for sx, sz in ((-0.024, 1.652), (-0.010, 1.668), (0.010, 1.676), (0.030, 1.686), (0.050, 1.700)):
        scar_pts.append((sx, boss_surface_y(sx, sz) - 0.0016, sz))
    add(G.create_tube("EliteFaceScarA", scar_pts, 0.0020, scar, sides=6, end_radius=0.0008))
    scar2 = []
    for sx, sz in ((0.034, 1.662), (0.042, 1.640), (0.048, 1.615), (0.055, 1.596)):
        scar2.append((sx, boss_surface_y(sx, sz) - 0.0014, sz))
    add(G.create_tube("EliteFaceScarB", scar2, 0.0018, scar, sides=6, end_radius=0.0007))

    # 7) 无唇咧口：暗红牙龈、上下两排脏黄尖牙、露骨犬齿
    add(G.create_ellipsoid("EliteMouthCavity", (0.0, -0.088, 1.546),
                           (0.040, 0.013, 0.024), socket, segs=20, rings=10))
    upper_gum = []
    lower_gum = []
    for k in range(7):
        t = k / 6.0
        x = -0.036 + 0.072 * t
        curve = math.sin(math.pi * t)
        new_y = boss_surface_y(x, 1.554)
        upper_gum.append((x, new_y - 0.0075 - 0.0035 * curve, 1.556 + 0.0065 * curve))
        lower_gum.append((x, new_y - 0.0070 - 0.0030 * curve, 1.538 - 0.0045 * curve))
    add(G.create_tube("EliteGumUpper", upper_gum, 0.0052, gum, sides=8))
    add(G.create_tube("EliteGumLower", lower_gum, 0.0048, gum, sides=8))
    # 上排 8 颗牙
    for i in range(8):
        x = -0.0315 + i * 0.0090
        gy = -0.100 - 0.005 * math.cos((x / 0.036) * math.pi * 0.5)
        ln = 0.014 + (0.004 if i in (1, 6) else 0.0) - (0.003 if i in (0, 7) else 0.0)
        if i in (2, 5):
            add(F._flat_tube("EliteUpperFang_%d" % i,
                             [(x, gy, 1.561), (x * 1.04, gy - 0.004, 1.547), (x * 1.07, gy - 0.002, 1.536)],
                             0.0045, teeth, sides=5, end_radius=0.0012, tint=(0.94, 0.92, 0.88)))
        else:
            add(F._flat_box("EliteUpperTooth_%d" % i,
                            (x, gy, 1.557 - ln * 0.5), (0.0072, 0.0058, ln), teeth,
                            (0.0, 0.0, 0.0), 0.0013, (0.94, 0.92, 0.88)))
    # 下排 7 颗牙
    for i in range(7):
        x = -0.027 + i * 0.0090
        gy = -0.099 - 0.004 * math.cos((x / 0.036) * math.pi * 0.5)
        ln = 0.011 + (0.003 if i in (1, 5) else 0.0)
        add(F._flat_box("EliteLowerTooth_%d" % i,
                        (x, gy, 1.536 + ln * 0.5), (0.0068, 0.0054, ln), teeth,
                        (0.0, 0.0, 0.0), 0.0012, (0.92, 0.90, 0.86)))
    # 嘴角撕裂的皮肉小条
    for sgn in (-1.0, 1.0):
        add(G.create_tube("EliteMouthTear_%d" % int(sgn),
                          [(sgn * 0.036, -0.090, 1.550), (sgn * 0.043, -0.083, 1.545),
                           (sgn * 0.047, -0.078, 1.538)], 0.0026, gum, sides=6, end_radius=0.0012))

    # 8) 保留原有獠牙滤罐、颞甲、下颌侧甲与下巴骨刺（去掉遮脸的旧骷髅面甲）
    for sgn in (-1.0, 1.0):
        s = int(sgn)
        add(F._flat_box("EliteTemplePlate_%d" % s, (sgn * 0.126, 0.010, 1.680),
                        (0.028, 0.120, 0.155), panel, (0.0, 0.0, sgn * 8.0), 0.002, (0.78, 0.78, 0.76)))
        add(F._flat_box("EliteTempleGlow_%d" % s, (sgn * 0.141, -0.010, 1.660),
                        (0.012, 0.030, 0.050), accent, (0.0, 0.0, 0.0), 0.0008))
        add(F._flat_tube("EliteTusk_%d" % s,
                         [(sgn * 0.100, -0.060, 1.600), (sgn * 0.152, -0.130, 1.578),
                          (sgn * 0.170, -0.200, 1.525), (sgn * 0.150, -0.248, 1.452)],
                         0.040, metal, sides=6, end_radius=0.006))
        add(F._flat_box("EliteTuskCollar_%d" % s, (sgn * 0.108, -0.072, 1.600),
                        (0.060, 0.060, 0.072), panel, (0.0, sgn * 20.0, sgn * 18.0), 0.002, (0.78, 0.78, 0.76)))
        add(F._flat_box("EliteTuskGlow_%d" % s, (sgn * 0.132, -0.112, 1.592),
                        (0.020, 0.030, 0.020), accent, (0.0, 0.0, 0.0), 0.0008))
        # 外露长獠牙（原下獠牙，保留为口角外的骨刺）
        add(F._flat_tube("EliteFangOuter_%d" % s,
                         [(sgn * 0.052, -0.150, 1.575), (sgn * 0.058, -0.168, 1.525),
                          (sgn * 0.046, -0.160, 1.478)], 0.011, metal, sides=4, end_radius=0.002))
        # 下颌侧甲改短，露出脸颊与嘴
        add(F._flat_box("EliteJawPlate_%d" % s, (sgn * 0.078, -0.082, 1.498),
                        (0.046, 0.058, 0.062), plate, (0.0, sgn * 6.0, sgn * 24.0), 0.002, (0.78, 0.78, 0.76)))
    # 下巴骨刺
    add(F._flat_tube("EliteChinSpike", [(0.0, -0.112, 1.480), (0.0, -0.152, 1.438),
                                        (0.0, -0.186, 1.372)], 0.024, metal, sides=4, end_radius=0.002))
    bpy.context.view_layer.update()
    return parts

"""用 Blender 批量生成废土道具模型（glb），尺寸与 tile_props.gd 的程序化碰撞盒一一对应。

用法：
    blender.exe --background --python tools/blender/gen_props.py
输出：assets/maps/models/<id>.glb
导出前会把同材质部件合成一个网格（tire_stack 例外，见 KEEP_SEPARATE），材质名不变。

约定：脚本里所有坐标都用 Godot 的 (x, y, z)（Y 朝上），由 g2b() 换成 Blender 的 Z 朝上。
只导出视觉网格：碰撞、掩体点、导航仍由 tile_props.gd 的程序化盒子负责，
所以模型的包围盒必须和原来的盒子对齐（否则玩家会"卡在空气里"）。
"""
import bpy
import math
import os

ROOT = os.path.abspath(os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", ".."))
OUT = os.path.join(ROOT, "assets", "maps", "models")
# 默认按材质合批；tire_stack 不合批：它的 4 个胎环、4 个轮毂分别几何相同，旧导出靠
# Blender 共享重复几何的缓冲把 BIN 压到 126640 字节；合批会把重复几何展开存 4 遍，
# GLB 实测 133716→138716 字节（+5000），而它本来就只有 8 个节点，保留独立网格更划算。
# sandbag 合批是结构优化：文件 +4 字节（JSON -5180、BIN +5184），节点/图元 9→2。
KEEP_SEPARATE = {"tire_stack"}


def g2b(v):
    """Godot (x, y, z) → Blender (x, -z, y)。"""
    return (v[0], -v[2], v[1])


def g2b_size(s):
    return (s[0], s[2], s[1])


# 程序化材质（tile_kit.gd）的口径：albedo × 贴图均值 = 有效反照率，粗糙度按贴图分档。
# 模型自己不带贴图，所以这里直接出"有效反照率"的平色当兜底；Godot 侧烘焙时会按材质名
# 换成同一套带贴图的三平面材质（见 tile_kit.gd 的 MODEL_MATS）。
TEX_MEAN = {"metal": (0.490, 0.533, 0.578), "wood": (0.605, 0.479, 0.365),
            "fabric": (0.358, 0.552, 0.748), "concrete": (0.722, 0.722, 0.722)}
BASE_ROUGH = {"metal": 0.42, "wood": 0.62}

_MATS = {}


def mat(name, color, prefix="metal", metal=0.0, rough=None):
    if name in _MATS:
        return _MATS[name]
    k = (1.0, 1.0, 1.0) if prefix == "flat" else TEX_MEAN.get(prefix, (0.7, 0.7, 0.7))
    eff = (color[0] * k[0], color[1] * k[1], color[2] * k[2])
    m = bpy.data.materials.new(name)
    m.use_nodes = True
    b = m.node_tree.nodes.get("Principled BSDF")
    b.inputs["Base Color"].default_value = (eff[0], eff[1], eff[2], 1.0)
    b.inputs["Roughness"].default_value = BASE_ROUGH.get(prefix, 0.85) if rough is None else rough
    b.inputs["Metallic"].default_value = metal
    _MATS[name] = m
    return m


def reset():
    bpy.ops.wm.read_factory_settings(use_empty=True)
    _MATS.clear()


def box(size, loc, material, rot=(0.0, 0.0, 0.0), bevel=0.0):
    """rot 是 Blender 欧拉角（XYZ）：绕 Z = Godot 的 yaw，绕 X = Godot 的俯仰。"""
    bpy.ops.mesh.primitive_cube_add(size=1.0, location=g2b(loc), rotation=rot)
    o = bpy.context.active_object
    o.scale = g2b_size(size)
    bpy.ops.object.transform_apply(location=False, rotation=False, scale=True)
    if bevel > 0.0:
        mod = o.modifiers.new("Bevel", "BEVEL")
        mod.width = bevel
        mod.segments = 2
        bpy.ops.object.modifier_apply(modifier=mod.name)
    o.data.materials.append(material)
    return o


def cyl(radius, depth, loc, material, rot=(0.0, 0.0, 0.0), verts=24):
    bpy.ops.mesh.primitive_cylinder_add(vertices=verts, radius=radius, depth=depth,
                                        location=g2b(loc), rotation=rot)
    o = bpy.context.active_object
    o.data.materials.append(material)
    return o


def torus(major, minor, loc, material, rot=(0.0, 0.0, 0.0)):
    bpy.ops.mesh.primitive_torus_add(major_radius=major, minor_radius=minor,
                                     major_segments=24, minor_segments=10,
                                     location=g2b(loc), rotation=rot)
    o = bpy.context.active_object
    o.data.materials.append(material)
    return o


def join_by_material():
    """把同一材质的部件先合成一个网格，避免 GLB 为每个部件重复写节点/图元/元数据。

    材质名、每个材质的三角面、世界空间形状/法线/UV 都不变；节点名改为 M_<材质名>。
    tile_kit.gd 的 _bake_model_mesh 按材质对象烘焙，运行时仍是一个多面 ArrayMesh。
    """
    groups = {}
    for o in list(bpy.data.objects):
        if o.type != "MESH":
            continue
        key = o.data.materials[0].name if o.data.materials else "none"
        groups.setdefault(key, []).append(o)
    for key, objs in groups.items():
        if len(objs) < 2:
            continue
        bpy.ops.object.select_all(action="DESELECT")
        for o in objs:
            o.select_set(True)
        bpy.context.view_layer.objects.active = objs[0]
        bpy.context.view_layer.update()
        bpy.ops.object.join()
        bpy.context.active_object.name = "M_" + key


def export(name):
    if name not in KEEP_SEPARATE:
        join_by_material()
    path = os.path.join(OUT, name + ".glb")
    bpy.ops.export_scene.gltf(filepath=path, export_format="GLB", export_apply=True)
    print("BLENDER: %-12s %6.1f KB" % (name, os.path.getsize(path) / 1024.0))


HALF_PI = math.pi * 0.5


def build_oil_drum():
    reset()
    blue = mat("drum_blue", (0.18, 0.26, 0.4), "metal")
    dark = mat("drum_dark", (0.2, 0.2, 0.22), "metal", 0.55)
    cyl(0.34, 0.95, (0, 0.48, 0), blue)
    for y in (0.03, 0.93):
        cyl(0.345, 0.05, (0, y, 0), dark)
    for y in (0.33, 0.63):
        cyl(0.345, 0.035, (0, y, 0), blue)
    cyl(0.3, 0.02, (0, 0.94, 0), dark)
    cyl(0.05, 0.04, (0.15, 0.935, 0.1), dark, verts=12)
    export("oil_drum")


def build_tire_stack():
    reset()
    rubber = mat("rubber", (0.07, 0.07, 0.075), "metal")
    rim = mat("rim", (0.52, 0.53, 0.55), "metal")
    # 外径 0.46、错位不超过 3cm：碰撞是三只 r0.46 的圆柱，模型鼓出一点玩家就会卡在空气上
    for i, y in enumerate((0.16, 0.46, 0.76)):
        ox, oz = 0.015 * (i - 1), 0.012 * i
        torus(0.32, 0.14, (ox, y, oz), rubber, rot=(0, 0, 0.4 * i))
        cyl(0.2, 0.2, (ox, y, oz), rim, verts=16)
    # 斜靠的那只：圆心、倾角都跟碰撞圆柱一致（碰撞是 rot=(0.25,0,0)，没有偏航）
    torus(0.29, 0.13, (0.9, 0.16, 0.3), rubber, rot=(0.25, 0, 0))
    cyl(0.18, 0.18, (0.9, 0.16, 0.3), rim, rot=(0.25, 0, 0), verts=16)
    export("tire_stack")


def build_sandbag():
    reset()
    # 用 concrete 贴图（中性灰）而不是 fabric（蓝色牛仔布），否则土黄会变成深青色
    cloth = mat("sandbag", (0.58, 0.51, 0.36), "concrete")
    dark = mat("sandbag_dark", (0.46, 0.4, 0.28), "concrete")
    layers = [(0.17, [-0.85, 0.0, 0.85]), (0.50, [-0.43, 0.42, 1.27]), (0.83, [-0.85, 0.0])]
    for li, (y, xs) in enumerate(layers):
        for i, x in enumerate(xs):
            m = cloth if (li + i) % 2 == 0 else dark
            yaw = 0.06 * ((li * 3 + i) % 3 - 1)
            box((0.8, 0.3, 0.62), (x, y, 0), m, rot=(0, 0, yaw), bevel=0.11)
    box((0.7, 0.3, 0.5), (1.3, 0.15, 0.9), dark, rot=(0, 0, 0.5), bevel=0.1)
    export("sandbag")


def build_container():
    reset()
    body = mat("cont_body", (0.5, 0.51, 0.53), "metal")
    frame = mat("cont_frame", (0.2, 0.2, 0.22), "metal", 0.55)
    rust = mat("cont_rust", (0.42, 0.22, 0.11), "metal")
    w, h, d = 7.6, 2.6, 2.5
    y0 = 0.08
    yc = y0 + h * 0.5
    box((w - 0.08, h - 0.08, d - 0.08), (0, yc, 0), body)
    n = 30
    for i in range(n):
        x = -w * 0.5 + 0.25 + (w - 0.5) * i / (n - 1)
        for sz in (-1.0, 1.0):
            box((0.09, h - 0.3, 0.05), (x, yc, sz * (d * 0.5 - 0.03)), body)
    for sx in (-1.0, 1.0):
        for sz in (-1.0, 1.0):
            box((0.18, h, 0.18), (sx * (w * 0.5 - 0.09), yc, sz * (d * 0.5 - 0.09)), frame)
    for sz in (-1.0, 1.0):
        for y in (y0 + 0.09, y0 + h - 0.09):
            box((w, 0.18, 0.16), (0, y, sz * (d * 0.5 - 0.08)), frame)
    for sx in (-1.0, 1.0):
        for y in (y0 + 0.09, y0 + h - 0.09):
            box((0.16, 0.18, d), (sx * (w * 0.5 - 0.08), y, 0), frame)
    for sz in (-0.6, 0.6):
        box((0.04, h - 0.3, d * 0.5 - 0.15), (w * 0.5 - 0.04, yc, sz), body)
    for z in (-0.9, -0.3, 0.3, 0.9):
        cyl(0.03, h - 0.4, (w * 0.5 - 0.03, yc, z), rust, verts=10)
        box((0.04, 0.06, 0.3), (w * 0.5 - 0.02, y0 + 1.1, z), rust)
    export("container")


def build_car_wreck():
    reset()
    charred = mat("car_char", (0.14, 0.13, 0.12), "metal")
    rust = mat("car_rust", (0.42, 0.22, 0.11), "metal")
    # 烧毁车的窗：深色不透明玻璃（原来的程序化版本是半透明窗带，残骸上不透光更合理）
    glass = mat("car_glass", (0.1, 0.12, 0.14), "metal", 0.0, 0.15)
    rubber = mat("car_rubber", (0.07, 0.07, 0.075), "metal")
    box((3.8, 0.62, 1.7), (0, 0.62, 0), charred, bevel=0.08)
    box((1.9, 0.6, 1.55), (-0.25, 1.2, 0), charred, bevel=0.12)
    for sz in (-1.0, 1.0):
        box((1.5, 0.36, 0.04), (-0.25, 1.24, sz * 0.755), glass)
    box((0.04, 0.36, 1.2), (0.68, 1.24, 0), glass)
    box((0.04, 0.36, 1.2), (-1.18, 1.24, 0), glass)
    box((0.5, 0.2, 1.6), (-1.65, 0.7, 0), rust)
    box((0.14, 0.2, 1.72), (1.83, 0.45, 0), rust)
    box((0.14, 0.2, 1.72), (-1.83, 0.45, 0), rust)
    for x in (-1.25, 1.25):
        for z in (-0.78, 0.78):
            # 右前轮烧成锈色：半径仍按碰撞的 0.33 出，只是换材质
            tire_mat = rust if (x > 0 and z > 0) else rubber
            cyl(0.33, 0.2, (x, 0.34, z), tire_mat, rot=(HALF_PI, 0, 0), verts=20)
            cyl(0.18, 0.22, (x, 0.34, z), rust, rot=(HALF_PI, 0, 0), verts=12)
    export("car_wreck")


def build_bus_wreck():
    reset()
    charred = mat("bus_char", (0.13, 0.12, 0.11), "metal")
    rust = mat("bus_rust", (0.42, 0.22, 0.11), "metal")
    glass = mat("bus_glass", (0.1, 0.12, 0.14), "metal", 0.0, 0.15)
    rubber = mat("bus_rubber", (0.07, 0.07, 0.075), "metal")
    box((7.6, 2.1, 2.4), (0, 1.15, 0), charred, bevel=0.12)
    for sz in (-1.0, 1.0):
        for i in range(6):
            box((1.0, 0.6, 0.05), (-3.0 + i * 1.2, 1.85, sz * 1.175), glass)
    box((0.05, 0.9, 2.0), (3.775, 1.6, 0), glass)
    box((0.05, 0.6, 1.8), (-3.775, 1.9, 0), glass)
    box((0.9, 1.6, 0.05), (2.6, 1.1, 1.175), rust)
    box((0.4, 1.4, 2.24), (2.8, 1.4, 0), rust)
    for x in (-2.6, 2.6):
        for z in (-1.1, 1.1):
            cyl(0.5, 0.25, (x, 0.5, z), rubber, rot=(HALF_PI, 0, 0), verts=20)
            cyl(0.26, 0.27, (x, 0.5, z), rust, rot=(HALF_PI, 0, 0), verts=12)
    export("bus_wreck")


def build_crates():
    reset()
    wood = mat("crate_wood", (0.44, 0.34, 0.24), "wood")
    dark = mat("crate_dark", (0.3, 0.23, 0.16), "wood")
    metal = mat("crate_metal", (0.2, 0.2, 0.22), "metal", 0.55)
    for (x, y, z, yaw, s) in [(-0.55, 0.55, 0.0, 0.0, 1.1), (0.6, 0.55, 0.1, 0.2, 1.1),
                               (0.05, 1.6, 0.05, -0.3, 1.0)]:
        box((s, s, s), (x, y, z), wood, rot=(0, 0, yaw), bevel=0.02)
        for sx in (-1.0, 1.0):
            for sy in (-1.0, 1.0):
                lx = sx * (s * 0.5 - 0.05)
                wx = x + lx * math.cos(yaw)
                wz = z - lx * math.sin(yaw)
                box((0.1, 0.1, s), (wx, y + sy * (s * 0.5 - 0.05), wz), dark, rot=(0, 0, yaw))
    box((1.0, 0.08, 0.02), (-0.55, 0.55, 0.54), metal)
    export("crates")


def build_barricade():
    reset()
    conc = mat("bar_conc", (0.58, 0.57, 0.53), "concrete")
    # 警示条在程序化版本里就是不带贴图的平色（StandardMaterial3D 默认粗糙度 0.5）
    yellow = mat("bar_yellow", (0.78, 0.62, 0.12), "flat", 0.0, 0.5)
    black = mat("bar_black", (0.08, 0.08, 0.08), "flat", 0.0, 0.5)
    box((2.6, 0.9, 0.8), (0, 0.45, 0), conc, bevel=0.05)
    box((2.2, 0.2, 0.5), (0, 0.95, 0), conc, bevel=0.04)
    for sz in (-1.0, 1.0):
        for i in range(6):
            m = yellow if i % 2 == 0 else black
            box((0.4, 0.18, 0.02), (-1.0 + i * 0.4, 0.72, sz * 0.39), m)
    export("barricade")


def build_cable_spool():
    reset()
    wood = mat("spool_wood", (0.44, 0.34, 0.24), "wood")
    cable = mat("spool_cable", (0.1, 0.1, 0.1), "metal")
    metal = mat("spool_metal", (0.2, 0.2, 0.22), "metal", 0.55)
    for x in (-0.28, 0.28):
        cyl(0.55, 0.08, (x, 0.55, 0), wood, rot=(0, HALF_PI, 0), verts=28)
    cyl(0.34, 0.5, (0, 0.55, 0), cable, rot=(0, HALF_PI, 0), verts=24)
    cyl(0.08, 0.7, (0, 0.55, 0), metal, rot=(0, HALF_PI, 0), verts=12)
    export("cable_spool")


def build_generator():
    reset()
    body = mat("gen_body", (0.32, 0.33, 0.3), "metal")
    dark = mat("gen_dark", (0.2, 0.2, 0.22), "metal", 0.55)
    rust = mat("gen_rust", (0.42, 0.22, 0.11), "metal")
    box((1.1, 0.7, 0.6), (0, 0.5, 0), body, bevel=0.04)
    box((0.25, 0.2, 0.3), (0.35, 0.85, 0), dark, bevel=0.02)
    box((0.5, 0.3, 0.02), (-0.2, 0.55, 0.29), dark)
    for x in (-0.35, 0.35):
        cyl(0.16, 0.1, (x, 0.2, 0.25), dark, rot=(HALF_PI, 0, 0), verts=16)
    cyl(0.04, 0.5, (-0.3, 1.0, 0), dark, verts=10)
    box((0.3, 0.12, 0.12), (-0.3, 0.85, 0), rust)
    export("generator")


MODELS = [build_oil_drum, build_tire_stack, build_sandbag, build_container,
          build_car_wreck, build_bus_wreck, build_crates, build_barricade,
          build_cable_spool, build_generator]

if __name__ == "__main__":
    os.makedirs(OUT, exist_ok=True)
    for fn in MODELS:
        fn()
    print("BLENDER: 完成 %d 个模型" % len(MODELS))

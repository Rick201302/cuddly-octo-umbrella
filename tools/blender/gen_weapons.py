"""用 Blender 批量生成枪械 GLB（试点：M4A1 / AKM / MP5A3 / M9）。

用法：
    blender.exe --background --python tools/blender/gen_weapons.py
    blender.exe --background --python tools/blender/gen_weapons.py -- ar15 akm
    blender.exe --background --python tools/blender/gen_all.py   # 导出全部枪族
    注：直接运行本脚本只导出本文件的试点 BUILDERS；完整 38 把由 gen_all.py 注册。

输出：assets/weapons/<id>.glb

坐标约定：脚本里全部用 **Godot 坐标**（x 右、y 上、z 朝后，枪口朝 -z，单位和 Godot 一致：米），
导出前统一转成 Blender 的 Z 朝上，再由 glTF 导出器转回 Y 朝上 —— 落到 Godot 里的坐标
与脚本里写的完全一致，可以直接对照 weapon_model.gd 里的旧数值。

节点约定（Godot 侧 weapon_glb.gd 按名字取）：
    Base                      固定件（机匣/枪管/护木/握把/扳机组……）
    Mag_<配件id>              弹匣变体，每种一个节点
    Muzzle_<配件id>           枪口装置变体（none 不建节点）
    Stock_<配件id>            枪托变体
    Grip_<配件id>             前握把变体（none 不建节点）
    Anchor_Muzzle / Anchor_GripRear / Anchor_GripFront / Anchor_Optic   空物体
    MuzzleTip_<配件id>        该枪口装置的出弹口位置（枪口标记按它摆）

材质只按名字区分，运行白名单为：steel / steel_dark / polymer / rubber / brass /
port / wood / carbon / accent / od_green / skin_dawn / skin_hunter / skin_crow /
skin_blood / ice。颜色与细节贴图由 Godot 侧按名字统一覆盖；新增材质要同步
weapon_glb.gd 与 tools/check_glb.py。
"""

import math
import os
import sys

import bpy
import bmesh
from mathutils import Matrix, Vector


SCRIPT_DIR = os.path.dirname(os.path.abspath(__file__))
PROJ_DIR = os.path.dirname(os.path.dirname(SCRIPT_DIR))
OUT_DIR = os.path.join(PROJ_DIR, "assets", "weapons")
os.makedirs(OUT_DIR, exist_ok=True)


# ================================================================ 材质
_MATS = {}
# 分件材质只按名称参与运行时替换；这里的 PBR 数值服务于 Blender 预览/离线渲染。
# 让钢、发黑件、聚合物与橡胶在明度、反光宽度上拉开层次，避免整枪读成一块灰。
_MAT_COLORS = {
    "steel": ((0.30, 0.315, 0.335), 0.82, 0.30),
    "steel_dark": ((0.075, 0.078, 0.088), 0.80, 0.36),
    "polymer": ((0.105, 0.11, 0.12), 0.0, 0.58),
    "rubber": ((0.045, 0.045, 0.048), 0.0, 0.90),
    "brass": ((0.76, 0.56, 0.22), 1.0, 0.22),
    "port": ((0.008, 0.008, 0.011), 0.15, 0.78),
    "wood": ((0.36, 0.18, 0.075), 0.0, 0.48),
    "carbon": ((0.050, 0.052, 0.062), 0.18, 0.32),
    "accent": ((0.66, 0.52, 0.30), 0.88, 0.24),
    "od_green": ((0.255, 0.286, 0.170), 0.18, 0.52),
    "skin_dawn": ((0.58, 0.255, 0.10), 0.65, 0.36),
    "skin_hunter": ((0.10, 0.13, 0.07), 0.1, 0.58),
    "skin_crow": ((0.040, 0.044, 0.056), 0.72, 0.28),
    "ice": ((0.62, 0.78, 0.86), 0.95, 0.20),
}

# 特殊武器的配件与枪身用同一套皮肤材质：GLB 里配件节点平时都是通用材质
# （steel / polymer / carbon），导出前按节点名前缀统一换成皮肤材质名，
# Godot 侧 weapon_glb.gd 再按材质名套皮肤着色器。
SPECIAL_SKINS = {
    "hk416x": "skin_dawn",
    "dmrx": "skin_hunter",
    "ump45x": "skin_crow",
}
ATTACHMENT_PREFIXES = ("Mag_", "Muzzle_", "Stock_", "Grip_")
PAINTABLE_MATS = {"steel", "steel_dark", "polymer", "carbon", "wood", "od_green"}


def paint_attachments(parts, skin):
    """把配件的通用材质换成皮肤材质；孔洞(port)、黄铜(brass)、橡胶垫(rubber)保持原样。"""
    painted = 0
    for p in parts:
        if not p.name.startswith(ATTACHMENT_PREFIXES):
            continue
        p.mat_names = [skin if m in PAINTABLE_MATS else m for m in p.mat_names]
        painted += 1
    print("PAINT %s parts=%d" % (skin, painted))


def get_mat(name):
    if name in _MATS:
        return _MATS[name]
    mat = bpy.data.materials.new(name=name)
    mat.use_nodes = True
    bsdf = mat.node_tree.nodes.get("Principled BSDF")
    color, metallic, rough = _MAT_COLORS.get(name, ((0.5, 0.5, 0.5), 0.0, 0.6))
    if bsdf:
        bsdf.inputs["Base Color"].default_value = (*color, 1.0)
        bsdf.inputs["Metallic"].default_value = metallic
        bsdf.inputs["Roughness"].default_value = rough
    _MATS[name] = mat
    return mat


# ================================================================ 几何基元（全部返回临时 bmesh）
def _rot_matrix(rot_deg):
    rx, ry, rz = (math.radians(a) for a in rot_deg)
    return (Matrix.Rotation(rz, 4, "Z") @ Matrix.Rotation(ry, 4, "Y")
            @ Matrix.Rotation(rx, 4, "X"))


def place(bm, rot=(0.0, 0.0, 0.0), pivot=(0.0, 0.0, 0.0), move=(0.0, 0.0, 0.0)):
    """绕 pivot 旋转（度，Godot 轴）后再平移 move。"""
    p = Vector(pivot)
    m = Matrix.Translation(Vector(move) + p) @ _rot_matrix(rot) @ Matrix.Translation(-p)
    bmesh.ops.transform(bm, matrix=m, verts=bm.verts)
    return bm


def box(center, size, bevel=0.0012, segs=2, rot=(0.0, 0.0, 0.0)):
    bm = bmesh.new()
    bmesh.ops.create_cube(bm, size=1.0)
    bmesh.ops.scale(bm, vec=Vector(size), verts=bm.verts)
    if bevel > 0.0:
        b = min(bevel, min(size) * 0.45)
        bmesh.ops.bevel(bm, geom=bm.edges[:], offset=b, segments=segs,
                        profile=0.5, affect="EDGES", clamp_overlap=True)
    if any(abs(a) > 1e-6 for a in rot):
        bmesh.ops.transform(bm, matrix=_rot_matrix(rot), verts=bm.verts)
    bmesh.ops.translate(bm, vec=Vector(center), verts=bm.verts)
    return bm


def prism(profile, width, axis="x", at=0.0, bevel=0.0012, segs=2, rot=(0.0, 0.0, 0.0),
          pivot=(0.0, 0.0, 0.0), move=(0.0, 0.0, 0.0)):
    """把一个二维轮廓拉成有厚度的板，再整体倒角。

    axis="x"：profile 是 (z, y) 侧视图，沿 x 拉 width，中心在 x=at；
    axis="z"：profile 是 (x, y) 截面，沿 z 拉 width，中心在 z=at；
    axis="y"：profile 是 (x, z) 俯视图，沿 y 拉 width，中心在 y=at。
    """
    bm = bmesh.new()
    half = width * 0.5

    def mk(u, v, t):
        if axis == "x":
            return (t, v, u)
        if axis == "z":
            return (u, v, t)
        return (u, t, v)

    a = [bm.verts.new(mk(u, v, at - half)) for (u, v) in profile]
    b = [bm.verts.new(mk(u, v, at + half)) for (u, v) in profile]
    n = len(profile)
    bm.faces.new(a)
    bm.faces.new(list(reversed(b)))
    for i in range(n):
        j = (i + 1) % n
        bm.faces.new((a[i], a[j], b[j], b[i]))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    if bevel > 0.0:
        bmesh.ops.bevel(bm, geom=bm.edges[:], offset=bevel, segments=segs,
                        profile=0.5, affect="EDGES", clamp_overlap=True)
    if any(abs(v) > 1e-6 for v in rot) or any(abs(v) > 1e-6 for v in move):
        place(bm, rot, pivot, move)
    return bm


def _pt(axis, origin, t, u, v):
    if axis == "z":
        return (origin[0] + u, origin[1] + v, t)
    if axis == "y":
        return (origin[0] + u, t, origin[1] + v)
    return (t, origin[0] + u, origin[1] + v)


def lathe(profile, segs=24, axis="z", origin=(0.0, 0.0), closed=False,
          cap_start=True, cap_end=True, rot=(0.0, 0.0, 0.0), pivot=(0.0, 0.0, 0.0),
          move=(0.0, 0.0, 0.0)):
    """旋转体。profile 是 [(沿轴位置 t, 半径 r), ...]。

    closed=True 时首尾相接（做空心管：外壁走到头再从内孔绕回来）。
    origin 是轴线的另外两个坐标：axis="z" 时是 (x, y)，"y" 时是 (x, z)，"x" 时是 (y, z)。
    """
    bm = bmesh.new()
    rings = []
    for (t, r) in profile:
        if r <= 1e-7:
            rings.append([bm.verts.new(_pt(axis, origin, t, 0.0, 0.0))])
        else:
            rings.append([
                bm.verts.new(_pt(axis, origin, t,
                                 r * math.cos(2.0 * math.pi * i / segs),
                                 r * math.sin(2.0 * math.pi * i / segs)))
                for i in range(segs)])
    pairs = list(zip(rings[:-1], rings[1:]))
    if closed:
        pairs.append((rings[-1], rings[0]))
    for a, b in pairs:
        if len(a) == 1 and len(b) == 1:
            continue
        for i in range(segs):
            j = (i + 1) % segs
            if len(a) == 1:
                bm.faces.new((a[0], b[j], b[i]))
            elif len(b) == 1:
                bm.faces.new((a[i], a[j], b[0]))
            else:
                bm.faces.new((a[i], a[j], b[j], b[i]))
    if not closed:
        if cap_start and len(rings[0]) > 1:
            bm.faces.new(rings[0])
        if cap_end and len(rings[-1]) > 1:
            bm.faces.new(list(reversed(rings[-1])))
    bmesh.ops.recalc_face_normals(bm, faces=bm.faces)
    if any(abs(v) > 1e-6 for v in rot) or any(abs(v) > 1e-6 for v in move):
        place(bm, rot, pivot, move)
    return bm


def cyl(center, radius, length, axis="z", segs=24, bevel=0.0008):
    """两端带倒角的实心圆柱，center 是圆柱中心。"""
    h = length * 0.5
    b = min(bevel, radius * 0.4, h * 0.4)
    prof = [(-h, radius - b), (-h + b, radius), (h - b, radius), (h, radius - b)]
    if axis == "z":
        origin = (center[0], center[1])
        t0 = center[2]
    elif axis == "y":
        origin = (center[0], center[2])
        t0 = center[1]
    else:
        origin = (center[1], center[2])
        t0 = center[0]
    return lathe([(t0 + t, r) for (t, r) in prof], segs=segs, axis=axis, origin=origin)


def tube(center, r_out, r_in, length, axis="z", segs=24, bevel=0.0006):
    """空心管（两端能看到内孔）。"""
    h = length * 0.5
    b = min(bevel, (r_out - r_in) * 0.4)
    prof = [(-h, r_in), (-h, r_out - b), (-h + b, r_out), (h - b, r_out),
            (h, r_out - b), (h, r_in)]
    if axis == "z":
        origin = (center[0], center[1])
        t0 = center[2]
    elif axis == "y":
        origin = (center[0], center[2])
        t0 = center[1]
    else:
        origin = (center[1], center[2])
        t0 = center[0]
    return lathe([(t0 + t, r) for (t, r) in prof], segs=segs, axis=axis, origin=origin,
                 closed=True)


def rounded_rect(w, h, r, n=4):
    """圆角矩形截面点（中心在原点），给 prism 用。"""
    pts = []
    r = min(r, w * 0.5, h * 0.5)
    for cx, cy, a0 in ((w * 0.5 - r, h * 0.5 - r, 0.0), (-w * 0.5 + r, h * 0.5 - r, 90.0),
                       (-w * 0.5 + r, -h * 0.5 + r, 180.0), (w * 0.5 - r, -h * 0.5 + r, 270.0)):
        for i in range(n + 1):
            a = math.radians(a0 + 90.0 * i / n)
            pts.append((cx + r * math.cos(a), cy + r * math.sin(a)))
    return pts


# ================================================================ 零件容器
class Part:
    """一个导出节点：把若干基元按材质合进同一个网格。"""

    def __init__(self, name):
        self.name = name
        self.bm = bmesh.new()
        self.mat_names = []
        self.obj = bpy.data.objects.new(name, bpy.data.meshes.new(name))
        bpy.context.collection.objects.link(self.obj)
        self.empty = False

    def _mi(self, mat):
        if mat not in self.mat_names:
            self.mat_names.append(mat)
        return self.mat_names.index(mat)

    def add(self, tmp, mat):
        idx = self._mi(mat)
        tmp.verts.index_update()
        vmap = {}
        for v in tmp.verts:
            vmap[v.index] = self.bm.verts.new(v.co)
        for f in tmp.faces:
            try:
                nf = self.bm.faces.new([vmap[v.index] for v in f.verts])
            except ValueError:
                continue
            nf.material_index = idx
            nf.smooth = True
        tmp.free()
        return self

    def merge(self, other):
        """把另一个 Part 的几何并进来（材质按名字重新映射），并销毁对方。"""
        other.bm.verts.index_update()
        vmap = {}
        for v in other.bm.verts:
            vmap[v.index] = self.bm.verts.new(v.co)
        remap = {}
        for i, n in enumerate(other.mat_names):
            remap[i] = self._mi(n)
        for f in other.bm.faces:
            try:
                nf = self.bm.faces.new([vmap[v.index] for v in f.verts])
            except ValueError:
                continue
            nf.material_index = remap.get(f.material_index, 0)
            nf.smooth = True
        other.bm.free()
        bpy.data.objects.remove(other.obj, do_unlink=True)
        return self

    def cut(self, other, min_vol=None):
        """布尔减：用 other 在自己身上开孔（孔壁用 other 的材质，通常是 port）。

        只应该在**单独一块几何**上调用（先建成独立的 Part，开完孔再 merge 回主体）。
        直接对由几十块互相重叠的实体拼成的 Part 做 EXACT 布尔，结果不可控：
        材质槽会被压成一种，整块实体还可能被判成"在外面"直接删光
        （AK 的机匣、木护木和木握把就是这么一起没的）。

        两道保护：结果面数掉到原来的 15% 以下、或体积掉到 min_vol 以下，
        就判定失败并原样还原未开孔的几何。
        """
        backup = self.bm.copy()
        before_faces = len(backup.faces)
        before_vol = abs(backup.calc_volume())
        self.flush()
        other.flush()
        mod = self.obj.modifiers.new("cut", "BOOLEAN")
        mod.operation = "DIFFERENCE"
        mod.solver = "EXACT"
        mod.object = other.obj
        try:
            mod.material_mode = "TRANSFER"
        except Exception:
            pass
        dg = bpy.context.evaluated_depsgraph_get()
        new_mesh = bpy.data.meshes.new_from_object(self.obj.evaluated_get(dg))
        self.obj.modifiers.remove(mod)
        other.bm.free()
        bpy.data.objects.remove(other.obj, do_unlink=True)

        # 材质按名字映射回自己的槽位，绝不让布尔结果把材质表换成它那一套。
        res = bmesh.new()
        res.from_mesh(new_mesh)
        names = [m.name if m is not None else "" for m in new_mesh.materials]
        for f in res.faces:
            nm = names[f.material_index] if 0 <= f.material_index < len(names) else ""
            f.material_index = self._mi(nm) if nm else 0
            f.smooth = True
        after_faces = len(res.faces)
        after_vol = abs(res.calc_volume())

        ok = after_faces >= max(8, before_faces * 0.15)
        if min_vol is not None and after_vol < before_vol * min_vol:
            ok = False
        if not ok:
            print("WARN 布尔失败 %s：面数 %d -> %d，体积 %.3e -> %.3e，保留未开孔的原几何"
                  % (self.name, before_faces, after_faces, before_vol, after_vol))
            res.free()
            bpy.data.meshes.remove(new_mesh)
            self.bm.free()
            self.bm = backup
            return self

        old_mesh = self.obj.data
        self.obj.data = new_mesh
        bpy.data.meshes.remove(old_mesh)
        self.bm.free()
        self.bm = res
        backup.free()
        return self

    def _mark_sharp(self):
        limit = math.radians(38.0)
        for e in self.bm.edges:
            if len(e.link_faces) == 2:
                if e.calc_face_angle(0.0) > limit:
                    e.smooth = False
            else:
                e.smooth = False

    def flush(self):
        self._mark_sharp()
        # 先把材质槽建好再写网格：materials.clear() 会把所有面的材质索引重置为 0，
        # 顺序写反的话整把枪都会被压成第一种材质（木护木、木握把全变成钢）。
        self.obj.data.materials.clear()
        for n in self.mat_names:
            self.obj.data.materials.append(get_mat(n))
        self.bm.to_mesh(self.obj.data)
        self.obj.data.update()

    def tris(self):
        return sum(len(f.verts) - 2 for f in self.bm.faces)


class Anchor:
    def __init__(self, name, pos):
        self.name = name
        self.pos = Vector(pos)
        self.obj = bpy.data.objects.new(name, None)
        self.obj.empty_display_size = 0.01
        bpy.context.collection.objects.link(self.obj)


# ================================================================ 通用零件
def add_rail(part, z0, z1, y, mat="steel"):
    """皮卡汀尼导轨：燕尾截面底座 + 等距凸齿。y 是机匣顶面高度。"""
    z_lo, z_hi = min(z0, z1), max(z0, z1)
    length = z_hi - z_lo
    if length <= 0.008:
        return
    prof = [(-0.0078, -0.006), (0.0078, -0.006), (0.0078, 0.0004), (0.0106, 0.0030),
            (0.0106, 0.0046), (-0.0106, 0.0046), (-0.0106, 0.0030), (-0.0078, 0.0004)]
    part.add(prism([(x, y + dy) for (x, dy) in prof], length, axis="z",
                   at=(z_lo + z_hi) * 0.5, bevel=0.0003, segs=1), mat)
    step = 0.0105
    count = int((length - 0.012) / step)
    if count <= 0:
        return
    start = z_lo + (length - step * (count - 1)) * 0.5
    # 导轨齿：八点倒角梯形截面沿 z 拉伸。齿顶/齿宽/齿距与旧方块一致（顶面仍是
    # y+0.0072，锚点不动），两条斜肩在灯下能反光，侧面不再是等宽黑方块；
    # 单齿 28 三角面（旧倒角方块 44），省下的预算可用于倒角和表面层次。
    tooth_prof = [(-0.0106, 0.0046), (-0.0100, 0.0052), (-0.0094, 0.0064),
                  (-0.0082, 0.0072), (0.0082, 0.0072), (0.0094, 0.0064),
                  (0.0100, 0.0052), (0.0106, 0.0046)]
    for i in range(count):
        part.add(prism([(x, y + dy) for (x, dy) in tooth_prof], 0.0055, axis="z",
                       at=start + step * i, bevel=0.0), mat)


def add_screw(part, pos, axis="x", r=0.0028, h=0.002, mat="steel_dark"):
    part.add(cyl(pos, r, h, axis=axis, segs=10, bevel=0.0004), mat)


def add_pin(part, pos, axis="x", r=0.0035, h=0.052, mat="steel_dark"):
    part.add(cyl(pos, r, h, axis=axis, segs=12, bevel=0.0005), mat)


def _trigger_guard_bow(front_z, rear_z, top_y, bottom_y, thick=0.0058, bend=0.016):
    """扳机护圈的侧视轮廓 (z, y)：前端竖边接机匣，前下角/后端圆滑过渡。

    旧做法是两根方棒直角拼接，近景像两根木条；这里改成一条连续的 C 形弓：
    外轮廓从前端上缘向下，绕过前下方圆角，沿底边走到后端半圆头，再沿内轮廓
    回到前端内壁。两端仍压在原 front_z..rear_z 范围内，顶端不高于 top_y。
    """
    h = thick * 0.5
    r = max(0.007, min(bend, (rear_z - front_z) * 0.22, (bottom_y - top_y) * 0.55))
    pts = [(front_z - h, top_y), (front_z - h, bottom_y + r)]
    # 前下角外圆弧：圆心 (front_z+r, bottom_y+r)，半径 r+h，从 180° 扫到 270°。
    for i in range(1, 7):
        a = math.radians(180.0 + 90.0 * i / 6.0)
        pts.append((front_z + r + (r + h) * math.cos(a),
                    bottom_y + r + (r + h) * math.sin(a)))
    # 后端半圆头，圆心 (rear_z+0.0035-h, bottom_y)，从 -90° 经 0° 到 +90°。
    tip_c = rear_z + 0.0035 - h
    for i in range(7):
        a = math.radians(-90.0 + 180.0 * i / 6.0)
        pts.append((tip_c + h * math.cos(a), bottom_y + h * math.sin(a)))
    pts.append((front_z + r, bottom_y + h))
    # 前下角内圆弧：半径 r-h，从 270° 回到 180°。
    for i in range(1, 7):
        a = math.radians(270.0 - 90.0 * i / 6.0)
        pts.append((front_z + r + (r - h) * math.cos(a),
                    bottom_y + r + (r - h) * math.sin(a)))
    pts.append((front_z + h, top_y))
    return pts


def _trigger_blade(front_z, bottom_y):
    """弧形扳机片侧视轮廓：上端厚、下端收窄并略向前弯，带轻微双曲收腰。"""
    # (离 bottom_y 的高度, 离 front_z 的中心 z, 半厚度)
    stations = [(0.0045, 0.0205, 0.0018),
                (0.0075, 0.0218, 0.0024),
                (0.0130, 0.0238, 0.0029),
                (0.0190, 0.0256, 0.0032),
                (0.0250, 0.0274, 0.0034),
                (0.0310, 0.0293, 0.0034),
                (0.0360, 0.0308, 0.0033),
                (0.0405, 0.0318, 0.0029)]
    pts = [(front_z + zc + ht, bottom_y + dy) for (dy, zc, ht) in stations]
    pts += [(front_z + zc - ht, bottom_y + dy) for (dy, zc, ht) in reversed(stations)]
    return pts


def add_trigger_group(part, front_z, rear_z, top_y, bottom_y, mat="steel"):
    """圆角弓形扳机护圈 + 弧形扳机片（侧视轮廓沿 x 拉伸后倒角）。

    外廓/内廓共 26 点组成单件凹多边形，不再用方条直角拼接；护圈下探量与
    旧版一致（bottom_y 仍是最低点中心线），扳机顶点不越过 top_y。
    """
    # 凹多边形整件倒角在 Blender 5.3 会在内拐点吐出重合顶点的零面积三角面；
    # 轮廓本身已是外/内双圆弧，保持平整的两个侧面即可（bevel=0）。
    guard = prism(_trigger_guard_bow(front_z, rear_z, top_y, bottom_y), 0.0090,
                  axis="x", bevel=0.0)
    part.add(guard, mat)
    part.add(prism(_trigger_blade(front_z, bottom_y), 0.0064, axis="x",
                   bevel=0.00065, segs=1), "steel_dark")


def add_pistol_grip(part, pos, size, angle, mat="polymer", reach=0.0, grooves=3,
                    cap_mat="steel_dark"):
    """手枪握把：带指槽的斜板 + 底盖。angle 是后倾角（顶部朝前）。"""
    w, h, d = size
    rad = math.radians(angle)
    axis = Vector((0.0, math.cos(rad), -math.sin(rad)))
    center = Vector(pos) + axis * (reach * 0.5)
    body_h = h + reach
    # 握把本体：前缘做指槽起伏，后缘略鼓
    prof = []
    n = 10
    for i in range(n + 1):
        t = i / n
        y = body_h * 0.5 - body_h * t
        bulge = 0.0035 * math.sin(t * math.pi)
        prof.append((d * 0.5 + bulge, y))
    for i in range(n + 1):
        t = 1.0 - i / n
        y = body_h * 0.5 - body_h * t
        wave = 0.0022 * math.sin(t * math.pi * grooves * 2.0) if 0.12 < t < 0.88 else 0.0
        prof.append((-d * 0.5 - wave, y))
    bm = prism(prof, w, axis="x", bevel=0.0035, segs=2)
    place(bm, rot=(-angle, 0.0, 0.0), move=tuple(center))
    part.add(bm, mat)
    # 底盖
    base = Vector(pos) - axis * (h * 0.5)
    bm = box((0.0, 0.0, 0.0), (w + 0.004, 0.007, d + 0.005), bevel=0.0015)
    place(bm, rot=(-angle, 0.0, 0.0), move=tuple(base))
    part.add(bm, cap_mat)
    # 侧面防滑纹：先铺一层随握把倾斜的橡胶包胶背板，再在背板上做凸起横筋。
    # 旧版只有几条悬空的细横条；现在是「橡胶嵌片 + 立体防滑肋」两层结构，
    # 侧面轮廓只向外增厚约 1.1mm，不改变握持长度/后倾角。
    for s in (-1.0, 1.0):
        panel = box((s * (w * 0.5 + 0.00035), 0.0, 0.0),
                    (0.0015, h * 0.62, d * 0.68), bevel=0.0011, segs=2)
        place(panel, rot=(-angle, 0.0, 0.0), move=tuple(pos))
        part.add(panel, "rubber")
        for i in range(grooves + 2):
            t = -0.30 + 0.60 * i / (grooves + 1)
            p = Vector(pos) + axis * (h * t)
            bm = box((s * (w * 0.5 + 0.00125), 0.0, 0.0), (0.0016, 0.0032, d * 0.56),
                     bevel=0.0006, segs=1)
            place(bm, rot=(-angle, 0.0, 0.0), move=tuple(p))
            part.add(bm, "rubber")


# ================================================================ 弹匣
def mag_stick(part, top, size, angle, curve=0.0, insert=0.016, mat="steel",
              plate_mat="steel_dark", ribs=0, rib_mat=None, sections=8):
    """沿弧线扫掠的条形弹匣。top 是匣口中心（已含 insert 的顶面位置）。

    size=(宽, 高, 前后深)，angle 是匣体相对竖直的倾角，curve 是总弯角（度）。
    """
    w, h, d = size
    half_w, half_d = w * 0.5, d * 0.5
    seg_h = (h + insert) / sections
    p = Vector(top)
    rings = []
    for i in range(sections + 1):
        a = math.radians(angle + curve * i / sections)
        up = Vector((0.0, math.cos(a), math.sin(a)))
        fwd = Vector((1.0, 0.0, 0.0)).cross(up).normalized()
        ring = [
            part.bm.verts.new(p + Vector((half_w, 0, 0)) + fwd * half_d),
            part.bm.verts.new(p - Vector((half_w, 0, 0)) + fwd * half_d),
            part.bm.verts.new(p - Vector((half_w, 0, 0)) - fwd * half_d),
            part.bm.verts.new(p + Vector((half_w, 0, 0)) - fwd * half_d),
        ]
        rings.append((ring, p, up, fwd))
        p = p - up * seg_h
    idx = part._mi(mat)
    faces = []
    for i in range(sections):
        a = rings[i][0]
        b = rings[i + 1][0]
        for k in range(4):
            j = (k + 1) % 4
            faces.append(part.bm.faces.new((a[k], a[j], b[j], b[k])))
    faces.append(part.bm.faces.new(rings[0][0]))
    faces.append(part.bm.faces.new(list(reversed(rings[-1][0]))))
    for f in faces:
        f.material_index = idx
        f.smooth = True
    bmesh.ops.recalc_face_normals(part.bm, faces=faces)
    # 底板
    ring, o, up, fwd = rings[-1]
    bm = box((0.0, 0.0, 0.0), (w + 0.005, 0.009, d + 0.006), bevel=0.002)
    place(bm, rot=(math.degrees(math.atan2(up.z, up.y)), 0.0, 0.0),
          move=tuple(o - up * 0.003))
    part.add(bm, plate_mat)
    # 侧面加强筋：沿匣体等距排布
    if ribs > 0:
        rm = rib_mat or mat
        for i in range(ribs):
            t = (i + 1) / (ribs + 1)
            fi = t * sections
            i0 = min(int(fi), sections - 1)
            frac = fi - i0
            _, pa, ua, _ = rings[i0]
            _, pb, ub, _ = rings[i0 + 1]
            pos = pa.lerp(pb, frac)
            upv = ua.lerp(ub, frac).normalized()
            a_deg = math.degrees(math.atan2(upv.z, upv.y))
            for s in (-1.0, 1.0):
                bm = box((0.0, 0.0, 0.0), (0.0018, seg_h * 0.55, d * 0.7), bevel=0.0006)
                place(bm, rot=(a_deg, 0.0, 0.0),
                      move=tuple(pos + Vector((s * (half_w + 0.0002), 0, 0))))
                part.add(bm, rm)


def mag_drum(part, top, radius, width, tower_h=0.05, tower_d=0.05, mat="polymer",
             plate_mat="steel_dark", axis="y"):
    """弹鼓：供弹塔 + 鼓身 + 两端盖板。top 是匣口中心。

    axis 是鼓身轴线的方向，width 是鼓身沿轴线的厚度：
      "y" 平躺（轴朝上下）—— 持枪视角看是横在枪身下面的一只扁鼓，侧面看是矮圆柱；
      （正式模型用的是 "z"：从枪口方向看是圆盘，侧面看是一块竖着的厚板。）
      "x" 侧立（轴朝左右）—— 侧面看是一只大圆盘；
      "z" 竖立（轴朝前后）—— 从枪口方向看是圆盘。
    """
    t = Vector(top)
    part.add(box((0.0, t.y - tower_h * 0.5 + 0.008, t.z),
                 (tower_d * 0.9, tower_h + 0.016, tower_d), bevel=0.003), mat)
    half = width * 0.5 if axis == "y" else radius
    c = Vector((0.0, t.y - tower_h - half + 0.010, t.z))
    ax = {"x": Vector((1.0, 0.0, 0.0)), "y": Vector((0.0, 1.0, 0.0)),
          "z": Vector((0.0, 0.0, 1.0))}[axis]
    part.add(cyl(tuple(c), radius, width, axis=axis, segs=32, bevel=0.004), mat)
    for s in (-1.0, 1.0):
        part.add(cyl(tuple(c + ax * (s * (width * 0.5 + 0.001))), radius * 0.72, 0.004,
                     axis=axis, segs=28, bevel=0.0012), plate_mat)
        part.add(cyl(tuple(c + ax * (s * (width * 0.5 + 0.003))), radius * 0.16, 0.004,
                     axis=axis, segs=14, bevel=0.001), "accent")
    # 鼓身加强环
    part.add(tube(tuple(c), radius + 0.002, radius - 0.004, width * 0.34,
                  axis=axis, segs=32, bevel=0.001), mat)


def mag_drum_twin(part, top, radius=0.045, width=0.040, tower_h=0.05, tower_d=0.05,
                  mat="polymer", plate_mat="steel_dark"):
    """双联弹鼓：左右并排两只侧立的小鼓（轴朝左右），中间一根供弹塔。"""
    t = Vector(top)
    part.add(box((0.0, t.y - tower_h * 0.5 + 0.008, t.z),
                 (tower_d * 2.1, tower_h + 0.016, tower_d), bevel=0.003), mat)
    cy = t.y - tower_h - radius + 0.010
    for s in (-1.0, 1.0):
        c = Vector((s * (width * 0.5 + 0.004), cy, t.z))
        part.add(cyl(tuple(c), radius, width, axis="x", segs=32, bevel=0.004), mat)
        for s2 in (-1.0, 1.0):
            part.add(cyl(tuple(c + Vector((s2 * (width * 0.5 + 0.001), 0.0, 0.0))),
                         radius * 0.72, 0.004, axis="x", segs=28, bevel=0.0012), plate_mat)
            part.add(cyl(tuple(c + Vector((s2 * (width * 0.5 + 0.003), 0.0, 0.0))),
                         radius * 0.16, 0.004, axis="x", segs=14, bevel=0.001), "accent")
        part.add(tube(tuple(c), radius + 0.002, radius - 0.004, width * 0.34,
                      axis="x", segs=32, bevel=0.001), mat)


# ================================================================ 枪口装置
def muzzle_base(part, z0, y, r=0.0105, mat="steel"):
    """枪口装置尾部的接环（盖住螺纹）。z0 是枪管末端。"""
    part.add(tube((0.0, y, z0 - 0.004), r * 1.18, r * 0.55, 0.008, axis="z", segs=24), mat)


def build_muzzle_variants(z0, y, barrel_r=0.0095, none_style="thread"):
    """返回 {配件id: (Part, 出弹口 z)}。z0 是枪管末端（装置从这里往前长）。"""
    out = {}

    def new(name):
        p = Part("Muzzle_" + name)
        muzzle_base(p, z0, y, barrel_r)
        return p

    # A2 鸟笼消焰器
    p = new("flash_hider")
    p.add(tube((0.0, y, z0 - 0.030), 0.0112, 0.0042, 0.044, axis="z", segs=24), "steel")
    p.add(tube((0.0, y, z0 - 0.053), 0.0124, 0.0042, 0.006, axis="z", segs=24), "steel")
    cut = Part("cut")
    for i in range(5):
        a = math.radians(90.0 + 72.0 * i)
        cut.add(box((0.0125 * math.cos(a), y + 0.0125 * math.sin(a), z0 - 0.030),
                    (0.0036, 0.0050, 0.026), bevel=0.0, rot=(0.0, 0.0, math.degrees(a) - 90.0)),
                "port")
    p.cut(cut)
    out["flash_hider"] = (p, z0 - 0.056)

    # SureFire SFMB 制退器
    p = new("compensator")
    p.add(prism(rounded_rect(0.026, 0.024, 0.005), 0.050, axis="z", at=z0 - 0.031,
                bevel=0.001), "steel")
    p.add(tube((0.0, y, z0 - 0.058), 0.0098, 0.0042, 0.008, axis="z", segs=24), "steel")
    cut = Part("cut")
    for i in range(3):
        cut.add(box((0.0, y, z0 - 0.018 - 0.011 * i), (0.040, 0.012, 0.0055), bevel=0.0), "port")
    for i in range(2):
        cut.add(box((0.0, y + 0.013, z0 - 0.023 - 0.011 * i), (0.010, 0.010, 0.0045),
                    bevel=0.0), "port")
    p.cut(cut)
    out["compensator"] = (p, z0 - 0.062)

    # 轻型补偿器
    p = new("comp_light")
    p.add(tube((0.0, y, z0 - 0.020), 0.0118, 0.0042, 0.030, axis="z", segs=24), "steel")
    cut = Part("cut")
    for i in range(2):
        cut.add(box((0.0, y + 0.012, z0 - 0.015 - 0.010 * i), (0.0085, 0.010, 0.0045),
                    bevel=0.0), "port")
        cut.add(box((0.0, y, z0 - 0.015 - 0.010 * i), (0.034, 0.0050, 0.0040), bevel=0.0),
                "port")
    p.cut(cut)
    out["comp_light"] = (p, z0 - 0.035)

    # 三室制退器
    p = new("muzzle_brake")
    p.add(prism(rounded_rect(0.030, 0.026, 0.004), 0.058, axis="z", at=z0 - 0.035,
                bevel=0.001), "steel")
    cut = Part("cut")
    for i in range(3):
        cut.add(box((0.0, y, z0 - 0.018 - 0.014 * i), (0.050, 0.015, 0.008), bevel=0.0), "port")
    p.cut(cut)
    out["muzzle_brake"] = (p, z0 - 0.064)

    # 四叉消焰器
    p = new("muzzle_flash_hd")
    p.add(tube((0.0, y, z0 - 0.012), 0.0118, 0.0042, 0.018, axis="z", segs=24), "steel")
    p.add(tube((0.0, y, z0 - 0.036), 0.0108, 0.0042, 0.030, axis="z", segs=24), "steel")
    cut = Part("cut")
    cut.add(box((0.0, y, z0 - 0.040), (0.030, 0.0050, 0.030), bevel=0.0), "port")
    cut.add(box((0.0, y, z0 - 0.040), (0.0050, 0.030, 0.030), bevel=0.0), "port")
    p.cut(cut)
    out["muzzle_flash_hd"] = (p, z0 - 0.052)

    # SureFire SOCOM 消音器
    p = new("suppressor")
    prof = [(z0 - 0.006, 0.0100), (z0 - 0.010, 0.0165), (z0 - 0.030, 0.0165),
            (z0 - 0.034, 0.0185), (z0 - 0.046, 0.0185), (z0 - 0.050, 0.0175),
            (z0 - 0.150, 0.0175), (z0 - 0.154, 0.0160), (z0 - 0.158, 0.0160)]
    p.add(lathe(prof, segs=32, axis="z", origin=(0.0, y), closed=False,
                cap_start=True, cap_end=False), "steel_dark")
    p.add(tube((0.0, y, z0 - 0.156), 0.0160, 0.0050, 0.006, axis="z", segs=32), "steel_dark")
    for i in range(8):
        a = math.radians(45.0 * i)
        p.add(box((0.0186 * math.cos(a), y + 0.0186 * math.sin(a), z0 - 0.040),
                  (0.0030, 0.0030, 0.010), bevel=0.0006,
                  rot=(0.0, 0.0, math.degrees(a))), "steel")
    out["suppressor"] = (p, z0 - 0.160)

    # 重型消音器
    p = new("muzzle_supp_heavy")
    prof = [(z0 - 0.006, 0.0105), (z0 - 0.012, 0.0190), (z0 - 0.036, 0.0190),
            (z0 - 0.040, 0.0215), (z0 - 0.058, 0.0215), (z0 - 0.062, 0.0205),
            (z0 - 0.210, 0.0205), (z0 - 0.214, 0.0190), (z0 - 0.220, 0.0190)]
    p.add(lathe(prof, segs=32, axis="z", origin=(0.0, y), cap_end=False), "steel_dark")
    p.add(tube((0.0, y, z0 - 0.218), 0.0190, 0.0055, 0.006, axis="z", segs=32), "steel_dark")
    for i in range(3):
        p.add(tube((0.0, y, z0 - 0.090 - 0.040 * i), 0.0212, 0.0200, 0.006, axis="z",
                   segs=32, bevel=0.0006), "steel")
    out["muzzle_supp_heavy"] = (p, z0 - 0.222)

    # 原厂枪口：螺纹保护环，或 AK 的斜切制退器
    p = Part("Muzzle_none")
    if none_style == "slant":
        p.add(tube((0.0, y, z0 - 0.014), 0.0125, 0.0045, 0.028, axis="z", segs=24), "steel")
        c = Part("cut")
        c.add(box((0.0, y + 0.012, z0 - 0.030), (0.040, 0.024, 0.024), bevel=0.0,
                  rot=(32.0, 0.0, 0.0)), "port")
        p.cut(c)
        out["none"] = (p, z0 - 0.028)
    else:
        p.add(tube((0.0, y, z0 - 0.006), 0.0100, 0.0042, 0.012, axis="z", segs=24), "steel")
        out["none"] = (p, z0 - 0.012)

    return out


# ================================================================ 前握把
def build_grip_variants(z, y_top):
    """z 是护木下握把位的中心，y_top 是护木底面高度。"""
    out = {}

    def clamp(p, zc, length, mat="steel_dark"):
        p.add(box((0.0, y_top - 0.004, zc), (0.030, 0.010, length), bevel=0.002), mat)
        for s in (-1.0, 1.0):
            add_screw(p, (s * 0.0155, y_top - 0.004, zc), axis="x", r=0.0035, h=0.003)

    # Magpul RVG 垂直握把
    p = Part("Grip_vertical")
    clamp(p, z, 0.040)
    prof = [(0.016, 0.0), (0.017, -0.030), (0.015, -0.070), (0.017, -0.078),
            (-0.015, -0.078), (-0.016, -0.060), (-0.014, -0.020), (-0.017, 0.0)]
    p.add(prism([(z + dz, y_top - 0.008 + dy) for (dz, dy) in prof], 0.030, axis="x",
                bevel=0.005, segs=3), "polymer")
    for i in range(4):
        p.add(box((0.0, y_top - 0.030 - 0.011 * i, z - 0.0165), (0.026, 0.004, 0.002),
                  bevel=0.0006), "rubber")
    out["vertical"] = p

    # Magpul AFG-2 斜角握把
    p = Part("Grip_angled")
    clamp(p, z - 0.012, 0.070)
    prof = [(0.045, 0.0), (0.040, -0.012), (0.010, -0.040), (-0.030, -0.046),
            (-0.040, -0.036), (-0.038, -0.014), (-0.045, 0.0)]
    p.add(prism([(z + dz, y_top - 0.006 + dy) for (dz, dy) in prof], 0.032, axis="x",
                bevel=0.005, segs=3), "polymer")
    out["angled"] = p

    # 人体工学握把
    p = Part("Grip_grip_ergo")
    clamp(p, z, 0.055)
    prof = [(0.026, 0.0), (0.024, -0.022), (0.016, -0.052), (0.006, -0.072),
            (-0.012, -0.074), (-0.022, -0.058), (-0.024, -0.028), (-0.027, 0.0)]
    p.add(prism([(z + dz, y_top - 0.006 + dy) for (dz, dy) in prof], 0.034, axis="x",
                bevel=0.006, segs=3), "polymer")
    for i in range(3):
        p.add(box((0.0, y_top - 0.026 - 0.014 * i, z + 0.020 - 0.003 * i),
                  (0.030, 0.004, 0.002), bevel=0.0006), "rubber")
    out["grip_ergo"] = p

    # 短垂直握把
    p = Part("Grip_grip_stubby")
    clamp(p, z, 0.036)
    prof = [(0.015, 0.0), (0.016, -0.024), (0.015, -0.046), (0.016, -0.052),
            (-0.014, -0.052), (-0.015, -0.030), (-0.016, 0.0)]
    p.add(prism([(z + dz, y_top - 0.008 + dy) for (dz, dy) in prof], 0.030, axis="x",
                bevel=0.005, segs=3), "polymer")
    out["grip_stubby"] = p

    # 手挡
    p = Part("Grip_grip_handstop")
    clamp(p, z - 0.010, 0.045)
    prof = [(0.020, 0.0), (0.016, -0.010), (0.004, -0.026), (-0.012, -0.028),
            (-0.020, -0.018), (-0.022, 0.0)]
    p.add(prism([(z + dz, y_top - 0.006 + dy) for (dz, dy) in prof], 0.028, axis="x",
                bevel=0.004, segs=3), "polymer")
    out["grip_handstop"] = p

    return out


# ================================================================ M4A1
def build_ar15():
    parts = []
    anchors = []
    BY = 0.016          # 枪管轴线高度
    RAIL_Y = 0.044      # 机匣顶面
    MUZZLE_Z = -0.548   # 枪管末端

    base = Part("Base")

    # ---- 上机匣：平顶 + 尾部圆角
    upper = [(0.132, 0.030), (0.128, 0.040), (0.120, 0.042), (-0.172, 0.042),
             (-0.172, -0.004), (-0.100, -0.004), (-0.100, -0.006), (0.126, -0.006),
             (0.132, 0.000)]
    upper_p = Part("upper")
    upper_p.add(prism(upper, 0.050, axis="x", bevel=0.003, segs=2), "steel")
    # 抛壳窗（真开孔）：只在"上机匣"这一块单独的几何上做布尔，再并回主体。
    cut = Part("cut")
    cut.add(box((0.025, 0.022, -0.004), (0.012, 0.017, 0.062), bevel=0.001), "port")
    upper_p.cut(cut, min_vol=0.6)
    base.merge(upper_p)
    # 防尘盖（打开挂在下面）+ 挡壳板
    base.add(box((0.0275, 0.006, -0.004), (0.003, 0.020, 0.064), bevel=0.001,
                 rot=(0.0, 0.0, -18.0)), "steel")
    base.add(prism([(0.030, 0.014), (0.052, 0.018), (0.052, 0.030), (0.030, 0.034)],
                   0.010, axis="x", at=0.026, bevel=0.002), "steel")
    # 辅助推机柄
    base.add(lathe([(0.058, 0.0075), (0.092, 0.0075), (0.094, 0.0060), (0.104, 0.0060)],
                   segs=14, axis="z", origin=(0.0275, 0.024)), "steel")
    # 拉机柄（T 形）
    base.add(box((0.0, 0.037, 0.130), (0.050, 0.008, 0.016), bevel=0.002), "steel")
    base.add(box((-0.022, 0.037, 0.124), (0.012, 0.007, 0.012), bevel=0.0015), "steel_dark")

    # ---- 下机匣：弹匣井 + 扳机区 + 缓冲管座
    lower = [(0.136, 0.000), (0.136, -0.026), (0.112, -0.045), (0.084, -0.045),
             (0.0825, -0.063), (-0.0245, -0.063), (-0.0225, -0.045), (-0.122, -0.040),
             (-0.128, -0.006), (-0.100, -0.006), (-0.100, 0.000)]
    base.add(prism(lower, 0.046, axis="x", bevel=0.0025, segs=2), "steel")
    # 弹匣井口导角
    base.add(prism([(0.086, -0.058), (0.084, -0.066), (-0.026, -0.066), (-0.024, -0.058)],
                   0.050, axis="x", bevel=0.002), "steel")
    # 上下机匣接缝暗线
    for s in (-1.0, 1.0):
        base.add(box((s * 0.0235, -0.005, 0.000), (0.0012, 0.0018, 0.230), bevel=0.0), "port")
    # 左侧：快慢机、空仓挂机
    base.add(cyl((-0.0245, -0.010, 0.074), 0.0065, 0.006, axis="x", segs=14), "steel_dark")
    base.add(box((-0.0275, -0.016, 0.083), (0.004, 0.008, 0.022), bevel=0.0012,
                 rot=(-20.0, 0.0, 0.0)), "steel_dark")
    base.add(prism([(0.006, -0.004), (0.022, -0.004), (0.024, -0.022), (0.010, -0.026)],
                   0.005, axis="x", at=-0.0245, bevel=0.0012), "steel_dark")
    # 右侧：弹匣释放钮 + 围栏
    base.add(cyl((0.0245, -0.022, 0.022), 0.0058, 0.006, axis="x", segs=14), "steel_dark")
    base.add(box((0.0245, -0.022, 0.032), (0.005, 0.016, 0.004), bevel=0.001), "steel")
    # 前后销
    add_pin(base, (0.0, -0.018, 0.120), r=0.0038, h=0.050)
    add_pin(base, (0.0, -0.020, -0.108), r=0.0038, h=0.050)
    # 缓冲管座环
    base.add(lathe([(0.128, 0.0185), (0.146, 0.0185), (0.148, 0.0165), (0.152, 0.0165)],
                   segs=24, axis="z", origin=(0.0, 0.010)), "steel")
    # 缓冲管
    base.add(lathe([(0.140, 0.0150), (0.262, 0.0150), (0.264, 0.0135)], segs=24,
                   axis="z", origin=(0.0, 0.010)), "steel")
    base.add(tube((0.0, 0.010, 0.258), 0.0170, 0.0140, 0.010, axis="z", segs=24), "steel_dark")

    # ---- 扳机组 + 握把
    add_trigger_group(base, 0.013, 0.078, -0.045, -0.080)
    add_pistol_grip(base, (0.0, -0.086, 0.100), (0.036, 0.098, 0.046), 17.0,
                    mat="polymer", reach=0.012)

    # ---- 顶部导轨：机匣尾到护木前端一整条
    add_rail(base, 0.128, -0.362, RAIL_Y)

    # ---- 护木：M-LOK 自由浮置，先挖空再开槽，能从槽里看到枪管
    hg = Part("hg")
    hg.add(box((0.0, 0.01175, -0.255), (0.046, 0.0575, 0.200), bevel=0.009, segs=3), "polymer")
    cav = Part("cav")
    cav.add(cyl((0.0, 0.013, -0.255), 0.0185, 0.230, axis="z", segs=24, bevel=0.0), "port")
    hg.cut(cav)
    slots = Part("slots")
    for i in range(3):
        z = -0.200 - 0.050 * i
        for s in (-1.0, 1.0):
            slots.add(box((s * 0.022, 0.012, z), (0.014, 0.0075, 0.032), bevel=0.0015), "port")
        slots.add(box((0.0, -0.017, z), (0.0075, 0.014, 0.032), bevel=0.0015), "port")
        for s in (-1.0, 1.0):
            slots.add(cyl((s * 0.019, 0.031, z), 0.0042, 0.014, axis="x", segs=12,
                          bevel=0.0), "port")
    hg.cut(slots)
    base.merge(hg)
    # 护木前端收口环
    base.add(tube((0.0, 0.013, -0.356), 0.0215, 0.0115, 0.008, axis="z", segs=24), "steel")
    # 枪管螺母
    base.add(tube((0.0, 0.016, -0.166), 0.0215, 0.0120, 0.022, axis="z", segs=24), "steel")

    # ---- 枪管 + 导气箍 + 导气管
    barrel = [(-0.150, 0.0125), (-0.200, 0.0125), (-0.204, 0.0098), (-0.425, 0.0098),
              (-0.428, 0.0090), (-0.530, 0.0090), (-0.532, 0.0080), (MUZZLE_Z, 0.0080),
              (MUZZLE_Z, 0.0040), (MUZZLE_Z + 0.030, 0.0040)]
    base.add(lathe(barrel, segs=24, axis="z", origin=(0.0, BY), cap_end=False), "steel")
    base.add(prism([(-0.012, -0.014), (0.012, -0.014), (0.012, 0.006), (0.006, 0.016),
                    (-0.006, 0.016), (-0.012, 0.006)], 0.034, axis="z", at=-0.440,
                   bevel=0.0015), "steel")
    base.add(cyl((0.0, 0.034, -0.300), 0.0032, 0.270, axis="z", segs=10, bevel=0.0), "steel_dark")

    # ---- 背带环
    base.add(tube((-0.026, -0.004, -0.330), 0.0075, 0.0045, 0.003, axis="x", segs=14), "steel")
    parts.append(base)

    # ---- 弹匣（STANAG 系）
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
    mag_drum(m, mag_top, 0.043, 0.046, tower_h=0.050, tower_d=0.052, axis="z")
    parts.append(m)
    m = Part("Mag_drum_60")
    mag_drum(m, mag_top, 0.060, 0.056, tower_h=0.056, tower_d=0.056, axis="z")
    parts.append(m)

    # ---- 枪口装置
    muzzles = build_muzzle_variants(MUZZLE_Z, BY)
    for key, (p, tip) in muzzles.items():
        parts.append(p)
        anchors.append(Anchor("MuzzleTip_" + key, (0.0, BY, tip)))

    # ---- 枪托（都套在缓冲管上）
    def stock_body(name, prof, width, mat="polymer", pad=True, hole=None, cheek=None):
        p = Part("Stock_" + name)
        p.add(prism(prof, width, axis="x", bevel=0.004, segs=2), mat)
        if hole is not None:
            c = Part("cut")
            c.add(prism(hole, width + 0.02, axis="x", bevel=0.0), "port")
            p.cut(c)
        if cheek is not None:
            p.add(box(cheek[0], cheek[1], bevel=0.003), mat)
        if pad:
            z_max = max(z for (z, _) in prof)
            y_lo = min(y for (_, y) in prof)
            y_hi = max(y for (_, y) in prof)
            p.add(box((0.0, (y_lo + y_hi) * 0.5, z_max + 0.004),
                      (width + 0.004, y_hi - y_lo + 0.004, 0.016), bevel=0.004), "rubber")
        # 卡在缓冲管上的套环
        p.add(tube((0.0, 0.010, 0.218), 0.0200, 0.0148, 0.030, axis="z", segs=24), mat)
        return p

    parts.append(stock_body(
        "standard",
        [(0.205, 0.048), (0.332, 0.052), (0.338, 0.004), (0.334, -0.040), (0.300, -0.040),
         (0.250, -0.014), (0.205, -0.010)],
        0.042, hole=[(0.262, 0.026), (0.320, 0.026), (0.320, -0.018), (0.292, -0.018)]))
    parts.append(stock_body(
        "light",
        [(0.205, 0.046), (0.330, 0.050), (0.336, 0.004), (0.332, -0.036), (0.306, -0.036),
         (0.262, -0.008), (0.205, -0.006)],
        0.036, hole=[(0.236, 0.030), (0.318, 0.034), (0.318, -0.020), (0.280, -0.020),
                     (0.236, 0.002)]))
    parts.append(stock_body(
        "heavy",
        [(0.205, 0.050), (0.334, 0.054), (0.340, 0.006), (0.336, -0.050), (0.290, -0.050),
         (0.262, -0.022), (0.205, -0.018)],
        0.046, hole=None, cheek=((0.0, 0.046, 0.268), (0.036, 0.018, 0.120))))
    parts.append(stock_body(
        "stock_carbon",
        [(0.205, 0.044), (0.330, 0.048), (0.336, 0.004), (0.332, -0.034), (0.310, -0.034),
         (0.268, -0.006), (0.205, -0.004)],
        0.032, mat="carbon",
        hole=[(0.232, 0.032), (0.322, 0.036), (0.322, -0.022), (0.276, -0.022),
              (0.232, 0.004)]))
    parts.append(stock_body(
        "stock_precision",
        [(0.205, 0.046), (0.334, 0.050), (0.340, 0.006), (0.336, -0.056), (0.300, -0.056),
         (0.272, -0.030), (0.205, -0.020)],
        0.044, cheek=((0.0, 0.058, 0.262), (0.034, 0.022, 0.110))))
    parts.append(stock_body(
        "stock_sniper",
        [(0.205, 0.050), (0.336, 0.054), (0.342, 0.006), (0.338, -0.066), (0.296, -0.066),
         (0.270, -0.040), (0.205, -0.024)],
        0.048, cheek=((0.0, 0.060, 0.266), (0.036, 0.024, 0.120))))

    # ---- 前握把
    for key, p in build_grip_variants(-0.285, -0.018).items():
        parts.append(p)

    anchors.append(Anchor("Anchor_Muzzle", (0.0, BY, MUZZLE_Z - 0.008)))
    anchors.append(Anchor("Anchor_GripRear", (0.0, -0.09, 0.10)))
    anchors.append(Anchor("Anchor_GripFront", (0.0, -0.04, -0.26)))
    anchors.append(Anchor("Anchor_Optic", (0.0, RAIL_Y + 0.0072, -0.05)))
    return parts, anchors



# ================================================================ 通用：固定枪托变体
def fixed_stock_variants(z0, prof_std, width, mat, plate_mat="steel_dark"):
    """固定托枪（AK 等）的枪托变体。prof_std 是标准托的侧视轮廓。"""
    out = {}
    z_max = max(z for (z, _) in prof_std)
    y_lo = min(y for (_, y) in prof_std)
    y_hi = max(y for (_, y) in prof_std)

    def plate(p, w, pad_mat):
        p.add(box((0.0, (y_lo + y_hi) * 0.5, z_max + 0.005),
                  (w + 0.004, y_hi - y_lo + 0.004, 0.014), bevel=0.003), pad_mat)

    p = Part("Stock_standard")
    p.add(prism(prof_std, width, axis="x", bevel=0.005, segs=2), mat)
    plate(p, width, "steel_dark")
    out["standard"] = p

    # 骨架托：两根钢杆 + 托板
    def skeleton(name, rod_mat, w):
        q = Part("Stock_" + name)
        for s in (-1.0, 1.0):
            q.add(box((s * 0.011, (y_lo + y_hi) * 0.5 + 0.012, (z0 + z_max) * 0.5),
                      (0.006, 0.012, z_max - z0), bevel=0.0015), rod_mat)
        q.add(box((0.0, (y_lo + y_hi) * 0.5, z_max - 0.004), (w, y_hi - y_lo, 0.012),
                  bevel=0.003), rod_mat)
        plate(q, w, "rubber")
        return q

    out["light"] = skeleton("light", "steel", 0.036)
    out["stock_carbon"] = skeleton("stock_carbon", "carbon", 0.034)

    p = Part("Stock_heavy")
    p.add(prism(prof_std, width + 0.006, axis="x", bevel=0.006, segs=2), "polymer")
    p.add(box((0.0, y_hi + 0.004, (z0 + z_max) * 0.5), (width * 0.8, 0.012, (z_max - z0) * 0.6),
              bevel=0.003), "polymer")
    plate(p, width + 0.006, "rubber")
    out["heavy"] = p

    p = Part("Stock_stock_precision")
    p.add(prism(prof_std, width + 0.002, axis="x", bevel=0.005, segs=2), "polymer")
    p.add(box((0.0, y_hi + 0.012, (z0 + z_max) * 0.5 - 0.01), (width * 0.75, 0.024,
              (z_max - z0) * 0.55), bevel=0.004), "polymer")
    plate(p, width + 0.002, "rubber")
    out["stock_precision"] = p

    p = Part("Stock_stock_sniper")
    p.add(prism(prof_std, width + 0.008, axis="x", bevel=0.006, segs=2), "polymer")
    p.add(box((0.0, y_hi + 0.014, (z0 + z_max) * 0.5 - 0.01), (width * 0.8, 0.028,
              (z_max - z0) * 0.6), bevel=0.004), "polymer")
    p.add(box((0.0, y_lo - 0.006, z_max - 0.03), (width * 0.7, 0.016, 0.05), bevel=0.003),
          "steel_dark")
    plate(p, width + 0.008, "rubber")
    out["stock_sniper"] = p
    return out


# ================================================================ AKM
def build_akm():
    parts = []
    anchors = []
    BY = 0.016
    RAIL_Y = 0.052
    MUZZLE_Z = -0.540

    base = Part("Base")
    # 冲压机匣
    recv = Part("recv")
    recv.add(prism([(0.160, 0.036), (-0.160, 0.036), (-0.160, -0.025), (0.160, -0.025)],
                   0.048, axis="x", bevel=0.0025, segs=2), "steel")
    # 防尘盖：拱形截面 + 三道加强筋
    cover = [(-0.022, 0.035), (0.022, 0.035), (0.021, 0.045), (0.012, 0.050),
             (-0.012, 0.050), (-0.021, 0.045)]
    base.add(prism(cover, 0.280, axis="z", at=0.010, bevel=0.0015, segs=2), "steel")
    for i in range(3):
        base.add(box((0.0, 0.0505, -0.070 + 0.060 * i), (0.030, 0.0022, 0.006), bevel=0.0006),
                "steel")
    # 弹匣井
    base.add(prism([(-0.030, -0.015), (0.086, -0.015), (0.086, -0.046), (-0.030, -0.046)],
                   0.046, axis="x", bevel=0.002), "steel")
    # 铆钉
    for z in (-0.120, -0.060, 0.050, 0.120):
        for s in (-1.0, 1.0):
            add_screw(base, (s * 0.0245, 0.010, z), axis="x", r=0.003, h=0.002)
    # 右侧：长条快慢机 + 拉机柄
    base.add(box((0.0255, 0.004, 0.055), (0.005, 0.014, 0.120), bevel=0.001), "steel_dark")
    base.add(cyl((0.030, 0.030, 0.010), 0.005, 0.020, axis="x", segs=12), "steel_dark")
    base.add(box((0.042, 0.030, 0.010), (0.010, 0.010, 0.012), bevel=0.0015), "steel_dark")
    # 抛壳窗
    cut = Part("cut")
    cut.add(box((0.024, 0.022, 0.000), (0.010, 0.014, 0.050), bevel=0.001), "port")
    recv.cut(cut, min_vol=0.6)
    base.merge(recv)
    # 扳机组 + 握把
    add_trigger_group(base, 0.012, 0.082, -0.045, -0.082)
    add_pistol_grip(base, (0.0, -0.088, 0.115), (0.034, 0.094, 0.046), 20.0, mat="wood",
                    reach=0.032)
    # 导轨（装瞄具用，落在防尘盖上）
    add_rail(base, 0.100, -0.180, RAIL_Y)
    # 上护木（包住导气管）+ 下护木
    base.add(prism([(-0.021, 0.016), (0.021, 0.016), (0.020, 0.044), (0.011, 0.052),
                    (-0.011, 0.052), (-0.020, 0.044)], 0.230, axis="z", at=-0.265,
                   bevel=0.002), "wood")
    base.add(prism([(-0.022, -0.024), (0.022, -0.024), (0.022, 0.013), (-0.022, 0.013)],
                   0.220, axis="z", at=-0.265, bevel=0.004, segs=3), "wood")
    for i in range(3):
        for s in (-1.0, 1.0):
            base.add(box((s * 0.0226, 0.030, -0.210 - 0.045 * i), (0.0016, 0.010, 0.026),
                         bevel=0.0), "port")
    # 护木前后箍
    base.add(box((0.0, -0.004, -0.378), (0.047, 0.044, 0.010), bevel=0.002), "steel")
    base.add(box((0.0, -0.004, -0.158), (0.047, 0.044, 0.010), bevel=0.002), "steel")
    # 导气管 + 导气箍
    base.add(cyl((0.0, 0.042, -0.290), 0.0075, 0.240, axis="z", segs=16), "steel")
    base.add(prism([(-0.014, -0.012), (0.014, -0.012), (0.014, 0.036), (0.008, 0.049),
                    (-0.008, 0.049), (-0.014, 0.036)], 0.034, axis="z", at=-0.420,
                   bevel=0.002), "steel")
    # 枪管
    barrel = [(-0.150, 0.0115), (-0.380, 0.0115), (-0.384, 0.0100), (MUZZLE_Z, 0.0100),
              (MUZZLE_Z, 0.0045), (MUZZLE_Z + 0.030, 0.0045)]
    base.add(lathe(barrel, segs=24, axis="z", origin=(0.0, BY), cap_end=False), "steel")
    # 背带环
    base.add(tube((0.0, 0.000, -0.360), 0.0075, 0.0045, 0.003, axis="x", segs=14), "steel")
    parts.append(base)

    # 弹匣：弯匣
    mag_top = (0.0, -0.120 + 0.075 + 0.016, 0.012)
    for name, h, ribs, mat in (("standard", 0.150, 4, "steel"), ("quick", 0.105, 2, "steel"),
                               ("extended", 0.185, 5, "steel")):
        m = Part("Mag_" + name)
        mag_stick(m, mag_top, (0.038, h, 0.064), 8.0, curve=14.0, mat=mat, ribs=ribs)
        parts.append(m)
    for name, radius, width in (("drum_45", 0.045, 0.048), ("drum_60", 0.060, 0.058)):
        m = Part("Mag_" + name)
        mag_drum(m, mag_top, radius, width, tower_h=0.050, tower_d=0.056, mat="steel",
                 axis="z")
        parts.append(m)

    for key, (p, tip) in build_muzzle_variants(MUZZLE_Z, BY, barrel_r=0.0100,
                                              none_style="slant").items():
        parts.append(p)
        anchors.append(Anchor("MuzzleTip_" + key, (0.0, BY, tip)))

    ak_stock = [(0.156, 0.036), (0.156, -0.024), (0.230, -0.030), (0.345, -0.050),
                (0.368, -0.050), (0.368, 0.030), (0.330, 0.040), (0.200, 0.038)]
    for key, p in fixed_stock_variants(0.158, ak_stock, 0.040, "wood").items():
        parts.append(p)

    for key, p in build_grip_variants(-0.265, -0.024).items():
        parts.append(p)

    anchors.append(Anchor("Anchor_Muzzle", (0.0, BY, MUZZLE_Z - 0.028)))
    anchors.append(Anchor("Anchor_GripRear", (0.0, -0.09, 0.10)))
    anchors.append(Anchor("Anchor_GripFront", (0.0, -0.04, -0.26)))
    anchors.append(Anchor("Anchor_Optic", (0.0, RAIL_Y + 0.0072, -0.05)))
    return parts, anchors


# ================================================================ MP5A3
def build_smg():
    parts = []
    anchors = []
    BY = 0.016
    RAIL_Y = 0.046
    MUZZLE_Z = -0.330

    base = Part("Base")
    # 上机匣：管状带肩
    upper_p = Part("upper")
    upper_p.add(prism([(-0.022, 0.004), (0.022, 0.004), (0.024, 0.030), (0.018, 0.045),
                       (-0.018, 0.045), (-0.024, 0.030)], 0.250, axis="z", at=-0.005,
                      bevel=0.002), "steel")
    # 下机匣（聚合物）
    base.add(prism([(0.120, -0.006), (0.120, -0.030), (0.100, -0.045), (-0.020, -0.045),
                    (-0.060, -0.030), (-0.130, -0.020), (-0.130, -0.006)], 0.042, axis="x",
                   bevel=0.003), "polymer")
    # 弹匣井
    base.add(prism([(-0.022, -0.040), (0.062, -0.040), (0.060, -0.062), (-0.020, -0.062)],
                   0.040, axis="x", bevel=0.002), "polymer")
    # 拉机柄套管（MP5 的标志）
    base.add(tube((-0.020, 0.032, -0.100), 0.0095, 0.0060, 0.150, axis="z", segs=16), "steel")
    base.add(cyl((-0.026, 0.036, -0.178), 0.0065, 0.024, axis="z", segs=12), "steel_dark")
    base.add(box((-0.034, 0.036, -0.186), (0.014, 0.012, 0.014), bevel=0.002), "steel_dark")
    # 抛壳窗
    cut = Part("cut")
    cut.add(box((0.0235, 0.022, 0.000), (0.008, 0.014, 0.042), bevel=0.001), "port")
    upper_p.cut(cut, min_vol=0.6)
    base.merge(upper_p)
    # 快慢机
    base.add(cyl((-0.0225, -0.008, 0.055), 0.006, 0.006, axis="x", segs=12), "steel_dark")
    base.add(box((-0.0255, -0.014, 0.062), (0.004, 0.008, 0.018), bevel=0.001,
                 rot=(-20.0, 0.0, 0.0)), "steel_dark")
    # 扳机组 + 握把
    add_trigger_group(base, -0.005, 0.062, -0.046, -0.078)
    add_pistol_grip(base, (0.0, -0.082, 0.075), (0.032, 0.092, 0.042), 14.0, mat="polymer",
                    reach=0.012)
    add_rail(base, 0.100, -0.100, RAIL_Y)
    # 护木（聚合物，带散热槽）
    hg = Part("hg")
    hg.add(prism([(-0.021, -0.024), (0.021, -0.024), (0.023, 0.010), (0.019, 0.030),
                  (-0.019, 0.030), (-0.023, 0.010)], 0.160, axis="z", at=-0.190,
                 bevel=0.003), "polymer")
    slots = Part("slots")
    for i in range(3):
        for s in (-1.0, 1.0):
            slots.add(box((s * 0.0225, 0.004, -0.165 - 0.035 * i), (0.006, 0.012, 0.022),
                          bevel=0.001), "port")
    hg.cut(slots)
    base.merge(hg)
    # 枪管 + 三爪枪口
    barrel = [(-0.130, 0.0085), (-0.300, 0.0085), (MUZZLE_Z, 0.0085), (MUZZLE_Z, 0.0045),
              (MUZZLE_Z + 0.020, 0.0045)]
    base.add(lathe(barrel, segs=20, axis="z", origin=(0.0, BY), cap_end=False), "steel")
    for i in range(3):
        a = math.radians(120.0 * i + 60.0)
        base.add(box((0.0082 * math.cos(a), BY + 0.0082 * math.sin(a), MUZZLE_Z + 0.006),
                     (0.0040, 0.0040, 0.010), bevel=0.0008,
                     rot=(0.0, 0.0, math.degrees(a))), "steel")
    # 枪托座
    base.add(prism([(-0.021, -0.012), (0.021, -0.012), (0.021, 0.040), (-0.021, 0.040)],
                   0.040, axis="z", at=0.128, bevel=0.003), "steel")
    base.add(tube((0.0, 0.016, -0.180), 0.0085, 0.0050, 0.003, axis="x", segs=12), "steel")
    parts.append(base)

    # 弹匣：9mm 弯匣
    mag_top = (0.0, -0.1375 + 0.0775 + 0.016, 0.018)
    for name, h, mat in (("standard", 0.150, "steel"), ("quick", 0.100, "steel"),
                         ("extended", 0.190, "steel")):
        m = Part("Mag_" + name)
        mag_stick(m, mag_top, (0.026, h, 0.046), 4.0, curve=10.0, mat=mat, ribs=2)
        parts.append(m)
    for name, radius, width in (("drum_45", 0.042, 0.044), ("drum_60", 0.056, 0.052)):
        m = Part("Mag_" + name)
        mag_drum(m, mag_top, radius, width, tower_h=0.050, tower_d=0.046, mat="steel",
                 axis="z")
        parts.append(m)

    for key, (p, tip) in build_muzzle_variants(MUZZLE_Z, BY, barrel_r=0.0085).items():
        parts.append(p)
        anchors.append(Anchor("MuzzleTip_" + key, (0.0, BY, tip)))

    # 枪托：伸缩托变体
    def mp5_stock(name, rods, w, mat="steel", cheek=False):
        p = Part("Stock_" + name)
        if rods == 2:
            for s in (-1.0, 1.0):
                p.add(box((s * 0.012, 0.016, 0.199), (0.006, 0.010, 0.118), bevel=0.0015), mat)
        elif rods == 1:
            p.add(box((0.0, 0.016, 0.199), (0.012, 0.014, 0.118), bevel=0.002), mat)
        else:
            p.add(prism([(0.146, 0.040), (0.256, 0.044), (0.262, 0.010), (0.256, -0.016),
                         (0.146, -0.010)], w, axis="x", bevel=0.004), "polymer")
        p.add(box((0.0, 0.016, 0.262), (w, 0.070, 0.014), bevel=0.003), mat)
        if cheek:
            p.add(box((0.0, 0.052, 0.215), (w * 0.8, 0.016, 0.085), bevel=0.004), "polymer")
        p.add(box((0.0, 0.016, 0.268), (w + 0.006, 0.076, 0.016), bevel=0.003), "rubber")
        return p

    parts.append(mp5_stock("standard", 2, 0.040))
    parts.append(mp5_stock("light", 1, 0.034))
    parts.append(mp5_stock("heavy", 0, 0.042))
    parts.append(mp5_stock("stock_carbon", 1, 0.034, mat="carbon"))
    parts.append(mp5_stock("stock_precision", 0, 0.042, cheek=True))
    parts.append(mp5_stock("stock_sniper", 0, 0.046, cheek=True))

    for key, p in build_grip_variants(-0.200, -0.024).items():
        parts.append(p)

    anchors.append(Anchor("Anchor_Muzzle", (0.0, BY, MUZZLE_Z - 0.012)))
    anchors.append(Anchor("Anchor_GripRear", (0.0, -0.085, 0.075)))
    anchors.append(Anchor("Anchor_GripFront", (0.0, -0.04, -0.19)))
    anchors.append(Anchor("Anchor_Optic", (0.0, RAIL_Y + 0.0072, -0.05)))
    return parts, anchors


# ================================================================ M9
def build_pistol():
    parts = []
    anchors = []
    BY = 0.026
    MUZZLE_Z = -0.121    # 套筒前端 -0.115，枪管只探出 6mm（旧模型外露 57mm，像螺纹管）

    base = Part("Base")
    # 套筒
    slide = Part("slide")
    slide.add(prism([(0.075, 0.047), (-0.115, 0.047), (-0.115, 0.014), (0.075, 0.014)],
                    0.030, axis="x", bevel=0.0025, segs=2), "steel")
    # 套筒后段防滑纹
    for s in (-1.0, 1.0):
        for i in range(5):
            base.add(box((s * 0.0152, 0.030, 0.052 - 0.007 * i), (0.0012, 0.026, 0.003),
                         bevel=0.0), "port")
    # 抛壳窗
    cut = Part("cut")
    cut.add(box((0.0152, 0.038, -0.010), (0.006, 0.012, 0.035), bevel=0.001), "port")
    slide.cut(cut, min_vol=0.6)
    base.merge(slide)
    # 套筒座
    base.add(prism([(0.080, -0.015), (0.080, 0.014), (-0.113, 0.014), (-0.113, 0.004),
                    (-0.060, -0.015)], 0.026, axis="x", bevel=0.002), "polymer")
    # 护尾 + 击锤
    base.add(prism([(0.067, 0.014), (0.097, 0.022), (0.097, 0.000), (0.080, -0.015),
                    (0.067, -0.015)], 0.0266, axis="x", bevel=0.003), "polymer")
    base.add(box((0.0, 0.033, 0.090), (0.008, 0.014, 0.010), bevel=0.001,
                 rot=(-25.0, 0.0, 0.0)), "steel_dark")
    # 枪管
    barrel = [(-0.0975, 0.0075), (MUZZLE_Z, 0.0075), (MUZZLE_Z, 0.0045),
              (MUZZLE_Z + 0.020, 0.0045)]
    base.add(lathe(barrel, segs=18, axis="z", origin=(0.0, BY), cap_end=False), "steel")
    # 空仓挂机 / 分解杆
    base.add(box((-0.0140, 0.020, 0.030), (0.002, 0.008, 0.020), bevel=0.0008), "steel_dark")
    base.add(box((-0.0140, 0.006, 0.050), (0.002, 0.008, 0.016), bevel=0.0008), "steel_dark")
    # 扳机组 + 握把
    add_trigger_group(base, -0.030, 0.036, -0.015, -0.060)
    add_pistol_grip(base, (0.0, -0.062, 0.056), (0.028, 0.098, 0.044), 12.0, mat="polymer",
                    reach=0.010, cap_mat="steel_dark")
    parts.append(base)

    # 弹匣：插在握把里，换弹时要整只抽出来，所以做全长的匣身
    mag_top = (0.0, -0.014, 0.046)
    for name, h, plate in (("standard", 0.100, 0.006), ("quick", 0.100, 0.016),
                           ("extended", 0.118, 0.010)):
        m = Part("Mag_" + name)
        # 握把底朝后，弹匣要跟着朝后倾：mag_stick 的 angle 是底部朝前，所以取负。
        mag_stick(m, mag_top, (0.020, h, 0.032), -12.0, curve=0.0, mat="steel", insert=0.004)
        m.add(box((0.0, -0.014 - h * math.cos(math.radians(12.0)) - plate * 0.5,
                   0.046 + h * math.sin(math.radians(12.0))),
                  (0.026, plate, 0.040), bevel=0.002, rot=(-12.0, 0.0, 0.0)), "polymer")
        parts.append(m)

    anchors.append(Anchor("Anchor_Muzzle", (0.0, BY, MUZZLE_Z)))
    anchors.append(Anchor("Anchor_GripRear", (0.0, -0.075, 0.055)))
    anchors.append(Anchor("Anchor_GripFront", (0.0, -0.035, -0.09)))
    anchors.append(Anchor("Anchor_Optic", (0.0, 0.047, -0.02)))
    return parts, anchors


# ================================================================ 导出
BUILDERS = {
    "ar15": build_ar15,
    "akm": build_akm,
    "smg": build_smg,
    "pistol": build_pistol,
}

GODOT_TO_BLENDER = Matrix(((1.0, 0.0, 0.0, 0.0), (0.0, 0.0, -1.0, 0.0),
                           (0.0, 1.0, 0.0, 0.0), (0.0, 0.0, 0.0, 1.0)))


_ACCESSORY_PREFIXES = ("Mag_", "Muzzle_", "Stock_", "Grip_")


def _simplify_accessories_for_budget(angle):
    """导出超预算时，仅对可替换配件做角度限定的平面融并，不动 Base 轮廓。"""
    changed = 0
    for ob in [o for o in bpy.context.scene.objects
               if o.type == "MESH" and o.name != "Base" and o.name.startswith(_ACCESSORY_PREFIXES)]:
        bpy.ops.object.select_all(action="DESELECT")
        ob.select_set(True)
        bpy.context.view_layer.objects.active = ob
        bpy.ops.object.mode_set(mode="EDIT")
        bpy.ops.mesh.select_all(action="SELECT")
        bpy.ops.mesh.dissolve_limited(angle_limit=math.radians(angle), use_dissolve_boundaries=False,
                                      delimit={"SHARP", "MATERIAL"})
        bpy.ops.mesh.quads_convert_to_tris(quad_method="BEAUTY", ngon_method="BEAUTY")
        bpy.ops.object.mode_set(mode="OBJECT")
        changed += 1
    return changed


def _scene_triangle_total():
    return sum(sum(max(0, len(poly.vertices) - 2) for poly in o.data.polygons)
               for o in bpy.context.scene.objects if o.type == "MESH")


def export_parts(tag, parts, anchors, path):
    total = 0
    for p in parts:
        p.flush()
        p.obj.data.transform(GODOT_TO_BLENDER)
        p.obj.data.update()
        total += p.tris()
        hist = {}
        for f in p.bm.faces:
            hist[f.material_index] = hist.get(f.material_index, 0) + 1
        print("PART %s/%s tris=%d mats=%s faces=%s" % (tag, p.name, p.tris(), p.mat_names, hist))
    for a in anchors:
        a.obj.location = GODOT_TO_BLENDER @ a.pos
    bpy.ops.export_scene.gltf(filepath=path, export_format="GLB", export_yup=True,
                              export_apply=True, export_materials="EXPORT")
    # ---- 导出后收尾（gen_all 重建也会自动执行，不改节点/材质/锚点契约）----
    # 少数旧基元或凹轮廓倒角三角化后会产生重合顶点的零面积面；先用纯 Python
    # 索引清理，避免为几片坏面让所有健康网格都经历 Blender 往返。
    tools_dir = os.path.join(PROJ_DIR, "tools")
    if tools_dir not in sys.path:
        sys.path.insert(0, tools_dir)
    import clean_glb_indices as _clean
    import check_glb as _glbcheck
    removed, _before, _after, _changes = _clean.clean_glb(path, apply=True)
    if removed:
        print("CLEANED %s removed_degenerate_tris=%d" % (tag, removed))
    report = _glbcheck.analyze_glb(path, kind="weapon")
    # 只有清理后仍超过 30000 面的枪才做第二轮：只融并非 Base 配件（12° 起，
    # 必要时追加 4°），写完再清一次末次导出残留的退化面。
    if report.metrics["tris"] > 30000:
        notes = []
        for angle in (12.0, 4.0, 4.0):
            n = _simplify_accessories_for_budget(angle)
            now = _scene_triangle_total()
            notes.append("dissolve %.1f x%d -> %d" % (angle, n, now))
            if now <= 29800:
                break
        tmp = path + ".opt.tmp.glb"
        bpy.ops.export_scene.gltf(filepath=tmp, export_format="GLB", export_yup=True,
                                  export_apply=True, export_materials="EXPORT")
        os.replace(tmp, path)
        removed2, _before, _after, _changes = _clean.clean_glb(path, apply=True)
        report = _glbcheck.analyze_glb(path, kind="weapon")
        print("OPTIMIZED %s raw=%d final=%d removed=%d | %s" % (
            tag, report.metrics["tris"] + removed2, report.metrics["tris"], removed2, "; ".join(notes)))
    print("EXPORTED %s -> %s (tris=%d, parts=%d)" % (tag, path, report.metrics["tris"], len(parts)))


def export_weapon(wid):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    _MATS.clear()
    parts, anchors = BUILDERS[wid]()
    skin = SPECIAL_SKINS.get(wid)
    if skin:
        paint_attachments(parts, skin)
    export_parts(wid, parts, anchors, os.path.join(OUT_DIR, wid + ".glb"))


def export_drum_debug():
    """弹鼓朝向对照，只给 dev/wpn_drum.tscn 取证用，不进正式 GLB。

    同一把 M4A1 + 同样尺寸的鼓身，四种摆法各建一个节点：
        MagDbg_a  轴朝左右 —— 侧面看是大圆盘
        MagDbg_b  轴朝前后 —— 从枪口方向看是圆盘
        MagDbg_c  轴朝上下 —— 平躺的扁鼓
        MagDbg_d  左右并排的双联鼓
    """
    bpy.ops.wm.read_factory_settings(use_empty=True)
    _MATS.clear()
    parts, anchors = build_ar15()
    top = (0.0, -0.1545 + 0.0925 + 0.016, 0.032)
    for key, axis in (("a", "x"), ("b", "z"), ("c", "y")):
        m = Part("MagDbg_" + key)
        mag_drum(m, top, 0.060, 0.056, tower_h=0.056, tower_d=0.056, axis=axis)
        parts.append(m)
    m = Part("MagDbg_d")
    mag_drum_twin(m, top, 0.045, 0.040, tower_h=0.056, tower_d=0.056)
    parts.append(m)
    export_parts("drum_dbg", parts, anchors, os.path.join(PROJ_DIR, "dev", "drum_dbg.glb"))


def main():
    argv = sys.argv
    ids = argv[argv.index("--") + 1:] if "--" in argv else list(BUILDERS.keys())
    if "--drum-debug" in ids:
        export_drum_debug()
        return
    for wid in ids:
        if wid not in BUILDERS:
            print("UNKNOWN WEAPON", wid)
            continue
        export_weapon(wid)


if __name__ == "__main__":
    main()

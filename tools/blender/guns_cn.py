"""95 式无托枪族 / 191 式枪族的 GLB 建模（重做版）：qbz95 / qjb95 / qbz191 / qbz192 / qbu191。

坐标、节点契约、材质名沿用 tools/blender/gen_weapons.py：
  · Godot 坐标（x 右、y 上、z 朝后，枪口朝 -z，单位米）
  · 节点名契约：
        Base                                          固定件
        Mag_<id> / Muzzle_<id> / Stock_<id> / Grip_<id> 每个配件一个独立节点
        Anchor_Muzzle / Anchor_GripRear / Anchor_GripFront / Anchor_Optic  空物体
        MuzzleTip_<id>                                每个枪口装置一个出弹口标记
  · 材质只写名字：steel / steel_dark / polymer / rubber / brass / port / carbon / accent
  · 开孔一律"这块几何先单独建成一个 Part，在它上面 cut()，再 merge 回主体"。
    绝不对已经拼了十几块的 Base 做布尔 —— 那样会把整块几何删掉、把材质压成一种。

【这版和上一版的差别 —— 面数是重新分配的，不是简单加面】
  单枪三角面上限 30000，基线五把枪已经 25k~29k，只差一点点就超。所以：
    · 导轨：库函数 add_rail 每颗齿带倒角 44 面，一条 0.32m 的导轨要 1368 面，
      光导轨就吃掉一把枪 5% 的上限。改成不倒角的方齿（12 面/颗），同样的齿
      只要 ~350 面，省下 1000 面给机匣。齿顶高度不变（y + 0.0072）。
    · 枪口装置 / 弹匣 / 前握把：全部改成省面版（小圆角、少倒角段、用几何
      直接成型而不是布尔开孔），三样合计省下 3000~4000 面。
    · 省下的面全部花在看得到的地方：机匣侧面轮廓点从 12 个加到 17~22 个、
      大倒角、真开孔（抛壳窗 / 弹匣井 / 护木散热槽 / 握把指槽）、铆钉列、
      铭牌、导气箍、快慢机、拉机柄、防尘盖。
  关键尺寸（导轨高度、枪管轴高、枪口 z、弹匣井位置、四个 Anchor、每个
  MuzzleTip）一律照基线不动 —— Godot 侧靠这些数做瞄具与双手 IK 对齐。

单独导出（gen_all.py 不登记本模块）：
    blender.exe --background --python tools/blender/guns_cn.py -- qbz95
    blender.exe --background --python tools/blender/guns_cn.py -- qbz95 qjb95 qbz191 qbz192 qbu191
"""

import math
import os
import sys

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

import bmesh
import bpy
from mathutils import Vector

from gen_weapons import (Anchor, Part, box, cyl, lathe, place, prism,
                         rounded_rect, tube)


# ================================================================ 省面小工具
def _dispose(part):
    """把不用的 Part 从场景里彻底删掉（否则会被 glTF 导出成多余节点）。"""
    part.bm.free()
    bpy.data.objects.remove(part.obj, do_unlink=True)


def _rail_cn(part, z0, z1, y, mat="steel", step=0.0105, tooth=0.0055):
    """皮卡汀尼导轨（省面版）：燕尾底座 + 方齿。

    库函数 add_rail 的每颗齿都带倒角（44 面/颗），一条 0.32m 的导轨要 1368
    面。齿改成不倒角的方块（12 面/颗），同样的齿只要 ~350 面。
    齿顶仍在 y + 0.0072 —— Anchor_Optic 就钉在这个高度上，一毫米都不能动。
    """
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
        part.add(box((0.0, y + 0.0059, start + step * i), (0.0212, 0.0026, tooth),
                     bevel=0.0), mat)


def _rivet(part, pos, axis="x", r=0.0026, h=0.002, mat="steel_dark"):
    """铆钉 / 螺钉头：六边形，比库函数的 10 边圆柱省三分之一。"""
    part.add(cyl(pos, r, h, axis=axis, segs=6, bevel=0.0), mat)


def _rail_under_cn(part, z0, z1, y_bot, mat="steel_dark", step=0.0105, tooth=0.0055):
    """底置短皮卡汀尼导轨：与 _rail_cn 镜像，给前握把 / 两脚架提供可见安装座。"""
    z_lo, z_hi = min(z0, z1), max(z0, z1)
    length = z_hi - z_lo
    if length <= 0.008:
        return
    prof = [(-0.0078, 0.006), (0.0078, 0.006), (0.0078, -0.0004), (0.0106, -0.0030),
            (0.0106, -0.0046), (-0.0106, -0.0046), (-0.0106, -0.0030), (-0.0078, -0.0004)]
    part.add(prism([(x, y_bot + dy) for (x, dy) in prof], length, axis="z",
                   at=(z_lo + z_hi) * 0.5, bevel=0.0), mat)
    count = int((length - 0.012) / step)
    if count <= 0:
        return
    start = z_lo + (length - step * (count - 1)) * 0.5
    for i in range(count):
        part.add(box((0.0, y_bot - 0.0059, start + step * i), (0.0212, 0.0026, tooth),
                     bevel=0.0), mat)


def _poly_y_range(prof, z):
    """侧面多边形轮廓在给定 z 处的 y 上下界（用于把加强筋夹在轮廓里面）。"""
    ys = []
    n = len(prof)
    for i in range(n):
        z0, y0 = prof[i]
        z1, y1 = prof[(i + 1) % n]
        if abs(z1 - z0) < 1e-9:
            continue
        if (z0 - z) * (z1 - z) <= 0.0:
            t = (z - z0) / (z1 - z0)
            ys.append(y0 + (y1 - y0) * t)
    if not ys:
        return None
    return min(ys), max(ys)


def _pin_cn(part, pos, axis="x", r=0.0034, h=0.054, mat="steel_dark"):
    """机匣销：八边。"""
    part.add(cyl(pos, r, h, axis=axis, segs=8, bevel=0.0004), mat)


def _seam(part, x, y, z0, z1, mat="port", t=0.0014, h=0.0018):
    """纵向板缝暗线：贴在表面上的一条薄片，12 面，比布尔开槽便宜太多。"""
    part.add(box((x, y, (z0 + z1) * 0.5), (t, h, abs(z1 - z0)), bevel=0.0), mat)


def _seam_z(part, z, x, y0, y1, mat="port", t=0.0014, w=0.0018):
    """横向板缝暗线。"""
    part.add(box((x, (y0 + y1) * 0.5, z), (w, abs(y1 - y0), t), bevel=0.0), mat)


def _nameplate(part, x, y, z, w=0.030, h=0.010, mat="accent", lines=3, side=1.0):
    """侧面铭牌：一块薄板 + 几道深色刻线。"""
    part.add(box((x, y, z), (0.0016, h, w), bevel=0.0005, segs=1), mat)
    for i in range(lines):
        zz = z - w * 0.5 + w * (i + 1) / (lines + 1)
        part.add(box((x + side * 0.0011, y, zz), (0.0012, h * 0.60, 0.0018),
                     bevel=0.0), "port")


def _bore(part, y, z, r=0.0044, mat="port", h=0.006):
    """枪口内孔：顶在口部的一小段深色圆柱，读作黑洞而不是堵死的圆盘。"""
    part.add(cyl((0.0, y, z), r, h, axis="z", segs=10, bevel=0.0), mat)


def _stipple(part, x, z0, z1, y0, y1, cols, rows, mat="polymer"):
    """聚合物机匣上的点状防滑纹（小凸点阵）。"""
    x = abs(x)
    for i in range(cols):
        z = z0 + (z1 - z0) * i / max(cols - 1, 1)
        for j in range(rows):
            y = y0 + (y1 - y0) * j / max(rows - 1, 1)
            for s in (-1.0, 1.0):
                part.add(box((s * x, y, z), (0.0014, 0.0042, 0.0042), bevel=0.0), mat)


def _trigger_cn(part, front_z, rear_z, top_y, bottom_y, mat="steel"):
    """扳机护圈 + 扳机片。护圈用三块方料，比库函数的四棱柱省面。"""
    mid_z = (front_z + rear_z) * 0.5
    part.add(box((0.0, bottom_y, mid_z), (0.0085, 0.0055, rear_z - front_z + 0.006),
                 bevel=0.0012, segs=1), mat)
    part.add(box((0.0, (top_y + bottom_y) * 0.5, front_z),
                 (0.0090, top_y - bottom_y, 0.006), bevel=0.0012, segs=1), mat)
    part.add(box((0.0, bottom_y + 0.020, front_z + 0.024), (0.0062, 0.032, 0.0070),
                 bevel=0.0012, rot=(12.0, 0.0, 0.0)), "steel_dark")


def _grip_cn(part, pos, size, angle, mat="polymer", cap_mat="steel_dark",
             grooves=3, reach=0.0):
    """手枪握把：带指槽的斜板 + 底盖 + 侧面防滑纹。"""
    w, h, d = size
    rad = math.radians(angle)
    axis = Vector((0.0, math.cos(rad), -math.sin(rad)))
    center = Vector(pos) + axis * (reach * 0.5)
    body_h = h + reach
    prof = []
    n = 6
    for i in range(n + 1):
        t = i / n
        y = body_h * 0.5 - body_h * t
        prof.append((d * 0.5 + 0.0030 * math.sin(t * math.pi), y))
    for i in range(n + 1):
        t = 1.0 - i / n
        y = body_h * 0.5 - body_h * t
        wave = 0.0020 * math.sin(t * math.pi * grooves * 2.0) if 0.15 < t < 0.85 else 0.0
        prof.append((-d * 0.5 - wave, y))
    bm = prism(prof, w, axis="x", bevel=0.003, segs=2)
    place(bm, rot=(-angle, 0.0, 0.0), move=tuple(center))
    part.add(bm, mat)
    bm = box((0.0, 0.0, 0.0), (w + 0.003, 0.006, d + 0.004), bevel=0.0012)
    place(bm, rot=(-angle, 0.0, 0.0), move=tuple(Vector(pos) - axis * (h * 0.5)))
    part.add(bm, cap_mat)
    for s in (-1.0, 1.0):
        for i in range(grooves):
            t = -0.24 + 0.48 * i / max(grooves - 1, 1)
            p = Vector(pos) + axis * (h * t)
            bm = box((s * (w * 0.5 + 0.0002), 0.0, 0.0),
                     (0.0012, 0.0030, d * 0.66), bevel=0.0)
            place(bm, rot=(-angle, 0.0, 0.0), move=tuple(p))
            part.add(bm, "rubber")


# ================================================================ 弹匣
def _mag_cn(part, top, size, angle, curve=0.0, insert=0.016, mat="polymer",
            plate_mat="polymer", ribs=2, sections=6):
    """弧形弹匣：八边圆角截面沿弧线扫掠 + 底板 + 侧面加强筋。

    库函数 mag_stick 用的是四点矩形截面，侧影是硬角；这里换成圆角八边截面，
    弯匣的"弧"在侧影上才看得出来（QBZ95 的招牌就是弧形弹匣）。
    """
    w, h, d = size
    half_w, half_d = w * 0.5, d * 0.5
    seg_h = (h + insert) / sections
    p = Vector(top)
    sec = rounded_rect(w, d, min(d * 0.36, w * 0.30), n=1)
    rings = []
    for i in range(sections + 1):
        a = math.radians(angle + curve * i / sections)
        up = Vector((0.0, math.cos(a), math.sin(a)))
        fwd = Vector((1.0, 0.0, 0.0)).cross(up).normalized()
        ring = [part.bm.verts.new(p + Vector((u, 0.0, 0.0)) + fwd * v)
                for (u, v) in sec]
        rings.append((ring, p, up, fwd))
        p = p - up * seg_h
    idx = part._mi(mat)
    faces = []
    n = len(sec)
    for i in range(sections):
        a = rings[i][0]
        b = rings[i + 1][0]
        for k in range(n):
            j = (k + 1) % n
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
    # 侧面加强筋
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
            bm = box((0.0, 0.0, 0.0), (0.0018, seg_h * 0.55, d * 0.66), bevel=0.0006)
            place(bm, rot=(a_deg, 0.0, 0.0),
                  move=tuple(pos + Vector((s * (half_w + 0.0004), 0, 0))))
            part.add(bm, mat)


def _drum_cn(part, top, radius, width, tower_h=0.05, tower_d=0.05,
             mat="polymer", plate_mat="steel_dark", axis="x",
             body_dx=0.0, body_dz=0.0, feed_dx=0.0, tower_w=None):
    """弹鼓：供弹塔 + 鼓身 + 两端盖板 + 中心毂 + 加强环。

    库函数 mag_drum 用 32 边鼓身 + 28 边盖板 + 14 边毂，单只 1400 面；
    这里降到 20/16/10 边，并补上中心毂与供弹塔的锁扣，约 800 面。

    95-1 班机的鼓是"鼓面朝前"（axis="z"）：转轴沿枪身前后，从枪口方向看
    是一个完整圆盘；默认 axis="x" 时转轴左右、鼓面朝左右，191 系班机仍用这种。
    另外留了几个偏移量，默认 0 时鼓体居中：
        body_dx / body_dz  鼓身中心相对弹匣井的横向/纵向偏移（负数 = 偏左/偏前）
        feed_dx            供弹颈相对井口的横向位置（正数 = 进弹口在鼓右侧）
        tower_w            供弹颈的横向宽度；收窄成"脖子"才看得出鼓是插进井里的
    """
    t = Vector(top)
    tw = tower_d * 0.9 if tower_w is None else tower_w
    part.add(box((feed_dx, t.y - tower_h * 0.5 + 0.008, t.z),
                 (tw, tower_h + 0.016, tower_d), bevel=0.003), mat)
    half = width * 0.5 if axis == "y" else radius
    c = Vector((body_dx, t.y - tower_h - half + 0.010, t.z + body_dz))
    ax = {"x": Vector((1.0, 0.0, 0.0)), "y": Vector((0.0, 1.0, 0.0)),
          "z": Vector((0.0, 0.0, 1.0))}[axis]
    part.add(cyl(tuple(c), radius, width, axis=axis, segs=16, bevel=0.004), mat)
    for s in (-1.0, 1.0):
        part.add(cyl(tuple(c + ax * (s * (width * 0.5 + 0.001))), radius * 0.68, 0.004,
                     axis=axis, segs=16, bevel=0.0012), plate_mat)
        # 端盖上的放射状加强筋（从轮毂到外圈，六根）
        for i in range(6):
            a = math.radians(30.0 + 60.0 * i)
            if axis == "x":
                pos = c + Vector((s * (width * 0.5 + 0.0031),
                                  math.cos(a) * radius * 0.415,
                                  math.sin(a) * radius * 0.415))
                rot = (math.degrees(a), 0.0, 0.0)
            elif axis == "z":
                pos = c + Vector((math.cos(a) * radius * 0.415,
                                  math.sin(a) * radius * 0.415,
                                  s * (width * 0.5 + 0.0031)))
                rot = (0.0, 0.0, math.degrees(a))
            else:
                pos = c + Vector((math.cos(a) * radius * 0.415,
                                  s * (width * 0.5 + 0.0031),
                                  math.sin(a) * radius * 0.415))
                rot = (0.0, math.degrees(a), 0.0)
            if axis == "x":
                part.add(box(tuple(pos), (0.0022, radius * 0.40, 0.0070), bevel=0.0,
                             rot=rot), plate_mat)
            else:
                part.add(box(tuple(pos), (radius * 0.40, 0.0070, 0.0022), bevel=0.0,
                             rot=rot), plate_mat)
        part.add(cyl(tuple(c + ax * (s * (width * 0.5 + 0.003))), radius * 0.16, 0.004,
                     axis=axis, segs=10, bevel=0.001), "accent")
        part.add(cyl(tuple(c + ax * (s * (width * 0.5 + 0.0048))), radius * 0.075, 0.0034,
                     axis=axis, segs=8, bevel=0.0006), "steel")
    part.add(tube(tuple(c), radius + 0.002, radius - 0.004, width * 0.34,
                  axis=axis, segs=16, bevel=0.001), mat)
    if axis == "x":
        # 鼓缘的压边条：八块薄片贴在鼓的圆周上，滚花边，鼓身不再是一块光圆柱
        for i in range(8):
            a = math.radians(22.5 + 45.0 * i)
            pos = c + Vector((0.0, math.cos(a), math.sin(a))) * (radius + 0.001)
            part.add(box(tuple(pos), (width * 0.86, 0.006, 0.018),
                         bevel=0.0012, rot=(math.degrees(a), 0.0, 0.0)), plate_mat)
    elif axis == "z":
        # 鼓面朝前时，压边条挪到两个端面上做成一圈凸环 + 一圈铆钉，
        # 正面看是压出来的圆环，侧面看还是干净的圆柱面
        for s in (-1.0, 1.0):
            zf = c.z + s * (width * 0.5 + 0.001)
            part.add(tube((c.x, c.y, zf), radius * 0.94, radius * 0.80, 0.005,
                          axis="z", segs=14, bevel=0.001), plate_mat)
            for i in range(6):
                a = math.radians(30.0 + 60.0 * i)
                part.add(cyl((c.x + math.cos(a) * radius * 0.70,
                              c.y + math.sin(a) * radius * 0.70, zf + s * 0.002),
                             0.0030, 0.004, axis="z", segs=6, bevel=0.0), "steel_dark")
    # 供弹颈的锁扣
    part.add(box((feed_dx, t.y - tower_h * 0.5 + 0.004, t.z + tower_d * 0.5),
                 (min(tw, 0.012), 0.010, 0.006), bevel=0.0012), "steel_dark")


def _mag_box_cn(part, top, size, mat="polymer", plate_mat="steel_dark",
                lid_mat="polymer", ribs=3, latches=3, knob=True):
    """M249 式方形弹箱（扩容弹匣用）：插口 + 箱盖 + 箱体 + 底板 + 卡扣 + 加强筋。

    size = (宽 x, 高 y, 深 z)，深沿枪身方向；top 是弹匣井口中心。
    箱体挂在下护手/扳机护圈后方、托体前方，前后各留 6mm 间隙不穿模。
    """
    w, h, d = size
    t = Vector(top)
    # 插口：塞进弹匣井，上端藏在机匣与井口加厚环里
    part.add(box((0.0, t.y - 0.015, t.z), (0.050, 0.030, d * 0.96), bevel=0.002), mat)
    # 箱盖（比箱体宽 8mm，带前檐）
    part.add(box((0.0, t.y - 0.030, t.z), (w + 0.008, 0.014, d + 0.008),
                 bevel=0.003, segs=1), lid_mat)
    # 箱体
    body_y = t.y - 0.037 - h * 0.5
    part.add(box((0.0, body_y, t.z), (w, h, d), bevel=0.004, segs=1), mat)
    # 底板
    part.add(box((0.0, body_y - h * 0.5 - 0.003, t.z), (w + 0.004, 0.008, d + 0.004),
                 bevel=0.002), plate_mat)
    # 侧面加强筋
    for i in range(ribs):
        zz = t.z + (i - (ribs - 1) * 0.5) * (d / (ribs + 0.6))
        for s in (-1.0, 1.0):
            part.add(box((s * (w * 0.5 + 0.0005), body_y, zz),
                         (0.0022, h * 0.80, 0.008), bevel=0.0006), plate_mat)
    # 前侧的卡扣
    for i in range(latches):
        xx = (i - (latches - 1) * 0.5) * (w * 0.38)
        part.add(box((xx, t.y - 0.052, t.z - d * 0.5 - 0.002),
                     (0.014, 0.024, 0.007), bevel=0.0012), "steel")
    # 后侧铰链
    part.add(box((0.0, t.y - 0.036, t.z + d * 0.5 + 0.002),
                 (w * 0.72, 0.008, 0.007), bevel=0.0012), "steel_dark")
    # 盖上的提手扣
    if knob:
        part.add(tube((0.0, t.y - 0.030, t.z - d * 0.18), 0.010, 0.005, 0.012,
                      axis="x", segs=12, bevel=0.001), "steel")


# ================================================================ 前握把
def _grip_variants_cn(z, y_top):
    """五个前握把变体（省面版）。节点名与库函数完全一致。"""
    out = {}

    def clamp(p, zc, length):
        p.add(box((0.0, y_top - 0.004, zc), (0.030, 0.010, length),
                   bevel=0.0012, segs=1), "steel_dark")
        for s in (-1.0, 1.0):
            _rivet(p, (s * 0.0155, y_top - 0.004, zc), axis="x", r=0.0032, h=0.003)

    # Magpul RVG 垂直握把
    p = Part("Grip_vertical")
    clamp(p, z, 0.040)
    prof = [(0.016, 0.0), (0.017, -0.030), (0.015, -0.070), (0.017, -0.078),
            (-0.015, -0.078), (-0.016, -0.060), (-0.014, -0.020), (-0.017, 0.0)]
    p.add(prism([(z + dz, y_top - 0.008 + dy) for (dz, dy) in prof], 0.030, axis="x",
                bevel=0.005, segs=2), "polymer")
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
                bevel=0.005, segs=2), "polymer")
    out["angled"] = p

    # 人体工学握把
    p = Part("Grip_grip_ergo")
    clamp(p, z, 0.055)
    prof = [(0.026, 0.0), (0.024, -0.022), (0.016, -0.052), (0.006, -0.072),
            (-0.012, -0.074), (-0.022, -0.058), (-0.024, -0.028), (-0.027, 0.0)]
    p.add(prism([(z + dz, y_top - 0.006 + dy) for (dz, dy) in prof], 0.034, axis="x",
                bevel=0.006, segs=2), "polymer")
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
                bevel=0.005, segs=2), "polymer")
    out["grip_stubby"] = p

    # 手挡
    p = Part("Grip_grip_handstop")
    clamp(p, z - 0.010, 0.045)
    prof = [(0.020, 0.0), (0.016, -0.010), (0.004, -0.026), (-0.012, -0.028),
            (-0.020, -0.018), (-0.022, 0.0)]
    p.add(prism([(z + dz, y_top - 0.006 + dy) for (dz, dy) in prof], 0.028, axis="x",
                bevel=0.004, segs=2), "polymer")
    out["grip_handstop"] = p

    return out


# ================================================================ 枪口装置
def _muzzles_cn(z0, y, barrel_r=0.0105, none_pair=None, sup_len=0.148,
                sup_heavy_len=0.208, sup_r=0.0175, sup_heavy_r=0.0212):
    """八个枪口装置（省面版）。

    变体名和出弹口 z 与基线完全一致 —— Godot 侧按 MuzzleTip_<id> 摆枪口标记：
        flash_hider z0-0.056 / compensator z0-0.062 / comp_light z0-0.035
        muzzle_brake z0-0.064 / muzzle_flash_hd z0-0.052
        suppressor z0-sup_len / muzzle_supp_heavy z0-sup_heavy_len
        none 由各枪自己的原厂件给出
    """
    out = {}

    # 轻量补偿器：短筒 + 一圈加强环 + 两道侧窗
    p = Part("Muzzle_comp_light")
    p.add(tube((0.0, y, z0 - 0.0155), 0.0118, 0.0042, 0.031, axis="z", segs=14),
           "steel")
    p.add(tube((0.0, y, z0 - 0.008), 0.0126, 0.0112, 0.007, axis="z", segs=14),
           "steel")
    for s in (-1.0, 1.0):
        p.add(box((s * 0.0106, y + 0.001, z0 - 0.021), (0.0060, 0.0060, 0.011),
                  bevel=0.0), "port")
    _bore(p, y, z0 - 0.031)
    out["comp_light"] = (p, z0 - 0.035)

    # A2 鸟笼消焰器：四根斜齿 + 前圈
    p = Part("Muzzle_flash_hider")
    p.add(tube((0.0, y, z0 - 0.010), 0.0118, 0.0042, 0.020, axis="z", segs=14),
           "steel")
    for i in range(4):
        a = math.radians(45.0 + 90.0 * i)
        p.add(box((0.0118 * math.cos(a), y + 0.0118 * math.sin(a), z0 - 0.030),
                  (0.0042, 0.0052, 0.034), bevel=0.0,
                  rot=(0.0, 0.0, math.degrees(a) - 90.0)), "steel")
    p.add(tube((0.0, y, z0 - 0.046), 0.0130, 0.0090, 0.006, axis="z", segs=14),
           "steel_dark")
    _bore(p, y, z0 - 0.046)
    out["flash_hider"] = (p, z0 - 0.056)

    # 补偿器：三段筒身之间留两道真缝（缝就是那几道侧窗）
    p = Part("Muzzle_compensator")
    for i, (dz, r) in enumerate(((-0.009, 0.0132), (-0.030, 0.0132), (-0.048, 0.0118))):
        p.add(tube((0.0, y, z0 + dz), r, 0.0042, 0.018 if i == 0 else 0.012,
                   axis="z", segs=14), "steel")
    for s in (-1.0, 1.0):
        for dz in (-0.021, -0.039):
            p.add(box((s * 0.0122, y, z0 + dz), (0.0050, 0.0090, 0.011),
                      bevel=0.0), "port")
    p.add(tube((0.0, y, z0 - 0.058), 0.0104, 0.0042, 0.008, axis="z", segs=14),
           "steel_dark")
    _bore(p, y, z0 - 0.058)
    out["compensator"] = (p, z0 - 0.062)

    # 三室制退器：三段粗筒 + 两侧竖窗
    p = Part("Muzzle_muzzle_brake")
    for i, (dz, r) in enumerate(((-0.012, 0.0148), (-0.034, 0.0148), (-0.052, 0.0130))):
        p.add(tube((0.0, y, z0 + dz), r, 0.0042, 0.024 if i == 0 else 0.014,
                   axis="z", segs=14), "steel")
    for s in (-1.0, 1.0):
        for dz in (-0.022, -0.042):
            p.add(box((s * 0.0136, y, z0 + dz), (0.0056, 0.0110, 0.010),
                      bevel=0.0), "port")
    p.add(tube((0.0, y, z0 - 0.060), 0.0104, 0.0042, 0.008, axis="z", segs=14),
           "steel_dark")
    _bore(p, y, z0 - 0.060)
    out["muzzle_brake"] = (p, z0 - 0.064)

    # 四叉消焰器：短筒 + 十字开窗
    p = Part("Muzzle_muzzle_flash_hd")
    p.add(tube((0.0, y, z0 - 0.014), 0.0122, 0.0042, 0.028, axis="z", segs=14),
           "steel")
    for s in (-1.0, 1.0):
        p.add(box((s * 0.0114, y, z0 - 0.020), (0.0058, 0.0110, 0.016),
                  bevel=0.0), "port")
    p.add(box((0.0, y, z0 - 0.020), (0.0110, 0.0058, 0.016), bevel=0.0), "port")
    p.add(tube((0.0, y, z0 - 0.034), 0.0112, 0.0042, 0.012, axis="z", segs=14),
           "steel_dark")
    _bore(p, y, z0 - 0.042)
    out["muzzle_flash_hd"] = (p, z0 - 0.052)

    # 消音器：锥形接口 + 直筒 + 锁紧环
    p = Part("Muzzle_suppressor")
    prof = [(z0, barrel_r * 1.20), (z0 - 0.004, barrel_r * 1.20),
            (z0 - 0.012, sup_r - 0.003), (z0 - 0.024, sup_r),
            (z0 - sup_len + 0.012, sup_r), (z0 - sup_len + 0.004, sup_r - 0.0016)]
    p.add(lathe(prof, segs=16, axis="z", origin=(0.0, y), cap_start=True,
                cap_end=False), "steel_dark")
    p.add(tube((0.0, y, z0 - sup_len + 0.002), sup_r - 0.0010, 0.0044, 0.008,
               axis="z", segs=16), "steel_dark")
    p.add(tube((0.0, y, z0 - 0.022), sup_r + 0.0014, sup_r - 0.0016, 0.010,
               axis="z", segs=16), "steel")
    _bore(p, y, z0 - sup_len + 0.004)
    out["suppressor"] = (p, z0 - sup_len)

    # 重型消音器
    p = Part("Muzzle_muzzle_supp_heavy")
    prof = [(z0, barrel_r * 1.20), (z0 - 0.004, barrel_r * 1.20),
            (z0 - 0.014, sup_heavy_r - 0.003), (z0 - 0.030, sup_heavy_r),
            (z0 - sup_heavy_len + 0.014, sup_heavy_r),
            (z0 - sup_heavy_len + 0.005, sup_heavy_r - 0.0018)]
    p.add(lathe(prof, segs=16, axis="z", origin=(0.0, y), cap_start=True,
                cap_end=False), "steel_dark")
    p.add(tube((0.0, y, z0 - sup_heavy_len + 0.002), sup_heavy_r - 0.0012, 0.0048,
               0.009, axis="z", segs=16), "steel_dark")
    for i in range(3):
        p.add(tube((0.0, y, z0 - 0.070 - 0.048 * i), sup_heavy_r + 0.0016,
                   sup_heavy_r - 0.0012, 0.007, axis="z", segs=16), "steel")
    _bore(p, y, z0 - sup_heavy_len + 0.004)
    out["muzzle_supp_heavy"] = (p, z0 - sup_heavy_len)

    # 原厂枪口：各枪自己的件
    if none_pair is not None:
        out["none"] = none_pair
    return out


# ================================================================ 95 式的原厂枪口
def _qbz95_hider_cn(z0, y):
    """QBZ95-1 的原厂枪口：短粗螺帽 + 顶部三道泄气槽 + 两侧通风口。"""
    p = Part("Muzzle_none")
    p.add(tube((0.0, y, z0 - 0.014), 0.0168, 0.0060, 0.028, axis="z", segs=16),
           "steel")
    p.add(tube((0.0, y, z0 - 0.030), 0.0150, 0.0060, 0.006, axis="z", segs=16),
           "steel_dark")
    p.add(tube((0.0, y, z0 - 0.001), 0.0152, 0.0060, 0.007, axis="z", segs=16),
           "steel_dark")
    for i in range(3):
        p.add(box((0.0, y + 0.0136, z0 - 0.009 - 0.0080 * i),
                  (0.0135, 0.0080, 0.0055), bevel=0.0), "port")
    for s in (-1.0, 1.0):
        p.add(box((s * 0.0140, y + 0.004, z0 - 0.017), (0.0055, 0.011, 0.0075),
                  bevel=0.0), "port")
    return p, z0 - 0.034


def _qjb_hider_cn(z0, y):
    """QJB95-1 的六槽制退器：筒身 + 六根纵向鳍 —— 鳍之间就是那六道真槽。"""
    p = Part("Muzzle_none")
    p.add(tube((0.0, y, z0 - 0.022), 0.0150, 0.0064, 0.046, axis="z", segs=16),
           "steel")
    for i in range(6):
        a = math.radians(90.0 + 60.0 * i)
        p.add(box((0.0186 * math.cos(a), y + 0.0186 * math.sin(a), z0 - 0.020),
                  (0.0062, 0.0090, 0.034), bevel=0.0008,
                  rot=(0.0, 0.0, math.degrees(a) - 90.0)), "steel")
    p.add(tube((0.0, y, z0 - 0.048), 0.0196, 0.0064, 0.008, axis="z", segs=16),
           "steel")
    _bore(p, y, z0 - 0.048)
    return p, z0 - 0.052


def _birdcage_cn(z0, y, r_out=0.0125, r_in=0.0054, length=0.046, slots=5,
                 crown=0.008, mat="steel"):
    """鸟笼式消焰器：几根纵梁围出真正的窗口（不是贴上去的暗块）。

    后套筒一直顶到 z0（枪口平面），不会和枪管之间空出一段；
    纵梁从后套筒一路连到前箍，中间那段才是真正的窗口。
    """
    p = Part("Muzzle_none")
    p.add(tube((0.0, y, z0 - 0.007), r_out, r_in, 0.014,
               axis="z", segs=12), mat)
    arc = 2.0 * math.pi * r_out / slots
    rib_w = arc * 0.42
    rib_len = length - 0.022
    rib_c = z0 - 0.014 - rib_len * 0.5
    for i in range(slots):
        a = math.radians(90.0 + 360.0 / slots * i)
        p.add(box((r_out * 0.90 * math.cos(a), y + r_out * 0.90 * math.sin(a),
                   rib_c),
                  (r_out - r_in + 0.0016, rib_w, rib_len), bevel=0.0,
                  rot=(0.0, 0.0, math.degrees(a) - 90.0)), mat)
    p.add(tube((0.0, y, z0 - length - crown * 0.5 + 0.008), r_out * 0.93, r_in,
               crown, axis="z", segs=12), mat)
    _bore(p, y, z0 - length - crown + 0.010)
    return p, z0 - length - crown + 0.004


# ================================================================ 95 式枪身
def _bullpup_body_cn(base, z_front, z_rear, top_y, port_z, port_y=0.014,
                     width=0.058, prof=None, mag_d=0.052, cover_ribs=(),
                     nameplate=True):
    """95 式的一体化聚合物枪身：护木接口到机匣尾部（托由 Stock_* 提供）。

    侧面轮廓：前段是机匣，下缘在弹匣井处下沉；后段是抵肩前的机匣尾。
    右侧抛壳窗真开孔（只在枪身这一块几何上做布尔，再并回主体）。
    """
    body = Part("body")
    if prof is None:
        prof = [
            (z_front, top_y - 0.002),
            (z_front, -0.022),
            (z_front + 0.030, -0.028),
            (z_front + 0.056, -0.032),
            (port_z - 0.090, -0.036),
            (port_z - 0.068, -mag_d),
            (z_rear - 0.008, -mag_d),
            (z_rear, -0.036),
            (z_rear, top_y),
            (z_rear - 0.020, top_y + 0.006),
            (port_z + 0.030, top_y + 0.005),
            (port_z - 0.030, top_y + 0.003),
            (z_front + 0.020, top_y + 0.002),
            (z_front + 0.004, top_y),
        ]
    body.add(prism(prof, width, axis="x", bevel=0.0045, segs=3), "polymer")
    cut = Part("cut")
    cut.add(box((width * 0.5, port_y, port_z), (0.016, 0.020, 0.060), bevel=0.001),
            "port")
    body.cut(cut, min_vol=0.55)
    base.merge(body)
    # 抛壳窗里的机框 + 半露出的弹壳
    base.add(box((width * 0.5 - 0.006, port_y, port_z), (0.010, 0.017, 0.048),
                 bevel=0.001), "steel_dark")
    base.add(cyl((width * 0.5 - 0.005, port_y + 0.004, port_z + 0.034), 0.0046, 0.011,
                 axis="x", segs=12), "brass")
    # 抛壳窗后沿的挡壳板
    base.add(box((width * 0.5 - 0.001, port_y + 0.014, port_z + 0.036),
                 (0.005, 0.010, 0.010), bevel=0.0015, rot=(0.0, 0.0, -20.0)), "steel")
    # 右侧快慢机 + 左侧空仓挂机
    base.add(box((width * 0.5 + 0.001, -0.004, port_z - 0.086), (0.005, 0.014, 0.046),
                 bevel=0.0012, segs=1), "steel_dark")
    base.add(cyl((width * 0.5 + 0.003, -0.004, port_z - 0.104), 0.0055, 0.006,
                 axis="x", segs=12), "steel_dark")
    base.add(box((-width * 0.5 - 0.001, -0.010, port_z - 0.070), (0.004, 0.010, 0.026),
                 bevel=0.001), "steel_dark")
    # 弹匣井口（下沿加厚一圈）+ 释放钮
    base.add(prism([(port_z - 0.068, -mag_d), (port_z + 0.092, -mag_d),
                    (port_z + 0.092, -mag_d - 0.010), (port_z - 0.068, -mag_d - 0.010)],
                   width + 0.004, axis="x", bevel=0.003), "polymer")
    base.add(box((width * 0.5 + 0.001, -0.040, port_z - 0.060), (0.006, 0.012, 0.018),
                 bevel=0.0015), "steel_dark")
    # 机匣尾部的托体接缝环
    base.add(prism([(z_rear - 0.010, -0.036), (z_rear - 0.010, top_y + 0.008),
                    (z_rear, top_y + 0.004), (z_rear, -0.034)],
                   width + 0.002, axis="x", bevel=0.002), "polymer")
    # 上盖加强筋（班机用）
    for z in cover_ribs:
        base.add(box((0.0, top_y + 0.010, z), (width - 0.006, 0.008, 0.018),
                     bevel=0.0015), "polymer")
    # 拉机柄（侧置 —— 95 式的拉机柄在抛壳窗后方的右侧）
    base.add(cyl((width * 0.5 + 0.004, 0.030, port_z - 0.014), 0.0072, 0.026,
                 axis="x", segs=12), "steel_dark")
    base.add(tube((width * 0.5 + 0.017, 0.030, port_z - 0.014), 0.0098, 0.0058, 0.013,
                  axis="x", segs=12), "steel_dark")
    base.add(box((width * 0.5 + 0.008, 0.030, port_z - 0.014), (0.010, 0.022, 0.017),
                 bevel=0.0012), "steel_dark")
    # 防尘盖（抛壳窗上方的翻板盖）
    base.add(box((width * 0.5 + 0.0018, port_y + 0.011, port_z - 0.002),
                 (0.004, 0.026, 0.070), bevel=0.0012, rot=(0.0, 0.0, -5.0)), "polymer")
    base.add(box((width * 0.5 + 0.0032, port_y + 0.011, port_z + 0.036),
                 (0.006, 0.010, 0.010), bevel=0.0012), "steel_dark")
    # 弹匣井口的加强筋
    for z in (port_z - 0.046, port_z + 0.006, port_z + 0.062):
        for s in (-1.0, 1.0):
            base.add(box((s * (width * 0.5 + 0.0014), -mag_d * 0.5, z),
                         (0.004, 0.022, 0.011), bevel=0.0012), "polymer")
    # 机匣尾的锁销 + 插座加强筋
    base.add(cyl((width * 0.5 + 0.004, -0.010, z_rear - 0.032), 0.0042, 0.010,
                 axis="x", segs=10), "steel_dark")
    for z in (z_rear - 0.064, z_rear - 0.034):
        base.add(box((0.0, -0.012, z), (width + 0.005, 0.011, 0.009), bevel=0.0012),
                 "polymer")
    # 铆钉列：两侧各八颗
    for s in (-1.0, 1.0):
        for z in (-0.165, -0.125, -0.085, -0.035, 0.015, 0.055, 0.105, 0.148):
            _rivet(base, (s * (width * 0.5 + 0.0004), 0.028, z), axis="x",
                   r=0.0026, h=0.002)
    # 板缝暗线
    for s in (-1.0, 1.0):
        _seam(base, s * (width * 0.5 + 0.0004), top_y - 0.010, z_front + 0.020,
               port_z - 0.100)
        _seam_z(base, port_z - 0.052, s * (width * 0.5 + 0.0004), -mag_d, top_y - 0.012)
        _seam_z(base, port_z - 0.014, s * (width * 0.5 + 0.0004), -mag_d, -mag_d + 0.030)
    # 铭牌 + 刻字条
    if nameplate:
        _nameplate(base, -(width * 0.5 + 0.0012), 0.020, port_z - 0.030,
                   w=0.034, h=0.011, side=-1.0)
        for i in range(6):
            base.add(box((-(width * 0.5 + 0.0016), -0.002, port_z + 0.060 - 0.006 * i),
                         (0.0012, 0.0044, 0.0022), bevel=0.0), "port")
    # 侧面点状防滑纹
    _stipple(base, width * 0.5 + 0.0005, port_z - 0.030, port_z + 0.070, 0.030, 0.040,
             7, 2)
    hx = width * 0.5
    # 冲压侧板（前段机匣两侧）：深色钢板 + 铆钉 + 冲压加强筋
    panel = [(z_front + 0.030, 0.004), (z_front + 0.030, 0.032),
             (port_z - 0.112, 0.034), (port_z - 0.086, 0.020),
             (port_z - 0.086, 0.004)]
    bead = [(z_front + 0.038, 0.006), (z_front + 0.038, 0.013),
            (port_z - 0.106, 0.014), (port_z - 0.084, 0.008),
            (port_z - 0.084, 0.001), (port_z - 0.106, 0.004)]
    for s in (-1.0, 1.0):
        base.add(prism(panel, 0.0024, axis="x", at=s * (hx + 0.0008),
                       bevel=0.0008, segs=1), "steel_dark")
        base.add(prism(bead, 0.0022, axis="x", at=s * (hx + 0.0024),
                       bevel=0.0006, segs=1), "polymer")
        for z in (z_front + 0.046, z_front + 0.092):
            _rivet(base, (s * (hx + 0.0022), 0.019, z), axis="x",
                   r=0.0022, h=0.0016, mat="steel")
    # 抛壳窗下沿/前后挡边 + 挡壳凸块 + 防尘盖铰链轴
    base.add(box((hx + 0.0007, port_y - 0.0118, port_z), (0.0018, 0.0028, 0.066),
                 bevel=0.0006, segs=1), "steel_dark")
    for dz in (-0.0315, 0.0315):
        base.add(box((hx + 0.0007, port_y - 0.001, port_z + dz),
                     (0.0018, 0.022, 0.0028), bevel=0.0006, segs=1), "steel_dark")
    base.add(prism([(port_z + 0.034, port_y - 0.004), (port_z + 0.034, port_y + 0.018),
                    (port_z + 0.056, port_y + 0.016), (port_z + 0.048, port_y - 0.004)],
                   0.008, axis="x", at=hx + 0.002, bevel=0.0012, segs=1), "steel_dark")
    base.add(cyl((hx + 0.0030, port_y + 0.020, port_z - 0.002), 0.0024, 0.066,
                 axis="z", segs=8, bevel=0.0005), "steel_dark")
    base.add(box((hx + 0.0036, port_y + 0.005, port_z + 0.030),
                 (0.0030, 0.008, 0.008), bevel=0.0010, segs=1), "steel")
    # 快慢机档位刻线（右侧）
    for dz in (-0.022, 0.000, 0.022):
        base.add(box((hx + 0.0028, -0.018, port_z - 0.086 + dz),
                     (0.0012, 0.0024, 0.0048), bevel=0.0), "steel")


def _bullpup_handle_cn(base, z_front, z_rear, rail_y, top_y, simple_sight=False,
                       w=0.030):
    """95 式的提把：两根立柱撑起顶梁，中间留出能看穿的窗口。

    95 的提把是整把枪最好认的一块：立柱 + 顶梁 + 顶部短导轨，窗口下面是
    平的机匣顶面；准星压在提把前端，照门在后端。
    """
    beam_h = 0.013
    beam_bot = rail_y - beam_h
    # 前立柱（兼做准星座）：下宽上窄的梯形墩，带侧面固定销
    base.add(prism([(z_front + 0.000, top_y - 0.006),
                    (z_front + 0.042, top_y - 0.006),
                    (z_front + 0.030, beam_bot + 0.003),
                    (z_front + 0.008, beam_bot + 0.003)],
                   w, axis="x", bevel=0.0028, segs=2), "polymer")
    # 后立柱：向机匣尾略微后倾
    base.add(prism([(z_rear - 0.040, top_y - 0.006),
                    (z_rear + 0.002, top_y - 0.006),
                    (z_rear - 0.002, beam_bot + 0.003),
                    (z_rear - 0.028, beam_bot + 0.003)],
                   w, axis="x", bevel=0.0028, segs=2), "polymer")
    # 顶梁：底缘中段下凸、两端上收的提把梁（中间留出可见的提把窗口）
    beam_prof = [(z_front + 0.004, rail_y - beam_h + 0.001),
                 (z_front + 0.018, rail_y - beam_h - 0.003),
                 (z_rear - 0.018, rail_y - beam_h - 0.003),
                 (z_rear + 0.002, rail_y - beam_h + 0.001),
                 (z_rear + 0.002, rail_y - 0.004),
                 (z_rear - 0.004, rail_y),
                 (z_front + 0.010, rail_y),
                 (z_front + 0.004, rail_y - 0.004)]
    base.add(prism(beam_prof, w - 0.001, axis="x", bevel=0.0026, segs=2), "polymer")
    # 提把梁底的握持横纹 + 立柱贯通销
    for i in range(5):
        base.add(box((0.0, rail_y - beam_h - 0.0040, z_front + 0.066 + i * 0.021),
                     (w - 0.008, 0.0034, 0.0085), bevel=0.0), "polymer")
    for zz in (z_front + 0.020, z_rear - 0.020):
        _pin_cn(base, (0.0, top_y + 0.006, zz), axis="x", r=0.0036, h=w + 0.004)
    _rail_cn(base, z_rear - 0.014, z_front + 0.046, rail_y)
    # 准星：底座 + 护耳 + 立柱
    base.add(box((0.0, rail_y + 0.006, z_front + 0.016), (0.028, 0.012, 0.022),
                 bevel=0.002), "steel_dark")
    for s in (-1.0, 1.0):
        base.add(box((s * 0.0105, rail_y + 0.019, z_front + 0.016),
                     (0.005, 0.022, 0.014), bevel=0.0012), "steel_dark")
    base.add(box((0.0, rail_y + 0.016, z_front + 0.016), (0.0035, 0.016, 0.006),
                 bevel=0.0006), "steel_dark")
    # 准星护罩（95 式的准星带防尘罩）
    base.add(box((0.0, rail_y + 0.031, z_front + 0.016), (0.026, 0.0030, 0.016),
                 bevel=0.0008), "steel_dark")
    base.add(box((0.0, rail_y + 0.025, z_front + 0.008), (0.024, 0.014, 0.0030),
                 bevel=0.0008), "steel_dark")
    # 照门：班机用缺口，步枪用光圈
    if simple_sight:
        base.add(box((0.0, rail_y + 0.006, z_rear - 0.014), (0.024, 0.012, 0.018),
                     bevel=0.002), "steel_dark")
        for s in (-1.0, 1.0):
            base.add(box((s * 0.0078, rail_y + 0.014, z_rear - 0.014),
                         (0.008, 0.016, 0.014), bevel=0.0012), "steel_dark")
    else:
        base.add(box((0.0, rail_y + 0.006, z_rear - 0.014), (0.024, 0.010, 0.016),
                     bevel=0.002), "steel_dark")
        base.add(tube((0.0, rail_y + 0.019, z_rear - 0.016), 0.0100, 0.0046, 0.008,
                      axis="z", segs=14), "steel_dark")
        for s in (-1.0, 1.0):
            base.add(box((s * 0.0150, rail_y + 0.014, z_rear - 0.014),
                         (0.005, 0.018, 0.013), bevel=0.0012), "steel_dark")
        # 照门护罩 + 铰链
        base.add(box((0.0, rail_y + 0.024, z_rear - 0.014), (0.034, 0.0030, 0.015),
                     bevel=0.0008), "steel_dark")
        base.add(box((0.0, rail_y + 0.010, z_rear - 0.005), (0.020, 0.006, 0.005),
                     bevel=0.0008), "steel_dark")
    # 照门两侧的调节旋钮（左侧风偏、右侧高低）
    for s, mat in ((-1.0, "steel_dark"), (1.0, "steel")):
        base.add(cyl((s * 0.0172, rail_y + 0.014, z_rear - 0.014), 0.0042, 0.0055,
                     axis="x", segs=10, bevel=0.0006), mat)
    # 提把尾端的背带环
    base.add(tube((-(w * 0.5 + 0.001), beam_bot - 0.012, z_rear - 0.006), 0.0075,
                  0.0045, 0.003, axis="x", segs=12), "steel")


def _bullpup_grip_cn(base, guard_front, guard_rear, grip_z, width=0.058):
    """95 式的握把-扳机护圈一体件：护圈前立柱、底梁、后段与握把连成一块。"""
    p = Part("guard")
    p.add(prism([(guard_front - 0.008, -0.030), (guard_front + 0.008, -0.030),
                 (guard_front + 0.010, -0.076), (guard_front - 0.006, -0.076)],
                0.030, axis="x", bevel=0.004, segs=2), "polymer")
    p.add(box((0.0, -0.076, (guard_front + guard_rear) * 0.5),
              (0.030, 0.011, guard_rear - guard_front), bevel=0.004, segs=2),
          "polymer")
    p.add(prism([(guard_rear - 0.014, -0.030), (guard_rear + 0.012, -0.030),
                 (guard_rear + 0.012, -0.078), (guard_rear - 0.020, -0.078)],
                0.032, axis="x", bevel=0.005, segs=2), "polymer")
    base.merge(p)
    # 护圈底梁的防滑凸纹
    for zz in (guard_front + 0.040, guard_front + 0.076):
        base.add(box((0.0, -0.0822, zz), (0.024, 0.0040, 0.0090),
                     bevel=0.0012, segs=1), "polymer")
    # 弧形扳机片 + 转轴销
    base.add(prism([(guard_front + 0.016, -0.034), (guard_front + 0.022, -0.034),
                    (guard_front + 0.032, -0.064), (guard_front + 0.027, -0.070),
                    (guard_front + 0.019, -0.052)], 0.0062, axis="x",
                   bevel=0.0008, segs=1), "steel_dark")
    _pin_cn(base, (0.0, -0.038, guard_front + 0.019), axis="x", r=0.0024, h=0.034)
    # 握把（后倾，正面与护圈后段相接）
    _grip_cn(base, (0.0, -0.038, grip_z), (0.032, 0.096, 0.044), 11.0,
             reach=0.006, grooves=3)


def _bullpup_stocks(prof_std, width, mat="polymer", loops=True, sling_z=None):
    """95 式的托体模块：Base 在机匣尾部收口，托由这六个节点提供。

    变体差别是真的几何差别：光板托 / 骨架托 / 加厚托 / 碳纤托 / 可调托腮 /
    高托腮精射托。前缘都压在机匣里 2mm，接缝不会露。
    """
    out = {}
    z_max = max(z for (z, _) in prof_std)
    y_lo = min(y for (_, y) in prof_std)
    y_hi = max(y for (_, y) in prof_std)
    pad_ctr = (y_lo + y_hi) * 0.5

    def body(name, prof, w, body_mat, pad_t=0.016, pad_w=None, pad_h=None,
             cheek=None, hole=None, cheek_mat=None, default_cheek=False, qd=False):
        p = Part("Stock_" + name)
        main = Part("main")
        main.add(prism(prof, w, axis="x", bevel=0.004, segs=2), body_mat)
        if hole is not None:
            c = Part("cut")
            c.add(prism(hole, w + 0.03, axis="x", bevel=0.0), "port")
            main.cut(c, min_vol=0.35)
        p.merge(main)
        z_lo = min(z for (z, _) in prof)
        span = z_max - z_lo
        z_mid = z_lo + span * 0.47
        rm = _poly_y_range(prof, z_mid)
        y_mid = (rm[0] + rm[1]) * 0.5 if rm else 0.0
        # 侧面加强筋 + 暗槽（有通孔的轻量托不贴，避免把孔遮住）
        if hole is None and span > 0.06 and rm is not None:
            za = z_lo + span * 0.24
            zb = z_lo + span * 0.70
            for s in (-1.0, 1.0):
                p.add(box((s * (w * 0.5 + 0.0006), y_mid, (za + zb) * 0.5),
                          (0.0018, 0.0040, zb - za), bevel=0.0), "port")
                for off in (-0.022, 0.022):
                    p.add(box((s * (w * 0.5 + 0.0008), y_mid + off, z_mid - 0.004),
                              (0.0026, 0.0058, (zb - za) * 0.82), bevel=0.0),
                          body_mat)
        if cheek is not None:
            p.add(box(cheek[0], cheek[1], bevel=0.004), cheek_mat or body_mat)
            if name in ("heavy", "stock_sniper"):
                for dz in (-0.024, 0.0, 0.024):
                    p.add(box((cheek[0][0], cheek[0][1] + cheek[1][1] * 0.5 - 0.0004,
                               cheek[0][2] + dz),
                              (cheek[1][0] * 0.72, 0.0020, 0.0036), bevel=0.0), "port")
        elif default_cheek:
            cz = z_max - 0.050
            rc = _poly_y_range(prof, cz)
            if rc is not None:
                p.add(box((0.0, rc[1] + 0.0055, cz), (w * 0.68, 0.012, 0.072),
                          bevel=0.003, segs=2), body_mat)
                for dz in (-0.020, 0.0, 0.020):
                    p.add(box((0.0, rc[1] + 0.0112, cz + dz),
                              (w * 0.58, 0.0018, 0.0032), bevel=0.0), "port")
        # 背带环 QD 插座（两侧）
        if qd:
            z_q = z_max - 0.030
            rq = _poly_y_range(prof, z_q)
            yq = (rq[0] + rq[1]) * 0.5 if rq else pad_ctr
            for s in (-1.0, 1.0):
                _rivet(p, (s * (w * 0.5 + 0.0010), yq, z_q), axis="x", r=0.0072,
                       h=0.0040, mat="steel_dark")
                _rivet(p, (s * (w * 0.5 + 0.0020), yq, z_q), axis="x", r=0.0036,
                       h=0.0034, mat="port")
        rear = [y for (z, y) in prof if abs(z - z_max) < 1e-6]
        q_lo, q_hi = min(rear), max(rear)
        pw = pad_w or (w + 0.002)
        ph = pad_h or (q_hi - q_lo - 0.002)
        py = (q_lo + q_hi) * 0.5
        # 托底钢板（spacer）+ 橡胶托垫 + 三道横向防滑槽
        p.add(box((0.0, py, z_max + 0.0015), (w + 0.001, max(0.012, ph - 0.010), 0.009),
                  bevel=0.0), "steel_dark")
        p.add(box((0.0, py, z_max + 0.006 + pad_t * 0.5),
                  (pw, ph, pad_t), bevel=0.0024, segs=1), "rubber")
        for i in range(3):
            gy = py - ph * 0.28 + ph * 0.28 * i
            p.add(box((0.0, gy, z_max + 0.006 + pad_t - 0.0008),
                      (pw * 0.78, 0.0030, 0.0020), bevel=0.0), "port")
        if loops and sling_z is not None:
            p.add(tube((-(w * 0.5 + 0.001), pad_ctr - 0.024, sling_z), 0.0075, 0.0045,
                       0.003, axis="x", segs=14), "steel")
        return p

    out["standard"] = body("standard", prof_std, width, mat, default_cheek=True, qd=True)

    light = [(z_max - 0.104, y_hi - 0.004), (z_max - 0.100, y_lo + 0.010),
             (z_max, y_lo + 0.010), (z_max, y_hi - 0.004)]
    out["light"] = body(
        "light", light, width - 0.012, mat, pad_t=0.014,
        hole=[(z_max - 0.092, y_hi - 0.016), (z_max - 0.010, y_hi - 0.016),
              (z_max - 0.010, y_lo + 0.020), (z_max - 0.092, y_lo + 0.020)])

    heavy_prof = [(z, y + (0.004 if y > pad_ctr else -0.004)) for (z, y) in prof_std]
    out["heavy"] = body("heavy", heavy_prof, width + 0.006, mat,
                        cheek=((0.0, y_hi + 0.010, z_max - 0.044),
                               (width * 0.7, 0.020, 0.090)))
    out["heavy"].add(box((0.0, y_lo - 0.006, z_max - 0.030),
                         (width * 0.6, 0.014, 0.048), bevel=0.003), "steel_dark")

    out["stock_carbon"] = body("stock_carbon", prof_std, width - 0.008, "carbon")

    prec = body("stock_precision", prof_std, width + 0.002, mat)
    for z in (z_max - 0.080, z_max - 0.030):
        prec.add(box((0.0, y_hi + 0.008, z), (0.012, 0.026, 0.012), bevel=0.002),
                 "steel_dark")
    prec.add(box((0.0, y_hi + 0.024, z_max - 0.055), (width * 0.7, 0.014, 0.086),
                 bevel=0.004), mat)
    out["stock_precision"] = prec

    sniper = body("stock_sniper", prof_std, width + 0.008, mat,
                  cheek=((0.0, y_hi + 0.030, z_max - 0.052),
                         (width * 0.76, 0.026, 0.100)))
    sniper.add(box((0.0, y_lo - 0.010, z_max - 0.020), (width * 0.5, 0.018, 0.040),
                   bevel=0.003), "steel_dark")
    out["stock_sniper"] = sniper
    return out


# ================================================================ 两脚架
def _bar_xy(part, x0, y0, x1, y1, z, half_w, depth, mat, bevel=0.0015):
    """x-y 平面里两点之间拉一根方料（沿 z 有厚度）：脚架腿、连杆用。"""
    dx = x1 - x0
    dy = y1 - y0
    length = math.hypot(dx, dy)
    ux = dx / length
    uy = dy / length
    px = -uy * half_w
    py = ux * half_w
    prof = [(x0 + px, y0 + py), (x1 + px, y1 + py), (x1 - px, y1 - py), (x0 - px, y0 - py)]
    part.add(prism(prof, depth, axis="z", at=z, bevel=bevel), mat)


def _bipod(part, z, y_top=-0.004, x_top=0.013, x_foot=0.062, y_foot=-0.128,
           leg_mat="steel", clamp_size=(0.032, 0.016, 0.026)):
    """两脚架：夹在枪管下面的夹座 + 两条外撇的腿 + 橡胶脚垫。"""
    part.add(box((0.0, y_top + 0.004, z), clamp_size, bevel=0.003), "steel_dark")
    # 夹座铰链横销 + 两侧锁紧旋钮
    part.add(cyl((0.0, y_top - 0.002, z), 0.0048, clamp_size[0] + 0.008, axis="x",
                 segs=10, bevel=0.0008), "steel")
    for s in (-1.0, 1.0):
        part.add(box((s * 0.0105, y_top + 0.004, z + clamp_size[2] * 0.5 + 0.002),
                     (0.009, 0.010, 0.006), bevel=0.0014, segs=1), "steel")
        _bar_xy(part, s * x_top, y_top, s * x_foot, y_foot, z, 0.0048, 0.010, leg_mat)
        # 腿中段的伸缩套箍（沿腿方向）与上端锁环
        vx = s * (x_foot - x_top)
        vy = y_foot - y_top
        ang = math.degrees(math.atan2(-vx, vy))
        part.add(box((s * (x_top + x_foot) * 0.5, (y_top + y_foot) * 0.5, z),
                     (0.012, 0.016, 0.011), bevel=0.0018, segs=1, rot=(0.0, 0.0, ang)),
                 "steel_dark")
        part.add(box((s * (x_foot + 0.001), y_foot - 0.004, z),
                     (0.020, 0.010, 0.022), bevel=0.002), "rubber")
        part.add(box((s * (x_foot + 0.001), y_foot + 0.030, z),
                     (0.011, 0.012, 0.011), bevel=0.0015), "steel_dark")


# ================================================================ 191 式的上下机匣
def _chassis_191_cn(base, z_rear=0.150, z_front=-0.166, rail_y=0.046, eject_z=0.052,
                    port_y=0.014, up_w=0.050, low_w=0.046, grip_z=0.116,
                    grip_angle=16.0, dust_cover=True, fwd_assist=True,
                    nameplate=True, side_rail=False):
    """191 式的上下机匣 + 握把 + 扳机组 + 快慢机 + 拉机柄。

    上机匣顶面就是导轨基准面（rail_y），护木顶面与之齐平，一条导轨从机匣尾
    贯到护木前端。抛壳窗在右侧真开孔（只对上机匣这一块几何做布尔）。
    """
    upper = Part("upper")
    prof = [(z_rear, 0.030), (z_rear - 0.006, rail_y - 0.004),
            (z_rear - 0.014, rail_y), (z_front + 0.010, rail_y),
            (z_front, rail_y - 0.003), (z_front, 0.012),
            (z_front + 0.018, -0.006), (z_front + 0.030, -0.014), (z_rear, -0.014)]
    upper.add(prism(prof, up_w, axis="x", bevel=0.003, segs=2), "steel")
    cut = Part("cut")
    cut.add(box((up_w * 0.5, port_y, eject_z), (0.014, 0.021, 0.058), bevel=0.0012),
            "port")
    upper.cut(cut, min_vol=0.5)
    base.merge(upper)
    # 抛壳窗里的机框 + 弹壳 + 挡壳板
    base.add(box((up_w * 0.5 - 0.005, port_y, eject_z), (0.009, 0.018, 0.048),
                 bevel=0.001), "steel_dark")
    base.add(cyl((up_w * 0.5 - 0.004, port_y + 0.003, eject_z + 0.032), 0.0048, 0.010,
                 axis="x", segs=12), "brass")
    base.add(box((up_w * 0.5 + 0.001, port_y + 0.014, eject_z - 0.036),
                 (0.005, 0.009, 0.012), bevel=0.0015, rot=(0.0, 0.0, 24.0)), "steel")
    # 上机匣侧面冲压盖板（前后两块，避开抛壳窗）+ 铆钉：压住原先大片高光的三角度
    xp = up_w * 0.5 + 0.0009
    front_prof = [(z_front + 0.022, 0.004), (z_front + 0.022, 0.030),
                  (z_front + 0.040, rail_y - 0.006), (eject_z - 0.040, rail_y - 0.006),
                  (eject_z - 0.040, 0.002), (z_front + 0.036, 0.002)]
    rear_prof = [(eject_z + 0.040, 0.004), (eject_z + 0.040, rail_y - 0.006),
                 (z_rear - 0.018, rail_y - 0.006), (z_rear - 0.006, rail_y - 0.020),
                 (z_rear - 0.006, 0.000), (eject_z + 0.050, -0.004)]
    for s in (-1.0, 1.0):
        for prof_p, zs in ((front_prof, (z_front + 0.034, z_front + 0.084, eject_z - 0.052)),
                           (rear_prof, (eject_z + 0.052, z_rear - 0.022))):
            base.add(prism(prof_p, 0.0024, axis="x", at=s * xp, bevel=0.0008, segs=1),
                     "steel_dark")
            for zz in zs:
                _rivet(base, (s * (xp + 0.0014), rail_y - 0.014, zz), axis="x",
                       r=0.0022, h=0.0016, mat="steel")
    # 抛壳窗下沿/前后挡边 + 抛壳窗后的挡壳凸块
    hx = up_w * 0.5
    base.add(box((hx + 0.0008, port_y - 0.0122, eject_z), (0.0018, 0.0026, 0.064),
                 bevel=0.0006, segs=1), "steel_dark")
    for dz in (-0.0310, 0.0310):
        base.add(box((hx + 0.0008, port_y + 0.001, eject_z + dz),
                     (0.0018, 0.024, 0.0026), bevel=0.0006, segs=1), "steel_dark")
    base.add(prism([(eject_z + 0.032, port_y - 0.008), (eject_z + 0.032, port_y + 0.012),
                    (eject_z + 0.050, port_y + 0.010), (eject_z + 0.044, port_y - 0.008)],
                   0.008, axis="x", at=hx + 0.002, bevel=0.0012, segs=1), "steel_dark")
    # 防尘盖（191 式的翻板盖，盖在抛壳窗上方）
    if dust_cover:
        base.add(box((up_w * 0.5 + 0.0015, port_y + 0.008, eject_z - 0.002),
                     (0.004, 0.022, 0.062), bevel=0.0012, rot=(0.0, 0.0, -6.0)),
                 "steel")
        base.add(box((up_w * 0.5 + 0.0015, port_y + 0.008, eject_z + 0.030),
                     (0.005, 0.010, 0.008), bevel=0.0012), "steel_dark")
    # 上下机匣分解销
    _pin_cn(base, (0.0, -0.018, z_front + 0.020), r=0.0034, h=up_w + 0.006)
    _pin_cn(base, (0.0, -0.018, z_rear - 0.028), r=0.0034, h=up_w + 0.006)
    # 铆钉：上机匣两排
    for s in (-1.0, 1.0):
        for z in (z_front + 0.046, z_front + 0.090, z_rear - 0.020):
            _rivet(base, (s * (up_w * 0.5 + 0.0004), 0.022, z), axis="x",
                   r=0.0026, h=0.002)

    # 下机匣（含弹匣井）
    lower = Part("lower")
    lprof = [(z_rear, -0.014), (z_rear, -0.032), (z_rear - 0.034, -0.038),
             (0.042, -0.038), (0.038, -0.062), (-0.058, -0.062),
             (-0.062, -0.038), (z_front + 0.030, -0.034), (z_front, -0.022),
             (z_front, -0.014)]
    lower.add(prism(lprof, low_w, axis="x", bevel=0.003, segs=2), "steel")
    base.merge(lower)
    # 弹匣井口加厚 + 喇叭口 + 前后斜面加强块
    base.add(prism([(-0.062, -0.062), (0.038, -0.062), (0.042, -0.070),
                    (-0.066, -0.070)], low_w + 0.004, axis="x", bevel=0.0025),
             "steel_dark")
    base.add(box((0.0, -0.052, -0.0635), (low_w + 0.002, 0.024, 0.007),
                 bevel=0.0018, segs=1), "steel_dark")
    base.add(box((0.0, -0.054, 0.0405), (low_w + 0.002, 0.022, 0.007),
                 bevel=0.0018, segs=1), "steel_dark")
    # 下机匣侧面冲压筋 + 弹匣井两侧立筋（两侧对称）
    for s in (-1.0, 1.0):
        base.add(box((s * (low_w * 0.5 + 0.0014), -0.026, -0.012),
                     (0.0028, 0.009, 0.092), bevel=0.0010, segs=1), "steel_dark")
        base.add(box((s * (low_w * 0.5 + 0.0028), -0.026, -0.012),
                     (0.0016, 0.0036, 0.076), bevel=0.0006, segs=1), "steel")
        for zz in (-0.046, 0.020):
            base.add(box((s * (low_w * 0.5 + 0.0024), -0.050, zz),
                         (0.0050, 0.026, 0.011), bevel=0.0014, segs=1), "steel_dark")
    # 握把 + 扳机组
    _grip_cn(base, (0.0, -0.036, grip_z), (0.034, 0.098, 0.046), grip_angle,
             reach=0.010, grooves=3)
    _trigger_cn(base, 0.054, 0.100, -0.032, -0.070)
    base.add(box((0.0, -0.036, 0.034), (0.030, 0.014, 0.020), bevel=0.002),
             "steel_dark")
    # 快慢机（左右各一）：轮毂 + 斜拨杆 + 端钮 + 三档刻线
    for s in (-1.0, 1.0):
        xh = s * (low_w * 0.5 + 0.0018)
        base.add(cyl((xh, -0.016, 0.058), 0.0082, 0.0050, axis="x", segs=12,
                     bevel=0.0008), "steel_dark")
        base.add(box((s * (low_w * 0.5 + 0.0048), -0.025, 0.042), (0.0044, 0.009, 0.028),
                     bevel=0.0012, segs=1, rot=(-24.0, 0.0, 0.0)), "steel_dark")
        base.add(box((s * (low_w * 0.5 + 0.0052), -0.031, 0.031), (0.0062, 0.007, 0.008),
                     bevel=0.0014, segs=1, rot=(-24.0, 0.0, 0.0)), "steel")
        for (dy, dz) in ((0.018, 0.000), (0.013, 0.016), (0.000, 0.022)):
            base.add(box((s * (low_w * 0.5 + 0.0014), -0.004 + dy, 0.058 - dz),
                         (0.0012, 0.0026, 0.0044), bevel=0.0), "steel")
    # 弹匣释放钮 + 空仓挂机拍片
    base.add(box((low_w * 0.5 + 0.002, -0.026, 0.030), (0.006, 0.012, 0.016),
                 bevel=0.0015, segs=1), "steel_dark")
    base.add(box((-low_w * 0.5 - 0.0022, -0.020, 0.044), (0.0044, 0.010, 0.026),
                 bevel=0.0012, segs=1), "steel_dark")
    base.add(box((-low_w * 0.5 - 0.0040, -0.030, 0.028), (0.0038, 0.006, 0.010),
                 bevel=0.0012, segs=1), "steel")
    # 拉机柄（AR 式 T 形，机匣尾）+ 左侧拉柄锁扣
    base.add(box((-up_w * 0.5 - 0.0020, 0.012, z_rear - 0.020), (0.005, 0.010, 0.028),
                 bevel=0.0012, segs=1), "steel_dark")
    base.add(box((0.0, rail_y - 0.006, z_rear - 0.004), (0.050, 0.010, 0.013),
                 bevel=0.002), "steel_dark")
    base.add(box((0.0, rail_y - 0.002, z_rear + 0.012), (0.020, 0.013, 0.022),
                 bevel=0.002), "steel_dark")
    # 辅助推机柄座（191 式的短突起）
    base.add(cyl((up_w * 0.5 + 0.002, 0.024, z_front + 0.034), 0.0055, 0.006,
                 axis="x", segs=12), "steel_dark")
    if fwd_assist:
        base.add(box((up_w * 0.5 + 0.003, 0.014, z_front + 0.070),
                     (0.006, 0.010, 0.014), bevel=0.0015, rot=(0.0, 0.0, 18.0)),
                 "steel_dark")
    # 侧面短导轨座
    if side_rail:
        for s in (-1.0, 1.0):
            base.add(prism([(z_front + 0.030, 0.010), (z_front + 0.096, 0.010),
                            (z_front + 0.096, 0.030), (z_front + 0.030, 0.030)],
                           0.006, axis="x", at=s * (up_w * 0.5 + 0.003),
                           bevel=0.0015, segs=1), "steel_dark")
            # 侧面短导轨的齿块（压在座外侧）
            for i in range(4):
                base.add(box((s * (up_w * 0.5 + 0.0066), 0.020, z_front + 0.040 + i * 0.014),
                             (0.0028, 0.015, 0.0070), bevel=0.0006, segs=1), "steel_dark")
    # 铭牌
    if nameplate:
        _nameplate(base, -(low_w * 0.5 + 0.0012), -0.048, 0.062, w=0.030, h=0.010,
                   side=-1.0)


def _mlok_guard_cn(base, z_front, z_rear, y_c=0.013, w=0.050, h=0.066,
                   cav_r=0.0205, slot_z=None, mat="polymer", rows=3):
    """M-LOK 护木：锥形横截面 + 内腔 + 侧面/底面 M-LOK 长孔（真开孔）。"""
    guard = Part("guard")
    top = y_c + h * 0.5
    bot = y_c - h * 0.5
    prof = [(z_rear, top), (z_rear, bot), (z_front + 0.046, bot + 0.004),
            (z_front, bot + 0.013), (z_front, top - 0.002), (z_front + 0.046, top)]
    guard.add(prism(prof, w, axis="x", bevel=0.004, segs=3), mat)
    cav = Part("cav")
    cav.add(cyl((0.0, y_c + 0.002, (z_front + z_rear) * 0.5), cav_r,
                abs(z_rear - z_front) + 0.040, axis="z", segs=14, bevel=0.0), "port")
    guard.cut(cav)
    if slot_z is None:
        n = 4
        span = abs(z_rear - z_front) - 0.090
        slot_z = [z_rear - 0.048 - span * i / max(n - 1, 1) for i in range(n)]
    slots = Part("slots")
    for z in slot_z:
        for s in (-1.0, 1.0):
            slots.add(box((s * (w * 0.5 - 0.001), y_c + 0.006, z),
                          (0.010, 0.0095, 0.030), bevel=0.0018), "port")
        if rows >= 3:
            slots.add(box((0.0, bot + 0.001, z + 0.020), (0.013, 0.010, 0.030),
                          bevel=0.0018), "port")
    guard.cut(slots, min_vol=0.4)
    base.merge(guard)
    # 后端枪管螺母 + 前端收口环
    base.add(tube((0.0, y_c + 0.001, z_rear - 0.006), cav_r + 0.008, cav_r + 0.0005,
                  0.014, axis="z", segs=16), "steel")
    base.add(tube((0.0, y_c + 0.004, z_front + 0.004), cav_r + 0.006, cav_r + 0.001,
                  0.010, axis="z", segs=16), "steel")
    # 顶部与机匣齐平的导轨
    _rail_cn(base, z_front, z_rear, top - 0.001)
    # 护木侧面的加强筋
    for s in (-1.0, 1.0):
        for z in (z_front + 0.020, z_rear - 0.020):
            base.add(box((s * (w * 0.5 - 0.001), y_c - 0.014, z),
                         (0.004, 0.016, 0.020), bevel=0.0012, segs=1), mat)
        # 后端抗转凸耳（跨接机匣与护木）+ 六角锁紧螺钉
        base.add(box((s * 0.0185, top - 0.004, z_rear + 0.003), (0.011, 0.008, 0.015),
                     bevel=0.0014, segs=1), "steel_dark")
        _rivet(base, (s * 0.0185, top - 0.001, z_rear + 0.005), axis="y", r=0.0028,
               h=0.006, mat="steel")
        # 前端收口环两侧的固定螺钉
        _rivet(base, (s * (cav_r + 0.0045), y_c + 0.008, z_front + 0.004), axis="x",
               r=0.0030, h=0.004, mat="steel_dark")
        # 护木前端两侧的 QD 背带插座（外钢环 + 内暗孔）
        base.add(cyl((s * (w * 0.5 + 0.0008), y_c - 0.010, z_front + 0.022), 0.0062, 0.0032,
                     axis="x", segs=10, bevel=0.0006), "steel_dark")
        base.add(cyl((s * (w * 0.5 + 0.0018), y_c - 0.010, z_front + 0.022), 0.0034, 0.0034,
                     axis="x", segs=8, bevel=0.0004), "port")


def _telescoping_stocks(tube_z0=0.150, tube_len=0.118, tube_y=0.008, width=0.046,
                        mat="polymer", precision=False):
    """191 式的伸缩托：卡箍 + 托体 + 托腮 + 橡胶垫。六个变体。"""
    out = {}
    z0 = tube_z0 + tube_len - 0.048
    z1 = z0 + 0.108
    pad_y = 0.004

    def make(name, prof, w, bmat, pad_t=0.016, cheek=None, cut=None,
             parts_extra=None):
        p = Part("Stock_" + name)
        main = Part("main")
        main.add(prism(prof, w, axis="x", bevel=0.004, segs=2), bmat)
        if cut is not None:
            c = Part("cut")
            c.add(prism(cut, w + 0.03, axis="x", bevel=0.0), "port")
            main.cut(c, min_vol=0.3)
        p.merge(main)
        if cheek is not None:
            p.add(box(cheek[0], cheek[1], bevel=0.004), bmat)
        if parts_extra is not None:
            parts_extra(p)
        # 托体侧面：上下两道凸筋 + 中间暗槽（有通孔的轻量托不贴）
        zm = (z0 + z1) * 0.5 + 0.008
        if cut is None:
            for s in (-1.0, 1.0):
                p.add(box((s * (w * 0.5 + 0.0007), 0.012, zm),
                          (0.0024, 0.0050, 0.048), bevel=0.0010, segs=1), bmat)
                p.add(box((s * (w * 0.5 + 0.0007), -0.018, zm),
                          (0.0024, 0.0050, 0.048), bevel=0.0010, segs=1), bmat)
                p.add(box((s * (w * 0.5 + 0.0006), -0.003, zm),
                          (0.0016, 0.0040, 0.040), bevel=0.0), "port")
        # 两侧 QD 背带插座（外钢环 + 内暗孔）
        for s in (-1.0, 1.0):
            _rivet(p, (s * (w * 0.5 + 0.0010), 0.002, z0 + 0.088), axis="x", r=0.0070,
                   h=0.0040, mat="steel_dark")
            _rivet(p, (s * (w * 0.5 + 0.0020), 0.002, z0 + 0.088), axis="x", r=0.0036,
                   h=0.0034, mat="port")
        # 托腮顶面的三道横向防滑槽
        if cheek is not None:
            for dz in (-0.024, 0.0, 0.024):
                p.add(box((cheek[0][0], cheek[0][1] + cheek[1][1] * 0.5 - 0.0006,
                           cheek[0][2] + dz),
                          (cheek[1][0] * 0.68, 0.0022, 0.0042), bevel=0.0), "port")
        # 锁紧卡箍 + 横向锁销 + 下方的调节扳手
        p.add(box((0.0, tube_y, z0 + 0.006), (w + 0.004, 0.042, 0.020),
                  bevel=0.0020, segs=1), "steel_dark")
        p.add(cyl((0.0, tube_y - 0.024, z0 + 0.006), 0.0045, w + 0.010, axis="x",
                  segs=8, bevel=0.0006), "steel")
        p.add(box((0.0, tube_y - 0.030, z0 + 0.018), (0.012, 0.007, 0.030),
                  bevel=0.0014, segs=1, rot=(14.0, 0.0, 0.0)), "steel_dark")
        # 托底板：深色垫板 + 橡胶托垫 + 三道暗槽
        p.add(box((0.0, pad_y, z1 - 0.002), (w + 0.001, 0.056, 0.008),
                  bevel=0.0020, segs=1), "steel_dark")
        p.add(box((0.0, pad_y, z1 + 0.004 + pad_t * 0.5), (w + 0.002, 0.068, pad_t),
                  bevel=0.0028, segs=1), "rubber")
        for i in range(3):
            p.add(box((0.0, pad_y - 0.030 + 0.020 * i, z1 + 0.004 + pad_t - 0.0006),
                      (w - 0.008, 0.0042, 0.0022), bevel=0.0), "port")
        return p

    std = [(z0, 0.020), (z0, -0.018), (z0 + 0.052, -0.036), (z1 - 0.014, -0.040),
           (z1, -0.032), (z1, 0.032), (z1 - 0.010, 0.042), (z0 + 0.048, 0.034),
           (z0, 0.028)]
    out["standard"] = make("standard", std, width, mat,
                           cheek=((0.0, 0.042, z0 + 0.062), (width * 0.72, 0.016, 0.078)))
    lt = [(z0, 0.016), (z0, -0.014), (z0 + 0.050, -0.030), (z1 - 0.012, -0.028),
          (z1, -0.008), (z1, 0.022), (z0 + 0.046, 0.026)]
    out["light"] = make("light", lt, width - 0.012, mat, pad_t=0.012,
                        cut=[(z0 + 0.030, 0.004), (z0 + 0.052, 0.004),
                             (z0 + 0.058, -0.012), (z0 + 0.026, -0.012)])
    hv = [(z, y + (0.004 if y > 0.0 else -0.005)) for (z, y) in std]
    out["heavy"] = make(
        "heavy", hv, width + 0.008, mat,
        cheek=((0.0, 0.046, z0 + 0.060), (width * 0.8, 0.022, 0.086)),
        parts_extra=lambda p: p.add(box((0.0, -0.046, z0 + 0.050),
                                        (width * 0.6, 0.014, 0.062), bevel=0.003),
                                    "steel_dark"))
    out["stock_carbon"] = make("stock_carbon", std, width - 0.004, "carbon",
                               cheek=((0.0, 0.041, z0 + 0.062),
                                      (width * 0.7, 0.014, 0.076)))

    def prec_extra(p):
        for z in (z0 + 0.040, z0 + 0.092):
            p.add(box((0.0, 0.044, z), (0.012, 0.030, 0.012), bevel=0.002), "steel_dark")
    out["stock_precision"] = make(
        "stock_precision", std, width, mat,
        cheek=((0.0, 0.060, z0 + 0.066), (width * 0.78, 0.016, 0.092)),
        parts_extra=prec_extra)
    out["stock_sniper"] = make(
        "stock_sniper", hv, width + 0.006, mat, pad_t=0.020,
        cheek=((0.0, 0.062, z0 + 0.058), (width * 0.82, 0.024, 0.100)),
        parts_extra=lambda p: p.add(box((0.0, -0.052, z0 + 0.046),
                                        (width * 0.55, 0.020, 0.048), bevel=0.003),
                                    "steel_dark"))
    if precision:
        # 精确射手型：加高可调托腮 + 两侧调节钮 + 托底独脚架接口
        sp = out["standard"]
        sp.add(box((0.0, 0.058, z0 + 0.064), (width * 0.80, 0.022, 0.092),
                   bevel=0.004, segs=1), mat)
        for s in (-1.0, 1.0):
            for zz in (z0 + 0.040, z0 + 0.090):
                sp.add(box((s * (width * 0.5 + 0.0018), 0.048, zz),
                           (0.0050, 0.016, 0.016), bevel=0.0015, segs=1), "steel_dark")
                sp.add(cyl((s * (width * 0.5 + 0.0064), 0.048, zz), 0.0072, 0.0070,
                           axis="x", segs=10, bevel=0.0008), "steel")
        sp.add(box((0.0, -0.050, z0 + 0.050), (width * 0.54, 0.022, 0.050),
                   bevel=0.003, segs=1), "steel_dark")
        sp.add(cyl((0.0, -0.068, z0 + 0.030), 0.0075, 0.028, axis="y", segs=10,
                   bevel=0.0010), "steel_dark")
        sp.add(cyl((0.0, -0.083, z0 + 0.030), 0.0090, 0.008, axis="y", segs=10,
                   bevel=0.0010), "rubber")
    return out


def _folding_stocks(hinge_z=0.146, width=0.044, mat="polymer"):
    """192 式的折叠托：铰链座 + 上下骨架 + 托板。六个变体。"""
    out = {}
    z_a = hinge_z + 0.026
    z_b = hinge_z + 0.142

    def make(name, upper, lower, w, bmat, cheek=None, pad_t=0.016, strut_w=None):
        p = Part("Stock_" + name)
        sw = strut_w or w
        # 铰链座：方块本体 + 上下铰链耳 + 两侧铰链盘与中心销
        p.add(box((0.0, 0.008, hinge_z + 0.012), (0.036, 0.052, 0.040), bevel=0.002,
                  segs=1), "steel_dark")
        p.add(cyl((0.0, 0.030, hinge_z + 0.012), 0.0060, 0.040, axis="x", segs=12,
                  bevel=0.0008), "steel")
        for s in (-1.0, 1.0):
            p.add(cyl((s * 0.0190, 0.026, hinge_z + 0.012), 0.0090, 0.0040, axis="x",
                      segs=12, bevel=0.0008), "steel_dark")
            p.add(cyl((s * 0.0212, 0.026, hinge_z + 0.012), 0.0042, 0.0030, axis="x",
                      segs=8, bevel=0.0006), "steel")
        # 铰链座的锁扣拨片（下前方）+ 锁紧销
        p.add(box((0.0, -0.022, hinge_z + 0.020), (0.016, 0.008, 0.022), bevel=0.0016,
                  segs=1, rot=(-18.0, 0.0, 0.0)), "steel")
        p.add(cyl((0.0, 0.010, hinge_z - 0.006), 0.0036, 0.040, axis="x", segs=8,
                  bevel=0.0006), "steel")
        # 上下骨架：斜面主梁 + 侧面减重暗槽
        for prof in (upper, lower):
            p.add(prism(prof, sw, axis="x", bevel=0.003, segs=2), bmat)
        zm_u = (upper[1][0] + upper[2][0]) * 0.5
        ang_u = math.degrees(math.atan2(upper[2][1] - upper[1][1], upper[2][0] - upper[1][0]))
        ym_u = (upper[1][1] + upper[2][1]) * 0.5 - 0.011
        zm_l = (lower[1][0] + lower[2][0]) * 0.5
        ang_l = math.degrees(math.atan2(lower[2][1] - lower[1][1], lower[2][0] - lower[1][0]))
        ym_l = (lower[1][1] + lower[2][1]) * 0.5 + 0.0075
        # 绕 X 轴正向旋转会把 z 轴压向 -y，所以倾角取反才能贴合骨架斜边
        for s in (-1.0, 1.0):
            p.add(box((s * (sw * 0.5 + 0.0003), ym_u, zm_u),
                      (0.0022, 0.0060, 0.060), bevel=0.0008, segs=1,
                      rot=(-ang_u, 0.0, 0.0)), "port")
            p.add(box((s * (sw * 0.5 + 0.0003), ym_l, zm_l),
                      (0.0022, 0.0070, 0.058), bevel=0.0008, segs=1,
                      rot=(-ang_l, 0.0, 0.0)), "port")
        # 托板连接座（深色钢片 + 六角螺钉）
        p.add(prism([(z_b - 0.010, 0.040), (z_b + 0.014, 0.034), (z_b + 0.016, -0.030),
                     (z_b - 0.008, -0.026)], w + 0.004, axis="x", bevel=0.003), bmat)
        for sy in (0.024, -0.018):
            for s in (-1.0, 1.0):
                _rivet(p, (s * (w * 0.5 + 0.0030), sy, z_b + 0.004), axis="x", r=0.0030,
                       h=0.0030, mat="steel")
        if cheek is not None:
            p.add(box(cheek[0], cheek[1], bevel=0.003, segs=2), bmat)
            for dz in (-0.022, 0.0, 0.022):
                p.add(box((cheek[0][0], cheek[0][1] + cheek[1][1] * 0.5 - 0.0008,
                           cheek[0][2] + dz),
                          (cheek[1][0] * 0.66, 0.0030, 0.0050), bevel=0.0), "port")
        # 托垫：钢垫板 + 倒角橡胶垫 + 三道防滑暗槽
        p.add(box((0.0, 0.002, z_b + 0.015), (w + 0.001, 0.074, 0.007), bevel=0.0020,
                  segs=1), "steel_dark")
        p.add(box((0.0, 0.002, z_b + 0.018 + pad_t * 0.5),
                  (w + 0.002, 0.086, pad_t), bevel=0.0028, segs=1), "rubber")
        for i in range(3):
            p.add(box((0.0, 0.002 - 0.028 + 0.028 * i, z_b + 0.018 + pad_t - 0.0006),
                      (w - 0.010, 0.0060, 0.0024), bevel=0.0), "port")
        return p

    up = [(z_a, 0.030), (z_a + 0.008, 0.042), (z_b - 0.008, 0.036), (z_b + 0.004, 0.030),
          (z_b + 0.004, 0.018), (z_a + 0.008, 0.020)]
    lo = [(z_a, -0.030), (z_a + 0.008, -0.040), (z_b - 0.008, -0.020),
          (z_b + 0.004, -0.012), (z_b + 0.004, -0.002), (z_a + 0.008, -0.018)]
    out["standard"] = make("standard", up, lo, width, mat)
    out["light"] = make("light", up, lo, width - 0.010, mat, pad_t=0.012)
    out["heavy"] = make("heavy", up, lo, width + 0.006, mat,
                        cheek=((0.0, 0.046, z_b - 0.020), (width * 0.7, 0.018, 0.070)))
    out["stock_carbon"] = make("stock_carbon", up, lo, width, "carbon")
    out["stock_precision"] = make(
        "stock_precision", up, lo, width, mat,
        cheek=((0.0, 0.058, z_b - 0.026), (width * 0.76, 0.018, 0.082)))
    out["stock_sniper"] = make(
        "stock_sniper", up, lo, width + 0.004, mat, pad_t=0.020,
        cheek=((0.0, 0.062, z_b - 0.030), (width * 0.8, 0.024, 0.092)))
    return out


def _buffer_tube_cn(base, z0, z1, y=0.008, r=0.0175):
    """缓冲管外露段的细节：铸造端板 + 齿圈螺母 + 限位环 + 齿槽 + 侧面 QD 座。"""
    base.add(tube((0.0, y, z0 + 0.004), r + 0.0060, 0.0050, 0.008, axis="z", segs=16,
                  bevel=0.0008), "steel_dark")
    # 齿圈螺母 + 十二个滚花齿
    base.add(tube((0.0, y, z0 + 0.017), r + 0.0040, r - 0.0010, 0.014, axis="z",
                  segs=14, bevel=0.0008), "steel")
    for i in range(12):
        a = math.radians(30.0 * i)
        base.add(box((math.cos(a) * (r + 0.0044), y + math.sin(a) * (r + 0.0044),
                      z0 + 0.017), (0.0024, 0.0036, 0.011), bevel=0.0,
                     rot=(0.0, 0.0, math.degrees(a))), "steel_dark")
    # 中段限位环 ×2
    for zz in (z0 + 0.052, z0 + 0.084):
        base.add(tube((0.0, y, zz), r + 0.0018, r, 0.007, axis="z", segs=14),
                 "steel_dark")
    # 左侧背带 QD 插座（外环 + 暗孔）
    base.add(cyl((-(r + 0.0005), y - 0.006, z0 + 0.068), 0.0062, 0.0040, axis="x",
                 segs=10, bevel=0.0006), "steel_dark")
    base.add(cyl((-(r + 0.0018), y - 0.006, z0 + 0.068), 0.0034, 0.0034, axis="x",
                 segs=8, bevel=0.0004), "port")
    # 底部背带槽刻线 ×3
    for zz in (z0 + 0.036, z0 + 0.060, z0 + 0.096):
        base.add(box((0.0, y - r - 0.0004, zz), (0.0060, 0.0022, 0.012),
                     bevel=0.0), "port")


# ================================================================ QBZ95-1
def build_qbz95():
    """QBZ95-1：无托步枪。提把式瞄具座、弧形弹匣、短粗消焰器。"""
    parts = []
    anchors = []
    BY = 0.016
    RAIL_Y = 0.070
    MUZZLE_Z = -0.545
    Z_REAR = 0.192

    base = Part("Base")

    # ---- 一体化聚合物枪身（机匣止于 z=0.192，托由 Stock_* 提供）
    _bullpup_body_cn(base, -0.196, Z_REAR, 0.044, 0.100, port_y=0.014, width=0.058)

    # ---- 提把（顶梁 + 短导轨 + 准星/光圈照门）
    _bullpup_handle_cn(base, -0.170, 0.072, RAIL_Y, 0.044, simple_sight=False)

    # ---- 握把 + 扳机护圈一体件
    _bullpup_grip_cn(base, -0.072, 0.006, 0.030)

    # ---- 下护木：95 式的三角截面聚合物护木，侧面散热槽 + 底部指槽真开孔
    hg = Part("hg")
    hg.add(prism([(-0.196, 0.036), (-0.196, -0.020), (-0.250, -0.020),
                  (-0.310, -0.016), (-0.394, -0.004), (-0.394, 0.026),
                  (-0.330, 0.034), (-0.250, 0.036)], 0.050, axis="x",
                 bevel=0.004, segs=3), "polymer")
    slots = Part("slots")
    for i in range(3):
        z = -0.238 - 0.048 * i
        for s in (-1.0, 1.0):
            slots.add(box((s * 0.0245, 0.006, z), (0.008, 0.013, 0.030),
                          bevel=0.0015), "port")
        slots.add(box((0.0, -0.020, z), (0.030, 0.012, 0.024), bevel=0.0015), "port")
    for z in (-0.212, -0.366):
        slots.add(box((0.0, -0.010, z), (0.034, 0.030, 0.008), bevel=0.001), "port")
    hg.cut(slots, min_vol=0.45)
    base.merge(hg)
    # 下护木底面的短附件导轨（前握把的可见安装座）
    _rail_under_cn(base, -0.284, -0.236, -0.0202)
    # 护木前端的收口环 + 枪管螺母
    base.add(tube((0.0, 0.008, -0.396), 0.0225, 0.0130, 0.010, axis="z", segs=16),
             "steel")
    base.add(tube((0.0, 0.014, -0.188), 0.0245, 0.0135, 0.014, axis="z", segs=16),
             "steel")
    # 导气管 + 导气箍（95 的导气箍在护木前端）
    base.add(cyl((0.0, 0.040, -0.292), 0.0082, 0.204, axis="z", segs=14), "steel")
    base.add(box((0.0, 0.020, -0.404), (0.036, 0.050, 0.030), bevel=0.003), "steel")
    base.add(box((0.0, 0.050, -0.404), (0.010, 0.014, 0.012), bevel=0.0015),
             "steel_dark")
    for s in (-1.0, 1.0):
        _rivet(base, (s * 0.0130, 0.020, -0.404), axis="x", r=0.0030, h=0.003)
    # 背带环（护木左侧 / 托体左侧由 Stock_* 给）
    base.add(tube((-0.026, -0.004, -0.344), 0.0075, 0.0045, 0.003, axis="x", segs=12),
             "steel")
    base.add(tube((-0.030, -0.014, -0.210), 0.0075, 0.0045, 0.003, axis="x", segs=12),
             "steel")
    # 枪管
    barrel = [(-0.194, 0.0130), (-0.396, 0.0130), (-0.400, 0.0105), (MUZZLE_Z, 0.0105),
              (MUZZLE_Z, 0.0050), (MUZZLE_Z + 0.028, 0.0050)]
    base.add(lathe(barrel, segs=20, axis="z", origin=(0.0, BY), cap_end=False), "steel")
    # 机匣销 / 分解销
    _pin_cn(base, (0.0, -0.020, -0.150), r=0.0034, h=0.054)
    _pin_cn(base, (0.0, -0.020, 0.020), r=0.0034, h=0.054)
    for s in (-1.0, 1.0):
        _rivet(base, (s * 0.0302, -0.026, 0.150), r=0.0026, h=0.002)
    parts.append(base)

    # ---- 弹匣：5.8mm 弧形匣，插在握把后方的井里
    mag_top = (0.0, -0.050, 0.118)
    m = Part("Mag_standard")
    _mag_cn(m, mag_top, (0.034, 0.118, 0.062), 2.0, curve=7.0, mat="polymer",
            plate_mat="polymer", ribs=2)
    parts.append(m)
    m = Part("Mag_quick")
    _mag_cn(m, mag_top, (0.034, 0.090, 0.062), 2.0, curve=5.0, mat="polymer",
            plate_mat="polymer", ribs=2)
    parts.append(m)
    m = Part("Mag_extended")
    _mag_cn(m, mag_top, (0.034, 0.152, 0.062), 2.0, curve=9.0, mat="polymer",
            plate_mat="polymer", ribs=3)
    parts.append(m)
    m = Part("Mag_drum_45")
    # 鼓面朝前：鼓身从枪口方向看是完整圆盘，供弹颈收窄到匣宽
    _drum_cn(m, mag_top, 0.046, 0.048, tower_h=0.038, tower_d=0.044, tower_w=0.032,
             mat="polymer", plate_mat="steel_dark", axis="z")
    parts.append(m)

    # ---- 枪口装置
    for key, (p, tip) in _muzzles_cn(MUZZLE_Z, BY, 0.0105,
                                     none_pair=_qbz95_hider_cn(MUZZLE_Z, BY)).items():
        parts.append(p)
        anchors.append(Anchor("MuzzleTip_" + key, (0.0, BY, tip)))

    # ---- 托体（模块）：95 的聚合物托，托腮略抬
    stock_prof = [(0.188, 0.048), (0.188, -0.042), (0.244, -0.042),
                  (0.278, -0.034), (0.290, -0.024), (0.290, 0.030),
                  (0.276, 0.044), (0.244, 0.056), (0.188, 0.054)]
    for key, p in _bullpup_stocks(stock_prof, 0.056, "polymer", sling_z=0.268).items():
        parts.append(p)

    # ---- 前握把
    for key, p in _grip_variants_cn(-0.290, -0.020).items():
        parts.append(p)

    anchors.append(Anchor("Anchor_Muzzle", (0.0, BY, MUZZLE_Z - 0.038)))
    anchors.append(Anchor("Anchor_GripRear", (0.0, -0.082, 0.052)))
    anchors.append(Anchor("Anchor_GripFront", (0.0, -0.026, -0.290)))
    anchors.append(Anchor("Anchor_Optic", (0.0, RAIL_Y + 0.0072, -0.050)))
    return parts, anchors


# ================================================================ QJB95-1 班用机枪
def build_qjb95():
    """QJB95-1：无托班用机枪。重枪管 + 两脚架 + 75 发弹鼓（默认弹匣就是弹鼓）。"""
    parts = []
    anchors = []
    BY = 0.016
    RAIL_Y = 0.072
    MUZZLE_Z = -0.680
    Z_REAR = 0.192

    base = Part("Base")

    # ---- 枪身：班机版机匣比步枪略宽、上盖加高（容纳重枪管节套）
    _bullpup_body_cn(base, -0.206, Z_REAR, 0.046, 0.100, port_y=0.014, width=0.060,
                     cover_ribs=(-0.170, -0.020, 0.140))

    # ---- 提把（班机用简易缺口照门）+ 机匣后段的加长导轨
    _bullpup_handle_cn(base, -0.180, 0.074, RAIL_Y, 0.046, simple_sight=True)
    base.add(prism([(0.058, 0.046), (0.152, 0.046), (0.152, 0.066), (0.058, 0.066)],
                   0.030, axis="x", bevel=0.003, segs=2), "polymer")
    _rail_cn(base, 0.060, 0.152, RAIL_Y)
    # 机匣尾的缺口照门
    base.add(box((0.0, RAIL_Y + 0.006, 0.146), (0.024, 0.012, 0.018), bevel=0.002),
             "steel_dark")
    for s in (-1.0, 1.0):
        base.add(box((s * 0.0078, RAIL_Y + 0.014, 0.146), (0.008, 0.016, 0.014),
                     bevel=0.0012), "steel_dark")

    # ---- 握把 + 一体扳机护圈
    _bullpup_grip_cn(base, -0.072, 0.006, 0.030, width=0.060)

    # ---- 下护木：更长的散热护木，密集散热孔
    hg = Part("hg")
    hg.add(prism([(-0.208, 0.038), (-0.208, -0.022), (-0.260, -0.022),
                  (-0.340, -0.018), (-0.420, -0.010), (-0.470, -0.004),
                  (-0.470, 0.028), (-0.400, 0.038), (-0.270, 0.038)],
                 0.056, axis="x", bevel=0.005, segs=3), "polymer")
    slots = Part("slots")
    for i in range(5):
        z = -0.250 - 0.046 * i
        for s in (-1.0, 1.0):
            slots.add(box((s * 0.0272, 0.008, z), (0.009, 0.012, 0.028),
                          bevel=0.0015), "port")
    for i in range(4):
        z = -0.268 - 0.048 * i
        slots.add(box((0.0, -0.024, z), (0.030, 0.010, 0.024), bevel=0.0015), "port")
    hg.cut(slots, min_vol=0.45)
    base.merge(hg)
    # 下护木底面的短附件导轨（前握把的可见安装座）
    _rail_under_cn(base, -0.296, -0.246, -0.0222)
    # 前端收口环 + 重型枪管节套
    base.add(tube((0.0, 0.010, -0.472), 0.0255, 0.0165, 0.012, axis="z", segs=16),
             "steel")
    base.add(tube((0.0, 0.016, -0.198), 0.0275, 0.0170, 0.015, axis="z", segs=16),
             "steel")
    # 导气箍 + 导气管（班机的导气箍更靠前）
    base.add(cyl((0.0, 0.042, -0.300), 0.0090, 0.220, axis="z", segs=14), "steel")
    base.add(box((0.0, 0.020, -0.478), (0.040, 0.056, 0.034), bevel=0.004), "steel")
    base.add(box((0.0, 0.052, -0.478), (0.012, 0.016, 0.014), bevel=0.0015),
             "steel_dark")
    for s in (-1.0, 1.0):
        _rivet(base, (s * 0.0150, 0.020, -0.478), axis="x", r=0.0032, h=0.003)
    # 提把下方的背带环
    base.add(tube((-0.029, 0.000, -0.360), 0.0075, 0.0045, 0.003, axis="x", segs=12),
             "steel")
    # 重枪管（外径 16.5，到 -0.500 再收成 13）
    barrel = [(-0.204, 0.0165), (-0.478, 0.0165), (-0.482, 0.0130), (MUZZLE_Z, 0.0130),
              (MUZZLE_Z, 0.0060), (MUZZLE_Z + 0.034, 0.0060)]
    base.add(lathe(barrel, segs=20, axis="z", origin=(0.0, BY), cap_end=False), "steel")
    # 两脚架（枪管前段下方，紧贴导气箍）
    # 第四轮：y_top 从 -0.012 抬到 -0.005 —— 夹座顶面从 y=0.000 抬到 0.007，
    # 压进枪管下沿（z=-0.508 处枪管外径 13mm，下沿 y=0.003）4mm，不再悬空。
    _bipod(base, -0.508, y_top=-0.005, x_top=0.012, x_foot=0.070, y_foot=-0.140)
    # 销
    _pin_cn(base, (0.0, -0.022, -0.156), r=0.0034, h=0.056)
    _pin_cn(base, (0.0, -0.022, 0.020), r=0.0034, h=0.056)
    for s in (-1.0, 1.0):
        _rivet(base, (s * 0.0312, -0.028, 0.150), r=0.0026, h=0.002)
    parts.append(base)

    # ---- 弹匣：默认是 75 发弹鼓，另配快装匣 / 方形弹箱 / 小鼓
    mag_top = (0.0, -0.050, 0.118)
    m = Part("Mag_standard")
    # 第五轮：鼓面朝前 —— axis="z"，转轴沿枪身前后，从枪口方向看是一整个
    # 144mm 的圆盘、厚度 58mm。tower_h 抬到 0.038，鼓顶落到 y=-0.078，机匣
    # 下沿与鼓顶之间露出一截 16mm 的供弹颈，鼓不再是"黏在机匣下面"；鼓心
    # 停在 z=0.118（弹匣井正中），前后面离握把、托体各留 35mm 以上。
    _drum_cn(m, mag_top, 0.072, 0.058, tower_h=0.038, tower_d=0.048, mat="polymer",
             plate_mat="steel_dark", axis="z", tower_w=0.036)
    parts.append(m)
    m = Part("Mag_quick")
    _mag_cn(m, mag_top, (0.036, 0.090, 0.064), 2.0, curve=5.0, mat="polymer",
            plate_mat="polymer", ribs=2)
    parts.append(m)
    # 扩容弹匣：M249 那种挂在机匣下方的方形弹箱（比普通匣大 3.4 倍）
    m = Part("Mag_extended")
    _mag_box_cn(m, (0.0, -0.050, 0.122), (0.088, 0.118, 0.118), mat="polymer",
                plate_mat="steel_dark", lid_mat="polymer", ribs=3, latches=3)
    parts.append(m)
    m = Part("Mag_drum_45")
    # 小鼓同样鼓面朝前：100mm 圆盘、厚 52mm，鼓心与 75 发鼓同高（鼓顶 -0.078）
    _drum_cn(m, mag_top, 0.050, 0.052, tower_h=0.038, tower_d=0.044, mat="polymer",
             plate_mat="steel_dark", axis="z", tower_w=0.034)
    parts.append(m)

    # ---- 枪口：班机的六槽制退器
    for key, (p, tip) in _muzzles_cn(MUZZLE_Z, BY, 0.0130,
                                     none_pair=_qjb_hider_cn(MUZZLE_Z, BY),
                                     sup_len=0.164, sup_heavy_len=0.224,
                                     sup_r=0.0190, sup_heavy_r=0.0230).items():
        parts.append(p)
        anchors.append(Anchor("MuzzleTip_" + key, (0.0, BY, tip)))

    # ---- 托体：班机托更宽、托腮平直、带托底防滑
    stock_prof = [(0.188, 0.050), (0.188, -0.046), (0.246, -0.046),
                  (0.282, -0.036), (0.294, -0.026), (0.294, 0.032),
                  (0.280, 0.046), (0.248, 0.058), (0.188, 0.056)]
    for key, p in _bullpup_stocks(stock_prof, 0.060, "polymer", sling_z=0.272).items():
        parts.append(p)

    # ---- 前握把
    for key, p in _grip_variants_cn(-0.322, -0.022).items():
        parts.append(p)

    anchors.append(Anchor("Anchor_Muzzle", (0.0, BY, MUZZLE_Z - 0.052)))
    anchors.append(Anchor("Anchor_GripRear", (0.0, -0.084, 0.056)))
    anchors.append(Anchor("Anchor_GripFront", (0.0, -0.028, -0.322)))
    anchors.append(Anchor("Anchor_Optic", (0.0, RAIL_Y + 0.0072, -0.052)))
    return parts, anchors


# ================================================================ QBZ191
def build_qbz191():
    """QBZ191：191 式标准步枪。全长导轨、M-LOK 护木、伸缩可调托、鸟笼消焰器。"""
    parts = []
    anchors = []
    BY = 0.016
    RAIL_Y = 0.046
    MUZZLE_Z = -0.635
    Z_REAR = 0.150

    base = Part("Base")
    _chassis_191_cn(base, z_rear=Z_REAR, z_front=-0.166, rail_y=RAIL_Y, eject_z=0.052)
    # 上机匣顶面贯通导轨（机匣段）
    _rail_cn(base, -0.170, Z_REAR, RAIL_Y)

    # ---- M-LOK 护木
    _mlok_guard_cn(base, -0.432, -0.166, y_c=0.013, w=0.050, h=0.066, cav_r=0.0205,
                   slot_z=[-0.212, -0.264, -0.316, -0.368])
    # 护木前段的底置皮卡汀尼短轨（与 M-LOK 孔错开，前握把的安装座）
    _rail_under_cn(base, -0.378, -0.320, -0.0208)

    # ---- 导气箍 + 导气管
    base.add(box((0.0, 0.018, -0.444), (0.038, 0.054, 0.030), bevel=0.003), "steel")
    base.add(box((0.0, 0.048, -0.444), (0.012, 0.014, 0.014), bevel=0.0015),
             "steel_dark")
    base.add(cyl((0.0, 0.040, -0.352), 0.0072, 0.150, axis="z", segs=14), "steel_dark")

    # ---- 枪管（自由浮动，前段外露）
    barrel = [(-0.168, 0.0130), (-0.300, 0.0122), (-0.430, 0.0122), (-0.434, 0.0104),
              (MUZZLE_Z, 0.0104), (MUZZLE_Z, 0.0050), (MUZZLE_Z + 0.030, 0.0050)]
    base.add(lathe(barrel, segs=20, axis="z", origin=(0.0, BY), cap_end=False), "steel")
    # 前背带环
    base.add(tube((-0.026, 0.002, -0.404), 0.0075, 0.0045, 0.003, axis="x", segs=12),
             "steel")
    for s in (-1.0, 1.0):
        _rivet(base, (s * 0.0252, -0.026, 0.140), r=0.0026, h=0.002)
    parts.append(base)

    # ---- 缓冲管 + 枪托
    base.add(lathe([(0.138, 0.0195), (0.158, 0.0195), (0.160, 0.0175), (0.262, 0.0165),
                    (0.264, 0.0150)], segs=16, axis="z", origin=(0.0, 0.008)),
             "steel_dark")
    _buffer_tube_cn(base, 0.138, 0.264, y=0.008, r=0.0175)
    for key, p in _telescoping_stocks(0.150, 0.116, 0.008, 0.046, "polymer").items():
        parts.append(p)

    # ---- 弹匣
    mag_top = (0.0, -0.056, -0.010)
    m = Part("Mag_standard")
    _mag_cn(m, mag_top, (0.038, 0.168, 0.062), 4.0, curve=7.0, mat="polymer",
            plate_mat="polymer", ribs=2)
    parts.append(m)
    m = Part("Mag_quick")
    _mag_cn(m, mag_top, (0.038, 0.120, 0.062), 4.0, curve=5.0, mat="polymer",
            plate_mat="polymer", ribs=2)
    parts.append(m)
    m = Part("Mag_extended")
    _mag_cn(m, mag_top, (0.038, 0.212, 0.062), 4.0, curve=8.0, mat="polymer",
            plate_mat="polymer", ribs=3)
    parts.append(m)
    m = Part("Mag_drum_60")
    # 鼓面朝前（axis="z"）：枪口正视是 124mm 完整圆盘，供弹颈收窄到匣宽
    _drum_cn(m, mag_top, 0.062, 0.052, tower_h=0.044, tower_d=0.048, tower_w=0.036,
             mat="polymer", plate_mat="steel_dark", axis="z")
    parts.append(m)

    # ---- 枪口
    for key, (p, tip) in _muzzles_cn(MUZZLE_Z, BY, 0.0104,
                                     none_pair=_birdcage_cn(MUZZLE_Z, BY)).items():
        parts.append(p)
        anchors.append(Anchor("MuzzleTip_" + key, (0.0, BY, tip)))

    # ---- 前握把
    for key, p in _grip_variants_cn(-0.300, -0.019).items():
        parts.append(p)

    anchors.append(Anchor("Anchor_Muzzle", (0.0, BY, MUZZLE_Z - 0.054)))
    anchors.append(Anchor("Anchor_GripRear", (0.0, -0.086, 0.130)))
    anchors.append(Anchor("Anchor_GripFront", (0.0, -0.024, -0.300)))
    anchors.append(Anchor("Anchor_Optic", (0.0, RAIL_Y + 0.0072, 0.030)))
    return parts, anchors


# ================================================================ QBZ192
def build_qbz192():
    """QBZ192：短管步枪。护木短、枪口离机匣近、折叠托、短鸟笼消焰器。"""
    parts = []
    anchors = []
    BY = 0.016
    RAIL_Y = 0.046
    MUZZLE_Z = -0.505
    Z_REAR = 0.150

    base = Part("Base")
    _chassis_191_cn(base, z_rear=Z_REAR, z_front=-0.166, rail_y=RAIL_Y, eject_z=0.048,
                    grip_z=0.112, side_rail=True)
    _rail_cn(base, -0.170, Z_REAR, RAIL_Y)

    # ---- 短护木（3 组 M-LOK）
    _mlok_guard_cn(base, -0.318, -0.166, y_c=0.013, w=0.050, h=0.066, cav_r=0.0200,
                   slot_z=[-0.206, -0.248, -0.290])
    # 短护木底面的短附件轨（与前握把同轴）
    _rail_under_cn(base, -0.274, -0.218, -0.0208)

    # ---- 短行程活塞的导气箍（紧贴护木前端）
    base.add(box((0.0, 0.018, -0.330), (0.036, 0.050, 0.028), bevel=0.003), "steel")
    base.add(box((0.0, 0.044, -0.330), (0.011, 0.012, 0.012), bevel=0.0015),
             "steel_dark")

    # ---- 短粗枪管
    barrel = [(-0.168, 0.0128), (-0.340, 0.0120), (MUZZLE_Z, 0.0102),
              (MUZZLE_Z, 0.0050), (MUZZLE_Z + 0.026, 0.0050)]
    base.add(lathe(barrel, segs=20, axis="z", origin=(0.0, BY), cap_end=False), "steel")
    # 短管前段的枪管箍（导气箍前方）与枪管根部定位环
    base.add(tube((0.0, BY, -0.356), 0.0156, 0.0118, 0.010, axis="z", segs=14,
                  bevel=0.0008), "steel_dark")
    base.add(tube((0.0, BY, -0.340), 0.0150, 0.0118, 0.006, axis="z", segs=14,
                  bevel=0.0006), "steel")
    base.add(tube((-0.026, 0.002, -0.300), 0.0070, 0.0042, 0.003, axis="x", segs=12),
             "steel")
    for s in (-1.0, 1.0):
        _rivet(base, (s * 0.0252, -0.026, 0.140), r=0.0026, h=0.002)
    # 机匣尾的折叠托铰链座（折叠托本身在 Stock_* 里）
    base.add(box((0.0, 0.006, Z_REAR + 0.008), (0.040, 0.048, 0.022), bevel=0.003),
             "steel_dark")
    base.add(cyl((0.0, 0.026, Z_REAR + 0.010), 0.0075, 0.036, axis="x", segs=12,
                 bevel=0.0008), "steel")
    base.add(box((0.0, -0.016, Z_REAR + 0.020), (0.018, 0.008, 0.014), bevel=0.0015,
                 segs=1, rot=(20.0, 0.0, 0.0)), "steel")
    parts.append(base)

    # ---- 折叠托
    for key, p in _folding_stocks(Z_REAR, 0.044, "polymer").items():
        parts.append(p)

    # ---- 弹匣
    mag_top = (0.0, -0.056, -0.010)
    m = Part("Mag_standard")
    _mag_cn(m, mag_top, (0.038, 0.128, 0.062), 4.0, curve=6.0, mat="polymer",
            plate_mat="polymer", ribs=2)
    parts.append(m)
    m = Part("Mag_quick")
    _mag_cn(m, mag_top, (0.038, 0.092, 0.062), 4.0, curve=4.0, mat="polymer",
            plate_mat="polymer", ribs=2)
    parts.append(m)
    m = Part("Mag_extended")
    _mag_cn(m, mag_top, (0.038, 0.176, 0.062), 4.0, curve=7.0, mat="polymer",
            plate_mat="polymer", ribs=3)
    parts.append(m)
    m = Part("Mag_drum_60")
    # 鼓面朝前（axis="z"）：枪口正视是 120mm 完整圆盘
    _drum_cn(m, mag_top, 0.060, 0.052, tower_h=0.042, tower_d=0.048, tower_w=0.036,
             mat="polymer", plate_mat="steel_dark", axis="z")
    parts.append(m)

    # ---- 枪口：短鸟笼，只有 4 槽
    for key, (p, tip) in _muzzles_cn(MUZZLE_Z, BY, 0.0102,
                                     none_pair=_birdcage_cn(MUZZLE_Z, BY, slots=4,
                                                           length=0.040),
                                     sup_len=0.126, sup_heavy_len=0.180,
                                     sup_r=0.0166, sup_heavy_r=0.0200).items():
        parts.append(p)
        anchors.append(Anchor("MuzzleTip_" + key, (0.0, BY, tip)))

    for key, p in _grip_variants_cn(-0.246, -0.019).items():
        parts.append(p)

    anchors.append(Anchor("Anchor_Muzzle", (0.0, BY, MUZZLE_Z - 0.046)))
    anchors.append(Anchor("Anchor_GripRear", (0.0, -0.084, 0.126)))
    anchors.append(Anchor("Anchor_GripFront", (0.0, -0.024, -0.246)))
    anchors.append(Anchor("Anchor_Optic", (0.0, RAIL_Y + 0.0072, 0.030)))
    return parts, anchors


# ================================================================ QBU191
def build_qbu191():
    """QBU191：精确射手步枪。长重枪管 + 4 倍镜座（不带两脚架）、高托腮伸缩托。

    外露枪管 0.320m（护木前端 -0.478 → 枪口 -0.790），QBZ191 只有 0.203m —— 一眼分得出长短。
    镜座是一整块压条：底面压在导轨齿顶，顶面就是 Anchor_Optic 的高度（SCOPE_TOP），
    整把枪的瞄具基座只有一个高度，不会再出现一层压一层的粗块。
    """
    parts = []
    anchors = []
    BY = 0.016
    RAIL_Y = 0.046
    MUZZLE_Z = -0.790
    Z_REAR = 0.152
    RAIL_TOP = RAIL_Y + 0.0072      # 导轨齿顶，镜座底面就压在它上面
    SCOPE_TOP = RAIL_Y + 0.030      # 镜座顶面 = Anchor_Optic 的高度

    base = Part("Base")
    _chassis_191_cn(base, z_rear=Z_REAR, z_front=-0.180, rail_y=RAIL_Y, eject_z=0.050,
                    up_w=0.052, low_w=0.048, grip_z=0.118, grip_angle=18.0)
    _rail_cn(base, -0.184, Z_REAR, RAIL_Y)

    # ---- 长护木（5 组 M-LOK，精射的护木前段加粗）
    _mlok_guard_cn(base, -0.470, -0.180, y_c=0.012, w=0.052, h=0.068, cav_r=0.0225,
                   slot_z=[-0.214, -0.258, -0.302, -0.346, -0.390])

    # ---- 导气箍（实枪 QBU191 不带两脚架，这里也就不建）
    base.add(box((0.0, 0.020, -0.484), (0.038, 0.056, 0.032), bevel=0.003), "steel")
    base.add(box((0.0, 0.050, -0.484), (0.012, 0.014, 0.014), bevel=0.0015),
             "steel_dark")

    # ---- 重枪管：外露段 0.320m，明显长于 QBZ191 的 0.203m
    barrel = [(-0.182, 0.0148), (-0.474, 0.0148), (-0.478, 0.0138),
              (MUZZLE_Z, 0.0138), (MUZZLE_Z, 0.0062), (MUZZLE_Z + 0.034, 0.0062)]
    base.add(lathe(barrel, segs=20, axis="z", origin=(0.0, BY), cap_end=False), "steel")
    # ---- 两脚架：夹在导气箍前方的重枪管下（y_top=-0.004 压进枪管下沿）
    _bipod(base, -0.530, y_top=-0.004, x_top=0.012, x_foot=0.066, y_foot=-0.142)
    # 枪管护箍：三道加强环沿枪管均布
    for z in (-0.530, -0.600, -0.670):
        base.add(tube((0.0, BY, z), 0.0166, 0.0136, 0.008,
                      axis="z", segs=16), "steel_dark")
    # 外露段末端的纵向散热槽
    for i in range(6):
        a = math.radians(30.0 + 60.0 * i)
        base.add(box((0.0128 * math.cos(a), BY + 0.0128 * math.sin(a), -0.740),
                     (0.0026, 0.0034, 0.084), bevel=0.0,
                     rot=(0.0, 0.0, math.degrees(a) - 90.0)), "port")
    # 前背带环
    base.add(tube((-0.027, 0.004, -0.436), 0.0075, 0.0045, 0.003, axis="x", segs=12),
             "steel")

    # ---- 4 倍镜座：一整块压条建在导轨上，只建座不建镜片
    #      底面压导轨齿顶，顶面固定在 SCOPE_TOP —— 全枪瞄具基座只有这一个高度。
    sz0, sz1 = -0.108, 0.064
    base.add(prism([
        (sz0, RAIL_TOP), (sz1, RAIL_TOP),
        (sz1, RAIL_TOP + 0.008), (sz1 - 0.016, RAIL_TOP + 0.008),
        (sz1 - 0.016, SCOPE_TOP - 0.008), (sz1 - 0.034, SCOPE_TOP - 0.008),
        (sz1 - 0.034, SCOPE_TOP), (sz0 + 0.034, SCOPE_TOP),
        (sz0 + 0.034, SCOPE_TOP - 0.008), (sz0 + 0.016, SCOPE_TOP - 0.008),
        (sz0 + 0.016, RAIL_TOP + 0.008), (sz0, RAIL_TOP + 0.008),
    ], 0.032, axis="x", bevel=0.0022, segs=2), "steel_dark")
    # 镜座顶面的压紧螺钉（都在同一高度）+ 中缝暗线
    for z in (-0.052, -0.002):
        base.add(cyl((0.0, SCOPE_TOP + 0.0022, z), 0.0042, 0.0044, axis="z",
                     segs=10, bevel=0.0), "steel")
    base.add(box((0.0, SCOPE_TOP - 0.0004, -0.027), (0.0060, 0.0014, 0.094),
                 bevel=0.0), "port")
    # 镜座两侧的夹紧钢板 + 六角锁紧螺母 + 前后两处后坐限位块
    ym = (RAIL_TOP + SCOPE_TOP) * 0.5
    for s in (-1.0, 1.0):
        base.add(box((s * 0.0168, ym, (sz0 + sz1) * 0.5), (0.0040, SCOPE_TOP - RAIL_TOP - 0.008,
                          sz1 - sz0 - 0.016), bevel=0.0014, segs=1), "steel_dark")
        for z in (-0.080, -0.014, 0.040):
            base.add(cyl((s * 0.0196, RAIL_TOP + 0.009, z), 0.0040, 0.0042, axis="x",
                         segs=10, bevel=0.0006), "steel")
        for z in (-0.092, 0.050):
            base.add(box((s * 0.0136, RAIL_TOP + 0.002, z), (0.0050, 0.012, 0.014),
                         bevel=0.0012, segs=1), "steel")
    for s in (-1.0, 1.0):
        _rivet(base, (s * 0.0254, -0.026, 0.142), r=0.0026, h=0.002)
    parts.append(base)

    # ---- 缓冲管 + 高托腮伸缩托（精射型：加高可调托腮 + 调节钮 + 托底独脚架接口）
    base.add(lathe([(0.140, 0.0200), (0.162, 0.0200), (0.164, 0.0180), (0.268, 0.0170),
                    (0.270, 0.0155)], segs=16, axis="z", origin=(0.0, 0.008)),
             "steel_dark")
    _buffer_tube_cn(base, 0.140, 0.270, y=0.008, r=0.0188)
    for key, p in _telescoping_stocks(0.152, 0.120, 0.008, 0.048, "polymer",
                                      precision=True).items():
        parts.append(p)

    # ---- 弹匣（5.8mm 加长匣）
    mag_top = (0.0, -0.058, -0.012)
    m = Part("Mag_standard")
    _mag_cn(m, mag_top, (0.038, 0.186, 0.064), 5.0, curve=8.0, mat="polymer",
            plate_mat="polymer", ribs=2)
    parts.append(m)
    m = Part("Mag_quick")
    _mag_cn(m, mag_top, (0.038, 0.126, 0.064), 5.0, curve=5.0, mat="polymer",
            plate_mat="polymer", ribs=2)
    parts.append(m)
    m = Part("Mag_extended")
    _mag_cn(m, mag_top, (0.038, 0.230, 0.064), 5.0, curve=9.0, mat="polymer",
            plate_mat="polymer", ribs=3)
    parts.append(m)
    m = Part("Mag_drum_60")
    # 鼓面朝前（axis="z"）：枪口正视是 128mm 完整圆盘
    _drum_cn(m, mag_top, 0.064, 0.054, tower_h=0.046, tower_d=0.050, tower_w=0.036,
             mat="polymer", plate_mat="steel_dark", axis="z")
    parts.append(m)

    # ---- 枪口：三槽精射消焰器
    for key, (p, tip) in _muzzles_cn(MUZZLE_Z, BY, 0.0138,
                                     none_pair=_birdcage_cn(MUZZLE_Z, BY, r_out=0.0152,
                                                           slots=3,
                                                           length=0.054, crown=0.010),
                                     sup_len=0.178, sup_heavy_len=0.218,
                                     sup_r=0.0185, sup_heavy_r=0.0222).items():
        parts.append(p)
        anchors.append(Anchor("MuzzleTip_" + key, (0.0, BY, tip)))

    for key, p in _grip_variants_cn(-0.330, -0.020).items():
        parts.append(p)

    anchors.append(Anchor("Anchor_Muzzle", (0.0, BY, MUZZLE_Z - 0.060)))
    anchors.append(Anchor("Anchor_GripRear", (0.0, -0.088, 0.132)))
    anchors.append(Anchor("Anchor_GripFront", (0.0, -0.026, -0.330)))
    anchors.append(Anchor("Anchor_Optic", (0.0, RAIL_Y + 0.030, -0.020)))
    return parts, anchors


# ================================================================ 导出
BUILDERS = {
    "qbz95": build_qbz95,
    "qjb95": build_qjb95,
    "qbz191": build_qbz191,
    "qbz192": build_qbz192,
    "qbu191": build_qbu191,
}


if __name__ == "__main__":
    # gen_weapons.main() 按 BUILDERS 里的 id 找 builder，导出到 assets/weapons/<id>.glb
    import gen_weapons as _gen

    _gen.BUILDERS.update(BUILDERS)
    _gen.main()

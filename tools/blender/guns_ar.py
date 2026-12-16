"""AR / 精确射手步枪家族的建模代码（HK416 / SCAR-L / G36C / FN FAL / SIG MCX）。

坐标、节点命名、材质名全部沿用 tools/blender/gen_weapons.py 的约定：
x 右、y 上、z 朝后，枪口朝 -z，单位米。长度不乘 def.model_len —— Godot 侧会
把整把枪沿 z 拉伸（weapon_model._build_glb），所以导轨高度、枪管轴高度、枪口 z、
弹匣井位置、握点全部保持旧程序化模型（scripts/weapons/weapon_model.gd）的基准。

各枪基准：
    hk416 / hk416x / scar_l / mcx   导轨 0.044  枪管轴 0.016  枪口 -0.548 / -0.560
    g36c                            导轨 0.0555 枪管轴 0.016  枪口 -0.548
    fal                             导轨 0.055  枪管轴 0.016  枪口 -0.600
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


def _bx(p, c, s, mat="steel", bev=0.0012, seg=1, rot=None):
    """加一个倒角方块。小细节统一 seg=1，省下的面留给主体轮廓。"""
    if rot is None:
        p.add(box(c, s, bevel=bev, segs=seg), mat)
    else:
        p.add(box(c, s, bevel=bev, segs=seg, rot=rot), mat)


def _supp(z0, by, heavy=False):
    """轻量消音器（12 段）：替代库里的 32 段版本，长度与出弹口 z 和库里一致。

    普通型 ln=0.148，重型 ln=0.210，端盖最前点分别在 z0-0.160 / z0-0.222。
    """
    p = Part("Muzzle_muzzle_supp_heavy" if heavy else "Muzzle_suppressor")
    r = 0.0204 if heavy else 0.0174
    ln = 0.210 if heavy else 0.148
    segs = 12
    prof = [(z0 - 0.006, 0.0105), (z0 - 0.018, r), (z0 - ln, r), (z0 - ln - 0.006, r - 0.0018)]
    p.add(lathe(prof, segs=segs, axis="z", origin=(0.0, by), closed=False,
                cap_start=True, cap_end=False), "steel_dark")
    p.add(tube((0.0, by, z0 - ln - 0.006), r - 0.0018, 0.0052, 0.010, axis="z",
               segs=segs, bevel=0.0006), "steel_dark")
    # 拧在枪口上的滚花座套
    p.add(lathe([(z0 - 0.020, r + 0.0022), (z0 - 0.048, r + 0.0022), (z0 - 0.052, r + 0.0006)],
                segs=segs, axis="z", origin=(0.0, by), cap_start=True, cap_end=True), "steel")
    # 筒身上的加强箍
    for k in range(3 if heavy else 2):
        zc = z0 - (0.086 if heavy else 0.070) - 0.050 * k
        p.add(tube((0.0, by, zc), r + 0.0016, r - 0.0012, 0.0050, axis="z", segs=segs,
                   bevel=0.0005), "steel_dark")
    # 两侧扳手平面
    for zc in (z0 - 0.034, z0 - ln + 0.018):
        for s in (-1.0, 1.0):
            _bx(p, (s * (r + 0.0010), by, zc), (0.0036, 0.012, 0.014), "steel_dark", bev=0.0010, seg=1)
    return p, z0 - ln - 0.012


def _muzzles(z0, by, barrel_r, none_part=None, none_tip=None, none_style="thread"):
    """枪口变体全集：库函数生成全套，两个消音器换成轻量版；
    "none"（原厂枪口）可换成这把枪自己的。"""
    out = build_muzzle_variants(z0, by, barrel_r=barrel_r, none_style=none_style)
    for key, heavy in (("suppressor", False), ("muzzle_supp_heavy", True)):
        old = out.get(key)
        if old is not None:
            _dispose(old[0])
        out[key] = _supp(z0, by, heavy=heavy)
    # 库里的制退器 / 补偿器 / 鸟笼是 24~32 段高面数件，统一换成 16 段真开槽轻量版
    for key, rr, ll in (("flash_hider", 0.0110, 0.056), ("compensator", 0.0124, 0.062),
                        ("muzzle_brake", 0.0132, 0.064)):
        old = out.get(key)
        if old is not None:
            _dispose(old[0])
        out[key] = _birdcage(z0, by, name="Muzzle_" + key, r=rr, ln=ll)
    if none_part is not None:
        old = out.pop("none", None)
        if old is not None:
            _dispose(old[0])
        out["none"] = (none_part, none_tip)
    return out


def _birdcage(z0, by, name="Muzzle_none", r=0.0110, ln=0.052):
    """A2 式鸟笼消焰器：中段 5 条真开槽 + 前环 + 后锁环。返回 (Part, 出弹口 z)。"""
    p = Part(name)
    body = Part("body")
    body.add(tube((0.0, by, z0 - 0.025), r, 0.0044, 0.044, axis="z", segs=16, bevel=0.0004), "steel")
    c = Part("cut")
    for i in range(5):
        a_deg = 90.0 + 72.0 * i
        a = math.radians(a_deg)
        c.add(box((0.0132 * math.cos(a), by + 0.0132 * math.sin(a), z0 - 0.025),
                  (0.0050, 0.0064, 0.026), bevel=0.0, rot=(0.0, 0.0, a_deg - 90.0)), "port")
    body.cut(c)
    p.merge(body)
    p.add(tube((0.0, by, z0 - ln + 0.003), r + 0.0012, 0.0048, 0.006, axis="z", segs=16,
               bevel=0.0006), "steel")
    p.add(tube((0.0, by, z0 - 0.005), r + 0.0014, 0.0048, 0.010, axis="z", segs=16,
               bevel=0.0008), "steel_dark")
    return p, z0 - ln


def _drum(m, top, radius, width, tower_h=0.052, tower_d=0.054, mat="polymer",
          plate_mat="steel_dark", axis="z"):
    """轻量弹鼓：与库里 mag_drum 同位置同体积，圆面 18 段（库 32/28 段），省一半面。"""
    t = L.Vector(top)
    m.add(box((0.0, t.y - tower_h * 0.5 + 0.008, t.z), (tower_d * 0.9, tower_h + 0.016, tower_d),
              bevel=0.003, segs=1), mat)
    half = radius if axis == "z" else width * 0.5
    c = L.Vector((0.0, t.y - tower_h - half + 0.010, t.z))
    ax = {"x": L.Vector((1.0, 0.0, 0.0)), "y": L.Vector((0.0, 1.0, 0.0)), "z": L.Vector((0.0, 0.0, 1.0))}[axis]
    m.add(cyl(tuple(c), radius, width, axis=axis, segs=18, bevel=0.003), mat)
    for s in (-1.0, 1.0):
        m.add(cyl(tuple(c + ax * (s * (width * 0.5 + 0.001))), radius * 0.72, 0.004, axis=axis,
                  segs=16, bevel=0.0010), plate_mat)
        m.add(cyl(tuple(c + ax * (s * (width * 0.5 + 0.003))), radius * 0.16, 0.004, axis=axis,
                  segs=8, bevel=0.0008), "accent")
        for k in range(4):
            a = math.radians(45.0 + 90.0 * k)
            if axis == "z":
                pos = (c.x + radius * 0.44 * math.cos(a), c.y + radius * 0.44 * math.sin(a),
                       c.z + s * (width * 0.5 + 0.0035))
            else:
                pos = (c.x + s * (width * 0.5 + 0.0035), c.y + radius * 0.44 * math.cos(a),
                       c.z + radius * 0.44 * math.sin(a))
            m.add(cyl(pos, 0.0042, 0.0030, axis=axis, segs=6, bevel=0.0), "steel")
    m.add(tube(tuple(c), radius + 0.002, radius - 0.004, width * 0.34, axis=axis, segs=18, bevel=0.0), mat)


def _mags(mag_top, standard, quick, extended, drum_mat="polymer"):
    """五个弹匣变体：标准 / 快拔 / 扩容 / 两种弹鼓（鼓身轴线朝前后）。"""
    out = []
    for name, spec in (("standard", standard), ("quick", quick), ("extended", extended)):
        w, h, d, angle, curve, mat, ribs = spec
        m = Part("Mag_" + name)
        mag_stick(m, mag_top, (w, h, d), angle, curve=curve, mat=mat, ribs=ribs)
        out.append(m)
    for name, radius, width in (("drum_45", 0.043, 0.046), ("drum_60", 0.060, 0.056)):
        m = Part("Mag_" + name)
        _drum(m, mag_top, radius, width, tower_h=0.052, tower_d=0.054, mat=drum_mat, axis="z")
        out.append(m)
    return out


def _slot_rail(part, center, size, z_list, half_z, mat="steel"):
    """一条开了槽的侧/底导轨：先单独建几何再 cut，最后并回主体。"""
    r = Part("rail")
    r.add(box(center, size, bevel=0.0006, segs=1), mat)
    c = Part("cut")
    for z in z_list:
        c.add(box((center[0], center[1], z),
                  (size[0] + 0.02, size[1] + 0.02, half_z), bevel=0.0), "port")
    r.cut(c)
    part.merge(r)


def _screw_pair(p, y, zs, x, r=0.0026, h=0.0030, mat="steel_dark"):
    for z in zs:
        for s in (-1.0, 1.0):
            add_screw(p, (s * x, y, z), axis="x", r=r, h=h, mat=mat)


# ================================================================ HK416 枪托族
def _hk_stock(name, mat, w=0.044, pad_h=0.0, cheek=0.0, style="slot", skin=None):
    """HK416 伸缩托的单个变体：托体 + 真开轻量化孔 + 橡胶托垫 + 锁紧套环 + QD 座。"""
    p = Part(name)
    prof = [(0.196, 0.033), (0.205, 0.049), (0.300, 0.054), (0.344, 0.050),
            (0.354, 0.034), (0.354, -0.030), (0.336, -0.048), (0.302, -0.040),
            (0.246, -0.024), (0.198, -0.022)]
    body = Part("body")
    body.add(prism(prof, w, axis="x", bevel=0.0045, segs=2), mat)
    c = Part("cut")
    if style == "holes":
        for zc in (0.274, 0.310):
            c.add(cyl((0.0, 0.006, zc), 0.0125, w + 0.02, axis="x", segs=14, bevel=0.0), "port")
    else:
        hole = [(0.258, 0.024), (0.322, 0.024), (0.322, -0.010), (0.286, -0.010)]
        c.add(prism(hole, w + 0.02, axis="x", bevel=0.0), "port")
    body.cut(c, min_vol=0.5)
    p.merge(body)
    # 可调贴腮板
    if cheek > 0.0:
        _bx(p, (0.0, 0.055 + cheek * 0.5, 0.270), (w - 0.008, cheek, 0.092), "rubber", bev=0.003, seg=1)
    # 托垫 + 防滑横肋
    _bx(p, (0.0, -0.004, 0.356), (w + 0.003, 0.082 + pad_h, 0.010), "rubber", bev=0.003, seg=1)
    for i in range(3):
        p.add(box((0.0, -0.028 + 0.024 * i, 0.3614), (w - 0.010, 0.0048, 0.0020), bevel=0.0), "rubber")
    # 套在缓冲管上的锁紧套 + 锁环
    sleeve_mat = "steel_dark" if mat != "carbon" else "carbon"
    p.add(tube((0.0, 0.010, 0.214), 0.0224, 0.0148, 0.030, axis="z", segs=12, bevel=0.0), sleeve_mat)
    p.add(tube((0.0, 0.010, 0.231), 0.0238, 0.0200, 0.006, axis="z", segs=12, bevel=0.0), "steel")
    # 托底调节扳手
    p.add(box((0.0, -0.015, 0.222), (min(0.030, w - 0.008), 0.010, 0.036), bevel=0.002, segs=1), "steel_dark")
    p.add(cyl((0.0, -0.016, 0.208), 0.0044, min(0.032, w - 0.006), axis="x", segs=10, bevel=0.0), "steel_dark")
    # 双侧 QD 背带座
    for s in (-1.0, 1.0):
        p.add(cyl((s * (w * 0.5 + 0.0002), 0.004, 0.300), 0.0066, 0.0030, axis="x", segs=8, bevel=0.0), "steel_dark")
    # 托底背带环
    p.add(tube((0.0, -0.043, 0.322), 0.0078, 0.0050, 0.006, axis="x", segs=8, bevel=0.0), "steel")
    return p

def _hk_stocks(mat="polymer", skin=None):
    out = {}
    out["standard"] = _hk_stock("Stock_standard", mat, w=0.044)
    out["light"] = _hk_stock("Stock_light", mat, w=0.038, pad_h=-0.008)
    out["heavy"] = _hk_stock("Stock_heavy", skin or "polymer", w=0.048, pad_h=0.010, cheek=0.010)
    out["stock_carbon"] = _hk_stock("Stock_stock_carbon", "carbon", w=0.040, style="holes")
    out["stock_precision"] = _hk_stock("Stock_stock_precision", skin or "polymer", w=0.046,
                                       pad_h=0.012, cheek=0.018)
    out["stock_sniper"] = _hk_stock("Stock_stock_sniper", skin or "polymer", w=0.050,
                                    pad_h=0.014, cheek=0.024)
    # 精确射手 / 狙击托追加驻锄与底橇
    q = out["stock_precision"]
    _bx(q, (0.0, -0.052, 0.328), (0.034, 0.014, 0.048), "steel_dark", bev=0.002, seg=1)
    q.add(cyl((0.0, -0.072, 0.334), 0.0058, 0.030, axis="y", segs=10, bevel=0.0008), "steel_dark")
    _bx(q, (0.0, -0.088, 0.334), (0.020, 0.008, 0.030), "rubber", bev=0.002, seg=1)
    q = out["stock_sniper"]
    _bx(q, (0.0, -0.050, 0.330), (0.036, 0.014, 0.052), "steel_dark", bev=0.002, seg=1)
    q.add(cyl((0.0, -0.082, 0.336), 0.0064, 0.052, axis="y", segs=10, bevel=0.0008), "steel_dark")
    _bx(q, (0.0, -0.110, 0.336), (0.024, 0.010, 0.036), "rubber", bev=0.002, seg=1)
    return out


# ================================================================ HK416
def build_hk416(accent=False):
    """HK416：活塞短行程导气 + 四面皮卡汀尼护木 + 伸缩托；accent=True 为「破晓」涂装。"""
    parts = []
    anchors = []
    BY = 0.016
    RAIL_Y = 0.044
    MUZZLE_Z = -0.548
    body_mat = "skin_dawn" if accent else "steel"
    trim = "accent" if accent else "steel_dark"
    base = Part("Base")

    # ---- 上机匣：钢制平顶机匣，右侧抛壳窗真开孔
    upper = Part("upper")
    uprof = [(0.134, 0.026), (0.132, 0.038), (0.122, 0.042), (-0.156, 0.042),
             (-0.166, 0.034), (-0.166, -0.004), (-0.070, -0.004), (-0.070, -0.008),
             (0.122, -0.008), (0.134, -0.002)]
    upper.add(prism(uprof, 0.050, axis="x", bevel=0.003, segs=2), body_mat)
    c = Part("cut")
    c.add(box((0.0255, 0.020, 0.022), (0.015, 0.018, 0.058), bevel=0.0012, segs=1), "port")
    upper.cut(c, min_vol=0.6)
    base.merge(upper)
    # 抛壳窗内的枪机框 + 黄铜弹
    _bx(base, (0.0185, 0.020, 0.012), (0.009, 0.016, 0.046), "steel_dark", bev=0.001, seg=1)
    base.add(cyl((0.0205, 0.020, 0.042), 0.0048, 0.012, axis="x", segs=12, bevel=0.0006), "brass")
    base.add(cyl((0.0212, 0.020, 0.052), 0.0032, 0.014, axis="x", segs=10, bevel=0.0004), "brass")

    # 上机匣侧面：肩部加强筋 + 后部加工平面 + 前端加强带
    for s in (-1.0, 1.0):
        _bx(base, (s * 0.0252, 0.0352, -0.018), (0.0024, 0.0050, 0.280), body_mat, bev=0.0010, seg=1)
        _bx(base, (s * 0.0252, 0.0120, 0.094), (0.0020, 0.022, 0.052), body_mat, bev=0.0014, seg=1)
        _bx(base, (s * 0.0252, 0.0110, -0.152), (0.0024, 0.038, 0.018), body_mat, bev=0.0012, seg=1)

    # 右侧：挡壳凸块 + 辅助推机柄 + 打开的防尘盖门 + 铰链轴
    base.add(prism([(0.056, 0.016), (0.074, 0.022), (0.078, 0.030), (0.064, 0.030), (0.056, 0.026)],
                   0.010, axis="x", at=0.0295, bevel=0.0015, segs=1), body_mat)
    base.add(cyl((0.0310, 0.0300, 0.095), 0.0072, 0.034, axis="z", segs=14, bevel=0.0012), "steel_dark")
    base.add(cyl((0.0310, 0.0300, 0.075), 0.0062, 0.008, axis="z", segs=12, bevel=0.0010), "steel")
    for i in range(3):
        base.add(tube((0.0310, 0.0300, 0.081 + 0.004 * i), 0.0070, 0.0058, 0.0018, axis="z",
                      segs=10, bevel=0.0), "steel")
    base.add(cyl((0.0268, 0.0088, 0.022), 0.0022, 0.062, axis="z", segs=8, bevel=0.0004), "steel_dark")
    _bx(base, (0.0320, 0.0020, 0.022), (0.0018, 0.013, 0.056), trim, bev=0.0006, seg=1, rot=(0.0, 0.0, -24.0))
    _bx(base, (0.0342, -0.0030, 0.022), (0.0022, 0.0040, 0.014), "steel_dark", bev=0.0006, seg=1, rot=(0.0, 0.0, -24.0))

    # 左侧：拉机柄滑槽 + 拉机柄 + 带防滑齿的锁片
    _bx(base, (-0.0258, 0.0300, 0.119), (0.0016, 0.010, 0.034), "port", bev=0.0)
    base.add(cyl((-0.0320, 0.0300, 0.119), 0.0048, 0.022, axis="x", segs=10, bevel=0.0008), "steel")
    base.add(prism([(0.104, 0.0235), (0.134, 0.0245), (0.138, 0.030), (0.134, 0.036), (0.104, 0.0365),
                    (0.100, 0.030)], 0.014, axis="x", at=-0.047, bevel=0.0020, segs=1),
           "steel" if accent else "steel_dark")
    for i in range(3):
        _bx(base, (-0.0492, 0.030, 0.108 + 0.006 * i), (0.0020, 0.008, 0.0026), "steel", bev=0.0006, seg=1)

    # ---- 下机匣：弹匣井 + 扳机护圈座
    lower = Part("lower")
    lprof = [(0.134, 0.000), (0.134, -0.026), (0.112, -0.045), (0.084, -0.045),
             (0.0825, -0.063), (-0.0245, -0.063), (-0.0225, -0.045), (-0.122, -0.040),
             (-0.128, -0.006), (-0.100, -0.006), (-0.100, 0.000)]
    lower.add(prism(lprof, 0.046, axis="x", bevel=0.0025, segs=2), body_mat)
    base.merge(lower)
    # 弹匣井喇叭口 + 深色唇边
    base.add(prism([(0.086, -0.058), (0.084, -0.066), (-0.026, -0.066), (-0.024, -0.058)],
                   0.050, axis="x", bevel=0.0018, segs=1), trim if accent else body_mat)
    _bx(base, (0.0, -0.0665, 0.030), (0.046, 0.0050, 0.098), "steel_dark", bev=0.0012, seg=1)
    # 弹匣井侧面竖向防滑肋
    for s in (-1.0, 1.0):
        for zz in (0.070, 0.056, 0.042, 0.028, 0.014, 0.000):
            _bx(base, (s * 0.0233, -0.049, zz), (0.0022, 0.022, 0.0055), body_mat, bev=0.0008, seg=1)
        # 上下机匣接缝暗线
        _bx(base, (s * 0.0235, -0.005, 0.000), (0.0012, 0.0018, 0.228), "port", bev=0.0)
        # 弹匣井后下角加强块
        _bx(base, (s * 0.0242, -0.036, -0.026), (0.0030, 0.016, 0.012), body_mat, bev=0.0012, seg=1)

    # 双手快慢机 + 指示点 + 左侧空仓挂机 + 弹匣释放
    for s in (-1.0, 1.0):
        base.add(cyl((s * 0.0242, -0.010, 0.076), 0.0070, 0.0070, axis="x", segs=14, bevel=0.0008), "steel_dark")
        _bx(base, (s * 0.0290, -0.016, 0.085), (0.0040, 0.008, 0.022), "steel_dark", bev=0.0012, seg=1, rot=(-20.0, 0.0, 0.0))
        _bx(base, (s * 0.0306, -0.010, 0.077), (0.0024, 0.0040, 0.008), trim if accent else "steel", bev=0.0006, seg=1, rot=(-20.0, 0.0, 0.0))
        for zz in (0.056, 0.066, 0.076):
            _bx(base, (s * 0.0234, -0.022, zz), (0.0014, 0.0022, 0.0016), "steel", bev=0.0003, seg=1)
        # 销轴头
        for zz in (0.118, -0.104):
            base.add(cyl((s * 0.0232, -0.019, zz), 0.0028, 0.0030, axis="x", segs=8, bevel=0.0006), "steel")
    add_pin(base, (0.0, -0.018, 0.120), r=0.0038, h=0.050)
    add_pin(base, (0.0, -0.020, -0.108), r=0.0038, h=0.050)
    # 左侧空仓挂机拨片（上方凸耳 + 下方按钮）
    _bx(base, (-0.0250, -0.022, -0.031), (0.0040, 0.024, 0.010), "steel_dark", bev=0.0012, seg=1)
    _bx(base, (-0.0274, -0.007, -0.029), (0.0044, 0.009, 0.016), "steel", bev=0.0012, seg=1)
    _bx(base, (-0.0274, -0.036, -0.031), (0.0044, 0.008, 0.011), "steel", bev=0.0012, seg=1)
    # 左侧 HK 风格弹匣释放拨片 + 轴
    base.add(cyl((-0.0248, -0.025, 0.066), 0.0056, 0.0060, axis="x", segs=12, bevel=0.0008), "steel_dark")
    _bx(base, (-0.0272, -0.031, 0.059), (0.0036, 0.017, 0.012), "steel_dark", bev=0.0014, seg=1, rot=(0.0, 0.0, -12.0))
    # 右侧弹匣释放钮
    base.add(cyl((0.0248, -0.024, 0.066), 0.0062, 0.0070, axis="x", segs=12, bevel=0.0008), "steel_dark")

    # ---- 扳机组 + 握把
    add_trigger_group(base, 0.013, 0.078, -0.045, -0.080)
    add_pistol_grip(base, (0.0, -0.086, 0.100), (0.036, 0.098, 0.046), 17.0, mat="polymer", reach=0.012)

    # ---- 顶部皮卡汀尼导轨：机匣尾到护木前端
    add_rail(base, 0.128, -0.362, RAIL_Y)

    # ---- 缓冲管座：尾端板 + 城堡螺母 + 缓冲管
    _bx(base, (0.0, 0.001, 0.1355), (0.042, 0.042, 0.004), "steel_dark", bev=0.0015, seg=1)
    base.add(tube((0.0, 0.010, 0.141), 0.0214, 0.0150, 0.011, axis="z", segs=16, bevel=0.0010), "steel_dark")
    for i in range(6):
        a = math.radians(60.0 * i + 30.0)
        _bx(base, (0.0212 * math.cos(a), 0.010 + 0.0212 * math.sin(a), 0.141), (0.0042, 0.0048, 0.008), "steel",
            bev=0.0006, seg=1, rot=(0.0, 0.0, math.degrees(a)))
    base.add(lathe([(0.146, 0.0150), (0.262, 0.0150), (0.264, 0.0132)], segs=20, axis="z", origin=(0.0, 0.010)), "steel")
    # 缓冲管侧面的定位孔
    for i in range(4):
        for s in (-1.0, 1.0):
            base.add(cyl((s * 0.0151, 0.010, 0.170 + 0.018 * i), 0.0022, 0.0012, axis="x", segs=8, bevel=0.0), "port")

    # ---- 护木：铝合金八边形壳体，侧窗贯通真开孔，内腔能看见活塞导管
    hg_prof = [(0.0200, 0.0380), (0.0260, 0.0300), (0.0260, -0.0040), (0.0190, -0.0180),
               (-0.0190, -0.0180), (-0.0260, -0.0040), (-0.0260, 0.0300), (-0.0200, 0.0380)]
    hg = Part("hg")
    hg.add(prism(hg_prof, 0.196, axis="z", at=-0.264, bevel=0.0028, segs=2), body_mat)
    cut = Part("cut")
    cav = [(x * 0.76, 0.010 + (y - 0.010) * 0.72) for (x, y) in hg_prof]
    cut.add(prism(cav, 0.220, axis="z", at=-0.264, bevel=0.0), "port")
    for i in range(5):
        zz = -0.194 - 0.0335 * i
        cut.add(box((0.0, 0.0040, zz), (0.080, 0.0085, 0.0250), bevel=0.0020, segs=2), "port")
    hg.cut(cut, min_vol=0.20)
    base.merge(hg)
    # 左右侧导轨 + 底部导轨（真开槽）
    rail_mat = "accent" if accent else "steel"
    for s in (-1.0, 1.0):
        _slot_rail(base, (s * 0.0280, 0.0268, -0.264), (0.0075, 0.0130, 0.188),
                   [-0.194 - 0.0295 * i for i in range(6)], 0.0062, mat=rail_mat)
    _slot_rail(base, (0.0, -0.0200, -0.264), (0.0240, 0.0065, 0.176),
               [-0.200 - 0.030 * i for i in range(5)], 0.0055, mat="steel_dark" if accent else "steel")
    # 两侧后段导轨护片（深色聚合物 + 防滑肋）
    for s in (-1.0, 1.0):
        _bx(base, (s * 0.0325, 0.0268, -0.203), (0.0032, 0.0125, 0.058), "polymer", bev=0.0015, seg=1)
        for i in range(4):
            _bx(base, (s * 0.0344, 0.0268, -0.185 - 0.012 * i), (0.0012, 0.0095, 0.0032), "rubber", bev=0.0005, seg=1)
    # 导轨固定螺钉
    for s in (-1.0, 1.0):
        add_screw(base, (s * 0.0312, 0.0195, -0.336), axis="x", r=0.0024, h=0.0030, mat="steel_dark")
        add_screw(base, (s * 0.0312, 0.0195, -0.176), axis="x", r=0.0024, h=0.0030, mat="steel_dark")
    # 护木前端钢箍 + 后端枪管螺母
    base.add(tube((0.0, 0.0118, -0.359), 0.0230, 0.0118, 0.012, axis="z", segs=20, bevel=0.0012), trim)
    base.add(tube((0.0, 0.0160, -0.156), 0.0220, 0.0120, 0.022, axis="z", segs=20, bevel=0.0010), "steel")
    base.add(tube((0.0, 0.0160, -0.150), 0.0232, 0.0210, 0.005, axis="z", segs=20, bevel=0.0006), "steel_dark")

    # ---- 枪管 + 活塞导气箍 + 活塞导管
    barrel = [(-0.150, 0.0128), (-0.196, 0.0128), (-0.200, 0.0100), (-0.402, 0.0100),
              (-0.406, 0.0094), (-0.432, 0.0094), (-0.434, 0.0090), (-0.530, 0.0090),
              (-0.532, 0.0080), (MUZZLE_Z, 0.0080), (MUZZLE_Z, 0.0040), (MUZZLE_Z + 0.030, 0.0040)]
    base.add(lathe(barrel, segs=20, axis="z", origin=(0.0, BY), cap_end=False), "steel")
    base.add(prism([(-0.016, -0.012), (0.016, -0.012), (0.016, 0.028), (0.010, 0.040),
                    (-0.010, 0.040), (-0.016, 0.028)], 0.030, axis="z", at=-0.386,
                   bevel=0.0018, segs=1), "steel_dark")
    base.add(cyl((0.0, 0.034, -0.374), 0.0072, 0.026, axis="z", segs=12, bevel=0.0008), "steel")
    base.add(cyl((0.0, 0.034, -0.292), 0.0050, 0.245, axis="z", segs=10), "steel_dark")
    # 导气箍右侧调节塞 + 前端泄气孔
    base.add(cyl((0.0170, 0.014, -0.386), 0.0058, 0.008, axis="x", segs=10, bevel=0.0008), "steel")
    base.add(cyl((0.0, 0.0330, -0.402), 0.0036, 0.006, axis="z", segs=8, bevel=0.0), "port")
    _screw_pair(base, 0.020, (-0.376, -0.396), 0.0156, r=0.0030, h=0.0040, mat="steel")
    # 背带环 / QD 座
    base.add(tube((-0.0310, 0.004, -0.338), 0.0082, 0.0050, 0.004, axis="x", segs=12, bevel=0.0006), "steel")
    base.add(tube((0.0, -0.014, -0.372), 0.0075, 0.0042, 0.005, axis="x", segs=10, bevel=0.0006), "steel")

    if accent:
        # 破晓：左侧铭牌 + 护木识别环 + 弹匣井金色唇边
        _bx(base, (-0.0264, 0.012, 0.074), (0.0028, 0.014, 0.060), "accent", bev=0.0008, seg=1)
        _bx(base, (-0.0280, 0.012, 0.074), (0.0010, 0.006, 0.024), "steel_dark", bev=0.0004, seg=1)
        for zz in (0.086, 0.074, 0.062):
            _bx(base, (-0.0288, 0.012, zz), (0.0008, 0.008, 0.003), "accent", bev=0.0)
        base.add(tube((0.0, 0.0118, -0.352), 0.0238, 0.0220, 0.004, axis="z", segs=20, bevel=0.0004), "accent")
        _bx(base, (0.0, -0.0678, 0.030), (0.040, 0.0030, 0.080), "accent", bev=0.0008, seg=1)
    parts.append(base)

    # ---- 弹匣（STANAG 系）
    parts.extend(_mags((0.0, -0.046, 0.032),
                       standard=(0.040, 0.180, 0.066, 6.0, 4.0, "steel", 2),
                       quick=(0.040, 0.122, 0.066, 6.0, 3.0, "polymer", 3),
                       extended=(0.040, 0.215, 0.066, 6.0, 5.0, "polymer", 5)))

    # ---- 枪口装置：原厂件 = 鸟笼消焰器
    mp, mt = _birdcage(MUZZLE_Z, BY)
    for key, (p, tip) in _muzzles(MUZZLE_Z, BY, 0.0095, none_part=mp, none_tip=mt).items():
        parts.append(p)
        anchors.append(Anchor("MuzzleTip_" + key, (0.0, BY, tip)))

    # ---- 枪托 + 前握把
    skin = "skin_dawn" if accent else None
    parts.extend(_hk_stocks(mat=("skin_dawn" if accent else "polymer"), skin=skin).values())
    parts.extend(build_grip_variants(-0.285, -0.0233).values())

    anchors.append(Anchor("Anchor_Muzzle", (0.0, BY, MUZZLE_Z - 0.008)))
    anchors.append(Anchor("Anchor_GripRear", (0.0, -0.09, 0.10)))
    anchors.append(Anchor("Anchor_GripFront", (0.0, -0.04, -0.26)))
    anchors.append(Anchor("Anchor_Optic", (0.0, RAIL_Y + 0.0072, -0.05)))
    return parts, anchors


def build_hk416x():
    """HK416 · 破晓：同一套几何 + 铭牌、识别环与金色弹匣井唇。"""
    return build_hk416(accent=True)


# ================================================================ SCAR-L
def _scar_stock(name, mat, w=0.044, pad_h=0.0, cheek=0.0, style="slot", monopod=False):
    """SCAR 侧折托：转轴座 + 竖直铰链销 + UGG 靴形托体（真开减重窗）+ 贴腮板 + 橡胶托垫。"""
    p = Part(name)
    # 托体
    prof = [(0.172, 0.036), (0.180, 0.046), (0.250, 0.050), (0.338, 0.052),
            (0.348, 0.036), (0.348, -0.032), (0.330, -0.050), (0.250, -0.040),
            (0.190, -0.020), (0.172, -0.006)]
    body = Part("body")
    body.add(prism(prof, w, axis="x", bevel=0.005, segs=2), mat)
    c = Part("cut")
    if style == "holes":
        for zc in (0.252, 0.300):
            c.add(cyl((0.0, 0.004, zc), 0.0140, w + 0.02, axis="x", segs=14, bevel=0.0), "port")
    else:
        c.add(prism([(0.252, 0.024), (0.322, 0.026), (0.322, -0.014), (0.286, -0.006)], w + 0.02,
                    axis="x", bevel=0.0), "port")
    body.cut(c, min_vol=0.5)
    p.merge(body)
    # 托体前端铰链耳 + 销
    _bx(p, (0.0, 0.008, 0.166), (w - 0.012, 0.062, 0.022), "steel_dark", bev=0.003, seg=1)
    p.add(cyl((0.0, 0.010, 0.160), 0.0110, w - 0.004, axis="y", segs=12, bevel=0.0), "steel")
    p.add(cyl((0.0, 0.042, 0.160), 0.0062, w - 0.010, axis="y", segs=8, bevel=0.0), "steel_dark")
    # 贴腮 / 托腮脊
    if cheek > 0.0:
        _bx(p, (0.0, 0.053 + cheek * 0.5, 0.278), (w - 0.008, cheek, 0.104), "rubber", bev=0.003, seg=2)
    else:
        _bx(p, (0.0, 0.0525, 0.278), (w - 0.014, 0.006, 0.090), mat, bev=0.0025, seg=1)
    # 橡胶托垫 + 防滑肋
    _bx(p, (0.0, -0.004, 0.351), (w + 0.004, 0.092 + pad_h, 0.011), "rubber", bev=0.003, seg=1)
    for i in range(3):
        p.add(box((0.0, -0.028 + 0.024 * i, 0.3568), (w - 0.010, 0.0048, 0.0020), bevel=0.0), "rubber")
    # 托底钢鞍座
    _bx(p, (0.0, 0.002, 0.3435), (w + 0.001, 0.056, 0.010), "steel_dark", bev=0.002, seg=1)
    # 双侧 QD 背带座 + 底部背带环
    for s in (-1.0, 1.0):
        p.add(cyl((s * (w * 0.5 + 0.0002), 0.000, 0.236), 0.0066, 0.0030, axis="x", segs=8, bevel=0.0), "steel_dark")
        _bx(p, (s * (w * 0.5 - 0.0006), 0.016, 0.196), (0.0020, 0.006, 0.016), "steel_dark", bev=0.0006, seg=1)
    p.add(tube((0.0, -0.0525, 0.316), 0.0084, 0.0050, 0.006, axis="x", segs=10, bevel=0.0006), "steel")
    # 调节锁扣（折托铰链旁）
    p.add(cyl((0.0, -0.022, 0.190), 0.0050, min(0.030, w - 0.008), axis="x", segs=8, bevel=0.0), "steel")
    if monopod:
        _bx(p, (0.0, -0.056, 0.318), (0.032, 0.012, 0.046), "steel_dark", bev=0.002, seg=1)
        p.add(cyl((0.0, -0.086, 0.324), 0.0058, 0.060, axis="y", segs=10, bevel=0.0008), "steel_dark")
        _bx(p, (0.0, -0.118, 0.324), (0.022, 0.008, 0.032), "rubber", bev=0.002, seg=1)
    return p


def _scar_stocks(mat="polymer"):
    out = {}
    out["standard"] = _scar_stock("Stock_standard", mat, w=0.044)
    out["light"] = _scar_stock("Stock_light", mat, w=0.038, pad_h=-0.008)
    out["heavy"] = _scar_stock("Stock_heavy", mat, w=0.048, pad_h=0.008, cheek=0.010)
    out["stock_carbon"] = _scar_stock("Stock_stock_carbon", "carbon", w=0.040, style="holes")
    out["stock_precision"] = _scar_stock("Stock_stock_precision", mat, w=0.046, pad_h=0.010, cheek=0.018)
    out["stock_sniper"] = _scar_stock("Stock_stock_sniper", mat, w=0.050, pad_h=0.012, cheek=0.026, monopod=True)
    return out


def build_scar_l():
    """SCAR-L：钢制上机匣 + 聚合物下机匣与护木，侧折 UGG 托，短行程活塞导气 + 可调导气箍。"""
    parts = []
    anchors = []
    BY = 0.016
    RAIL_Y = 0.044
    MUZZLE_Z = -0.548
    base = Part("Base")

    # ---- 上机匣
    upper = Part("upper")
    uprof = [(0.132, 0.024), (0.130, 0.037), (0.120, 0.043), (-0.160, 0.043), (-0.172, 0.034),
             (-0.172, -0.006), (-0.105, -0.008), (-0.100, -0.004), (-0.100, -0.010),
             (0.122, -0.010), (0.132, -0.002)]
    upper.add(prism(uprof, 0.050, axis="x", bevel=0.003, segs=2), "steel")
    c = Part("cut")
    c.add(box((0.0255, 0.019, 0.008), (0.015, 0.017, 0.056), bevel=0.0012, segs=1), "port")
    upper.cut(c, min_vol=0.6)
    base.merge(upper)
    _bx(base, (0.0185, 0.019, -0.002), (0.009, 0.015, 0.046), "steel_dark", bev=0.001, seg=1)
    base.add(cyl((0.0205, 0.019, 0.027), 0.0048, 0.012, axis="x", segs=12, bevel=0.0006), "brass")

    # 上机匣侧面：纵向铣削减重槽、后部精加工面、前端加强带
    for s in (-1.0, 1.0):
        _bx(base, (s * 0.0252, 0.0356, -0.030), (0.0024, 0.0046, 0.262), "steel", bev=0.0010, seg=1)
        _bx(base, (s * 0.0252, 0.0120, 0.094), (0.0020, 0.020, 0.050), "steel", bev=0.0014, seg=1)
        _bx(base, (s * 0.0252, 0.0100, -0.158), (0.0024, 0.036, 0.018), "steel", bev=0.0012, seg=1)
        _bx(base, (s * 0.0253, 0.0240, -0.128), (0.0012, 0.0040, 0.050), "port", bev=0.0)
        _bx(base, (s * 0.0253, 0.0140, -0.128), (0.0012, 0.0040, 0.050), "port", bev=0.0)
    # 右侧：挡壳凸块 + 拉机柄（后置、可换边）+ 导气箍调节区
    base.add(prism([(0.034, 0.016), (0.052, 0.022), (0.056, 0.030), (0.042, 0.030), (0.034, 0.026)],
                   0.009, axis="x", at=0.0295, bevel=0.0015, segs=1), "steel")
    _bx(base, (0.0258, 0.0300, 0.112), (0.0016, 0.008, 0.044), "port", bev=0.0)
    base.add(cyl((0.0305, 0.0300, 0.106), 0.0046, 0.016, axis="x", segs=10, bevel=0.0008), "steel")
    base.add(prism([(0.090, 0.0240), (0.120, 0.0250), (0.124, 0.030), (0.120, 0.035), (0.090, 0.0360), (0.086, 0.030)],
                   0.014, axis="x", at=0.045, bevel=0.0022, segs=1), "steel_dark")
    for i in range(3):
        _bx(base, (0.0472, 0.030, 0.094 + 0.006 * i), (0.0020, 0.007, 0.0026), "steel", bev=0.0006, seg=1)
    # 左侧：弹匣井上方的空仓挂机拨片 + 背带座
    base.add(cyl((-0.0262, -0.012, 0.082), 0.0070, 0.0060, axis="x", segs=14, bevel=0.0008), "steel_dark")
    _bx(base, (-0.0320, -0.020, 0.072), (0.0040, 0.008, 0.024), "steel_dark", bev=0.0012, seg=1, rot=(-24.0, 0.0, 0.0))
    base.add(tube((-0.0258, 0.010, -0.128), 0.0066, 0.0040, 0.003, axis="x", segs=10, bevel=0.0), "steel_dark")
    # 机匣尾端铰链座 + 竖直销轴
    _bx(base, (0.0, 0.006, 0.140), (0.050, 0.064, 0.022), "steel_dark", bev=0.003, seg=1)
    base.add(cyl((-0.0215, 0.008, 0.144), 0.0074, 0.072, axis="y", segs=12, bevel=0.0008), "steel")
    base.add(cyl((-0.0215, 0.045, 0.144), 0.0094, 0.005, axis="y", segs=12, bevel=0.0008), "steel_dark")

    # ---- 聚合物下机匣
    lower = Part("lower")
    lprof = [(0.130, 0.000), (0.130, -0.030), (0.104, -0.050), (0.086, -0.050), (0.084, -0.066),
             (-0.026, -0.066), (-0.024, -0.050), (-0.118, -0.044), (-0.130, -0.004), (-0.100, -0.004),
             (-0.100, 0.000)]
    lower.add(prism(lprof, 0.048, axis="x", bevel=0.003, segs=2), "polymer")
    base.merge(lower)
    # 弹匣井喇叭口 + 裙边
    _bx(base, (0.0, -0.0675, 0.029), (0.050, 0.006, 0.104), "steel_dark", bev=0.0014, seg=1)
    base.add(prism([(0.088, -0.056), (0.086, -0.067), (-0.028, -0.067), (-0.026, -0.056)], 0.054, axis="x",
                   at=0.0, bevel=0.0020, segs=1), "polymer")
    for s in (-1.0, 1.0):
        # 防滑竖肋 + 加强块 + 上下接缝
        for i in range(6):
            _bx(base, (s * 0.0246, -0.048, 0.070 - 0.014 * i), (0.0026, 0.022, 0.0058), "polymer", bev=0.0008, seg=1)
        _bx(base, (s * 0.0250, -0.032, -0.024), (0.0030, 0.020, 0.014), "polymer", bev=0.0012, seg=1)
        _bx(base, (s * 0.0250, -0.018, 0.106), (0.0030, 0.022, 0.018), "polymer", bev=0.0012, seg=1)
        _bx(base, (s * 0.0242, -0.006, 0.000), (0.0012, 0.0018, 0.224), "port", bev=0.0)
        # 快慢机
        base.add(cyl((s * 0.0246, -0.011, 0.078), 0.0072, 0.0076, axis="x", segs=14, bevel=0.0008), "steel_dark")
        _bx(base, (s * 0.0296, -0.017, 0.087), (0.0040, 0.008, 0.022), "steel_dark", bev=0.0012, seg=1, rot=(-22.0, 0.0, 0.0))
        _bx(base, (s * 0.0310, -0.011, 0.079), (0.0022, 0.004, 0.008), "steel", bev=0.0006, seg=1, rot=(-22.0, 0.0, 0.0))
        for zz in (0.060, 0.070, 0.080):
            _bx(base, (s * 0.0243, -0.024, zz), (0.0012, 0.0020, 0.0016), "steel", bev=0.0003, seg=1)
        for zz in (0.116, -0.108):
            base.add(cyl((s * 0.0240, -0.020, zz), 0.0028, 0.0032, axis="x", segs=8, bevel=0.0006), "steel")
    add_pin(base, (0.0, -0.019, 0.117), r=0.0038, h=0.052)
    add_pin(base, (0.0, -0.021, -0.110), r=0.0038, h=0.052)
    # 左侧空仓挂机拨片 + 弹匣释放桨
    _bx(base, (-0.0254, -0.024, -0.030), (0.0040, 0.026, 0.011), "steel_dark", bev=0.0012, seg=1)
    _bx(base, (-0.0280, -0.008, -0.028), (0.0046, 0.010, 0.017), "steel", bev=0.0012, seg=1)
    _bx(base, (-0.0280, -0.040, -0.030), (0.0046, 0.008, 0.011), "steel", bev=0.0012, seg=1)
    base.add(cyl((-0.0252, -0.026, 0.066), 0.0058, 0.0062, axis="x", segs=12, bevel=0.0008), "steel_dark")
    _bx(base, (-0.0276, -0.033, 0.059), (0.0038, 0.018, 0.012), "steel_dark", bev=0.0014, seg=1, rot=(0.0, 0.0, -12.0))
    base.add(cyl((0.0252, -0.025, 0.066), 0.0064, 0.0072, axis="x", segs=12, bevel=0.0008), "steel_dark")

    # ---- 扳机组 + 握把
    add_trigger_group(base, 0.013, 0.078, -0.047, -0.082)
    add_pistol_grip(base, (0.0, -0.086, 0.100), (0.036, 0.098, 0.046), 17.0, mat="polymer", reach=0.012)

    # ---- 顶部导轨（机匣尾到护木前端，整段）
    add_rail(base, 0.124, -0.384, RAIL_Y)

    # ---- 护木：聚合物八边形壳，侧窗贯通，内腔见导气管
    hg_prof = [(0.0210, 0.0390), (0.0280, 0.0300), (0.0280, -0.0060), (0.0200, -0.0210),
               (-0.0200, -0.0210), (-0.0280, -0.0060), (-0.0280, 0.0300), (-0.0210, 0.0390)]
    hg = Part("hg")
    hg.add(prism(hg_prof, 0.204, axis="z", at=-0.278, bevel=0.0040, segs=2), "polymer")
    cut = Part("cut")
    cav = [(x * 0.74, 0.010 + (y - 0.010) * 0.70) for (x, y) in hg_prof]
    cut.add(prism(cav, 0.230, axis="z", at=-0.278, bevel=0.0), "port")
    for i in range(4):
        zz = -0.211 - 0.040 * i
        cut.add(box((0.0, 0.0040, zz), (0.080, 0.0095, 0.0270), bevel=0.0030, segs=2), "port")
    hg.cut(cut, min_vol=0.20)
    base.merge(hg)
    # 侧面 + 底面短导轨（只在前半段），前端钢箍，后端枪管螺母
    for s in (-1.0, 1.0):
        _slot_rail(base, (s * 0.0300, 0.0272, -0.343), (0.0075, 0.0130, 0.086),
                   [-0.324, -0.343, -0.362], 0.0058, mat="steel")
    _slot_rail(base, (0.0, -0.0235, -0.278), (0.0240, 0.0070, 0.168),
               [-0.238, -0.276, -0.314], 0.0110, mat="steel_dark")
    base.add(tube((0.0, 0.0118, -0.379), 0.0244, 0.0118, 0.012, axis="z", segs=20, bevel=0.0012), "steel_dark")
    base.add(tube((0.0, BY, -0.164), 0.0226, 0.0120, 0.022, axis="z", segs=20, bevel=0.0010), "steel_dark")
    base.add(tube((0.0, BY, -0.156), 0.0240, 0.0214, 0.005, axis="z", segs=20, bevel=0.0), "steel")
    for s in (-1.0, 1.0):
        add_screw(base, (s * 0.0318, 0.0200, -0.372), axis="x", r=0.0024, h=0.0030, mat="steel_dark")
    # 后段护木防滑片
    for s in (-1.0, 1.0):
        _bx(base, (s * 0.0312, 0.0272, -0.203), (0.0030, 0.0120, 0.036), "rubber", bev=0.0015, seg=1)
        for i in range(2):
            _bx(base, (s * 0.0330, 0.0272, -0.196 - 0.012 * i), (0.0012, 0.0090, 0.0032), "polymer", bev=0.0)

    # ---- 枪管 + 导气箍 + 调节塞 + 折叠准星
    barrel = [(-0.150, 0.0126), (-0.196, 0.0126), (-0.200, 0.0100), (-0.420, 0.0100), (-0.424, 0.0092),
              (-0.532, 0.0090), (-0.534, 0.0080), (MUZZLE_Z, 0.0080), (MUZZLE_Z, 0.0040), (MUZZLE_Z + 0.030, 0.0040)]
    base.add(lathe(barrel, segs=20, axis="z", origin=(0.0, BY), cap_end=False), "steel")
    base.add(prism([(-0.014, -0.010), (0.014, -0.010), (0.014, 0.030), (0.008, 0.042), (-0.008, 0.042), (-0.014, 0.030)],
                   0.032, axis="z", at=-0.414, bevel=0.0018, segs=1), "steel_dark")
    base.add(cyl((0.0, 0.034, -0.430), 0.0070, 0.024, axis="z", segs=12, bevel=0.0), "steel")
    for i in range(2):
        base.add(cyl((0.0, 0.034, -0.420 - 0.004 * i), 0.0074, 0.0022, axis="z", segs=10, bevel=0.0), "steel_dark")
    base.add(prism([(-0.012, 0.041), (0.012, 0.041), (0.012, 0.047), (-0.012, 0.047)], 0.022, axis="z", at=-0.414,
                   bevel=0.0012, segs=1), "steel_dark")
    _bx(base, (0.0, 0.052, -0.424), (0.008, 0.010, 0.026), "steel", bev=0.0012, seg=1)
    _bx(base, (0.0, 0.059, -0.432), (0.005, 0.006, 0.010), "steel_dark", bev=0.0010, seg=1)
    for s in (-1.0, 1.0):
        add_screw(base, (s * 0.0075, 0.020, -0.400), axis="x", r=0.0024, h=0.0034, mat="steel")
    # 前背带环 / 左侧 QD 座
    base.add(tube((-0.0324, 0.006, -0.338), 0.0080, 0.0048, 0.005, axis="x", segs=10, bevel=0.0), "steel")
    base.add(tube((0.0, -0.031, -0.372), 0.0076, 0.0044, 0.005, axis="x", segs=10, bevel=0.0), "steel")

    parts.append(base)

    # ---- 弹匣
    parts.extend(_mags((0.0, -0.046, 0.032),
                       standard=(0.040, 0.180, 0.066, 6.0, 4.0, "steel", 2),
                       quick=(0.040, 0.122, 0.066, 6.0, 3.0, "polymer", 3),
                       extended=(0.040, 0.215, 0.066, 6.0, 5.0, "polymer", 5)))

    # ---- 枪口装置：原厂 SCAR 消焰器 = 鸟笼
    mp, mt = _birdcage(MUZZLE_Z, BY, r=0.0112, ln=0.054)
    for key, (p, tip) in _muzzles(MUZZLE_Z, BY, 0.0095, none_part=mp, none_tip=mt).items():
        parts.append(p)
        anchors.append(Anchor("MuzzleTip_" + key, (0.0, BY, tip)))

    # ---- 侧折托 + 前握把
    parts.extend(_scar_stocks().values())
    parts.extend(build_grip_variants(-0.286, -0.0268).values())

    anchors.append(Anchor("Anchor_Muzzle", (0.0, BY, MUZZLE_Z - 0.008)))
    anchors.append(Anchor("Anchor_GripRear", (0.0, -0.09, 0.10)))
    anchors.append(Anchor("Anchor_GripFront", (0.0, -0.04, -0.26)))
    anchors.append(Anchor("Anchor_Optic", (0.0, RAIL_Y + 0.0072, -0.05)))
    return parts, anchors


# ================================================================ G36C
def _g36_stock(name, mat, w=0.042, pad_h=0.082, cheek=0.0, style="slot", monopod=False):
    """G36 折叠骨架托：铰链座 + 竖直销 + 镂空梯形托架（真开减重孔）+ 托腮 + 橡胶托垫。"""
    p = Part(name)
    prof = [(0.154, 0.032), (0.172, 0.044), (0.318, 0.048), (0.338, 0.038), (0.338, -0.034),
            (0.322, -0.050), (0.200, -0.034), (0.154, -0.014)]
    body = Part("body")
    body.add(prism(prof, w, axis="x", bevel=0.004, segs=2), mat)
    c = Part("cut")
    if style == "holes":
        for zc in (0.228, 0.262, 0.296):
            c.add(cyl((0.0, 0.006, zc), 0.0105, w + 0.02, axis="x", segs=14, bevel=0.0), "port")
    else:
        c.add(prism([(0.182, 0.024), (0.312, 0.030), (0.312, -0.020), (0.214, -0.020)], w + 0.02, axis="x",
                    bevel=0.0), "port")
    body.cut(c, min_vol=0.5)
    p.merge(body)
    # 铰链座 + 竖直铰链销
    _bx(p, (0.0, 0.008, 0.152), (0.044, 0.056, 0.024), "steel_dark", bev=0.003, seg=1)
    p.add(cyl((-0.016, 0.010, 0.160), 0.0072, 0.060, axis="y", segs=12, bevel=0.0), "steel")
    p.add(cyl((-0.016, 0.041, 0.160), 0.0094, 0.005, axis="y", segs=10, bevel=0.0), "steel_dark")
    # 贴腮 / 托腮脊
    if cheek > 0.0:
        _bx(p, (0.0, 0.051 + cheek * 0.5, 0.270), (w - 0.010, cheek, 0.104), "rubber", bev=0.003, seg=2)
    else:
        _bx(p, (0.0, 0.0505, 0.268), (w - 0.016, 0.006, 0.088), mat, bev=0.0025, seg=1)
    # 托底板 + 橡胶托垫 + 防滑肋
    _bx(p, (0.0, 0.000, 0.333), (w + 0.002, 0.058, 0.010), "steel_dark", bev=0.002, seg=1)
    _bx(p, (0.0, -0.001, 0.341), (w + 0.004, pad_h, 0.012), "rubber", bev=0.003, seg=1)
    for i in range(3):
        p.add(box((0.0, -0.025 + 0.024 * i, 0.3476), (w - 0.010, 0.0048, 0.0020), bevel=0.0), "rubber")
    # 侧面 QD 座 + 底部背带环 + 锁定拨杆
    for s in (-1.0, 1.0):
        p.add(cyl((s * (w * 0.5 + 0.0002), 0.004, 0.200), 0.0062, 0.0028, axis="x", segs=8, bevel=0.0), "steel_dark")
    p.add(tube((0.0, -0.049, 0.312), 0.0074, 0.0044, 0.006, axis="x", segs=8, bevel=0.0), "steel")
    p.add(cyl((0.0, -0.030, 0.182), 0.0046, min(0.030, w - 0.006), axis="x", segs=8, bevel=0.0), "steel_dark")
    if monopod:
        _bx(p, (0.0, -0.056, 0.312), (0.030, 0.012, 0.044), "steel_dark", bev=0.002, seg=1)
        p.add(cyl((0.0, -0.084, 0.318), 0.0058, 0.056, axis="y", segs=10, bevel=0.0), "steel_dark")
        _bx(p, (0.0, -0.114, 0.318), (0.020, 0.008, 0.030), "rubber", bev=0.002, seg=1)
    return p


def _g36_stocks():
    return {
        "standard": _g36_stock("Stock_standard", "polymer", w=0.042),
        "light": _g36_stock("Stock_light", "polymer", w=0.036, pad_h=0.074),
        "heavy": _g36_stock("Stock_heavy", "polymer", w=0.046, pad_h=0.090, cheek=0.010),
        "stock_carbon": _g36_stock("Stock_stock_carbon", "carbon", w=0.038, pad_h=0.080, style="holes"),
        "stock_precision": _g36_stock("Stock_stock_precision", "polymer", w=0.044, pad_h=0.086, cheek=0.016),
        "stock_sniper": _g36_stock("Stock_stock_sniper", "polymer", w=0.048, pad_h=0.092, cheek=0.024, monopod=True),
    }


def build_g36c():
    """G36C：提把式枪托导轨 + 镂空提把桥 + 聚合物机匣壳 + 椭圆散热窗护木 + 一体式前握把 + 侧折骨架托。"""
    parts = []
    anchors = []
    BY = 0.016
    RAIL_Y = 0.0555
    MUZZLE_Z = -0.548
    base = Part("Base")

    # ---- 钢制下机匣 + 扳机组 + 握把
    lower = Part("lower")
    lprof = [(0.130, 0.014), (0.130, -0.018), (0.106, -0.036), (0.070, -0.036), (0.070, -0.024),
             (-0.096, -0.022), (-0.112, -0.004), (-0.112, 0.014)]
    lower.add(prism(lprof, 0.050, axis="x", bevel=0.0028, segs=2), "steel")
    base.merge(lower)
    # 弹匣井 + 喇叭口 + 裙边
    _bx(base, (0.0, -0.034, 0.040), (0.048, 0.040, 0.094), "polymer", bev=0.003, seg=1)
    _bx(base, (0.0, -0.0555, 0.040), (0.050, 0.005, 0.098), "steel_dark", bev=0.0014, seg=1)
    for s in (-1.0, 1.0):
        _bx(base, (s * 0.0252, -0.030, 0.040), (0.0026, 0.028, 0.072), "polymer", bev=0.0012, seg=1)
    add_pin(base, (0.0, -0.030, 0.112), r=0.0038, h=0.052)
    add_pin(base, (0.0, -0.028, 0.086), r=0.0038, h=0.052)
    add_trigger_group(base, 0.014, 0.072, -0.036, -0.070)
    # 加大扳机护圈的前固定柱（连接机匣底面与护圈前缘，避免悬空）
    _bx(base, (0.0, -0.046, 0.017), (0.011, 0.052, 0.012), "steel", bev=0.0018, seg=1)
    add_pistol_grip(base, (0.0, -0.095, 0.110), (0.034, 0.094, 0.044), 15.0, mat="polymer", reach=0.010)
    # 左手空仓挂机 + 弹匣释放桨 + 双侧快慢机
    _bx(base, (-0.0272, -0.014, -0.008), (0.0040, 0.026, 0.011), "steel_dark", bev=0.0012, seg=1)
    _bx(base, (-0.0298, 0.002, -0.006), (0.0046, 0.010, 0.016), "steel", bev=0.0012, seg=1)
    base.add(cyl((-0.0268, -0.034, 0.086), 0.0056, 0.0064, axis="x", segs=12, bevel=0.0), "steel_dark")
    _bx(base, (-0.0290, -0.041, 0.080), (0.0038, 0.018, 0.012), "steel_dark", bev=0.0014, seg=1, rot=(0.0, 0.0, -12.0))
    for s in (-1.0, 1.0):
        base.add(cyl((s * 0.0260, -0.010, 0.082), 0.0072, 0.0076, axis="x", segs=14, bevel=0.0), "steel_dark")
        _bx(base, (s * 0.0310, -0.016, 0.091), (0.0040, 0.008, 0.022), "steel_dark", bev=0.0012, seg=1, rot=(-22.0, 0.0, 0.0))
        _bx(base, (s * 0.0324, -0.010, 0.083), (0.0022, 0.0040, 0.008), "steel", bev=0.0006, seg=1, rot=(-22.0, 0.0, 0.0))

    # ---- 聚合物机匣主壳（中段压低，给提把留出拱形透空）
    shell = Part("shell")
    sprof = [(0.132, 0.022), (0.128, 0.035), (0.112, 0.038), (-0.126, 0.038), (-0.146, 0.030), (-0.146, 0.012),
             (-0.118, 0.004), (0.108, 0.004), (0.132, 0.010)]
    shell.add(prism(sprof, 0.052, axis="x", bevel=0.004, segs=2), "polymer")
    base.merge(shell)
    # 机匣两侧加强面板、散热槽、销轴
    for s in (-1.0, 1.0):
        _bx(base, (s * 0.0262, 0.020, 0.004), (0.0030, 0.024, 0.176), "polymer", bev=0.0018, seg=1)
        for i in range(4):
            _bx(base, (s * 0.0278, 0.020, -0.030 - 0.018 * i), (0.0012, 0.010, 0.004), "steel_dark", bev=0.0004, seg=1)
        _bx(base, (s * 0.0266, 0.025, 0.112), (0.0026, 0.016, 0.022), "steel_dark", bev=0.0012, seg=1)
        base.add(cyl((s * 0.0262, 0.010, 0.116), 0.0030, 0.0034, axis="x", segs=8, bevel=0.0), "steel")
        base.add(cyl((s * 0.0262, 0.012, -0.108), 0.0030, 0.0034, axis="x", segs=8, bevel=0.0), "steel")
    # ---- 提把：前/后肩座 + 低拱桥面（下方透空）+ 钢箍 + 瞄具鼓
    base.add(prism([(-0.094, 0.034), (-0.102, 0.050), (-0.140, 0.050), (-0.152, 0.038), (-0.152, 0.028), (-0.094, 0.028)],
                   0.048, axis="x", bevel=0.0025, segs=1), "polymer")
    base.add(prism([(0.078, 0.034), (0.090, 0.050), (0.120, 0.050), (0.134, 0.036), (0.134, 0.024), (0.078, 0.024)],
                   0.048, axis="x", bevel=0.0025, segs=1), "polymer")
    base.add(prism([(0.098, 0.048), (0.090, 0.054), (-0.108, 0.054), (-0.120, 0.048), (-0.120, 0.044),
                    (0.098, 0.044)], 0.036, axis="x", bevel=0.0018, segs=1), "polymer")
    # 提把钢箍 ×2 + 顶部瞄具鼓
    for zz in (-0.086, 0.072):
        base.add(box((0.0, 0.0495, zz), (0.040, 0.0125, 0.012), bevel=0.0018, segs=1), "steel_dark")
        for s in (-1.0, 1.0):
            add_screw(base, (s * 0.0204, 0.0495, zz), axis="x", r=0.0024, h=0.0028, mat="steel")
    base.add(cyl((0.0, 0.060, 0.102), 0.0090, 0.024, axis="x", segs=12, bevel=0.0), "steel_dark")
    base.add(cyl((0.0, 0.060, 0.102), 0.0048, 0.034, axis="x", segs=8, bevel=0.0), "steel")
    _bx(base, (0.0, 0.054, 0.102), (0.020, 0.014, 0.020), "polymer", bev=0.002, seg=1)
    # 左侧拉机柄滑槽 + 拉机柄
    _bx(base, (-0.0264, 0.022, 0.010), (0.0016, 0.010, 0.078), "port", bev=0.0)
    base.add(cyl((-0.0320, 0.022, -0.012), 0.0048, 0.022, axis="x", segs=10, bevel=0.0), "steel")
    base.add(prism([(0.004, 0.0155), (-0.030, 0.0155), (-0.034, 0.022), (-0.030, 0.029), (0.004, 0.029)],
                   0.014, axis="x", at=-0.050, bevel=0.0022, segs=1), "steel_dark")

    # ---- 顶部皮卡汀尼导轨（提把桥面 + 护木上方整段）
    add_rail(base, 0.104, -0.396, RAIL_Y)
    base.add(prism([(0.020, 0.038), (0.016, 0.050), (-0.016, 0.050), (-0.020, 0.038)], 0.244, axis="z",
                   at=-0.274, bevel=0.0016, segs=1), "polymer")

    # ---- 护木：聚合物八边形壳体，侧窗贯通真开椭圆散热窗 + 底部散热窗
    hg_prof = [(0.022, 0.040), (0.029, 0.031), (0.029, -0.004), (0.021, -0.019), (-0.021, -0.019),
               (-0.029, -0.004), (-0.029, 0.031), (-0.022, 0.040)]
    hg = Part("hg")
    hg.add(prism(hg_prof, 0.250, axis="z", at=-0.275, bevel=0.004, segs=2), "polymer")
    cut = Part("cut")
    cav = [(x * 0.74, 0.011 + (y - 0.011) * 0.70) for (x, y) in hg_prof]
    cut.add(prism(cav, 0.280, axis="z", at=-0.275, bevel=0.0), "port")
    for i in range(4):
        zz = -0.207 - 0.041 * i
        cut.add(box((0.0, 0.008, zz), (0.080, 0.0145, 0.0265), bevel=0.0050, segs=2), "port")
    for zz in (-0.242, -0.292, -0.342):
        cut.add(box((0.0, -0.014, zz), (0.014, 0.016, 0.024), bevel=0.0030, segs=2), "port")
    hg.cut(cut, min_vol=0.20)
    base.merge(hg)
    base.add(tube((0.0, 0.011, -0.396), 0.0262, 0.0125, 0.010, axis="z", segs=20, bevel=0.0012), "steel_dark")
    base.add(tube((0.0, BY, -0.157), 0.0240, 0.0120, 0.018, axis="z", segs=20, bevel=0.0010), "steel_dark")
    for s in (-1.0, 1.0):
        add_screw(base, (s * 0.0288, 0.016, -0.378), axis="x", r=0.0024, h=0.0030, mat="steel")

    # ---- 一体式垂直前握把（聚合物，指槽 + 橡胶侧垫 + 底盖）
    base.add(prism([(-0.222, -0.014), (-0.280, -0.014), (-0.292, -0.052), (-0.286, -0.108), (-0.272, -0.136),
                    (-0.250, -0.140), (-0.234, -0.122), (-0.228, -0.070)], 0.034, axis="x", bevel=0.0045, segs=2), "polymer")
    for s in (-1.0, 1.0):
        _bx(base, (s * 0.0168, -0.080, -0.258), (0.0035, 0.052, 0.020), "rubber", bev=0.0015, seg=1)
        for i in range(3):
            _bx(base, (s * 0.0186, -0.064 - 0.018 * i, -0.256), (0.0012, 0.008, 0.012), "polymer", bev=0.0)
    for i in range(4):
        base.add(box((0.0, -0.058 - 0.020 * i, -0.284 - 0.0012 * i), (0.028, 0.0062, 0.008), bevel=0.0012, segs=1), "rubber")
    _bx(base, (0.0, -0.139, -0.259), (0.034, 0.006, 0.038), "steel_dark", bev=0.002, seg=1)

    # ---- 枪管 + 枪口螺纹座 + 背带环
    barrel = [(-0.150, 0.0120), (-0.198, 0.0120), (-0.202, 0.0100), (MUZZLE_Z, 0.0100), (MUZZLE_Z, 0.0050),
              (MUZZLE_Z + 0.030, 0.0050)]
    base.add(lathe(barrel, segs=20, axis="z", origin=(0.0, BY), cap_end=False), "steel")
    base.add(tube((0.0, BY, MUZZLE_Z + 0.005), 0.0114, 0.0050, 0.014, axis="z", segs=16, bevel=0.0008), "steel_dark")
    base.add(tube((-0.0302, 0.012, -0.190), 0.0076, 0.0046, 0.005, axis="x", segs=10, bevel=0.0), "steel")
    base.add(tube((0.0, -0.024, -0.372), 0.0076, 0.0044, 0.005, axis="x", segs=10, bevel=0.0), "steel")
    parts.append(base)

    # ---- 弹匣（G36 聚合物匣）
    parts.extend(_mags((0.0, -0.049, 0.020),
                       standard=(0.038, 0.160, 0.064, 4.0, 2.0, "polymer", 2),
                       quick=(0.038, 0.112, 0.064, 4.0, 1.0, "polymer", 1),
                       extended=(0.038, 0.195, 0.064, 4.0, 3.0, "polymer", 3),
                       drum_mat="polymer"))

    # ---- 枪口装置：原厂 G36 鸟笼（带 5 槽）
    mp, mt = _birdcage(MUZZLE_Z, BY, r=0.0108, ln=0.050)
    for key, (p, tip) in _muzzles(MUZZLE_Z, BY, 0.0100, none_part=mp, none_tip=mt).items():
        parts.append(p)
        anchors.append(Anchor("MuzzleTip_" + key, (0.0, BY, tip)))

    # ---- 折叠骨架托
    parts.extend(_g36_stocks().values())

    anchors.append(Anchor("Anchor_Muzzle", (0.0, BY, MUZZLE_Z - 0.008)))
    anchors.append(Anchor("Anchor_GripRear", (0.0, -0.09, 0.10)))
    anchors.append(Anchor("Anchor_GripFront", (0.0, -0.04, -0.26)))
    anchors.append(Anchor("Anchor_Optic", (0.0, RAIL_Y + 0.0072, -0.05)))
    return parts, anchors


# ================================================================ FN FAL
def _fal_hider(z0, by):
    """FAL 原厂槽式消焰器（轻量 16 段）：粗筒 + 三道横槽 + 两侧泄气孔，出弹口 z0-0.022。"""
    p = Part("Muzzle_none")
    body = Part("body")
    body.add(tube((0.0, by, z0 - 0.011), 0.0140, 0.0055, 0.022, axis="z", segs=16, bevel=0.0006), "steel")
    c = Part("cut")
    for i in range(3):
        c.add(box((0.0, by, z0 - 0.006 - 0.006 * i), (0.040, 0.011, 0.0036), bevel=0.0), "port")
    for s in (-1.0, 1.0):
        c.add(box((s * 0.0125, by, z0 - 0.014), (0.007, 0.026, 0.008), bevel=0.0), "port")
    body.cut(c)
    p.merge(body)
    p.add(tube((0.0, by, z0 - 0.001), 0.0152, 0.0055, 0.006, axis="z", segs=16, bevel=0.0006), "steel_dark")
    return p, z0 - 0.022


def _fal_stock(name, mat="wood", w=0.044, pad_h=0.0, cheek=0.0, style="groove", monopod=False):
    """FAL 固定木托：圆润托身 + 两道指槽铣沟 + 钢制托箍与托底板 + 橡胶防滑垫。"""
    p = Part(name)
    prof = [(0.146, 0.034), (0.156, 0.044), (0.230, 0.047), (0.330, 0.043), (0.360, 0.035),
            (0.392, 0.029), (0.398, -0.030), (0.380, -0.050), (0.300, -0.048), (0.220, -0.038),
            (0.150, -0.026)]
    body = Part("body")
    body.add(prism(prof, w, axis="x", bevel=0.0065, segs=2), mat)
    c = Part("cut")
    if style == "holes":
        for zc in (0.236, 0.296):
            c.add(cyl((0.0, 0.006, zc), 0.0120, w + 0.02, axis="x", segs=14, bevel=0.0), "port")
    else:
        for s in (-1.0, 1.0):
            c.add(box((s * (w * 0.5 + 0.0004), 0.008, 0.272), (0.0060, 0.008, 0.176), bevel=0.0025, segs=2), mat)
    body.cut(c, min_vol=0.5)
    p.merge(body)
    # 贴腮 / 木托高梳
    if cheek > 0.0:
        _bx(p, (0.0, 0.046 + cheek * 0.5, 0.282), (w - 0.008, cheek, 0.110), mat, bev=0.0050, seg=2)
    # 钢托箍 + 钢托底板 + 橡胶托垫 + 防滑肋
    _bx(p, (0.0, 0.004, 0.151), (w + 0.002, 0.068, 0.014), "steel_dark", bev=0.002, seg=1)
    _bx(p, (0.0, 0.000, 0.400), (w + 0.002, 0.086 + pad_h, 0.007), "steel_dark", bev=0.0022, seg=1)
    _bx(p, (0.0, 0.000, 0.4045), (w - 0.002, 0.080 + pad_h, 0.004), "rubber", bev=0.0015, seg=1)
    for i in range(3):
        p.add(box((0.0, -0.026 + 0.026 * i, 0.4070), (w - 0.012, 0.0048, 0.0020), bevel=0.0), "rubber")
    # 背带环（托底）
    p.add(tube((0.0, -0.052, 0.340), 0.0076, 0.0046, 0.006, axis="x", segs=8, bevel=0.0), "steel")
    if monopod:
        _bx(p, (0.0, -0.060, 0.318), (0.032, 0.012, 0.046), "steel_dark", bev=0.002, seg=1)
        p.add(cyl((0.0, -0.092, 0.324), 0.0058, 0.064, axis="y", segs=10, bevel=0.0), "steel_dark")
        _bx(p, (0.0, -0.126, 0.324), (0.022, 0.008, 0.032), "rubber", bev=0.002, seg=1)
    return p


def _fal_stocks(mat="wood"):
    return {
        "standard": _fal_stock("Stock_standard", mat, w=0.044),
        "light": _fal_stock("Stock_light", mat, w=0.040, pad_h=-0.006),
        "heavy": _fal_stock("Stock_heavy", mat, w=0.048, pad_h=0.006, cheek=0.008),
        "stock_carbon": _fal_stock("Stock_stock_carbon", "carbon", w=0.040, style="holes"),
        "stock_precision": _fal_stock("Stock_stock_precision", mat, w=0.046, pad_h=0.008, cheek=0.014),
        "stock_sniper": _fal_stock("Stock_stock_sniper", mat, w=0.050, pad_h=0.010, cheek=0.022, monopod=True),
    }


def build_fal():
    """FN FAL：钢制机匣 + 钢制下机框 + 胡桃木护木/握把/固定托/提把柄 + 长枪管 + 可调导气箍。"""
    parts = []
    anchors = []
    BY = 0.016
    RAIL_Y = 0.055
    MUZZLE_Z = -0.600
    WOOD = "wood"
    base = Part("Base")

    # ---- 上机匣（含防尘盖轮廓）
    upper = Part("upper")
    uprof = [(0.140, 0.010), (0.140, 0.040), (0.122, 0.054), (0.000, 0.055), (-0.060, 0.054),
             (-0.120, 0.050), (-0.165, 0.044), (-0.165, 0.010)]
    upper.add(prism(uprof, 0.050, axis="x", bevel=0.003, segs=2), "steel")
    c = Part("cut")
    c.add(box((0.0255, 0.027, 0.028), (0.015, 0.015, 0.048), bevel=0.0012, segs=1), "port")
    upper.cut(c, min_vol=0.6)
    base.merge(upper)
    # 抛壳窗内枪机 + 黄铜弹
    _bx(base, (0.0185, 0.027, 0.020), (0.009, 0.014, 0.040), "steel_dark", bev=0.001, seg=1)
    base.add(cyl((0.0205, 0.027, 0.049), 0.0048, 0.012, axis="x", segs=12, bevel=0.0006), "brass")
    # 防尘盖（机匣顶部薄盖沿）+ 侧面加强筋
    for s in (-1.0, 1.0):
        _bx(base, (s * 0.0252, 0.041, 0.020), (0.0020, 0.0052, 0.150), "steel", bev=0.0010, seg=1)
        _bx(base, (s * 0.0252, 0.016, -0.118), (0.0020, 0.0060, 0.062), "steel", bev=0.0010, seg=1)
        _bx(base, (s * 0.0253, 0.032, -0.075), (0.0012, 0.0036, 0.036), "port", bev=0.0)
    # 防尘盖后部卡笋 + 右侧挡壳凸块
    _bx(base, (0.0258, 0.046, 0.118), (0.0040, 0.010, 0.014), "steel_dark", bev=0.0014, seg=1)
    base.add(prism([(0.056, 0.022), (0.072, 0.028), (0.074, 0.034), (0.060, 0.034), (0.056, 0.030)],
                   0.009, axis="x", at=0.0295, bevel=0.0014, segs=1), "steel")
    # 左侧拉机柄槽 + 拉机柄
    _bx(base, (-0.0258, 0.032, 0.040), (0.0016, 0.008, 0.060), "port", bev=0.0)
    base.add(cyl((-0.0310, 0.032, 0.036), 0.0046, 0.018, axis="x", segs=10, bevel=0.0), "steel")
    base.add(prism([(0.018, 0.0245), (0.052, 0.026), (0.056, 0.032), (0.052, 0.038), (0.018, 0.0395), (0.014, 0.032)],
                   0.014, axis="x", at=-0.046, bevel=0.0022, segs=1), "steel_dark")
    for i in range(3):
        _bx(base, (-0.0482, 0.032, 0.024 + 0.007 * i), (0.0020, 0.007, 0.0026), "steel", bev=0.0006, seg=1)

    # ---- 钢制下机框
    lower = Part("lower")
    lprof = [(0.140, 0.010), (0.140, -0.020), (0.114, -0.042), (0.086, -0.042), (0.084, -0.062),
             (-0.026, -0.062), (-0.024, -0.042), (-0.100, -0.042), (-0.126, -0.012), (-0.126, 0.010)]
    lower.add(prism(lprof, 0.046, axis="x", bevel=0.0026, segs=2), "steel")
    base.merge(lower)
    # 弹匣井喇叭口 + 深色唇边 + 竖向防滑肋
    base.add(prism([(0.088, -0.052), (0.086, -0.063), (-0.028, -0.063), (-0.026, -0.052)], 0.052, axis="x",
                   at=0.0, bevel=0.0020, segs=1), "steel")
    _bx(base, (0.0, -0.0635, 0.029), (0.048, 0.0052, 0.100), "steel_dark", bev=0.0012, seg=1)
    for s in (-1.0, 1.0):
        for i in range(5):
            _bx(base, (s * 0.0242, -0.044, 0.068 - 0.015 * i), (0.0026, 0.022, 0.0060), "steel", bev=0.0008, seg=1)
        _bx(base, (s * 0.0242, -0.006, 0.000), (0.0012, 0.0018, 0.220), "port", bev=0.0)
        # 快慢机 + 指示点 + 销头
        base.add(cyl((s * 0.0242, -0.010, 0.078), 0.0072, 0.0072, axis="x", segs=12, bevel=0.0), "steel_dark")
        _bx(base, (s * 0.0290, -0.017, 0.087), (0.0040, 0.008, 0.022), "steel_dark", bev=0.0012, seg=1, rot=(-20.0, 0.0, 0.0))
        _bx(base, (s * 0.0306, -0.011, 0.079), (0.0022, 0.004, 0.008), "steel", bev=0.0006, seg=1, rot=(-20.0, 0.0, 0.0))
        for zz in (0.058, 0.066, 0.074):
            _bx(base, (s * 0.0238, -0.022, zz), (0.0012, 0.0022, 0.0016), "steel", bev=0.0003, seg=1)
        for zz in (0.118, -0.106):
            base.add(cyl((s * 0.0236, -0.020, zz), 0.0028, 0.0034, axis="x", segs=8, bevel=0.0), "steel")
    add_pin(base, (0.0, -0.018, 0.118), r=0.0038, h=0.050)
    add_pin(base, (0.0, -0.019, -0.108), r=0.0038, h=0.050)
    # 左侧空仓挂机拨片 + 弹匣释放桨 + 右侧释放钮
    _bx(base, (-0.0248, -0.020, -0.032), (0.0040, 0.026, 0.011), "steel_dark", bev=0.0012, seg=1)
    _bx(base, (-0.0272, -0.006, -0.030), (0.0044, 0.010, 0.017), "steel", bev=0.0012, seg=1)
    base.add(cyl((-0.0244, -0.026, 0.068), 0.0056, 0.0060, axis="x", segs=12, bevel=0.0), "steel_dark")
    _bx(base, (-0.0268, -0.033, 0.061), (0.0038, 0.018, 0.012), "steel_dark", bev=0.0014, seg=1, rot=(0.0, 0.0, -12.0))
    base.add(cyl((0.0244, -0.024, 0.068), 0.0062, 0.0066, axis="x", segs=12, bevel=0.0), "steel_dark")

    # ---- 扳机组 + 木质握把
    add_trigger_group(base, 0.014, 0.080, -0.044, -0.080)
    add_pistol_grip(base, (0.0, -0.090, 0.120), (0.034, 0.096, 0.046), 16.0, mat=WOOD, reach=0.010, cap_mat="steel_dark")

    # ---- 顶部皮卡汀尼导轨（机匣后段）
    add_rail(base, 0.112, -0.160, RAIL_Y)

    # ---- 胡桃木护木：圆润八边形实木，两侧 + 底部铣出指槽，钢箍前后包边
    hg_prof = [(0.024, 0.045), (0.033, 0.034), (0.033, -0.005), (0.023, -0.024), (-0.023, -0.024),
               (-0.033, -0.005), (-0.033, 0.034), (-0.024, 0.045)]
    hg = Part("hg")
    hg.add(prism(hg_prof, 0.250, axis="z", at=-0.295, bevel=0.006, segs=2), WOOD)
    cut = Part("cut")
    for s in (-1.0, 1.0):
        cut.add(box((s * 0.0336, 0.008, -0.295), (0.0060, 0.008, 0.176), bevel=0.0025, segs=2), WOOD)
    cut.add(box((0.0, -0.0240, -0.295), (0.014, 0.0052, 0.184), bevel=0.0020, segs=1), WOOD)
    hg.cut(cut, min_vol=0.5)
    base.merge(hg)
    # 钢箍（前/后）+ 枪管螺母
    base.add(tube((0.0, 0.010, -0.174), 0.0352, 0.0300, 0.012, axis="z", segs=18, bevel=0.0008), "steel_dark")
    base.add(tube((0.0, 0.010, -0.416), 0.0348, 0.0300, 0.012, axis="z", segs=18, bevel=0.0008), "steel_dark")
    base.add(tube((0.0, 0.010, -0.422), 0.0300, 0.0115, 0.010, axis="z", segs=18, bevel=0.0), "steel")
    base.add(tube((0.0, BY, -0.162), 0.0226, 0.0120, 0.020, axis="z", segs=18, bevel=0.0008), "steel_dark")
    for s in (-1.0, 1.0):
        add_screw(base, (s * 0.0352, 0.020, -0.174), axis="x", r=0.0022, h=0.0030, mat="steel")
    # 木质提把柄（左侧钢臂 + 木柄 + 钢端帽）
    base.add(cyl((-0.040, 0.026, -0.074), 0.0036, 0.030, axis="x", segs=8, bevel=0.0), "steel_dark")
    base.add(cyl((-0.048, 0.024, -0.130), 0.0038, 0.132, axis="z", segs=8, bevel=0.0), "steel_dark")
    base.add(cyl((-0.048, 0.020, -0.196), 0.0098, 0.074, axis="z", segs=12, bevel=0.0026), WOOD)
    for zz in (-0.157, -0.235):
        base.add(cyl((-0.048, 0.020, zz), 0.0070, 0.008, axis="z", segs=10, bevel=0.0008), "steel_dark")

    # ---- 枪管 + 导气管 + 导气箍 + 准星护翼
    barrel = [(-0.150, 0.0115), (-0.370, 0.0115), (-0.374, 0.0100), (MUZZLE_Z, 0.0100), (MUZZLE_Z, 0.0045),
              (MUZZLE_Z + 0.030, 0.0045)]
    base.add(lathe(barrel, segs=20, axis="z", origin=(0.0, BY), cap_end=False), "steel")
    base.add(cyl((0.0, 0.000, -0.300), 0.0046, 0.270, axis="z", segs=10, bevel=0.0), "steel_dark")
    base.add(prism([(-0.016, -0.008), (0.016, -0.008), (0.016, 0.034), (0.010, 0.050), (-0.010, 0.050), (-0.016, 0.034)],
                   0.030, axis="z", at=-0.440, bevel=0.0018, segs=1), "steel_dark")
    for s in (-1.0, 1.0):
        _bx(base, (s * 0.0090, 0.059, -0.448), (0.0040, 0.024, 0.010), "steel", bev=0.0010, seg=1)
        add_screw(base, (s * 0.0152, 0.020, -0.440), axis="x", r=0.0028, h=0.0036, mat="steel")
    base.add(cyl((0.0, 0.058, -0.446), 0.0022, 0.020, axis="y", segs=8, bevel=0.0), "steel_dark")
    base.add(cyl((0.0, 0.040, -0.418), 0.0072, 0.022, axis="z", segs=12, bevel=0.0), "steel")
    base.add(cyl((0.0150, 0.012, -0.440), 0.0058, 0.010, axis="x", segs=10, bevel=0.0008), "steel")
    # 前背带环 / 左侧 QD 座
    base.add(tube((0.0, -0.016, -0.440), 0.0076, 0.0044, 0.005, axis="x", segs=10, bevel=0.0), "steel")
    base.add(tube((-0.0358, 0.008, -0.330), 0.0080, 0.0048, 0.004, axis="x", segs=10, bevel=0.0), "steel_dark")

    parts.append(base)

    # ---- 弹匣（20 发 7.62x51，钢鼓）
    parts.extend(_mags((0.0, -0.047, 0.045),
                       standard=(0.042, 0.168, 0.070, 6.0, 6.0, "steel", 3),
                       quick=(0.042, 0.120, 0.070, 6.0, 4.0, "polymer", 2),
                       extended=(0.042, 0.200, 0.070, 6.0, 8.0, "polymer", 4),
                       drum_mat="steel"))

    none_part, none_tip = _fal_hider(MUZZLE_Z, BY)
    for key, (p, tip) in _muzzles(MUZZLE_Z, BY, 0.0100, none_part, none_tip).items():
        parts.append(p)
        anchors.append(Anchor("MuzzleTip_" + key, (0.0, BY, tip)))

    # ---- 胡桃木固定托 + 前握把
    parts.extend(_fal_stocks().values())
    parts.extend(build_grip_variants(-0.260, -0.0235).values())

    anchors.append(Anchor("Anchor_Muzzle", (0.0, BY, MUZZLE_Z - 0.028)))
    anchors.append(Anchor("Anchor_GripRear", (0.0, -0.09, 0.10)))
    anchors.append(Anchor("Anchor_GripFront", (0.0, -0.04, -0.26)))
    anchors.append(Anchor("Anchor_Optic", (0.0, RAIL_Y + 0.0072, -0.05)))
    return parts, anchors


# ================================================================ SIG MCX
def _mcx_flash_hider(z0, by):
    """MCX 原厂三叉鸟笼消焰器：螺纹座 + 三向泄气槽主体 + 端环，出弹口 z0-0.058。"""
    body = Part("mb")
    body.add(tube((0.0, by, z0 - 0.030), 0.0128, 0.0050, 0.036, axis="z", segs=16), "steel")
    c = Part("cut")
    for a_deg in (30.0, 150.0, 270.0):
        a = math.radians(a_deg)
        c.add(box((0.0100 * math.cos(a), by + 0.0100 * math.sin(a), z0 - 0.036),
                  (0.0072, 0.0072, 0.026), bevel=0.0, rot=(0.0, 0.0, a_deg)), "port")
    body.cut(c)
    p = Part("Muzzle_none")
    p.merge(body)
    p.add(tube((0.0, by, z0 - 0.006), 0.0118, 0.0046, 0.024, axis="z", segs=16), "steel_dark")
    p.add(tube((0.0, by, z0 - 0.052), 0.0118, 0.0052, 0.012, axis="z", segs=16), "steel_dark")
    return p, z0 - 0.058


def _mcx_suppressor(z0, by, heavy=False):
    """MCX 轻型消音器（尾锥 + 金属箍），轻 / 重两种长度。"""
    p = Part("Muzzle_muzzle_supp_heavy" if heavy else "Muzzle_suppressor")
    r = 0.0202 if heavy else 0.0178
    ln = 0.208 if heavy else 0.152
    p.add(lathe([(z0 - 0.004, 0.0105), (z0 - 0.018, r), (z0 - ln, r),
                 (z0 - ln - 0.008, r - 0.0018)], segs=14, axis="z", origin=(0.0, by),
                closed=False, cap_start=True, cap_end=False), "steel_dark")
    p.add(tube((0.0, by, z0 - ln - 0.010), r - 0.0018, 0.0052, 0.006, axis="z",
               segs=14, bevel=0.0), "steel_dark")
    for i in range(3 if heavy else 2):
        p.add(tube((0.0, by, z0 - (0.062 if heavy else 0.048) - 0.046 * i), r + 0.0018,
                   r - 0.0016, 0.006, axis="z", segs=14, bevel=0.0), "steel")
    return p, z0 - ln - 0.014


def _mcx_stock(name, mat="polymer", w=0.030, rz=0.304, pad_h=0.078, cheek=0.006,
               solid=False, style="frame", monopod=False, hook=False):
    """MCX 紧凑折叠托：铰链座 + 斜撑骨架（真实贯穿镂空）+ 贴腮垫 + 橡胶防滑托垫。"""
    p = Part(name)
    # 折叠铰链座 + 横向铰链销 + 竖向锁销
    _bx(p, (0.0, 0.004, 0.151), (0.032, 0.038, 0.020), "steel_dark", bev=0.0025, seg=1)
    p.add(cyl((0.0, 0.004, 0.152), 0.0080, 0.040, axis="x", segs=10, bevel=0.0008), "steel")
    p.add(cyl((-0.018, -0.006, 0.151), 0.0034, 0.010, axis="y", segs=8, bevel=0.0), "steel_dark")
    # 托身侧视轮廓：上梁微拱、下梁斜撑、尾端竖板
    prof = [(0.160, 0.034), (0.166, 0.043), (0.230, 0.046), (rz - 0.012, 0.044), (rz, 0.036),
            (rz, -0.030), (rz - 0.008, -0.040), (0.270, -0.044), (0.210, -0.030), (0.160, -0.014)]
    body = Part("body")
    body.add(prism(prof, w, axis="x", bevel=0.0032, segs=2), mat)
    if solid:
        # 重型整板：只铣一道浅减重槽
        c = Part("cut")
        for s in (-1.0, 1.0):
            c.add(box((s * (w * 0.5 + 0.0002), 0.010, rz - 0.070), (0.0050, 0.012, 0.110),
                      bevel=0.0030, segs=2), "port")
        body.cut(c, min_vol=0.5)
    elif style == "holes":
        c = Part("cut")
        for zc in (0.204, 0.252):
            c.add(cyl((0.0, 0.014, zc), 0.0122, w + 0.02, axis="x", segs=14, bevel=0.0), "port")
        body.cut(c, min_vol=0.3)
    else:
        hole = Part("cut")
        hole.add(prism([(0.184, 0.028), (rz - 0.016, 0.025), (rz - 0.016, -0.020), (0.248, -0.019),
                        (0.184, 0.002)], w + 0.024, axis="x", at=0.0, bevel=0.0, segs=1), "port")
        body.cut(hole, min_vol=0.3)
    p.merge(body)
    # 贴腮垫
    if cheek > 0.0:
        _bx(p, (0.0, 0.044 + cheek * 0.5, rz - 0.092), (w - 0.006, cheek + 0.004, 0.100), mat,
            bev=0.0040, seg=2)
        for i in range(3):
            _bx(p, (0.0, 0.046 + cheek, rz - 0.118 + 0.026 * i), (w - 0.012, 0.0018, 0.006), "rubber",
                bev=0.0008, seg=1)
    # 托尾钢板 + 橡胶托垫 + 防滑肋
    _bx(p, (0.0, 0.003, rz + 0.0015), (w + 0.0018, pad_h - 0.004, 0.005), "steel_dark", bev=0.0014, seg=1)
    _bx(p, (0.0, 0.003, rz + 0.0075), (w + 0.004, pad_h, 0.009), "rubber", bev=0.0024, seg=1)
    for i in range(3):
        p.add(box((0.0, 0.003 - pad_h * 0.30 + pad_h * 0.30 * i, rz + 0.0124), (w - 0.010, 0.0046, 0.0022),
                  bevel=0.0), "rubber")
    # 左侧 QD 座 + 托底背带环
    p.add(tube((-w * 0.5 - 0.0006, 0.014, rz - 0.030), 0.0074, 0.0046, 0.005, axis="x", segs=10, bevel=0.0),
         "steel_dark")
    p.add(tube((0.0, -0.040, rz - 0.052), 0.0072, 0.0044, 0.005, axis="x", segs=8, bevel=0.0), "steel")
    if hook:
        _bx(p, (0.0, -0.052, rz - 0.022), (w - 0.010, 0.020, 0.030), mat, bev=0.0035, seg=1)
    if monopod:
        _bx(p, (0.0, -0.050, rz - 0.036), (0.030, 0.012, 0.044), "steel_dark", bev=0.002, seg=1)
        p.add(cyl((0.0, -0.080, rz - 0.036), 0.0058, 0.056, axis="y", segs=10, bevel=0.0), "steel_dark")
        _bx(p, (0.0, -0.110, rz - 0.036), (0.022, 0.008, 0.032), "rubber", bev=0.002, seg=1)
    return p


def _mcx_stocks():
    return {
        "standard": _mcx_stock("Stock_standard"),
        "light": _mcx_stock("Stock_light", w=0.026, rz=0.298, pad_h=0.064, cheek=0.004),
        "heavy": _mcx_stock("Stock_heavy", w=0.032, rz=0.306, pad_h=0.088, cheek=0.010, solid=True),
        "stock_carbon": _mcx_stock("Stock_stock_carbon", mat="carbon", w=0.028, rz=0.304, style="holes"),
        "stock_precision": _mcx_stock("Stock_stock_precision", w=0.032, rz=0.308, pad_h=0.084, cheek=0.014,
                                      monopod=True, hook=True),
        "stock_sniper": _mcx_stock("Stock_stock_sniper", w=0.034, rz=0.318, pad_h=0.092, cheek=0.018,
                                   monopod=True),
    }


def build_mcx():
    """SIG MCX Virtus 紧凑型：短护木 M-LOK + 外露短行程活塞导气箍 + 左侧非往复拉机柄 + 精炼机匣 + 折叠骨架托。"""
    parts = []
    anchors = []
    BY = 0.016
    RAIL_Y = 0.044
    MUZZLE_Z = -0.560
    HG_FRONT = -0.408
    base = Part("Base")

    # ---- 上机匣（钢）：切削轮廓 + 抛壳窗真开孔 + 枪机 + 黄铜弹
    upper = Part("upper")
    upper.add(prism([(0.134, 0.026), (0.130, 0.038), (0.112, 0.042),
                     (-0.150, 0.042), (-0.160, 0.034), (-0.160, -0.004),
                     (-0.068, -0.004), (-0.068, -0.008), (0.120, -0.008),
                     (0.134, -0.002)],
                    0.050, axis="x", bevel=0.003, segs=2), "steel")
    cut = Part("cut")
    cut.add(box((0.0255, 0.019, 0.016), (0.014, 0.017, 0.056), bevel=0.0012, segs=1), "port")
    upper.cut(cut, min_vol=0.6)
    base.merge(upper)
    _bx(base, (0.0185, 0.019, 0.012), (0.009, 0.016, 0.045), "steel_dark", bev=0.001, seg=1)
    base.add(cyl((0.0205, 0.019, 0.039), 0.0046, 0.012, axis="x", segs=10, bevel=0.0006), "brass")
    # 抛壳窗下翻盖（半开防尘盖）
    _bx(base, (0.0262, 0.004, 0.012), (0.0036, 0.010, 0.062), "steel_dark", bev=0.0012, seg=1)
    base.add(cyl((0.0262, -0.0035, 0.012), 0.0018, 0.070, axis="z", segs=8, bevel=0.0), "steel")
    # 挡壳板
    base.add(prism([(0.046, 0.006), (0.052, 0.022), (0.070, 0.026), (0.070, 0.008)], 0.010,
                   axis="x", at=0.028, bevel=0.0015, segs=1), "steel")
    # 机匣两侧肩线加强筋 + 减重凹线 / 后段面板
    for s in (-1.0, 1.0):
        _bx(base, (s * 0.0252, 0.035, -0.015), (0.0018, 0.0046, 0.196), "steel", bev=0.0008, seg=1)
        _bx(base, (s * 0.0253, -0.003, 0.035), (0.0012, 0.0018, 0.170), "port", bev=0.0)
        _bx(base, (s * 0.0252, -0.006, 0.121), (0.0018, 0.024, 0.024), "steel", bev=0.0010, seg=1)
        add_screw(base, (s * 0.0258, -0.002, 0.127), axis="x", r=0.0022, h=0.0028, mat="steel_dark")
    # 左侧非往复拉机柄：滑槽 + 滑车 + 圆柱柄头 + 防滑齿
    _bx(base, (-0.0258, 0.026, -0.068), (0.0016, 0.0076, 0.090), "port", bev=0.0)
    _bx(base, (-0.0292, 0.026, -0.028), (0.0090, 0.0130, 0.040), "steel_dark", bev=0.0022, seg=1)
    base.add(cyl((-0.0400, 0.026, -0.026), 0.0082, 0.018, axis="x", segs=12, bevel=0.0010), "steel")
    base.add(cyl((-0.0500, 0.026, -0.026), 0.0062, 0.005, axis="x", segs=10, bevel=0.0010), "steel_dark")
    for i in range(3):
        base.add(tube((-0.0370 - 0.0062 * i, 0.026, -0.026), 0.0086, 0.0074, 0.0034, axis="x", segs=12, bevel=0.0),
                 "steel_dark")

    # ---- 下机匣（钢）+ 喇叭形弹匣井 + 防滑肋 + 接缝暗线
    lower = Part("lower")
    lower.add(prism([(0.136, 0.000), (0.136, -0.026), (0.112, -0.045), (0.086, -0.045),
                     (0.0845, -0.064), (-0.0255, -0.064), (-0.0235, -0.045),
                     (-0.118, -0.040), (-0.124, -0.006), (-0.096, -0.006),
                     (-0.096, 0.000)], 0.046, axis="x", bevel=0.0025, segs=2), "steel")
    base.merge(lower)
    base.add(prism([(0.090, -0.056), (0.086, -0.068), (-0.028, -0.068), (-0.024, -0.056)], 0.052,
                   axis="x", at=0.0, bevel=0.002, segs=1), "steel")
    _bx(base, (0.0, -0.0682, 0.030), (0.048, 0.0046, 0.104), "steel_dark", bev=0.0012, seg=1)
    for s in (-1.0, 1.0):
        for i in range(5):
            _bx(base, (s * 0.0242, -0.048, 0.068 - 0.0155 * i), (0.0026, 0.022, 0.0058), "steel", bev=0.0008, seg=1)
        _bx(base, (s * 0.0236, -0.005, 0.000), (0.0012, 0.0018, 0.232), "port", bev=0.0)
        # 快慢机 + 拨杆 + 指示刻度 + 销头
        base.add(cyl((s * 0.0248, -0.010, 0.078), 0.0068, 0.0070, axis="x", segs=12, bevel=0.0), "steel_dark")
        _bx(base, (s * 0.0292, -0.017, 0.087), (0.0040, 0.008, 0.021), "steel_dark", bev=0.0012, seg=1, rot=(-20.0, 0.0, 0.0))
        _bx(base, (s * 0.0308, -0.011, 0.079), (0.0022, 0.004, 0.008), "steel", bev=0.0006, seg=1, rot=(-20.0, 0.0, 0.0))
        for zz in (0.058, 0.066, 0.074):
            _bx(base, (s * 0.0232, -0.023, zz), (0.0012, 0.0022, 0.0016), "steel", bev=0.0003, seg=1)
        for zz in (0.118, -0.106):
            base.add(cyl((s * 0.0232, -0.020, zz), 0.0028, 0.0034, axis="x", segs=8, bevel=0.0), "steel")
    add_pin(base, (0.0, -0.018, 0.120), r=0.0038, h=0.050)
    add_pin(base, (0.0, -0.020, -0.108), r=0.0038, h=0.050)
    # 左侧空仓挂机拨片 + 弹匣释放桨 + 右侧释放钮 + 右侧空仓挂机护框
    _bx(base, (-0.0256, -0.022, -0.030), (0.0040, 0.026, 0.011), "steel_dark", bev=0.0012, seg=1)
    _bx(base, (-0.0280, -0.008, -0.028), (0.0044, 0.010, 0.017), "steel", bev=0.0012, seg=1)
    base.add(cyl((-0.0250, -0.024, 0.068), 0.0056, 0.0060, axis="x", segs=12, bevel=0.0), "steel_dark")
    _bx(base, (-0.0274, -0.031, 0.061), (0.0038, 0.018, 0.012), "steel_dark", bev=0.0014, seg=1, rot=(0.0, 0.0, -12.0))
    base.add(cyl((0.0248, -0.024, 0.068), 0.0062, 0.0066, axis="x", segs=12, bevel=0.0), "steel_dark")
    _bx(base, (0.0262, -0.022, -0.034), (0.0040, 0.026, 0.012), "steel_dark", bev=0.0012, seg=1)
    _bx(base, (0.0284, -0.008, -0.032), (0.0040, 0.009, 0.016), "steel", bev=0.0012, seg=1)

    # ---- 后部折叠铰链座
    _bx(base, (0.0, 0.004, 0.1415), (0.034, 0.038, 0.026), "steel_dark", bev=0.003, seg=1)
    base.add(cyl((0.0, 0.004, 0.144), 0.0082, 0.038, axis="x", segs=12, bevel=0.0008), "steel")
    _bx(base, (0.0, 0.024, 0.137), (0.020, 0.004, 0.012), "steel", bev=0.0010, seg=1)

    # ---- 扳机组 + 手枪握把
    add_trigger_group(base, 0.013, 0.078, -0.045, -0.080)
    add_pistol_grip(base, (0.0, -0.088, 0.100), (0.036, 0.098, 0.046), 16.0, mat="polymer", reach=0.014)

    # ---- 顶部皮卡汀尼导轨：机匣尾到短护木前端整段不断
    add_rail(base, 0.130, HG_FRONT + 0.010, RAIL_Y)
    # 低伏折叠机瞄（前后）
    _bx(base, (0.0, 0.0535, 0.104), (0.022, 0.0050, 0.014), "steel_dark", bev=0.001, seg=1)
    _bx(base, (0.0, 0.0525, HG_FRONT + 0.020), (0.020, 0.0046, 0.012), "steel_dark", bev=0.001, seg=1)

    # ---- 短护木：八角截面铝合金 M-LOK，先掏空再开贯穿长槽
    hg_prof = [(0.0255, 0.031), (0.0175, 0.0395), (-0.0175, 0.0395), (-0.0255, 0.031),
               (-0.0255, -0.009), (-0.0180, -0.018), (0.0180, -0.018), (0.0255, -0.009)]
    hg = Part("hg")
    hg.add(prism(hg_prof, 0.252, axis="z", at=-0.280, bevel=0.0026, segs=2), "steel_dark")
    cav = Part("cav")
    cav.add(prism([(0.0170, 0.0275), (0.0110, 0.0335), (-0.0110, 0.0335), (-0.0170, 0.0275),
                   (-0.0170, -0.003), (-0.0115, -0.011), (0.0115, -0.011), (0.0170, -0.003)],
                  0.318, axis="z", at=-0.280, bevel=0.0, segs=1), "port")
    slots = Part("slots")
    for i in range(4):
        z = -0.182 - 0.056 * i
        for s in (-1.0, 1.0):
            slots.add(box((s * 0.0230, 0.012, z), (0.0150, 0.0105, 0.034), bevel=0.0030, segs=2), "port")
        slots.add(box((0.0, -0.0165, z), (0.0105, 0.0120, 0.034), bevel=0.0028, segs=2), "port")
    hg.cut(cav)
    hg.cut(slots, min_vol=0.20)
    base.merge(hg)
    # 枪管螺母 + 护木前口钢箍 + 后端锁紧楔块
    base.add(tube((0.0, 0.016, -0.156), 0.0220, 0.0126, 0.020, axis="z", segs=16, bevel=0.0008), "steel")
    base.add(tube((0.0, 0.012, HG_FRONT - 0.002), 0.0225, 0.0128, 0.010, axis="z", segs=16, bevel=0.0008), "steel")
    base.add(tube((0.0, 0.012, HG_FRONT + 0.012), 0.0238, 0.0210, 0.008, axis="z", segs=16, bevel=0.0008), "steel_dark")
    _bx(base, (0.0, -0.006, -0.160), (0.032, 0.016, 0.012), "steel", bev=0.002, seg=1)
    for s in (-1.0, 1.0):
        add_screw(base, (s * 0.0200, -0.008, -0.160), axis="y", r=0.0026, h=0.0030, mat="steel_dark")
        # 护木侧面 QD 座
        base.add(tube((s * 0.0258, 0.024, -0.176), 0.0074, 0.0046, 0.005, axis="x", segs=10, bevel=0.0), "steel_dark")
    # 底部短段 M-LOK 附件导轨（前段）
    _slot_rail(base, (0.0, -0.0200, -0.398), (0.0115, 0.0090, 0.045), [-0.014, 0.014], 0.0070, mat="steel_dark")

    # ---- 枪管 + 外露短行程活塞导气箍
    barrel = [(-0.150, 0.0130), (-0.300, 0.0124), (-0.405, 0.0124), (-0.408, 0.0102),
              (-0.520, 0.0102), (-0.524, 0.0092), (-0.540, 0.0092), (-0.542, 0.0082),
              (MUZZLE_Z, 0.0082), (MUZZLE_Z, 0.0044), (MUZZLE_Z + 0.030, 0.0044)]
    base.add(lathe(barrel, segs=20, axis="z", origin=(0.0, BY), cap_end=False), "steel")
    base.add(prism([(-0.016, 0.000), (0.016, 0.000), (0.016, 0.030), (0.010, 0.042), (-0.010, 0.042), (-0.016, 0.030)],
                   0.040, axis="z", at=-0.438, bevel=0.0018, segs=1), "steel_dark")
    base.add(cyl((0.0, 0.037, -0.422), 0.0062, 0.032, axis="z", segs=10, bevel=0.0), "steel_dark")
    base.add(cyl((0.0, 0.037, -0.458), 0.0090, 0.012, axis="z", segs=10, bevel=0.0008), "steel")
    base.add(cyl((0.0, 0.030, -0.482), 0.0060, 0.016, axis="z", segs=10, bevel=0.0), "steel_dark")
    for s in (-1.0, 1.0):
        add_screw(base, (s * 0.0172, 0.014, -0.438), axis="x", r=0.0028, h=0.0034, mat="steel")
    _bx(base, (0.0, 0.043, -0.438), (0.010, 0.004, 0.026), "steel", bev=0.001, seg=1)
    # 左侧 QD / 前背带环
    base.add(tube((-0.0208, 0.012, -0.440), 0.0076, 0.0046, 0.005, axis="x", segs=10, bevel=0.0), "steel")
    base.add(tube((0.0, -0.002, -0.438), 0.0070, 0.0042, 0.005, axis="x", segs=10, bevel=0.0), "steel")
    # 枪口螺纹座
    base.add(tube((0.0, BY, MUZZLE_Z - 0.024), 0.0118, 0.0044, 0.030, axis="z", segs=16, bevel=0.0), "steel")
    parts.append(base)

    # ---- 弹匣：标准 / 快拔 / 扩容 + 45 / 60 发鼓
    parts.extend(_mags((0.0, -0.046, 0.032),
                       standard=(0.040, 0.180, 0.066, 6.0, 4.0, "polymer", 4),
                       quick=(0.040, 0.122, 0.066, 6.0, 3.0, "polymer", 3),
                       extended=(0.040, 0.215, 0.066, 6.0, 5.0, "polymer", 5)))

    # ---- 枪口装置全集：原厂三叉消焰器 + 轻量消音器
    mp, tip = _mcx_flash_hider(MUZZLE_Z, BY)
    mv = _muzzles(MUZZLE_Z, BY, 0.0095, none_part=mp, none_tip=tip)
    for key in ("suppressor", "muzzle_supp_heavy"):
        # 先彻底移除 _muzzles 里替换上的通用轻量消音器（否则同名 Part 会被重命名为 .001）
        _dispose(mv[key][0])
        mv[key] = _mcx_suppressor(MUZZLE_Z, BY, heavy=(key == "muzzle_supp_heavy"))
    for key, (mpart, mtip) in mv.items():
        parts.append(mpart)
        anchors.append(Anchor("MuzzleTip_" + key, (0.0, BY, mtip)))

    # ---- 紧凑折叠骨架托 + 前握把
    parts.extend(_mcx_stocks().values())
    parts.extend(build_grip_variants(-0.330, -0.0235).values())

    anchors.append(Anchor("Anchor_Muzzle", (0.0, BY, tip + 0.006)))
    anchors.append(Anchor("Anchor_GripRear", (0.0, -0.09, 0.10)))
    anchors.append(Anchor("Anchor_GripFront", (0.0, -0.04, -0.28)))
    anchors.append(Anchor("Anchor_Optic", (0.0, RAIL_Y + 0.0072, -0.05)))
    return parts, anchors


BUILDERS = {
    "hk416": build_hk416,
    "hk416x": build_hk416x,
    "scar_l": build_scar_l,
    "g36c": build_g36c,
    "fal": build_fal,
    "mcx": build_mcx,
}

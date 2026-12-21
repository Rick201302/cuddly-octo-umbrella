"""按兵种生成折面遮脸兵体：A 步枪兵 / B 重装 / C 侦察，以及暗影小队专用强化变体。

用法： blender --background --factory-startup --python tools/blender/gen_facet_characters.py -- --out <输出目录>
输出： soldier_body.glb / soldier_body_heavy.glb / soldier_body_scout.glb
       soldier_body_shadow_std.glb / soldier_body_shadow_heavy.glb / soldier_body_shadow_scout.glb
"""
import argparse
import os
import sys

import bpy

HERE = os.path.dirname(os.path.abspath(__file__))
TOOLS_DIR = os.path.dirname(HERE)
for _p in (HERE, TOOLS_DIR):
    if _p not in sys.path:
        sys.path.insert(0, _p)

import gen_soldier_glb as G  # noqa: E402
import gen_facet_head as F  # noqa: E402

# 输出名 -> (头型, 体型, 是否暗影强化)
VARIANTS = {
    "soldier_body": ("facet_a", "std", False),
    "soldier_body_heavy": ("facet_b", "heavy", False),
    "soldier_body_scout": ("facet_c", "lean", False),
    "soldier_body_shadow_std": ("facet_a", "std", True),
    "soldier_body_shadow_heavy": ("facet_b", "heavy", True),
    "soldier_body_shadow_scout": ("facet_c", "lean", True),
}


def _accent_material():
    mat = bpy.data.materials.get("MatAccent")
    if mat is not None:
        return mat
    mat = G.make_material("MatAccent", (0.42, 0.025, 0.012), metallic=0.0, roughness=0.35)
    bsdf = mat.node_tree.nodes.get("Principled BSDF")
    if bsdf:
        for key in ("Emission Color", "Emission"):
            if key in bsdf.inputs:
                bsdf.inputs[key].default_value = (0.90, 0.035, 0.012, 1.0)
                break
        if "Emission Strength" in bsdf.inputs:
            bsdf.inputs["Emission Strength"].default_value = 1.15
    return mat


def _shadow_head_extra(style):
    """暗影小队头部识别件：在镜片前加锐利红色发光眼缝，B 套保留原护目镜形体不加。"""
    mat_accent = _accent_material()
    out = []
    if style == "facet_a":
        def y_split(x):
            ax = abs(x)
            if ax <= 0.042:
                return -0.120 + max(0.0, ax - 0.008) * (0.012 / 0.034)
            return -0.108 + min(ax - 0.042, 0.038) * (0.014 / 0.038)
        for sgn in (-1.0, 1.0):
            p0 = (sgn * 0.012, y_split(0.012) - 0.0035, 1.6255)
            p1 = (sgn * 0.058, y_split(0.058) - 0.0035, 1.6360)
            beam = F._beam("ShadowVisorSlit_%d" % int(sgn), p0, p1, 0.009, 0.008, mat_accent)
            beam["ts_rule"] = "head"
            out.append(beam)
    elif style == "facet_c":
        def y_wide(x):
            return -0.126 + abs(x) * (0.034 / 0.084)
        for sgn in (-1.0, 1.0):
            p0 = (sgn * 0.010, y_wide(0.010) - 0.0035, 1.6245)
            p1 = (sgn * 0.055, y_wide(0.055) - 0.0035, 1.6345)
            beam = F._beam("ShadowVisorSlit_%d" % int(sgn), p0, p1, 0.009, 0.008, mat_accent)
            beam["ts_rule"] = "head"
            out.append(beam)
    return out


def _shadow_gear_extra(mat_gear, mat_metal, mat_uniform, mat_accent):
    """暗影小队装具：高立领、三层尖刺肩甲、胸前六边护心镜+红核、背后脊柱甲片与残破披肩、腿甲。"""
    out = []

    def add(obj, rule, tag):
        obj["ts_rule"] = rule
        obj.name = tag
        out.append(obj)
        return obj

    # 1) 高立领（只围绕颈侧与后颈，不遮新面罩）
    for sgn in (-1.0, 1.0):
        add(F._flat_box("ShadowCollarSide_%d" % int(sgn), (sgn * 0.086, 0.020, 1.430),
                        (0.062, 0.140, 0.115), mat_gear, (0.0, sgn * 20.0, 0.0), 0.0025),
            "spine", "ShadowCollarSide_%d" % int(sgn))
    add(F._flat_box("ShadowCollarBack", (0.0, 0.100, 1.452), (0.205, 0.050, 0.120),
                    mat_gear, (0.0, 0.0, 0.0), 0.0025), "spine", "ShadowCollarBack")

    # 2) 肩甲：三层叠片 + 竖鳍 + 双尖刺
    for sgn in (-1.0, 1.0):
        s = int(sgn)
        add(F._flat_box("ShadowPauldronTop_%d" % s, (sgn * 0.245, 0.005, 1.402),
                        (0.175, 0.225, 0.062), mat_gear, (0.0, sgn * 22.0, 0.0), 0.004),
            "spine", "ShadowPauldronTop_%d" % s)
        add(F._flat_box("ShadowPauldronMid_%d" % s, (sgn * 0.292, 0.005, 1.352),
                        (0.150, 0.200, 0.052), mat_metal, (0.0, sgn * 28.0, 0.0), 0.004),
            "spine", "ShadowPauldronMid_%d" % s)
        add(F._flat_box("ShadowPauldronLow_%d" % s, (sgn * 0.325, 0.005, 1.305),
                        (0.115, 0.170, 0.046), mat_gear, (0.0, sgn * 34.0, 0.0), 0.003),
            "spine", "ShadowPauldronLow_%d" % s)
        add(F._flat_box("ShadowPauldronFin_%d" % s, (sgn * 0.275, 0.030, 1.470),
                        (0.028, 0.150, 0.170), mat_metal, (0.0, sgn * 30.0, 0.0), 0.002),
            "spine", "ShadowPauldronFin_%d" % s)
        add(F._flat_tube("ShadowPauldronSpikeA_%d" % s,
                         [(sgn * 0.300, 0.020, 1.372), (sgn * 0.360, 0.020, 1.468), (sgn * 0.392, 0.020, 1.605)],
                         0.024, mat_metal, sides=4, end_radius=0.002),
            "spine", "ShadowPauldronSpikeA_%d" % s)
        add(F._flat_tube("ShadowPauldronSpikeB_%d" % s,
                         [(sgn * 0.320, 0.072, 1.342), (sgn * 0.375, 0.074, 1.405), (sgn * 0.415, 0.074, 1.470)],
                         0.017, mat_metal, sides=4, end_radius=0.002),
            "spine", "ShadowPauldronSpikeB_%d" % s)

    # 3) 胸前六边护心镜 + 金属内镜 + 红色菱形核心
    hex_pts = [(-0.082, 1.335), (-0.028, 1.365), (0.028, 1.365), (0.082, 1.335),
               (0.055, 1.185), (0.0, 1.142), (-0.055, 1.185)]
    add(F._panel_xz("ShadowChestHex", hex_pts, lambda x: -0.193 + abs(x) * 0.140, 0.024, mat_gear),
        "carrier", "ShadowChestHex")
    hex_in = [(x * 0.70, 1.255 + (z - 1.255) * 0.70) for (x, z) in hex_pts]
    add(F._panel_xz("ShadowChestHexInner", hex_in, lambda x: -0.201 + abs(x) * 0.140, 0.014, mat_metal),
        "carrier", "ShadowChestHexInner")
    add(F._flat_box("ShadowChestCore", (0.0, -0.206, 1.262), (0.040, 0.018, 0.040), mat_accent,
                    (0.0, 45.0, 0.0), 0.0008), "carrier", "ShadowChestCore")

    # 4) 背部脊柱甲片 + 残破披肩（下摆停在骨盆高度以上，跟随腰背）
    add(F._flat_box("ShadowSpinePlateA", (0.0, 0.168, 1.330), (0.205, 0.042, 0.090), mat_metal,
                    (0.0, 0.0, 0.0), 0.003), "spine", "ShadowSpinePlateA")
    add(F._flat_box("ShadowSpinePlateB", (0.0, 0.156, 1.232), (0.165, 0.038, 0.078), mat_metal,
                    (0.0, 0.0, 0.0), 0.003), "spine", "ShadowSpinePlateB")
    add(F._flat_box("ShadowSpinePlateC", (0.0, 0.142, 1.142), (0.125, 0.032, 0.068), mat_metal,
                    (0.0, 0.0, 0.0), 0.002), "spine", "ShadowSpinePlateC")
    cape_mid = [(-0.085, 1.375), (0.085, 1.375), (0.112, 1.060), (0.048, 0.975), (0.004, 1.028),
                (-0.056, 0.955), (-0.110, 1.065)]
    add(F._panel_xz("ShadowMantleMid", cape_mid, lambda x: 0.158 + abs(x) * 0.150, 0.012, mat_uniform),
        "spine", "ShadowMantleMid")
    for sgn in (-1.0, 1.0):
        s = int(sgn)
        cape_side = [(sgn * 0.092, 1.360), (sgn * 0.190, 1.318), (sgn * 0.218, 1.075),
                     (sgn * 0.160, 0.995), (sgn * 0.130, 1.058), (sgn * 0.085, 0.990)]
        if sgn < 0:
            cape_side = list(reversed(cape_side))
        add(F._panel_xz("ShadowMantleSide_%d" % s, cape_side, lambda x: 0.150 + abs(x) * 0.115, 0.011, mat_uniform),
            "spine", "ShadowMantleSide_%d" % s)

    # 5) 腿部：大腿工具袋/匕首 + 折面护胫（左右镜像）
    for sgn in (-1.0, 1.0):
        s = int(sgn)
        rule = "leg_r" if sgn > 0 else "leg_l"
        add(F._flat_box("ShadowThighRig_%d" % s, (sgn * 0.232, -0.006, 0.730),
                        (0.046, 0.100, 0.210), mat_gear, (0.0, sgn * 6.0, 0.0), 0.003),
            rule, "ShadowThighRig_%d" % s)
        add(F._flat_box("ShadowThighGrip_%d" % s, (sgn * 0.238, -0.040, 0.856),
                        (0.026, 0.040, 0.092), mat_metal, (0.0, sgn * 6.0, 0.0), 0.002),
            rule, "ShadowThighGrip_%d" % s)
        shin_pts = [(0.070, 0.455), (0.196, 0.440), (0.205, 0.235), (0.135, 0.125), (0.068, 0.235)]
        if sgn < 0:
            shin_pts = F._mirror(shin_pts)
        add(F._panel_xz("ShadowShinPlate_%d" % s, shin_pts,
                        lambda x: -0.080 + abs(abs(x) - 0.135) * 0.120, 0.020, mat_metal),
            rule, "ShadowShinPlate_%d" % s)
        add(F._flat_box("ShadowShinRidge_%d" % s, (sgn * 0.135, -0.090, 0.300),
                        (0.026, 0.030, 0.250), mat_gear, (0.0, 0.0, 0.0), 0.002),
            rule, "ShadowShinRidge_%d" % s)
    return out


def build_facet_soldier(head_style, body_style, shadow=False):
    base_head = G.build_head
    base_gear = G.build_tactical_gear
    if not shadow:
        return G.build_soldier(head_style, body_style)

    def shadow_head(style, mat_gear, mat_goggle, mat_metal, mat_uniform):
        # 暗影小队恢复全遮脸：沿用兵种折面遮脸头部，仅追加红色发光眼缝识别件，不露皮肤。
        parts = base_head(style, mat_gear, mat_goggle, mat_metal, mat_uniform)
        parts.extend(_shadow_head_extra(style))
        return parts

    def shadow_gear(mat_gear, mat_metal, mat_uniform):
        parts = base_gear(mat_gear, mat_metal, mat_uniform)
        mat_accent = _accent_material()
        parts.extend(_shadow_gear_extra(mat_gear, mat_metal, mat_uniform, mat_accent))
        # fit_gear 直接读 matrix_world：新建的斜角盒必须先刷新依赖图，否则会被烘到原点。
        bpy.context.view_layer.update()
        return parts

    G.build_head = shadow_head
    G.build_tactical_gear = shadow_gear
    try:
        return G.build_soldier(head_style, body_style)
    finally:
        G.build_head = base_head
        G.build_tactical_gear = base_gear


def main():
    argv = sys.argv
    argv = argv[argv.index("--") + 1:] if "--" in argv else []
    ap = argparse.ArgumentParser()
    ap.add_argument("--out", required=True)
    ap.add_argument("--only", default="")
    args = ap.parse_args(argv)
    os.makedirs(args.out, exist_ok=True)
    only = [s.strip() for s in args.only.split(",") if s.strip()]
    names = only if only else list(VARIANTS.keys())
    for name in names:
        if name not in VARIANTS:
            raise SystemExit("unknown variant: %s" % name)
        head_style, body_style, shadow = VARIANTS[name]
        body_obj = build_facet_soldier(head_style, body_style, shadow)
        G.report_metrics(body_obj, name)
        G.export_glb(os.path.join(args.out, name + ".glb"))
        print("FACET_BUILT %s head=%s body=%s shadow=%s" % (name, head_style, body_style, shadow))


if __name__ == "__main__":
    main()

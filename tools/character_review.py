"""人物外观真实 Blender 审阅渲染（只读 GLB，只写 --out 指定的临时目录）。

用法（Blender 5.3 后台）：
  blender --background --python tools/character_review.py -- \
    --glb assets/characters/soldier_body.glb --out %TEMP%/ts_char_review/before \
    --tag before --views front,three_quarter,face,back,pose --samples 24

机位：front / three_quarter / back / face（面部特写）/ torso（胸挂）/ pose（骨架弯曲）。
同一套灯光、机位和采样对 before/after 渲染，用来看真实轮廓、面部与装备细节，
不替代游戏内 GPU 实机验收。姿态渲染用肩/髋/膝/头各转一定角度，检查蒙皮是否撕裂。
"""
import argparse
import math
import os
import sys
import time

import bpy
from mathutils import Vector, Matrix


def parse_args():
    argv = sys.argv
    argv = argv[argv.index("--") + 1:] if "--" in argv else []
    ap = argparse.ArgumentParser(description="TacticalStrike character review renderer")
    ap.add_argument("--glb", required=True)
    ap.add_argument("--out", required=True)
    ap.add_argument("--tag", default="view")
    ap.add_argument("--views", default="front,three_quarter,face,back,pose")
    ap.add_argument("--samples", type=int, default=24)
    ap.add_argument("--res", default="760x960")
    ap.add_argument("--gun", default=DEFAULT_GUN)
    return ap.parse_args(argv)


# name: (camera position, look-at target, focal mm, res_x, res_y)
VIEWS = {
    # 导入后的角色面朝 +Y（导出时已镜像到 Godot 的 -Z 前向）。
    "front": ((0.0, 4.9, 1.06), (0.0, 0.0, 0.92), 62.0, 760, 960),
    "three_quarter": ((2.65, 4.1, 1.48), (0.0, 0.0, 0.92), 62.0, 760, 960),
    "back": ((-1.25, -4.55, 1.32), (0.0, 0.0, 0.92), 62.0, 760, 960),
    "side": ((4.5, 1.1, 1.12), (0.0, 0.0, 0.92), 62.0, 760, 960),
    "face": ((0.34, 0.86, 1.69), (0.0, 0.02, 1.628), 70.0, 900, 900),
    "face_front": ((0.0, 0.78, 1.64), (0.0, 0.02, 1.628), 70.0, 900, 900),
    "torso": ((0.62, 1.35, 1.42), (0.0, 0.02, 1.24), 66.0, 900, 900),
    "back_detail": ((0.75, -1.55, 1.5), (0.0, -0.05, 1.24), 64.0, 900, 900),
    "boots": ((0.75, 1.05, 0.45), (0.0, 0.04, 0.24), 68.0, 900, 900),
    "pose": ((1.05, 4.35, 1.42), (0.0, 0.10, 0.96), 62.0, 760, 960),
    "pose_side": ((4.5, 1.1, 1.12), (0.0, 0.0, 0.92), 62.0, 760, 960),
    "torso_side": ((1.55, 0.35, 1.30), (0.0, 0.0, 1.24), 66.0, 900, 900),
    "aim": ((1.35, 4.45, 1.44), (0.03, 0.22, 1.10), 62.0, 760, 960),
    "aim_front": ((0.0, 4.5, 1.34), (0.0, 0.22, 1.10), 62.0, 760, 960),
    "aim_side": ((4.6, 1.05, 1.32), (0.0, 0.22, 1.10), 62.0, 760, 960),
    "aim_three_quarter": ((2.7, 4.0, 1.55), (0.0, 0.22, 1.05), 62.0, 760, 960),
}


def look_at(obj, target):
    d = Vector(target) - obj.location
    obj.rotation_euler = d.to_track_quat("-Z", "Y").to_euler()


def setup_stage(args):
    scene = bpy.context.scene
    scene.render.engine = "CYCLES"
    scene.cycles.device = "CPU"
    scene.cycles.samples = args.samples
    try:
        scene.cycles.use_denoising = True
    except Exception:
        pass
    scene.render.image_settings.file_format = "PNG"
    scene.render.film_transparent = False
    try:
        scene.view_settings.look = "AgX - Medium High Contrast"
    except Exception:
        pass

    world = bpy.data.worlds.new("CharReviewWorld")
    scene.world = world
    world.use_nodes = True
    bg = world.node_tree.nodes.get("Background")
    if bg:
        bg.inputs["Color"].default_value = (0.075, 0.085, 0.10, 1.0)
        bg.inputs["Strength"].default_value = 0.55

    # neutral ground so boots/contact shadows read
    bpy.ops.mesh.primitive_plane_add(size=40, location=(0, 0, 0))
    ground = bpy.context.active_object
    gm = bpy.data.materials.new("ReviewGround")
    gm.use_nodes = True
    gb = gm.node_tree.nodes.get("Principled BSDF")
    if gb:
        gb.inputs["Base Color"].default_value = (0.11, 0.12, 0.13, 1.0)
        gb.inputs["Roughness"].default_value = 0.93
    ground.data.materials.append(gm)

    def area(name, pos, power, color, size, target=(0, 0, 1.2)):
        data = bpy.data.lights.new(name, "AREA")
        data.energy = power
        data.color = color
        data.size = size
        ob = bpy.data.objects.new(name, data)
        scene.collection.objects.link(ob)
        ob.location = pos
        look_at(ob, target)
        return ob

    area("Key", (-1.9, 2.8, 2.9), 110.0, (1.0, 0.95, 0.87), 1.8)
    area("Fill", (2.3, 1.8, 1.7), 34.0, (0.78, 0.86, 1.0), 2.2)
    area("Rim", (1.1, -2.6, 2.5), 95.0, (0.86, 0.92, 1.0), 1.2)
    area("LowFront", (-0.3, 1.5, 0.35), 10.0, (1.0, 0.9, 0.8), 1.0, (0, 0, 1.0))

    cam_data = bpy.data.cameras.new("ReviewCam")
    cam = bpy.data.objects.new("ReviewCam", cam_data)
    scene.collection.objects.link(cam)
    scene.camera = cam
    return cam



def apply_pose():
    """适度弯曲肩、髋、膝、头：只为检查蒙皮和挂件是否随骨骼走。"""
    arm = None
    for ob in bpy.context.scene.objects:
        if ob.type == "ARMATURE":
            arm = ob
            break
    if arm is None:
        return []
    changed = []
    # (bone, axis index, degrees). 轴角是 Blender 骨骼局部轴；正负在渲染里目检。
    pose = [("thigh_l", 0, -38.0), ("shin_l", 0, 48.0), ("thigh_r", 0, 12.0),
            ("spine", 0, -6.0), ("spine", 2, 10.0), ("head", 2, -18.0)]
    if "upper_arm_r" in arm.pose.bones:
        pose += [("upper_arm_r", 0, -42.0), ("forearm_r", 0, -78.0),
                 ("upper_arm_l", 0, -52.0), ("forearm_l", 0, -64.0)]
    for bone_name, axis, deg in pose:
        pb = arm.pose.bones.get(bone_name)
        if pb is None:
            continue
        pb.rotation_mode = "XYZ"
        e = list(pb.rotation_euler)
        e[axis] = math.radians(deg)
        pb.rotation_euler = e
        changed.append(bone_name)
    bpy.context.view_layer.update()
    return changed


DEFAULT_GUN = os.path.join(os.path.dirname(os.path.dirname(os.path.abspath(__file__))), "assets", "weapons", "hk416.glb")


def enhance_fabric_materials():
    """Review-only procedural cloth shading (weave bump + roughness variation) injected into
    the imported GLB's MatUniform/MatGear/MatBoot. NOT exported to the GLB: the game uses
    CharacterMaterials (camo + cloth normal triplanar) at runtime, so this only makes the
    offline review renders show the intended fabric micro-surface, not a baked texture."""
    for mat in bpy.data.materials:
        nm = mat.name.split(".")[0]
        if nm not in ("MatUniform", "MatGear", "MatBoot") or not mat.use_nodes:
            continue
        nt = mat.node_tree
        bsdf = next((n for n in nt.nodes if n.type == "BSDF_PRINCIPLED"), None)
        if bsdf is None:
            continue
        tc = nt.nodes.new("ShaderNodeTexCoord")
        mapping = nt.nodes.new("ShaderNodeMapping")
        mapping.inputs["Scale"].default_value = (600.0, 600.0, 240.0) if nm != "MatGear" else (420.0, 420.0, 170.0)
        nt.links.new(tc.outputs["Object"], mapping.inputs["Vector"])
        noise = nt.nodes.new("ShaderNodeTexNoise")
        noise.inputs["Scale"].default_value = 1.0
        noise.inputs["Detail"].default_value = 2.5
        noise.inputs["Roughness"].default_value = 0.7
        nt.links.new(mapping.outputs["Vector"], noise.inputs["Vector"])
        bump = nt.nodes.new("ShaderNodeBump")
        bump.inputs["Strength"].default_value = 0.30 if nm != "MatGear" else 0.42
        bump.inputs["Distance"].default_value = 0.0022
        nt.links.new(noise.outputs["Fac"], bump.inputs["Height"])
        nt.links.new(bump.outputs["Normal"], bsdf.inputs["Normal"])
        rng = nt.nodes.new("ShaderNodeMapRange")
        rng.inputs["From Min"].default_value = 0.30
        rng.inputs["From Max"].default_value = 0.70
        rng.inputs["To Min"].default_value = 0.74
        rng.inputs["To Max"].default_value = 0.95
        nt.links.new(noise.outputs["Fac"], rng.inputs["Value"])
        nt.links.new(rng.outputs["Result"], bsdf.inputs["Roughness"])
        print("CHAR_REVIEW fabric review nodes:", nm)


def load_review_gun(path):
    """Import the real project rifle GLB for the offline hold pose. Only the default
    attachment set is shown (runtime strips the variants); the GLB itself is untouched."""
    before = set(bpy.data.objects)
    bpy.ops.import_scene.gltf(filepath=path)
    new = [o for o in bpy.data.objects if o not in before]
    keep = {"Base", "Stock_standard", "Mag_standard", "Grip_grip_ergo", "Muzzle_flash_hider"}
    gun_meshes = []
    tris = 0
    for o in new:
        if o.type == "MESH":
            o.hide_render = o.name not in keep
            if o.name in keep:
                o.data.calc_loop_triangles()
                tris += len(o.data.loop_triangles)
                gun_meshes.append(o)
    print("CHAR_REVIEW gun %s tris=%d parts=%s" % (os.path.basename(path), tris, sorted(o.name for o in gun_meshes)))
    return new, gun_meshes


def _aim_bone(pb, target):
    bpy.context.view_layer.update()
    head = pb.head.copy()
    cur = (pb.tail - pb.head).normalized()
    des = -(Vector(target) - head).normalized()
    q = cur.rotation_difference(des)
    R = q.to_matrix().to_4x4()
    pb.matrix = Matrix.Translation(head) @ R @ Matrix.Translation(-head) @ pb.matrix.copy()
    bpy.context.view_layer.update()


def _solve_arm(arm, side, wrist_target, pole_dir):
    ua = arm.pose.bones["upper_arm_" + side]
    fa = arm.pose.bones["forearm_" + side]
    bpy.context.view_layer.update()
    S = ua.head.copy()
    L1 = (arm.data.bones["forearm_" + side].head_local - arm.data.bones["upper_arm_" + side].head_local).length
    L2 = (arm.data.bones["hand_" + side].head_local - arm.data.bones["forearm_" + side].head_local).length
    T = Vector(wrist_target)
    v = T - S
    d = min(max(v.length, abs(L1 - L2) + 0.002), L1 + L2 - 0.002)
    v.normalize()
    a = (L1 * L1 - L2 * L2 + d * d) / (2.0 * d)
    h = math.sqrt(max(0.0, L1 * L1 - a * a))
    mid = S + v * a
    p = Vector(pole_dir)
    perp = p - v * p.dot(v)
    if perp.length < 1e-5:
        perp = Vector((0.0, 0.0, -1.0))
    elbow = mid + perp.normalized() * h
    _aim_bone(ua, elbow)
    _aim_bone(fa, T)
    return elbow


def apply_aim_pose(arm, gun_meshes):
    """Two-hand rifle hold: real project hk416.glb anchors (Anchor_GripRear / Anchor_GripFront)
    drive the wrist targets; an analytic 2-bone IK bends both elbows. Offline review only."""
    for bone_name, axis, deg in [("thigh_l", 0, -22.0), ("shin_l", 0, 30.0), ("thigh_r", 0, 8.0),
                                 ("shin_r", 0, 10.0), ("spine", 0, -4.0), ("spine", 2, 10.0),
                                 ("head", 0, 3.0), ("head", 2, -8.0)]:
        pb = arm.pose.bones.get(bone_name)
        if pb is None:
            continue
        pb.rotation_mode = "XYZ"
        e = list(pb.rotation_euler)
        e[axis] = math.radians(deg)
        pb.rotation_euler = e
    bpy.context.view_layer.update()
    # review coords after glTF import: character faces +Y, its right = +X, up = +Z
    G = (Matrix.Translation((0.170, 0.275, 1.385)) @ Matrix.Rotation(math.radians(8.0), 4, "Z")
         @ Matrix.Rotation(math.radians(-4.0), 4, "X"))
    for o in gun_meshes:
        o.matrix_world = G @ o.matrix_world
    bpy.context.view_layer.update()
    rear = G @ Vector((0.0, -0.100, -0.090))
    front = G @ Vector((0.0, 0.260, -0.040))
    _solve_arm(arm, "r", rear + Vector((0.02, -0.075, 0.045)), Vector((0.15, -0.05, -1.0)))
    _solve_arm(arm, "l", front + Vector((-0.01, -0.085, 0.065)), Vector((-0.3, -0.1, -1.0)))
    print("CHAR_REVIEW aim grip_rear=%s grip_front=%s hand_r=%s hand_l=%s" % (
        tuple(round(x, 3) for x in rear), tuple(round(x, 3) for x in front),
        tuple(round(x, 3) for x in arm.pose.bones["hand_r"].head),
        tuple(round(x, 3) for x in arm.pose.bones["hand_l"].head)))


def main():
    args = parse_args()
    os.makedirs(args.out, exist_ok=True)
    bpy.ops.wm.read_factory_settings(use_empty=True)
    t0 = time.time()
    bpy.ops.import_scene.gltf(filepath=os.path.abspath(args.glb))
    meshes = [o for o in bpy.context.scene.objects if o.type == "MESH"]
    if not meshes:
        raise SystemExit("no mesh imported from " + args.glb)
    tris = 0
    for ob in meshes:
        ob.data.calc_loop_triangles()
        tris += len(ob.data.loop_triangles)
    rigs = [o for o in bpy.context.scene.objects if o.type == "ARMATURE"]
    bone_names = sorted({b.name for r in rigs for b in r.data.bones})
    skinned = any(m.find_armature() is not None for m in meshes)
    print("CHAR_REVIEW imported meshes=%d tris=%d rigs=%d skinned=%s bones=%d %s" % (
        len(meshes), tris, len(rigs), skinned, len(bone_names), ",".join(bone_names)))
    enhance_fabric_materials()
    arm_obj = rigs[0] if rigs else None
    gun_new, gun_meshes = ([], [])
    if arm_obj is not None and os.path.exists(args.gun):
        gun_new, gun_meshes = load_review_gun(args.gun)
    cam = setup_stage(args)
    names = [n.strip() for n in args.views.split(",") if n.strip()]
    if names == ["all"]:
        names = list(VIEWS.keys())
    written = []
    state = {"pose": None}
    for name in names:
        if name not in VIEWS:
            print("CHAR_REVIEW skip unknown view", name)
            continue
        want_aim = name.startswith("aim") and arm_obj is not None and gun_meshes
        for o in gun_new:
            if o.type == "MESH":
                keep = o.name in {"Base", "Stock_standard", "Mag_standard", "Grip_grip_ergo", "Muzzle_flash_hider"}
                o.hide_render = not (want_aim and keep)
        if want_aim and state["pose"] != "aim":
            apply_aim_pose(arm_obj, gun_meshes)
            state["pose"] = "aim"
        elif name.startswith("pose") and state["pose"] is None:
            apply_pose()
            state["pose"] = "pose"
        pos, target, focal, rx, ry = VIEWS[name]
        scene = bpy.context.scene
        scene.render.resolution_x = rx
        scene.render.resolution_y = ry
        scene.render.resolution_percentage = 100
        cam.location = pos
        cam.data.lens = focal
        cam.data.sensor_fit = "AUTO"
        look_at(cam, target)
        # look_at for the pose view must be recomputed after using three_quarter values
        path = os.path.join(args.out, "%s_%s.png" % (args.tag, name))
        scene.render.filepath = path
        bpy.ops.render.render(write_still=True)
        written.append(path)
        print("CHAR_REVIEW wrote", path)
    print("CHAR_REVIEW done in %.1fs: %s" % (time.time() - t0, ", ".join(written)))


if __name__ == "__main__":
    main()
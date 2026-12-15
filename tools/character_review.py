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
from mathutils import Vector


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
    "pose": ((2.65, 4.1, 1.48), (0.0, 0.0, 0.92), 62.0, 760, 960),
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



def add_arms(args):
    """合体审阅：游戏里 soldier_body 是蒙皮躯干，手臂由 soldier_arms.glb 的
    UpperArm/ForeArm/GloveR/GloveL 在运行时按肩-肘-腕 IK 摆放（不是同一张蒙皮）。
    这里在同一 Blender 场景里按同一思路拼出双臂，只为看全身比例/材质；pose 视图前隐藏。"""
    arms_path = os.path.join(os.path.dirname(os.path.abspath(args.glb)), "soldier_arms.glb")
    if not os.path.exists(arms_path):
        print("CHAR_REVIEW no soldier_arms.glb next to body, arms skipped")
        return []
    before = set(bpy.data.objects)
    bpy.ops.import_scene.gltf(filepath=arms_path)
    new = [o for o in bpy.data.objects if o not in before]
    parts = {}
    for o in new:
        if o.type != "MESH":
            continue
        base = o.name.split(".")[0]
        parts[base] = o
        mw = o.matrix_world.copy()
        o.parent = None
        o.matrix_world = mw
        bpy.ops.object.select_all(action="DESELECT")
        o.select_set(True)
        bpy.context.view_layer.objects.active = o
        bpy.ops.object.transform_apply(location=True, rotation=True, scale=True)
    print("CHAR_REVIEW arms parts", sorted(parts.keys()))
    arm_objs = list(parts.values())

    def place(name, start, end):
        ob = parts.get(name)
        if ob is None:
            return
        v = Vector(end) - Vector(start)
        ob.location = (Vector(start) + Vector(end)) * 0.5
        ob.rotation_mode = "QUATERNION"
        ob.rotation_quaternion = v.to_track_quat("Z", "Y")
        ob.scale = (1.0, 1.0, v.length)

    for side, sx in (("R", -1.0), ("L", 1.0)):
        sh = Vector((sx * 0.180, 0.010, 1.385))
        el = Vector((sx * 0.238, 0.040, 1.070))
        wr = Vector((sx * 0.246, 0.105, 0.790))
        place("UpperArm", sh, el)
        place("ForeArm", el, wr)
        g = parts.get("Glove" + side)
        if g is not None:
            g.location = wr + Vector((0.0, 0.004, -0.020))
            g.scale = (1.0, 1.0, 1.0)
        print("CHAR_REVIEW arm", side, "shoulder", tuple(round(x, 3) for x in sh), "bbox", [round(x, 3) for x in parts["UpperArm"].dimensions] if "UpperArm" in parts else None)
    return arm_objs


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
    pose = [("thigh_l", 0, -38.0), ("shin_l", 0, 48.0), ("thigh_r", 0, 10.0),
            ("spine", 2, 12.0), ("head", 2, -24.0)]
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
    arm_objs = add_arms(args)
    for ao in arm_objs:
        ao.data.calc_loop_triangles()
        tris += len(ao.data.loop_triangles)
    print("CHAR_REVIEW imported meshes=%d tris=%d" % (len(meshes) + len(arm_objs), tris))
    cam = setup_stage(args)
    names = [n.strip() for n in args.views.split(",") if n.strip()]
    if names == ["all"]:
        names = list(VIEWS.keys())
    written = []
    posed = False
    for name in names:
        if name not in VIEWS:
            print("CHAR_REVIEW skip unknown view", name)
            continue
        for ao in arm_objs:
            ao.hide_render = (name == "pose")
        if name == "pose" and not posed:
            apply_pose()
            posed = True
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
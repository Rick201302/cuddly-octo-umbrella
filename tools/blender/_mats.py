import bpy, os
OUT = r"D:\deepseek\AI_NAS\TacticalStrike\assets\maps\models\facade"
for n in ("band_4m","cornice_4m","shop_front","window_surround"):
    bpy.ops.wm.read_factory_settings(use_empty=True)
    bpy.ops.import_scene.gltf(filepath=os.path.join(OUT, n + ".glb"))
    for o in bpy.data.objects:
        if o.type != "MESH":
            continue
        for slot in o.material_slots:
            m = slot.material
            if not m or not m.use_nodes:
                continue
            b = m.node_tree.nodes.get("Principled BSDF")
            c = b.inputs["Base Color"].default_value
            print("MAT %-20s %s  base=(%.3f,%.3f,%.3f) metal=%.2f rough=%.2f  viewport=(%.2f,%.2f,%.2f)" % (
                n, m.name, c[0], c[1], c[2],
                b.inputs["Metallic"].default_value, b.inputs["Roughness"].default_value,
                m.diffuse_color[0], m.diffuse_color[1], m.diffuse_color[2]))

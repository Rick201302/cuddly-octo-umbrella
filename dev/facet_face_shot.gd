extends Node3D
## 折面遮脸头部原型预览 + 契约自检（窗口模式运行，headless 不出图）。
## 用法：godot --path D:/deepseek/AI_NAS/TacticalStrike --resolution 1600x900 res://dev/facet_face_shot.tscn
## 输出：tools/blender/facet_variants/review/*.png

const EnemyAgentScript := preload("res://scripts/ai/enemy.gd")
const EnemyTypesScript := preload("res://scripts/ai/enemy_types.gd")
const FactionsScript := preload("res://scripts/ai/factions.gd")
const CharacterAppearance := preload("res://scripts/ai/character_appearance.gd")
const OUT_DIR := "D:/deepseek/AI_NAS/TacticalStrike/tools/blender/facet_variants/review"
const MATERIALS := ["MatUniform", "MatGear", "MatBoot", "MatGoggle", "MatMetal"]
const PROTOS := [
	{"tag": "facet_a", "kind": "rifleman", "glb": "res://tools/blender/facet_variants/facet_a.glb"},
	{"tag": "facet_b", "kind": "heavy", "glb": "res://tools/blender/facet_variants/facet_b.glb"},
	{"tag": "facet_c", "kind": "scout", "glb": "res://tools/blender/facet_variants/facet_c.glb"},
]

var _cam: Camera3D
var _fail := 0


func _check(ok: bool, text: String) -> void:
	print("FACET: %s %s" % ["OK" if ok else "FAIL", text])
	if not ok:
		_fail += 1


func _ready() -> void:
	DirAccess.make_dir_recursive_absolute(OUT_DIR)
	_setup_world()
	_contract_check_all()

	for p: Dictionary in PROTOS:
		var group := Node3D.new()
		group.name = "Solo_" + String(p["tag"])
		add_child(group)
		_spawn(String(p["kind"]), String(p["glb"]), 0.0, group)
		await get_tree().create_timer(0.5).timeout
		_check_runtime(String(p["tag"]), group)
		await _shot_closeups(String(p["tag"]))
		group.queue_free()
		await get_tree().create_timer(0.2).timeout

	# 三套同排，检查头部比例与彼此的风格差异
	var row := Node3D.new()
	row.name = "Row"
	add_child(row)
	for i in range(PROTOS.size()):
		_spawn(String(PROTOS[i]["kind"]), String(PROTOS[i]["glb"]), (float(i) - 1.0) * 0.78, row)
	await get_tree().create_timer(0.6).timeout
	_cam.fov = 26.0
	_cam.position = Vector3(0.0, 1.12, 4.9)
	_cam.look_at(Vector3(0.0, 1.0, 0.0))
	await _capture("row_full.png")
	_cam.fov = 22.0
	_cam.position = Vector3(0.0, 1.63, 3.55)
	_cam.look_at(Vector3(0.0, 1.60, 0.0))
	await _capture("row_heads.png")
	_cam.fov = 18.0
	_cam.position = Vector3(0.95, 1.80, 3.15)
	_cam.look_at(Vector3(0.0, 1.60, 0.0))
	await _capture("row_heads_angle.png")
	row.queue_free()
	await get_tree().create_timer(0.2).timeout

	# Boss 走专属模型，确认红色目镜仍在
	var boss_group := Node3D.new()
	boss_group.name = "Boss"
	add_child(boss_group)
	_spawn("boss", "", 0.0, boss_group, "shadow_final")
	await get_tree().create_timer(0.6).timeout
	_check_runtime("boss", boss_group)
	var boss_head := _head_target(boss_group)
	print("FACET: boss head_target=%s" % str(boss_head))
	_cam.fov = 18.0
	_cam.position = boss_head + Vector3(0.0, 0.02, 1.95)
	_cam.look_at(boss_head)
	await _capture("boss_front.png")
	_cam.position = boss_head + Vector3(0.86, 0.06, 1.72)
	_cam.look_at(boss_head)
	await _capture("boss_angle.png")
	boss_group.queue_free()

	print("FACET: DONE fail=%d" % _fail)
	get_tree().quit(0 if _fail == 0 else 1)


func _setup_world() -> void:
	var cam := Camera3D.new()
	cam.fov = 22.0
	cam.near = 0.05
	cam.far = 60.0
	add_child(cam)
	cam.current = true
	_cam = cam

	var sun := DirectionalLight3D.new()
	sun.light_energy = 1.55
	sun.rotation_degrees = Vector3(-36.0, -36.0, 0.0)
	sun.shadow_enabled = true
	add_child(sun)
	# 弱补光从另一侧打亮切面暗部，不压掉折面明暗对比
	var fill := DirectionalLight3D.new()
	fill.light_energy = 0.32
	fill.rotation_degrees = Vector3(-12.0, 55.0, 0.0)
	fill.shadow_enabled = false
	add_child(fill)

	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.26, 0.27, 0.29)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.78, 0.80, 0.84)
	env.ambient_light_energy = 0.62
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	var ground := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(20, 20)
	ground.mesh = plane
	var gmat := StandardMaterial3D.new()
	gmat.albedo_color = Color(0.30, 0.31, 0.32)
	gmat.roughness = 0.95
	ground.material_override = gmat
	add_child(ground)


func _shot_closeups(tag: String) -> void:
	# 长焦小视场拉近：重装兵等兵体带 body_scale，用骨架 head 骨定位，不写死高度。
	var target := _head_target(get_node("Solo_" + tag))
	_cam.fov = 8.4
	_cam.position = target + Vector3(0.0, 0.010, 2.80)
	_cam.look_at(target)
	await _capture(tag + "_front.png")
	_cam.position = target + Vector3(1.40, 0.050, 2.42)
	_cam.look_at(target)
	await _capture(tag + "_angle.png")
	_cam.position = target + Vector3(2.75, 0.018, 0.35)
	_cam.look_at(target)
	await _capture(tag + "_side.png")
	_cam.fov = 14.0
	_cam.position = Vector3(0.70, 1.78, 3.10)
	_cam.look_at(Vector3(0.0, 1.50, 0.0))
	await _capture(tag + "_bust.png")


func _spawn(kind: String, glb: String, x: float, parent: Node3D, faction: String = "bandit") -> Node3D:
	var holder := Node3D.new()
	holder.name = "Holder_" + kind
	parent.add_child(holder)
	holder.position = Vector3(x, 0.0, 0.0)
	# 兵体默认面朝 -Z；转 180° 让正面朝相机（相机在 +Z）。
	holder.rotation.y = PI
	var type_def: Dictionary = FactionsScript.apply_modifiers(faction, EnemyTypesScript.by_kind(kind)).duplicate(true)
	if glb != "":
		type_def["body_glb"] = glb
	var agent = EnemyAgentScript.new()
	agent.kind = kind
	agent.faction_id = faction
	agent.is_commander = false
	agent.duty = str(type_def.get("role", ""))
	agent.build_proxy_visual(holder, type_def)
	# 代理视觉的节点已挂到 holder；agent 本体未入树，释放掉避免退出时 ObjectDB 泄漏。
	agent.free()
	print("FACET: spawn %s/%s body_glb=%s" % [faction, kind, glb])
	return holder


func _capture(fname: String) -> void:
	await get_tree().create_timer(0.25).timeout
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var path := OUT_DIR + "/" + fname
	var err := img.save_png(path)
	print("FACET_SHOT: %s err=%d" % [path, err])


# ---------------------------------------------------------------- 契约自检

func _contract_check_all() -> void:
	for p: Dictionary in PROTOS:
		_contract_glb(String(p["tag"]), String(p["glb"]))


func _contract_glb(tag: String, path: String) -> void:
	_check(ResourceLoader.exists(path), "%s GLB 已导入可加载 %s" % [tag, path])
	if not ResourceLoader.exists(path):
		return
	var ps := load(path) as PackedScene
	_check(ps != null, "%s GLB 能作为 PackedScene 加载" % tag)
	if ps == null:
		return
	var inst := ps.instantiate()
	add_child(inst)
	var skel: Skeleton3D = null
	for n in inst.find_children("*", "Skeleton3D", true, false):
		skel = n as Skeleton3D
		break
	_check(skel != null and skel.get_bone_count() == 13, "%s 13 根骨（实际 %d）" % [tag, skel.get_bone_count() if skel != null else -1])
	var sm := inst.find_child("SoldierMesh", true, false) as MeshInstance3D
	_check(sm != null and sm.mesh != null, "%s 含 SoldierMesh" % tag)
	if sm != null and sm.mesh != null:
		var mesh: Mesh = sm.mesh
		_check(mesh.get_surface_count() == 5, "%s 5 个材质表面（实际 %d）" % [tag, mesh.get_surface_count()])
		var mats: Array = []
		var bad_weight_verts := 0
		for si in mesh.get_surface_count():
			var mat: Material = mesh.surface_get_material(si)
			mats.append(String(mat.resource_name) if mat != null else "")
			var arrays: Array = mesh.surface_get_arrays(si)
			var weights: Variant = arrays[Mesh.ARRAY_WEIGHTS]
			var vcount: int = int(mesh.surface_get_array_len(si))
			if weights is PackedFloat32Array and weights.size() >= vcount * 4:
				for vi in vcount:
					var wsum := 0.0
					for k in 4:
						wsum += weights[vi * 4 + k]
					if wsum < 0.5:
						bad_weight_verts += 1
		for m: String in MATERIALS:
			_check(m in mats, "%s 材质名保留 %s" % [tag, m])
		for m: Variant in mats:
			_check(String(m) in CharacterAppearance.MATERIAL_WHITELIST, "%s 材质 %s 在白名单内" % [tag, String(m)])
		_check(not ("MatSkin" in mats) and not ("MatEye" in mats), "%s 无皮肤/眼球材质" % tag)
		_check(bad_weight_verts == 0, "%s 顶点权重和全部有效（异常 %d）" % [tag, bad_weight_verts])
		_check(sm.skin != null and sm.skin.get_bind_count() == 13, "%s Skin 含 13 个 inverse bind" % tag)
		var aabb: AABB = mesh.get_aabb()
		_check(aabb.size.y > 1.6 and aabb.size.y < 1.85, "%s 身高 %.3f" % [tag, aabb.size.y])
	inst.queue_free()


func _head_target(root: Node3D) -> Vector3:
	for n in root.find_children("*", "Skeleton3D", true, false):
		var skel := n as Skeleton3D
		var idx := skel.find_bone("head")
		if idx >= 0:
			var p: Vector3 = skel.global_transform * skel.get_bone_global_rest(idx).origin
			return Vector3(p.x, p.y + 0.055, p.z)
	return Vector3(0.0, 1.615, 0.0)


func _group_aabb(root: Node3D) -> AABB:
	var out := AABB()
	var first := true
	for n in root.find_children("*", "MeshInstance3D", true, false):
		var mi := n as MeshInstance3D
		if mi.mesh == null or not mi.is_visible_in_tree():
			continue
		var box: AABB = mi.global_transform * mi.get_aabb()
		if first:
			out = box
			first = false
		else:
			out = out.merge(box)
	return out


func _check_runtime(tag: String, group: Node3D) -> void:
	var meshes := 0
	var skels := 0
	for n in group.find_children("*", "MeshInstance3D", true, false):
		if (n as MeshInstance3D).mesh != null:
			meshes += 1
	for n in group.find_children("*", "Skeleton3D", true, false):
		skels += 1
	_check(meshes > 0, "%s 运行时代理视觉已建网格（%d 个 MeshInstance3D）" % [tag, meshes])
	_check(skels > 0, "%s 运行时含 Skeleton3D（%d）" % [tag, skels])

extends Node3D

## 特写自检（clip-fix）：一把步枪兵，三个机位拍「枪位 + 双手 + 腕口」，
## 同时打印枪/腕/肘的实测数值，方便和公式对照。

const EnemyAgentScript := preload("res://scripts/ai/enemy.gd")
const EnemyTypesScript := preload("res://scripts/ai/enemy_types.gd")
const FactionsScript := preload("res://scripts/ai/factions.gd")
const FpHandsScript := preload("res://scripts/player/fp_hands.gd")

const SHOTS := [
	["wrist", Vector3(0.62, 1.20, -0.62), Vector3(0.19, 1.30, -0.30)],
	["front_left", Vector3(-0.70, 1.46, -1.00), Vector3(0.06, 1.32, -0.40)],
	["right", Vector3(1.00, 1.40, -0.55), Vector3(0.10, 1.30, -0.34)],
	["top", Vector3(0.04, 1.98, -0.52), Vector3(0.04, 1.34, -0.34)],
	["front", Vector3(0.10, 1.40, -1.32), Vector3(0.10, 1.28, -0.32)],
	["kinds", Vector3(0.95, 1.52, -1.95), Vector3(0.0, 1.30, -0.42)],
]


func _ready() -> void:
	_build_stage()
	var type_def: Dictionary = FactionsScript.apply_modifiers(
		"bandit", EnemyTypesScript.by_kind("rifleman"))
	var holder := Node3D.new()
	add_child(holder)
	var agent: Node = EnemyAgentScript.new()
	agent.kind = "rifleman"
	agent.faction_id = "bandit"
	agent.build_proxy_visual(holder, type_def)

	var joints: Dictionary = agent.get("_arm_joints")
	for key: String in ["rs", "re", "rh", "ls", "le", "lh"]:
		print("CLIPJOINT: ", key, " = ", joints.get(key, Vector3.ZERO))
	var gun := holder.find_child("Gun", true, false) as Node3D
	if gun != null:
		print("CLIPGUN: pos=", gun.position, " rot_deg=",
			Vector3(rad_to_deg(gun.rotation.x), rad_to_deg(gun.rotation.y),
				rad_to_deg(gun.rotation.z)))
		print("CLIPGUN: global=", gun.global_position)
		print("CLIPGUN: stock_plate=", agent.call("_gun_stock_plate", gun))
		var muz := gun.find_child("Muzzle", true, false) as Node3D
		if muz != null:
			print("CLIPGUN: muzzle_local=", muz.position, " muzzle_world=", muz.global_position)

	_probe_arm_mesh("UpperArm", EnemyAgentScript._soldier_arms_meshes.get("UpperArm", null))
	_probe_arm_mesh("ForeArm", EnemyAgentScript._soldier_arms_meshes.get("ForeArm", null))
	FpHandsScript._ensure_fp_hand_glb()
	_probe_arm_mesh("FpSleeveFore", FpHandsScript._fp_sleeve_fore)

	# 手套腕轴 vs 前臂轴：两者夹角就是袖管从手套侧面穿出来的原因。
	var joints2: Dictionary = agent.get("_arm_joints")
	var rh: Vector3 = joints2["rh"]
	var re: Vector3 = joints2["re"]
	var lh: Vector3 = joints2["lh"]
	var le: Vector3 = joints2["le"]
	var fore_r: Vector3 = (rh - re).normalized()
	var fore_l: Vector3 = (lh - le).normalized()
	print("CLIPWRIST: fore_r=", fore_r, " fore_l=", fore_l)
	# 手套 holder 是 UpperBody 的直系子节点，带 10+ 个 MeshInstance3D 子节点。
	# 全部换到 global 空间算：腕轴(手套 +Z) 与 前臂轴(肘→腕) 的夹角。
	for n: Node in holder.find_children("*", "Node3D", true, false):
		if n.get_child_count() < 10:
			continue
		var hn := n as Node3D
		var ub := hn.get_parent() as Node3D
		if ub == null:
			continue
		var is_right: bool = hn.global_position.distance_to(ub.to_global(rh)) < hn.global_position.distance_to(ub.to_global(lh))
		var fore_g: Vector3 = (ub.to_global(rh) - ub.to_global(re)).normalized()
		if not is_right:
			fore_g = (ub.to_global(lh) - ub.to_global(le)).normalized()
		var z_axis: Vector3 = hn.global_basis.z.normalized()
		print("CLIPWRIST: ", "RIGHT" if is_right else "LEFT", " cuff_z=", z_axis,
			" fore=", fore_g, " ang=",
			snappedf(rad_to_deg(acos(clampf(z_axis.dot(fore_g), -1.0, 1.0))), 0.1))

	# 换枪长度的稳健性：短枪（霰弹）与重装（轻机枪）各建一个，
	# 枪位公式若能按模型自量底板，换长度后枪托仍然压肩、弹匣不穿胸。
	for extra: Array in [["shotgunner", "bandit", -0.78], ["juggernaut", "shadow_final", 0.78]]:
		var h2 := Node3D.new()
		h2.position = Vector3(float(extra[2]), 0.0, 0.0)
		add_child(h2)
		var a2: Node = EnemyAgentScript.new()
		a2.kind = str(extra[0])
		a2.faction_id = str(extra[1])
		a2.build_proxy_visual(h2, FactionsScript.apply_modifiers(
			str(extra[1]), EnemyTypesScript.by_kind(str(extra[0]))))
		var g2 := h2.find_child("Gun", true, false) as Node3D
		if g2 != null:
			var m2 := g2.find_child("Muzzle", true, false) as Node3D
			print("CLIPKIND: ", extra[0], " pos=", g2.position, " muzzle_local=",
				m2.position if m2 != null else Vector3.ZERO,
				" plate=", a2.call("_gun_stock_plate", g2))

	var cam := Camera3D.new()
	cam.fov = 22.0
	add_child(cam)
	for shot: Array in SHOTS:
		cam.position = shot[1]
		cam.look_at(shot[2])
		for i in 8:
			await get_tree().process_frame
		await RenderingServer.frame_post_draw
		var img := get_viewport().get_texture().get_image()
		var path := "res://dev/shots/wrist_v2_%s.png" % str(shot[0])
		img.save_png(path)
		print("SHOT: ", path, " ", img.get_size())
	get_tree().quit(0)


## 打印网格在两端 8% 高度区间内的最大半径（=管口半径），用来定肩/肘球的尺寸。
func _probe_arm_mesh(tag: String, mesh: Mesh) -> void:
	if mesh == null:
		print("CLIPPATH: ", tag, " <null>")
		return
	var arrays: Array = mesh.surface_get_arrays(0)
	var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
	var ymin := 1e9
	var ymax := -1e9
	for v: Vector3 in verts:
		ymin = minf(ymin, v.y)
		ymax = maxf(ymax, v.y)
	var span := ymax - ymin
	for band: Array in [["lo", ymin, ymin + span * 0.08], ["hi", ymax - span * 0.08, ymax], ["mid", (ymin + ymax) * 0.5 - 0.01, (ymin + ymax) * 0.5 + 0.01]]:
		var r := 0.0
		for v: Vector3 in verts:
			if v.y < float(band[1]) or v.y > float(band[2]):
				continue
			if v.y > ymax - span * 0.10:
				r = maxf(r, sqrt(v.x * v.x + v.z * v.z))
			else:
				r = maxf(r, sqrt(v.x * v.x + v.z * v.z))
		print("CLIPPATH: ", tag, " ", band[0], " r=", snappedf(r, 0.00001), " y=[",
			snappedf(float(band[1]), 0.001), ",", snappedf(float(band[2]), 0.001), "]")


func _build_stage() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.06, 0.065, 0.075)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.52, 0.55, 0.62)
	env.ambient_light_energy = 1.4
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	var ground := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(8.0, 6.0)
	ground.mesh = plane
	add_child(ground)

	var key := DirectionalLight3D.new()
	key.rotation_degrees = Vector3(-36.0, 148.0, 0.0)
	key.light_energy = 3.4
	key.shadow_enabled = true
	add_child(key)

	var rim := OmniLight3D.new()
	rim.position = Vector3(-1.2, 1.9, -1.6)
	rim.light_energy = 5.0
	rim.omni_range = 6.0
	rim.light_color = Color(0.55, 0.68, 1.0)
	add_child(rim)

	var fill := OmniLight3D.new()
	fill.position = Vector3(1.4, 1.7, 1.4)
	fill.light_energy = 3.0
	fill.omni_range = 6.0
	fill.light_color = Color(1.0, 0.92, 0.8)
	add_child(fill)

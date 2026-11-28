extends Node3D

## 空投链路探针：不出人不出敌人，直接让管理器投一箱，
## 依次拍「运输机过顶 / 挂伞下降 / 落地待开 / 按住开箱完成」四张图。
## 开箱用 Input.action_press("interact") 模拟按住 F，和真人按键走同一条输入路径。

var manager: AirdropManager
var fake: Player
var cam: Camera3D


func _ready() -> void:
	_build_world()
	manager = AirdropManager.new()
	add_child(manager)
	# 假玩家：只用来量距离和写 crate_speed_mult，不进场、不接输入。
	fake = Player.new()
	fake.global_position = Vector3(60, 0, 60)

	# 普通模式的补给清单：弹药按口径配，外加两种初级消耗品。
	var loot: Array = manager._roll_supply_loot(["ammo_9mm_fmj"], 1)
	var names: Array = []
	for entry: Dictionary in loot:
		names.append("%s x%d" % [entry.get("id", "?"), int(entry.get("count", 0))])
	print("AIRD: 补给清单=%s" % str(names))
	manager._spawn_crate(Vector3.ZERO, loot)
	await get_tree().create_timer(3.0).timeout
	# 飞机在 96 米高、上百米外，固定机位拍不到；这一张把相机挪到它侧后方。
	if manager._flyby != null and is_instance_valid(manager._flyby):
		var plane_pos: Vector3 = manager._flyby.global_position
		cam.global_position = plane_pos + Vector3(24, 7, 24)
		cam.look_at(plane_pos)
		print("AIRD: 飞机位置=%s" % plane_pos)
	await _shot("res://dev/airdrop_1_plane.png")
	print("AIRD: 运输机已入场")

	# 伞：抬头看箱子从 62 米降下来。
	cam.global_position = Vector3(11, 16, 24)
	cam.look_at(Vector3(0, 34, 0))

	# 飞机在 320 米外 / 78 m/s，约 4.1 秒过顶。
	await get_tree().create_timer(1.6).timeout
	await _shot("res://dev/airdrop_2_chute.png")
	print("AIRD: 箱子已释放（挂伞）")
	# 伞拍完把相机放回地面视角，后面三张都是看落地和开箱。
	cam.global_position = Vector3(5.2, 2.4, 6.0)
	cam.look_at(Vector3(0, 1.1, 0))

	# 62 米 / 11 m/s 约 5.6 秒落地。
	await get_tree().create_timer(6.0).timeout
	await _shot("res://dev/airdrop_3_ground.png")
	var crate := _find_crate()
	print("AIRD: 箱子落地 pos=%s 存在=%s" % [crate.global_position if crate else Vector3.ZERO, crate != null])

	if crate != null:
		fake.global_position = crate.global_position + Vector3(1.4, 0, 0)
		manager.player = fake
		Input.action_press("interact")
		await get_tree().create_timer(1.4).timeout
		await _shot("res://dev/airdrop_4_opening.png")
		print("AIRD: 按到一半 进度条应该露出一截")
		await get_tree().create_timer(2.0).timeout
		Input.action_release("interact")
		await _shot("res://dev/airdrop_5_opened.png")
		print("AIRD: 开箱后箱子还在=%s 散落物品数=%d" % [
			_find_crate() != null, _count_items()])
	get_tree().quit(0)


func _build_world() -> void:
	var ground := MeshInstance3D.new()
	var gm := BoxMesh.new()
	gm.size = Vector3(200, 1, 200)
	ground.mesh = gm
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.26, 0.26, 0.24)
	mat.roughness = 0.95
	ground.material_override = mat
	ground.position = Vector3(0, -0.5, 0)
	add_child(ground)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-48, 40, 0)
	sun.light_energy = 1.3
	add_child(sun)

	var env := WorldEnvironment.new()
	env.environment = Environment.new()
	env.environment.background_mode = Environment.BG_COLOR
	env.environment.background_color = Color(0.55, 0.65, 0.78)
	env.environment.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.environment.ambient_light_color = Color(0.55, 0.60, 0.68)
	env.environment.ambient_light_energy = 0.6
	# 显式关雾：默认值在 4.7 里不一定还是 false，雾会把 100 米外的飞机冲成天空色。
	env.environment.fog_enabled = false
	add_child(env)

	cam = Camera3D.new()
	cam.position = Vector3(6, 6, 12)
	cam.fov = 70.0
	# 必须入树之后再 look_at，否则节点还不在场景里，朝向不会生效。
	add_child(cam)
	cam.look_at(Vector3(0, 3, 0))


func _find_crate() -> Node3D:
	for child in manager.get_children():
		if child.get_script() == null:
			continue
		if String(child.get_script().resource_path).ends_with("airdrop_manager.gd"):
			continue
		if child is Node3D and child.has_method("_tick_open"):
			return child
	return null


func _count_items() -> int:
	var n := 0
	for child in manager.get_children():
		if child.get_script() != null and String(child.get_script().resource_path).ends_with("dropped_item.gd"):
			n += 1
	return n


func _shot(path: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var err := img.save_png(path)
	print("AIRD: %s (%s)" % [path, "ok" if err == OK else "失败"])

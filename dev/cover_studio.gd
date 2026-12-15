extends Node

## 启动封面摄影棚：夜战、路灯逆光、士兵剪影。
## 用法（必须窗口模式，headless 不出图）：

const SHOT_DIR := "res://dev/"
const EnemyScript := preload("res://scripts/ai/enemy.gd")
const EnemyTypesScript := preload("res://scripts/ai/enemy_types.gd")

var _main: Node
var _player: Node3D


func _ready() -> void:
	# 窗口别占满屏幕：用户有「检测到全屏游戏就 kill」的插件，铺满会被当成全屏。
	DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
	DisplayServer.window_set_position(Vector2i(60, 60))
	DisplayServer.window_set_size(Vector2i(1600, 900))
	GameState.skip_save_load = true
	GameState.set("preload_enabled", false)
	GameState.set_time_mode("night")
	_main = load("res://scenes/main.tscn").instantiate()
	add_child(_main)
	await get_tree().create_timer(2.4).timeout

	# main._ready 是异步的，部署台可能还没挂上来，等一会儿再点部署。
	var deploy = null
	for i in 100:
		deploy = _main.get_node_or_null("DeployScreen")
		if deploy != null:
			break
		await get_tree().create_timer(0.2).timeout
	if deploy != null and deploy.has_method("_deploy"):
		deploy.call("_deploy")

	# 等建图、出生、入场遮罩收尾。
	for i in 400:
		_player = _main.get_node_or_null("Player") as Node3D
		if _player != null and _main.get("_enter_overlay") == null:
			break
		await get_tree().create_timer(0.2).timeout
	if _player == null:
		print("STUDIO: 没有玩家")
		get_tree().quit(1)
		return

	# 把所有盖在画面上层的 UI 一起关掉。
	for c in _main.find_children("*", "CanvasLayer", true, false):
		var cl := c as CanvasLayer
		if cl != null and cl.layer >= 100:
			cl.visible = false
	var hud = _main.get("hud")
	if hud is CanvasLayer:
		(hud as CanvasLayer).visible = false
	_player.set_physics_process(false)
	_player.set_process(false)
	# 玩家自己的模型和第一人称手臂会挡在机位前，拍封面时整个藏掉。
	_player.visible = false

	_tune_environment()

	# 用玩家出生点当舞台。
	var ground := _player.global_position
	var dir := -_player.global_transform.basis.z
	dir.y = 0.0
	if dir.length() < 0.1:
		dir = Vector3(0, 0, -1)
	dir = dir.normalized()
	var side := Vector3(-dir.z, 0.0, dir.x)

	# 场上原有的 AI 兵全部藏掉，改用建模路径现摆静态替身（可控、不会被 AI 拉走）。
	var squad = _main.get("squad")
	if squad != null and squad.get("enemies") is Array:
		for e in squad.get("enemies"):
			if e is Node3D:
				(e as Node3D).visible = false

	# 主光放在主角前侧方，人物变成逆光剪影，边缘被灯打亮。
	_add_street_lamp(ground + dir * 9.0 + side * 2.4)
	var yaw := atan2(-dir.x, -dir.z)
	var hero := await _spawn_char("rifleman", ground + dir * 3.2 + side * 0.55, yaw)
	await _spawn_char("heavy", ground + dir * 7.6 + side * -2.1, yaw + 0.55)
	await _spawn_char("sniper", ground + dir * 11.0 + side * 3.3, yaw - 0.40)
	# 近处一团火，给左前侧暖光，把人物轮廓从蓝色雾里拉出来。
	_add_fire_glow(ground + dir * 1.2 + side * -2.8, 1.4, 8.0)
	# 主角身后一盏冷色侧逆光：只勾肩线、头盔和背包边缘，人物主体留在阴影里。
	_add_rim_cool(ground + dir * 4.4 + side * 1.3 + Vector3(0, 2.6, 0), 7.0, 6.0, Color(0.62, 0.76, 1.0))
	# 相机侧后冷补光，避免正面全黑。
	_add_rim_cool(ground + dir * 1.0 + side * -1.6 + Vector3(0, 1.9, 0), 1.1, 8.0, Color(0.46, 0.62, 0.95))
	print("STUDIO: ground=%s dir=%s hero=%s" % [ground, dir, hero != null])

	# A 低机位，主角放右三分之一（左边留给标题字）
	var cam := _make_camera(ground + dir * -1.4 + Vector3(0, 1.15, 0),
		ground + dir * 3.2 + side * 0.0 + Vector3(0, 0.95, 0), 40.0)
	await _settle(50)
	if hero != null:
		var head := hero.global_position + Vector3(0, 1.6, 0)
		print("STUDIO: hero_pos=%s behind_cam=%s dist=%.2f" % [
			hero.global_position, cam.is_position_behind(head),
			cam.global_position.distance_to(head)])
	await _shoot("cover_studio_a")

	# B 稍高一点、退半步，三个人拉开纵深
	cam.global_position = ground + dir * -2.0 + side * 1.4 + Vector3(0, 1.35, 0)
	cam.look_at(ground + dir * 3.4 + side * 0.2 + Vector3(0, 1.05, 0))
	cam.fov = 32.0
	await _settle(24)
	await _shoot("cover_studio_b")

	# C 贴地广角，路灯光柱压顶
	cam.global_position = ground + dir * 1.8 + side * -1.1 + Vector3(0, 0.55, 0)
	cam.look_at(ground + dir * 3.8 + side * 0.9 + Vector3(0, 1.45, 0))
	cam.fov = 44.0
	await _settle(24)
	await _shoot("cover_studio_c")

	get_tree().quit(0)


## 夜戏环境：雾加厚一点让路灯光柱成型，辉光抬起来。
func _tune_environment() -> void:
	var we := _main.get("_world_env") as WorldEnvironment
	if we == null or we.environment == null:
		return
	var env := we.environment
	env.volumetric_fog_density = 0.010
	env.volumetric_fog_length = 160.0
	env.volumetric_fog_anisotropy = 0.72
	env.volumetric_fog_albedo = Color(0.88, 0.90, 0.96)
	env.volumetric_fog_ambient_inject = 0.30
	env.glow_intensity = 0.85
	env.glow_bloom = 0.10
	env.glow_hdr_threshold = 1.0
	env.adjustment_contrast = 1.16
	env.fog_density = 0.0020
	env.ssr_enabled = false
	env.sdfgi_enabled = false
	env.ssil_enabled = false
	# 冷补光：从相机侧后方给肩线一层蓝边，避免人物和背景糊成一片黑。
	var fill := DirectionalLight3D.new()
	fill.light_color = Color(0.42, 0.58, 0.86)
	fill.light_energy = 0.45
	fill.light_specular = 0.6
	fill.shadow_enabled = false
	fill.rotation_degrees = Vector3(-28, 168, 0)
	_main.add_child(fill)


## 自己搭一盏路灯：灯杆 + 灯头 + 暖光，构图不受地图随机布灯影响。
func _add_street_lamp(base: Vector3) -> void:
	var pole := MeshInstance3D.new()
	var cyl := CylinderMesh.new()
	cyl.top_radius = 0.055
	cyl.bottom_radius = 0.075
	cyl.height = 5.6
	cyl.radial_segments = 10
	pole.mesh = cyl
	var pole_mat := StandardMaterial3D.new()
	pole_mat.albedo_color = Color(0.13, 0.14, 0.15)
	pole_mat.metallic = 0.5
	pole_mat.roughness = 0.6
	pole.material_override = pole_mat
	pole.position = base + Vector3(0, 2.8, 0)
	_main.add_child(pole)

	var head := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(0.30, 0.16, 0.56)
	head.mesh = box
	var head_mat := StandardMaterial3D.new()
	head_mat.albedo_color = Color(0.9, 0.86, 0.74)
	head_mat.emission_enabled = true
	head_mat.emission = Color(1.0, 0.84, 0.55)
	head_mat.emission_energy_multiplier = 3.0
	head.material_override = head_mat
	head.position = base + Vector3(0, 5.52, 0)
	_main.add_child(head)

	var light := OmniLight3D.new()
	light.light_color = Color(1.0, 0.80, 0.52)
	light.light_energy = 3.4
	light.omni_range = 16.0
	light.omni_attenuation = 1.5
	light.shadow_enabled = true
	light.position = base + Vector3(0, 5.32, 0)
	_main.add_child(light)


## 用敌人自己的建模代码造一个静态角色（和联机替身同一条路径）。
func _spawn_char(kind: String, pos: Vector3, yaw: float) -> Node3D:
	var root := Node3D.new()
	root.name = "Char_" + kind
	root.position = pos
	root.rotation.y = yaw
	_main.add_child(root)
	await get_tree().process_frame
	var agent = EnemyScript.new()
	agent.kind = kind
	agent.build_proxy_visual(root, EnemyTypesScript.by_kind(kind))
	agent.free()
	return root


## 街角一团火：暖橙补光，给画面右下角一点烟火气。
func _add_fire_glow(pos: Vector3, energy := 2.2, reach := 7.0) -> void:
	var light := OmniLight3D.new()
	light.light_color = Color(1.0, 0.55, 0.24)
	light.light_energy = energy
	light.omni_range = reach
	light.omni_attenuation = 1.6
	light.shadow_enabled = false
	light.position = pos + Vector3(0, 0.6, 0)
	_main.add_child(light)


func _add_rim_cool(pos: Vector3, energy := 1.6, reach := 9.0, tint := Color(0.46, 0.62, 0.95)) -> void:
	var light := OmniLight3D.new()
	light.light_color = tint
	light.light_energy = energy
	light.omni_range = reach
	light.omni_attenuation = 1.4
	light.shadow_enabled = false
	light.position = pos
	_main.add_child(light)


func _make_camera(pos: Vector3, look: Vector3, fov: float) -> Camera3D:
	var cam := Camera3D.new()
	cam.fov = fov
	cam.near = 0.05
	cam.far = 400.0
	_main.add_child(cam)
	cam.global_position = pos
	cam.look_at(look)
	cam.current = true
	return cam


func _settle(frames: int) -> void:
	for i in frames:
		await get_tree().process_frame


func _shoot(path: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	img.save_png(SHOT_DIR + path + ".png")
	print("STUDIO: %s %dx%d" % [path, img.get_width(), img.get_height()])

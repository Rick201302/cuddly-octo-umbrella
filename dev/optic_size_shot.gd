extends Node

## 瞄具模型放大后的对照截图：
##   A 段 = 模型视图（干净灯光下的枪身 3/4 视角，看镜体本身的体量与轮廓）
##   B 段 = 游戏内开镜（确认取景画面与准星没被牵连）
## 用法: godot --path . res://dev/optic_size_shot.tscn
## 输出: res://dev/optic_size_<id>_m<mode>_model.png / _ads.png

const CASES := [
	{"optic": "prism2x", "mode": 0},
	{"optic": "scope4x", "mode": 0},
	{"optic": "prism_thermal", "mode": 0},
	{"optic": "scope6x", "mode": 0},
	{"optic": "flip_1_3", "mode": 0},
	{"optic": "flip_1_3", "mode": 1},
	{"optic": "stack_1_6", "mode": 0},
	{"optic": "stack_1_6", "mode": 1},
]


## 截图标签：命令行加 -- --tag=old 时出「放大前」那套图。
var _tag := "new"


func _ready() -> void:
	for a in OS.get_cmdline_user_args():
		if a.begins_with("--tag="):
			_tag = a.substr(6)
	await _model_views()
	await _in_game_shots()
	print("OPTICSHOT: 完成")
	get_tree().quit(0)


## A 段：模型视图。每支瞄具单独建一把枪，正对镜体拍一张。
func _model_views() -> void:
	var cam := Camera3D.new()
	cam.fov = 38.0
	add_child(cam)
	cam.current = true

	var sun := DirectionalLight3D.new()
	sun.light_energy = 2.2
	sun.rotation_degrees = Vector3(-38.0, -52.0, 0.0)
	add_child(sun)
	var fill := DirectionalLight3D.new()
	fill.light_energy = 0.9
	fill.rotation_degrees = Vector3(-18.0, 128.0, 0.0)
	add_child(fill)
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.26, 0.27, 0.29)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.55, 0.57, 0.60)
	env.ambient_light_energy = 0.6
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	for c in CASES:
		var optic_id: String = String(c["optic"])
		var mode: int = int(c["mode"])
		var def: WeaponDef = WeaponDefs.by_id("ar15").duplicate()
		def.optic = optic_id
		def.sight_height = Optics.sight_height_of(optic_id)
		def.optic_mode = mode
		var model: Node3D = WeaponModel.build(def)
		add_child(model)
		model.rotation_degrees = Vector3(0.0, 26.0, 0.0)
		# 镜头对准瞄具那一段（瞄具在枪模局部坐标里大致是 (0, 0.10, -0.05)）。
		cam.position = Vector3(0.46, 0.24, 0.30)
		cam.look_at(Vector3(0.0, 0.10, -0.05))
		await get_tree().create_timer(0.25).timeout
		await _shot("res://dev/optic_size_%s_%s_m%d_model.png" % [_tag, optic_id, mode])
		model.queue_free()
		await get_tree().create_timer(0.1).timeout


## B 段：游戏内开镜。
func _in_game_shots() -> void:
	GameState.skip_save_load = true
	var scene: PackedScene = load("res://scenes/main.tscn")
	var main: Node = scene.instantiate()
	add_child(main)
	await get_tree().create_timer(1.4).timeout
	var deploy: Node = main.get_node_or_null("DeployScreen")
	if deploy != null and deploy.has_method("_deploy"):
		deploy._deploy()
	await get_tree().create_timer(1.6).timeout
	for child in main.get_children():
		if child is CanvasLayer:
			var cl := child as CanvasLayer
			if String(cl.name) in ["DeployScreen", "TerminalOverlay", "PauseMenu"]:
				cl.visible = false
	var player: Node = main.get_node_or_null("Player")
	if player == null:
		print("OPTICSHOT: 没有玩家")
		return
	if player.get("weapon") == null:
		player.call("equip_weapons", PackedStringArray(["ar15"]))
		await get_tree().create_timer(0.8).timeout
	var w: Node = player.get("weapon")
	GameState.debug_unlock_everything()
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	for c in CASES:
		var optic_id: String = String(c["optic"])
		var mode: int = int(c["mode"])
		GameState.force_attachment("ar15", "optic", optic_id)
		w.set("mode_index", 0)
		w.call("_rebuild_weapon_model", 0, optic_id, mode)
		await get_tree().create_timer(0.5).timeout
		Input.action_press("aim")
		await get_tree().create_timer(0.7).timeout
		await _shot("res://dev/optic_size_%s_%s_m%d_ads.png" % [_tag, optic_id, mode])
		Input.action_release("aim")
		await get_tree().create_timer(0.4).timeout


func _shot(path: String) -> void:
	await RenderingServer.frame_post_draw
	var img: Image = get_viewport().get_texture().get_image()
	var err: int = img.save_png(path)
	print("OPTICSHOT: %s err=%d" % [path, err])

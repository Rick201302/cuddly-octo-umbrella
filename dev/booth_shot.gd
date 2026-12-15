extends Node

## 训练场人物展示台的实机截图：真部署一局训练场，走到人偶前拍照。
## 用法（必须窗口模式，headless 不出图）：
##   godot --path . res://dev/booth_shot.tscn

const SHOTS := "res://dev/shots"

var _main: Node
var _player: Node3D
var _fail := 0


func _ready() -> void:
	DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
	DisplayServer.window_set_position(Vector2i(40, 40))
	DisplayServer.window_set_size(Vector2i(1280, 720))
	GameState.skip_save_load = true
	GameState.set("preload_enabled", false)
	GameState.training_range = true
	_main = load("res://scenes/main.tscn").instantiate()
	add_child(_main)
	await get_tree().create_timer(2.4).timeout

	var deploy: Node = null
	for i in 100:
		deploy = _main.get_node_or_null("DeployScreen")
		if deploy != null:
			break
		await get_tree().create_timer(0.2).timeout
	if deploy != null and deploy.has_method("_deploy"):
		deploy.call("_deploy")

	for i in 400:
		_player = _main.get_node_or_null("Player") as Node3D
		if _player != null and _main.get("_enter_overlay") == null:
			break
		await get_tree().create_timer(0.2).timeout
	if _player == null:
		print("BOOTHSHOT: 没有玩家")
		get_tree().quit(1)
		return

	var level: Node = _main.get("level")
	var stand: Node3D = null
	if level != null and level.has_method("character_stand"):
		stand = level.call("character_stand") as Node3D
	if stand == null:
		print("BOOTHSHOT: 没有展示台（非训练场？）")
		get_tree().quit(1)
		return
	print("BOOTHSHOT: 展示台位置=", stand.global_position, " 模式=", stand.get("body_mode"))
	# 诊断：人偶到底建出了什么、可见性如何、包围盒多大。
	var pvis: Node = stand.get_child(0) if stand.get_child_count() > 0 else null
	print("BOOTHSHOT: pvis=", pvis, " children=", pvis.get_child_count() if pvis != null else -1)
	if pvis != null:
		var rig_node: Variant = pvis.get("rig")
		var skel: Skeleton3D = null
		if rig_node != null:
			skel = rig_node.get("skeleton") as Skeleton3D
		print("BOOTHSHOT: rig=", rig_node, " skel=", skel, " bones=", skel.get_bone_count() if skel != null else -1)
		var mesh_count := 0
		for m in pvis.find_children("*", "MeshInstance3D", true, false):
			var mi := m as MeshInstance3D
			if mesh_count < 8:
				print("BOOTHSHOT: mesh=", mi.name, " visible=", mi.visible, " aabb=", mi.get_aabb(), " skel=", mi.skeleton)
			mesh_count += 1
		print("BOOTHSHOT: mesh_total=", mesh_count)

	# 站到人偶正前方 3 米，平移镜头对着它。
	_player.global_position = Vector3(19.0, 0.05, 79.2)
	_player.rotation = Vector3(0.0, 0.0, 0.0)
	_player.set_physics_process(false)
	_player.set_process(false)
	# 入场运镜约 3.5 秒，等它走完相机才回到玩家身上，否则拍到的是空中的过场机位。
	await get_tree().create_timer(5.0).timeout
	var vcam: Camera3D = get_viewport().get_camera_3d()
	print("BOOTHSHOT: player=", _player.global_position, " cam=", vcam.global_position if vcam != null else Vector3.ZERO)
	var dbg := Camera3D.new()
	dbg.fov = 45.0
	add_child(dbg)
	dbg.global_position = stand.global_position + Vector3(0.0, 1.15, 2.6)
	dbg.look_at(stand.global_position + Vector3(0.0, 1.0, 0.0), Vector3.UP)
	await get_tree().create_timer(0.3).timeout
	await _shot("booth_stand_base.png")

	dbg.current = true
	await get_tree().create_timer(0.3).timeout
	await _shot("booth_dbg_base.png")
	if vcam != null:
		vcam.current = true
	await get_tree().create_timer(0.3).timeout
	await _shot("booth_stand_base2.png")

	# 默认就是真人（蒙皮写实兵）：绕一圈拍四张，正面在 +Z 侧。
	dbg.current = true
	await get_tree().create_timer(0.3).timeout
	for spot: Array in [[Vector3(0.0, 1.15, 2.6), "front"],
			[Vector3(0.0, 1.15, -2.6), "back"],
			[Vector3(2.6, 1.15, 0.0), "side"]]:
		dbg.global_position = stand.global_position + (spot[0] as Vector3)
		dbg.look_at(stand.global_position + Vector3(0.0, 1.0, 0.0), Vector3.UP)
		await _shot("booth_dbg_real_%s.png" % String(spot[1]))
	dbg.global_position = stand.global_position + Vector3(0.0, 1.55, 1.0)
	dbg.look_at(stand.global_position + Vector3(0.0, 1.52, 0.0), Vector3.UP)
	await _shot("booth_dbg_real_face.png")

	# 原版：老式程序化方盒兵，同一机位再来两张对比。
	var ok_classic := bool(stand.call("set_body_mode", "classic"))
	print("BOOTHSHOT: 切原版=", ok_classic)
	await get_tree().create_timer(0.6).timeout
	dbg.global_position = stand.global_position + Vector3(0.0, 1.15, 2.6)
	dbg.look_at(stand.global_position + Vector3(0.0, 1.0, 0.0), Vector3.UP)
	await _shot("booth_dbg_classic_front.png")
	await _shot("booth_classic_playerview.png")
	dbg.current = false
	if vcam != null:
		vcam.current = true
	await get_tree().create_timer(0.3).timeout
	await _shot("booth_playerview.png")
	if not ok_classic:
		_fail += 1
	stand.call("set_body_mode", "real")
	await get_tree().create_timer(0.4).timeout

	var booth: Node = _main.get("_character_booth")
	if booth == null:
		print("BOOTHSHOT: 没有面板")
		_fail += 1
	else:
		booth.call("open")
		await get_tree().create_timer(0.8).timeout
		await _shot("booth_menu.png")
		if not bool(booth.call("is_open")):
			_fail += 1

	print("BOOTHSHOT: 失败=", _fail)
	get_tree().quit(0 if _fail == 0 else 1)


func _shot(name: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	img.save_png(SHOTS + "/" + name)
	print("BOOTHSHOT: ", SHOTS, "/", name)

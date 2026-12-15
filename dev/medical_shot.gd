extends Node

## 医疗菜单截图：真实部署一局，把玩家打成中度伤，打开 H 菜单拍照。
## 用法（必须窗口模式，headless 不出图）：
##   godot --path . res://dev/medical_shot.tscn

var _main: Node
var _player: Node3D


func _ready() -> void:
	DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
	DisplayServer.window_set_position(Vector2i(40, 40))
	DisplayServer.window_set_size(Vector2i(1280, 720))
	GameState.skip_save_load = true
	GameState.set("preload_enabled", false)
	_main = load("res://scenes/main.tscn").instantiate()
	add_child(_main)
	await get_tree().create_timer(2.4).timeout

	var deploy = null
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
		print("MEDSHOT: 没有玩家")
		get_tree().quit(1)
		return

	# 造一份伤情：左腿渗血 + 右臂折了 + 血掉到七成，心率和波形才有看头。
	_player.set("blood", 3400.0)
	_player.set("bleeding", true)
	_player.set("bleed_zone", "leg_l")
	_player.set("bleed_tier", 2)
	_player.set("bleed_rate", 1.0)
	_player.set("fracture", true)
	_player.set("fracture_zone", "arm_r")
	_player.set("pain", 45.0)
	_player.call("_update_parts_from_damage") if _player.has_method("_update_parts_from_damage") else null
	var parts: Dictionary = _player.get("part_hp")
	parts["leg_l"] = 12.0
	parts["arm_r"] = 18.0
	parts["thorax"] = 21.0
	_player.set("part_hp", parts)
	_player.set_physics_process(false)
	_player.set_process(false)

	# 后处理断言：高档（aa=2）必须把 post_amount 打到 1，关档必须回到 0，
	# 否则截图看着没变化、也不知道是参数没写进去还是着色器没生效。
	GameState.aa_mode = 2
	var hud: Node = _main.get("hud")
	var fx_ok := false
	for i in 20:
		await get_tree().process_frame
		var mat: ShaderMaterial = hud.get("_desat_material") if hud != null else null
		if mat != null and float(mat.get_shader_parameter("post_amount")) > 0.99:
			fx_ok = true
			print("POSTFX: post_amount=", mat.get_shader_parameter("post_amount"),
				" vignette=", mat.get_shader_parameter("vignette"),
				" grain=", mat.get_shader_parameter("grain"))
			break
	if not fx_ok:
		print("POSTFX: 失败 aa=2 时 post_amount 没有生效")
		get_tree().quit(1)
		return
	GameState.aa_mode = 0
	for i in 6:
		await get_tree().process_frame
	var mat_off: ShaderMaterial = hud.get("_desat_material") if hud != null else null
	if mat_off != null and float(mat_off.get_shader_parameter("post_amount")) > 0.01:
		print("POSTFX: 失败 aa=0 时后处理没有关掉")
		get_tree().quit(1)
		return
	print("POSTFX: aa=0 已关闭")
	GameState.aa_mode = 2

	for i in 6:
		await get_tree().process_frame

	var menu := get_node_or_null("/root/MedicalMenu")
	if menu == null:
		print("MEDSHOT: 没有 MedicalMenu")
		get_tree().quit(1)
		return
	menu.call("open")
	# 让心电波形跑两秒，凑出几组 QRS。
	await get_tree().create_timer(2.2).timeout
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	img.save_png("res://dev/shots/medical_menu.png")
	print("MEDSHOT: res://dev/shots/medical_menu.png  bpm=", _player.call("pulse_bpm"))
	get_tree().quit()

extends Node

## 倒地自救 / 阵亡按 R 重开 的诊断探针（全部走真实按键）。
## 用法: godot --headless --path . res://dev/downed_check.tscn
## 期望输出: 真实 F 后小游戏=有 / 真实 F 命中 0 -> 1 / 真实 R 后 场景已重载

const META_KEY := "downed_check_pass"


func _ready() -> void:
	if GameState.has_meta(META_KEY):
		print("DOWNED: 场景已重载 —— 真实 R 生效")
		get_tree().quit(0)
		return

	GameState.skip_save_load = true
	var scene: PackedScene = load("res://scenes/main.tscn")
	var main: Node = scene.instantiate()
	add_child(main)
	await get_tree().create_timer(1.4).timeout
	var deploy := main.get_node_or_null("DeployScreen")
	if deploy != null and deploy.has_method("_deploy"):
		deploy._deploy()
	await get_tree().create_timer(1.2).timeout
	var player: Node = main.get_node_or_null("Player")
	if player == null:
		print("DOWNED: 没有 Player")
		get_tree().quit(1)
		return

	GameState.add_item("defibrillator", 1)
	player.call("refresh_defib")
	player.call("_enter_downed")
	await get_tree().process_frame
	print("DOWNED: downed=%s online=%s 容量=%d 充能=%d" % [
		str(player.get("downed")), str(Net.online()),
		int(player.call("_defib_capacity")), int(player.get("defib_charges"))])

	await _tap(KEY_F)
	var game: Variant = player.get("_defib_game")
	print("DOWNED: 真实 F 后小游戏=%s" % ("有" if game != null else "没有"))

	if game != null:
		# 把指针扳进绿区，再按一次真实 F，验证小游戏能收到按键。
		(game as Node).set("_angle", float(game.get("_zone")))
		var before := int(game.get("_hits"))
		await _tap(KEY_F)
		var after := int(game.get("_hits")) if is_instance_valid(game) else -1
		print("DOWNED: 真实 F 判定 %d -> %d" % [before, after])

	# 阵亡后按 R：重载会让本探针重新 _ready，靠 meta 判断是否真的重载了。
	player.call("_die")
	await get_tree().create_timer(0.3).timeout
	print("DOWNED: 阵亡后 is_alive=%s 准备按 R" % str(player.call("is_alive")))
	GameState.set_meta(META_KEY, 1)
	await _tap(KEY_R)
	await get_tree().create_timer(1.0).timeout
	print("DOWNED: 真实 R 后 main 仍在=%s（若已重载会先打印「场景已重载」）" % str(is_instance_valid(main)))
	print("DOWNED: done")
	get_tree().quit(0)


func _tap(key: int) -> void:
	var down := InputEventKey.new()
	down.physical_keycode = key
	down.keycode = key
	down.pressed = true
	Input.parse_input_event(down)
	await get_tree().create_timer(0.18).timeout
	var up := InputEventKey.new()
	up.physical_keycode = key
	up.keycode = key
	up.pressed = false
	Input.parse_input_event(up)
	await get_tree().create_timer(0.12).timeout

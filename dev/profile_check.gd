extends Node

## 逐节点关闭 _process，看 TIME_PROCESS 掉多少，定位脚本时间的大头。
## 用法: godot --path . --log-file dev\profile.log res://dev/profile_check.tscn

const SAMPLE_SECONDS := 2.5

var _main: Node


func _ready() -> void:
	GameState.skip_save_load = true
	GameState.test_invincible = true
	GameState.set_time_mode("day")
	LevelBuilder.forced_seed = 20261122
	GameState.enemy_count_override = 32
	_main = load("res://scenes/main.tscn").instantiate()
	add_child(_main)
	await get_tree().create_timer(2.5).timeout
	var deploy = _main.get_node_or_null("DeployScreen")
	if deploy != null:
		deploy.call("_deploy")
	await get_tree().create_timer(3.0).timeout
	var player = _main.get_node_or_null("Player")
	if player != null:
		player.global_position = Vector3(0.0, 0.25, 30.0)
		player.rotation.y = PI
	await get_tree().create_timer(1.0).timeout
	Input.action_press("fire")

	var base := await _measure()
	print("PROFILE: 基线 脚本=%.2f 物理=%.2f 帧=%.2f ms" % [base[0], base[1], base[2]])

	# 逐个关掉可疑节点的 _process，看脚本时间掉多少。
	var targets: Array = [
		["HUD", _main.get_node_or_null("HUD")],
		["Player", player],
		["WeaponController", player.weapon if player != null else null],
		["InventoryUI", get_node_or_null("/root/InventoryUI")],
		["LightControl", get_node_or_null("/root/LightControl")],
		["Sfx", get_node_or_null("/root/Sfx")],
		["Support", get_node_or_null("/root/Support")],
		["Squad", _main.get_node_or_null("Squad")],
		["HitFx", get_node_or_null("/root/HitFx")],
	]
	for entry: Array in targets:
		var label := String(entry[0])
		var node = entry[1]
		if node == null or not is_instance_valid(node):
			continue
		if not node.has_method("set_process"):
			continue
		var was_processing: bool = node.is_processing()
		node.set_process(false)
		var r := await _measure()
		print("PROFILE: 关 %-16s -> 脚本 %.2f (省 %.2f) 物理 %.2f 帧 %.2f" % [
			label, r[0], base[0] - r[0], r[1], r[2]])
		node.set_process(was_processing)
	Input.action_release("fire")
	get_tree().quit(0)


## 返回 [脚本ms, 物理ms, 帧ms]
func _measure() -> Array:
	var script_usec := 0.0
	var physics_usec := 0.0
	var last := Time.get_ticks_usec()
	var total_usec := 0.0
	var frames := int(SAMPLE_SECONDS * 120.0)
	for i in frames:
		await get_tree().process_frame
		var now := Time.get_ticks_usec()
		total_usec += float(now - last)
		last = now
		script_usec += float(Performance.get_monitor(Performance.TIME_PROCESS)) * 1000000.0
		physics_usec += float(Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS)) * 1000000.0
	var count := maxf(float(frames), 1.0)
	return [script_usec / count / 1000.0, physics_usec / count / 1000.0, total_usec / count / 1000.0]

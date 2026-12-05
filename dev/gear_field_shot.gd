extends Node

## 部署物实战验证：双监控窗 + 摄像头倒计时读数 + 地雷爆炸特效 + 建造模式多类型。
## 用法: godot --path . res://dev/gear_field_shot.tscn （要窗口，不能 --headless）

var main: Node
var player: Node
var _mine: Node

func _ready() -> void:
	GameState.skip_save_load = true
	GameState.economy_enabled = true
	GameState.credits = 99999
	for id in GearDefs.equipment_ids() + GearDefs.deployable_ids():
		if not GameState.profile.unlocked.has(String(id)):
			GameState.profile.unlocked.append(String(id))
		if not GameState.owned_gear.has(String(id)):
			GameState.owned_gear.append(String(id))
	GameState.equipped_equipment = ""
	GameState.equipped_deployable = "ap_mine"
	GameState.sync_carried_gear()
	GameState.set_item_count("security_camera", 2)
	GameState.set_item_count("ap_mine", 2)

	main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await get_tree().create_timer(0.6).timeout
	var deploy := main.get_node_or_null("DeployScreen")
	if deploy != null and deploy.has_method("_deploy"):
		deploy._deploy()
	await get_tree().create_timer(1.6).timeout
	if deploy != null:
		deploy.queue_free()
		await get_tree().create_timer(0.4).timeout

	player = main.get_node_or_null("Player")
	if player == null:
		print("FIELD: 没有玩家")
		get_tree().quit(1)
		return

	var fwd: Vector3 = -player.global_transform.basis.z
	fwd.y = 0.0
	fwd = fwd.normalized()
	var right: Vector3 = player.global_transform.basis.x.normalized()
	var base: Vector3 = player.global_position

	# 两台摄像头分别摆在左右前方，覆盖不同角度 → HUD 应该出现两个窗口。
	for i in 2:
		var cam = load("res://scripts/combat/deployed_camera.gd").new()
		main.add_child(cam)
		cam.setup("security_camera", "player")
		var side: Vector3 = right * (4.0 if i == 0 else -4.0)
		cam.global_position = base + fwd * 6.0 + side + Vector3(0, 2.2, 0)
		cam.look_at(base + fwd * 26.0 + side * 0.5, Vector3.UP)
		if i == 1:
			cam.call("_physics_process", 25.0)  # 第二台先跑掉 25 秒，读数应该明显更低

	# 一颗地雷放在正前方 3 米。
	_mine = load("res://scripts/combat/deployed_mine.gd").new()
	main.add_child(_mine)
	_mine.setup("ap_mine", "player")
	_mine.global_position = base + fwd * 3.0
	await get_tree().create_timer(1.2).timeout
	await RenderingServer.frame_post_draw
	_shot("res://dev/gear_cams2.png")

	# 建造模式：可部署类型应该能在三种之间循环。
	player.deployer.toggle_build_mode()
	player.deployer.cycle_selection()
	await get_tree().create_timer(0.5).timeout
	await RenderingServer.frame_post_draw
	_shot("res://dev/gear_build_multi.png")
	player.deployer.toggle_build_mode()

	# 地雷被枪打炸：take_damage 直接引爆，特效应该在这一帧之后可见。
	_mine.take_damage(999.0)
	await get_tree().create_timer(0.08).timeout
	await RenderingServer.frame_post_draw
	_shot("res://dev/gear_mine_blast.png")
	await get_tree().create_timer(0.5).timeout
	await RenderingServer.frame_post_draw
	_shot("res://dev/gear_mine_blast_after.png")

	print("FIELD: 第一个窗口=%s 第二个窗口=%s" % [
		String(main.hud._gear_monitor.monitored_camera(0).get("def_id")),
		String(main.hud._gear_monitor.monitored_camera(1).get("def_id")),
	])
	get_tree().quit(0)


func _shot(path: String) -> void:
	var img := get_viewport().get_texture().get_image()
	print("FIELD: %s %s" % [path, "ok" if img.save_png(path) == OK else "失败"])

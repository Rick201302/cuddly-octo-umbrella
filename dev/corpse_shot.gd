extends Node

## 尸体颜色取证：进大厅实景（静态摆拍模式），把一名敌人打死，再拍近景。
## 用法: gml_engine --path . res://dev/corpse_shot.tscn

func _ready() -> void:
	GameState.skip_save_load = true
	GameState.set("preload_enabled", false)
	var lobby = load("res://scenes/lobby.tscn").instantiate()
	add_child(lobby)
	var t0 := Time.get_ticks_msec()
	var live: Node = null
	while live == null and Time.get_ticks_msec() - t0 < 60000:
		await get_tree().process_frame
		live = lobby.get_node_or_null("LiveBackdrop")
	if live == null:
		print("CORPSE: 没有实时背景层")
		get_tree().quit(1)
		return
	while not live.visible and Time.get_ticks_msec() - t0 < 120000:
		await get_tree().process_frame
	live.call("force_mode", 1)
	await get_tree().create_timer(6.0).timeout
	var squad: Node = live.get("_squad")
	var cam: Camera3D = live.get("_cam")
	if squad == null or cam == null:
		print("CORPSE: squad/cam 缺失 squad=%s cam=%s" % [str(squad), str(cam)])
		get_tree().quit(1)
		return
	var list: Array = squad.get("enemies")
	var target: Node3D = null
	for e in list:
		if e != null and is_instance_valid(e):
			target = e as Node3D
			break
	if target == null:
		print("CORPSE: 场上没有敌人")
		get_tree().quit(1)
		return
	print("CORPSE: 命中对象 kind=%s 位置=%s" % [str(target.get("kind")), str(target.global_position)])
	# 静态摆拍模式下 AI 是停的，单独把这一具恢复处理，好让倒塌动画跑完。
	target.set_process(true)
	target.set_physics_process(true)
	target.call("take_damage", 9999.0, Vector3(0.6, 0.1, 1.0))
	await get_tree().create_timer(1.6).timeout
	live.set_process(false)
	live.set_physics_process(false)
	for c in lobby.get_children():
		if c is CanvasLayer:
			c.visible = false
	var at: Vector3 = target.global_position
	print("CORPSE: 场上尸体节点=%s" % str(target.get_parent().get_children().filter(func(n): return str(n.name).begins_with("Corpse"))))
	var eye := at + Vector3(0.0, 3.2, 3.6)
	cam.global_position = eye
	cam.current = true
	cam.look_at(at + Vector3(0.0, 0.25, 0.0), Vector3.UP)
	cam.fov = 46.0
	for i in 8:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	img.save_png("res://dev/shots/corpse_shot.png")
	print("CORPSE: saved size=", img.get_size())
	get_tree().quit(0)
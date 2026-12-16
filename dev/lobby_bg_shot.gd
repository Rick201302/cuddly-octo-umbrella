extends Node

## 大厅实时背景取证：进大厅，等实景层建好，六个镜头各拍一张。
## 用法（必须窗口模式，headless 不出图）：
##   godot --path . res://dev/lobby_bg_shot.tscn
## 截图写到 %TEMP%/tactical_lobby_showcase/，不写 res:// 以免入库。
## 每个镜头存两张：
##   lobby_bg_<序号>_<英文名>.png       整窗（菜单 + 背景，玩家实际看到的画面）
##   lobby_bg_<序号>_<英文名>_raw.png   只有 SubViewport 的实景原图（不含菜单与压暗）

const MODE_SLUGS := ["fly", "fight", "first", "sniper", "squad", "overwatch"]
const MODE_CN := ["电影巡航", "真实交火", "第一人称", "长焦狙击", "小队推进", "高空俯瞰"]

var _out_dir := ""


func _ready() -> void:
	GameState.skip_save_load = true
	# 提前加载的遮罩会盖住整个大厅，取证时关掉。
	GameState.set("preload_enabled", false)
	_out_dir = OS.get_environment("TEMP").replace("\\", "/").path_join("tactical_lobby_showcase")
	DirAccess.make_dir_recursive_absolute(_out_dir)
	var lobby = load("res://scenes/lobby.tscn").instantiate()
	add_child(lobby)
	var t0 := Time.get_ticks_msec()
	var live: Node = null
	while live == null and Time.get_ticks_msec() - t0 < 60000:
		await get_tree().process_frame
		live = lobby.get_node_or_null("LiveBackdrop")
	print("BG: 实时背景层=%s 建图耗时=%d ms" % [str(live), Time.get_ticks_msec() - t0])
	if live != null:
		live.set("debug_log", true)
	if live == null:
		get_tree().quit(1)
		return
	while not live.visible and Time.get_ticks_msec() - t0 < 120000:
		await get_tree().process_frame
	print("BG: 背景层可见=%s 总耗时=%d ms 模式=%d 窗口=%s" % [
		str(live.visible), Time.get_ticks_msec() - t0, int(live.call("current_mode")),
		str(get_viewport().get_visible_rect().size)])
	print("BG: 输出目录=%s" % _out_dir)

	var mode_count := int(live.get("MODE_COUNT")) if live.get("MODE_COUNT") != null else 6
	for mode in mode_count:
		# force_mode 会锁住手动镜头（不再 20 秒自动切走），这里停在每个 mode 上从容取证。
		live.call("force_mode", mode)
		var wait_start := Time.get_ticks_msec()
		var hold_ms := 50
		while Time.get_ticks_msec() - wait_start < 60000:
			await get_tree().process_frame
			if mode == 0:
				# 空镜没有角色：确认切过去一帧即可。
				if Time.get_ticks_msec() - wait_start >= hold_ms:
					break
				continue
			# 有角色的镜头：等分帧生成完成、摆拍试跑结束并定格（_actors_settled），且镜头没有被切走。
			if bool(live.get("_actors_settled")) and int(live.call("current_mode")) == mode:
				break
		var settled := mode == 0 or bool(live.get("_actors_settled"))
		print("BG: [%d %s] 就绪=%s 等待=%d ms 当前模式=%d" % [
			mode, MODE_CN[mode] if mode < MODE_CN.size() else "", str(settled),
			Time.get_ticks_msec() - wait_start, int(live.call("current_mode"))])
		# 角色就绪后把镜头计时归零，统一拍「切到该镜头后第 4 秒」：模拟正式轮播里的稳态画面。
		await get_tree().create_timer(0.2).timeout
		live.call("force_mode", mode)
		await get_tree().create_timer(4.0).timeout
		await _capture(live, mode)
	print("BG: 全部完成 out=%s" % _out_dir)
	get_tree().quit(0)


func _capture(live: Node, mode: int) -> void:
	await RenderingServer.frame_post_draw
	var tag := "lobby_bg_%d_%s" % [mode, MODE_SLUGS[mode] if mode < MODE_SLUGS.size() else "mode"]
	var img := get_viewport().get_texture().get_image()
	var path := _out_dir.path_join(tag + ".png")
	var err := img.save_png(path)
	print("BG: [%d %s] 整窗 saved=%s err=%d %dx%d" % [mode, MODE_CN[mode] if mode < MODE_CN.size() else "", path, err, img.get_width(), img.get_height()])
	await RenderingServer.frame_post_draw
	var vp: SubViewport = live.get("_viewport") as SubViewport
	if vp != null:
		var raw := vp.get_texture().get_image()
		var raw_path := _out_dir.path_join(tag + "_raw.png")
		var err2 := raw.save_png(raw_path)
		print("BG: [%d] 原图 saved=%s err=%d %dx%d" % [mode, raw_path, err2, raw.get_width(), raw.get_height()])
	var cam := live.get("_cam") as Camera3D
	var player := live.get("_player") as Node3D
	var squad := live.get("_squad") as Node
	var allies: Array = live.get("_allies") if live.get("_allies") is Array else []
	var cam_desc := "null"
	if cam != null:
		var c: Camera3D = null
		if player != null:
			var pc = player.get("camera")
			if pc is Camera3D and (pc as Camera3D).current:
				c = pc as Camera3D
		if c == null and cam.current:
			c = cam
		if c != null:
			cam_desc = "pos=%s fov=%.1f h_offset=%.2f near=%.2f current=%s" % [str(c.global_position.snapped(Vector3(0.01, 0.01, 0.01))), c.fov, c.h_offset, c.near, c.name]
	var enemies := 0
	var enemy_pos := ""
	if squad != null:
		for e in squad.get("enemies"):
			if e != null and is_instance_valid(e) and e is Node3D:
				enemies += 1
				if enemies <= 3:
					enemy_pos += str((e as Node3D).global_position.snapped(Vector3(0.1, 0.1, 0.1))) + " "
	var player_desc := "null"
	if player != null and is_instance_valid(player):
		player_desc = str(player.global_position.snapped(Vector3(0.01, 0.01, 0.01))) + " visible=" + str(player.visible)
	var real_mode := int(live.call("current_mode"))
	var hold := float(live.get("_held"))
	var fps := Engine.get_frames_per_second()
	print("BG: [%d %s] real=%d held=%.2fs fps=%.1f cam=%s player=%s enemies=%d [%s] allies=%d viewport=%s scaling=%.2f taa=%s" % [
		mode, MODE_CN[mode] if mode < MODE_CN.size() else "", real_mode, hold, fps, cam_desc, player_desc, enemies, enemy_pos,
		allies.size(), str(vp.size) if vp != null else "null",
		float(vp.scaling_3d_scale) if vp != null else 0.0, str(vp.use_taa) if vp != null else "?"])
	if not allies.is_empty():
		var ally_desc := ""
		for a in allies:
			if a != null and is_instance_valid(a) and a is Node3D:
				var an := a as Node3D
				ally_desc += "%s@%s vis=%s | " % [an.name, str(an.global_position.snapped(Vector3(0.1, 0.1, 0.1))), str(an.visible)]
		print("BG: [%d] 小队 %s" % [mode, ally_desc])
	if live.get("_env") is Environment and cam != null:
		var c3 := cam
		if player != null and player.get("camera") is Camera3D and (player.get("camera") as Camera3D).current:
			c3 = player.get("camera")
		print("BG: [%d] 投影 h_offset=%.3f v_offset=%.3f fov=%.1f exposure=%.2f" % [mode, c3.h_offset, c3.v_offset, c3.fov, float((live.get("_env") as Environment).tonemap_exposure)])

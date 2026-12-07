extends Node

## 提前加载验收：加载画面有没有出现、要多久、跑完后菜单能不能点、
## 进「单人游戏」时第二段（光影）有没有触发。
## 用法: godot --path . res://dev/preload_shot.tscn

var _lobby: Node


func _ready() -> void:
	print("PRELOAD: enabled=%s" % str(GameState.preload_enabled))
	var t0 := Time.get_ticks_msec()
	_lobby = load("res://scenes/lobby.tscn").instantiate()
	add_child(_lobby)

	# 0.35 秒后加载画面应该正显示着
	await get_tree().create_timer(0.35).timeout
	var overlay: Node = _lobby.get_node_or_null("PreloadOverlay")
	if overlay != null:
		print("PRELOAD: overlay=%s size=%s visible=%s idx=%d/%d" % [
			"yes", str(overlay.size), str(overlay.visible),
			overlay.get_index(), overlay.get_parent().get_child_count()])
	else:
		print("PRELOAD: overlay=no")
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	print("PRELOAD: shot %s" % ("ok" if img.save_png("res://dev/preload_overlay.png") == OK else "fail"))

	# 等加载画面自己消失
	var waited := 0
	while _lobby.get_node_or_null("PreloadOverlay") != null and waited < 30000:
		await get_tree().create_timer(0.1).timeout
		waited += 100
	print("PRELOAD: phase1 用时 %d ms（含 0.45 秒停留与淡出）" % (Time.get_ticks_msec() - t0))
	print("PRELOAD: phase1_done=%s phase2_done=%s" % [
		str(Preloader.phase1_done), str(Preloader.phase2_done)])
	var lb: Node = _lobby.find_child("LiveBackdrop", true, false)
	print("PRELOAD: live_backdrop=%s ready=%s" % [
		"yes" if lb != null else "no",
		str(lb.get("world_ready_emitted")) if lb != null else "-"])

	await RenderingServer.frame_post_draw
	var img2 := get_viewport().get_texture().get_image()
	print("PRELOAD: shot %s" % ("ok" if img2.save_png("res://dev/preload_menu.png") == OK else "fail"))

	# 进模式选择：应触发第二段（光影着色器）
	var t1 := Time.get_ticks_msec()
	_lobby.call("_show_page", "solo")
	waited = 0
	while not Preloader.phase2_done and waited < 20000:
		await get_tree().create_timer(0.1).timeout
		waited += 100
	print("PRELOAD: 光影阶段 %s，用时 %d ms" % [
		"完成" if Preloader.phase2_done else "超时", Time.get_ticks_msec() - t1])
	await RenderingServer.frame_post_draw
	var img3 := get_viewport().get_texture().get_image()
	print("PRELOAD: shot %s" % ("ok" if img3.save_png("res://dev/preload_solo.png") == OK else "fail"))
	get_tree().quit(0)

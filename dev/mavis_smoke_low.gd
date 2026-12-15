extends Node

## 冒烟测试的安全启动器：强制窗口化 + 最低画质，然后原样跑 res://dev/smoke.tscn。
## 用法: godot --path . res://dev/mavis_smoke_low.tscn
##
## 为什么不直接跑 smoke.tscn：GameState 是自动加载，_ready 里已经按玩家自己的
## settings.cfg 应用了显示模式与画质（这台机器是「无边框窗口」+「极高」）。
## 冒烟测试只是验证逻辑，不需要铺满屏幕，更不该在极高档分配 SDFGI。
## 这里只改 GameState 的字段、不调 set_quality / set_display_mode，
## 所以玩家的 user://settings.cfg 一个字节都不会动。
##
## 注意：smoke.gd 是按 headless 校准的（它的用法就写着 --headless）。带窗口跑会多出一批
## 依赖帧间隔的检查失败（台阶、换弹、体力、AI 上楼等），那是渲染模式下的时序差，
## 不等于游戏有 bug。要判断回归，请以 headless 的结果为准。

func _ready() -> void:
	GameState.display_mode = 2            # 2 = 窗口化
	GameState.resolution_index = 0        # 1280 × 720
	GameState.apply_display_mode()

	GameState.quality_level = 0           # 0 = 性能
	GameState.shadow_quality = 0
	GameState.gi_mode = 0
	GameState.fog_quality = 0
	GameState.aa_mode = 0
	GameState.rt_mode = false
	GameState.gpu_accel = false
	GameState._refresh_graphics()

	# 主场景是分帧建图的，smoke.gd 只等 2.5 秒游戏时间。
	# 渲染模式下帧率低，2.5 秒覆盖的帧数不够，Player/Squad 还没建出来就开检了。
	# 放慢游戏时间 = 给主场景更多帧；所有等待都按游戏时间走，检查内容不受影响。
	Engine.time_scale = 0.35

	var win := get_window()
	print("SMOKE-LOW: 窗口模式=%d 尺寸=%s 画质档=%d" % [
		DisplayServer.window_get_mode(), str(win.size), GameState.quality_level])

	var packed := load("res://dev/smoke.tscn") as PackedScene
	if packed == null:
		push_error("SMOKE-LOW: smoke.tscn 加载失败")
		get_tree().quit(1)
		return
	var smoke := packed.instantiate()
	add_child(smoke)

	# 主场景把 Player / Squad 建出来就恢复正常速度：
	# 后面大量检查是按真实手感校准的（AI 反应、换弹、上楼），全程慢放会让它们失准。
	var waited := 0
	while waited < 6000:
		await get_tree().process_frame
		waited += 1
		if get_tree().root.find_child("Player", true, false) != null \
				and get_tree().root.find_child("Squad", true, false) != null:
			break
	Engine.time_scale = 1.0
	print("SMOKE-LOW: 主场景就绪（等 %d 帧），时间恢复 1.0" % waited)

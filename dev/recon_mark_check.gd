extends Node3D
## 侦察亮标回归（窗口模式，要真画才有像素）：
##   1) 被侦察的敌人屏幕空间挂橙色菱形（隔墙可见的实现基础）；
##   2) 摘掉 recon_revealed 后菱形立刻消失；
##   3) 小地图也只在 recon_revealed 时画橙色小菱形，普通敌人仍然不画。
## 对应问题：「侦察机咋侦察不到敌人了」——a9e34bf 删小地图敌人时把侦察标一起删了，
## 而世界里的橙色菱形此前根本没有实现（doc 里只有描述）。

const HudScript := preload("res://scripts/ui/hud.gd")

class StubPlayer extends Node3D:
	var camera: Camera3D

class StubHud extends Node:
	var player: Node3D



class StubEnemy extends Node3D:
	var recon_revealed := false
	var head: Node3D

var _fails := 0


func _check(ok: bool, label: String, detail := "") -> void:
	if ok:
		print("RECONMARK: %s OK %s" % [label, detail])
	else:
		_fails += 1
		printerr("RECONMARK: %s FAIL %s" % [label, detail])


func _capture() -> Image:
	await RenderingServer.frame_post_draw
	return get_viewport().get_texture().get_image()


func _count_orange(img: Image) -> int:
	var n := 0
	for y in range(0, img.get_height(), 2):
		for x in range(0, img.get_width(), 2):
			var c := img.get_pixel(x, y)
			if c.r > 0.75 and c.g > 0.30 and c.g < 0.80 and c.b < 0.35:
				n += 1
	return n


func _ready() -> void:
	var watchdog := Timer.new()
	watchdog.wait_time = 30.0
	watchdog.one_shot = true
	watchdog.autostart = true
	watchdog.timeout.connect(func() -> void:
		printerr("RECONMARK: 看门狗超时")
		get_tree().quit(2))
	add_child(watchdog)

	# 灰色背景 + 一个敌人，橙色只可能来自亮标。
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.13, 0.15, 0.18)
	env.environment = e
	add_child(env)

	var cam := Camera3D.new()
	cam.position = Vector3(0.0, 1.6, 5.0)
	add_child(cam)
	cam.look_at(Vector3(0.0, 1.0, 0.0))

	var player := StubPlayer.new()
	player.name = "StubPlayer"
	player.position = Vector3(0.0, 1.6, 5.0)
	player.camera = cam
	player.add_to_group("player")
	add_child(player)

	var enemy := StubEnemy.new()
	enemy.name = "StubEnemy"
	enemy.position = Vector3(0.0, 0.0, 0.0)
	enemy.head = Node3D.new()
	enemy.head.position = Vector3(0.0, 1.6, 0.0)
	enemy.add_child(enemy.head)
	enemy.add_to_group("enemies")
	enemy.recon_revealed = true
	add_child(enemy)

	# ---- 屏幕空间亮标层 ----
	var stub := StubHud.new()
	stub.player = player
	add_child(stub)
	var layer := CanvasLayer.new()
	add_child(layer)
	var recon = HudScript.ReconCanvas.new()
	recon.hud = stub
	recon.set_anchors_preset(Control.PRESET_FULL_RECT)
	layer.add_child(recon)

	await get_tree().process_frame
	await get_tree().process_frame
	await get_tree().process_frame
	var on_img := await _capture()
	var on_px := _count_orange(on_img)
	_check(on_px > 10, "被侦察的敌人有橙色菱形", "%d 像素" % on_px)

	enemy.recon_revealed = false
	await get_tree().process_frame
	await get_tree().process_frame
	var off_img := await _capture()
	var off_px := _count_orange(off_img)
	_check(off_px == 0, "摘标后菱形消失", "%d 像素" % off_px)

	# ---- 小地图：同一条规则 ----
	# MinimapCanvas.player 是强类型 Player，必须给真玩家；玩家自身位置在 (0,1.6,5)，
	# 敌人标会落在以小地图中心为原点的换算坐标上。
	var real_player = preload("res://scripts/player/player.gd").new()
	real_player.position = Vector3(0.0, 1.6, 5.0)
	add_child(real_player)
	var mm_layer := CanvasLayer.new()
	add_child(mm_layer)
	var mm = HudScript.MinimapCanvas.new()
	mm.size = Vector2(200.0, 200.0)
	mm.player = real_player
	mm_layer.add_child(mm)
	enemy.recon_revealed = true
	await get_tree().create_timer(0.3).timeout
	var map_on := await _capture()
	enemy.recon_revealed = false
	await get_tree().create_timer(0.3).timeout
	var map_off := await _capture()

	var map_on_px := _count_orange(map_on)
	var map_off_px := _count_orange(map_off)
	_check(map_on_px > off_px + 5, "小地图上出现侦察标", "亮标层 %d → 小地图 %d" % [off_px, map_on_px])
	_check(map_off_px == off_px, "普通敌人仍然不画", "关标 %d / 基准 %d" % [map_off_px, off_px])

	# ---- 侦察判定：落点正上方被屋顶盖住时，不能整趟侦察一个都不打 ----
	# 无人机在 42 米半径上绕圈飞，只打「正上方」一条射线的话，一栋楼的屋顶就能让全圈失效。
	var roof := StaticBody3D.new()
	roof.name = "TestRoof"
	roof.collision_layer = 1
	roof.collision_mask = 0
	var roof_box := CollisionShape3D.new()
	var roof_shape := BoxShape3D.new()
	roof_shape.size = Vector3(30.0, 1.0, 30.0)
	roof_box.shape = roof_shape
	roof.add_child(roof_box)
	roof.position = Vector3(0.0, 50.0, 0.0)
	add_child(roof)
	enemy.recon_revealed = false
	await get_tree().physics_frame
	await get_tree().physics_frame
	Support._refresh_recon_marks(Vector3.ZERO)
	_check(enemy.recon_revealed == true, "落点上空有屋顶也能从绕圈机位扫到", "")
	Support._clear_recon_marks()
	_check(enemy.recon_revealed != true, "收队后端清标", "")

	print("RECONMARK: 失败=%d" % _fails)
	get_tree().quit(0)

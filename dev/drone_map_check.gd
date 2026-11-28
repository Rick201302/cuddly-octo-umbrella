extends Node
## 侦察机范围圈的小地图回归（窗口模式）：
##   - support.drone_recon_active 为真时，小地图上出现淡蓝填充 + 金色描边的圆；
##   - 关掉 active 后两个颜色都消失（不会残留）；
##   - 半径来自 Support.drone_recon_radius()，且已从 18 米放大到 28 米。
## 截图存 D:/deepseek/AI_NAS/TacticalStrike/dev/drone_map_on.png / _off.png。

const HudScript := preload("res://scripts/ui/hud.gd")

const MINIMAP_POS := Vector2(20.0, 20.0)
const MINIMAP_SIZE := Vector2(320.0, 320.0)

var _fails := 0


class FakeSupport extends Node:
	var drone_recon_active := true
	var drone_recon_center := Vector3(10.0, 0.0, -12.0)

	func drone_recon_radius() -> float:
		return 28.0


func _check(ok: bool, label: String, detail := "") -> void:
	if ok:
		print("DRONEMAP: %s OK %s" % [label, detail])
	else:
		_fails += 1
		printerr("DRONEMAP: %s FAIL %s" % [label, detail])


func _capture(path: String) -> Image:
	await get_tree().process_frame
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	img.save_png(path)
	return img


## 只统计小地图矩形内的像素：金色描边 / 偏蓝填充。
func _count(img: Image) -> Dictionary:
	var gold := 0
	var blue := 0
	var rect := Rect2i(Vector2i(MINIMAP_POS), Vector2i(MINIMAP_SIZE))
	for y in range(rect.position.y, rect.position.y + rect.size.y):
		for x in range(rect.position.x, rect.position.x + rect.size.x):
			var c := img.get_pixel(x, y)
			if c.r > 0.78 and c.g > 0.52 and c.b < 0.52:
				gold += 1
			if c.b > c.r + 0.03 and c.b > 0.05:
				blue += 1
	return {"gold": gold, "blue": blue}


func _ready() -> void:
	var watchdog := Timer.new()
	watchdog.wait_time = 30.0
	watchdog.one_shot = true
	watchdog.autostart = true
	watchdog.timeout.connect(func() -> void:
		printerr("DRONEMAP: 看门狗超时")
		get_tree().quit(2))
	add_child(watchdog)

	var layer := CanvasLayer.new()
	add_child(layer)
	var bg := ColorRect.new()
	bg.color = Color(0.05, 0.06, 0.07)
	bg.set_anchors_preset(Control.PRESET_FULL_RECT)
	layer.add_child(bg)
	var support := FakeSupport.new()
	add_child(support)

	var minimap: Control = HudScript.MinimapCanvas.new()
	minimap.name = "Minimap"
	minimap.position = MINIMAP_POS
	minimap.size = MINIMAP_SIZE
	minimap.support = support
	layer.add_child(minimap)
	minimap.queue_redraw()

	var on_img := await _capture("res://dev/drone_map_on.png")
	var on_counts := _count(on_img)
	_check(int(on_counts["gold"]) > 150, "开窗有金色描边", "gold=%d" % int(on_counts["gold"]))
	_check(int(on_counts["blue"]) > 1500, "开窗有淡蓝填充", "blue=%d" % int(on_counts["blue"]))

	support.drone_recon_active = false
	minimap.queue_redraw()
	var off_img := await _capture("res://dev/drone_map_off.png")
	var off_counts := _count(off_img)
	_check(int(off_counts["gold"]) < 20, "关窗无金色描边", "gold=%d" % int(off_counts["gold"]))
	_check(int(off_counts["blue"]) < 200, "关窗无淡蓝填充", "blue=%d" % int(off_counts["blue"]))

	var radius := float(Support.drone_recon_radius())
	_check(absf(radius - 28.0) < 0.01, "侦察半径已放大到 28 米", "%.1f" % radius)
	_check(absf(float(Support.DRONE_RADIUS) - radius) < 0.01, "半径与常量一致")

	print("DRONEMAP: 失败=%d" % _fails)
	get_tree().quit(0)

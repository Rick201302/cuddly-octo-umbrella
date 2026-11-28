extends Node

## 临时探针：P1 击中特效验收（验收完删除）。
## 用法: godot --path . res://dev/hitfx_check.tscn
##
## 1. 搭一个空场景：一面灰墙 + 平行光 + 环境 glow，固定机位。
## 2. 逐种单独命中（每次等上一种散完），全画面统计"和空墙基线不同的像素" → 每种都必须是正数。
## 3. 8 种同时打在墙上，0.04s / 0.12s 各拍一张（dev/hitfx_flash.png / dev/hitfx_all.png）。
## 4. 连续 200 次 impact，打印 HitFx 子节点数，确认池化不泄漏。

const WALL_Z := -2.2
const ROW_TOP := 2.5
const ROW_BOTTOM := 1.4
const CENTER := Vector3(0.0, 2.0, WALL_Z)

var _cam: Camera3D
var _base: Image
var _points := {
	"flesh": Vector3(-1.8, ROW_TOP, WALL_Z),
	"armor": Vector3(-0.6, ROW_TOP, WALL_Z),
	"helmet": Vector3(0.6, ROW_TOP, WALL_Z),
	"glass": Vector3(1.8, ROW_TOP, WALL_Z),
	"wood": Vector3(-1.8, ROW_BOTTOM, WALL_Z),
	"metal": Vector3(-0.6, ROW_BOTTOM, WALL_Z),
	"concrete": Vector3(0.6, ROW_BOTTOM, WALL_Z),
	"headshot": Vector3(1.8, ROW_BOTTOM, WALL_Z),
}


func _ready() -> void:
	GameState.skip_save_load = true
	_build_world()
	await get_tree().create_timer(0.8).timeout   # 等 glow/材质编译完，基线才稳定
	_base = (await _grab()).duplicate()
	_base.save_png("res://dev/hitfx_base.png")
	print("HITFX: 基线 %s" % str(_base.get_size()))
	print("HITFX: 音效表 flesh_hit=%s glass_break=%s armor_hit=%s" % [
		str(Sfx._streams.has("flesh_hit")), str(Sfx._streams.has("glass_break")),
		str(Sfx._streams.has("armor_hit"))])

	# ---- 逐种单独命中：全画面差异像素 ----
	print("HITFX: 单独命中（全画面差异像素，越大越明显）")
	for key in _points:
		await get_tree().create_timer(0.85).timeout   # 等上一种的粒子散干净
		if key == "headshot":
			HitFx.headshot(CENTER)
		else:
			HitFx.impact(key, CENTER, Vector3(0, 0, 1))
		await get_tree().create_timer(0.05).timeout
		var img := await _grab()
		print("HITFX:   %-9s 像素=%5d" % [key, _diff_count(img, _base, Vector2(800, 450), 430)])

	# ---- 8 种同时打一遍，出验收截图 ----
	await get_tree().create_timer(0.9).timeout
	for key in _points:
		var p: Vector3 = _points[key]
		if key == "headshot":
			continue
		HitFx.impact(key, p, Vector3(0, 0, 1))
	HitFx.headshot(_points["headshot"])

	# 白闪只有 60ms，先在 0.04 秒拍一张
	await get_tree().create_timer(0.04).timeout
	var flash_img := await _grab()
	flash_img.save_png("res://dev/hitfx_flash.png")

	await get_tree().create_timer(0.08).timeout
	var all_img := await _grab()
	all_img.save_png("res://dev/hitfx_all.png")

	# 每个命中点周围再数一次，确认"这一片位置上确实有东西"
	print("HITFX: 同屏 8 种，各点周围 120px 的差异像素（0.04s / 0.12s）")
	for key in _points:
		var screen := _cam.unproject_position(_points[key])
		var c1 := _diff_count(flash_img, _base, screen, 120)
		var c2 := _diff_count(all_img, _base, screen, 120)
		print("HITFX:   %-9s 像素=%5d (%.0f/%.0f)" % [key, maxi(c1, c2), c1, c2])

	# ---- 等全部收完，再数一次命中占几个发射器 ----
	await get_tree().create_timer(0.9).timeout
	await get_tree().process_frame
	HitFx.impact("flesh", _points["flesh"], Vector3(0, 0, 1))
	print("HITFX: 单次 impact 占用发射器=%d" % _visible_emitters())
	HitFx.headshot(_points["headshot"])
	print("HITFX: impact + headshot 占用发射器=%d" % _visible_emitters())

	await _stress()

	print("HITFX: 完成")
	get_tree().quit(0)


## 200 次命中：池化后 HitFx 的子节点数必须一点不涨。
func _stress() -> void:
	var before := HitFx.get_child_count()
	var pool_before: int = (HitFx._pool as Array).size()
	for i in 200:
		HitFx.impact("concrete", Vector3(randf_range(-2.0, 2.0), randf_range(1.0, 3.0), WALL_Z),
				Vector3(0, 0, 1))
		if i % 25 == 0:
			await get_tree().process_frame
	await get_tree().process_frame
	await get_tree().process_frame
	var after := HitFx.get_child_count()
	var pool_after: int = (HitFx._pool as Array).size()
	print("POOL: 200 次调用前子节点=%d 后子节点=%d（池 %d -> %d）" % [
		before, after, pool_before, pool_after])
	print("POOL: 池化稳定=%s  发射器重启接口=%s" % [
		str(after == before and pool_after == pool_before),
		str(HitFx._pool[0].has_method("restart"))])


func _visible_emitters() -> int:
	var n := 0
	for e in HitFx._pool:
		if e.visible:
			n += 1
	return n


func _build_world() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.05, 0.06, 0.08)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.72, 0.76, 0.82)
	env.ambient_light_energy = 0.55
	env.glow_enabled = true
	env.glow_intensity = 0.9
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	var sun := DirectionalLight3D.new()
	sun.light_energy = 1.1
	sun.rotation_degrees = Vector3(-32.0, -22.0, 0.0)
	add_child(sun)

	# 墙：中灰，刚好让黄白火花和暗红血雾都能拉开对比。
	var wall := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(14.0, 6.0, 0.4)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.42, 0.43, 0.45)
	mat.roughness = 0.9
	box.material = mat
	wall.mesh = box
	wall.position = Vector3(0.0, 2.2, WALL_Z - 0.2)
	add_child(wall)

	_cam = Camera3D.new()
	_cam.position = Vector3(0.0, 2.0, 0.0)
	_cam.rotation_degrees = Vector3.ZERO
	add_child(_cam)
	_cam.current = true


func _grab() -> Image:
	await RenderingServer.frame_post_draw
	return get_viewport().get_texture().get_image()


## ROI 内和基线的差异像素（隔像素采样，统计口径固定，够判断"有没有东西"）。
func _diff_count(img: Image, base: Image, center: Vector2, radius: int) -> int:
	var w := img.get_width()
	var h := img.get_height()
	var x0 := clampi(int(center.x) - radius, 0, w - 1)
	var x1 := clampi(int(center.x) + radius, 1, w)
	var y0 := clampi(int(center.y) - radius, 0, h - 1)
	var y1 := clampi(int(center.y) + radius, 1, h)
	var n := 0
	for y in range(y0, y1, 2):
		for x in range(x0, x1, 2):
			var a := img.get_pixel(x, y)
			var b := base.get_pixel(x, y)
			if absf(a.r - b.r) + absf(a.g - b.g) + absf(a.b - b.b) > 0.03:
				n += 1
	return n

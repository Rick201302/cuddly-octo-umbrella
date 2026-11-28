extends Node

## 临时诊断（用完即删）：看一次 flesh 命中后粒子在各时间点的状态。

var _cam: Camera3D
var _base: Image


func _ready() -> void:
	GameState.skip_save_load = true
	_build_world()
	await get_tree().create_timer(0.8).timeout
	_base = (await _grab()).duplicate()

	var pos := Vector3(0.0, 2.0, -2.2)
	HitFx.impact("flesh", pos, Vector3(0, 0, 1))
	var t0 := Time.get_ticks_msec()
	for step in 8:
		await get_tree().create_timer(0.06).timeout
		var img := await _grab()
		var e := HitFx._pool[0]
		print("DBG t=%4d visible=%s emitting=%s amount=%d life=%.2f stop_in=%d 变化像素=%d" % [
			Time.get_ticks_msec() - t0, str(e.visible), str(e.emitting), e.amount,
			e.lifetime, HitFx._stop_at[0] - Time.get_ticks_msec(), _changed(img)])
		img.save_png("res://dev/hitfx_dbg_%d.png" % step)
	get_tree().quit(0)


func _changed(img: Image) -> int:
	var n := 0
	for y in range(0, img.get_height(), 2):
		for x in range(0, img.get_width(), 2):
			var a := img.get_pixel(x, y)
			var b := _base.get_pixel(x, y)
			if absf(a.r - b.r) + absf(a.g - b.g) + absf(a.b - b.b) > 0.06:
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
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	var sun := DirectionalLight3D.new()
	sun.light_energy = 1.1
	sun.rotation_degrees = Vector3(-32.0, -22.0, 0.0)
	add_child(sun)

	var wall := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(14.0, 6.0, 0.4)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.42, 0.43, 0.45)
	mat.roughness = 0.9
	box.material = mat
	wall.mesh = box
	wall.position = Vector3(0.0, 2.2, -2.4)
	add_child(wall)

	_cam = Camera3D.new()
	_cam.position = Vector3(0.0, 2.0, 0.0)
	add_child(_cam)
	_cam.current = true


func _grab() -> Image:
	await RenderingServer.frame_post_draw
	return get_viewport().get_texture().get_image()

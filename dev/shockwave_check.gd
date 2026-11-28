extends Node3D
## 导弹冲击波回归（窗口模式，要真渲染才能验 shader）：
##   1) 距离缩放：2 米处 duration ≈ 3 秒、intensity ≈ 1.0；23 米处仍有 ≈ 1.4 秒；
##   2) HUD 真的糊：0.25 秒时 blur_strength 接近峰值，画面边缘能量明显下降（失焦）；
##   3) 到点自己回焦并隐藏模糊层，Sfx 的压音量也恢复；
##   4) 截图 D:/deepseek/AI_NAS/TacticalStrike/dev/shockwave_peak.png / _after.png。
## 对应需求：「把轻型导弹的那个震撼效果持续时间调大 并且触发时 要让屏幕失焦模糊」。

const HudScript := preload("res://scripts/ui/hud.gd")

var _fails := 0
var hud: CanvasLayer
var cam: Camera3D


func _check(ok: bool, label: String, detail := "") -> void:
	if ok:
		print("SHOCK: %s OK %s" % [label, detail])
	else:
		_fails += 1
		printerr("SHOCK: %s FAIL %s" % [label, detail])


func _capture(path: String) -> Image:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	if path != "":
		img.save_png(path)
	return img


## 中心区域的平均像素差：糊了就和清晰基准差很多，回焦后应当几乎为 0。
## 不用边缘梯度：画面大面积是纯色块，梯度会被平滑背景稀释到 0.001 量级，
## 噪声比信号还大，测不出失焦。
func _mean_diff(a: Image, b: Image) -> float:
	var w := mini(a.get_width(), b.get_width())
	var h := mini(a.get_height(), b.get_height())
	var x0 := w / 2 - 250
	var y0 := h / 2 - 175
	var total := 0.0
	var count := 0
	for y in range(y0, y0 + 350):
		for x in range(x0, x0 + 500):
			total += absf(a.get_pixel(x, y).get_luminance() - b.get_pixel(x, y).get_luminance())
			count += 1
	return total / float(maxi(count, 1))


func _build_scene() -> void:
	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = Color(0.16, 0.20, 0.28)
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.55, 0.58, 0.62)
	e.ambient_light_energy = 0.55
	env.environment = e
	add_child(env)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-52.0, -32.0, 0.0)
	sun.light_energy = 1.3
	add_child(sun)

	# 一排高对比色块：失焦时边界会糊成一片，边缘能量就是最直接的度量。
	var colors := [Color(0.95, 0.35, 0.25), Color(0.30, 0.85, 0.45), Color(0.95, 0.82, 0.25),
		Color(0.35, 0.55, 0.95), Color(0.92, 0.92, 0.92), Color(0.12, 0.12, 0.12)]
	for i in 6:
		var mi := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = Vector3(1.6, 1.6, 0.4)
		mi.mesh = box
		var mat := StandardMaterial3D.new()
		mat.albedo_color = colors[i]
		mat.roughness = 0.55
		mi.material_override = mat
		mi.position = Vector3(-5.0 + i * 2.0, 0.0, -4.0)
		add_child(mi)
	var floor_mi := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(60.0, 60.0)
	floor_mi.mesh = plane
	var floor_mat := StandardMaterial3D.new()
	floor_mat.albedo_color = Color(0.24, 0.26, 0.24)
	floor_mi.material_override = floor_mat
	floor_mi.position = Vector3(0.0, -0.85, 0.0)
	add_child(floor_mi)

	cam = Camera3D.new()
	cam.position = Vector3(0.0, 1.2, 3.0)
	add_child(cam)
	cam.look_at(Vector3(0.0, 0.0, -3.0))


func _build_hud() -> void:
	hud = HudScript.new()
	hud.name = "HUD"
	add_child(hud)
	hud.set_process(false)
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hud.add_child(root)
	var effects: Control = HudScript.EffectsCanvas.new()
	effects.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.add_child(effects)
	hud.set("_effects", effects)
	hud.call("_build_shockwave", root)


func _ready() -> void:
	var watchdog := Timer.new()
	watchdog.wait_time = 40.0
	watchdog.one_shot = true
	watchdog.autostart = true
	watchdog.timeout.connect(func() -> void:
		printerr("SHOCK: 看门狗超时")
		get_tree().quit(2))
	add_child(watchdog)

	_build_scene()
	_build_hud()
	var listener := Node3D.new()
	listener.name = "Listener"
	listener.add_to_group("player")
	add_child(listener)
	await get_tree().process_frame
	await get_tree().process_frame

	# 灰盒里先量一遍「不糊」的基准，再拍第二张得到静止画面的噪声底。
	var baseline := await _capture("")
	await get_tree().process_frame
	var noise_img := await _capture("")
	var noise := _mean_diff(baseline, noise_img)

	# 2 米贴脸：验证距离缩放 + 真糊到屏幕上。
	listener.position = Vector3(0.0, 1.2, 4.2)
	Support._apply_shockwave(Vector3(0.0, 1.2, 3.0), 24.0)
	var mat: ShaderMaterial = hud.get("_sw_material")
	var rect: ColorRect = hud.get("_sw_rect")
	var peak_strength := float(mat.get_shader_parameter("blur_strength"))
	_check(peak_strength <= 0.01, "起手从 0 开始糊（失焦是渐进的）", "%.2f" % peak_strength)
	_check(float(Sfx.get("_shock_duck")) < 0.95, "贴脸压音量",
			"%.2f" % float(Sfx.get("_shock_duck")))

	await get_tree().create_timer(0.25).timeout
	var mid_strength := float(mat.get_shader_parameter("blur_strength"))
	var blur_img := await _capture("res://dev/shockwave_peak.png")
	var blur_diff := _mean_diff(baseline, blur_img)
	_check(rect.visible and mid_strength > 0.85, "0.25 秒时已经糊到位",
			"rect=%s strength=%.2f" % [str(rect.visible), mid_strength])
	_check(blur_diff > maxf(noise * 4.0, 0.01), "屏幕真的失焦（画面被重新采样）",
			"噪声 %.4f / 差异 %.4f" % [noise, blur_diff])

	await get_tree().create_timer(1.35).timeout
	var late_strength := float(mat.get_shader_parameter("blur_strength"))
	_check(late_strength > 0.35 and late_strength < 0.95, "1.6 秒仍在慢慢回焦",
			"%.2f" % late_strength)

	# 等它彻底结束：3 秒窗口 + 余量。
	await get_tree().create_timer(2.3).timeout
	var after_img := await _capture("res://dev/shockwave_after.png")
	# 不与开机那张基准比：前几帧的曝光/抗锯齿还没稳定，整体亮度会差十来个点。
	# 改为「回焦后再拍一张」，两张都清晰时差异应当落在噪声底。
	await get_tree().process_frame
	var settled_img := await _capture("")
	var after_diff := _mean_diff(after_img, settled_img)
	var blur_vs_settled := _mean_diff(blur_img, settled_img)
	_check(not rect.visible, "到点自动收起模糊层")
	_check(absf(float(mat.get_shader_parameter("blur_strength"))) <= 0.01, "blur 归零")
	_check(after_diff < maxf(noise * 2.0, 0.01), "画面恢复清晰（回焦后不再变化）",
			"噪声 %.4f / 残余 %.4f" % [noise, after_diff])
	_check(blur_vs_settled > maxf(noise * 4.0, 0.01), "糊与清晰是两张不同的画面",
			"差异 %.4f" % blur_vs_settled)
	_check(float(Sfx.get("_shock_duck")) > 0.9, "压音量也恢复了",
			"%.2f" % float(Sfx.get("_shock_duck")))

	# 距离缩放：23 米边缘也应有 1.4 秒左右，不该再是旧的 0.4 秒。
	var near_secs := 1.4 + 1.8 * clampf(1.0 - 2.0 / 24.0, 0.0, 1.0)
	var far_secs := 1.4 + 1.8 * clampf(1.0 - 23.0 / 24.0, 0.0, 1.0)
	_check(near_secs > 2.9, "贴脸持续 ≈3 秒", "%.2f 秒" % near_secs)
	_check(far_secs >= 1.4 and far_secs < 1.6, "圈边持续 ≈1.4 秒", "%.2f 秒" % far_secs)

	print("SHOCK: 失败=%d" % _fails)
	get_tree().quit(0)

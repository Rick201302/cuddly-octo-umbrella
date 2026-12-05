extends "res://dev/four_maps_shot.gd"

## 验证专用：沿用 four_maps_shot 的建图/机位，只改光照（太阳抬高、雾压薄）
## 和输出目录，避免覆盖诊断用的正常光照截图。


func _apply_day() -> void:
	super()
	# 太阳从 -26° 抬到 -58°：低角度太阳会拉出长阴影，俯视图整片发黑、
	# 4 m 后巷全在黑里，看不清密度。抬到头顶偏一侧，巷底才有光。
	_sun.rotation_degrees = Vector3(-58.0, -38.0, 0.0)
	_sun.light_energy = 1.65
	_env.fog_density = 0.0006
	_env.ambient_light_energy = 1.25


func _capture(shot: String) -> void:
	for _i in 3:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	DirAccess.make_dir_recursive_absolute("res://dev/four_verify")
	var path := "res://dev/four_verify/%s_%s_v_%s.png" % [_key, _size, shot]
	var err := img.save_png(path)
	print("VERIFY: 截图 %s err=%d %dx%d" % [path, err, img.get_width(), img.get_height()])


func _shots(tag: String) -> void:
	await super(tag)
	# 补三个「沿巷看出去」的机位：后巷是 1 格宽（4 m），两侧全是楼，
	# 用来验后巷截断墙到底有没有把直通视切断。
	_cam.projection = Camera3D.PROJECTION_PERSPECTIVE
	_cam.near = 0.05
	_cam.far = 600.0
	var half := Vector2(64.0, 64.0)
	var spots := [
		["alley_n", Vector3(34.0, 1.65, 46.0), Vector3(34.0, 1.25, -20.0)],
		["alley_s", Vector3(34.0, 1.65, -14.0), Vector3(34.0, 1.25, 50.0)],
		["alley_e", Vector3(30.0, 1.65, 34.0), Vector3(-30.0, 1.25, 34.0)],
	]
	for s: Array in spots:
		_cam.position = s[1]
		_cam.look_at(s[2], Vector3.UP)
		await _capture("%s_%s" % [String(s[0]), tag])

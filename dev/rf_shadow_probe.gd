extends Node

## 激光测距仪「受光异常」对照探针。
##
## 把测距仪模型单独摆到相机前 26cm（就是实机开镜时的距离），
## 用和游戏里一样的太阳光参数打光，逐项拆开三种可能：
##   A. 开着投影（cast_shadow=ON）—— 2cb4a22 提交后的真实状态；
##   B. 关掉投影（cast_shadow=OFF）—— 手持物不往世界里投影；
##   C. 再关掉受影（disable_receive_shadows）—— 模型不再接收任何阴影。
## 每种状态拍两张：正面近景（看模型自己身上有没有怪影子）+ 俯视地面（看世界里有没有怪影子）。
##
## 用法: godot --path . res://dev/rf_shadow_probe.tscn

var _fail := 0
var _cam: Camera3D
var _model: Node3D
var _meshes: Array[MeshInstance3D] = []


func _ready() -> void:
	if DisplayServer.get_name() == "headless":
		print("RFSHADOW: headless 跳过")
		get_tree().quit(0)
		return
	await _build_scene()
	# 出厂状态：模型现在默认就不投影，这一张是修复后的样子。
	var default_casting := 0
	for mi in _meshes:
		if mi.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
			default_casting += 1
	print("RFSHADOW: 出厂状态仍在投影的网格=%d（应为 0）" % default_casting)
	if default_casting != 0:
		_fail += 1
	await _shot("res://dev/rf_sh_0_default.png", Vector3.ZERO, Vector3.ZERO)
	# A：强制打开投影 —— 复现 2cb4a22 提交后的样子（被太阳照着时的条纹状自阴影）
	await _config("A", true, true)
	await _shot("res://dev/rf_sh_a_close.png", Vector3.ZERO, Vector3.ZERO)
	await _shot("res://dev/rf_sh_a_ground.png", Vector3(0.0, 0.30, 0.34), Vector3(-26.0, 0.0, 0.0))
	# B：关投影
	await _config("B", false, true)
	await _shot("res://dev/rf_sh_b_close.png", Vector3.ZERO, Vector3.ZERO)
	await _shot("res://dev/rf_sh_b_ground.png", Vector3(0.0, 0.30, 0.34), Vector3(-26.0, 0.0, 0.0))
	# C：关投影 + 不受影
	await _config("C", false, false)
	await _shot("res://dev/rf_sh_c_close.png", Vector3.ZERO, Vector3.ZERO)
	await _shot("res://dev/rf_sh_c_ground.png", Vector3(0.0, 0.30, 0.34), Vector3(-26.0, 0.0, 0.0))
	print("RFSHADOW: 失败=%d" % _fail)
	get_tree().quit(0 if _fail == 0 else 1)


func _build_scene() -> void:
	var env := Environment.new()
	var sky := Sky.new()
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.30, 0.45, 0.72)
	sky_mat.sky_horizon_color = Color(0.62, 0.68, 0.74)
	sky_mat.ground_bottom_color = Color(0.22, 0.22, 0.23)
	sky.sky_material = sky_mat
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.9
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)

	# 太阳光参数照抄 scripts/game/light_control.gd 的高档配置。
	var sun := DirectionalLight3D.new()
	sun.light_energy = 3.0
	sun.light_color = Color(1.0, 0.96, 0.88)
	sun.rotation_degrees = Vector3(-48.0, -35.0, 0.0)
	sun.shadow_enabled = true
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	sun.directional_shadow_split_1 = 0.05
	sun.directional_shadow_split_2 = 0.12
	sun.directional_shadow_split_3 = 0.32
	sun.directional_shadow_blend_splits = true
	sun.directional_shadow_max_distance = 220.0
	sun.shadow_blur = 0.9
	sun.shadow_normal_bias = 1.0
	add_child(sun)

	var ground := MeshInstance3D.new()
	var gm := PlaneMesh.new()
	gm.size = Vector2(8.0, 8.0)
	ground.mesh = gm
	var gmat := StandardMaterial3D.new()
	gmat.albedo_color = Color(0.34, 0.34, 0.36)
	gmat.roughness = 0.9
	ground.material_override = gmat
	ground.position = Vector3(0.0, -0.35, 0.0)
	add_child(ground)

	_cam = Camera3D.new()
	_cam.fov = 55.0
	add_child(_cam)
	_cam.current = true

	# 模型：从 GearHoldView 里拆出来单独摆，位置照实机开镜的挂点（相机前 26cm）。
	var view := GearHoldView.new()
	add_child(view)
	await get_tree().process_frame
	_model = view.rangefinder_model()
	if _model == null:
		print("RFSHADOW: 失败 拿不到测距仪模型")
		_fail += 1
		return
	_model.reparent(self)
	_model.position = GearHoldView.RF_ADS_POS
	_model.rotation = Vector3.ZERO
	_model.visible = true
	view.queue_free()
	for c in _model.find_children("*", "MeshInstance3D", true, false):
		_meshes.append(c as MeshInstance3D)


## 切一档状态：投影开/关 + 受影开/关。
func _config(tag: String, cast_on: bool, receive: bool) -> void:
	var cast_mode := GeometryInstance3D.SHADOW_CASTING_SETTING_ON if cast_on \
			else GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	for mi in _meshes:
		mi.cast_shadow = cast_mode
		var mat := mi.material_override as StandardMaterial3D
		if mat != null:
			mat.disable_receive_shadows = not receive
	var casting := 0
	for mi in _meshes:
		if mi.cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
			casting += 1
	print("RFSHADOW: 档位%s 网格=%d 仍在投影=%d 受影=%s" % [tag, _meshes.size(), casting, str(receive)])
	await get_tree().create_timer(0.4).timeout


func _shot(path: String, pos: Vector3, rot_deg: Vector3) -> void:
	_cam.position = pos
	_cam.rotation_degrees = rot_deg
	await get_tree().create_timer(0.4).timeout
	await RenderingServer.frame_post_draw
	var img: Image = get_viewport().get_texture().get_image()
	var err: int = img.save_png(path)
	print("RFSHADOW: %s err=%d" % [path, err])

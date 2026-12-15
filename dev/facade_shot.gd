extends Node3D

## 外立面套件取证：在空地上盖三栋楼，从街上拍外观（facade/*.glb 是否装对位置、朝向、尺度）。
## 用法: gml_engine --path . res://dev/facade_shot.tscn --windowed --resolution 1600x900
## 产出 res://dev/four/facade_*.png

const TileKitScript := preload("res://scripts/game/tile_kit.gd")
const OUT_DIR := "res://dev/four"

var _cam: Camera3D


func _ready() -> void:
	GameState.skip_save_load = true
	GameState.quality_level = 0
	GameState.fog_quality = 0
	_build_env()
	var kit = TileKitScript.new()
	var root := Node3D.new()
	add_child(root)
	kit.add_box(root, Vector3(10, -0.08, 0), Vector3(80.0, 0.16, 60.0),
		kit.mat_simple(Color(0.55, 0.55, 0.56), "concrete", 0.25, true))
	var spots := {
		"house_4x4": Vector3(0, 0, 0),
		"house_8x4": Vector3(12, 0, 0),
		"house_2story": Vector3(24, 0, 0),
		"house_awning": Vector3(38, 0, 0),
		"house_3story": Vector3(52, 0, 0),
	}
	for id: String in spots:
		var holder := Node3D.new()
		holder.position = spots[id]
		root.add_child(holder)
		kit.build(holder, id, Vector3.ZERO, 0.0)
	var ids: Array = spots.keys()
	for i in root.get_child_count():
		if i >= ids.size():
			break
		_report(String(ids[i]), root.get_child(i))
	_cam = Camera3D.new()
	_cam.fov = 40.0
	_cam.near = 0.05
	add_child(_cam)
	_cam.current = true
	for _i in 8:
		await get_tree().process_frame
	_cam.fov = 34.0
	await _shot("facade_4x4_front", Vector3(0.0, 2.2, 13.0), Vector3(0.0, 2.3, 0.0))
	_cam.fov = 42.0
	await _shot("facade_8x4_corner", Vector3(4.5, 3.0, 12.0), Vector3(12.0, 2.2, 0.0))
	_cam.fov = 34.0
	await _shot("facade_2story_front", Vector3(24.0, 3.8, 15.0), Vector3(24.0, 3.4, 0.0))
	await _shot("facade_shop_front", Vector3(38.0, 2.6, 13.0), Vector3(38.0, 2.4, 0.0))
	_cam.fov = 44.0
	await _shot("facade_3story", Vector3(46.0, 6.4, 20.0), Vector3(52.0, 5.4, 0.0))
	_cam.fov = 48.0
	await _shot("facade_street", Vector3(16.0, 4.4, 24.0), Vector3(19.0, 2.8, 0.0))
	get_tree().quit(0)


func _build_env() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.40, 0.52, 0.70)
	sky_mat.sky_horizon_color = Color(0.78, 0.79, 0.80)
	sky_mat.ground_bottom_color = Color(0.30, 0.29, 0.28)
	sky_mat.ground_horizon_color = Color(0.62, 0.61, 0.59)
	sky.sky_material = sky_mat
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.9
	env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	env.glow_enabled = true
	env.glow_intensity = 0.35
	var we := WorldEnvironment.new()
	we.environment = env
	add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-46.0, 128.0, 0.0)
	sun.light_energy = 2.6
	sun.shadow_enabled = true
	sun.directional_shadow_max_distance = 70.0
	add_child(sun)


## 统计一栋楼里的建模外立面件：数量、世界高度范围、最远外挑。
## 外立面件的材质名都以 facade_ 开头（gen_facade_kit.py 的色板），据此认出来。
func _report(tag: String, holder: Node) -> void:
	var n := 0
	var y_min := 1e9
	var y_max := -1e9
	var out_max := 0.0
	var stack: Array = [holder]
	while not stack.is_empty():
		var node: Node = stack.pop_back()
		for c in node.get_children():
			stack.append(c)
		if not (node is MeshInstance3D):
			continue
		var mi := node as MeshInstance3D
		if mi.mesh == null:
			continue
		var is_facade := false
		for s in mi.mesh.get_surface_count():
			var mat := mi.mesh.surface_get_material(s)
			if mat != null and String(mat.resource_name).begins_with("facade_"):
				is_facade = true
				break
		if not is_facade:
			continue
		n += 1
		var bb: AABB = mi.global_transform * mi.get_aabb()
		y_min = minf(y_min, bb.position.y)
		y_max = maxf(y_max, bb.position.y + bb.size.y)
		out_max = maxf(out_max, Vector2(bb.position.x - holder.global_position.x,
			bb.position.z - holder.global_position.z).length()
			+ Vector2(bb.size.x, bb.size.z).length())
	print("FACADE: %s instances=%d y=%.2f..%.2f out=%.2f" % [tag, n, y_min, y_max, out_max])


func _shot(tag: String, from: Vector3, look: Vector3) -> void:
	_cam.position = from
	_cam.look_at(look, Vector3.UP)
	for _i in 5:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png("%s/%s.png" % [OUT_DIR, tag])
	print("SHOT %s" % tag)

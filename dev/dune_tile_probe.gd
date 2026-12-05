extends Node3D

## 沙丘件数值探针：单独摆几块瓦片，打印网格法线与顶点范围，
## 用来看清"土坎末端那块黑面"到底是坡面的法线反了，还是收口件的脊背没收平。
## 用法: godot --path . res://dev/dune_tile_probe.tscn

const TileKitScript := preload("res://scripts/game/tile_kit.gd")
const OUT_DIR := "res://dev/four"

var _cam: Camera3D


func _ready() -> void:
	GameState.skip_save_load = true
	GameState.quality_level = 0
	GameState.fog_quality = 0
	_setup_environment()
	var kit = TileKitScript.new()
	var root := Node3D.new()
	add_child(root)
	for gx in range(-2, 4):
		for gy in range(-2, 3):
			kit.build(root, "ground_sand", Vector3(gx * 4.0, 0.0, gy * 4.0), 0.0)
	# 单独一块收口脊（收口方向朝本地 -X）
	var cap := kit.build(root, "dune_crest_cap", Vector3(0.0, 0.0, 0.0), PI)
	# 单独一块端头坡（rot 1：坡脚朝东）
	var end_slope := kit.build(root, "dune_slope", Vector3(4.0, 0.0, 0.0), PI * 0.5)
	# 单独一块普通脊
	var crest := kit.build(root, "dune_crest", Vector3(8.0, 0.0, 0.0), 0.0)
	_report("cap(rot180)", cap["node"])
	_report("end_slope(rot90)", end_slope["node"])
	_report("crest(rot0)", crest["node"])
	_cam = Camera3D.new()
	_cam.fov = 50.0
	_cam.far = 400.0
	add_child(_cam)
	_cam.current = true
	for _i in 6:
		await get_tree().process_frame
	await _shot("dune_tiles", Vector3(4.0, 9.0, 16.0), Vector3(4.0, 0.8, 0.0))
	await _shot("dune_tiles_end", Vector3(14.0, 4.0, 8.0), Vector3(4.0, 1.2, 0.0))
	get_tree().quit(0)


## 打印每块瓦片里所有网格的法线均值与顶点高度范围。
func _report(tag: String, node: Node) -> void:
	var n_sum := Vector3.ZERO
	var n_count := 0
	var y_min := 1e9
	var y_max := -1e9
	var meshes := 0
	for child in node.get_children():
		if not (child is MeshInstance3D):
			continue
		var mi := child as MeshInstance3D
		var mesh := mi.mesh
		if mesh == null or mesh.get_surface_count() == 0:
			continue
		meshes += 1
		var arrays := mesh.surface_get_arrays(0)
		var norms: PackedVector3Array = arrays[Mesh.ARRAY_NORMAL]
		var verts: PackedVector3Array = arrays[Mesh.ARRAY_VERTEX]
		for n in norms:
			n_sum += n
			n_count += 1
		for v in verts:
			y_min = minf(y_min, v.y)
			y_max = maxf(y_max, v.y)
	print("PROBE %s meshes=%d 平均法线=%s y范围=%.2f..%.2f" % [
		tag, meshes, str(n_sum / maxf(1.0, float(n_count))), y_min, y_max])


func _shot(tag: String, from: Vector3, look: Vector3) -> void:
	_cam.position = from
	_cam.look_at(look, Vector3.UP)
	for _i in 5:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	img.save_png("%s/%s.png" % [OUT_DIR, tag])
	print("SHOT %s" % tag)


func _setup_environment() -> void:
	var we := WorldEnvironment.new()
	var env := Environment.new()
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.26, 0.34, 0.47)
	sky_mat.sky_horizon_color = Color(0.65, 0.69, 0.73)
	sky_mat.ground_horizon_color = Color(0.34, 0.34, 0.33)
	var sky := Sky.new()
	sky.sky_material = sky_mat
	env.sky = sky
	env.background_mode = Environment.BG_SKY
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 1.15
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.tonemap_exposure = 1.12
	env.fog_enabled = false
	we.environment = env
	add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-38.0, -46.0, 0.0)
	sun.light_color = Color(1.0, 0.94, 0.86)
	sun.light_energy = 1.9
	sun.shadow_enabled = true
	sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	sun.directional_shadow_max_distance = 160.0
	sun.shadow_blur = 1.1
	add_child(sun)

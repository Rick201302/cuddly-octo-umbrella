extends Node3D

## 临时探针：确认关卡里真的走了 glb 模型分支（而不是回落程序化），并统计合并后的材质。
## 用法: godot --headless --path . --quit-after 3000 res://dev/_model_probe.tscn -- [district|longstreet]

const GridMapBuilderScript := preload("res://scripts/game/grid_map_builder.gd")
const MapStoreScript := preload("res://scripts/game/map_store.gd")

var _level


func _ready() -> void:
	GameState.skip_save_load = true
	GameState.quality_level = 0
	GameState.fog_quality = 0
	GameState.map_size = "medium"
	LevelBuilder.forced_seed = 424242
	var map_key := "district"
	for a in OS.get_cmdline_user_args():
		if String(a).begins_with("map="):
			map_key = String(a).substr(4)
	var g := GridMapBuilderScript.new()
	if map_key == "district":
		g.configure(MapStoreScript.load_named("临城街区_medium"))
	else:
		g.configure(MapStoreScript.load_named("远郊长街"))
	_level = g
	add_child(_level)
	_level.build()
	while not _level.cover_validation_done:
		await get_tree().physics_frame
	var total := 0
	var tri_count := 0
	var glb_named: Dictionary = {}
	var samples: Array = []
	for c in _level.find_children("*", "MeshInstance3D", true, false):
		var mi := c as MeshInstance3D
		if mi.mesh == null or mi.material_override == null:
			continue
		var m := mi.material_override as StandardMaterial3D
		if m == null:
			continue
		total += 1
		if m.uv1_triplanar and is_equal_approx(m.uv1_scale.x, 0.45):
			tri_count += 1
			if samples.size() < 4:
				samples.append("%s albedo=%s tex=%s metal=%.2f" % [m.resource_name,
					str(m.albedo_color), str(m.albedo_texture != null), m.metallic])
		if m.resource_name != "":
			glb_named[m.resource_name] = int(glb_named.get(m.resource_name, 0)) + 1
	print("MODEL_PROBE %s 合并网格=%d 模型材质(三平面0.45)=%d" % [map_key, total, tri_count])
	print("MODEL_PROBE glb 原生材质名=%s" % str(glb_named))
	for s in samples:
		print("MODEL_PROBE   %s" % s)
	get_tree().quit(0)

extends Node3D

## 可击破玻璃视觉验收：默认开启静态合批（和正式游戏一致），
## 拍一张碎前、一张碎后，确认玻璃网格真的从画面上消失，而不是只隐藏了原节点。
## 用法: godot --path . res://dev/ind04_glass_shot.tscn

const Ind04GenScript := preload("res://scripts/maps/ind04_gen.gd")
const GridMapBuilderScript := preload("res://scripts/game/grid_map_builder.gd")

var _cam: Camera3D


func _ready() -> void:
	GameState.skip_save_load = true
	GameState.quality_level = 0
	_setup_environment()
	var data: Dictionary = Ind04GenScript.new().build("medium")
	var factory: Dictionary = (data.get("zones", {}) as Dictionary).get("factory", {})
	var grid = GridMapBuilderScript.new()
	add_child(grid)
	grid.configure(data)
	# 不设 debug_no_merge：这里就是要验证正式合批后的玻璃。
	grid.build()
	await get_tree().create_timer(1.0).timeout

	var chosen: BreakableGlass = null
	var best := 999.0
	for g in grid.find_children("*", "BreakableGlass", true, false):
		var p: Vector3 = (g as Node3D).global_position
		if p.y < 1.4 or p.y > 2.3:
			continue
		var d := absf(p.z - float(factory.get("z", 0)))
		if d < best and d < 1.2:
			best = d
			chosen = g
	if chosen == null:
		push_error("IND04_GLASS: 没找到厂房北墙玻璃")
		get_tree().quit(1)
		return

	var p := chosen.global_position
	_cam.position = p + Vector3(0.0, 0.2, -4.0)
	_cam.look_at(p, Vector3.UP)
	await _shot("res://dev/ind04_glass_before.png")

	var normal: Vector3 = (chosen.global_transform.basis.z as Vector3).normalized()
	var hit_before := _ray(p + normal * 1.5, p - normal * 1.5)
	chosen.shatter()
	await get_tree().process_frame
	await get_tree().process_frame
	var hit_after := _ray(p + normal * 1.5, p - normal * 1.5)
	await _shot("res://dev/ind04_glass_after.png")
	print("IND04_GLASS: pos=%s ray_before=%s ray_after=%s" % [
		str(p), str(hit_before), str(hit_after)])
	get_tree().quit(0)


func _ray(from: Vector3, to: Vector3) -> bool:
	var q := PhysicsRayQueryParameters3D.create(from, to)
	return not get_world_3d().direct_space_state.intersect_ray(q).is_empty()


func _setup_environment() -> void:
	var we := WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.39, 0.46, 0.54)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.58, 0.64, 0.72)
	env.ambient_light_energy = 0.38
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.fog_enabled = false
	env.volumetric_fog_enabled = false
	we.environment = env
	add_child(we)
	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-48, -34, 0)
	sun.light_energy = 1.0
	sun.shadow_enabled = true
	add_child(sun)
	_cam = Camera3D.new()
	_cam.fov = 62.0
	_cam.far = 300.0
	add_child(_cam)
	_cam.make_current()


func _shot(path: String) -> void:
	for _i in 3:
		await get_tree().process_frame
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var err := img.save_png(path)
	print("IND04_GLASS: %s err=%d" % [path, err])

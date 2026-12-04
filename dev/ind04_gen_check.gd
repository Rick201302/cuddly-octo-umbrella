extends Node

## IND-04 程序化布局快速检查：三种尺寸各建一遍，打印尺寸/模块/瓦片/导航/出生点，
## 并对玻璃做一次“击碎后网格确实消失”的断言。

const Ind04GenScript := preload("res://scripts/maps/ind04_gen.gd")
const GridMapBuilderScript := preload("res://scripts/game/grid_map_builder.gd")

var _fails := 0


func _check(label: String, ok: bool, detail := "") -> void:
	if ok:
		print("IND04GEN: %s OK %s" % [label, detail])
	else:
		_fails += 1
		print("IND04GEN: %s 失败 %s" % [label, detail])


func _ready() -> void:
	GameState.skip_save_load = true
	for size_name in ["small", "medium", "large"]:
		var data: Dictionary = Ind04GenScript.new().build(size_name)
		var grid = GridMapBuilderScript.new()
		grid.name = "IND04GenCheck"
		add_child(grid)
		grid.configure(data)
		var t0 := Time.get_ticks_msec()
		grid.build()
		var ms := Time.get_ticks_msec() - t0
		for _i in 3:
			await get_tree().physics_frame
		var polys := 0
		if grid.navigation_mesh != null:
			polys = grid.navigation_mesh.get_polygon_count()
		var glasses := grid.find_children("*", "BreakableGlass", true, false)
		print("IND04GEN: %s %d×%d %.0f×%.0f m 模块=%d 瓦片=%d 导航=%d 掩体=%d 玻璃=%d 敌出生=%d 光源=%d 构建=%dms" % [
			size_name, int(data.get("cols", 0)), int(data.get("rows", 0)),
			grid.world_size().x, grid.world_size().y,
			(data.get("modules", []) as Array).size(),
			(data.get("tiles", []) as Array).size(), polys,
			grid.cover_points.size(), glasses.size(), grid.enemy_spawns.size(),
			_count_lights(grid), ms])
		_check("%s 有导航" % size_name, polys > 50, str(polys))
		_check("%s 有掩体" % size_name, grid.cover_points.size() >= 40,
			str(grid.cover_points.size()))
		_check("%s 有玻璃" % size_name, glasses.size() >= 20, str(glasses.size()))
		_check("%s 有出生点" % size_name, grid.enemy_spawns.size() >= 8,
			str(grid.enemy_spawns.size()))
		# 玻璃碎后自身网格必须隐藏（合批修复的回归断言）。
		if not glasses.is_empty():
			var g = glasses[0]
			var mesh: MeshInstance3D = null
			for child in g.get_children():
				if child is MeshInstance3D:
					mesh = child
			g.shatter()
			await get_tree().process_frame
			_check("%s 玻璃碎后网格隐藏" % size_name, mesh != null and not mesh.visible,
				"mesh=%s" % str(mesh != null))
		grid.queue_free()
		await get_tree().process_frame
	print("IND04GEN: 完成，失败 %d" % _fails)
	get_tree().quit(1 if _fails > 0 else 0)


func _count_lights(node: Node) -> int:
	var count := 0
	for child in node.get_children():
		if child is OmniLight3D:
			count += 1
		count += _count_lights(child)
	return count

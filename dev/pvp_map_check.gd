extends Node

## PVP/死竞在临城街区的出生点检查：三档尺寸各建一次图，断言 6 个复活点
## 都不落在建筑格上、都在场地内、南北两端各 3 个。
##
## 用法: godot --headless --path . res://dev/pvp_map_check.tscn

const MapStoreScript := preload("res://scripts/game/map_store.gd")
const GridMapBuilderScript := preload("res://scripts/game/grid_map_builder.gd")

var failures := 0


func _ready() -> void:
	GameState.skip_save_load = true
	for size in ["small", "medium", "large"]:
		await _check("临城街区_%s" % String(size))
	print("PVPMAP: 失败=%d" % failures)
	get_tree().quit(1 if failures > 0 else 0)


func _check(map_name: String) -> void:
	var data: Dictionary = MapStoreScript.load_named(map_name)
	if data.is_empty():
		_fail("%s 读取失败" % map_name)
		return
	var grid = GridMapBuilderScript.new()
	add_child(grid)
	grid.configure(data)
	grid.build()
	for _i in 2:
		await get_tree().physics_frame

	var spawns: Array = grid.pvp_spawns
	var bounds: Rect2 = grid.play_bounds
	var blocked := 0
	var outside := 0
	var south := 0
	var north := 0
	for p: Vector3 in spawns:
		if bool(grid.call("_blocked_at", p)):
			blocked += 1
		if not bounds.grow(1.0).has_point(Vector2(p.x, p.z)):
			outside += 1
		if p.z > 0.0:
			south += 1
		else:
			north += 1
	if spawns.size() == 6 and blocked == 0 and outside == 0 and south == 3 and north == 3:
		print("PVPMAP: %s 出生点 OK（6 点 / 0 在建筑 / 南 3 北 3）" % map_name)
	else:
		_fail("%s 出生点异常（%d 点 / %d 在建筑 / %d 越界 / 南 %d 北 %d）" % [
			map_name, spawns.size(), blocked, outside, south, north])
	grid.queue_free()
	await get_tree().process_frame


func _fail(message: String) -> void:
	push_error("PVPMAP: " + message)
	failures += 1

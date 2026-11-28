extends Node

## 一次性探针：量 house_2story 瓦片楼梯的净空与楼板开口位置。
## 用途：确认「AI 不会爬自定义建筑楼梯」除了 stair 元数据为零以外，
## 是否还有几何本身走不通的问题。
## 用法: godot --headless --path . --log-file dev\stair_probe.log res://dev/stair_probe.tscn

const MapStoreScript := preload("res://scripts/game/map_store.gd")
const GridMapBuilderScript := preload("res://scripts/game/grid_map_builder.gd")

const CAPSULE_H := 1.8
const SAMPLES := 3


func _ready() -> void:
	GameState.skip_save_load = true
	var data: Dictionary = MapStoreScript.load_named("临城街区_small")
	if data.is_empty():
		push_error("PROBE: 读不到地图")
		get_tree().quit(1)
		return
	var grid = GridMapBuilderScript.new()
	add_child(grid)
	grid.configure(data)
	grid.build()
	for i in 3:
		await get_tree().physics_frame
	var space := get_viewport().world_3d.direct_space_state
	var done := 0
	for b in grid.buildings:
		if String(b.get("kind", "")) != "house_2story":
			continue
		if done >= SAMPLES:
			break
		done += 1
		_probe_building(space, b)
	print("PROBE: 抽查 %d 栋 house_2story 完成" % done)
	get_tree().quit(0)


func _probe_building(space: PhysicsDirectSpaceState3D, b: Dictionary) -> void:
	var center: Vector3 = b["center"]
	var rot: float = float(b.get("rot", 0.0))
	print("PROBE: ── house_2story @ %s rot=%.2f" % [str(center), rot])
	var blocked := 0
	for i in 8:
		# 与 tile_kit._house_2story 的台阶坐标一致：中心 y=0.2+0.4i，顶面 +0.06。
		var local := Vector3(-1.0, 0.26 + 0.4 * float(i), -1.55 + 0.42 * float(i))
		var wpos := center + local.rotated(Vector3.UP, rot)
		var hit := _ray(space, wpos + Vector3(0, 0.06, 0), wpos + Vector3(0, CAPSULE_H + 0.15, 0))
		if not hit.is_empty():
			blocked += 1
			print("PROBE:   台阶 %d 顶面 y=%.2f 净空只有 %.2f（撞到 y=%.2f 的 %s）" % [
				i, wpos.y, float(hit.position.y) - wpos.y,
				float(hit.position.y), str(hit.get("collider").name if hit.has("collider") else "?")])
	print("PROBE:   净空不足的台阶 %d/8" % blocked)
	# 楼板开口：向下打射线，看地面（y≈0）还是楼板（y≈3.7）。
	for probe: Array in [["楼梯洞", Vector3(-1.0, 0, -0.55)], ["梯顶", Vector3(-1.0, 0, 1.39)],
			["室内中部", Vector3(1.0, 0, 0.9)]]:
		var local: Vector3 = probe[1]
		var wpos := center + local.rotated(Vector3.UP, rot)
		var hit := _ray(space, wpos + Vector3(0, 12, 0), wpos - Vector3(0, 1, 0))
		print("PROBE:   %s 向下命中 y=%s" % [probe[0],
			("%.2f" % float(hit.position.y)) if not hit.is_empty() else "无"])


func _ray(space: PhysicsDirectSpaceState3D, from: Vector3, to: Vector3) -> Dictionary:
	var q := PhysicsRayQueryParameters3D.create(from, to)
	q.collide_with_areas = false
	return space.intersect_ray(q)

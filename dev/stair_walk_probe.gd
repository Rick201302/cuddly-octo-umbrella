extends Node3D

## 楼梯可走性探针：空场景里摆一栋 house_2story + 一栋 house_3story，量两件事：
##   ① 玩家走楼：把 Player 放在梯底、每帧按前进，打印 y 轨迹并断言
##      house_2story 峰值 ≥ 3.2、house_3story 峰值 ≥ 6.5；
##   ② 导航跨层：按 level_builder._bake 的同一套参数烘一张导航网格，
##      用 building_meta 的 nav_levels（每层楼面锚点）断言逐层连通。
## 导航查询走一张独立的 NavigationServer 地图：场景 World3D 那张地图在 headless
## 一次性构建下走异步迭代，查询恒返回 (0,0,0)，断言会全部假报。
## 用法: godot --headless --path . res://dev/stair_walk_probe.tscn

const TileKitScript := preload("res://scripts/game/tile_kit.gd")
const PlayerScript := preload("res://scripts/player/player.gd")

const TWO_POS := Vector3(-10.0, 0.0, 0.0)
const THREE_POS := Vector3(8.0, 0.0, 0.0)
const WALK_FRAMES := 420
const SAMPLE_EVERY := 30

var _kit
var _region: NavigationRegion3D
var _nav_map := RID()
var _nav_region := RID()
var _links: Array[RID] = []
var _fails := 0


func _ready() -> void:
	GameState.skip_save_load = true
	_kit = TileKitScript.new()
	_region = NavigationRegion3D.new()
	_region.name = "Nav"
	add_child(_region)
	# 一整块地面，顶面压在 y=-0.02，和正式地图的玩法面高度一致
	_kit.add_box(_region, Vector3(0, -0.14, 0), Vector3(80, 0.24, 80),
		_kit.mat_simple(Color(0.2, 0.2, 0.21), "asphalt", 0.2))

	var meta2: Dictionary = _kit.build(_region, "house_2story", TWO_POS, 0.0)
	var meta3: Dictionary = _kit.build(_region, "house_3story", THREE_POS, 0.0)
	var b2: Dictionary = meta2["building"]
	var b3: Dictionary = meta3["building"]
	print("PROBE: house_2story 梯口 %s 梯顶 %s 层顶 %s" % [
		str(b2["stair"]), str(b2["stair_top"]), str(b2["floor_tops"])])
	print("PROBE: house_3story 梯口 %s 梯顶 %s 层顶 %s" % [
		str(b3["stair"]), str(b3["stair_top"]), str(b3["floor_tops"])])
	print("PROBE: 建造成本 2story 静态体=%d 网格=%d | 3story 静态体=%d 网格=%d" % [
		_count(_region.get_node_or_null("house_2story"), true),
		_count(_region.get_node_or_null("house_2story"), false),
		_count(_region.get_node_or_null("house_3story"), true),
		_count(_region.get_node_or_null("house_3story"), false)])

	_bake_nav()
	_probe_levels(b2, "house_2story")
	_probe_levels(b3, "house_3story")
	# 期望高度从 building_meta 的 floor_tops 推：走到上一层楼面 -0.1 米就算上去。
	await _walk("house_2story", b2, float(b2["floor_tops"][1]) - 0.1)
	await _walk("house_3story", b3, float(b3["floor_tops"][2]) - 0.1)

	print("PROBE: 失败=%d" % _fails)
	get_tree().quit(1 if _fails > 0 else 0)


## 按 level_builder._bake 的参数烘导航网格，再塞进一张独立地图里查询。
func _bake_nav() -> void:
	var nav := NavigationMesh.new()
	nav.cell_size = 0.25
	nav.cell_height = 0.25
	nav.agent_radius = 0.5
	nav.agent_height = 2.0
	nav.agent_max_climb = 0.5
	nav.geometry_parsed_geometry_type = NavigationMesh.PARSED_GEOMETRY_STATIC_COLLIDERS
	nav.geometry_collision_mask = 1
	_region.navigation_mesh = nav
	_region.bake_navigation_mesh(false)
	print("PROBE: 导航面=%d 顶点=%d" % [nav.get_polygon_count(), nav.vertices.size()])

	_nav_map = NavigationServer3D.map_create()
	NavigationServer3D.map_set_use_async_iterations(_nav_map, false)
	NavigationServer3D.map_set_cell_size(_nav_map, nav.cell_size)
	NavigationServer3D.map_set_cell_height(_nav_map, nav.cell_height)
	NavigationServer3D.map_set_up(_nav_map, Vector3.UP)
	NavigationServer3D.map_set_active(_nav_map, true)
	_nav_region = NavigationServer3D.region_create()
	NavigationServer3D.region_set_use_async_iterations(_nav_region, false)
	NavigationServer3D.region_set_map(_nav_region, _nav_map)
	NavigationServer3D.region_set_navigation_mesh(_nav_region, nav)
	_add_links(_region, _nav_map)
	NavigationServer3D.map_force_update(_nav_map)


## 场景里的 NavigationLink3D 要复制成服务器 link，独立地图才能跨层寻路。
func _add_links(node: Node, map: RID) -> void:
	for c in node.get_children():
		if c is NavigationLink3D:
			var link := NavigationServer3D.link_create()
			NavigationServer3D.link_set_map(link, map)
			NavigationServer3D.link_set_start_position(link, c.global_transform * c.start_position)
			NavigationServer3D.link_set_end_position(link, c.global_transform * c.end_position)
			NavigationServer3D.link_set_bidirectional(link, c.bidirectional)
			_links.append(link)
		_add_links(c, map)


## 逐层量导航连通：第 i 层楼面锚点 → 第 i+1 层楼面锚点，端点误差 < 2 米。
func _probe_levels(b: Dictionary, label: String) -> void:
	var center: Vector3 = b["center"]
	var rot := float(b.get("rot", 0.0))
	var levels: Array = b.get("nav_levels", [])
	var pts: Array[String] = []
	for lv: Vector3 in levels:
		var w := center + lv.rotated(Vector3.UP, rot)
		pts.append("y%.2f(距面%.2f)" % [w.y, NavigationServer3D.map_get_closest_point(_nav_map, w).distance_to(w)])
	print("PROBE: %s 楼面锚点导航距离 %s" % [label, " ".join(pts)])
	for i in levels.size() - 1:
		var start := center + (levels[i] as Vector3).rotated(Vector3.UP, rot)
		var goal := center + (levels[i + 1] as Vector3).rotated(Vector3.UP, rot)
		var path := NavigationServer3D.map_get_path(_nav_map, start, goal, true)
		var reach := 99.0
		if not path.is_empty():
			reach = path[path.size() - 1].distance_to(goal)
		print("PROBE:   %s 第%d层→第%d层 路径 %d 点 端点误差 %.2f 米" % [
			label, i + 1, i + 2, path.size(), reach])
		if path.size() <= 1 or reach >= 2.0:
			push_error("PROBE: %s 第%d层→第%d层 导航不连通" % [label, i + 1, i + 2])
			_fails += 1


## 把玩家放在梯底，按住前进直到走完，打印 y 轨迹并断言峰值高度。
func _walk(label: String, b: Dictionary, want_y: float) -> void:
	var player: CharacterBody3D = PlayerScript.new()
	player.name = "ProbePlayer"
	add_child(player)
	var stair: Vector3 = b["stair"]
	var top: Vector3 = b["stair_top"]
	var dir := top - stair
	dir.y = 0.0
	player.global_position = stair + Vector3(0, 0.35, 0)
	player.velocity = Vector3.ZERO
	if dir.length() > 0.1:
		player.rotation.y = atan2(-dir.x, -dir.z)
	for _i in 2:
		await get_tree().physics_frame

	var trace: Array[String] = []
	var peak := 0.0
	Input.action_press("move_forward")
	for f in WALK_FRAMES:
		await get_tree().physics_frame
		peak = maxf(peak, player.global_position.y)
		if f % SAMPLE_EVERY == 0:
			trace.append("%.1fs y=%.2f z=%.2f" % [float(f) / 60.0,
				player.global_position.y, player.global_position.z])
	Input.action_release("move_forward")
	trace.append("末 y=%.2f" % player.global_position.y)
	print("PROBE: %s 上楼轨迹 %s" % [label, " ".join(trace)])
	print("PROBE: %s 峰值 y=%.2f（要求 ≥ %.2f）" % [label, peak, want_y])
	if peak < want_y:
		push_error("PROBE: %s 上不去（峰值 %.2f < %.2f）" % [label, peak, want_y])
		_fails += 1
	player.queue_free()
	await get_tree().physics_frame


## 数子树里的静态体 / 网格实例，用于对比单栋楼的建造成本。
func _count(node: Node, bodies: bool) -> int:
	if node == null:
		return 0
	var n := 0
	for child in node.get_children():
		if bodies and child is StaticBody3D:
			n += 1
		elif not bodies and child is MeshInstance3D:
			n += 1
		n += _count(child, bodies)
	return n

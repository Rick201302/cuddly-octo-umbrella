extends Node

## 地图尺寸 / 固定结构自检（任务 2.txt 验收）。
## 用法: godot --headless --path . res://dev/map_resize_check.tscn
## 覆盖：独立改宽长、固定结构不位移不缩放、扩区补地面、缩图不删固定结构、
##       存档往返、碰撞与通行、旧预设图零影响、结构冲突、扩展规则。

const MapPlanScript := preload("res://scripts/game/map_plan.gd")
const MapStoreScript := preload("res://scripts/game/map_store.gd")
const GridMapBuilderScript := preload("res://scripts/game/grid_map_builder.gd")
const TileDefsScript := preload("res://scripts/game/tile_defs.gd")

var _fails := 0


func _check(label: String, ok: bool, detail := "") -> void:
	if ok:
		print("RESIZE: %s OK %s" % [label, detail])
	else:
		_fails += 1
		print("RESIZE: %s 失败 %s" % [label, detail])


func _sample_layout() -> Dictionary:
	return {
		"version": 2, "cell": 4.0, "cols": 12, "rows": 10,
		"origin": [-24.0, 0.0, -20.0],
		"expand": {"x": 1, "z": 1},
		"player_spawn": [0.0, 0.1, 14.0],
		"tiles": [
			{"id": "ground_concrete", "x": 0, "y": 0, "rot": 0},
			{"id": "wall_brick", "x": 10, "y": 8, "rot": 0},
		],
		"fixed": [
			{"uid": "fix_001", "id": "house_8x8", "x": 3, "y": 4, "rot": 0},
		],
		"fine": [
			{"kind": "prop", "id": "crates", "x": 18.0, "z": 14.0, "rot": 0},
		],
		"rules": [
			{"type": "ground", "id": "ground_asphalt"},
			{"type": "road", "id": "ground_concrete", "axis": "x", "at": 1, "span": 1},
		],
	}


func _ready() -> void:
	GameState.skip_save_load = true
	_data_checks()
	await _build_checks()
	_legacy_check()
	print("RESIZE: 完成，失败 %d" % _fails)
	get_tree().quit(1 if _fails > 0 else 0)


func _data_checks() -> void:
	var layout := _sample_layout()
	_check("新版缺省网格为2.5米", is_equal_approx(MapPlanScript.cell_of({"version": 2}), 2.5))
	_check("旧版缺省网格仍为4米", is_equal_approx(MapPlanScript.cell_of({"version": 1}), 4.0))
	# 1. 独立改宽度，长度不动；新增格数 = 4 列 × 10 行。
	var p := MapPlanScript.preview_resize(layout, 16, 10)
	_check("独立改宽", bool(p.ok) and int(p.cols) == 16 and int(p.rows) == 10
		and int(p.added) == 40 and int(p.removed) == 0,
		"+%d -%d" % [int(p.added), int(p.removed)])
	var grown := MapPlanScript.apply_resize(layout, p)
	_check("应用后宽度生效", int(grown.get("cols", 0)) == 16 and int(grown.get("rows", 0)) == 10)
	var fixed_before: Dictionary = layout["fixed"][0]
	var fixed_after: Dictionary = grown["fixed"][0]
	_check("向东扩展固定结构格坐标不变",
		int(fixed_after.x) == int(fixed_before.x) and int(fixed_after.y) == int(fixed_before.y))
	var world_before := MapPlanScript.world_of_span(layout, 3, 4, Vector2i(2, 2))
	var world_after := MapPlanScript.world_of_span(grown, int(fixed_after.x), int(fixed_after.y), Vector2i(2, 2))
	_check("固定结构世界坐标不变", world_before.is_equal_approx(world_after),
		"%s → %s" % [world_before, world_after])
	_check("旧出生点保留", MapPlanScript.spawn_of(grown).is_equal_approx(MapPlanScript.spawn_of(layout)))

	# 2. 独立改长度（向北扩 4 行）：格坐标平移，世界位置不动。
	var pn := MapPlanScript.preview_resize(layout, 12, 14, Vector2i(1, -1))
	var north := MapPlanScript.apply_resize(layout, pn)
	var nf: Dictionary = north["fixed"][0]
	_check("向北扩展格坐标平移", int(nf.x) == 3 and int(nf.y) == 8, "(%d,%d)" % [int(nf.x), int(nf.y)])
	var north_world := MapPlanScript.world_of_span(north, int(nf.x), int(nf.y), Vector2i(2, 2))
	_check("向北扩展世界坐标仍不变", world_before.is_equal_approx(north_world),
		"%s" % north_world)

	# 3. 缩图让固定结构越界 → 禁止提交，且原布局不被改动。
	var bad := MapPlanScript.preview_resize(layout, 12, 5)
	_check("固定结构越界拒绝提交", not bool(bad.ok) and not (bad.errors as Array).is_empty(),
		str(bad.errors))
	_check("拒绝时不产生新布局", MapPlanScript.apply_resize(layout, bad).is_empty())
	_check("原布局未被改动", int(layout.cols) == 12 and int(layout.rows) == 10
		and (layout.fixed as Array).size() == 1)

	# 4. 只裁普通瓦片/自由资产：允许提交，并在预览里列出来。
	var soft := MapPlanScript.preview_resize(layout, 10, 10)
	_check("裁掉普通瓦片仍可提交", bool(soft.ok) and (soft.removed_tiles as Array).size() == 1,
		"裁 %d 块" % (soft.removed_tiles as Array).size())
	var shrunk := MapPlanScript.apply_resize(layout, soft)
	_check("裁掉的瓦片真的没了", (shrunk.tiles as Array).size() == 1)
	var fine_p := MapPlanScript.preview_resize(layout, 8, 8)
	_check("精细物件越界列入预览", (fine_p.removed_fine as Array).size() == 1)
	_check("出生点越界给出落点", bool(fine_p.spawn_outside)
		and MapPlanScript.bounds_of(fine_p).has_point(Vector2(fine_p.spawn_to.x, fine_p.spawn_to.z)))

	# 5. 结构冲突：两个固定结构重叠必须报出来。
	var clash := layout.duplicate(true)
	clash["fixed"].append({"uid": "fix_002", "id": "house_4x4", "x": 3, "y": 4, "rot": 0})
	var cp := MapPlanScript.preview_resize(clash, 12, 10)
	_check("固定结构重叠报冲突", not bool(cp.ok) and (cp.conflicts as Array).size() == 1,
		str(cp.conflicts))
	_check("尺寸非法被拒", not bool(MapPlanScript.preview_resize(layout, 2, 10).ok))

	# 6. 保存 / 加载往返。
	var name := "__resize_check__"
	var saved := MapStoreScript.save_named(grown, name)
	var loaded := MapStoreScript.load_named(name)
	_check("保存加载往返", saved and int(loaded.get("cols", 0)) == 16
		and loaded.get("origin", []) == grown.get("origin", [])
		and (loaded.get("fixed", []) as Array).size() == 1
		and (loaded.get("rules", []) as Array).size() == 2)
	MapStoreScript.delete_named(name)

	# 7. 规则随尺寸扩展：16 列的路比 12 列的长 4 格。
	_check("道路随宽度延长",
		MapPlanScript.expand_tiles(grown).size() == MapPlanScript.expand_tiles(layout).size() + 4,
		"%d → %d" % [MapPlanScript.expand_tiles(layout).size(), MapPlanScript.expand_tiles(grown).size()])
	var with_wall := layout.duplicate(true)
	with_wall["rules"].append({"type": "perimeter", "id": "wall_concrete", "gate": false})
	_check("围墙规则沿边界生成",
		MapPlanScript.expand_tiles(with_wall).size() - MapPlanScript.expand_tiles(layout).size()
			== 12 * 2 + (10 - 2) * 2)
	var lot := {"version": 2, "cell": 4.0, "cols": 12, "rows": 10, "origin": [-24.0, 0.0, -20.0],
		"rules": [{"type": "lot", "id": "house_8x4", "rect": [0, 0, 12, 1]}]}
	_check("区域模块按矩形铺满", MapPlanScript.expand_tiles(lot).size() == 6,
		"%d 块" % MapPlanScript.expand_tiles(lot).size())
	var lot_end := lot.duplicate(true)
	lot_end["rules"] = [{"type": "lot", "id": "house_8x4", "rect": [0, 0, 12, 1], "to_end": true}]
	var lot_big := lot_end.duplicate(true)
	lot_big["cols"] = 16
	_check("区域随地图扩大",
		MapPlanScript.expand_tiles(lot_big).size() - MapPlanScript.expand_tiles(lot_end).size() == 20,
		"%d → %d" % [MapPlanScript.expand_tiles(lot_end).size(), MapPlanScript.expand_tiles(lot_big).size()])


func _build_checks() -> void:
	# 8. 实建：扩建前后各建一次，固定结构位置/缩放必须逐点一致，新区域要有地面。
	var layout := _sample_layout()
	var small := GridMapBuilderScript.new()
	add_child(small)
	small.configure(layout)
	small.build()
	for _i in 3:
		await get_tree().physics_frame
	var uid := "fix_001"
	_check("固定结构已建出", small.fixed_nodes.has(uid))
	if not small.fixed_nodes.has(uid):
		small.queue_free()
		return
	var pos_before: Vector3 = small.fixed_nodes[uid]["pos"]
	var scale_before: Vector3 = small.fixed_nodes[uid]["scale"]
	_check("8×10 地面铺满", small.ground_cell_count == 12 * 10,
		"%d 格" % small.ground_cell_count)
	var polys: int = small.navigation_mesh.get_polygon_count() if small.navigation_mesh != null else 0
	_check("导航非空", polys > 0, "%d 面" % polys)
	_check("出生点在界内且不被占", small.play_bounds.has_point(
		Vector2(small.player_spawn.x, small.player_spawn.z))
		and not bool(small.call("_blocked_at", small.player_spawn)))
	# 新扩展区域正上方往下打射线，必须命中地面碰撞体。
	var p := MapPlanScript.preview_resize(layout, 16, 10)
	var grown := MapPlanScript.apply_resize(layout, p)
	small.queue_free()
	await get_tree().process_frame

	var big := GridMapBuilderScript.new()
	add_child(big)
	big.configure(grown)
	big.build()
	for _i in 3:
		await get_tree().physics_frame
	_check("扩建后固定结构不位移", big.fixed_nodes.has(uid)
		and (big.fixed_nodes[uid]["pos"] as Vector3).is_equal_approx(pos_before),
		"%s" % str(big.fixed_nodes.get(uid, {}).get("pos", Vector3.INF)))
	_check("固定结构不缩放", big.fixed_nodes.has(uid)
		and (big.fixed_nodes[uid]["scale"] as Vector3).is_equal_approx(scale_before))
	_check("扩区自动补地面", big.ground_cell_count == 16 * 10,
		"%d 格（原 %d）" % [big.ground_cell_count, 12 * 10])
	_check("世界尺寸按格数增长", big.world_size().is_equal_approx(Vector2(64, 40)),
		str(big.world_size()))
	_check("道路规则真的落进场景", big.rule_tile_count > 0, "%d 块" % big.rule_tile_count)
	var polys_big: int = big.navigation_mesh.get_polygon_count() if big.navigation_mesh != null else 0
	_check("扩建后导航仍非空", polys_big > 0, "%d 面" % polys_big)
	var hit := _ray_ground(big, MapPlanScript.world_of_cell(grown, 14, 5))
	_check("新增区域地面可站", hit)
	_check("扩建后出生点仍在界内", big.play_bounds.has_point(
		Vector2(big.player_spawn.x, big.player_spawn.z)))
	_check("扩建后敌人出生点够用", big.enemy_spawns.size() >= 4,
		"%d 个" % big.enemy_spawns.size())
	big.queue_free()
	await get_tree().process_frame

	await _editor_wiring()

	# 9. 2.5 米细网格：普通瓦片按比例适配，固定结构保持原生尺寸。
	var fine_grid := {
		"version": 2, "cell": 2.5, "cols": 16, "rows": 16, "origin": [-20.0, 0.0, -20.0],
		"tiles": [{"id": "house_4x4", "x": 2, "y": 2, "rot": 0}],
		"fixed": [{"uid": "fix_100", "id": "house_4x4", "x": 8, "y": 8, "rot": 0}],
		"player_spawn": [0.0, 0.1, 15.0],
	}
	var fg := GridMapBuilderScript.new()
	add_child(fg)
	fg.configure(fine_grid)
	fg.build()
	_check("细网格世界尺寸", fg.world_size().is_equal_approx(Vector2(40, 40)), str(fg.world_size()))
	_check("细网格固定结构不缩放", fg.fixed_nodes.has("fix_100")
		and (fg.fixed_nodes["fix_100"]["scale"] as Vector3).is_equal_approx(Vector3.ONE))
	_check("细网格地面铺满", fg.ground_cell_count == 16 * 16, "%d 格" % fg.ground_cell_count)
	fg.queue_free()
	await get_tree().process_frame


## 11. 编辑器接线：预览 → 应用 → 保存 → 加载，固定结构全程不动。
func _editor_wiring() -> void:
	var editor = load("res://dev/map_editor.gd").new()
	editor.skip_headless_quit = true
	editor._map_name = "__resize_editor__"
	add_child(editor)
	await get_tree().process_frame
	_check("新地图默认2.5米网格", is_equal_approx(editor._cell, 2.5),
		"%.1f m" % editor._cell)
	editor._selected_id = "house_8x8"
	editor._fixed_mode = true
	var fixed_fp: Vector2i = editor._placement_footprint()
	editor._place_fixed(Vector2i(3, 4), fixed_fp)
	_check("编辑器放置固定结构", editor._fixed.size() == 1,
		"占 %d×%d 格" % [fixed_fp.x, fixed_fp.y])
	_check("固定结构不随细网格缩水", fixed_fp.x * editor._cell >= 8.0,
		"%.1f m" % (fixed_fp.x * editor._cell))
	var before: Vector3 = editor._fixed[0]["node"].position
	editor._cols_input.value = 20
	editor._rows_input.value = 14
	editor._preview_resize()
	# 16×16 → 20×14：宽度 +4、长度 -2，交集 16×14，新增 56、删除 32。
	_check("预览给出新增/删除格数", int(editor._pending_preview.get("added", 0)) == 56
		and int(editor._pending_preview.get("removed", 0)) == 32,
		"+%d -%d" % [int(editor._pending_preview.get("added", -1)),
			int(editor._pending_preview.get("removed", -1))])
	_check("预览后应用可用", not editor._apply_button.disabled)
	editor._apply_resize()
	_check("应用后编辑器尺寸更新", editor._cols == 20 and editor._rows == 14,
		"%d×%d" % [editor._cols, editor._rows])
	_check("编辑器里固定结构没动", editor._fixed.size() == 1
		and (editor._fixed[0]["node"].position as Vector3).is_equal_approx(before),
		str(editor._fixed[0]["node"].position if editor._fixed.size() == 1 else Vector3.INF))
	# 缩到固定结构越界：预览必须拒绝，应用按钮置灰。
	editor._cols_input.value = 5
	editor._rows_input.value = 5
	editor._preview_resize()
	_check("编辑器拒绝危险缩图", editor._apply_button.disabled
		and editor._cols == 20 and editor._rows == 14)
	editor._cols_input.value = 20
	editor._rows_input.value = 14
	editor._preview_resize()
	editor._apply_resize()
	_check("编辑器保存", editor._save())
	var loaded := MapStoreScript.load_named("__resize_editor__")
	_check("编辑器存档含固定结构", (loaded.get("fixed", []) as Array).size() == 1
		and int(loaded.get("cols", 0)) == 20)
	_check("出生点随存档往返", MapPlanScript.spawn_of(loaded).is_equal_approx(
		MapPlanScript.spawn_of(editor._current_layout())))
	MapStoreScript.delete_named("__resize_editor__")
	editor.queue_free()
	await get_tree().process_frame


func _ray_ground(level: Node3D, cell_center: Vector3) -> bool:
	var space := level.get_world_3d().direct_space_state
	var query := PhysicsRayQueryParameters3D.create(
		cell_center + Vector3(0, 3.0, 0), cell_center - Vector3(0, 2.0, 0), 1)
	return not space.intersect_ray(query).is_empty()


## 10. 旧预设图：没有 origin/fixed/rules，世界尺寸与出生点必须和旧版一致。
func _legacy_check() -> void:
	var data := MapStoreScript.load_named("checkpoint")
	if data.is_empty():
		_check("旧预设图读取", false)
		return
	_check("旧图没有新字段", not MapPlanScript.has_origin(data)
		and (data.get("fixed", []) as Array).is_empty())
	_check("旧图格坐标公式不变",
		MapPlanScript.world_of_cell(data, 0, 0).is_equal_approx(Vector3(-30, 0, -30)),
		str(MapPlanScript.world_of_cell(data, 0, 0)))
	_check("旧图出生点不变", MapPlanScript.spawn_of(data).is_equal_approx(Vector3(0, 0.1, 28)))
	var grid = GridMapBuilderScript.new()
	add_child(grid)
	grid.configure(data)
	grid.build()
	_check("旧图尺寸不变", grid.world_size().is_equal_approx(Vector2(64, 64)), str(grid.world_size()))
	_check("旧图出生点落地不变", grid.player_spawn.is_equal_approx(Vector3(0, 0.1, 28)))
	var polys: int = grid.navigation_mesh.get_polygon_count() if grid.navigation_mesh != null else 0
	_check("旧图导航正常", polys > 0, "%d 面" % polys)
	_check("旧图掩体点保留", not grid.cover_points.is_empty(), "%d 点" % grid.cover_points.size())
	grid.queue_free()

extends LevelBuilder

## 自定义瓦片地图构建器：读取地图编辑器保存的 JSON 布局，铺地面、放瓦片、登记掩体/建筑、烘焙导航。
## 与 LevelBuilder 的随机废墟图并列，由 GameState.map_id == "custom" 选择。

const TileKitScript := preload("res://scripts/game/tile_kit.gd")
const TileDefsScript := preload("res://scripts/game/tile_defs.gd")
const BuildingKitScript := preload("res://scripts/game/building_kit.gd")

const DEFAULT_COLS := 16
const DEFAULT_ROWS := 16
const MAX_SIDE := 64

var layout: Dictionary = {}
var map_size_used := "custom"
var play_bounds := Rect2(-32, -32, 64, 64)
var pvp_spawns: Array[Vector3] = []

var _kit
var _cols := DEFAULT_COLS
var _rows := DEFAULT_ROWS
## 被瓦片/精细物件占住的格子（"gx,gy"）；敌人出生点必须避开，否则会生成到墙里。
var _blocked_cells := {}


## 注入布局数据；不传参数时 build() 会建一张 16×16 的沥青空地。
func configure(data: Dictionary) -> void:
	layout = data


func build() -> void:
	cover_points.clear()
	enemy_spawns.clear()
	furniture_obstacles.clear()
	buildings.clear()
	_street_blocked.clear()
	_box_bodies = 0
	_blocked_cells.clear()

	_cols = clampi(int(layout.get("cols", DEFAULT_COLS)), 4, MAX_SIDE) if not layout.is_empty() else DEFAULT_COLS
	_rows = clampi(int(layout.get("rows", DEFAULT_ROWS)), 4, MAX_SIDE) if not layout.is_empty() else DEFAULT_ROWS
	var cell := TileDefsScript.CELL
	var half_x := _cols * cell * 0.5
	var half_z := _rows * cell * 0.5
	play_bounds = Rect2(-half_x, -half_z, _cols * cell, _rows * cell)
	map_size_used = "custom"

	_kit = TileKitScript.new()
	# 一整块碰撞地面；顶面压到 -0.02，视觉地面片在 +0.02，避免共面闪烁。
	var ground_mat = _kit.mat_simple(Color(0.18, 0.18, 0.19), "asphalt", 0.18)
	_kit.add_box(self, Vector3(0, -0.14, 0), Vector3(_cols * cell, 0.24, _rows * cell), ground_mat)
	# 地图外围裙边：遮住地面断面，避免俯视时看到悬空边缘。
	var curb_h := 0.7
	var curb_t := 0.5
	var span_x := _cols * cell + curb_t * 2.0
	var span_z := _rows * cell + curb_t * 2.0
	for side in 4:
		var pos := Vector3.ZERO
		var size := Vector3.ZERO
		match side:
			0:
				pos = Vector3(0, curb_h * 0.5 - 0.02, -_rows * cell * 0.5 - curb_t * 0.5)
				size = Vector3(span_x, curb_h, curb_t)
			1:
				pos = Vector3(0, curb_h * 0.5 - 0.02, _rows * cell * 0.5 + curb_t * 0.5)
				size = Vector3(span_x, curb_h, curb_t)
			2:
				pos = Vector3(-_cols * cell * 0.5 - curb_t * 0.5, curb_h * 0.5 - 0.02, 0)
				size = Vector3(curb_t, curb_h, span_z)
			3:
				pos = Vector3(_cols * cell * 0.5 + curb_t * 0.5, curb_h * 0.5 - 0.02, 0)
				size = Vector3(curb_t, curb_h, span_z)
		_kit.add_box(self, pos, size, ground_mat)
	_add_boundary_walls(half_x, half_z)

	var tiles: Array = layout.get("tiles", [])
	# 布局里已有地面瓦片的格子不再铺默认沥青。
	var ground_cells := {}
	for entry in tiles:
		if String(entry.get("id", "")).begins_with("ground_"):
			ground_cells["%d,%d" % [int(entry.get("x", 0)), int(entry.get("y", 0))]] = true
	for gz in _rows:
		for gx in _cols:
			if ground_cells.has("%d,%d" % [gx, gz]):
				continue
			_kit.build(self, "ground_asphalt", _world(gx, gz), 0.0, true)

	for entry in tiles:
		_mark_blocked(entry)
		_place_entry(entry)
	for entry in layout.get("fine", []):
		_mark_fine_blocked(entry)
		_build_fine(entry)

	var building_kit = BuildingKitScript.new()
	for entry in layout.get("buildings", []):
		var bname := String(entry.get("name", ""))
		if bname.is_empty():
			continue
		var blayout := BuildingKitScript.load_building(bname)
		if blayout.is_empty():
			continue
		var gx := int(entry.get("x", 0))
		var gz := int(entry.get("y", 0))
		var rot := int(entry.get("rot", 0))
		var bp := _world(gx, gz)
		var bmeta = building_kit.build(self, blayout, bp, float(rot) * PI * 0.5)
		for p in bmeta.get("cover", []):
			if play_bounds.grow(2.0).has_point(Vector2(p.x, p.z)):
				cover_points.append({"pos": p, "block_center": bp, "height": 1.2})
		var b: Dictionary = bmeta.get("building", {})
		if not b.is_empty():
			buildings.append(b)

	player_spawn = _read_spawn(layout.get("player_spawn"), Vector3(0.0, 0.1, half_z - 2.0))
	_set_enemy_spawns(half_x, half_z)
	_set_pvp_spawns(half_x, half_z)
	# 瓦片地图的视觉件是一棵散树（每块墙/地面/窗都是独立 mesh），
	# 这里按材质合成，draw call 从 1.3 万降到千级；碰撞体不动。
	_merge_static_tree(self)
	_bake()


## 世界尺寸（米），供 AI 巡逻半径使用。
## 外围围墙：防止玩家跑出地图。混凝土 / 瓦楞铁皮 / 焦黑砖墙三种材质交替、
## 高度 3.6–4.6 m 错落，看起来像工地与营地围挡。
## 墙立在 play_bounds 之外，不占任何布局格子，不影响敌人出生点与导航。
func _add_boundary_walls(half_x: float, half_z: float) -> void:
	var mats := [
		_kit.mat_simple(Color(0.47, 0.46, 0.43), "concrete"),
		_kit.mat_corrugated(),
		_kit.mat_brick(),
	]
	var heights := [4.2, 3.6, 4.6]
	var segment := 8.0
	var thickness := 0.4
	# 墙面往外退 0.45 米、墙底再沉 0.4 米：
	# 边缘格房屋的外墙正好压在 play_bounds 上，墙贴边界会和房屋共面穿模；
	# 留一道进不去的缝（角色胶囊半径 0.4）就不卡人也不重合。
	var gap := 0.45
	var sink := 0.4
	var count_x := int(ceil(half_x * 2.0 / segment))
	var count_z := int(ceil(half_z * 2.0 / segment))
	# 段宽不整除时要居中，否则最后一段会探出地图角。
	var offset_x := (half_x * 2.0 - segment * count_x) * 0.5
	var offset_z := (half_z * 2.0 - segment * count_z) * 0.5
	for i in count_x:
		var x := -half_x + segment * (float(i) + 0.5) + offset_x
		for side in 2:
			var k := (i + side) % mats.size()
			var z := (half_z + gap + thickness * 0.5) * (1.0 if side == 0 else -1.0)
			_kit.add_box(self, Vector3(x, heights[k] * 0.5 - sink, z),
				Vector3(segment, heights[k] + sink, thickness), mats[k])
	for i in count_z:
		var z := -half_z + segment * (float(i) + 0.5) + offset_z
		for side in 2:
			var k := (i + side + 1) % mats.size()
			var x := (half_x + gap + thickness * 0.5) * (1.0 if side == 0 else -1.0)
			_kit.add_box(self, Vector3(x, heights[k] * 0.5 - sink, z),
				Vector3(thickness, heights[k] + sink, segment), mats[k])


func arena_extent() -> float:
	return maxf(float(_cols), float(_rows)) * TileDefsScript.CELL * 0.5


func world_size() -> Vector2:
	return Vector2(float(_cols) * TileDefsScript.CELL, float(_rows) * TileDefsScript.CELL)


## 格子坐标 → 世界坐标（格中心）。编辑器必须使用同一公式。
func world_of_cell(gx: int, gz: int) -> Vector3:
	return _world(gx, gz)


func _world(gx: int, gz: int) -> Vector3:
	var cell := TileDefsScript.CELL
	return Vector3(
		(float(gx) + 0.5) * cell - float(_cols) * cell * 0.5,
		0.0,
		(float(gz) + 0.5) * cell - float(_rows) * cell * 0.5)


## 多格瓦片锚点取占格区域中心，和编辑器保持一致。
func _world_span(gx: int, gz: int, fp: Vector2i) -> Vector3:
	var cell := TileDefsScript.CELL
	return Vector3(
		(float(gx) + float(fp.x) * 0.5) * cell - float(_cols) * cell * 0.5,
		0.0,
		(float(gz) + float(fp.y) * 0.5) * cell - float(_rows) * cell * 0.5)


func _place_entry(entry: Dictionary) -> void:
	var id := String(entry.get("id", ""))
	if not TileDefsScript.has_tile(id):
		return
	var gx := int(entry.get("x", 0))
	var gz := int(entry.get("y", 0))
	var rot_index := int(entry.get("rot", 0))
	var fp := TileDefsScript.footprint(id)
	if rot_index % 2 == 1:
		fp = Vector2i(fp.y, fp.x)
	var pos := _world_span(gx, gz, fp)
	var meta = _kit.build(self, id, pos, float(rot_index) * PI * 0.5)
	for p in meta.get("cover", []):
		if play_bounds.grow(2.0).has_point(Vector2(p.x, p.z)):
			cover_points.append({"pos": p, "block_center": pos, "height": 1.2})
	var b: Dictionary = meta.get("building", {})
	if not b.is_empty():
		buildings.append(b)


## 0.5 米精细物件：墙段或小物件，坐标是米而不是格。
func _build_fine(entry: Dictionary) -> void:
	var kind := String(entry.get("kind", "wall"))
	var x := float(entry.get("x", 0.0))
	var z := float(entry.get("z", 0.0))
	var rot := int(entry.get("rot", 0))
	var pos := Vector3(x, 0.0, z)
	if kind == "wall":
		var length := float(entry.get("len", 2.0))
		var h := float(entry.get("h", 3.5))
		var mode := "solid"
		if bool(entry.get("door", false)):
			mode = "door"
		elif bool(entry.get("window", false)):
			mode = "window"
		_kit.wall_run(self, pos, length, h, rot % 2 == 0,
			_fine_material(String(entry.get("mat", "concrete"))), mode,
			minf(1.8, length * 0.5))
	else:
		var id := String(entry.get("id", ""))
		if TileDefsScript.has_tile(id):
			_kit.build(self, id, pos, float(rot) * PI * 0.5)
	for p in _kit.cover_points(pos):
		if play_bounds.grow(2.0).has_point(Vector2(p.x, p.z)):
			cover_points.append({"pos": p, "block_center": pos, "height": 1.2})


func _fine_material(name: String) -> Material:
	match name:
		"brick":
			return _kit.mat_brick()
		"corrugated":
			return _kit.mat_corrugated()
		"wood":
			return _kit.mat_wood()
		_:
			return _kit.mat_simple(Color(0.52, 0.5, 0.46), "concrete")


func _read_spawn(value, fallback: Vector3) -> Vector3:
	if value is Array and (value as Array).size() >= 3:
		return Vector3(float(value[0]), float(value[1]), float(value[2]))
	return fallback


func _set_enemy_spawns(half_x: float, half_z: float) -> void:
	var candidates: Array[Vector3] = []
	for gz in range(1, _rows - 1, 2):
		for gx in range(1, _cols - 1, 2):
			# 被建筑/道具占住的格子不能刷敌人：旧版只算距离，敌人会卡在墙里。
			if _blocked_cells.has("%d,%d" % [gx, gz]):
				continue
			candidates.append(_world(gx, gz))
	candidates.sort_custom(func(a: Vector3, b: Vector3) -> bool:
		return a.distance_to(player_spawn) > b.distance_to(player_spawn))
	for p in candidates:
		if enemy_spawns.size() >= 12:
			break
		if p.distance_to(player_spawn) < 30.0:
			continue
		var ok := true
		for q in enemy_spawns:
			if q.distance_to(p) < 8.0:
				ok = false
				break
		if ok:
			enemy_spawns.append(p)
	# 小图兜底：四角各放一个，保证合作模式有敌人可打；被占住就跳过，宁可少不可卡。
	if enemy_spawns.is_empty():
		for sx in [-1.0, 1.0]:
			for sz in [-1.0, 1.0]:
				var corner := Vector3(sx * (half_x - 3.0), 0.1, sz * (half_z - 3.0))
				if not _blocked_at(corner):
					enemy_spawns.append(corner)


## 把一条布局项占住的格子标成禁刷区（地面不算）。
func _mark_blocked(entry: Dictionary) -> void:
	var id := String(entry.get("id", ""))
	if id.begins_with("ground_") or not TileDefsScript.has_tile(id):
		return
	var fp := TileDefsScript.footprint(id)
	if int(entry.get("rot", 0)) % 2 == 1:
		fp = Vector2i(fp.y, fp.x)
	var gx := int(entry.get("x", 0))
	var gz := int(entry.get("y", 0))
	for i in fp.x:
		for j in fp.y:
			_blocked_cells["%d,%d" % [gx + i, gz + j]] = true


## 精细物件按米坐标换算成格子：墙段沿长度方向逐格铺，其余按中心格。
func _mark_fine_blocked(entry: Dictionary) -> void:
	var x := float(entry.get("x", 0.0))
	var z := float(entry.get("z", 0.0))
	var cell := TileDefsScript.CELL
	if String(entry.get("kind", "")) != "wall":
		_mark_cell_at(x, z)
		return
	var length := float(entry.get("len", 2.0))
	var along_x := int(entry.get("rot", 0)) % 2 == 0
	var steps := maxi(1, int(ceil(length / cell)))
	for i in steps:
		var offset := -length * 0.5 + (float(i) + 0.5) * length / float(steps)
		if along_x:
			_mark_cell_at(x + offset, z)
		else:
			_mark_cell_at(x, z + offset)


func _mark_cell_at(x: float, z: float) -> void:
	var cell := TileDefsScript.CELL
	var gx := int(floor((x + float(_cols) * cell * 0.5) / cell))
	var gz := int(floor((z + float(_rows) * cell * 0.5) / cell))
	if gx >= 0 and gz >= 0 and gx < _cols and gz < _rows:
		_blocked_cells["%d,%d" % [gx, gz]] = true


## 世界坐标是否已被占住。
func _blocked_at(pos: Vector3) -> bool:
	var cell := TileDefsScript.CELL
	var gx := int(floor((pos.x + float(_cols) * cell * 0.5) / cell))
	var gz := int(floor((pos.z + float(_rows) * cell * 0.5) / cell))
	return _blocked_cells.has("%d,%d" % [gx, gz])


func _set_pvp_spawns(half_x: float, half_z: float) -> void:
	pvp_spawns.clear()
	# 两端各 3 个出生点，z 取地图内缘 6 米；但临城街区的边缘格经常整格盖楼，
	# 固定坐标会把玩家刷进墙里（复活瞬间卡住、能走不能转视角）。逐点找最近空地。
	for z: float in [half_z - 6.0, -half_z + 6.0]:
		for x: float in [-8.0, 0.0, 8.0]:
			pvp_spawns.append(_nearest_free_point(Vector3(x, 0.1, z), half_x, half_z))


## 找离 pos 最近、没被建筑/道具占据、且仍在地图内的落脚点。
## 只按格坐标螺旋搜索，不依赖导航（出生点要在建图阶段就能定下来）。
func _nearest_free_point(pos: Vector3, half_x: float, half_z: float) -> Vector3:
	var cell := TileDefsScript.CELL
	if not _blocked_at(pos):
		return pos
	for radius in range(1, 10):
		var best := Vector3.INF
		var best_d := INF
		for dx in range(-radius, radius + 1):
			for dz in range(-radius, radius + 1):
				if absi(dx) != radius and absi(dz) != radius:
					continue
				var cand_x := pos.x + float(dx) * cell
				var cand_z := pos.z + float(dz) * cell
				# 别把出生点挪出地图。
				if absf(cand_x) > half_x - 2.0 or absf(cand_z) > half_z - 2.0:
					continue
				var cand := Vector3(cand_x, 0.1, cand_z)
				if _blocked_at(cand):
					continue
				var d := cand.distance_squared_to(pos)
				if d < best_d:
					best_d = d
					best = cand
		if best != Vector3.INF:
			return best
	# 整片区域都被占（极端情况）：退回原坐标，至少不会把 6 个点全堆到同一处。
	return pos

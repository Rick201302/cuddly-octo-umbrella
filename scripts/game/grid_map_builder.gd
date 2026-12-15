extends LevelBuilder

## 自定义瓦片地图构建器：读取地图编辑器保存的 JSON 布局，铺地面、放瓦片、登记掩体/建筑、烘焙导航。
## 与 LevelBuilder 的随机废墟图并列，由 GameState.map_id == "custom" 选择。
##
## 尺寸系统见 MapPlan（scripts/game/map_plan.gd）：
##   - cell / cols / rows / origin 决定网格，地图大小以瓦片数量记录，不缩放场景；
##   - 有 origin 时格坐标锚定原点，改尺寸不会挪动任何已存在内容；
##   - 没有 origin 的旧布局按居中公式推 origin，结果与旧版逐点一致；
##   - fixed[] 固定结构永不缩放；普通瓦片在 cell ≠ 4 米时按比例适配网格；
##   - rules[] 是可扩展结构：地面 / 道路 / 围墙 / 仓库与停车区按当前尺寸现算。

const TileKitScript := preload("res://scripts/game/tile_kit.gd")
const TileDefsScript := preload("res://scripts/game/tile_defs.gd")
const BuildingKitScript := preload("res://scripts/game/building_kit.gd")
const MapPlanScript := preload("res://scripts/game/map_plan.gd")
## IND-04 的程序化模块房间；其他瓦片图没有 modules 字段，不会加载。
const Ind04ModulesScript := preload("res://scripts/maps/ind04_modules.gd")

const DEFAULT_COLS := 16
const DEFAULT_ROWS := 16
const MAX_SIDE := 64

var layout: Dictionary = {}
var map_size_used := "custom"
var play_bounds := Rect2(-32, -32, 64, 64)
var pvp_spawns: Array[Vector3] = []
## 建图时实际放置的固定结构：uid -> {"node", "pos", "size", "rot"}，自检用来验证没位移没缩放。
var fixed_nodes: Dictionary = {}
## 本次由扩展规则生成的瓦片数，自检用。
var rule_tile_count := 0
## 本次实际铺了地面的格子数（含默认补地），自检用来验证扩展区域有地面。
var ground_cell_count := 0

var _kit
var _cols := DEFAULT_COLS
var _rows := DEFAULT_ROWS
var _cell := TileDefsScript.CELL
var _origin := Vector3.ZERO
## 被瓦片/精细物件占住的格子（"gx,gy"）；敌人出生点必须避开，否则会生成到墙里。
var _blocked_cells := {}
## 地面已被覆盖的格子：手动地面瓦片 + 规则地面 + 固定地面。
var _ground_cells := {}
## 固定结构与非地面瓦片占住的格子，规则生成的模块要避开。
var _occupied_cells := {}


## 注入布局数据；不传参数时 build() 会建一张 16×16 的沥青空地。
func configure(data: Dictionary) -> void:
	layout = data


## 分帧建图：main 统一用 build_staged() 进对局，这里直接构建瓦片图。
## 以前没有这个方法，于是继承了 LevelBuilder 的都市程序化建图：布局被整张忽略，
## play_bounds / player_spawn 停在默认值（Rect2(-32,-32,64,64) / (0,0.1,137)），
## 玩家一出生就在边界外，开局立刻弹出「超出行动区域」。
func build_staged(on_step: Callable = Callable()) -> void:
	if on_step.is_valid():
		on_step.call(0.12, "正在建造战场")
	await get_tree().process_frame
	build()
	if on_step.is_valid():
		on_step.call(0.97, "战场就绪")
	await get_tree().process_frame


## 按 layout 重建整张地图：先清空上一张图留下的收集表，再依次铺地面与裙边、
## 处理固定结构/手动瓦片/扩展规则、模块化房间与建筑预制件，最后合批并烘导航。
## 会重置 cover_points、buildings、play_bounds 等对外结果，只在整图重建时调用。
func build() -> void:
	cover_points.clear()
	enemy_spawns.clear()
	furniture_obstacles.clear()
	buildings.clear()
	fixed_nodes.clear()
	rule_tile_count = 0
	ground_cell_count = 0
	_street_blocked.clear()
	_box_bodies = 0
	_blocked_cells.clear()
	_ground_cells.clear()
	_occupied_cells.clear()

	_cols = MapPlanScript.cols_of(layout) if not layout.is_empty() else DEFAULT_COLS
	_rows = MapPlanScript.rows_of(layout) if not layout.is_empty() else DEFAULT_ROWS
	_cell = MapPlanScript.cell_of(layout)
	_origin = MapPlanScript.origin_of(layout)
	var half_x := _cols * _cell * 0.5
	var half_z := _rows * _cell * 0.5
	play_bounds = Rect2(_origin.x, _origin.z, _cols * _cell, _rows * _cell)
	map_size_used = "custom"

	_kit = TileKitScript.new()
	# 一整块碰撞地面；顶面压到 -0.02，视觉地面片在 +0.02，避免共面闪烁。
	# 底色与瓦片里的沥青一致（0.75 × asphalt 贴图 0.267 ≈ 0.20 有效反照率），
	# 否则没有地面瓦片的格子会比邻居暗一档。
	var ground_mat = _kit.mat_simple(Color(0.75, 0.75, 0.77), "asphalt", 0.18, true)
	var center := _origin + Vector3(half_x, 0.0, half_z)
	_kit.add_box(self, Vector3(center.x, -0.14, center.z),
		Vector3(_cols * _cell, 0.24, _rows * _cell), ground_mat)
	# 地图外围裙边：遮住地面断面，避免俯视时看到悬空边缘。
	var curb_h := 0.7
	var curb_t := 0.5
	var span_x := _cols * _cell + curb_t * 2.0
	var span_z := _rows * _cell + curb_t * 2.0
	for side in 4:
		var pos := Vector3.ZERO
		var size := Vector3.ZERO
		match side:
			0:
				pos = Vector3(center.x, curb_h * 0.5 - 0.02, _origin.z - curb_t * 0.5)
				size = Vector3(span_x, curb_h, curb_t)
			1:
				pos = Vector3(center.x, curb_h * 0.5 - 0.02, _origin.z + _rows * _cell + curb_t * 0.5)
				size = Vector3(span_x, curb_h, curb_t)
			2:
				pos = Vector3(_origin.x - curb_t * 0.5, curb_h * 0.5 - 0.02, center.z)
				size = Vector3(curb_t, curb_h, span_z)
			3:
				pos = Vector3(_origin.x + _cols * _cell + curb_t * 0.5, curb_h * 0.5 - 0.02, center.z)
				size = Vector3(curb_t, curb_h, span_z)
		_kit.add_box(self, pos, size, ground_mat)
	_add_boundary_walls(play_bounds)

	# ---- 收集三类内容：固定结构 / 手动瓦片 / 扩展规则 ----
	var fixed: Array = layout.get("fixed", [])
	var tiles: Array = layout.get("tiles", [])
	var rules: Array = MapPlanScript.expand_tiles(layout)
	for entry in fixed:
		_claim_cells(entry, true)
	for entry in tiles:
		_claim_cells(entry, false)
	for entry in rules:
		_claim_ground(entry)

	# 默认地面：凡是没有任何地面覆盖的格子都补齐，扩图后的新区域由此自动长地面。
	var ground_id := MapPlanScript.ground_id(layout)
	for gz in _rows:
		for gx in _cols:
			if _ground_cells.has("%d,%d" % [gx, gz]):
				continue
			_kit.build(self, ground_id, _world(gx, gz), 0.0, true)
			ground_cell_count += 1

	# 建筑占格表：房屋朝向纠正（正面撞墙就转方向）要靠它判断哪一格被占了。
	_building_cells.clear()
	for i in tiles.size():
		var tent: Dictionary = tiles[i]
		var tid := String(tent.get("id", ""))
		if not TileDefsScript.is_building(tid):
			continue
		for c: Vector2i in _footprint_cells(tid, int(tent.get("x", 0)),
				int(tent.get("y", 0)), int(tent.get("rot", 0))):
			_building_cells["%d,%d" % [c.x, c.y]] = i
	for fentry: Dictionary in fixed:
		var fid := String(fentry.get("id", ""))
		if not TileDefsScript.is_building(fid):
			continue
		for c: Vector2i in _footprint_cells(fid, int(fentry.get("x", 0)),
				int(fentry.get("y", 0)), int(fentry.get("rot", 0))):
			_building_cells["%d,%d" % [c.x, c.y]] = -1

	# 固定结构先放：它们不参与尺寸适配，世界尺寸恒定。
	for entry in fixed:
		_place_fixed(entry)
	for i in tiles.size():
		var entry: Dictionary = tiles[i]
		_mark_blocked(entry)
		_place_entry(entry, i)
	# 规则模块只落在还没被占的格子上，绝不覆盖固定结构或手动摆放。
	for entry in rules:
		var key := "%d,%d" % [int(entry.get("x", 0)), int(entry.get("y", 0))]
		if _occupied_cells.has(key):
			continue
		if String(entry.get("id", "")).begins_with("ground_") and _ground_placed(key):
			continue
		_mark_blocked(entry)
		_place_entry(entry)
		rule_tile_count += 1

	for entry in layout.get("fine", []):
		_mark_fine_blocked(entry)
		_build_fine(entry)

	# 模块化房间：外壳、隔墙、楼梯、陈设都在这里进场，之后统一合批与烘导航。
	# 放在固定结构/瓦片之后，避免模块被当成普通瓦片重复占格。
	var modules: Array = layout.get("modules", [])
	if not modules.is_empty():
		var module_kit = Ind04ModulesScript.new()
		module_kit.name = "Modules"
		add_child(module_kit)
		module_kit.build_all(self, modules, _cell, _origin)
		for m: Dictionary in modules:
			if String(m.get("kind", "")) == "point_lamp":
				continue
			var rc := Rect2i(int(m.get("x", 0)), int(m.get("y", 0)),
				maxi(1, int(m.get("w", 1))), maxi(1, int(m.get("d", 1))))
			for i in rc.size.x:
				for j in rc.size.y:
					_blocked_cells["%d,%d" % [rc.position.x + i,
						rc.position.y + j]] = true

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
		_append_cover(bmeta, bp)
		var b: Dictionary = bmeta.get("building", {})
		if not b.is_empty():
			buildings.append(b)

	_apply_ai_cover_points()
	player_spawn = MapPlanScript.spawn_of(layout)
	_set_enemy_spawns()
	_apply_enemy_spawn_points()
	_set_pvp_spawns()
	# 瓦片地图的视觉件是一棵散树（每块墙/地面/窗都是独立 mesh），
	# 这里按材质合成，draw call 从 1.3 万降到千级；碰撞体不动。
	# 截图/剖视工具可设 debug_no_merge，保留独立节点便于按高度隐藏。
	if not bool(layout.get("debug_no_merge", false)):
		_merge_static_tree(self)
	_bake()


## 世界尺寸（米），供 AI 巡逻半径使用。
## 外围围墙：防止玩家跑出地图。混凝土 / 瓦楞铁皮 / 焦黑砖墙三种材质交替、
## 高度 3.6–4.6 m 错落，看起来像工地与营地围挡。
## 墙立在 play_bounds 之外，不占任何布局格子，不影响敌人出生点与导航。
func _add_boundary_walls(bounds: Rect2) -> void:
	# 布局可以自带一圈围栏（例如废弃工厂用纯铁丝网），这时就别再加混凝土/铁皮围挡。
	if layout.get("boundary_walls", true) == false:
		return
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
	var min_x := bounds.position.x
	var min_z := bounds.position.y
	var max_x := bounds.end.x
	var max_z := bounds.end.y
	var count_x := int(ceil(bounds.size.x / segment))
	var count_z := int(ceil(bounds.size.y / segment))
	# 段宽不整除时要居中，否则最后一段会探出地图角。
	var offset_x := (bounds.size.x - segment * count_x) * 0.5
	var offset_z := (bounds.size.y - segment * count_z) * 0.5
	for i in count_x:
		var x := min_x + segment * (float(i) + 0.5) + offset_x
		for side in 2:
			var k := (i + side) % mats.size()
			var z := (max_z if side == 0 else min_z) + (gap + thickness * 0.5) * (1.0 if side == 0 else -1.0)
			_kit.add_box(self, Vector3(x, heights[k] * 0.5 - sink, z),
				Vector3(segment, heights[k] + sink, thickness), mats[k])
	for i in count_z:
		var z := min_z + segment * (float(i) + 0.5) + offset_z
		for side in 2:
			var k := (i + side + 1) % mats.size()
			var x := (max_x if side == 0 else min_x) + (gap + thickness * 0.5) * (1.0 if side == 0 else -1.0)
			_kit.add_box(self, Vector3(x, heights[k] * 0.5 - sink, z),
				Vector3(thickness, heights[k] + sink, segment), mats[k])


func arena_extent() -> float:
	return maxf(float(_cols), float(_rows)) * _cell * 0.5


func world_size() -> Vector2:
	return Vector2(float(_cols) * _cell, float(_rows) * _cell)


## 格子坐标 → 世界坐标（格中心）。编辑器必须使用同一公式（MapPlan）。
func world_of_cell(gx: int, gz: int) -> Vector3:
	return _world(gx, gz)


func _world(gx: int, gz: int) -> Vector3:
	return _origin + Vector3((float(gx) + 0.5) * _cell, 0.0, (float(gz) + 0.5) * _cell)


## 多格瓦片锚点取占格区域中心，和编辑器保持一致。
func _world_span(gx: int, gz: int, fp: Vector2i) -> Vector3:
	return _origin + Vector3((float(gx) + float(fp.x) * 0.5) * _cell, 0.0,
		(float(gz) + float(fp.y) * 0.5) * _cell)


## 普通瓦片与规则模块：cell 不是原生 4 米时按比例适配网格。
func _place_entry(entry: Dictionary, owner := -1) -> void:
	var id := String(entry.get("id", ""))
	if not TileDefsScript.has_tile(id):
		return
	if id.begins_with("ground_"):
		ground_cell_count += 1
	var gx := int(entry.get("x", 0))
	var gz := int(entry.get("y", 0))
	var rot_index := int(entry.get("rot", 0))
	rot_index = _fix_front_rotation(id, gx, gz, rot_index, owner)
	var fp := TileDefsScript.footprint(id)
	if rot_index % 2 == 1:
		fp = Vector2i(fp.y, fp.x)
	var pos := _world_span(gx, gz, fp)
	var meta = _kit.build(self, id, pos, float(rot_index) * PI * 0.5)
	_fit_to_cell(meta, pos)
	_append_cover(meta, pos, id)
	var b: Dictionary = meta.get("building", {})
	if not b.is_empty():
		buildings.append(b)


## 房屋占格表："gx,gz" → 占它的建筑编号（-1 表示固定结构）。
## 朝向纠正时要知道哪一格被别的房子占了。
var _building_cells: Dictionary = {}


## 一块建筑瓦片占的格（按 rot 摆好之后）。
func _footprint_cells(id: String, gx: int, gz: int, rot: int) -> Array:
	var fp := TileDefsScript.footprint(id)
	if rot % 2 == 1:
		fp = Vector2i(fp.y, fp.x)
	var out: Array = []
	for i in fp.x:
		for j in fp.y:
			out.append(Vector2i(gx + i, gz + j))
	return out


## 房子的正面（局部 +Z 那一侧：门脸、橱窗、雨棚都朝这里）。
func _front_cells(id: String, gx: int, gz: int, rot: int) -> Array:
	var fp := TileDefsScript.footprint(id)
	if rot % 2 == 1:
		fp = Vector2i(fp.y, fp.x)
	var out: Array = []
	match rot % 4:
		0:
			for i in fp.x:
				out.append(Vector2i(gx + i, gz + fp.y))
		1:
			for i in fp.y:
				out.append(Vector2i(gx + fp.x, gz + i))
		2:
			for i in fp.x:
				out.append(Vector2i(gx + i, gz - 1))
		_:
			for i in fp.y:
				out.append(Vector2i(gx - 1, gz + i))
	return out


## 正面朝着别的房子时，把房子转个方向让门脸朝街。
##
## 不纠正的后果有两样：门脸对着墙（不现实），雨棚店的雨棚会直接插进隔壁房子
## （卡模型）。所以建图时按"正面要空着"来纠正朝向。
##
## 只在转完之后仍然成立时才转：新占的格不能和别的建筑抢，正面那一格要空。
## 都不满足就保持原样——宁可门脸对着墙，也不要两栋楼叠在一起。
func _fix_front_rotation(id: String, gx: int, gz: int, rot: int, owner: int) -> int:
	if not TileDefsScript.is_building(id) or owner < 0:
		return rot
	var blocked := false
	for c: Vector2i in _front_cells(id, gx, gz, rot):
		if _building_cells.has("%d,%d" % [c.x, c.y]):
			blocked = true
			break
	if not blocked:
		return rot
	for step in [2, 1, 3]:
		var nr := (rot + int(step)) % 4
		var front_ok := true
		for c: Vector2i in _front_cells(id, gx, gz, nr):
			if _building_cells.has("%d,%d" % [c.x, c.y]):
				front_ok = false
				break
		if not front_ok:
			continue
		var cells_ok := true
		for c: Vector2i in _footprint_cells(id, gx, gz, nr):
			var key := "%d,%d" % [c.x, c.y]
			if _building_cells.has(key) and int(_building_cells[key]) != owner:
				cells_ok = false
				break
		if cells_ok:
			return nr
	return rot


## 把瓦片视觉适配到当前网格；掩体点跟着缩放，建筑元数据同步。
func _fit_to_cell(meta: Dictionary, pos: Vector3) -> void:
	var ratio := _cell / TileDefsScript.CELL
	if is_equal_approx(ratio, 1.0):
		return
	var node = meta.get("node", null)
	if node != null:
		node.scale = Vector3.ONE * ratio
	# 站位跟着瓦片缩放，但离依托面的距离不缩：2.5 米网格上 0.9 米的站位会贴到
	# 0.56 米，敌人胶囊（半径 0.42）就站不进去了。依托点按面缩放。
	var stand := TileDefsScript.COVER_STANDOFF
	var blocks: Array = meta.get("cover_blocks", [])
	var scaled: Array = []
	var scaled_blocks: Array = []
	var pts: Array = meta.get("cover", [])
	for i in pts.size():
		var p: Vector3 = pts[i]
		var face: Vector3 = blocks[i] if i < blocks.size() else p
		var out_dir := p - face
		var fix := Vector3.ZERO
		if out_dir.length() > 0.01:
			fix = out_dir.normalized() * stand * (1.0 - ratio)
		scaled.append(pos + (p - pos) * ratio + fix)
		scaled_blocks.append(pos + (face - pos) * ratio)
	meta["cover"] = scaled
	meta["cover_blocks"] = scaled_blocks
	var b: Dictionary = meta.get("building", {})
	if not b.is_empty():
		b["center"] = pos + (b.get("center", pos) - pos) * ratio
		b["size"] = b.get("size", Vector2.ONE) * ratio


## 固定结构：唯一 uid + 格坐标 + 占格 w/d + 固定旋转 + 场景资源。
## 永不缩放（即使网格是 2.5 米），改尺寸时世界坐标由 MapPlan 保证不变。
func _place_fixed(entry: Dictionary) -> void:
	var uid := MapPlanScript.fixed_uid(entry)
	var gx := int(entry.get("x", 0))
	var gz := int(entry.get("y", 0))
	var rot := int(entry.get("rot", 0))
	var fp := MapPlanScript.footprint_of(entry)
	var pos := _world_span(gx, gz, fp)
	var scene_path := String(entry.get("scene", ""))
	var building_name := String(entry.get("building", ""))
	var id := String(entry.get("id", ""))
	var node: Node3D = null
	if scene_path != "" and ResourceLoader.exists(scene_path):
		var packed = load(scene_path)
		if packed is PackedScene:
			node = (packed as PackedScene).instantiate()
			node.position = pos
			node.rotation.y = float(rot) * PI * 0.5
			add_child(node)
	elif building_name != "":
		var blayout := BuildingKitScript.load_building(building_name)
		if blayout.is_empty():
			return
		var bmeta = BuildingKitScript.new().build(self, blayout, _world(gx, gz), float(rot) * PI * 0.5)
		node = bmeta.get("node", null)
		_append_cover(bmeta, pos)
		var b: Dictionary = bmeta.get("building", {})
		if not b.is_empty():
			buildings.append(b)
	elif id != "" and TileDefsScript.has_tile(id):
		var meta = _kit.build(self, id, pos, float(rot) * PI * 0.5)
		node = meta.get("node", null)
		_append_cover(meta, pos)
		var b: Dictionary = meta.get("building", {})
		if not b.is_empty():
			buildings.append(b)
	if node == null:
		return
	# 固定结构显式不缩放，哪怕网格尺寸与瓦片原生尺寸不同。
	node.scale = Vector3.ONE
	fixed_nodes[uid] = {
		"node": node, "pos": node.position, "scale": node.scale,
		"size": Vector2(fp.x, fp.y) * _cell, "rot": rot,
	}
	_mark_blocked(entry)


## 登记占位：fixed=true 连地面也算占用（规则模块不许覆盖固定地面）。
func _claim_cells(entry: Dictionary, fixed: bool) -> void:
	var id := String(entry.get("id", ""))
	var is_ground := id.begins_with("ground_")
	var rc := MapPlanScript.rect_of(entry)
	for i in rc.size.x:
		for j in rc.size.y:
			var key := "%d,%d" % [rc.position.x + i, rc.position.y + j]
			if is_ground:
				_ground_cells[key] = true
				if fixed:
					_occupied_cells[key] = true
			else:
				_occupied_cells[key] = true


func _claim_ground(entry: Dictionary) -> void:
	var id := String(entry.get("id", ""))
	if not id.begins_with("ground_"):
		return
	var rc := MapPlanScript.rect_of(entry)
	for i in rc.size.x:
		for j in rc.size.y:
			_ground_cells["%d,%d" % [rc.position.x + i, rc.position.y + j]] = true


## 该格地面是否已经由手动瓦片/固定结构铺过（规则地面不重复铺）。
func _ground_placed(key: String) -> bool:
	for entry in layout.get("tiles", []):
		if not String(entry.get("id", "")).begins_with("ground_"):
			continue
		if int(entry.get("x", 0)) == int(key.get_slice(",", 0)) \
				and int(entry.get("y", 0)) == int(key.get_slice(",", 1)):
			return true
	return false


## 0.5 米精细物件：墙段或小物件，坐标是米而不是格。
func _build_fine(entry: Dictionary) -> void:
	var kind := String(entry.get("kind", "wall"))
	var x := float(entry.get("x", 0.0))
	var z := float(entry.get("z", 0.0))
	var rot := int(entry.get("rot", 0))
	var pos := Vector3(x, 0.0, z)
	if kind == "marking":
		# 路面标线：纯视觉贴花，贴在地面瓦片顶面（+0.02）之上，不占格、不进导航。
		var length := float(entry.get("len", 2.0))
		var style := String(entry.get("style", "dash"))
		var w := float(entry.get("w", 0.15))
		var col := Color(0.74, 0.58, 0.16) if style == "yellow" else Color(0.78, 0.76, 0.68)
		var along_x := rot % 2 == 0
		var yaw := 0.0 if along_x else PI * 0.5
		var top := 0.02
		if style == "solid" or style == "yellow":
			_kit.ground_patch(self, Vector3(x, top, z), Vector2(length, w), col, yaw)
		else:
			var dash := 2.0
			var gap := 2.0
			var n := int(floor(length / (dash + gap)))
			var used := float(n) * (dash + gap) - gap
			for i in n:
				var off := -used * 0.5 + dash * 0.5 + float(i) * (dash + gap)
				var c := Vector3(x + off, top, z) if along_x else Vector3(x, top, z + off)
				_kit.ground_patch(self, c, Vector2(dash, w), col, yaw)
	elif kind == "wall":
		var length := float(entry.get("len", 2.0))
		var h := float(entry.get("h", 3.5))
		var mode := "solid"
		if bool(entry.get("door", false)):
			mode = "door"
		elif bool(entry.get("window", false)):
			mode = "window"
		var along_x := rot % 2 == 0
		_kit.wall_run(self, pos, length, h, along_x,
			_fine_material(String(entry.get("mat", "concrete"))), mode,
			minf(1.8, length * 0.5))
		# 细墙段的掩体点贴在墙的两个大面外侧；门洞墙不给点。
		for pr: Dictionary in _kit.wall_cover_points(pos, length, along_x, mode):
			var cp: Vector3 = pr["pos"]
			if play_bounds.grow(2.0).has_point(Vector2(cp.x, cp.z)):
				cover_points.append({"pos": cp, "block_center": pr["block"],
					"height": h, "src": "fine_wall"})
	else:
		var id := String(entry.get("id", ""))
		if TileDefsScript.has_tile(id):
			var meta = _kit.build(self, id, pos, float(rot) * PI * 0.5)
			_append_cover(meta, pos)


## 把一块瓦片/模块自带的掩体点登记进关卡：站位 + 正对着的依托点 + 依托物高度。
## 依托点缺省退回瓦片中心（BuildingKit 那类只给站位的旧来源）。
func _append_cover(meta: Dictionary, fallback_block: Vector3, src := "") -> void:
	var pts: Array = meta.get("cover", [])
	if pts.is_empty():
		return
	var blocks: Array = meta.get("cover_blocks", [])
	var height := float(meta.get("cover_height", 1.2))
	var source := String(meta.get("cover_src", src))
	for i in pts.size():
		var p: Vector3 = pts[i]
		if not play_bounds.grow(2.0).has_point(Vector2(p.x, p.z)):
			continue
		var block: Vector3 = blocks[i] if i < blocks.size() else fallback_block
		cover_points.append({"pos": p, "block_center": block, "height": height, "src": source})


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


## 作者标注的 AI 掩体点：固定场景（厂房压机、货架、卡车、办公家具）不会自动进
## cover_points，用布局 cover_points 明确给 AI 一个「站位 + 依托物」。
## 元素格式：{"pos": [x,y,z], "block": [x,y,z], "height": 1.2}。
func _apply_ai_cover_points() -> void:
	for raw in layout.get("cover_points", []):
		if not raw is Dictionary:
			continue
		var entry: Dictionary = raw
		var pv = entry.get("pos", null)
		if not pv is Array or (pv as Array).size() < 3:
			continue
		var pos := Vector3(float(pv[0]), float(pv[1]), float(pv[2]))
		if not play_bounds.grow(2.0).has_point(Vector2(pos.x, pos.z)):
			continue
		var bv = entry.get("block", pv)
		var block := pos
		if bv is Array and (bv as Array).size() >= 3:
			block = Vector3(float(bv[0]), float(bv[1]), float(bv[2]))
		cover_points.append({
			"pos": pos, "block_center": block,
			"height": float(entry.get("height", 1.2)),
		})


## 敌人出生点：按「扇区 × 距离带」分层采样，不再全堆在离玩家最远的那一端。
## 旧版按"离玩家最远"排序取 12 个，结果 12 个点全挤在地图另一头的角落里：
## 玩家要走完半张图才遇到第一波敌人，敌人之间也抱成一团。
## 现在：数量按面积算（12~24），远/中/近三个距离带各按扇区轮流取点，
## 至少离玩家 30 米、彼此至少 8 米；最后按离玩家由远到近排序——
## Squad 按顺序取点，前几个永远在最远处，后面的补在中近距离。
func _set_enemy_spawns() -> void:
	var area := play_bounds.size.x * play_bounds.size.y
	var wanted := clampi(int(round(area / 1200.0)), 12, 24)
	var ps := player_spawn
	var cells: Array[Vector3] = []
	for gz in _rows:
		for gx in _cols:
			# 被建筑/道具占住的格子不能刷敌人：旧版只算距离，敌人会卡在墙里。
			if _blocked_cells.has("%d,%d" % [gx, gz]):
				continue
			cells.append(_world(gx, gz))
	if cells.is_empty():
		return
	var radius := 0.0
	for c in cells:
		radius = maxf(radius, c.distance_to(ps))
	var gap := clampf(sqrt(area / float(wanted)) * 0.5, 8.0, 16.0)
	var sectors := 6
	# 距离带：[下限, 上限)，按最远可达距离的比例切；近带再叠加 30 米硬下限。
	var bands := [[0.7, 1.01], [0.4, 0.7], [0.0, 0.4]]
	var quotas := [ceili(wanted * 0.5), ceili(wanted * 0.35), wanted]
	var chosen: Array[Vector3] = []
	for b in bands.size():
		var lo := maxf(float(bands[b][0]) * radius, 30.0)
		var hi := float(bands[b][1]) * radius
		if hi <= lo:
			continue
		var buckets: Array = []
		for _s in sectors:
			buckets.append([])
		for c in cells:
			var d := c.distance_to(ps)
			if d < lo or d >= hi:
				continue
			var ang := atan2(c.x - ps.x, c.z - ps.z)
			var s := clampi(int(floor((ang + PI) / TAU * float(sectors))), 0, sectors - 1)
			(buckets[s] as Array).append(c)
		for bucket: Array in buckets:
			bucket.sort_custom(func(a: Vector3, b2: Vector3) -> bool:
				return a.distance_to(ps) > b2.distance_to(ps))
		# 扇区轮流取"这一带里最远的可用点"，取满这一带的配额为止。
		var got := 0
		# 近带的配额是"补齐到 wanted"，不是再要 wanted 个。
		var limit := mini(int(quotas[b]), wanted - chosen.size())
		var progress := true
		while got < limit and progress:
			progress = false
			for bucket: Array in buckets:
				if got >= limit:
					break
				while not bucket.is_empty():
					var c: Vector3 = bucket.pop_front()
					if _spawn_far_enough(c, chosen, gap):
						chosen.append(c)
						got += 1
						progress = true
						break
	# 配额没凑满（近带被 30 米下限掏空、小图等）：把间距放宽到 6 米再补一轮。
	if chosen.size() < wanted:
		var rest: Array[Vector3] = []
		for c in cells:
			if c.distance_to(ps) >= 30.0:
				rest.append(c)
		rest.sort_custom(func(a: Vector3, b2: Vector3) -> bool:
			return a.distance_to(ps) > b2.distance_to(ps))
		for c in rest:
			if chosen.size() >= wanted:
				break
			if _spawn_far_enough(c, chosen, 6.0):
				chosen.append(c)
	# 小图兜底：四角各放一个，保证合作模式有敌人可打；被占住就跳过，宁可少不可卡。
	if chosen.is_empty():
		for sx in [0.0, 1.0]:
			for sz in [0.0, 1.0]:
				var corner := Vector3(
					lerpf(play_bounds.position.x + 3.0, play_bounds.end.x - 3.0, sx),
					0.1,
					lerpf(play_bounds.position.y + 3.0, play_bounds.end.y - 3.0, sz))
				if not _blocked_at(corner):
					chosen.append(corner)
	chosen.sort_custom(func(a: Vector3, b2: Vector3) -> bool:
		return a.distance_to(ps) > b2.distance_to(ps))
	enemy_spawns = chosen


func _spawn_far_enough(p: Vector3, chosen: Array[Vector3], gap: float) -> bool:
	for q in chosen:
		if q.distance_to(p) < gap:
			return false
	return true


## 作者指定出生点：写在布局 enemy_spawn_points 里的世界坐标优先。
## 室内地图的整栋固定场景会占满格子，自动算法无法在屋内选点，必须由地图显式给出。
func _apply_enemy_spawn_points() -> void:
	var custom: Array = layout.get("enemy_spawn_points", [])
	if custom.is_empty():
		return
	var points: Array[Vector3] = []
	for raw in custom:
		var p := Vector3.INF
		if raw is Array and (raw as Array).size() >= 3:
			p = Vector3(float(raw[0]), float(raw[1]), float(raw[2]))
		elif raw is Dictionary:
			p = Vector3(float(raw.get("x", 0.0)), float(raw.get("y", 0.1)),
				float(raw.get("z", 0.0)))
		if p == Vector3.INF or not play_bounds.grow(1.0).has_point(Vector2(p.x, p.z)):
			continue
		points.append(p)
	if points.is_empty():
		return
	enemy_spawns.clear()
	for p in points:
		enemy_spawns.append(p)


## 把一条布局项占住的格子标成禁刷区（地面不算）。
func _mark_blocked(entry: Dictionary) -> void:
	var id := String(entry.get("id", ""))
	if id.begins_with("ground_"):
		return
	var rc := MapPlanScript.rect_of(entry)
	for i in rc.size.x:
		for j in rc.size.y:
			_blocked_cells["%d,%d" % [rc.position.x + i, rc.position.y + j]] = true


## 精细物件按米坐标换算成格子：墙段沿长度方向逐格铺，其余按中心格。
func _mark_fine_blocked(entry: Dictionary) -> void:
	var x := float(entry.get("x", 0.0))
	var z := float(entry.get("z", 0.0))
	var kind := String(entry.get("kind", ""))
	if kind == "marking":
		return  # 路面标线不占格：不能把出生点/掩体的刷点抹掉
	if kind != "wall":
		_mark_cell_at(x, z)
		return
	var length := float(entry.get("len", 2.0))
	var along_x := int(entry.get("rot", 0)) % 2 == 0
	var steps := maxi(1, int(ceil(length / _cell)))
	for i in steps:
		var offset := -length * 0.5 + (float(i) + 0.5) * length / float(steps)
		if along_x:
			_mark_cell_at(x + offset, z)
		else:
			_mark_cell_at(x, z + offset)


func _mark_cell_at(x: float, z: float) -> void:
	var gx := int(floor((x - _origin.x) / _cell))
	var gz := int(floor((z - _origin.z) / _cell))
	if gx >= 0 and gz >= 0 and gx < _cols and gz < _rows:
		_blocked_cells["%d,%d" % [gx, gz]] = true


## 世界坐标是否已被占住。
func _blocked_at(pos: Vector3) -> bool:
	var gx := int(floor((pos.x - _origin.x) / _cell))
	var gz := int(floor((pos.z - _origin.z) / _cell))
	return _blocked_cells.has("%d,%d" % [gx, gz])


func _set_pvp_spawns() -> void:
	pvp_spawns.clear()
	# 两端各 3 个出生点，z 取地图内缘 6 米；但临城街区的边缘格经常整格盖楼，
	# 固定坐标会把玩家刷进墙里（复活瞬间卡住、能走不能转视角）。逐点找最近空地。
	var center_x := play_bounds.get_center().x
	for z: float in [play_bounds.end.y - 6.0, play_bounds.position.y + 6.0]:
		for x: float in [center_x - 8.0, center_x, center_x + 8.0]:
			pvp_spawns.append(_nearest_free_point(Vector3(x, 0.1, z)))


## 找离 pos 最近、没被建筑/道具占据、且仍在地图内的落脚点。
## 只按格坐标螺旋搜索，不依赖导航（出生点要在建图阶段就能定下来）。
func _nearest_free_point(pos: Vector3) -> Vector3:
	if not _blocked_at(pos):
		return pos
	for radius in range(1, 10):
		var best := Vector3.INF
		var best_d := INF
		for dx in range(-radius, radius + 1):
			for dz in range(-radius, radius + 1):
				if absi(dx) != radius and absi(dz) != radius:
					continue
				var cand_x := pos.x + float(dx) * _cell
				var cand_z := pos.z + float(dz) * _cell
				# 别把出生点挪出地图。
				if cand_x < play_bounds.position.x + 2.0 or cand_x > play_bounds.end.x - 2.0 \
						or cand_z < play_bounds.position.y + 2.0 or cand_z > play_bounds.end.y - 2.0:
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

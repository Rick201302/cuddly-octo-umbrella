class_name RuinedCityBuilder
extends "res://scripts/game/level_builder.gd"

## 正式关卡：硬核废墟街区。只重写 build() 和必要的 helper，
## 楼体、室内楼梯、材质与导航烘焙全部复用 LevelBuilder，避免两套生成逻辑走样。
## 现在是 130×180 米的随机城区：主街 + 横街把地图切成四个象限，每个象限
## 再按 3 列 × 2~3 行的街区格铺楼，建筑从格子里随机收缩出退界和间距。

# 地图尺寸由部署台“地图大小”决定，运行时在 build() 开头重算。
var PLAY_HALF_X := 65.0
var PLAY_HALF_Z := 90.0
const STREET_HALF := 7.0
const CROSS_HALF := 6.0
const WALK_W := 2.5
const WALK_H := 0.24
# 38° 低于导航 45° 上限；坡道水平投影按楼高自动算，最高的公寓也放得进外圈。
const ROOF_PITCH := 0.663225
const ROOF_RAMP_W := 2.0
const ROOF_PLATFORM_LEN := 1.5
const PARAPET_H := 0.5
const PARAPET_T := 0.3

# 建筑数量与尺寸。实际每局按地图大小在对应区间随机，单边 13~21 米随机。
# 街区从 3 列缩到 2 列，格子更宽，房子才能真的变大；巷道仍是 4~6 米。
var BUILDING_COUNT_MIN := 26
var BUILDING_COUNT_MAX := 32
const BUILDING_MIN := 12.0
const BUILDING_MAX := 21.0
# 四个象限的建筑可用范围：离主街/横街沥青边至少 4 米，给临街退界留出余量。
var CITY_X_MIN := 11.0
var CITY_X_MAX := 64.0
var CITY_Z_MIN := 10.0
var CITY_Z_MAX := 89.0
# 巷道/街道之间的随机净距；建筑不会压进这几米的缝里。
const CELL_GUTTER_MIN := 3.4
const CELL_GUTTER_MAX := 5.4

# 南端合作出生点 + 南端三个 PVP 出生点、北端三个 PVP 出生点的清空区。
var SPAWN_CLEAR_SOUTH := Rect2(-16.0, 72.0, 32.0, 18.0)
var SPAWN_CLEAR_NORTH := Rect2(-16.0, -90.0, 32.0, 18.0)
var map_size_used := "medium"
var _tree_count := 560
var _enemy_spawn_min := 30
var _enemy_spawn_max := 40

## 越界守卫和小地图都读这里；x ±65 / z ±90 是可行动区，不是整个可见地形。
var play_bounds := Rect2(-65.0, -90.0, 130.0, 180.0)

## PVP 出生点数据：南端 z≈62、北端 z≈-62 各三个，x=-8/0/8。
## 单机合作模式不用；由 main 在 PVP 模式里消耗。
var pvp_spawns: Array[Vector3] = []

# 街道道具/坡道走廊的占地。敌人出生点、随机道具和后续坡道都要避开。
var _prop_blocked: Array[Rect2] = []

# ---------------------------------------------------------------- 视线打断
# 楼是散的，街和巷都是笔直的长走廊：站在主街上能一眼望穿 180 米。
# 这里按"错位走廊"补遮挡：沿两条轴各切若干排，相邻两排的通行口左右交替，
# 任何一条直线最多穿过一个通行口就被下一排挡住。街道上堆塌方堆（现实里
# 就是塌下来的楼），街巷里立残墙（院墙/隔墙的遗留段）。
const SIGHT_ROW_STEP := 22.0
const SIGHT_ROW_JITTER := 1.5
## 通行口净宽：导航 agent 半径 0.5，2.4 米能过人也留出余量。
const SIGHT_PASS := 2.0
## 窄区间（巷子）只砌一段墙：墙太短挡不住视线，所以下限取 1.2 米。
const SIGHT_WALL_MIN := 1.2
const SIGHT_WALL_MAX := 13.0
## 宽区间上通行口的间距。相邻两排错开一半，任何直线穿不过两排。
const SIGHT_LATTICE := 18.4
const SIGHT_WALL_T := 0.5
## 残墙最低也要过 2 米：视线采样在 1.5 米，矮了就挡不住。
const SIGHT_WALL_H_MIN := 2.3
const SIGHT_WALL_H_MAX := 3.2
const SIGHT_SOLID_PAD := 0.4
## 塌方堆底座高度。必须低于 2 米：导航烘焙按 agent_height 2.0 过滤净空，
## 实心盒内部地面净空超过 2 米就会留下一圈走不到的孤岛。
const SIGHT_MOUND_BASE_H := 1.7
## 调试用：关掉视线遮挡可以在同一进程里对比改造前后的视距（自检工具用）。
static var sight_breakers_enabled := true

var _plaza_rect := Rect2()
## 已经占住的位置：楼体 + 上一排摆下去的遮挡，后面几排据此让开。
var _sight_solids: Array[Rect2] = []
## 已经摆下去的残墙。后一排的墙要顶到它的立面上（留 0 间隙），
## 否则两排墙之间会留出一条顺着墙走的通道，视线正好从那里穿过去。
var _sight_wall_rects: Array[Rect2] = []
## 残墙上的通行口：后一排的墙不能压过去，压过去就把通道堵死了。
var _sight_passages: Array[Rect2] = []
## 摆遮挡之前的 _prop_blocked 快照（坡道/梯子走廊、广场道具）。
## 残墙自己登记的占位不参与这里的让位计算。
var _keep_clear: Array[Rect2] = []
var _sight_mounds := 0
var _sight_walls := 0


func build() -> void:
	var rng := _begin_build()
	_add_ground()
	_add_street()
	_add_sidewalks()
	_add_buildings(rng)
	_add_sight_breakers(rng)
	_add_street_props(rng)
	_add_forest(rng)
	_set_enemy_spawns(rng)
	# 街道/地面/道具的静态视觉件统一合成，draw call 从几百降到十几个。
	_flush_merge(self)
	_bake()
	_report_build(rng)


## 分帧建图：把各阶段摊到多帧上跑，配合进入对局的遮罩显示进度。
## 产出与 build() 完全一致（rng 调用顺序没变），只是不再一次性卡住主线程。
## 楼体是最大的一块（中号图三秒左右），所以那一阶段按「每栋一帧」切。
func build_staged(on_step: Callable = Callable()) -> void:
	var rng := _begin_build()
	await _advance(on_step, 0.06, "正在铺设地面")
	_add_ground()
	await _advance(on_step, 0.14, "正在铺街道")
	_add_street()
	_add_sidewalks()
	await _advance(on_step, 0.20, "正在砌楼体")
	await _add_buildings_staged(rng, on_step)
	await _advance(on_step, 0.62, "正在摆放街道道具")
	_add_sight_breakers(rng)
	_add_street_props(rng)
	_add_forest(rng)
	await _advance(on_step, 0.72, "正在布置敌人出生点")
	_set_enemy_spawns(rng)
	await _advance(on_step, 0.80, "正在合并静态网格")
	_flush_merge(self)
	await _advance(on_step, 0.90, "正在烘焙导航")
	_bake()
	await _advance(on_step, 0.97, "战场就绪")
	_report_build(rng)


## 一次让出一帧，顺便把进度报给遮罩。没有回调也能跑（测试脚本会直接调）。
func _advance(on_step: Callable, ratio: float, text: String) -> void:
	if on_step.is_valid():
		on_step.call(ratio, text)
	await get_tree().process_frame


## 清空状态、定尺寸与随机种子、定出生点。同步版与分帧版共用，
## 任何会消耗 rng 的调用都必须留在这里，否则两张图的布局会分叉。
func _begin_build() -> RandomNumberGenerator:
	cover_points.clear()
	enemy_spawns.clear()
	furniture_obstacles.clear()
	buildings.clear()
	_street_blocked.clear()
	_prop_blocked.clear()
	_plaza_rect = Rect2()
	_sight_solids.clear()
	_sight_wall_rects.clear()
	_sight_passages.clear()
	_keep_clear.clear()
	_sight_mounds = 0
	_sight_walls = 0
	pvp_spawns.clear()
	_box_bodies = 0
	_merge_buffer.clear()
	_apply_map_size()

	var rng := RandomNumberGenerator.new()
	if forced_seed >= 0:
		rng.seed = forced_seed
	else:
		rng.randomize()
	print("RUINED: seed=%d" % rng.seed)

	# 出生点先定下来：楼体布局、街道道具和敌人出生点都要避开南端清空区。
	player_spawn = Vector3(0.0, 0.1, PLAY_HALF_Z - 10.0)
	_set_pvp_spawns()
	return rng


func _report_build(rng: RandomNumberGenerator) -> void:
	print("RUINED: seed=%d buildings=%d static_boxes=%d cover=%d enemy_spawns=%d pvp_spawns=%d" % [
		rng.seed, buildings.size(), _box_bodies, cover_points.size(),
		enemy_spawns.size(), pvp_spawns.size()])


## 部署台三档地图：小 96×136、中 130×180、大 164×224。
## 所有尺寸相关的常量都在这里重算，build() 期间后续函数直接读这些变量。
func _apply_map_size() -> void:
	var size_id := "medium"
	if GameState != null:
		size_id = String(GameState.map_size)
	match size_id:
		"small":
			PLAY_HALF_X = 48.0
			PLAY_HALF_Z = 68.0
			BUILDING_COUNT_MIN = 16
			BUILDING_COUNT_MAX = 21
			_enemy_spawn_min = 18
			_enemy_spawn_max = 26
			_tree_count = 360
		"large":
			PLAY_HALF_X = 82.0
			PLAY_HALF_Z = 112.0
			BUILDING_COUNT_MIN = 32
			BUILDING_COUNT_MAX = 40
			_enemy_spawn_min = 44
			_enemy_spawn_max = 58
			_tree_count = 760
		_:
			size_id = "medium"
			PLAY_HALF_X = 65.0
			PLAY_HALF_Z = 90.0
			BUILDING_COUNT_MIN = 26
			BUILDING_COUNT_MAX = 32
			_enemy_spawn_min = 30
			_enemy_spawn_max = 40
			_tree_count = 560
	map_size_used = size_id
	play_bounds = Rect2(-PLAY_HALF_X, -PLAY_HALF_Z,
		PLAY_HALF_X * 2.0, PLAY_HALF_Z * 2.0)
	CITY_X_MIN = STREET_HALF + WALK_W + 1.5
	CITY_X_MAX = PLAY_HALF_X - 1.0
	CITY_Z_MIN = CROSS_HALF + WALK_W + 1.5
	CITY_Z_MAX = PLAY_HALF_Z - 1.0
	SPAWN_CLEAR_SOUTH = Rect2(-16.0, PLAY_HALF_Z - 18.0, 32.0, 18.0)
	SPAWN_CLEAR_NORTH = Rect2(-16.0, -PLAY_HALF_Z, 32.0, 18.0)


## AI 的巡逻点钳制半径：跟着地图外接矩形缩放，中等图约 105。
func arena_extent() -> float:
	return maxf(PLAY_HALF_X, PLAY_HALF_Z) * 1.17


func _set_pvp_spawns() -> void:
	# x=±8 落在主街人行道上（顶面 0.24），y 给 0.3 留 6 厘米余量，不会嵌进路缘。
	var z := PLAY_HALF_Z - 8.0
	pvp_spawns = [
		Vector3(-8.0, 0.3, z), Vector3(0.0, 0.3, z), Vector3(8.0, 0.3, z),
		Vector3(-8.0, 0.3, -z), Vector3(0.0, 0.3, -z), Vector3(8.0, 0.3, -z),
	]


func _add_ground() -> void:
	# 外圈土色地面兜底：被判定越界后仍有地面可走，不会直接掉进虚空。
	# 跟随可行动区放大，保证任何尺寸下树线和远景剪影都落在地面上。
	_add_box(Vector3(0, -0.6, 0),
		Vector3(PLAY_HALF_X * 2.0 + 140.0, 1.0, PLAY_HALF_Z * 2.0 + 160.0),
		Color(0.23, 0.20, 0.16),
		0.0, _get_concrete(), _get_concrete_normal(), _get_concrete_rough())
	# 130×180 的沥青地块，顶面 0.05；楼基与街道都在它上面。
	# 沥青贴图本身很暗（sRGB 均值 0.27，线性 0.06），再乘 0.29 的调制色只剩 0.017，
	# 真实沥青反照率是 0.07~0.12：地面因此吃不到天光，白天像黑布、夜里直接纯黑。
	_add_box(Vector3(0, -0.05, 0),
		Vector3(PLAY_HALF_X * 2.0, 0.2, PLAY_HALF_Z * 2.0), Color(0.72, 0.72, 0.74),
		0.0, _get_asphalt(), _get_asphalt_normal(), _get_asphalt_rough())


func _add_street() -> void:
	# 主街沿 Z 轴，14 米宽，贯穿南北；比地块亮一档，让街谷有明确中心线。
	_add_box(Vector3(0, 0.062, 0), Vector3(STREET_HALF * 2.0, 0.06, PLAY_HALF_Z * 2.0),
		Color(0.90, 0.90, 0.93), 0.0, _get_asphalt(), _get_asphalt_normal(), _get_asphalt_rough())
	# 横街沿 X 轴，12 米宽，同样铺满整个可行动区，把城区切成四个象限。
	_add_box(Vector3(0, 0.06, 0), Vector3(PLAY_HALF_X * 2.0, 0.06, CROSS_HALF * 2.0),
		Color(0.92, 0.92, 0.95), 0.0, _get_asphalt(), _get_asphalt_normal(), _get_asphalt_rough())

	# 褪色车道线只做观感，没有碰撞；按地图长度重新铺满。
	var line_z := -PLAY_HALF_Z + 6.0
	while line_z <= PLAY_HALF_Z - 6.0:
		_add_mesh_box(Vector3(0, 0.1, line_z), Vector3(0.16, 0.02, 2.4),
			Color(0.52, 0.47, 0.33))
		line_z += 8.0
	var line_x := -PLAY_HALF_X + 7.0
	while line_x <= PLAY_HALF_X - 7.0:
		_add_mesh_box(Vector3(line_x, 0.1, 0), Vector3(2.4, 0.02, 0.16),
			Color(0.52, 0.47, 0.33))
		line_x += 9.5


func _add_sidewalks() -> void:
	# 主街两侧整条人行道。
	for side: float in [-1.0, 1.0]:
		var x := side * (STREET_HALF + WALK_W * 0.5)
		_add_box(Vector3(x, WALK_H * 0.5, 0),
			Vector3(WALK_W, WALK_H, PLAY_HALF_Z * 2.0), COLOR_SIDEWALK,
			0.0, _get_concrete(), _get_concrete_normal(), _get_concrete_rough())

	# 横街两侧人行道分成主街左右两段，避免和主街人行道重叠出闪面。
	var seg_len := PLAY_HALF_X - (STREET_HALF + WALK_W)
	for zside: float in [-1.0, 1.0]:
		var z := zside * (CROSS_HALF + WALK_W * 0.5)
		for xside: float in [-1.0, 1.0]:
			var cx := xside * (STREET_HALF + WALK_W + seg_len * 0.5)
			_add_box(Vector3(cx, WALK_H * 0.5, z),
				Vector3(seg_len, WALK_H, WALK_W), COLOR_SIDEWALK,
				0.0, _get_concrete(), _get_concrete_normal(), _get_concrete_rough())


func _add_buildings(rng: RandomNumberGenerator) -> void:
	var plan := _plan_buildings(rng)
	if plan.is_empty():
		return
	var cells: Array = plan["cells"]
	var apartments: Array = plan["apartments"]
	var target: int = plan["target"]
	var placed := 0
	for cell: Rect2 in cells:
		if placed >= target:
			break
		if _add_one_building(cell, placed, apartments, rng):
			placed += 1
	_add_roofs(rng)


## 分帧版：每栋楼之间让出一帧。楼体阶段占总建图时间的一半以上，
## 一次性做完会冻住三秒，切成一栋一帧后至少遮罩的进度条能往前走。
func _add_buildings_staged(rng: RandomNumberGenerator, on_step: Callable) -> void:
	var plan := _plan_buildings(rng)
	if plan.is_empty():
		return
	var cells: Array = plan["cells"]
	var apartments: Array = plan["apartments"]
	var target: int = plan["target"]
	var placed := 0
	for cell: Rect2 in cells:
		if placed >= target:
			break
		if _add_one_building(cell, placed, apartments, rng):
			placed += 1
		await _advance(on_step, lerpf(0.20, 0.58,
			clampf(float(placed) / float(maxi(target, 1)), 0.0, 1.0)), "正在砌楼体")
	for i in buildings.size():
		_add_roof_access(buildings[i], i, rng)
		_add_roof_sandbags(buildings[i], rng)
		await _advance(on_step, lerpf(0.58, 0.62,
			float(i + 1) / float(maxi(buildings.size(), 1))), "正在加屋顶掩体")


## 决定这一局摆哪些楼：抽格子、留小广场、锁定公寓位。
## 会消耗 rng，所以同步版和分帧版都从这里开始，保证同一 seed 出同一张图。
func _plan_buildings(rng: RandomNumberGenerator) -> Dictionary:
	var usable := _layout_cells(rng)
	if usable.size() < 2:
		return {}

	var target := rng.randi_range(BUILDING_COUNT_MIN, BUILDING_COUNT_MAX)
	target = mini(target, usable.size() - 1)
	_shuffle_rects(usable, rng)

	# 抽一个格子做小广场：铺地砖、摆两个燃烧油桶，给城区留一处开阔地。
	var plaza: Rect2 = usable[0]
	usable.remove_at(0)
	_add_small_plaza(plaza, rng)

	# 多地块要求：大图保证 2 栋三层公寓（CQB 据点），中小图至少 1 栋。
	# 先锁定 1~2 个格子强制出公寓，其余格子走随机种类；保证每图必有 CQB 大楼。
	var want_apartments := 2 if map_size_used == "large" else 1
	var apartment_cells: Array = []
	for i in want_apartments:
		var pick := usable[1 + i] if usable.size() > 1 + i else usable[0]
		apartment_cells.append(pick)

	return {"cells": usable, "apartments": apartment_cells, "target": target}


## 在某个格子里落一栋楼。返回 true 表示这个格子真的摆上了（计数要 +1）。
func _add_one_building(cell: Rect2, index: int, apartments: Array,
		rng: RandomNumberGenerator) -> bool:
	var plan := _plan_in_cell(cell, rng)
	if plan.is_empty():
		return false
	if cell in apartments:
		plan["kind"] = "apartment"
	_add_building(plan, index, rng)
	return true


## 所有楼体落位后再找坡道：四边哪边真正空着已经确定，
## 不会把坡道插进邻楼、主街/横街或出生清空区；实在放不下的楼就只保留女儿墙。
func _add_roofs(rng: RandomNumberGenerator) -> void:
	for i in buildings.size():
		_add_roof_access(buildings[i], i, rng)
		# 屋顶掩体：所有楼都有机会摆 1~2 组沙袋，给楼上交火提供低掩体。
		_add_roof_sandbags(buildings[i], rng)


## 每个象限 2 列 × 3~4 行；格子之间留 4~6 米巷道。
## 出生清空区压到的格子直接剔除；容量不足 31 时把某个三行象限升成四行。
func _layout_cells(rng: RandomNumberGenerator) -> Array[Rect2]:
	var rows_by_quad: Array[int] = []
	for i in 4:
		# 允许局部 5 行：格子最小边仍有 12 米以上，巷宽 3.4~5.4 米（以前 4~6 米）。
		rows_by_quad.append(rng.randi_range(3, 5))

	var usable: Array[Rect2] = []
	var best: Array[Rect2] = []
	# 四个象限从 3 行升到 5 行最多需 8 次；留一轮做最终容量检查。
	# 每次巷宽随机会影响出生清空区切掉哪些格；保留容量最大的布局，不能只看最后一轮。
	for pass_i in 9:
		usable = _cells_for_rows(rows_by_quad, rng)
		if usable.size() > best.size():
			best = usable
		if usable.size() >= BUILDING_COUNT_MAX + 1:
			return usable
		var candidates: Array[int] = []
		for i in 4:
			if rows_by_quad[i] < 5:
				candidates.append(i)
		if candidates.is_empty():
			return best
		# 逐级加一行（3→4→5），不能把已有的 4 行反复赋回 4，否则大图永远到不了 5 行。
		rows_by_quad[candidates[rng.randi_range(0, candidates.size() - 1)]] += 1
	return best


func _cells_for_rows(rows_by_quad: Array[int], rng: RandomNumberGenerator) -> Array[Rect2]:
	var out: Array[Rect2] = []
	for qi in 4:
		var sx := 1.0 if qi == 0 or qi == 3 else -1.0
		var sz := 1.0 if qi < 2 else -1.0
		var x_lo := CITY_X_MIN if sx > 0.0 else -CITY_X_MAX
		var x_hi := CITY_X_MAX if sx > 0.0 else -CITY_X_MIN
		var z_lo := CITY_Z_MIN if sz > 0.0 else -CITY_Z_MAX
		var z_hi := CITY_Z_MAX if sz > 0.0 else -CITY_Z_MIN

		var rows: int = rows_by_quad[qi]
		var cols := 2
		var gutter_x := rng.randf_range(CELL_GUTTER_MIN, CELL_GUTTER_MAX)
		var gutter_z := rng.randf_range(CELL_GUTTER_MIN, CELL_GUTTER_MAX)
		var cell_w := (x_hi - x_lo - gutter_x * float(cols - 1)) / float(cols)
		var cell_d := (z_hi - z_lo - gutter_z * float(rows - 1)) / float(rows)
		# 极端情况下太浅就逐级退回。_plan_in_cell 要预留 1 米边距，故格深必须 ≥ BUILDING_MIN + 1；
		# 之前只校验 +0.5，会放过 12~13 米的格子，统计容量虚高且实际落位失败。
		while cell_d < BUILDING_MIN + 1.0 and rows > 2:
			rows -= 1
			cell_d = (z_hi - z_lo - gutter_z * float(rows - 1)) / float(rows)
		# 两列还太窄就退回一列，宁可少两栋也不要把楼压成薄片。
		if cell_w < BUILDING_MIN + 1.0:
			cols = 1
			cell_w = x_hi - x_lo

		for r in rows:
			for c in cols:
				var rect := Rect2(x_lo + float(c) * (cell_w + gutter_x),
					z_lo + float(r) * (cell_d + gutter_z), cell_w, cell_d)
				if _cell_usable(rect):
					out.append(rect)
	return out


func _cell_usable(rect: Rect2) -> bool:
	for reserve in _spawn_reserves():
		if rect.grow(0.5).intersects(reserve):
			return false
	return true


## 在格子里随机收缩一栋楼：尺寸 11~18 米随机，0/90° 朝向随机，
## 楼体到格子四边留随机退界，天然形成 4~10 米的前后留空和巷道。
func _plan_in_cell(cell: Rect2, rng: RandomNumberGenerator) -> Dictionary:
	var max_w := minf(BUILDING_MAX, cell.size.x - 1.0)
	var max_d := minf(BUILDING_MAX, cell.size.y - 1.0)
	if max_w < BUILDING_MIN or max_d < BUILDING_MIN:
		return {}
	# 已登记坡道走廊会吃掉格子一角；多试几个尺寸/位置，尽量把楼塞进剩余空间。
	for attempt in 24:
		var w := rng.randf_range(BUILDING_MIN, max_w)
		var d := rng.randf_range(BUILDING_MIN, max_d)
		var slack_x := cell.size.x - w
		var slack_z := cell.size.y - d
		var cx := cell.position.x + w * 0.5 + rng.randf_range(0.0, slack_x)
		var cz := cell.position.y + d * 0.5 + rng.randf_range(0.0, slack_z)
		var rect := Rect2(cx - w * 0.5, cz - d * 0.5, w, d)
		if _rect_hits_reserved(rect):
			continue
		return {
			"center": Vector3(cx, 0.0, cz),
			"size": Vector2(w, d),
			"kind": _random_kind(rng, true),
			"rot": PI * 0.5 * float(rng.randi_range(0, 1)),
		}
	return {}


func _rect_hits_reserved(rect: Rect2) -> bool:
	for r in _prop_blocked:
		if rect.grow(0.4).intersects(r):
			return true
	return false


func _shuffle_rects(arr: Array[Rect2], rng: RandomNumberGenerator) -> void:
	for i in range(arr.size() - 1, 0, -1):
		var j := rng.randi_range(0, i)
		var tmp: Rect2 = arr[i]
		arr[i] = arr[j]
		arr[j] = tmp


func _add_small_plaza(cell: Rect2, rng: RandomNumberGenerator) -> void:
	_plaza_rect = cell
	var c := cell.get_center()
	var w := cell.size.x - 2.0
	var d := cell.size.y - 2.0
	# 抬 2 厘米，压在沥青地块上面；只做视觉，不额外加碰撞。
	_add_box(Vector3(c.x, 0.04, c.y), Vector3(w, 0.06, d), Color(0.52, 0.50, 0.45),
		0.0, _get_concrete(), _get_concrete_normal(), _get_concrete_rough())
	# 广场正中的钟楼：约 11 米高的地标，方圆几条街都能看见；底座可当高掩体。
	# 放在正中而不是边上：广场仍然四面可绕行（最小净宽 = w/2 - 1.6 > 4 米）。
	_add_clock_tower(Vector3(c.x, 0.07, c.y))
	# 广场两侧各摆一个燃烧油桶，夜里给这片空地一点光。
	for i in 2:
		var px := c.x + rng.randf_range(-0.28, 0.28) * w
		var pz := c.y + (-0.18 + 0.36 * float(i)) * d
		_add_burning_barrel(Vector3(px, 0.05, pz))
		_add_scorch(Vector3(px, 0.10, pz), 1.4)
	# 广场边缘补两组沙袋：开阔地必须有低掩体，不能只是空石板。
	for side: float in [-1.0, 1.0]:
		var sp := Vector3(c.x + side * (w * 0.5 - 3.0), 0.05,
			c.y + rng.randf_range(-0.2, 0.2) * d)
		var rect := Rect2(sp.x - 0.5, sp.z - 1.8, 1.0, 3.6)
		if _prop_site_free(rect):
			_add_sandbags(sp, true)
	# 钟楼南北各一条 0.55 米矮花坛：和 1.2 米塔基、0.7 米沙袋形成高低两档。
	for side: float in [-1.0, 1.0]:
		var pz2: float = c.y + side * (d * 0.5 - 1.7)
		if _prop_site_free(Rect2(c.x - 1.2, pz2 - 0.4, 2.4, 0.8)):
			_add_planter_trough(Vector3(c.x, 0.05, pz2), false)


## 四个可行动侧方向里挑一个能放下梯子的外侧；四边都放不下就跳过这栋楼的屋顶入口。
func _add_roof_access(b: Dictionary, index: int, rng: RandomNumberGenerator) -> void:
	var center: Vector3 = b["center"]
	var foot: Vector2 = b["size"]
	var height: float = b["height"]
	var dirs: Array[Vector3] = [
		Vector3(1, 0, 0), Vector3(-1, 0, 0), Vector3(0, 0, 1), Vector3(0, 0, -1),
	]
	var start := rng.randi_range(0, dirs.size() - 1)
	var chosen := Vector3.ZERO
	for k in dirs.size():
		var dir: Vector3 = dirs[(start + k) % dirs.size()]
		if _roof_ladder_clear(center, foot, height, dir, index):
			chosen = dir
			break
	if chosen == Vector3.ZERO:
		return
	var ladder := _build_roof_ladder(center, foot, height, chosen)
	if ladder == null:
		return
	# 把梯底/梯顶写回建筑数据：敌人靠这两点做攀爬，不走导航。
	var top_y := float(ladder.get_meta("top_y", height + 0.15))
	var base := Vector3(ladder.global_position.x, 0.1, ladder.global_position.z)
	b["roof_ladder"] = true
	b["roof_stair"] = base
	b["roof_stair_top"] = Vector3(base.x, top_y, base.z)
	b["ladder_roof_dir"] = ladder.get_meta("roof_dir", -chosen)


## 屋顶沙袋：只做实体/视觉掩体，不登记地面 cover_points，避免 AI 把屋顶点当成地面点。
func _add_roof_sandbags(b: Dictionary, rng: RandomNumberGenerator) -> void:
	var center: Vector3 = b["center"]
	var foot: Vector2 = b["size"]
	var height: float = b["height"]
	var groups := 2 if rng.randf() < 0.35 else 1
	var along_z := rng.randf() < 0.5
	var size := Vector3(0.7, 0.7, 3.0) if along_z else Vector3(3.0, 0.7, 0.7)
	var max_x := maxf(0.0, foot.x * 0.5 - 2.2)
	var max_z := maxf(0.0, foot.y * 0.5 - 2.2)
	var bags: Array = []
	for i in groups:
		var pos := center + Vector3(
			rng.randf_range(-max_x, max_x), height + 0.35, rng.randf_range(-max_z, max_z))
		bags.append([pos, size, Color(0.36, 0.33, 0.24)])
		# 顶排小袋只做观感。
		var n := 5
		for k in n:
			var t := (float(k) + 0.5) / float(n) - 0.5
			var off := Vector3(0, 0.44, t * 2.6) if along_z else Vector3(t * 2.6, 0.44, 0)
			_add_mesh_box(pos + off, Vector3(0.55, 0.28, 0.55), Color(0.42, 0.38, 0.27))
	# 1~2 组沙袋共用一个刚体（多 CollisionShape3D），省掉每栋楼 1 个 StaticBody3D。
	_add_box_group(bags)


func _roof_ramp_rect(center: Vector3, foot: Vector2, height: float, dir: Vector3) -> Rect2:
	var axis_x := absf(dir.x) > 0.5
	var half := foot.x * 0.5 if axis_x else foot.y * 0.5
	var run := height / tan(ROOF_PITCH)
	var reach := ROOF_PLATFORM_LEN + run + 0.6
	var along := center.x if axis_x else center.z
	var across := center.z if axis_x else center.x
	var d := dir.x if axis_x else dir.z
	var p0 := along + d * half
	var p1 := along + d * (half + reach)
	var lo := minf(p0, p1)
	var hi := maxf(p0, p1)
	if axis_x:
		return Rect2(lo, across - ROOF_RAMP_W * 0.5 - 0.2, hi - lo, ROOF_RAMP_W + 0.4)
	return Rect2(across - ROOF_RAMP_W * 0.5 - 0.2, lo, ROOF_RAMP_W + 0.4, hi - lo)


func _roof_ladder_rect(center: Vector3, foot: Vector2, height: float, dir: Vector3) -> Rect2:
	var axis_x := absf(dir.x) > 0.5
	var half := foot.x * 0.5 if axis_x else foot.y * 0.5
	var along := center.x if axis_x else center.z
	var across := center.z if axis_x else center.x
	var across_len := foot.y if axis_x else foot.x
	# 梯子偏离墙心 32%，避开一层每面都有的门洞。
	var tangent := across + across_len * 0.32
	var d := dir.x if axis_x else dir.z
	var p0 := along + d * half
	var p1 := along + d * (half + 1.4)
	var lo := minf(p0, p1)
	var hi := maxf(p0, p1)
	if axis_x:
		return Rect2(lo, tangent - 0.8, hi - lo, 1.6)
	return Rect2(tangent - 0.8, lo, 1.6, hi - lo)


func _roof_ladder_clear(center: Vector3, foot: Vector2, height: float,
		dir: Vector3, skip_index: int) -> bool:
	var rect := _roof_ladder_rect(center, foot, height, dir)
	if not play_bounds.grow(-0.5).encloses(rect):
		return false
	for road in _road_rects():
		if rect.grow(0.2).intersects(road):
			return false
	for reserve in _spawn_reserves():
		if rect.grow(0.5).intersects(reserve):
			return false
	for i in buildings.size():
		if i == skip_index:
			continue
		if rect.grow(0.2).intersects(_building_rect(buildings[i])):
			return false
	for r in _prop_blocked:
		if rect.grow(0.2).intersects(r):
			return false
	return true


## 外挂钢梯：两根立柱 + 横档只做视觉，攀爬由 Area3D 触发玩家自己的梯子逻辑。
## 梯顶比屋顶高 0.9 米，女儿墙对应位置留缺口，玩家爬到顶会向屋顶内侧翻上去。
func _build_roof_ladder(center: Vector3, foot: Vector2, height: float, dir: Vector3) -> Area3D:
	var axis_x := absf(dir.x) > 0.5
	var half := foot.x * 0.5 if axis_x else foot.y * 0.5
	var along := center.x if axis_x else center.z
	var across := center.z if axis_x else center.x
	var d := dir.x if axis_x else dir.z
	var edge := along + d * half
	var across_len := foot.y if axis_x else foot.x
	var tangent := across + across_len * 0.32
	var ladder_along := edge + d * 0.55
	var ladder_h := height + 0.9
	var rail_color := Color(0.42, 0.40, 0.36)
	var metal := _get_metal_color()
	var metal_normal := _get_metal_normal()
	var metal_rough := _get_metal_rough()

	for side: float in [-1.0, 1.0]:
		if axis_x:
			_add_mesh_box(Vector3(ladder_along, ladder_h * 0.5, tangent + side * 0.38),
				Vector3(0.08, ladder_h, 0.08), rail_color, metal, metal_normal, metal_rough)
		else:
			_add_mesh_box(Vector3(tangent + side * 0.38, ladder_h * 0.5, ladder_along),
				Vector3(0.08, ladder_h, 0.08), rail_color, metal, metal_normal, metal_rough)
	var rungs := int(ladder_h / 0.35)
	for i in rungs:
		var y := 0.25 + float(i) * 0.35
		if y > height + 0.7:
			break
		if axis_x:
			_add_mesh_box(Vector3(ladder_along, y, tangent),
				Vector3(0.08, 0.07, 0.84), rail_color, metal, metal_normal, metal_rough)
		else:
			_add_mesh_box(Vector3(tangent, y, ladder_along),
				Vector3(0.84, 0.07, 0.08), rail_color, metal, metal_normal, metal_rough)

	# 触发区比梯子再往外 0.25 米：玩家攀爬时被吸附到这条线上，
	# 胶囊不会蹭到墙/门楣，也不会在 1.4 米处被门楣顶住。
	var area_along := edge + d * 0.8
	var area := Area3D.new()
	area.name = "RoofLadder"
	area.collision_layer = 32
	area.collision_mask = 0
	area.monitoring = true
	area.monitorable = true
	area.add_to_group("ladder")
	area.position = Vector3(area_along, ladder_h * 0.5, tangent) \
		if axis_x else Vector3(tangent, ladder_h * 0.5, area_along)
	area.set_meta("top_y", height + 0.15)
	area.set_meta("bottom_y", 0.15)
	area.set_meta("roof_dir", -dir)
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(1.1, ladder_h, 1.2) if axis_x else Vector3(1.2, ladder_h, 1.1)
	shape.shape = box
	area.add_child(shape)
	add_child(area)

	_add_parapets(center, foot, height, axis_x, d, tangent - across)
	_prop_blocked.append(_roof_ladder_rect(center, foot, height, dir))
	return area


## 女儿墙四面都建；梯子所在那一面在中间留 2.4 米缺口，其余三面整段。
## 女儿墙四面 + 缺口段先收进 parts，再共用一个刚体：一栋楼 4~8 个 StaticBody3D → 1 个。
func _add_parapets(center: Vector3, foot: Vector2, height: float,
		ramp_axis_x: bool, ramp_sign: float, gap_offset := 0.0) -> void:
	var p_y := height + PARAPET_H * 0.5
	var half_w := foot.x * 0.5
	var half_d := foot.y * 0.5
	var col := Color(0.60, 0.58, 0.54)
	var parts: Array = []
	for sz: float in [-1.0, 1.0]:
		var z := center.z + sz * (half_d - PARAPET_T * 0.5)
		if not ramp_axis_x and is_equal_approx(sz, ramp_sign):
			_add_parapet_gap(parts, Vector3(center.x, p_y, z), foot.x, true, gap_offset, col)
		else:
			parts.append([Vector3(center.x, p_y, z), Vector3(foot.x, PARAPET_H, PARAPET_T), col])
	for sx: float in [-1.0, 1.0]:
		var x := center.x + sx * (half_w - PARAPET_T * 0.5)
		if ramp_axis_x and is_equal_approx(sx, ramp_sign):
			_add_parapet_gap(parts, Vector3(x, p_y, center.z), foot.y, false, gap_offset, col)
		else:
			parts.append([Vector3(x, p_y, center.z), Vector3(PARAPET_T, PARAPET_H, foot.y), col])
	_add_box_group(parts)


## 在女儿墙上开 2.4 米缺口，gap_offset 是缺口中心相对墙中点的偏移（只把段追加进 parts）。
func _add_parapet_gap(parts: Array, pos: Vector3, length: float, along_x: bool,
		gap_offset := 0.0, col := Color(0.60, 0.58, 0.54)) -> void:
	var gap := 2.4
	var lo := -length * 0.5
	var hi := length * 0.5
	var g0 := maxf(lo, gap_offset - gap * 0.5)
	var g1 := minf(hi, gap_offset + gap * 0.5)
	var segs: Array[Vector2] = []
	if g0 - lo > 0.2:
		segs.append(Vector2(lo, g0))
	if hi - g1 > 0.2:
		segs.append(Vector2(g1, hi))
	for seg in segs:
		var mid := (seg.x + seg.y) * 0.5
		var w := seg.y - seg.x
		if along_x:
			parts.append([pos + Vector3(mid, 0, 0), Vector3(w, PARAPET_H, PARAPET_T), col])
		else:
			parts.append([pos + Vector3(0, 0, mid), Vector3(PARAPET_T, PARAPET_H, w), col])


## 沿 X 轴倾斜的坡道。基类的 _add_ramp 只支持绕 X 转（沿 Z 走），
## 随机城区需要四个方向都能上屋顶，所以补这一份同样带层 1 碰撞的版本。
func _add_ramp_x(center: Vector3, size: Vector3, tilt: float) -> void:
	var body := StaticBody3D.new()
	body.position = center
	body.rotation.z = tilt
	body.collision_layer = 1
	body.collision_mask = 0

	var shape := CollisionShape3D.new()
	var box_shape := BoxShape3D.new()
	box_shape.size = size
	shape.shape = box_shape
	body.add_child(shape)

	var mesh := MeshInstance3D.new()
	var box_mesh := BoxMesh.new()
	box_mesh.size = size
	mesh.mesh = box_mesh
	mesh.material_override = _material_for(Color(0.50, 0.48, 0.44), _get_concrete(),
		_get_concrete_normal(), _get_concrete_rough(), 0.0, size)
	body.add_child(mesh)

	_parent().add_child(body)
	_box_bodies += 1


## ---------------------------------------------------------------- 视线打断
func _add_sight_breakers(rng: RandomNumberGenerator) -> void:
	if not sight_breakers_enabled:
		return
	_sight_solids.clear()
	_sight_wall_rects.clear()
	_sight_passages.clear()
	_keep_clear.clear()
	for r in _prop_blocked:
		_keep_clear.append(r)
	for b in buildings:
		_sight_solids.append(_building_rect(b))
	_add_street_chicanes(rng)
	_add_alley_walls(rng)
	print("RUINED: 视线遮挡 塌方堆=%d 残墙=%d" % [_sight_mounds, _sight_walls])


## 遮挡排/列的位置：从路口外沿向两侧对称排，间距 SIGHT_ROW_STEP。
## 从中心往外排而不是从地图一端累加：后者会被抖动推过循环上界，
## 把地图两端整段漏掉（南侧只排到 z=55、东侧只排到 x=38 就是这么来的）。
func _sight_rows(half_clear: float, limit: float, rng: RandomNumberGenerator) -> Array[float]:
	var out: Array[float] = []
	var i := 0
	while true:
		var v := half_clear + SIGHT_ROW_STEP * float(i)
		if v > limit:
			break
		out.append(-v + rng.randf_range(-SIGHT_ROW_JITTER, SIGHT_ROW_JITTER))
		out.append(v + rng.randf_range(-SIGHT_ROW_JITTER, SIGHT_ROW_JITTER))
		i += 1
	out.sort()
	return out


## 街道塌方堆：主街/横街每隔一段从一侧堆一座，另一侧留 7 米多通道，左右交替。
## 路口本身不堆（四个方向的交火点不能被碎石糊掉），所以第一排从路口外沿起算。
func _add_street_chicanes(rng: RandomNumberGenerator) -> void:
	var side := 1.0 if rng.randf() < 0.5 else -1.0
	for z: float in _sight_rows(CROSS_HALF + WALK_W + 4.0, PLAY_HALF_Z - 20.0, rng):
		if _place_mound(z, rng.randf_range(7.0, 9.0), rng.randf_range(10.5, 12.0),
				STREET_HALF + WALK_W - 0.3, true, side, rng):
			side = -side

	side = 1.0 if rng.randf() < 0.5 else -1.0
	for x: float in _sight_rows(STREET_HALF + WALK_W + 4.0, PLAY_HALF_X - 8.0, rng):
		if _place_mound(x, rng.randf_range(6.5, 8.0), rng.randf_range(9.0, 10.5),
				CROSS_HALF + WALK_W - 0.4, false, side, rng):
			side = -side


## 在 along 处摆一座塌方堆：先试首选一侧，位置被占就前后挪 3 米，再不行换另一侧。
## 一排没有堆就等于这条街在这一段敞开 40 多米，所以宁可挪位置也不能空着。
## edge 是堆的外沿（收进人行道 0.3 米，避开贴在楼面上的梯子走廊）。
func _place_mound(along: float, depth: float, across: float, edge: float,
		on_main: bool, side: float, rng: RandomNumberGenerator) -> bool:
	for s: float in [side, -side]:
		for shift: float in [0.0, 3.0, -3.0, 6.0, -6.0]:
			var a := along + shift
			var c := s * (edge - across * 0.5)
			var rect := Rect2(c - across * 0.5, a - depth * 0.5, across, depth) if on_main \
				else Rect2(a - depth * 0.5, c - across * 0.5, depth, across)
			if not _sight_site_free(rect):
				continue
			var h := rng.randf_range(2.3, 2.9)
			if on_main:
				_add_collapse_mound(Vector3(c, 0.05, a), Vector3(across, h, depth), rng)
			else:
				_add_collapse_mound(Vector3(a, 0.05, c), Vector3(depth, h, across), rng)
			return true
	return false


## 街巷残墙：沿 Z 和沿 X 各切若干排，把每排上没被占住的区间用残墙填满，
## 只在交替的一端留通行口。
func _add_alley_walls(rng: RandomNumberGenerator) -> void:
	var row := 0
	for z: float in _sight_rows(CROSS_HALF + WALK_W + 4.0, PLAY_HALF_Z - 6.0, rng):
		for span in _free_spans(z, true):
			_fill_span_with_walls(span, z, true, row % 2 == 1, rng)
		row += 1

	row = 0
	# 东西向的排从人行道外 10 米起算：南北两端的出生清空区有 32 米宽（±16），
	# 排得太靠里会被清空区整列吞掉，中间留下 70 多米的通廊。
	for x: float in _sight_rows(STREET_HALF + WALK_W + 10.0, PLAY_HALF_X - 1.0, rng):
		for span in _free_spans(x, false):
			_fill_span_with_walls(span, x, false, row % 2 == 1, rng)
		row += 1


## 在 at 处横切一刀，返回这一刀上没被楼体/道路/已有遮挡占住的区间。
func _free_spans(at: float, along_x: bool) -> Array[Vector2]:
	var lo := play_bounds.position.x if along_x else play_bounds.position.y
	var hi := play_bounds.end.x if along_x else play_bounds.end.y
	var taken: Array[Vector2] = []
	for r in _sight_solids:
		_collect_span(taken, r, at, along_x, SIGHT_SOLID_PAD, lo, hi)
	for r in _sight_wall_rects:
		_collect_span(taken, r, at, along_x, 0.0, lo, hi)
	for r in _sight_no_go():
		_collect_span(taken, r, at, along_x, 0.0, lo, hi)
	taken.sort_custom(func(a: Vector2, b: Vector2) -> bool: return a.x < b.x)
	var out: Array[Vector2] = []
	var cursor := lo
	for t in taken:
		if t.x > cursor + 0.01:
			out.append(Vector2(cursor, t.x))
		cursor = maxf(cursor, t.y)
	if cursor < hi - 0.01:
		out.append(Vector2(cursor, hi))
	return out


func _collect_span(out: Array[Vector2], r: Rect2, at: float, along_x: bool,
		pad: float, lo: float, hi: float) -> void:
	var a := (r.position.y if along_x else r.position.x) - pad
	var b := (r.end.y if along_x else r.end.x) + pad
	if at < a or at > b:
		return
	var s0 := (r.position.x if along_x else r.position.y) - pad
	var s1 := (r.end.x if along_x else r.end.y) + pad
	if s1 <= lo or s0 >= hi:
		return
	out.append(Vector2(maxf(s0, lo), minf(s1, hi)))


## 残墙不能压进去的地方：两条街（有塌方堆管）、小广场、出生清空区、
## 已经登记的坡道/梯子走廊（留 1.2 米，梯子上的人下来要有地方站）。
func _sight_no_go() -> Array[Rect2]:
	var out: Array[Rect2] = []
	out.append(_road_rects()[0].grow(1.0))
	out.append(_road_rects()[1].grow(1.0))
	if _plaza_rect.size.x > 0.5:
		out.append(_plaza_rect.grow(1.0))
	for r in _spawn_reserves():
		out.append(r.grow(1.0))
	for r in _keep_clear:
		out.append(r.grow(1.2))
	for r in _sight_passages:
		out.append(r.grow(0.2))
	return out


func _sight_site_free(rect: Rect2) -> bool:
	if not play_bounds.grow(-0.5).encloses(rect):
		return false
	if _plaza_rect.size.x > 0.5 and rect.grow(0.8).intersects(_plaza_rect):
		return false
	for r in _spawn_reserves():
		if rect.grow(1.0).intersects(r):
			return false
	for r in _prop_blocked:
		if rect.grow(0.3).intersects(r):
			return false
	for r in _sight_solids:
		if rect.grow(0.4).intersects(r):
			return false
	return true


## 把一个区间用残墙填满，只留通行口：
##   窄区间（巷子）——一段墙 + 一个通行口，通行口在左端还是右端由 odd 决定；
##   宽区间（空地）——通行口落在全局晶格上，奇偶排错开半个周期，
##     这样任何一条直线穿过这排的通行口就会被下一排的墙挡住。
func _fill_span_with_walls(span: Vector2, at: float, along_x: bool,
		odd: bool, rng: RandomNumberGenerator) -> void:
	var width := span.y - span.x
	if width < SIGHT_WALL_MIN + SIGHT_PASS:
		# 贴地图边界的窄缝直接封死：那是楼和边界之间的 1 米夹缝，
		# 留着就是一条贯穿全图的瞄准线；封死只会多出两个走不进去的死角。
		var lo_edge := play_bounds.position.x if along_x else play_bounds.position.y
		var hi_edge := play_bounds.end.x if along_x else play_bounds.end.y
		if width >= 0.5 and (span.x <= lo_edge + 0.05 or span.y >= hi_edge - 0.05):
			_add_ruin_wall(span.x, span.y, at, along_x, rng)
		return
	var cuts: Array[float] = []
	if width <= SIGHT_WALL_MAX + SIGHT_PASS:
		cuts.append(span.y - SIGHT_PASS * 0.5 if odd else span.x + SIGHT_PASS * 0.5)
	else:
		var offset := SIGHT_LATTICE * 0.5 if odd else 0.0
		var first: float = ceilf((span.x + SIGHT_PASS * 0.5 + 0.3 - offset) / SIGHT_LATTICE)
		var pos: float = offset + first * SIGHT_LATTICE
		while pos <= span.y - SIGHT_PASS * 0.5 - 0.3:
			cuts.append(pos)
			pos += SIGHT_LATTICE
		if cuts.is_empty():
			cuts.append((span.x + span.y) * 0.5)
	var cursor := span.x
	for c in cuts:
		if c - SIGHT_PASS * 0.5 - cursor >= SIGHT_WALL_MIN:
			_add_ruin_wall(cursor, c - SIGHT_PASS * 0.5, at, along_x, rng)
		# 记下通行口：另一方向的墙不能压过来。
		if along_x:
			_sight_passages.append(Rect2(c - SIGHT_PASS * 0.5, at - SIGHT_WALL_T * 0.5,
				SIGHT_PASS, SIGHT_WALL_T))
		else:
			_sight_passages.append(Rect2(at - SIGHT_WALL_T * 0.5, c - SIGHT_PASS * 0.5,
				SIGHT_WALL_T, SIGHT_PASS))
		cursor = c + SIGHT_PASS * 0.5
	if span.y - cursor >= SIGHT_WALL_MIN:
		_add_ruin_wall(cursor, span.y, at, along_x, rng)


## 残墙：整段一个刚体，顶线按 2~4 米一段错落（全部过 2 米，挡得住 1.5 米视线），
## 墙脚撒碎石。看得见的和挡得住的是同一组盒子。
func _add_ruin_wall(a: float, b: float, at: float, along_x: bool, rng: RandomNumberGenerator) -> void:
	var length := b - a
	if length < 1.5:
		return
	_sight_walls += 1
	var body := StaticBody3D.new()
	body.collision_layer = 1
	body.collision_mask = 0
	_parent().add_child(body)
	_box_bodies += 1
	var base_h := rng.randf_range(SIGHT_WALL_H_MIN, SIGHT_WALL_H_MAX)
	var tint := rng.randf_range(-0.03, 0.03)
	var col := Color(0.50 + tint, 0.48 + tint, 0.44 + tint)
	var mat := _material_for(col, _get_concrete(), _get_concrete_normal(),
		_get_concrete_rough(), 0.0, Vector3(4.0, base_h, SIGHT_WALL_T))
	var cursor := a
	while cursor < b - 0.01:
		var seg := minf(rng.randf_range(2.2, 4.2), b - cursor)
		if b - cursor - seg < 1.0:
			seg = b - cursor
		var h := maxf(2.05, base_h + rng.randf_range(-0.45, 0.5))
		var c := cursor + seg * 0.5
		var p := Vector3(c, h * 0.5 + 0.05, at) if along_x else Vector3(at, h * 0.5 + 0.05, c)
		var s := Vector3(seg, h, SIGHT_WALL_T) if along_x else Vector3(SIGHT_WALL_T, h, seg)
		var shape := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = s + Vector3(0.02, 0.02, 0.02)
		shape.shape = box
		shape.position = p
		body.add_child(shape)
		var mesh := BoxMesh.new()
		mesh.size = s + Vector3(0.02, 0.02, 0.02)
		_queue_merge(mesh, Transform3D(Basis(), p), mat)
		cursor += seg
	# 墙脚碎石只做视觉：碎到膝盖高，挡不住人也不挡视线。
	for i in 4:
		var t := rng.randf_range(0.0, 1.0)
		var side := 1.0 if rng.randf() < 0.5 else -1.0
		var off := side * (SIGHT_WALL_T * 0.5 + rng.randf_range(0.2, 0.7))
		var size := Vector3(rng.randf_range(0.25, 0.7), rng.randf_range(0.15, 0.4),
			rng.randf_range(0.25, 0.7))
		var rp := Vector3(lerpf(a, b, t), 0.05 + size.y * 0.5, at + off) if along_x \
			else Vector3(at + off, 0.05 + size.y * 0.5, lerpf(a, b, t))
		_add_mesh_box(rp, size, Color(0.34, 0.32, 0.29), _get_concrete(),
			_get_concrete_normal(), _get_concrete_rough(), -1.0, true)
	var mid := (a + b) * 0.5
	var center := Vector3(mid, 0.05, at) if along_x else Vector3(at, 0.05, mid)
	var foot := Vector3(length, 0.0, SIGHT_WALL_T) if along_x else Vector3(SIGHT_WALL_T, 0.0, length)
	var rect := Rect2(center.x - foot.x * 0.5, center.z - foot.z * 0.5, foot.x, foot.z)
	# 多登记一圈 1.1 米：后来摆的道具要离墙 1.9 米，否则它的掩体点会落在墙里。
	_prop_blocked.append(rect.grow(1.1))
	_sight_wall_rects.append(rect)
	# 掩体点只给两个立面（墙端那两个点面前是空的，AI 站过去等于送死）。
	var offs: Array[float] = [0.0]
	if length >= 8.0:
		offs = [-length * 0.28, length * 0.28]
	for along in offs:
		for sgn: float in [-1.0, 1.0]:
			var d := sgn * (SIGHT_WALL_T * 0.5 + 1.1)
			var cp := Vector3(mid + along, 0.05, at + d) if along_x \
				else Vector3(at + d, 0.05, mid + along)
			if not play_bounds.has_point(Vector2(cp.x, cp.z)):
				continue
			cover_points.append({"pos": cp, "block_center": center, "height": base_h, "src": "残墙"})


## 塌方堆：三层台阶 + 两块斜插的楼板 + 周边碎石，全部带碰撞（碎石只做视觉）。
## 底座固定 1.7 米：高于 1.5 米的视线采样，低于 2 米的导航净空过滤线——
## 再高的话烘焙会在盒子内部地面留下一圈走不到的孤岛。
func _add_collapse_mound(center: Vector3, size: Vector3, rng: RandomNumberGenerator) -> void:
	var base_y := 0.05
	var base_h := SIGHT_MOUND_BASE_H
	var base := Vector3(size.x, base_h, size.z)
	_add_box(Vector3(center.x, base_y + base_h * 0.5, center.z), base, Color(0.47, 0.45, 0.42),
		0.0, _get_concrete(), _get_concrete_normal(), _get_concrete_rough(), -1.0, true)
	# 中层：比底座小一圈，往一侧偏；顶层再小一圈。
	var mid_h := rng.randf_range(0.35, 0.5)
	var mid := Vector3(size.x * rng.randf_range(0.62, 0.75), mid_h, size.z * rng.randf_range(0.62, 0.75))
	var mid_pos := Vector3(center.x + rng.randf_range(-0.1, 0.1) * size.x,
		base_y + base_h + mid_h * 0.5, center.z + rng.randf_range(-0.1, 0.1) * size.z)
	_add_box(mid_pos, mid, Color(0.43, 0.41, 0.38), 0.0, _get_concrete(),
		_get_concrete_normal(), _get_concrete_rough(), -1.0, true)
	var top_h := maxf(0.25, size.y - base_h - mid_h)
	var top := Vector3(size.x * rng.randf_range(0.34, 0.5), top_h, size.z * rng.randf_range(0.34, 0.5))
	var top_pos := Vector3(mid_pos.x + rng.randf_range(-0.08, 0.08) * size.x,
		base_y + base_h + mid_h + top_h * 0.5, mid_pos.z + rng.randf_range(-0.08, 0.08) * size.z)
	_add_box(top_pos, top, Color(0.40, 0.38, 0.35), 0.0, _get_concrete(),
		_get_concrete_normal(), _get_concrete_rough(), -1.0, true)
	# 两块斜插的楼板：一块顺长边搭在堆顶，一块横着戳在侧面。
	for i in 2:
		var along_long := i == 0
		var slab := Vector3(size.x * rng.randf_range(0.42, 0.55), 0.24,
			size.z * rng.randf_range(0.5, 0.62)) if along_long else \
			Vector3(size.x * rng.randf_range(0.5, 0.62), 0.24, size.z * rng.randf_range(0.42, 0.55))
		var tilt := rng.randf_range(0.32, 0.5) * (1.0 if rng.randf() < 0.5 else -1.0)
		var slab_rot := Vector3(tilt, 0.0, rng.randf_range(-0.12, 0.12)) if along_long \
			else Vector3(rng.randf_range(-0.12, 0.12), 0.0, tilt)
		var slab_y := base_y + base_h + mid_h + 0.15 if along_long else base_y + base_h * 0.75
		_add_tilted_slab(Vector3(center.x + rng.randf_range(-0.12, 0.12) * size.x, slab_y,
			center.z + rng.randf_range(-0.12, 0.12) * size.z), slab, slab_rot,
			Color(0.44, 0.42, 0.39))
	# 周边碎石：压在底座外沿 0.6 米以内，把方盒子的轮廓打碎。
	for i in 16:
		var edge := rng.randi_range(0, 3)
		var t := rng.randf_range(-0.5, 0.5)
		var out := rng.randf_range(-0.25, 0.6)
		var off := Vector3.ZERO
		match edge:
			0:
				off = Vector3(t * size.x, 0.0, size.z * 0.5 + out)
			1:
				off = Vector3(t * size.x, 0.0, -size.z * 0.5 - out)
			2:
				off = Vector3(size.x * 0.5 + out, 0.0, t * size.z)
			_:
				off = Vector3(-size.x * 0.5 - out, 0.0, t * size.z)
		var s := Vector3(rng.randf_range(0.3, 1.0), rng.randf_range(0.18, 0.5),
			rng.randf_range(0.3, 1.0))
		_add_mesh_box(Vector3(center.x + off.x, base_y + s.y * 0.5, center.z + off.z), s,
			Color(0.38, 0.36, 0.33), _get_concrete(), _get_concrete_normal(), _get_concrete_rough(),
			-1.0, true)
	_sight_mounds += 1
	_register_cover(Vector3(center.x, base_y, center.z), size, "塌方堆")
	var rect := Rect2(center.x - size.x * 0.5, center.z - size.z * 0.5, size.x, size.z)
	_prop_blocked.append(rect.grow(1.1))
	_sight_solids.append(rect)


## 带任意朝向的实心板（塌方堆上斜插的楼板用）。视觉件照样进合批。
func _add_tilted_slab(pos: Vector3, size: Vector3, rot: Vector3, color: Color) -> void:
	var body := StaticBody3D.new()
	body.position = pos
	body.rotation = rot
	body.collision_layer = 1
	body.collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	body.add_child(shape)
	_parent().add_child(body)
	_box_bodies += 1
	var mesh := BoxMesh.new()
	mesh.size = size
	_queue_merge(mesh, Transform3D(Basis.from_euler(rot), pos),
		_material_for(color, _get_concrete(), _get_concrete_normal(), _get_concrete_rough(), 0.0, size, -1.0, true))


func _add_street_props(rng: RandomNumberGenerator) -> void:
	# 烧毁公交车作为主街地标，位置随机落在中段；塌方堆摆好之后要挑空位。
	for attempt in 24:
		var bus_z := rng.randf_range(-45.0, 50.0)
		if _prop_site_free(Rect2(3.7 - 1.3, bus_z - 5.8, 2.6, 11.6)):
			_add_bus_ruin(Vector3(3.7, 0.05, bus_z))
			break

	# 10 辆烧毁车辆：主街和横街各占一部分，不再固定四个坐标。
	var cars := 0
	var attempts := 0
	while cars < 10 and attempts < 200:
		attempts += 1
		var p := _random_street_point(rng)
		var along_z := rng.randf() < 0.5
		var size := Vector3(1.85, 0.8, 4.6) if along_z else Vector3(4.6, 0.8, 1.85)
		var rect := Rect2(p.x - size.x * 0.5, p.z - size.z * 0.5, size.x, size.z)
		if not _prop_site_free(rect):
			continue
		_add_wreck_car(Vector3(p.x, 0.05, p.z), along_z)
		cars += 1

	# 沙袋：可重试放置，保证实际数量；街头掩体以沙袋为主。
	var sandbags := 0
	attempts = 0
	while sandbags < 10 and attempts < 240:
		attempts += 1
		var p := _random_street_point(rng)
		var along_z := rng.randf() < 0.5
		var size := Vector3(0.7, 0.7, 3.6) if along_z else Vector3(3.6, 0.7, 0.7)
		var rect := Rect2(p.x - size.x * 0.5, p.z - size.z * 0.5, size.x, size.z)
		if not _prop_site_free(rect):
			continue
		_add_sandbags(Vector3(p.x, 0.05, p.z), along_z)
		sandbags += 1

	# 四个路口外侧再各摆一组沙袋，给开阔路口提供可用的低掩体。
	for sx: float in [-1.0, 1.0]:
		for sz: float in [-1.0, 1.0]:
			var bp := Vector3(sx * (STREET_HALF + 3.2), 0.05, sz * (CROSS_HALF + 3.2))
			var brect := Rect2(bp.x - 0.5, bp.z - 1.8, 1.0, 3.6)
			if _prop_site_free(brect):
				_add_sandbags(bp, true)

	var barriers := 0
	attempts = 0
	while barriers < 5 and attempts < 120:
		attempts += 1
		var p := _random_street_point(rng)
		var rect := Rect2(p.x - 2.3, p.z - 0.5, 4.6, 1.0)
		if _prop_site_free(rect):
			_add_concrete_barrier(Vector3(p.x, 0.05, p.z))
			barriers += 1

	# 街边花坛：0.55 米矮掩体，比沙袋(0.7)/路障(0.9)/车(0.8)低一档，补足蹲姿掩体。
	var planters := 0
	attempts = 0
	while planters < 8 and attempts < 240:
		attempts += 1
		var p := _random_street_point(rng)
		var along_z := rng.randf() < 0.5
		var size := Vector3(0.8, 0.55, 2.4) if along_z else Vector3(2.4, 0.55, 0.8)
		var rect := Rect2(p.x - size.x * 0.5, p.z - size.z * 0.5, size.x, size.z)
		if not _prop_site_free(rect):
			continue
		_add_planter_trough(Vector3(p.x, 0.05, p.z), along_z)
		planters += 1

	# 燃烧油桶：随机散布在主街/横街，别全挤在中心。
	for i in 10:
		var p := _random_street_point(rng)
		var rect := Rect2(p.x - 0.8, p.z - 0.8, 1.6, 1.6)
		if not _prop_site_free(rect):
			continue
		_add_burning_barrel(Vector3(p.x, 0.15, p.z))
		_add_scorch(Vector3(p.x, 0.10, p.z), rng.randf_range(1.3, 2.2))

	# 路灯沿主街和横街随机间隔排布，间距比旧版大，照亮整条街谷又不挡路。
	var z := -PLAY_HALF_Z + 8.0
	while z < PLAY_HALF_Z - 8.0:
		var side := 1.0 if rng.randf() < 0.5 else -1.0
		var lx := side * (STREET_HALF + WALK_W * 0.5 + rng.randf_range(-0.25, 0.25))
		var lz := z + rng.randf_range(-2.0, 2.0)
		var p := Vector3(lx, WALK_H, lz)
		if not _point_in_spawn_reserve(Vector2(p.x, p.z)):
			_add_street_light(p, 6.0)
			_prop_blocked.append(Rect2(p.x - 0.5, p.z - 0.5, 1.0, 1.0))
		z += rng.randf_range(14.0, 16.0)
	var cross_light_span := PLAY_HALF_X * 2.0 - 28.0
	for i in 8:
		var x := -PLAY_HALF_X + 14.0 + cross_light_span * float(i) / 7.0 \
			+ rng.randf_range(-2.0, 2.0)
		var zside := 1.0 if i % 2 == 0 else -1.0
		var p := Vector3(x, WALK_H, zside * (CROSS_HALF + WALK_W * 0.5))
		_add_street_light(p, 5.6)
		_prop_blocked.append(Rect2(p.x - 0.5, p.z - 0.5, 1.0, 1.0))

	_add_rubble(rng)


## 路灯只在夜间点亮：白天 light_energy=0，灯头自发光也隐藏。
func _add_street_light(pos: Vector3, pole_h: float) -> void:
	_add_pole(pos, pole_h)
	var head := pos + Vector3(0, pole_h - 0.4, 0)
	var light := _add_lamp(head, Color(1.0, 0.83, 0.55), 1.4, 15.0, false)
	light.add_to_group("street_lights")
	light.set_meta("night_energy", 1.4)
	light.light_energy = 0.0
	var lamp_head := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(0.34, 0.16, 0.34)
	lamp_head.mesh = box
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.86, 0.82, 0.7)
	mat.emission_enabled = true
	mat.emission = Color(1.0, 0.86, 0.56)
	mat.emission_energy_multiplier = 2.2
	lamp_head.material_override = mat
	lamp_head.position = head
	lamp_head.visible = false
	lamp_head.add_to_group("street_light_heads")
	add_child(lamp_head)


func _random_street_point(rng: RandomNumberGenerator) -> Vector3:
	# 65% 落在主街，其余落在横街；两端留出出生清空区余量。
	if rng.randf() < 0.65:
		return Vector3(rng.randf_range(-STREET_HALF + 1.0, STREET_HALF - 1.0), 0.05,
			rng.randf_range(-PLAY_HALF_Z + 8.0, PLAY_HALF_Z - 18.0))
	return Vector3(rng.randf_range(-PLAY_HALF_X + 6.0, PLAY_HALF_X - 6.0), 0.05,
		rng.randf_range(-CROSS_HALF + 1.0, CROSS_HALF - 1.0))


func _add_wreck_car(pos: Vector3, along_z: bool) -> void:
	# 尺寸按现实轿车：约 4.6×1.85×1.45 米；车身碰撞顶面 0.8 米，车顶只做观感。
	var body_size := Vector3(1.85, 0.8, 4.6) if along_z else Vector3(4.6, 0.8, 1.85)
	var cabin_size := Vector3(1.65, 0.6, 2.3) if along_z else Vector3(2.3, 0.6, 1.65)
	_add_box(pos + Vector3(0, 0.4, 0), body_size, Color(0.16, 0.15, 0.14),
		0.0, _get_metal_color(), _get_metal_normal(), _get_metal_rough())
	_add_mesh_box(pos + Vector3(0, 1.1, 0), cabin_size, Color(0.07, 0.08, 0.09))
	_register_cover(pos, body_size, "烧毁汽车")
	_register_prop(pos, body_size)


func _add_bus_ruin(pos: Vector3) -> void:
	# 现实城市公交约 11.5×2.55×3.0 米；旧版 9 米车体明显偏短。
	var body_size := Vector3(2.55, 3.0, 11.5)
	_add_box(pos + Vector3(0, 1.5, 0), body_size, Color(0.10, 0.10, 0.10),
		0.0, _get_metal_color(), _get_metal_normal(), _get_metal_rough())
	_add_mesh_box(pos + Vector3(0, 3.08, 0), Vector3(2.35, 0.16, 10.9), Color(0.14, 0.13, 0.12))
	for side: float in [-1.0, 1.0]:
		_add_mesh_box(pos + Vector3(side * 1.29, 2.0, 0), Vector3(0.05, 0.9, 9.4),
			Color(0.05, 0.07, 0.08))
	_register_cover(pos, body_size, "烧毁公交")
	_register_prop(pos, body_size)


func _add_sandbags(pos: Vector3, along_z: bool) -> void:
	var size := Vector3(0.7, 0.7, 3.6) if along_z else Vector3(3.6, 0.7, 0.7)
	_add_box(pos + Vector3(0, 0.35, 0), size, Color(0.36, 0.33, 0.24),
		0.0, _get_concrete(), _get_concrete_normal(), _get_concrete_rough())
	# 顶排小袋只做观感，避免再增加一整排碰撞体。
	var top := Vector3(0.55, 0.28, 0.55)
	var n := 6
	for i in n:
		var t := (float(i) + 0.5) / float(n) - 0.5
		var off := Vector3(0, 0.78, t * 3.1) if along_z else Vector3(t * 3.1, 0.78, 0)
		_add_mesh_box(pos + off, top, Color(0.42, 0.38, 0.27))
	_register_cover(pos, size, "沙袋")
	_register_prop(pos, size)


func _add_concrete_barrier(pos: Vector3) -> void:
	var size := Vector3(4.6, 0.9, 0.7)
	_add_box(pos + Vector3(0, 0.45, 0), size, Color(0.55, 0.53, 0.49),
		0.0, _get_concrete(), _get_concrete_normal(), _get_concrete_rough())
	_register_cover(pos, size, "混凝土路障")
	_register_prop(pos, size)


func _add_burning_barrel(pos: Vector3) -> void:
	var root := Node3D.new()
	root.position = pos
	add_child(root)

	var body := StaticBody3D.new()
	body.collision_layer = 1
	body.collision_mask = 0
	root.add_child(body)
	var shape := CollisionShape3D.new()
	var cyl := CylinderShape3D.new()
	cyl.radius = 0.36
	cyl.height = 0.95
	shape.shape = cyl
	shape.position = Vector3(0, 0.475, 0)
	body.add_child(shape)

	var mesh := MeshInstance3D.new()
	var barrel := CylinderMesh.new()
	barrel.top_radius = 0.34
	barrel.bottom_radius = 0.38
	barrel.height = 0.95
	mesh.mesh = barrel
	mesh.position = Vector3(0, 0.475, 0)
	mesh.material_override = _material_for(Color(0.19, 0.16, 0.13), _get_metal_color(),
		_get_metal_normal(), _get_metal_rough(), 0.0, Vector3(0.72, 0.95, 0.72))
	root.add_child(mesh)
	# 顶部发光面代替粒子火焰：正式关卡里几十团烟会拖慢导航和渲染。
	var glow := MeshInstance3D.new()
	var disc := CylinderMesh.new()
	disc.top_radius = 0.3
	disc.bottom_radius = 0.3
	disc.height = 0.05
	glow.mesh = disc
	glow.position = Vector3(0, 0.99, 0)
	var glow_mat := StandardMaterial3D.new()
	glow_mat.albedo_color = Color(0.8, 0.3, 0.05)
	glow_mat.emission_enabled = true
	glow_mat.emission = Color(1.0, 0.4, 0.08)
	glow_mat.emission_energy_multiplier = 2.4
	glow.material_override = glow_mat
	root.add_child(glow)

	var light := OmniLight3D.new()
	light.position = Vector3(0, 1.5, 0)
	light.light_color = Color(1.0, 0.45, 0.12)
	light.light_energy = 1.8
	light.omni_range = 7.0
	light.shadow_enabled = false
	root.add_child(light)
	_box_bodies += 1
	_register_prop(pos, Vector3(1.0, 1.0, 1.0))


func _add_rubble(rng: RandomNumberGenerator) -> void:
	# 碎石铺满整张地图，只有大块挂碰撞；小块纯视觉，避免刚体数量失控。
	for i in 150:
		var x := rng.randf_range(-PLAY_HALF_X + 2.0, PLAY_HALF_X - 2.0)
		var z := rng.randf_range(-PLAY_HALF_Z + 2.0, PLAY_HALF_Z - 2.0)
		if _point_in_spawn_reserve(Vector2(x, z)):
			continue
		if _point_in_building(x, z, 0.5):
			continue
		if _point_in_prop(x, z, 0.2):
			continue
		var size := Vector3(rng.randf_range(0.2, 1.1), rng.randf_range(0.15, 0.55),
			rng.randf_range(0.2, 1.1))
		var pos := Vector3(x, 0.06 + size.y * 0.5, z)
		var col := Color(0.26, 0.24, 0.21) if i % 3 == 0 else Color(0.34, 0.32, 0.29)
		if maxf(size.x, size.z) >= 0.85:
			_add_box(pos, size, col, 0.0, _get_concrete(),
				_get_concrete_normal(), _get_concrete_rough())
			_prop_blocked.append(Rect2(x - size.x * 0.5, z - size.z * 0.5, size.x, size.z))
		else:
			_add_mesh_box(pos, size, col)


## 地面焦痕只做视觉，不挂碰撞；放在燃烧油桶和烧毁车辆下面。
func _add_scorch(pos: Vector3, side: float) -> void:
	_add_mesh_box(pos, Vector3(side * 2.0, 0.02, side * 2.0), Color(0.055, 0.052, 0.05))


## 与 _add_cover_block 同一套偏移，但只登记掩体点，不重复摆方块。
func _register_cover(center: Vector3, size: Vector3, src := "障碍") -> void:
	for off: Vector3 in [
		Vector3(size.x * 0.5 + 1.1, 0, 0), Vector3(-size.x * 0.5 - 1.1, 0, 0),
		Vector3(0, 0, size.z * 0.5 + 1.1), Vector3(0, 0, -size.z * 0.5 - 1.1),
	]:
		var p := center + off
		p.y = 0.05
		if not play_bounds.has_point(Vector2(p.x, p.z)):
			continue
		cover_points.append({
			"pos": p,
			"block_center": Vector3(center.x, 0.05, center.z),
			"height": size.y,
			"src": src,
		})


func _register_prop(center: Vector3, size: Vector3) -> void:
	_prop_blocked.append(Rect2(center.x - size.x * 0.5, center.z - size.z * 0.5,
		size.x, size.z))


func _set_enemy_spawns(rng: RandomNumberGenerator) -> void:
	# 30~40 个点随机散布在主街、横街、巷道和楼体外圈；
	# 点与点 ≥8 米，离合作出生点 ≥45 米，避开楼体、道具和 PVP 出生点。
	# 地图扩大后敌人点同步增加，否则大城区会显得空。
	var pts: Array[Vector3] = []
	var target := rng.randi_range(_enemy_spawn_min, _enemy_spawn_max)
	var attempts := 0
	while pts.size() < target and attempts < target * 400:
		attempts += 1
		var x := rng.randf_range(play_bounds.position.x + 1.5, play_bounds.end.x - 1.5)
		var z := rng.randf_range(play_bounds.position.y + 1.5, play_bounds.end.y - 1.5)
		_try_enemy_spawn(pts, Vector3(x, 0.1, z))

	# 随机采样偶尔会卡在空洞位置，最后用 10 米网格兜底。
	if pts.size() < _enemy_spawn_min:
		var gx := play_bounds.position.x + 5.0
		while gx <= play_bounds.end.x - 5.0 and pts.size() < _enemy_spawn_min:
			var gz := play_bounds.position.y + 5.0
			while gz <= play_bounds.end.y - 5.0 and pts.size() < _enemy_spawn_min:
				_try_enemy_spawn(pts, Vector3(gx, 0.1, gz))
				gz += 10.0
			gx += 10.0
	enemy_spawns = pts


func _try_enemy_spawn(pts: Array[Vector3], p: Vector3) -> bool:
	if not play_bounds.has_point(Vector2(p.x, p.z)):
		return false
	if p.distance_to(player_spawn) < 45.0:
		return false
	for s in pvp_spawns:
		if Vector2(p.x, p.z).distance_to(Vector2(s.x, s.z)) < 10.0:
			return false
	if _point_in_building(p.x, p.z, 0.8):
		return false
	if _point_in_prop(p.x, p.z, 0.7):
		return false
	for q in pts:
		if Vector2(p.x, p.z).distance_to(Vector2(q.x, q.z)) < 8.0:
			return false
	pts.append(p)
	return true


func _add_forest(rng: RandomNumberGenerator) -> void:
	var tree_count := _tree_count
	# 低画质：树减到 45%（最少 80 棵）。树是图上数量最多的实例，虽然用了
	# MultiMesh，但每棵仍占一次 cluster 与阴影判定；这是最不伤观感的省法。
	if GameState.quality_is_low():
		tree_count = maxi(80, int(float(_tree_count) * 0.45))
	var trunk_mesh := CylinderMesh.new()
	trunk_mesh.top_radius = 0.42
	trunk_mesh.bottom_radius = 0.58
	trunk_mesh.height = 1.0
	trunk_mesh.radial_segments = 6
	trunk_mesh.rings = 1
	var canopy_mesh := SphereMesh.new()
	canopy_mesh.radius = 0.5
	canopy_mesh.height = 1.0
	canopy_mesh.radial_segments = 7
	canopy_mesh.rings = 4

	var trunk_mat := StandardMaterial3D.new()
	trunk_mat.albedo_color = Color(0.20, 0.16, 0.12)
	trunk_mat.roughness = 1.0
	var canopy_mat := StandardMaterial3D.new()
	# 顶点色只做同一批树冠的明暗差，材质仍然只有一份。
	canopy_mat.albedo_color = Color(0.16, 0.22, 0.13)
	canopy_mat.roughness = 1.0
	canopy_mat.vertex_color_use_as_albedo = true

	var trunk_xforms: Array[Transform3D] = []
	var canopy_xforms: Array[Transform3D] = []
	var canopy_colors: Array[Color] = []
	var body := StaticBody3D.new()
	body.name = "ForestCollision"
	body.collision_layer = 1
	body.collision_mask = 0
	add_child(body)

	var made := 0
	var attempts := 0
	while made < tree_count and attempts < tree_count * 40:
		attempts += 1
		var x := rng.randf_range(-PLAY_HALF_X - 30.0, PLAY_HALF_X + 30.0)
		var z := rng.randf_range(-PLAY_HALF_Z - 30.0, PLAY_HALF_Z + 30.0)
		var outside := _outside_distance(Vector2(x, z))
		# 1~26 米宽的树线：进林子才会被越界惩罚，视觉上又挡得住地平线。
		if outside < 1.0 or outside > 26.0:
			continue
		var h := rng.randf_range(5.0, 9.0)
		var trunk_r := rng.randf_range(0.18, 0.30)
		var rot := rng.randf_range(0.0, TAU)
		var base_y := -0.1
		var trunk_basis := Basis(Vector3.UP, rot).scaled(Vector3(trunk_r * 2.0, h, trunk_r * 2.0))
		trunk_xforms.append(Transform3D(trunk_basis, Vector3(x, base_y + h * 0.5, z)))

		var canopy_d := rng.randf_range(3.5, 6.0)
		var canopy_basis := Basis(Vector3.UP, rot).scaled(
			Vector3(canopy_d, canopy_d * 0.9, canopy_d))
		canopy_xforms.append(Transform3D(canopy_basis,
			Vector3(x, base_y + h * 0.78, z)))
		canopy_colors.append(Color(0.13, 0.19, 0.11).lerp(Color(0.23, 0.29, 0.15), rng.randf()))

		# 树干碰撞共用一个刚体：400 个形状比 400 个节点省得多。
		var shape := CollisionShape3D.new()
		var cyl := CylinderShape3D.new()
		cyl.radius = trunk_r
		cyl.height = h
		shape.shape = cyl
		shape.position = Vector3(x, base_y + h * 0.5, z)
		body.add_child(shape)
		made += 1

	var trunk_mm := MultiMesh.new()
	trunk_mm.transform_format = MultiMesh.TRANSFORM_3D
	trunk_mm.mesh = trunk_mesh
	trunk_mm.instance_count = trunk_xforms.size()
	for i in trunk_xforms.size():
		trunk_mm.set_instance_transform(i, trunk_xforms[i])
	var trunk_node := MultiMeshInstance3D.new()
	trunk_node.name = "ForestTrunks"
	trunk_node.multimesh = trunk_mm
	trunk_node.material_override = trunk_mat
	add_child(trunk_node)

	var canopy_mm := MultiMesh.new()
	canopy_mm.transform_format = MultiMesh.TRANSFORM_3D
	canopy_mm.use_colors = true
	canopy_mm.mesh = canopy_mesh
	canopy_mm.instance_count = canopy_xforms.size()
	for i in canopy_xforms.size():
		canopy_mm.set_instance_transform(i, canopy_xforms[i])
		canopy_mm.set_instance_color(i, canopy_colors[i])
	var canopy_node := MultiMeshInstance3D.new()
	canopy_node.name = "ForestCanopies"
	canopy_node.multimesh = canopy_mm
	canopy_node.material_override = canopy_mat
	add_child(canopy_node)

	# 树线外的深色远景剪影；不挂碰撞，只负责挡住虚空。
	for i in 26:
		var ang := TAU * float(i) / 26.0
		var rad := PLAY_HALF_Z + 60.0 + rng.randf_range(-10.0, 18.0)
		var bh := rng.randf_range(10.0, 24.0)
		_add_mesh_box(Vector3(cos(ang) * rad, bh * 0.5 - 0.1, sin(ang) * rad * 1.15),
			Vector3(rng.randf_range(10.0, 20.0), bh, rng.randf_range(10.0, 20.0)),
			Color(0.10, 0.11, 0.11))


func _outside_distance(p: Vector2) -> float:
	var dx := maxf(maxf(play_bounds.position.x - p.x, 0.0), p.x - play_bounds.end.x)
	var dz := maxf(maxf(play_bounds.position.y - p.y, 0.0), p.y - play_bounds.end.y)
	return sqrt(dx * dx + dz * dz)


func _spawn_reserves() -> Array[Rect2]:
	var out: Array[Rect2] = []
	out.append(SPAWN_CLEAR_SOUTH)
	out.append(SPAWN_CLEAR_NORTH)
	return out


func _road_rects() -> Array[Rect2]:
	var out: Array[Rect2] = []
	out.append(Rect2(-STREET_HALF - WALK_W, -PLAY_HALF_Z,
		(STREET_HALF + WALK_W) * 2.0, PLAY_HALF_Z * 2.0))
	out.append(Rect2(-PLAY_HALF_X, -CROSS_HALF - WALK_W,
		PLAY_HALF_X * 2.0, (CROSS_HALF + WALK_W) * 2.0))
	return out


func _point_in_spawn_reserve(p: Vector2) -> bool:
	for reserve in _spawn_reserves():
		if reserve.has_point(p):
			return true
	return false


func _point_in_building(x: float, z: float, pad := 0.0) -> bool:
	for b in buildings:
		if _building_rect(b).grow(pad).has_point(Vector2(x, z)):
			return true
	return false


func _point_in_prop(x: float, z: float, pad := 0.0) -> bool:
	for r in _prop_blocked:
		if r.grow(pad).has_point(Vector2(x, z)):
			return true
	return false


func _prop_site_free(rect: Rect2) -> bool:
	if not play_bounds.grow(-1.0).encloses(rect):
		return false
	for reserve in _spawn_reserves():
		if rect.grow(1.0).intersects(reserve):
			return false
	for b in buildings:
		if rect.grow(0.8).intersects(_building_rect(b)):
			return false
	for r in _prop_blocked:
		if rect.grow(0.8).intersects(r):
			return false
	return true


## 基类的 _add_cover_block 用 144 米边界钳制掩体点；本图只有 100×140，
## 不改成 play_bounds 的话小地图上会散出一堆地图外的幽灵掩体。
func _add_cover_block(pos: Vector3, size: Vector3) -> void:
	_add_box(pos, size, Color(0.92, 0.88, 0.82), 0.0, _get_wood_color(),
		_get_wood_normal(), _get_wood_rough())
	var offsets := [
		Vector3(size.x * 0.5 + 1.1, 0, 0), Vector3(-size.x * 0.5 - 1.1, 0, 0),
		Vector3(0, 0, size.z * 0.5 + 1.1), Vector3(0, 0, -size.z * 0.5 - 1.1),
	]
	var block_center := _to_world(pos)
	for off in offsets:
		var p: Vector3 = pos + off
		p.y = 0.05
		var wp := _to_world(p)
		if not play_bounds.has_point(Vector2(wp.x, wp.z)):
			continue
		cover_points.append({
			"pos": wp,
			"block_center": block_center,
			"height": size.y,
			"src": "室内木箱",
		})


## 多个彼此独立的小盒共用一个 StaticBody3D（挂多个 CollisionShape3D）。
## 碰撞/视觉形状仍与 _add_box 一致（各轴 +0.02 膨胀），只是把女儿墙、屋顶沙袋
## 这类「一栋楼四五个小刚体」收成 1 个刚体，减少 StaticBody3D 与碰撞对。
func _add_box_group(parts: Array, force_surface := false) -> void:
	if parts.is_empty():
		return
	var first_pos: Vector3 = parts[0][0]
	var body := StaticBody3D.new()
	body.position = first_pos
	body.collision_layer = 1
	body.collision_mask = 0
	for part: Array in parts:
		var pos: Vector3 = part[0]
		var size: Vector3 = part[1]
		var col: Color = part[2]
		var shape := CollisionShape3D.new()
		var box_shape := BoxShape3D.new()
		box_shape.size = size + Vector3(0.02, 0.02, 0.02)
		shape.shape = box_shape
		shape.position = pos - first_pos
		body.add_child(shape)
		var box_mesh := BoxMesh.new()
		box_mesh.size = size + Vector3(0.02, 0.02, 0.02)
		var mat := _material_for(col, _get_concrete(), _get_concrete_normal(),
			_get_concrete_rough(), 0.0, size, -1.0, force_surface)
		_queue_merge(box_mesh, Transform3D(Basis(), pos), mat)
	_box_bodies += parts.size()
	_parent().add_child(body)


## 广场钟楼：三级收分方塔 + 四向钟盘 + 塔尖红灯，约 11.7 米高，城区最醒目的地标。
## 基座 1.2 米高、3.2 米宽，南来北往都能拿它当高掩体；塔身以上都不参与碰撞以外的玩法逻辑。
func _add_clock_tower(pos: Vector3) -> void:
	var concrete := Color(0.56, 0.53, 0.47)
	_add_box(pos + Vector3(0, 0.6, 0), Vector3(3.2, 1.2, 3.2), concrete, 0.0,
		_get_concrete(), _get_concrete_normal(), _get_concrete_rough())
	_add_box(pos + Vector3(0, 4.2, 0), Vector3(2.3, 6.0, 2.3), concrete, 0.0,
		_get_concrete(), _get_concrete_normal(), _get_concrete_rough())
	_add_box(pos + Vector3(0, 8.1, 0), Vector3(2.9, 1.8, 2.9), concrete, 0.0,
		_get_concrete(), _get_concrete_normal(), _get_concrete_rough())
	_add_mesh_box(pos + Vector3(0, 9.6, 0), Vector3(3.3, 0.35, 3.3), Color(0.28, 0.25, 0.22))
	_add_mesh_box(pos + Vector3(0, 10.2, 0), Vector3(1.6, 0.9, 1.6), Color(0.31, 0.28, 0.25))
	_add_mesh_box(pos + Vector3(0, 11.0, 0), Vector3(0.14, 1.0, 0.14), Color(0.20, 0.19, 0.18))
	# 四面钟盘：白盘、金边、时针分针都合进静态合批，不额外留 MeshInstance。
	var face_mat := _material_for(Color(0.90, 0.86, 0.72), null, null, null, 0.0, Vector3.ONE * 0.5)
	var rim_mat := _material_for(Color(0.25, 0.22, 0.18), null, null, null, 0.0, Vector3.ONE * 0.5)
	var hand_mat := _material_for(Color(0.08, 0.08, 0.08), null, null, null, 0.0, Vector3.ONE * 0.5)
	for i in 4:
		var ang := PI * 0.5 * float(i)
		var dir := Vector3(sin(ang), 0.0, cos(ang))
		var cpos := pos + Vector3(0, 8.1, 0) + dir * 1.19
		var basis := Basis(Vector3(0, 1, 0), ang) * Basis(Vector3(1, 0, 0), PI * 0.5)
		var disc := CylinderMesh.new()
		disc.top_radius = 0.52
		disc.bottom_radius = 0.52
		disc.height = 0.06
		disc.radial_segments = 18
		_queue_merge(disc, Transform3D(basis, cpos), face_mat)
		var rim_disc := CylinderMesh.new()
		rim_disc.top_radius = 0.60
		rim_disc.bottom_radius = 0.60
		rim_disc.height = 0.04
		rim_disc.radial_segments = 18
		_queue_merge(rim_disc, Transform3D(basis, cpos - dir * 0.02), rim_mat)
		for h in 2:
			var hlen := 0.36 if h == 0 else 0.22
			var hand := BoxMesh.new()
			hand.size = Vector3(0.055, hlen, 0.03)
			var hand_basis := basis * Basis(Vector3(0, 0, 1), 0.55 if h == 0 else -1.35)
			_queue_merge(hand, Transform3D(hand_basis,
				cpos + dir * 0.05 + hand_basis.y * hlen * 0.32), hand_mat)
	_add_lamp(pos + Vector3(0, 11.65, 0), Color(1.0, 0.20, 0.12), 1.2, 11.0, false)
	_register_cover(pos, Vector3(3.2, 1.2, 3.2), "钟楼")
	_register_prop(pos, Vector3(3.4, 0.0, 3.4))


## 0.55 米高的街边/广场花坛：水泥槽 + 土面 + 三丛灌木。低一档的可蹲掩体。
func _add_planter_trough(pos: Vector3, along_z: bool) -> void:
	var size := Vector3(0.8, 0.55, 2.4) if along_z else Vector3(2.4, 0.55, 0.8)
	_add_box(pos + Vector3(0, 0.275, 0), size, Color(0.52, 0.50, 0.45), 0.0,
		_get_concrete(), _get_concrete_normal(), _get_concrete_rough())
	_add_mesh_box(pos + Vector3(0, 0.565, 0), Vector3(size.x - 0.14, 0.05, size.z - 0.14),
		Color(0.17, 0.14, 0.10))
	for i in 3:
		var t := (float(i) - 1.0) * 0.62
		var off := Vector3(0, 0.72, t) if along_z else Vector3(t, 0.72, 0)
		_add_mesh_box(pos + off, Vector3(0.44, 0.34, 0.44),
			Color(0.20, 0.28, 0.17) if i % 2 == 0 else Color(0.24, 0.31, 0.18))
		_add_mesh_box(pos + off + Vector3(0, 0.21, 0), Vector3(0.16, 0.10, 0.16),
			Color(0.60, 0.46, 0.30))
	_register_cover(pos, size, "花坛")
	_register_prop(pos, size)

class_name LevelBuilder
extends NavigationRegion3D

## 程序化大城区：24×24 瓦片网格（每片 12 米，288×288 米）。街道每 4 格一条（12 米宽），
## 把地图切成 6×6 个 36×36 米的街区；楼贴着人行道退界排满，看起来才像镇子。
## 随机生成民居/店铺/仓库/公寓四类楼，外加广场、停车场、人行道与街道杂物，
## 并收集 AI 可用的掩体点与家具障碍。

const GRID := 24
const TILE := 12.0
# 地图半边长：-144 ~ +144。
const EXTENT := GRID * 0.5 * TILE
# 街道占 1 格、街区占连续 3 格，每 4 格重复一次；街区 36×36 米。
const STREET_EVERY := 4
const BLOCK_TILES := STREET_EVERY - 1
const BLOCK_SPAN := TILE * BLOCK_TILES
# 楼体退界至少盖住 2.5 米人行道，楼基不会压到路缘；上限 3 米保持沿街立面紧凑。
const BLOCK_MARGIN_MIN := 2.5
const BLOCK_MARGIN_MAX := 3.0
# 静态刚体上限；家具是装饰件，接近上限时先少摆家具，不减少楼。
const STATIC_BODY_LIMIT := 2000
# 真窗会把每面外墙拆成若干段，盒子数上涨；家具预算同步上调，避免房子变大反而没家具。
const FURNITURE_BODY_BUDGET := 2600
# 室内顶灯：每层两盏，够亮到看清门和楼梯，又不用开阴影。
const ROOM_LIGHT_ENERGY := 3.2
const ROOM_LIGHT_RANGE := 14.0
const LAMP_WARM := Color(1.0, 0.88, 0.7)

# 真实尺度（米）：层高 3.0 = 净高 2.8 + 楼板 0.2。民居/店铺/公寓统一按住宅层高，
# 仓库仍是单层挑高 5.5。
const FLOOR_H := 3.0
const APT_FLOOR_H := 3.0
const WAREHOUSE_H := 5.5
# 墙厚：外墙 0.24（含抹灰层），内隔墙 0.12。墙中心线放在楼体轮廓内侧半个墙厚处，
# 所以 buildings 里的 size 仍然是"外墙外皮"的尺寸——重叠检测和 AI 的楼体判定不用改语义。
const WALL_T := 0.24
const WALL_T_IN := 0.12
# 门窗洞口：门扇 0.9×2.05、入户门扇 1.0×2.1、窗 1.2×1.5（窗台 0.9、窗顶 2.4、过梁 0.35）。
# DOOR_W / DOOR_HEAD 是"结构洞口"而不是门扇尺寸，这是被导航逼出来的：
# navmesh 用 agent_radius=0.5 / agent_height=2.0 / cell=0.25 烘焙，Recast 两侧各腐蚀
# 0.5 米、按 0.25 米量化高度，实测（dev/reshape_nav_test）"门外→室内"连通的楼栋数：
#   1.2×2.1 → 11/26，1.4×2.2 → 20/26，1.6×2.2 → 26/26（与旧版 1.8×2.2 持平）。
# 所以洞口留 1.6×2.2（双扇：母扇 0.9/1.0 + 子扇 0.6），通行净宽 1.6 米远超 0.9 米的硬要求。
const DOOR_W := 1.6
const DOOR_HEAD := 2.2
const ENTRY_W := 1.6
const ENTRY_HEAD := 2.2
const DOOR_LEAF_W := 0.9
const ENTRY_LEAF_W := 1.0
# 真窗洞：窗台 0.9 米（高于导航 0.5 米爬升上限，AI 不会从窗口穿过去）、
# 洞口 1.2×1.5，窗顶 2.4，上面还有 0.35 米的过梁，正好到净高 2.8 下沿。
const WIN_W := 1.2
const WIN_SILL := 0.9
const WIN_H := 1.5
const WIN_LINTEL := 0.35
# 可推开的窗扇：0.5 米宽的一小扇，绕窗框一侧的竖轴最多转 60°。
# 不做交互键，靠"玩家 3 米内 + 朝向窗"自动缓开、走远自动关（见 _tick_window_sashes）。
# 判定不做成"每扇窗一个 Area3D"——那在几十栋楼上就是几百个 Area；只留一个公共 Area，
# 每 0.2 秒挪到离玩家最近的一扇窗上再做距离/朝向判定。
const WIN_SASH_W := 0.5
# 60°：再大就会甩到人行道上，也会让窗扇穿进隔壁窗框。
const WIN_SASH_OPEN := 1.0471976
# 3.6 弧度/秒 ≈ 0.3 秒推开，比人手推窗略快，但不会让人觉得"瞬移"。
const WIN_SASH_SPEED := 3.6
# 判定半径（米）与重扫间隔（秒）。
const WIN_REACH := 3.0
const WIN_SCAN_STEP := 0.2
# 玩家正面与"玩家→窗"方向的点积下限：约 63°，侧身贴墙时不算朝向窗。
const WIN_FACE_DOT := 0.45
const SLAB_T := 0.2
const ROOF_T := 0.2
# 踢脚线（高 0.12 / 厚 0.015）、女儿墙 0.9、檐口挑出 0.15、雨落管 φ0.1。
const SKIRT_H := 0.12
const SKIRT_T := 0.015
const PARAPET_HEIGHT := 0.9
const PARAPET_THICK := 0.12
const CORNICE_OUT := 0.15
const CORNICE_H := 0.12
const DOWNPIPE_D := 0.1
# 楼梯洞 4 米（x）× 6 米（z）。6 米深是必须的：整段楼梯的水平投影 + 顶部平台
# 必须全落进洞里，楼梯正上方才没有楼板压头。旧版 4×4 洞只够把楼梯勉强塞进去，
# 玩家爬到 1.8 米时头盔正好撞在 3.2 米高的楼板底面上，所以永远上不了二层。
const STAIR_HOLE_W := 4.0
const STAIR_HOLE_D := 6.0
const STAIR_RUN := 4.6
# 梯面 2.6 米：导航按 0.5 米半径腐蚀后还要留出 1.6 米，AI 才不会在楼梯上被判定"过不去"。
const STAIR_WIDTH := 2.6
const STAIR_LANDING := 1.4
# 楼梯行走面从室内地板顶面（0.04）起步，到二层楼面（3.0）结束，两端都齐平。
const STAIR_BOTTOM := 0.04
const STAIR_RISE := FLOOR_H - STAIR_BOTTOM
# 公寓同样 3.0 层高，水平投影 4.0 米（比民居多一级、踏面更浅）。
const APT_STAIR_RUN := 4.0
const APT_STAIR_RISE := APT_FLOOR_H - STAIR_BOTTOM
# 真实踏步：踏面 0.28 米、踢面 0.175~0.20 米（国标住宅楼梯 0.28×0.175）。
# 每一级都是水平踏面，不是斜板——导航按 agent_max_climb=0.5 逐级抬升，
# 玩家/AI 的 _try_step_up（0.35 / 0.45）也正好踩得上去。
const STAIR_TREAD := 0.28
const STAIR_RISE_MAX := 0.20
# 楼梯两侧矮护栏：0.9 米高刚好挡住人，又不挡视线和楼梯口。
const RAIL_H := 0.9
# 人行道：2 米宽、路缘高 0.15，从街区轮廓往街道方向铺出去 2 米。
# 12 米的街道格子两侧各占 2 米人行道，剩下的车行道正好 8 米（真实街道 6~8 米）。
const SIDEWALK_W := 2.0
const SIDEWALK_H := 0.15

# 出生房间放在南边缘正中；z≈+138，南墙离地图外墙还有约 2 米。
const SPAWN_ROOM_CENTER := Vector3(0.0, 0.0, 138.0)
const SPAWN_ROOM_SIZE := 7.0
const SPAWN_ROOM_HEIGHT := 3.2
const SPAWN_ROOM_WALL_T := 0.3
const SPAWN_ROOM_DOOR_W := 2.5
# 房间与门外引导通道的保留区，放置楼体和街道掩体时都要避开。
const SPAWN_RESERVE := Rect2(-9.0, 124.0, 18.0, 20.0)

const COLOR_FLOOR := Color(0.88, 0.88, 0.91)
const COLOR_WALL := Color(0.78, 0.76, 0.72)
const COLOR_PERIMETER := Color(0.72, 0.72, 0.7)
const COLOR_ROOF := Color(0.5, 0.49, 0.46)
# 人行道比沥青亮一档，混凝土贴图乘这个调制色。
const COLOR_SIDEWALK := Color(0.64, 0.63, 0.6)

# ≥0 时用于复现；<0 时每次 build() 用随机种子。
static var forced_seed := -1

## 建图后的掩体点自检完成：before/after 是剔除前后的点数，dropped 是各类原因计数。
signal cover_points_validated(before: int, after: int, dropped: Dictionary)

var player_spawn := Vector3(0, 0.1, 137)
var enemy_spawns: Array[Vector3] = []
var cover_points: Array[Dictionary] = []
## 掩体点自检是否已经跑过（建图后 0.2 秒）。自检工具读 cover_points 前先等这个。
var cover_validation_done := false
# 高于 1.1m 的室内家具单独登记，不混入 cover_points，避免改变 AI 的掩体选择平衡。
var furniture_obstacles: Array[Dictionary] = []
# 建筑列表给截图脚本和调试面板用：中心、占地、层数、总高、类型（house/shop/warehouse/apartment）。
var buildings: Array[Dictionary] = []

var _noise_tex: NoiseTexture2D
var _concrete_tex: Texture2D
var _asphalt_tex: Texture2D
# HQ 贴图（ambientCG CC0 2K）：法线、粗糙度和金属系列，懒加载缓存。
var _concrete_normal: Texture2D
var _concrete_rough: Texture2D
var _asphalt_normal: Texture2D
var _asphalt_rough: Texture2D
var _metal_color: Texture2D
var _metal_normal: Texture2D
var _metal_rough: Texture2D
# 室内地板用的木纹 / 瓷砖（家具材质由 Furniture 自己缓存）。
var _wood_color: Texture2D
var _wood_normal: Texture2D
var _wood_rough: Texture2D
var _tile_color: Texture2D
var _tile_normal: Texture2D
var _tile_rough: Texture2D

# 材质缓存：键包含贴图路径和颜色，几百个方块只保留少数 StandardMaterial3D。
var _mat_cache: Dictionary = {}
# 灯板共用一份自发光材质：几百块灯板只占一个渲染资源。
var _lamp_panel_mat: StandardMaterial3D
# 只统计 _add_box / 楼梯 / 扶手产生的静态刚体，用来盯住 2000 的性能上限。
var _box_bodies := 0
# 搭楼时临时指向旋转过的楼体节点：楼内所有部件都用局部坐标加到它下面。
var _group: Node3D = null
# 楼体静态部件的合并缓冲：{ 楼体节点: { 材质: [[Mesh, Transform3D], ...] } }。
# 以前一栋楼是几十上百个独立 MeshInstance3D，一个盒子一次 draw call——实测
# 32 敌人场景 draw call 接近 1 万，这是帧率的第一瓶颈。搭完一栋楼后按材质
# 合成一个 ArrayMesh，碰撞体（StaticBody3D）原样保留，视觉逐顶点一致。
var _merge_buffer: Dictionary = {}
# 街道掩体与楼体占地，敌人出生点要避开这些位置。
var _street_blocked: Array[Rect2] = []

# ── 可推开的窗扇 ───────────────────────────────────────────────
# 建造期逐窗登记铰链位置和朝向（_register_window_sash），_bake 里统一塞进一个
# MultiMesh：全图几百扇窗扇只多 1 次 draw call，也不占物理体（纯视觉，不挡人）。
var _window_sites: Array[Dictionary] = []
var _sashes: Array[Dictionary] = []
var _sash_multi: MultiMeshInstance3D
var _sash_mesh: BoxMesh
# 公共开合探针：每 0.2 秒挪到离玩家最近的一扇窗上，每帧只对它做距离/朝向判定。
# 不给每扇窗配 Area3D——几十栋楼就是几百个 Area，物理世界会被拖慢。
var _window_area: Area3D
var _window_scan := 0.0
var _active_window := -1
var _window_open := false
var _player_ref: Node3D


func build() -> void:
	var rng := _begin_level_build()
	_add_floor()
	_add_perimeter()
	_add_sidewalks()
	_add_blocks(rng)
	_add_street_cover(rng)
	_add_street_clutter(rng)
	_add_spawn_room()
	# 路灯先于敌人出生点生成：灯杆占地会登记进 _street_blocked，出生点必须避开。
	_add_field_lights()
	_add_spawns(rng)
	# 街道/地面/道具的静态视觉件在这里统一合成（按材质的 ArrayMesh），
	# 免得几百个独立 MeshInstance3D 每个占一次 draw call。
	_flush_merge(self)
	_bake()
	_report_level_build()


## 分帧建图：与 build() 产出一致，只是阶段之间让出帧，供进入对局的遮罩推进进度。
func build_staged(on_step: Callable = Callable()) -> void:
	var rng := _begin_level_build()
	await _advance(on_step, 0.06, "正在铺设地面")
	_add_floor()
	_add_perimeter()
	_add_sidewalks()
	await _advance(on_step, 0.20, "正在砌楼体")
	_add_blocks(rng)
	await _advance(on_step, 0.62, "正在摆放街道道具")
	_add_street_cover(rng)
	_add_street_clutter(rng)
	_add_spawn_room()
	# 路灯先于敌人出生点生成：灯杆占地会登记进 _street_blocked，出生点必须避开。
	_add_field_lights()
	_add_spawns(rng)
	await _advance(on_step, 0.78, "正在合并静态网格")
	_flush_merge(self)
	await _advance(on_step, 0.90, "正在烘焙导航")
	_bake()
	await _advance(on_step, 0.97, "战场就绪")
	_report_level_build()


func _advance(on_step: Callable, ratio: float, text: String) -> void:
	if on_step.is_valid():
		on_step.call(ratio, text)
	await get_tree().process_frame


func _begin_level_build() -> RandomNumberGenerator:
	cover_points.clear()
	enemy_spawns.clear()
	furniture_obstacles.clear()
	buildings.clear()
	_street_blocked.clear()
	_box_bodies = 0
	_merge_buffer.clear()

	var rng := RandomNumberGenerator.new()
	if forced_seed >= 0:
		rng.seed = forced_seed
	else:
		rng.randomize()
	print("LEVEL: seed=%d" % rng.seed)
	return rng


func _report_level_build() -> void:
	print("LEVEL: buildings=%d static_boxes=%d cover_points=%d" % [
		buildings.size(), _box_bodies, cover_points.size()])


## 场地半边长（米）。AI 把巡逻点/包抄锚点钳在场地内时必须读这里，
## 不能再写死旧 80×80 地图的 ±36，否则远离中心的目标会被拖回地图中央。
func arena_extent() -> float:
	return EXTENT


func _add_floor() -> void:
	var span: float = EXTENT * 2.0
	_add_box(Vector3(0, -0.25, 0), Vector3(span, 0.5, span), COLOR_FLOOR, 0.0, _get_asphalt(), _get_asphalt_normal(), _get_asphalt_rough())


func _add_perimeter() -> void:
	var h := 8.0
	var span: float = EXTENT * 2.0
	_add_box(Vector3(0, h * 0.5, -EXTENT), Vector3(span, h, 1), COLOR_PERIMETER, 0.0, _get_concrete(), _get_concrete_normal(), _get_concrete_rough())
	_add_box(Vector3(0, h * 0.5, EXTENT), Vector3(span, h, 1), COLOR_PERIMETER, 0.0, _get_concrete(), _get_concrete_normal(), _get_concrete_rough())
	_add_box(Vector3(-EXTENT, h * 0.5, 0), Vector3(1, h, span), COLOR_PERIMETER, 0.0, _get_concrete(), _get_concrete_normal(), _get_concrete_rough())
	_add_box(Vector3(EXTENT, h * 0.5, 0), Vector3(1, h, span), COLOR_PERIMETER, 0.0, _get_concrete(), _get_concrete_normal(), _get_concrete_rough())


func _add_blocks(rng: RandomNumberGenerator) -> void:
	# 街区起点由街道常量自动推导，换 GRID / TILE / 街距时不用再改循环。
	var origins := _block_origins()
	var centers: Array[Vector3] = []
	for oz: int in origins:
		for ox: int in origins:
			centers.append(_block_center(ox, oz))

	# 先抽 1~2 个街区留空做广场 / 停车场，让城区有疏密；出生保留区所在街区不抽。
	var empty: Dictionary = {}
	var candidates: Array[int] = []
	for i in centers.size():
		if not _block_rect(centers[i]).intersects(SPAWN_RESERVE.grow(2.0)):
			candidates.append(i)
	for _k in rng.randi_range(1, 2):
		if candidates.is_empty():
			break
		var pick_i: int = candidates[rng.randi_range(0, candidates.size() - 1)]
		candidates.erase(pick_i)
		empty[pick_i] = "parking" if rng.randf() < 0.5 else "plaza"

	for i in centers.size():
		if empty.has(i):
			_add_plaza(centers[i], empty[i], rng)
			continue
		var plans := _plan_block(centers[i], rng)
		for plan: Dictionary in plans:
			_add_building(plan, buildings.size(), rng)


func _block_origins() -> Array[int]:
	# 街道固定落在 0/4/8… 格，街区从街道后一格开始；条件在末尾格子不够时自动停。
	var origins: Array[int] = []
	var start := 1
	while start + BLOCK_TILES <= GRID:
		origins.append(start)
		start += STREET_EVERY
	return origins


func _block_center(ox: int, oz: int) -> Vector3:
	var cx := -EXTENT + (float(ox) + float(BLOCK_TILES) * 0.5) * TILE
	var cz := -EXTENT + (float(oz) + float(BLOCK_TILES) * 0.5) * TILE
	return Vector3(cx, 0.0, cz)


func _block_rect(center: Vector3) -> Rect2:
	return Rect2(center.x - BLOCK_SPAN * 0.5, center.z - BLOCK_SPAN * 0.5, BLOCK_SPAN, BLOCK_SPAN)


func _random_kind(rng: RandomNumberGenerator, allow_warehouse: bool) -> String:
	var roll := rng.randf()
	if allow_warehouse:
		if roll < 0.28:
			return "house"
		if roll < 0.52:
			return "shop"
		if roll < 0.75:
			return "apartment"
		return "warehouse"
	# 两栋楼并排时每栋窄边只有 14~15.5 米，仓库放不下，只能从民居/店铺/公寓里选。
	if roll < 0.4:
		return "house"
	if roll < 0.72:
		return "shop"
	return "apartment"


func _plan_block(block_center: Vector3, rng: RandomNumberGenerator) -> Array[Dictionary]:
	# 出生房间占了南侧半个街区，只在这条街区北侧贴边放一栋窄进深的楼。
	if _block_rect(block_center).intersects(SPAWN_RESERVE):
		return _spawn_block_plan(block_center, rng)

	# 35% 的街区切两栋，其余一栋；两种排法都把楼贴到退界边界，不留大片空地。
	var plans: Array[Dictionary] = []
	if rng.randf() < 0.35:
		plans = _plan_two_buildings(block_center, rng)
	else:
		var plan := _plan_single_building(block_center, rng)
		if not plan.is_empty():
			plans.append(plan)
	if not plans.is_empty():
		return plans
	# 兜底用 14×14 民居，仍满足两层楼的最小占地。
	var fallback: Array[Dictionary] = []
	fallback.append({"center": block_center, "size": Vector2(14.0, 14.0), "kind": "house", "rot": 0.0})
	return fallback


func _plan_single_building(block_center: Vector3, rng: RandomNumberGenerator) -> Dictionary:
	var margin_x := rng.randf_range(BLOCK_MARGIN_MIN, BLOCK_MARGIN_MAX)
	var margin_z := rng.randf_range(BLOCK_MARGIN_MIN, BLOCK_MARGIN_MAX)
	var max_w := BLOCK_SPAN - margin_x * 2.0
	var max_d := BLOCK_SPAN - margin_z * 2.0
	var kind := _random_kind(rng, true)
	var lo := 22.0
	if kind == "warehouse":
		lo = 28.0
	# 只比最大可用尺寸小一点，避免 36 米街区中间出现一块空院子。
	var w := rng.randf_range(maxf(lo, max_w - 2.0), max_w)
	var d := rng.randf_range(maxf(lo, max_d - 2.0), max_d)
	var x_min := -BLOCK_SPAN * 0.5 + margin_x + w * 0.5
	var x_max := BLOCK_SPAN * 0.5 - margin_x - w * 0.5
	var z_min := -BLOCK_SPAN * 0.5 + margin_z + d * 0.5
	var z_max := BLOCK_SPAN * 0.5 - margin_z - d * 0.5
	if x_min > x_max or z_min > z_max:
		return {}
	var x := rng.randf_range(x_min, x_max)
	var z := rng.randf_range(z_min, z_max)
	return {
		"center": Vector3(block_center.x + x, 0.0, block_center.z + z),
		"size": Vector2(w, d),
		"kind": kind,
		"rot": PI * 0.5 * float(rng.randi_range(0, 1)),
	}


func _plan_two_buildings(block_center: Vector3, rng: RandomNumberGenerator) -> Array[Dictionary]:
	# 沿一个轴切两半：两栋共享 2~4 米小巷，外侧各留 2.5~3 米人行道退界。
	var plans: Array[Dictionary] = []
	var split_x := rng.randf() < 0.5
	var margin_a := rng.randf_range(BLOCK_MARGIN_MIN, BLOCK_MARGIN_MAX)
	var margin_b := rng.randf_range(BLOCK_MARGIN_MIN, BLOCK_MARGIN_MAX)
	var usable := BLOCK_SPAN - margin_a - margin_b
	# 每栋窄边必须 ≥14 米；usable 最小 30，所以小巷上限定在 usable-28，正好落进 2~4 米。
	var alley_hi := minf(4.0, usable - 28.0)
	var alley := rng.randf_range(2.0, alley_hi)
	var each := (usable - alley) * 0.5
	var margin_perp := rng.randf_range(BLOCK_MARGIN_MIN, BLOCK_MARGIN_MAX)
	var perp_max := BLOCK_SPAN - margin_perp * 2.0
	var perp := rng.randf_range(perp_max - 2.0, perp_max)
	var perp_min := -BLOCK_SPAN * 0.5 + margin_perp + perp * 0.5
	var perp_hi := BLOCK_SPAN * 0.5 - margin_perp - perp * 0.5
	if perp_min > perp_hi:
		return plans
	var perp_center := rng.randf_range(perp_min, perp_hi)
	var a_center := -BLOCK_SPAN * 0.5 + margin_a + each * 0.5
	var b_center := BLOCK_SPAN * 0.5 - margin_b - each * 0.5
	for axis_pos: float in [a_center, b_center]:
		var kind := _random_kind(rng, false)
		var size := Vector2(each, perp) if split_x else Vector2(perp, each)
		var offset := Vector3(axis_pos, 0.0, perp_center) if split_x else Vector3(perp_center, 0.0, axis_pos)
		var rect := Rect2(block_center.x + offset.x - size.x * 0.5, block_center.z + offset.z - size.y * 0.5, size.x, size.y)
		if not _building_site_free(rect, plans):
			return plans
		plans.append({
			"center": Vector3(block_center.x + offset.x, 0.0, block_center.z + offset.z),
			"size": size,
			"kind": kind,
			"rot": PI * 0.5 * float(rng.randi_range(0, 1)),
		})
	return plans


func _spawn_block_plan(block_center: Vector3, rng: RandomNumberGenerator) -> Array[Dictionary]:
	# 出生保留区从 z=124 起，街区北半只剩 16 米；放一栋 14 米进深的楼，
	# 北侧贴人行道内侧，南侧紧贴保留区边界，7 米外的出生引导通道仍然畅通。
	var block_min_z := block_center.z - BLOCK_SPAN * 0.5
	var kind := _random_kind(rng, false)
	var w := rng.randf_range(BLOCK_SPAN - BLOCK_MARGIN_MAX * 2.0, BLOCK_SPAN - BLOCK_MARGIN_MIN * 2.0)
	var plans: Array[Dictionary] = []
	plans.append({
		"center": Vector3(block_center.x, 0.0, block_min_z + SIDEWALK_W + 7.0),
		"size": Vector2(w, 14.0),
		"kind": kind,
		"rot": PI * 0.5 * float(rng.randi_range(0, 1)),
	})
	return plans


func _building_site_free(rect: Rect2, plans: Array[Dictionary]) -> bool:
	if rect.intersects(SPAWN_RESERVE):
		return false
	for plan: Dictionary in plans:
		var c: Vector3 = plan["center"]
		var s: Vector2 = plan["size"]
		var other := Rect2(c.x - s.x * 0.5, c.z - s.y * 0.5, s.x, s.y)
		# 小巷最小 2 米，只补 0.2 米容差，不能像旧版那样留 1 米导致两栋楼放不下。
		if rect.grow(0.2).intersects(other):
			return false
	return true


func _add_building(plan: Dictionary, index: int, rng: RandomNumberGenerator) -> void:
	var kind: String = plan.get("kind", "house")
	var center: Vector3 = plan["center"]
	var foot: Vector2 = plan["size"]
	var rot: float = plan.get("rot", 0.0)
	# plan 里的 size 是旋转后的世界足迹；搭楼用局部尺寸，90 度时把两条边换回来。
	var local_size := foot if is_zero_approx(rot) else Vector2(foot.y, foot.x)
	# 楼梯洞贴建筑一角，随机选哪一角；四人突入时路线不会千篇一律。
	var sx := 1.0 if rng.randf() < 0.5 else -1.0
	var sz := 1.0 if rng.randf() < 0.5 else -1.0

	# 整栋楼挂在一个旋转过的节点下：楼体全部用局部坐标搭建，0/90 度朝向只影响父节点。
	var node := Node3D.new()
	node.position = center
	node.rotation.y = rot
	add_child(node)
	_group = node

	var info: Dictionary
	match kind:
		"shop":
			# 店铺正面固定在局部 -z，楼梯放后侧，橱窗和柜台不会被楼梯切断。
			info = _build_shop(local_size, sx, 1.0, index, rng)
		"warehouse":
			info = _build_warehouse(local_size, index, rng)
		"apartment":
			info = _build_apartment(local_size, sx, 1.0, index, rng)
		_:
			info = _build_house(local_size, sx, sz, index, rng)

	# 部分建筑加外挑阳台；仓库是单层厂房，不加。
	if kind != "warehouse" and rng.randf() < 0.68:
		_add_balconies(local_size, kind, rng)

	# 室内顶灯：废墟街区也会跑夜战，屋顶一盖室内就全黑。
	# 每层一盏，常亮、无阴影、range 6 米 + 30 米距离淡出（一局几十栋楼，不能每盏都投影）。
	_add_interior_lights(node, local_size, info, rng)

	# 这栋楼的静态部件合成若干 ArrayMesh：一栋楼从几十上百次 draw call
	# 降到"材质种类数"次（通常 5~8）。必须在 _group 清空前做。
	_flush_merge(node)

	_group = null
	buildings.append({
		"center": Vector3(center.x, 0.0, center.z),
		"size": foot,
		"floors": info["floors"],
		"height": info["height"],
		"kind": kind,
		# 朝向：AI 判断"玩家在不在这栋楼里"时要按真实朝向换算局部坐标。
		"rot": rot,
		# 预存旋转的 cos/sin：AI 每帧都要把所有楼换算到局部坐标做包含判定，
		# 22~30 栋 × 每栋 2 次三角函数 × 每个敌人，是纯重复计算。
		"rot_cos": cos(rot),
		"rot_sin": sin(rot),
		# 楼梯起止点从楼体局部坐标换算到世界坐标（楼是整体旋转过的）。
		"stair": node.transform * Vector3(info.get("stair", Vector3.ZERO)),
		"stair_top": node.transform * Vector3(info.get("stair_top", Vector3.ZERO)),
	})


## 室内顶灯：按楼层数挂，位置轻微随机，避免所有楼的灯都在正中心。
func _add_interior_lights(node: Node3D, size: Vector2, info: Dictionary, rng: RandomNumberGenerator) -> void:
	var floors := maxi(1, int(info.get("floors", 1)))
	var floor_h := float(info.get("height", 6.0)) / float(floors)
	for f in floors:
		var lamp := OmniLight3D.new()
		lamp.position = Vector3(
			rng.randf_range(-size.x * 0.18, size.x * 0.18),
			floor_h * float(f) + floor_h - 0.55,
			rng.randf_range(-size.y * 0.18, size.y * 0.18))
		lamp.light_color = Color(1.0, 0.9, 0.72)
		# 与瓦片房屋同策略：开阴影换大范围，光被墙挡住才不会漏到街面与邻楼。
		lamp.light_energy = 2.4
		lamp.omni_range = maxf(3.0, Vector2(size.x, size.y).length() * 0.5)
		lamp.omni_attenuation = 1.0
		# 登记进建筑灯组：夜战里灯是主要光源，玩家可以按 K 一键关灯（纯战术选择）。
		# night_energy 记原始亮度，灯光总控（LightControl）在它上面乘加成，
		# 关灯 / 开灯 / 昼夜切换都只改这一份数值。
		lamp.add_to_group("building_lights")
		lamp.set_meta("night_energy", 2.4)
		# 影子只保留最低层：从街面能看进一层室内，楼上窗内的投影几乎不可见，
		# 而每栋每层一盏投影灯会让全图约 50 盏灯各渲染 6 面阴影贴图，
		# 这是本作最贵的一项渲染开销。楼上照明由同房间的不投影灯接替。
		# 画质档：低档全关投影，极高档每层都投影。
		lamp.shadow_enabled = not GameState.quality_is_low() \
			and (f == 0 or GameState.quality_level >= 3)
		lamp.distance_fade_enabled = true
		lamp.distance_fade_begin = 30.0
		lamp.distance_fade_length = 20.0
		node.add_child(lamp)


func _pick_floor(index: int) -> Dictionary:
	var use_wood: bool = index % 2 == 0
	return {
		"tex": _get_wood_color() if use_wood else _get_tile_color(),
		"normal": _get_wood_normal() if use_wood else _get_tile_normal(),
		"rough": _get_wood_rough() if use_wood else _get_tile_rough(),
		"tint": Color(0.42, 0.34, 0.26) if use_wood else Color(0.4, 0.4, 0.38),
	}


# ---- 建筑外壳 ---------------------------------------------------------------
# 外壳按真实构造拆成薄盒：外墙（0.24）、内墙（0.12）、踢脚线（0.12×0.015）、
# 窗台板、过梁（0.35）、门套、门扇、窗框、玻璃、女儿墙（0.9）、檐口（挑 0.15）、
# 雨落管（φ0.1）。承重/挡人的那几块走 _add_box（有碰撞、进导航烘焙），
# 贴面与门窗扇走 _add_mesh_box（纯视觉，不加刚体，也不增加导航面）。
# 相邻件一律互相咬进 1~2 cm，靠 _add_box 的视觉放大 + 这里的手工余量保证没有缝。


## 外墙立面：抹灰 / 砖 / 清水混凝土三种。贴图沿用现有资源，只按 tint + 粗糙度分层，
## 街区里因此不会每栋楼都是同一个颜色、同一种反光。
func _facade(index: int) -> Dictionary:
	match posmod(index, 3):
		0:
			# 抹灰：暖白、最哑光
			return {"tex": _get_concrete(), "normal": _get_concrete_normal(),
				"rough": _get_concrete_rough(), "tint": Color(0.84, 0.82, 0.78),
				"rough_base": ROUGH_PLASTER}
		1:
			# 砖：瓷砖贴图压成砖红，粗糙度拉满，砖缝才不反光
			return {"tex": _get_tile_color(), "normal": _get_tile_normal(),
				"rough": _get_tile_rough(), "tint": Color(0.55, 0.32, 0.26),
				"rough_base": ROUGH_BRICK}
		_:
			# 清水混凝土：中性灰
			return {"tex": _get_concrete(), "normal": _get_concrete_normal(),
				"rough": _get_concrete_rough(), "tint": Color(0.68, 0.67, 0.64),
				"rough_base": ROUGH_CONCRETE}


## 室内墙面：白灰。水泥贴图压白，粗糙度按抹灰给。
func _interior_finish() -> Dictionary:
	return {"tex": _get_concrete(), "normal": _get_concrete_normal(),
		"rough": _get_concrete_rough(), "tint": Color(0.88, 0.87, 0.84),
		"rough_base": ROUGH_PLASTER}


## 过梁 / 窗台板 / 檐口 / 女儿墙这类混凝土构件。
func _concrete_finish() -> Dictionary:
	return {"tex": _get_concrete(), "normal": _get_concrete_normal(),
		"rough": _get_concrete_rough(), "tint": Color(0.72, 0.71, 0.68),
		"rough_base": ROUGH_CONCRETE}


## 墙面局部坐标 → 楼体局部坐标：along 沿墙方向，across 沿墙厚方向（+ 指向墙外/室内）。
func _wall_pt(center: Vector3, along: float, across: float, along_x: bool) -> Vector3:
	if along_x:
		return Vector3(center.x + along, center.y, center.z + across)
	return Vector3(center.x + across, center.y, center.z + along)


## 墙面局部尺寸 → 楼体局部尺寸。
func _wall_size(along_len: float, height: float, across_len: float, along_x: bool) -> Vector3:
	if along_x:
		return Vector3(along_len, height, across_len)
	return Vector3(across_len, height, along_len)


## 墙上的一片薄件（无碰撞）：位置用 along/across/y 描述，尺寸用沿墙长/高/墙厚描述。
func _add_wall_part(center: Vector3, along: float, across: float, y: float,
		along_len: float, height: float, across_len: float, color: Color,
		tex: Texture2D = null, normal_tex: Texture2D = null, rough_tex: Texture2D = null,
		along_x := true, rough_override := -1.0) -> void:
	var p := _wall_pt(center, along, across, along_x)
	p.y = y
	_add_mesh_box(p, _wall_size(along_len, height, across_len, along_x),
		color, tex, normal_tex, rough_tex, rough_override)


## 洞口：沿墙相对墙中心的偏移 along、宽度 width；bottom/top 是相对本层地面的高度。
func _wall_opening(along: float, width: float, bottom: float, top: float, kind: String) -> Dictionary:
	return {"start": along - width * 0.5, "end": along + width * 0.5,
		"bottom": bottom, "top": top, "kind": kind}


## 一面墙上均分 count 个窗的沿墙坐标。墙板和窗框必须都走这里，否则窗框会压在墙垛上。
func _window_offsets(length: float, count: int) -> Array[float]:
	var out: Array[float] = []
	for i in count:
		var t := (float(i) + 0.5) / float(count) - 0.5
		out.append(t * maxf(0.0, length - 2.2))
	return out


## 窗的排数按开间定：3.6 米一开间，最多 3 樘。
func _window_count(length: float) -> int:
	return clampi(int((length - 1.0) / 3.6), 1, 3)


## 一块墙板（承重件，带碰撞）：沿墙 along_a..along_b、标高 y0..y1。
func _add_wall_panel(center: Vector3, along_a: float, along_b: float, y0: float, y1: float,
		thick: float, along_x: bool, finish: Dictionary) -> void:
	var seg := along_b - along_a
	if seg <= 0.02 or y1 - y0 <= 0.02:
		return
	var mid := (along_a + along_b) * 0.5
	var cy := (y0 + y1) * 0.5
	if along_x:
		_add_box(Vector3(center.x + mid, cy, center.z), Vector3(seg, y1 - y0, thick),
			finish["tint"], 0.0, finish["tex"], finish["normal"], finish["rough"],
			finish["rough_base"])
	else:
		_add_box(Vector3(center.x, cy, center.z + mid), Vector3(thick, y1 - y0, seg),
			finish["tint"], 0.0, finish["tex"], finish["normal"], finish["rough"],
			finish["rough_base"])


## 带洞口的整面墙。做法是"横向分带 + 带内扣洞"：
## 先按墙底/墙顶/每个洞口的上下边（窗还要再过梁顶切一刀）把墙切成几条横带，
## 每条带里把被洞口占掉的横向区间扣掉，剩下就是墙板。窗洞因此自然变成
## "窗下通长墙板 + 窗上通长墙板 + 窗间墙垛"——单樘窗就是四块墙板围一个洞。
## 相邻两条带的实心段完全一样时合并成一块，省刚体（窗间墙垛只出一块而不是每层一块）。
func _add_wall(center: Vector3, along_len: float, thick: float, height: float, base_y: float,
		openings: Array, along_x: bool, finish: Dictionary, skirt_sides: Array) -> void:
	var top_y := base_y + height
	var half_len := along_len * 0.5
	var ops: Array = openings.duplicate()
	ops.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return float(a["start"]) < float(b["start"]))
	# 1) 横向分带
	var cuts: Array[float] = [base_y, top_y]
	for raw in ops:
		var op: Dictionary = raw
		var ob: float = clampf(base_y + float(op["bottom"]), base_y, top_y)
		var ot: float = clampf(base_y + float(op["top"]), base_y, top_y)
		cuts.append(ob)
		cuts.append(ot)
		if String(op.get("kind", "door")) == "window":
			cuts.append(minf(ot + WIN_LINTEL, top_y))
	cuts.sort()
	# 2) 每条带扣洞，得到实心段；和上一条带相同就往上并
	var bands: Array = []
	for i in range(cuts.size() - 1):
		var ya: float = cuts[i]
		var yb: float = cuts[i + 1]
		if yb - ya < 0.02:
			continue
		var segs: Array = []
		var cursor := -half_len
		for raw in ops:
			var op: Dictionary = raw
			var ob: float = clampf(base_y + float(op["bottom"]), base_y, top_y)
			var ot: float = clampf(base_y + float(op["top"]), base_y, top_y)
			# 这条带和洞口高度有交集才扣掉它
			if ob >= yb - 0.001 or ot <= ya + 0.001:
				continue
			var seg_start: float = maxf(cursor, float(op["start"]))
			var seg_end: float = minf(half_len, float(op["end"]))
			if seg_end - seg_start <= 0.02:
				continue
			if seg_start - cursor > 0.02:
				segs.append([cursor, seg_start])
			cursor = maxf(cursor, seg_end)
		if half_len - cursor > 0.02:
			segs.append([cursor, half_len])
		if segs.is_empty():
			continue
		if not bands.is_empty() and _same_segments(bands[-1]["segs"], segs):
			bands[-1]["yb"] = yb
		else:
			bands.append({"ya": ya, "yb": yb, "segs": segs})
	# 3) 出墙板
	for band: Dictionary in bands:
		for seg: Array in band["segs"]:
			_add_wall_panel(center, float(seg[0]), float(seg[1]),
				float(band["ya"]), float(band["yb"]), thick, along_x, finish)
	# 踢脚线：落地洞口（门）处断开，窗台下照常通过
	for side in skirt_sides:
		_add_skirting(center, along_len, thick, base_y, along_x, float(side), ops)


## 两条横带的实心段是否完全一样（用来合并相邻墙板）。
func _same_segments(a: Array, b: Array) -> bool:
	if a.size() != b.size():
		return false
	for i in a.size():
		if absf(float(a[i][0]) - float(b[i][0])) > 0.001:
			return false
		if absf(float(a[i][1]) - float(b[i][1])) > 0.001:
			return false
	return true


## 踢脚线：高 0.12、厚 0.015，压在内墙脚上，往墙里咬 0.5 cm 不穿模。
func _add_skirting(center: Vector3, along_len: float, thick: float, base_y: float,
		along_x: bool, side: float, openings: Array) -> void:
	var y := base_y + SKIRT_H * 0.5
	var off := side * (thick * 0.5 - 0.005 + SKIRT_T * 0.5)
	var half_len := along_len * 0.5
	var cursor := -half_len
	for raw in openings:
		var op: Dictionary = raw
		if float(op["bottom"]) > 0.05:
			continue
		var a: float = maxf(cursor, float(op["start"]))
		if a - cursor > 0.05:
			_add_skirt_piece(center, cursor, a, y, off, along_x)
		cursor = maxf(cursor, float(op["end"]))
	if half_len - cursor > 0.05:
		_add_skirt_piece(center, cursor, half_len, y, off, along_x)


func _add_skirt_piece(center: Vector3, along_a: float, along_b: float, y: float,
		off: float, along_x: bool) -> void:
	var mid := (along_a + along_b) * 0.5
	_add_wall_part(center, mid, off, y, along_b - along_a, SKIRT_H, SKIRT_T,
		Color(0.80, 0.79, 0.75), null, null, null, along_x)


## 窗：四边窗框 + 中梃 + 横撑 + 可击破玻璃 + 可推开的小扇 + 挑出的窗台板。
## 窗框/窗台板/过梁仍是合并进楼体网格的视觉件；玻璃换成 BreakableGlass（有碰撞、
## 默认半透明、一发就碎）；可开的那一小扇由 _register_window_sash 登记。
func _add_window_dressing(center: Vector3, along_off: float, thick: float, sill_y: float,
		along_x: bool) -> void:
	var win_top := sill_y + WIN_H
	var mid_y := sill_y + WIN_H * 0.5
	var frame_d := thick + 0.04
	var rail := 0.08
	var frame_color := Color(0.30, 0.30, 0.32)
	var metal := _get_metal_color()
	var metal_n := _get_metal_normal()
	var metal_r := _get_metal_rough()
	# 窗台板：比洞口宽 16 cm、两边各挑出 5 cm，压住窗下墙的收口
	_add_wall_part(center, along_off, 0.0, sill_y - 0.02, WIN_W + 0.16, 0.04, thick + 0.10,
		Color(0.78, 0.77, 0.74), _get_concrete(), _get_concrete_normal(),
		_get_concrete_rough(), along_x)
	# 过梁：0.35 米高的清水混凝土带，比墙面凸 2 厘米（结构上的墙板已经给出，这里只是饰面）
	_add_wall_part(center, along_off, 0.0, win_top + WIN_LINTEL * 0.5, WIN_W + 0.2,
		WIN_LINTEL, thick + 0.04, Color(0.70, 0.69, 0.66), _get_concrete(),
		_get_concrete_normal(), _get_concrete_rough(), along_x)
	# 四条窗框
	_add_wall_part(center, along_off, 0.0, sill_y + rail * 0.5, WIN_W, rail, frame_d,
		frame_color, metal, metal_n, metal_r, along_x)
	_add_wall_part(center, along_off, 0.0, win_top - rail * 0.5, WIN_W, rail, frame_d,
		frame_color, metal, metal_n, metal_r, along_x)
	_add_wall_part(center, along_off - WIN_W * 0.5 + rail * 0.5, 0.0, mid_y, rail, WIN_H,
		frame_d, frame_color, metal, metal_n, metal_r, along_x)
	_add_wall_part(center, along_off + WIN_W * 0.5 - rail * 0.5, 0.0, mid_y, rail, WIN_H,
		frame_d, frame_color, metal, metal_n, metal_r, along_x)
	# 中梃 + 横撑：玻璃分成 2×2 格
	_add_wall_part(center, along_off, 0.0, mid_y, 0.05, WIN_H, frame_d - 0.02,
		frame_color, metal, metal_n, metal_r, along_x)
	_add_wall_part(center, along_off, 0.0, sill_y + WIN_H * 0.55, WIN_W, 0.05, frame_d - 0.02,
		frame_color, metal, metal_n, metal_r, along_x)
	# 玻璃：从"不透明、无碰撞的薄板"换成可击破件。默认半透明（看得到室内），
	# 任意一发子弹命中就碎；碎了以后它自己的碰撞体消失，窗洞直接能射击、能翻越。
	# 尺寸按窗洞净尺寸给（宽×高×0.02），位置就在窗洞平面里。
	var glass_pos := _wall_pt(center, along_off, 0.0, along_x)
	glass_pos.y = mid_y
	BreakableGlass.spawn(_parent(), _to_world(glass_pos), 0.0 if along_x else PI * 0.5,
		Vector3(WIN_W - 0.04, WIN_H - 0.04, 0.02))
	# 再补一扇能推开的小扇（0.5 米宽），由公共探针自动开关。
	_register_window_sash(center, along_off, sill_y, along_x)


## 登记一扇可推开的窗扇。这里只存铰链位置和朝向，不建节点：
## 真正的几何在 _bake 里合进一个 MultiMesh（全图窗扇 1 次 draw call），
## 也不加碰撞体——窗扇只是"能看见地打开"，挡人靠墙板和玻璃。
func _register_window_sash(center: Vector3, along_off: float, sill_y: float,
		along_x: bool) -> void:
	# 铰链压在右侧窗框内侧 6 厘米，窗扇关着时正好盖住右半扇玻璃（0.5 米宽）。
	# 进深方向偏 8 厘米：窗扇和主玻璃不能共面，否则两层玻璃会 z-fighting。
	var hinge_local := _wall_pt(center, along_off + WIN_W * 0.5 - 0.06, -0.08, along_x)
	hinge_local.y = sill_y + WIN_H * 0.5
	# 距离判定用窗心而不是铰链，免得同一扇窗在玩家贴边时忽远忽近。
	var center_local := _wall_pt(center, along_off, 0.0, along_x)
	center_local.y = sill_y + WIN_H * 0.5
	# 沿墙方向换算到世界：楼体整体可能旋转了 90°，朝向要跟着楼走。
	var along_dir := Vector3.RIGHT if along_x else Vector3.BACK
	if _group != null:
		along_dir = _group.transform.basis * along_dir
	# 取一个 yaw，使 Basis(UP, yaw) * Vector3.RIGHT == along_dir（窗扇局部 +X 沿墙）。
	var yaw := atan2(-along_dir.z, along_dir.x)
	_window_sites.append({"hinge": _to_world(hinge_local), "yaw": yaw,
		"pos": _to_world(center_local)})


## 门：门套（两竖框 + 上框）+ 门扇。
## 洞口 1.6 米做成子母门：母扇 0.9（入户 1.0）+ 子扇 0.6。开门一律画成"完全打开、
## 平贴内墙面"，既不占通行净宽，也不会出现"人从看得见的门板里穿过去"。
## closed=true 时两扇虚掩在洞口里（纯视觉的关门状态），仍然没有开关逻辑。
func _add_door_dressing(center: Vector3, along_off: float, thick: float, base_y: float,
		along_x: bool, width: float, head: float, side: float, leaf_w: float,
		closed: bool) -> void:
	var casing := 0.06
	var casing_d := thick + 0.05
	var frame_color := Color(0.40, 0.31, 0.24)
	var wood := _get_wood_color()
	var wood_n := _get_wood_normal()
	var wood_r := _get_wood_rough()
	var metal := _get_metal_color()
	var metal_n := _get_metal_normal()
	var metal_r := _get_metal_rough()
	# 门套：两侧竖框 + 上框，压住洞口三边
	_add_wall_part(center, along_off - width * 0.5 + casing * 0.5, 0.0, base_y + head * 0.5,
		casing, head, casing_d, frame_color, wood, wood_n, wood_r, along_x)
	_add_wall_part(center, along_off + width * 0.5 - casing * 0.5, 0.0, base_y + head * 0.5,
		casing, head, casing_d, frame_color, wood, wood_n, wood_r, along_x)
	_add_wall_part(center, along_off, 0.0, base_y + head - casing * 0.5, width, casing,
		casing_d, frame_color, wood, wood_n, wood_r, along_x)
	var leaf_h := head - casing - 0.03
	var leaf_y := base_y + leaf_h * 0.5 + 0.01
	var leaf_color := Color(0.46, 0.36, 0.27)
	if width > 4.0:
		# 4 米以上是仓库大门：只留卷帘盒和门套，门洞全开（货车要能过）
		_add_wall_part(center, along_off, 0.0, base_y + head + 0.14, width, 0.26, thick + 0.05,
			Color(0.36, 0.35, 0.33), metal, metal_n, metal_r, along_x)
		return
	# 每扇门板离墙内面 4 厘米，平贴墙上
	var flat := side * (thick * 0.5 + 0.04)
	var hinge_l := along_off - width * 0.5 + casing + 0.005
	var hinge_r := along_off + width * 0.5 - casing - 0.005
	if width > 2.2:
		# 店门：两扇常开、平贴在洞口两侧的外墙上，中间 1.8 米全空
		var store_w: float = minf(leaf_w, width * 0.5 - casing - 0.02)
		_add_wall_part(center, hinge_l - store_w * 0.5, flat, leaf_y, store_w, leaf_h, 0.045,
			leaf_color, wood, wood_n, wood_r, along_x)
		_add_wall_part(center, hinge_r + store_w * 0.5, flat, leaf_y, store_w, leaf_h, 0.045,
			leaf_color, wood, wood_n, wood_r, along_x)
		return
	var usable := width - casing * 2.0
	var main_w: float = minf(leaf_w, usable - 0.2)
	var sec_w := usable - main_w - 0.02
	if closed:
		# 虚掩：母扇在洞口里，子扇补上剩下的宽度
		_add_wall_part(center, hinge_l + main_w * 0.5, 0.0, leaf_y, main_w, leaf_h, 0.045,
			leaf_color, wood, wood_n, wood_r, along_x)
		if sec_w > 0.2:
			_add_wall_part(center, hinge_r - sec_w * 0.5, 0.0, leaf_y, sec_w, leaf_h, 0.045,
				leaf_color * 1.06, wood, wood_n, wood_r, along_x)
		return
	# 开着：母扇平贴洞口左侧的墙，子扇平贴右侧，净宽 1.6 米全让出来
	_add_wall_part(center, hinge_l - main_w * 0.5, flat, leaf_y, main_w, leaf_h, 0.045,
		leaf_color, wood, wood_n, wood_r, along_x)
	_add_wall_part(center, hinge_l - main_w + 0.06, flat + side * 0.04, base_y + 1.0,
		0.05, 0.05, 0.05, Color(0.62, 0.58, 0.48), metal, metal_n, metal_r, along_x)
	if sec_w > 0.2:
		_add_wall_part(center, hinge_r + sec_w * 0.5, flat, leaf_y, sec_w, leaf_h, 0.045,
			leaf_color * 1.06, wood, wood_n, wood_r, along_x)


## 带真窗洞的外墙：窗下墙 + 过梁 + 窗间墙垛，洞口本身没有碰撞，
## 玩家可以站在窗边直接向外射击。窗位公式与窗框共用 _window_offsets。
func _add_wall_with_windows(center: Vector3, size: Vector3, base_y: float,
		along_x: bool, count: int, finish: Dictionary = {}, skirt_sides: Array = [],
		sill_y := -1.0) -> void:
	var along_len: float = size.x if along_x else size.z
	var thick: float = size.z if along_x else size.x
	if finish.is_empty():
		finish = _concrete_finish()
	var sill: float = (base_y + WIN_SILL) if sill_y < 0.0 else sill_y
	var ops: Array = []
	for off in _window_offsets(along_len, count):
		ops.append(_wall_opening(off, WIN_W, sill - base_y, sill - base_y + WIN_H, "window"))
	_add_wall(center, along_len, thick, size.y, base_y, ops, along_x, finish, skirt_sides)
	for off in _window_offsets(along_len, count):
		_add_window_dressing(center, off, thick, sill, along_x)


## 带门洞的墙（一层入户 / 内隔墙都走这里）。
func _add_wall_with_door(center: Vector3, size: Vector3, door_w: float, along_x: bool,
		head := DOOR_HEAD, finish: Dictionary = {}, skirt_sides: Array = [],
		leaf_w := DOOR_LEAF_W, closed := true, side := 1.0) -> void:
	var along_len: float = size.x if along_x else size.z
	var thick: float = size.z if along_x else size.x
	if finish.is_empty():
		finish = _concrete_finish()
	var base_y := center.y - size.y * 0.5
	var door_head: float = clampf(head, 1.2, size.y - 0.05)
	_add_wall(center, along_len, thick, size.y, base_y, [_wall_opening(0.0, door_w, 0.0, door_head, "door")],
		along_x, finish, skirt_sides)
	_add_door_dressing(center, 0.0, thick, base_y, along_x, door_w, door_head, side, leaf_w, closed)


## 楼板：平屋顶盖板 + 檐口 + 女儿墙 + 雨落管。
## 女儿墙只在没有自带女儿墙的地图上补：废墟街区按屋顶坡道缺口自己拼 0.5 米矮墙
## （见 ruined_city_builder._add_parapets），这里再叠一圈会挡住坡道口。
func _add_roof(w: float, d: float, top_y: float) -> void:
	# 盖板比外包尺寸小 2 厘米：边缘由檐口压住，不会和外墙外皮共面
	_add_box(Vector3(0, top_y + ROOF_T * 0.5, 0), Vector3(w - 0.04, ROOF_T, d - 0.04),
		COLOR_ROOF, 0.0, _get_concrete(), _get_concrete_normal(), _get_concrete_rough())
	var coping_y := top_y + ROOF_T
	_add_cornice(w, d, coping_y)
	if not has_method("_add_parapets"):
		_add_parapet_ring(w, d, coping_y)
	_add_rain_pipes(w, d, coping_y)


## 层间腰线：楼板边缘在外立面上本来就有一道线脚。它同时把楼层标高上两条墙板的
## 共面接缝盖掉——相邻墙板盒子各放大 1 厘米，正面共面会在每层腰线上闪一条细缝，
## 有了这道 8 厘米高、挑出 3 厘米的腰线，接缝落在它后面就不闪了。
func _add_floor_bands(w: float, d: float, floors: int, floor_h: float) -> void:
	var finish := _concrete_finish()
	var color: Color = finish["tint"] * 1.05
	var tex: Texture2D = finish["tex"]
	var nrm: Texture2D = finish["normal"]
	var rgh: Texture2D = finish["rough"]
	for i in range(1, floors):
		var y := floor_h * float(i)
		_add_mesh_box(Vector3(0, y, -(d * 0.5 + 0.015)), Vector3(w + 0.06, 0.08, 0.05),
			color, tex, nrm, rgh)
		_add_mesh_box(Vector3(0, y, d * 0.5 + 0.015), Vector3(w + 0.06, 0.08, 0.05),
			color, tex, nrm, rgh)
		_add_mesh_box(Vector3(-(w * 0.5 + 0.015), y, 0), Vector3(0.05, 0.08, d - 0.06),
			color, tex, nrm, rgh)
		_add_mesh_box(Vector3(w * 0.5 + 0.015, y, 0), Vector3(0.05, 0.08, d - 0.06),
			color, tex, nrm, rgh)


## 檐口：压在外墙顶端、四周挑出 0.15 米。
func _add_cornice(w: float, d: float, top_y: float) -> void:
	var out := CORNICE_OUT
	var y := top_y + CORNICE_H * 0.5 - 0.01
	var finish := _concrete_finish()
	var color: Color = finish["tint"]
	var tex: Texture2D = finish["tex"]
	var nrm: Texture2D = finish["normal"]
	var rgh: Texture2D = finish["rough"]
	# 沿 X 的两条吃掉转角，避免四面在角上叠出 z-fighting
	_add_mesh_box(Vector3(0, y, -(d * 0.5 + out * 0.5 - 0.02)),
		Vector3(w + out * 2.0, CORNICE_H, out + 0.06), color, tex, nrm, rgh)
	_add_mesh_box(Vector3(0, y, d * 0.5 + out * 0.5 - 0.02),
		Vector3(w + out * 2.0, CORNICE_H, out + 0.06), color, tex, nrm, rgh)
	_add_mesh_box(Vector3(-(w * 0.5 + out * 0.5 - 0.02), y, 0),
		Vector3(out + 0.06, CORNICE_H, d - out * 2.0), color, tex, nrm, rgh)
	_add_mesh_box(Vector3(w * 0.5 + out * 0.5 - 0.02, y, 0),
		Vector3(out + 0.06, CORNICE_H, d - out * 2.0), color, tex, nrm, rgh)


## 女儿墙：0.9 米高、0.12 米厚，顶上一道 6 厘米压顶，四周合围。
func _add_parapet_ring(w: float, d: float, top_y: float) -> void:
	var finish := _concrete_finish()
	var color: Color = finish["tint"]
	var tex: Texture2D = finish["tex"]
	var nrm: Texture2D = finish["normal"]
	var rgh: Texture2D = finish["rough"]
	var y := top_y + PARAPET_HEIGHT * 0.5
	var t := PARAPET_THICK
	_add_mesh_box(Vector3(0, y, -(d * 0.5 - t * 0.5)), Vector3(w, PARAPET_HEIGHT, t), color, tex, nrm, rgh)
	_add_mesh_box(Vector3(0, y, d * 0.5 - t * 0.5), Vector3(w, PARAPET_HEIGHT, t), color, tex, nrm, rgh)
	_add_mesh_box(Vector3(-(w * 0.5 - t * 0.5), y, 0), Vector3(t, PARAPET_HEIGHT, d - t * 2.0), color, tex, nrm, rgh)
	_add_mesh_box(Vector3(w * 0.5 - t * 0.5, y, 0), Vector3(t, PARAPET_HEIGHT, d - t * 2.0), color, tex, nrm, rgh)
	# 压顶
	var cap_y := top_y + PARAPET_HEIGHT + 0.03
	var cap_t := t + 0.05
	_add_mesh_box(Vector3(0, cap_y, -(d * 0.5 - t * 0.5)), Vector3(w, 0.06, cap_t),
		Color(0.62, 0.61, 0.58), tex, nrm, rgh)
	_add_mesh_box(Vector3(0, cap_y, d * 0.5 - t * 0.5), Vector3(w, 0.06, cap_t),
		Color(0.62, 0.61, 0.58), tex, nrm, rgh)
	_add_mesh_box(Vector3(-(w * 0.5 - t * 0.5), cap_y, 0), Vector3(cap_t, 0.06, d - t * 2.0),
		Color(0.62, 0.61, 0.58), tex, nrm, rgh)
	_add_mesh_box(Vector3(w * 0.5 - t * 0.5, cap_y, 0), Vector3(cap_t, 0.06, d - t * 2.0),
		Color(0.62, 0.61, 0.58), tex, nrm, rgh)


## 雨落管：φ0.1 的圆管贴着四角从地面通到檐口下，另外各配一截落水口弯头。
func _add_rain_pipes(w: float, d: float, top_y: float) -> void:
	var pipe_color := Color(0.34, 0.33, 0.31)
	var pipe_h := maxf(1.0, top_y - CORNICE_H)
	for sx_p: float in [-1.0, 1.0]:
		for sz_p: float in [-1.0, 1.0]:
			var x := sx_p * (w * 0.5 - 0.22)
			var z := sz_p * (d * 0.5 + DOWNPIPE_D * 0.5 + 0.02)
			_add_cylinder(Vector3(x, pipe_h * 0.5 + 0.05, z), DOWNPIPE_D, pipe_h, pipe_color)
			# 落水口：管底往街道方向伸一小段，别让水直接顺着墙根流
			_add_mesh_box(Vector3(x, 0.12, z + sz_p * 0.1),
				Vector3(DOWNPIPE_D, 0.16, 0.24), pipe_color,
				_get_metal_color(), _get_metal_normal(), _get_metal_rough())


## 圆柱（雨落管）：合并进楼体缓冲，不建刚体。
func _add_cylinder(pos: Vector3, radius: float, height: float, color: Color) -> void:
	var cyl := CylinderMesh.new()
	cyl.top_radius = radius * 0.5
	cyl.bottom_radius = radius * 0.5
	cyl.height = height
	cyl.radial_segments = 6
	cyl.rings = 1
	var mat := _material_for(color, _get_metal_color(), _get_metal_normal(),
		_get_metal_rough(), 0.0, Vector3(radius, height, radius))
	_queue_merge(cyl, Transform3D(Basis(), pos), mat)


func _add_floor_slabs(w: float, d: float, sx: float, sz: float, hole_z: float, floor_y: float, f: Dictionary) -> void:
	var slab_y := floor_y - SLAB_T * 0.5
	# 楼板比外包尺寸小一圈、再咬进墙里 2 厘米：板边不出现在外立面上，
	# 也不会和外墙外皮共面（共面会在每层腰线上闪一条细缝）。
	w = w - WALL_T * 2.0 + 0.04
	d = d - WALL_T * 2.0 + 0.04
	# 两块长方体拼出带洞楼板：先铺洞的 z 范围之外，再补洞的 z 范围内、x 在洞外侧的部分。
	# 洞深 6 米，整段楼梯和平台都在洞里，楼梯正上方没有任何楼板。
	_add_box(Vector3(0, slab_y, -sz * (STAIR_HOLE_D * 0.5)), Vector3(w, SLAB_T, d - STAIR_HOLE_D), f["tint"], 0.0, f["tex"], f["normal"], f["rough"])
	_add_box(Vector3(-sx * (STAIR_HOLE_W * 0.5), slab_y, hole_z), Vector3(w - STAIR_HOLE_W, SLAB_T, STAIR_HOLE_D), f["tint"], 0.0, f["tex"], f["normal"], f["rough"])


func _add_stair_rail(x: float, z_a: float, z_b: float, tilt: float, slope_len: float, slope_mid_y: float) -> void:
	# 扶手沿楼梯坡度斜着走：0.9 米高、水平方向只占 8 厘米，不占踏面也不挡导航。
	var rail_y := slope_mid_y + 0.1 + RAIL_H * 0.5 * cos(tilt)
	_add_ramp(Vector3(x, rail_y, (z_a + z_b) * 0.5), Vector3(0.08, RAIL_H, slope_len), tilt)


func _add_stair_rails(rail_x: float, z_a: float, z_b: float, tilt: float, slope_len: float, slope_mid_y: float) -> void:
	# 民居 / 店铺单跑楼梯：两侧各一条护栏，不挡上下两个口子。
	for side: float in [-1.0, 1.0]:
		_add_stair_rail(rail_x + side * (STAIR_WIDTH * 0.5 + 0.04), z_a, z_b, tilt, slope_len, slope_mid_y)


func _add_landing_guard(x: float, z: float, depth: float, floor_y: float) -> void:
	# 平台靠外墙一侧的洞边补一段直护栏，防止从平台侧面踏空；出口在另一侧，不会被挡。
	_add_box(Vector3(x, floor_y + RAIL_H * 0.5, z), Vector3(0.08, RAIL_H, depth), COLOR_WALL, 0.0, _get_concrete(), _get_concrete_normal(), _get_concrete_rough())


func _door_rects_four(w: float, d: float) -> Array[Rect2]:
	var out: Array[Rect2] = []
	# 四个门洞：门宽 3.0，两侧再各留 0.8，进深 2.3，家具不摆进这块通道。
	out.append(Rect2(-2.3, -d * 0.5 - 0.3, 4.6, 2.3))
	out.append(Rect2(-2.3, d * 0.5 - 2.0, 4.6, 2.3))
	out.append(Rect2(-w * 0.5 - 0.3, -2.3, 2.3, 4.6))
	out.append(Rect2(w * 0.5 - 2.0, -2.3, 2.3, 4.6))
	return out


func _door_rects_shop(w: float, d: float) -> Array[Rect2]:
	var out: Array[Rect2] = []
	out.append(Rect2(-2.2, -d * 0.5 - 0.3, 4.4, 2.5))
	out.append(Rect2(-1.8, d * 0.5 - 2.0, 3.6, 2.3))
	return out


func _build_house(size: Vector2, sx: float, sz: float, index: int, rng: RandomNumberGenerator) -> Dictionary:
	var w := size.x
	var d := size.y
	var half_w := w * 0.5
	var half_d := d * 0.5
	# 墙中心线退到轮廓内侧半个墙厚：外墙外皮正好落在 buildings 的 size 上，
	# 楼板／屋顶／檐口都以这个外皮对齐，转角不会露出半截墙。
	var wall_x := half_w - WALL_T * 0.5
	var wall_z := half_d - WALL_T * 0.5
	var wall_y := FLOOR_H * 0.5
	var upper_y := FLOOR_H * 1.5
	var extra_room := rng.randf() < 0.5
	var part_z := -sz * d * 0.2
	var f := _pick_floor(index)
	var facade := _facade(index)
	var inside := _interior_finish()

	# 一层四面各一个入户门（门扇 1.0×2.1、洞口净宽 1.2、门头 2.1），对穿两个方向，
	# AI 可以从任意一条街道直接突入；内侧补踢脚线。
	_add_wall_with_door(Vector3(0, wall_y, -wall_z), Vector3(w, FLOOR_H, WALL_T),
		ENTRY_W, true, ENTRY_HEAD, facade, [1.0], ENTRY_LEAF_W, false, 1.0)
	_add_wall_with_door(Vector3(0, wall_y, wall_z), Vector3(w, FLOOR_H, WALL_T),
		ENTRY_W, true, ENTRY_HEAD, facade, [-1.0], ENTRY_LEAF_W, false, -1.0)
	# 两侧墙比外包尺寸短两个墙厚，正好嵌在前后墙之间：转角不出现共面（共面会闪 z-fighting）
	_add_wall_with_door(Vector3(-wall_x, wall_y, 0), Vector3(WALL_T, FLOOR_H, d - WALL_T * 2.0),
		ENTRY_W, false, ENTRY_HEAD, facade, [1.0], ENTRY_LEAF_W, false, 1.0)
	_add_wall_with_door(Vector3(wall_x, wall_y, 0), Vector3(WALL_T, FLOOR_H, d - WALL_T * 2.0),
		ENTRY_W, false, ENTRY_HEAD, facade, [-1.0], ENTRY_LEAF_W, false, -1.0)

	# 二层外墙开真窗：窗台 0.9、洞口 1.2×1.5、窗顶 2.4、上面 0.35 米过梁，
	# 玩家能站在窗边向外射击。窗洞本身没有碰撞，窗框和玻璃只是视觉件。
	for sz_wall: float in [-1.0, 1.0]:
		_add_wall_with_windows(Vector3(0, upper_y, sz_wall * wall_z),
			Vector3(w, FLOOR_H, WALL_T), FLOOR_H, true, _window_count(w), facade, [-sz_wall])
	for sx_wall: float in [-1.0, 1.0]:
		_add_wall_with_windows(Vector3(sx_wall * wall_x, upper_y, 0),
			Vector3(WALL_T, FLOOR_H, d - WALL_T * 2.0), FLOOR_H, false,
			_window_count(d - WALL_T * 2.0), facade, [-sx_wall])

	# 隔墙（0.12 厚、白灰面）放在楼梯的反侧，既不挡楼梯口，也给二层留出两个可交火的房间。
	if extra_room:
		_add_wall_with_door(Vector3(0, wall_y, part_z), Vector3(w * 0.9, FLOOR_H, WALL_T_IN),
			DOOR_W, true, DOOR_HEAD, inside, [-1.0, 1.0], DOOR_LEAF_W, false)
	_add_wall_with_door(Vector3(0, upper_y, part_z), Vector3(w * 0.9, FLOOR_H, WALL_T_IN),
		DOOR_W, true, DOOR_HEAD, inside, [-1.0, 1.0], DOOR_LEAF_W, false)
	# 更大的房子再补一道垂直隔墙，把每层拆成三个房间；楼梯在 +sx 侧，隔墙放反侧。
	var cross_x := -sx * w * 0.16
	var has_cross := w >= 16.0
	if has_cross:
		_add_wall_with_door(Vector3(cross_x, wall_y, 0),
			Vector3(WALL_T_IN, FLOOR_H, d * 0.62), DOOR_W, false, DOOR_HEAD, inside,
			[-1.0, 1.0], DOOR_LEAF_W, false)
		_add_wall_with_door(Vector3(cross_x, upper_y, 0),
			Vector3(WALL_T_IN, FLOOR_H, d * 0.62), DOOR_W, false, DOOR_HEAD, inside,
			[-1.0, 1.0], DOOR_LEAF_W, false)

	_add_box(Vector3(0, 0.02, 0), Vector3(w - WALL_T * 2.0 + 0.04, 0.04, d - WALL_T * 2.0 + 0.04),
		f["tint"], 0.0, f["tex"], f["normal"], f["rough"])

	var hole_x := sx * (half_w - STAIR_HOLE_W * 0.5)
	var hole_z := sz * (half_d - STAIR_HOLE_D * 0.5)
	_add_floor_slabs(w, d, sx, sz, hole_z, FLOOR_H, f)
	_add_floor_bands(w, d, 2, FLOOR_H)
	_add_roof(w, d, FLOOR_H * 2.0)

	# 楼梯从一层踏到二层：整段踏步和顶部平台都落在 4×6 的洞里，头顶全程没有楼板。
	# 扶手仍沿梯段坡度做斜杆（扶手本来就是斜的），只是不再是"一整块斜面"。
	var pitch := atan2(STAIR_RISE, STAIR_RUN)
	var slope_len := sqrt(STAIR_RUN * STAIR_RUN + STAIR_RISE * STAIR_RISE)
	var slope_mid_y := (FLOOR_H + STAIR_BOTTOM) * 0.5 - 0.1 * cos(pitch)
	var top_z := sz * (half_d - STAIR_LANDING)
	var bottom_z := top_z - sz * STAIR_RUN
	_add_stair_steps(Vector3(hole_x, 0.0, bottom_z), sz)
	_add_stair_rails(hole_x, top_z, bottom_z, -sz * pitch, slope_len, slope_mid_y)
	# 平台从二层楼板边一直铺到楼梯顶，宽度覆盖梯段 + 到楼板的 1 米横向空隙。
	var landing_x := hole_x - sx * 0.5
	var landing_z := sz * (half_d - STAIR_LANDING * 0.5)
	_add_box(Vector3(landing_x, FLOOR_H - SLAB_T * 0.5, landing_z), Vector3(3.0, SLAB_T, STAIR_LANDING), f["tint"], 0.0, f["tex"], f["normal"], f["rough"])
	_add_landing_guard(hole_x + sx * 1.0, landing_z, STAIR_LANDING, FLOOR_H)

	# 窗框 / 玻璃 / 窗台板由 _add_wall_with_windows 逐樘补上，这里不再单独摆窗。

	# 每层两盏顶灯 + 灯板，房间深处和楼梯口都能看清；几十盏灯一律关阴影。
	_add_room_lights(w, FLOOR_H - SLAB_T)
	_add_room_lights(w, FLOOR_H * 2.0 - ROOF_T)

	var hole_rect := Rect2(hole_x - STAIR_HOLE_W * 0.5, hole_z - STAIR_HOLE_D * 0.5, STAIR_HOLE_W, STAIR_HOLE_D)
	var stair_rect := Rect2(hole_x - STAIR_WIDTH * 0.5 - 0.2, minf(top_z, bottom_z) - 0.2, STAIR_WIDTH + 0.4, STAIR_RUN + 0.4)
	var blockers := _door_rects_four(w, d)
	if extra_room:
		blockers.append(Rect2(-w * 0.45, part_z - 0.3, w * 0.9, 0.6))
	if has_cross:
		blockers.append(Rect2(cross_x - 0.3, -d * 0.31 - 0.3, 0.6, d * 0.62 + 0.6))
	# 楼梯洞和梯段占地，家具绝不能压上去。
	blockers.append(hole_rect.grow(0.3))
	blockers.append(stair_rect.grow(0.3))

	# 一层掩体：优先放在远离楼梯的一角，放不下就跳过，绝不和门洞 / 楼梯重叠。
	var cover_a_pos := Vector3(-sx * w * 0.28, 0.55, -sz * d * 0.28)
	var cover_a_rect := _rect_at(cover_a_pos, Vector2(2.4, 1.2))
	if _rect_free(cover_a_rect, blockers):
		_add_cover_block(cover_a_pos, Vector3(2.4, 1.1, 1.2))
		blockers.append(cover_a_rect.grow(0.2))
	var cover_b_pos := Vector3(sx * w * 0.06, 0.55, -sz * d * 0.06)
	var cover_b_rect := _rect_at(cover_b_pos, Vector2(1.2, 2.4))
	if _rect_free(cover_b_rect, blockers):
		_add_cover_block(cover_b_pos, Vector3(1.2, 1.1, 2.4))
		blockers.append(cover_b_rect.grow(0.2))

	_add_interior_furniture(size, index, extra_room, part_z, blockers, 0.04)
	# 楼梯起止点回传给 _add_building：截图脚本和冒烟测试要用它验证"真的能上楼"。
	return {
		"floors": 2,
		"height": FLOOR_H * 2.0 + ROOF_T,
		"stair": Vector3(hole_x, 0.1, bottom_z),
		"stair_top": Vector3(hole_x, 0.1, top_z),
	}


func _build_shop(size: Vector2, sx: float, sz: float, index: int, rng: RandomNumberGenerator) -> Dictionary:
	var w := size.x
	var d := size.y
	var half_w := w * 0.5
	var half_d := d * 0.5
	var wall_x := half_w - WALL_T * 0.5
	var wall_z := half_d - WALL_T * 0.5
	var wall_y := FLOOR_H * 0.5
	var upper_y := FLOOR_H * 1.5
	var part_z := -sz * d * 0.2
	var f := _pick_floor(index)
	var facade := _facade(index + 1)
	var inside := _interior_finish()
	var store_head := 2.4

	# 一层正面（局部 -z）是 3.6 米店门（两扇常开的门扇 + 门套），背面一个 1.2 米后门，
	# 两侧是清水混凝土实墙，形成大开间。
	_add_wall_with_door(Vector3(0, wall_y, -wall_z), Vector3(w, FLOOR_H, WALL_T),
		3.6, true, store_head, facade, [1.0], DOOR_LEAF_W, false, 1.0)
	_add_wall_with_door(Vector3(0, wall_y, wall_z), Vector3(w, FLOOR_H, WALL_T),
		DOOR_W, true, DOOR_HEAD, facade, [-1.0], DOOR_LEAF_W, false, -1.0)
	_add_box(Vector3(-wall_x, wall_y, 0), Vector3(WALL_T, FLOOR_H, d - WALL_T * 2.0), facade["tint"], 0.0,
		facade["tex"], facade["normal"], facade["rough"], facade["rough_base"])
	_add_box(Vector3(wall_x, wall_y, 0), Vector3(WALL_T, FLOOR_H, d - WALL_T * 2.0), facade["tint"], 0.0,
		facade["tex"], facade["normal"], facade["rough"], facade["rough_base"])
	# 一层两侧墙的内面补踢脚线
	_add_skirting(Vector3(-wall_x, wall_y, 0), d - WALL_T * 2.0, WALL_T, 0.0, false, 1.0, [])
	_add_skirting(Vector3(wall_x, wall_y, 0), d - WALL_T * 2.0, WALL_T, 0.0, false, -1.0, [])

	# 二层真窗外墙 + 一道隔墙。
	for sz_wall: float in [-1.0, 1.0]:
		_add_wall_with_windows(Vector3(0, upper_y, sz_wall * wall_z),
			Vector3(w, FLOOR_H, WALL_T), FLOOR_H, true, _window_count(w), facade, [-sz_wall])
	for sx_wall: float in [-1.0, 1.0]:
		_add_wall_with_windows(Vector3(sx_wall * wall_x, upper_y, 0),
			Vector3(WALL_T, FLOOR_H, d - WALL_T * 2.0), FLOOR_H, false,
			_window_count(d - WALL_T * 2.0), facade, [-sx_wall])
	_add_wall_with_door(Vector3(0, upper_y, part_z), Vector3(w * 0.9, FLOOR_H, WALL_T_IN),
		DOOR_W, true, DOOR_HEAD, inside, [-1.0, 1.0], DOOR_LEAF_W, false)
	# 大店铺的二楼再补一道垂直隔墙，楼上从大开间变成三间房。
	var shop_cross_x := -w * 0.16
	var shop_has_cross := w >= 16.0
	if shop_has_cross:
		_add_wall_with_door(Vector3(shop_cross_x, upper_y, 0),
			Vector3(WALL_T_IN, FLOOR_H, d * 0.6), DOOR_W, false, DOOR_HEAD, inside,
			[-1.0, 1.0], DOOR_LEAF_W, false)

	_add_box(Vector3(0, 0.02, 0), Vector3(w - WALL_T * 2.0 + 0.04, 0.04, d - WALL_T * 2.0 + 0.04),
		f["tint"], 0.0, f["tex"], f["normal"], f["rough"])

	var hole_x := sx * (half_w - STAIR_HOLE_W * 0.5)
	var hole_z := sz * (half_d - STAIR_HOLE_D * 0.5)
	_add_floor_slabs(w, d, sx, sz, hole_z, FLOOR_H, f)
	_add_floor_bands(w, d, 2, FLOOR_H)
	_add_roof(w, d, FLOOR_H * 2.0)

	var pitch := atan2(STAIR_RISE, STAIR_RUN)
	var slope_len := sqrt(STAIR_RUN * STAIR_RUN + STAIR_RISE * STAIR_RISE)
	var slope_mid_y := (FLOOR_H + STAIR_BOTTOM) * 0.5 - 0.1 * cos(pitch)
	var top_z := sz * (half_d - STAIR_LANDING)
	var bottom_z := top_z - sz * STAIR_RUN
	_add_stair_steps(Vector3(hole_x, 0.0, bottom_z), sz)
	_add_stair_rails(hole_x, top_z, bottom_z, -sz * pitch, slope_len, slope_mid_y)
	var landing_x := hole_x - sx * 0.5
	var landing_z := sz * (half_d - STAIR_LANDING * 0.5)
	_add_box(Vector3(landing_x, FLOOR_H - SLAB_T * 0.5, landing_z), Vector3(3.0, SLAB_T, STAIR_LANDING), f["tint"], 0.0, f["tex"], f["normal"], f["rough"])
	_add_landing_guard(hole_x + sx * 1.0, landing_z, STAIR_LANDING, FLOOR_H)

	# 橱窗（店面玻璃）：金属框合并进楼体，玻璃本身换成可击破件——
	# 默认半透明（夜里能看见店里的灯），一发子弹就碎，碎了以后店面直接能进。
	var pane_h := store_head - 0.15
	var pane_w := half_w - 1.8 - 0.5
	if pane_w > 1.0:
		for s: float in [-1.0, 1.0]:
			var px: float = s * (1.8 + 0.25 + pane_w * 0.5)
			_add_mesh_box(Vector3(px, 1.25, -half_d - 0.03), Vector3(pane_w, pane_h + 0.2, 0.06), Color(0.16, 0.18, 0.2), _get_metal_color(), _get_metal_normal(), _get_metal_rough())
			BreakableGlass.spawn(_parent(), _to_world(Vector3(px, 1.25, -half_d - 0.06)), 0.0,
				Vector3(pane_w - 0.14, pane_h, 0.02))
	# 门头雨棚：挂在店门门头（2.4 米）以上，挑出 0.65 米
	_add_mesh_box(Vector3(0, store_head + 0.35, -half_d - 0.65), Vector3(4.2, 0.1, 1.2), Color(0.55, 0.16, 0.12), _get_metal_color(), _get_metal_normal(), _get_metal_rough())

	# 柜台摆在大门一侧，别把 3.6 米店门堵死。
	var counter_x := -sx * w * 0.22
	Furniture.build_counter(_parent(), Vector3(counter_x, 0.04, -half_d + 0.9), 0.0)
	_box_bodies += 1

	var hole_rect := Rect2(hole_x - STAIR_HOLE_W * 0.5, hole_z - STAIR_HOLE_D * 0.5, STAIR_HOLE_W, STAIR_HOLE_D)
	var stair_rect := Rect2(hole_x - STAIR_WIDTH * 0.5 - 0.2, minf(top_z, bottom_z) - 0.2, STAIR_WIDTH + 0.4, STAIR_RUN + 0.4)
	var blockers := _door_rects_shop(w, d)
	blockers.append(Rect2(counter_x - 1.3, -half_d + 0.45, 2.6, 0.9))
	blockers.append(hole_rect.grow(0.3))
	blockers.append(stair_rect.grow(0.3))

	var zone_g := Rect2(-half_w + 0.7, -half_d + 2.2, w - 1.4, d - 2.9)
	for kind_g: String in ["fridge", "washer", "sink", "stove"]:
		_place_furniture(kind_g, zone_g, rng, blockers, 0.04)

	# 二层家具单独一套 blocker：允许和一层在平面位置上重叠但不穿模。
	var upper_blockers: Array[Rect2] = []
	upper_blockers.append(hole_rect.grow(0.3))
	upper_blockers.append(stair_rect.grow(0.3))
	upper_blockers.append(Rect2(-w * 0.45, part_z - 0.3, w * 0.9, 0.6))
	if shop_has_cross:
		upper_blockers.append(Rect2(shop_cross_x - 0.3, -d * 0.3 - 0.3, 0.6, d * 0.6 + 0.6))
	var zone_u := Rect2(-half_w + 0.7, -half_d + 0.7, w - 1.4, d - 1.4)
	for kind_u: String in ["desk", "shelf", "table"]:
		_place_furniture(kind_u, zone_u, rng, upper_blockers, FLOOR_H + 0.04)

	# 窗框 / 玻璃 / 窗台板由 _add_wall_with_windows 逐樘补上。
	_add_room_lights(w, FLOOR_H - SLAB_T)
	_add_room_lights(w, FLOOR_H * 2.0 - ROOF_T)
	# 橱窗内侧再补一盏灯，夜里从街上就能看见店面；范围压小，不把光漏到马路中央。
	_add_lamp(Vector3(0, 2.7, -half_d + 1.0), LAMP_WARM, 2.4, 9.0, false)
	return {
		"floors": 2,
		"height": FLOOR_H * 2.0 + ROOF_T,
		"stair": Vector3(hole_x, 0.1, bottom_z),
		"stair_top": Vector3(hole_x, 0.1, top_z),
	}


func _build_warehouse(size: Vector2, index: int, rng: RandomNumberGenerator) -> Dictionary:
	var w := size.x
	var d := size.y
	var half_w := w * 0.5
	var half_d := d * 0.5
	var wall_x := half_w - WALL_T * 0.5
	var wall_z := half_d - WALL_T * 0.5
	var wall_y := WAREHOUSE_H * 0.5
	var f := _pick_floor(index)
	var facade := _facade(index + 2)

	# 单层挑高，只在前后开 6 米×4 米的货车大门（卷帘），货车可以直接对穿。
	_add_wall_with_door(Vector3(0, wall_y, -wall_z), Vector3(w, WAREHOUSE_H, WALL_T),
		6.0, true, 4.0, facade, [1.0], DOOR_LEAF_W, false, 1.0)
	_add_wall_with_door(Vector3(0, wall_y, wall_z), Vector3(w, WAREHOUSE_H, WALL_T),
		6.0, true, 4.0, facade, [-1.0], DOOR_LEAF_W, false, -1.0)
	# 两侧外墙开真窗：窗台 3.3 米（避开车顶与货架），窗顶 4.8，上面 0.35 米过梁到 5.15。
	for sx_wall: float in [-1.0, 1.0]:
		_add_wall_with_windows(Vector3(sx_wall * wall_x, wall_y, 0),
			Vector3(WALL_T, WAREHOUSE_H, d - WALL_T * 2.0), 0.0, false,
			_window_count(d - WALL_T * 2.0), facade, [-sx_wall], 3.3)

	_add_box(Vector3(0, 0.02, 0), Vector3(w - WALL_T * 2.0 + 0.04, 0.04, d - WALL_T * 2.0 + 0.04),
		f["tint"], 0.0, f["tex"], f["normal"], f["rough"])
	_add_roof(w, d, WAREHOUSE_H)
	# 挑高 5.5 米：灯吊到 4.5 米，范围放大到 18 米才照得到地面和货架。
	var panel_y := WAREHOUSE_H - ROOF_T - 0.04
	for side: float in [-1.0, 1.0]:
		var x := side * clampf(w * 0.22, 2.0, 5.0)
		_add_lamp(Vector3(x, 4.5, 0.0), LAMP_WARM, ROOM_LIGHT_ENERGY, 18.0, false)
		_add_lamp_panel(Vector3(x, panel_y, 0.0), Vector3(2.4, 0.06, 0.8))

	var blockers: Array[Rect2] = []
	blockers.append(Rect2(-3.6, -half_d - 0.5, 7.2, 3.0))
	blockers.append(Rect2(-3.6, half_d - 2.5, 7.2, 3.0))
	# 正对两个大门的中央通道必须留空，否则叉车 / 玩家 / AI 都会堵死。
	blockers.append(Rect2(-3.2, -half_d, 6.4, d))

	# 角落堆两摞木箱当室内掩体，给进入仓库的 AI 一点可用掩体点。
	var cover_pos := Vector3(-half_w * 0.62, 0.55, -half_d * 0.55)
	var cover_rect := _rect_at(cover_pos, Vector2(2.2, 1.2))
	if _rect_free(cover_rect, blockers):
		_add_cover_block(cover_pos, Vector3(2.2, 1.1, 1.2))
		blockers.append(cover_rect.grow(0.2))

	var zone_w := (w - 1.4) * 0.5 - 1.6
	var z_left := Rect2(-half_w + 0.7, -half_d + 1.6, zone_w, d - 3.2)
	var z_right := Rect2(half_w - 0.7 - zone_w, -half_d + 1.6, zone_w, d - 3.2)
	for kind_l: String in ["shelf", "crates", "barrel", "pallet"]:
		_place_furniture(kind_l, z_left, rng, blockers, 0.04)
	for kind_r: String in ["shelf", "crates", "pallet"]:
		_place_furniture(kind_r, z_right, rng, blockers, 0.04)

	# 仓库单层，没有楼梯；显式给零向量，避免调用方把"没有二楼"误判成缺陷。
	return {"floors": 1, "height": WAREHOUSE_H + ROOF_T,
		"stair": Vector3.ZERO, "stair_top": Vector3.ZERO}


func _build_apartment(size: Vector2, sx: float, sz: float, index: int, rng: RandomNumberGenerator) -> Dictionary:
	var w := size.x
	var d := size.y
	var half_w := w * 0.5
	var half_d := d * 0.5
	var wall_x := half_w - WALL_T * 0.5
	var wall_z := half_d - WALL_T * 0.5
	var part_z := -sz * d * 0.2
	var f := _pick_floor(index)
	var facade := _facade(index + 2)
	var inside := _interior_finish()

	# 一层四面入户门（门扇 1.0×2.1）；二层三层外墙开窗，上下只能走室内楼梯。
	var wall_y := APT_FLOOR_H * 0.5
	_add_wall_with_door(Vector3(0, wall_y, -wall_z), Vector3(w, APT_FLOOR_H, WALL_T),
		ENTRY_W, true, ENTRY_HEAD, facade, [1.0], ENTRY_LEAF_W, false, 1.0)
	_add_wall_with_door(Vector3(0, wall_y, wall_z), Vector3(w, APT_FLOOR_H, WALL_T),
		ENTRY_W, true, ENTRY_HEAD, facade, [-1.0], ENTRY_LEAF_W, false, -1.0)
	_add_wall_with_door(Vector3(-wall_x, wall_y, 0), Vector3(WALL_T, APT_FLOOR_H, d - WALL_T * 2.0),
		ENTRY_W, false, ENTRY_HEAD, facade, [1.0], ENTRY_LEAF_W, false, 1.0)
	_add_wall_with_door(Vector3(wall_x, wall_y, 0), Vector3(WALL_T, APT_FLOOR_H, d - WALL_T * 2.0),
		ENTRY_W, false, ENTRY_HEAD, facade, [-1.0], ENTRY_LEAF_W, false, -1.0)
	for floor_i in [1, 2]:
		var y := APT_FLOOR_H * (float(floor_i) + 0.5)
		var base_y := APT_FLOOR_H * float(floor_i)
		for sz_wall: float in [-1.0, 1.0]:
			_add_wall_with_windows(Vector3(0, y, sz_wall * wall_z),
				Vector3(w, APT_FLOOR_H, WALL_T), base_y, true, _window_count(w), facade, [-sz_wall])
		for sx_wall: float in [-1.0, 1.0]:
			_add_wall_with_windows(Vector3(sx_wall * wall_x, y, 0),
				Vector3(WALL_T, APT_FLOOR_H, d - WALL_T * 2.0), base_y, false,
				_window_count(d - WALL_T * 2.0), facade, [-sx_wall])

	# 每层一道隔墙（0.12 厚、白灰面），都放在楼梯反侧。
	for floor_i in 3:
		var y := APT_FLOOR_H * (float(floor_i) + 0.5)
		_add_wall_with_door(Vector3(0, y, part_z), Vector3(w * 0.9, APT_FLOOR_H, WALL_T_IN),
			DOOR_W, true, DOOR_HEAD, inside, [-1.0, 1.0], DOOR_LEAF_W, false)
	# 大公寓再加一道垂直隔墙，每层形成三个房间；楼梯在 +sx 侧，隔墙放反侧。
	var cross_x := -sx * w * 0.16
	var has_cross := w >= 16.0
	if has_cross:
		for floor_i in 3:
			var cy := APT_FLOOR_H * (float(floor_i) + 0.5)
			_add_wall_with_door(Vector3(cross_x, cy, 0),
				Vector3(WALL_T_IN, APT_FLOOR_H, d * 0.58), DOOR_W, false, DOOR_HEAD, inside,
				[-1.0, 1.0], DOOR_LEAF_W, false)

	_add_box(Vector3(0, 0.02, 0), Vector3(w - WALL_T * 2.0, 0.04, d - WALL_T * 2.0),
		f["tint"], 0.0, f["tex"], f["normal"], f["rough"])
	var hole_x := sx * (half_w - STAIR_HOLE_W * 0.5)
	var hole_z := sz * (half_d - STAIR_HOLE_D * 0.5)
	_add_floor_slabs(w, d, sx, sz, hole_z, APT_FLOOR_H, f)
	_add_floor_slabs(w, d, sx, sz, hole_z, APT_FLOOR_H * 2.0, f)
	_add_floor_bands(w, d, 3, APT_FLOOR_H)
	_add_roof(w, d, APT_FLOOR_H * 3.0)

	# 两段楼梯并排放在 4 米宽的洞里，而不是上下叠：上下叠时第二段会压在第一段上方，
	# 接近二层处净空只剩不到 1 米，人根本钻不过去。并排后每段净宽 1.75 米，头顶全程敞开。
	var pitch := atan2(APT_STAIR_RISE, APT_STAIR_RUN)
	var slope_len := sqrt(APT_STAIR_RUN * APT_STAIR_RUN + APT_STAIR_RISE * APT_STAIR_RISE)
	var top_z := sz * (half_d - STAIR_LANDING)
	var bottom_z := top_z - sz * APT_STAIR_RUN
	# 洞的本地坐标 u = sx·(x - hole_x)：u=-2 靠室内楼板，u=+2 靠外墙；两段楼梯各占 1.75 米。
	var lane_a := hole_x - sx * 1.125
	var lane_b := hole_x + sx * 0.625
	# 一段楼梯从一层（0.04）上到二层（3.0），另一段从二层上到三层（6.0）。
	var lower_y := (APT_FLOOR_H + STAIR_BOTTOM) * 0.5 - 0.1 * cos(pitch)
	_add_stair_steps(Vector3(lane_a, 0.0, bottom_z), sz, APT_STAIR_RUN, APT_STAIR_RISE, 1.75)
	# 第一段靠室内一侧由二层楼板边天然挡人（身体会撞到楼板），只需在两段之间加护栏，
	# 防止从第一段侧向踏进第二段下方的空洞。
	_add_stair_rail(hole_x - sx * 0.29, top_z, bottom_z, -sz * pitch, slope_len, lower_y)

	var upper_top_z := top_z - sz * APT_STAIR_RUN
	var upper_y := (APT_FLOOR_H + APT_FLOOR_H * 2.0) * 0.5 - 0.1 * cos(pitch)
	_add_stair_steps(Vector3(lane_b, 0.0, top_z), -sz, APT_STAIR_RUN, APT_FLOOR_H, 1.75, APT_FLOOR_H)
	# 第二段两侧都要护栏：一侧是两段之间，另一侧是贴外墙的 0.5 米空槽。
	_add_stair_rail(hole_x - sx * 0.21, top_z, upper_top_z, sz * pitch, slope_len, upper_y)
	_add_stair_rail(hole_x + sx * 1.46, top_z, upper_top_z, sz * pitch, slope_len, upper_y)

	# 二层 / 三层平台都横跨两段楼梯，宽度 3.5 米，室内一侧直接接上楼板。
	var landing_x := hole_x - sx * 0.25
	var landing_z := sz * (half_d - STAIR_LANDING * 0.5)
	_add_box(Vector3(landing_x, APT_FLOOR_H - SLAB_T * 0.5, landing_z), Vector3(3.5, SLAB_T, STAIR_LANDING), f["tint"], 0.0, f["tex"], f["normal"], f["rough"])
	_add_landing_guard(hole_x + sx * 1.5, landing_z, STAIR_LANDING, APT_FLOOR_H)
	# 三层平台只有约 1.3 米深，贴在洞的另一端，接到三层楼板。
	var top3_z := sz * (half_d - STAIR_HOLE_D)
	var l3_z := (upper_top_z + top3_z) * 0.5
	var l3_depth := absf(top3_z - upper_top_z)
	_add_box(Vector3(landing_x, APT_FLOOR_H * 2.0 - SLAB_T * 0.5, l3_z), Vector3(3.5, SLAB_T, l3_depth), f["tint"], 0.0, f["tex"], f["normal"], f["rough"])
	_add_landing_guard(hole_x + sx * 1.5, l3_z, l3_depth, APT_FLOOR_H * 2.0)
	# 三层平台跨了两段楼梯，但第一段只通到二层；靠楼梯口的一侧补横向护栏防止踏空。
	_add_box(Vector3(lane_a, APT_FLOOR_H * 2.0 + RAIL_H * 0.5, upper_top_z), Vector3(1.75, RAIL_H, 0.08), COLOR_WALL, 0.0, _get_concrete(), _get_concrete_normal(), _get_concrete_rough())

	# 窗框 / 玻璃 / 窗台板由 _add_wall_with_windows 逐樘补上。
	# 每层两盏顶灯 + 灯板，三层楼都能看清楼梯口。
	_add_room_lights(w, APT_FLOOR_H - SLAB_T)
	_add_room_lights(w, APT_FLOOR_H * 2.0 - SLAB_T)
	_add_room_lights(w, APT_FLOOR_H * 3.0 - ROOF_T)

	var hole_rect := Rect2(hole_x - STAIR_HOLE_W * 0.5, hole_z - STAIR_HOLE_D * 0.5, STAIR_HOLE_W, STAIR_HOLE_D)
	var rail_x0 := minf(hole_x - sx * 2.0, hole_x + sx * 1.5)
	var rail_x1 := maxf(hole_x - sx * 2.0, hole_x + sx * 1.5)
	var stair_rect := Rect2(rail_x0 - 0.2, minf(bottom_z, upper_top_z) - 0.2, rail_x1 - rail_x0 + 0.4, absf(top_z - minf(bottom_z, upper_top_z)) + 0.4)
	var zone := Rect2(-half_w + 0.7, -half_d + 0.7, w - 1.4, d - 1.4)

	# 一层
	var b0 := _door_rects_four(w, d)
	b0.append(Rect2(-w * 0.45, part_z - 0.3, w * 0.9, 0.6))
	if has_cross:
		b0.append(Rect2(cross_x - 0.3, -d * 0.29 - 0.3, 0.6, d * 0.58 + 0.6))
	b0.append(hole_rect.grow(0.3))
	b0.append(stair_rect.grow(0.3))
	for kind0: String in ["bed_double", "locker", "table"]:
		_place_furniture(kind0, zone, rng, b0, 0.04)

	# 二 / 三层各自一套 blocker，允许上下层在同一平面位置摆不同家具。
	for floor_y: float in [APT_FLOOR_H + 0.04, APT_FLOOR_H * 2.0 + 0.04]:
		var bu: Array[Rect2] = []
		bu.append(Rect2(-w * 0.45, part_z - 0.3, w * 0.9, 0.6))
		if has_cross:
			bu.append(Rect2(cross_x - 0.3, -d * 0.29 - 0.3, 0.6, d * 0.58 + 0.6))
		bu.append(hole_rect.grow(0.3))
		bu.append(stair_rect.grow(0.3))
		# 二、三层只留床和储物柜：街区多了以后家具是最占静态刚体的装饰件。
		for kind_u: String in ["bed", "locker", "table"]:
			_place_furniture(kind_u, zone, rng, bu, floor_y)

	return {
		"floors": 3,
		"height": APT_FLOOR_H * 3.0 + ROOF_T,
		# 只回传第一段（一层→二层）的起止点，冒烟测试用它验证楼梯能否走人。
		"stair": Vector3(lane_a, 0.1, bottom_z),
		"stair_top": Vector3(lane_a, 0.1, top_z),
	}


## 一块绕 X 轴斜放的薄板。现在只剩楼梯扶手用它（踏步本身走 _add_stair_steps），
## 但扶手一样要有层 1 碰撞：不然人会从楼梯侧面掉下去，导航也会把扶手当成可走面。
func _add_ramp(pos: Vector3, size: Vector3, tilt: float) -> void:
	var body := StaticBody3D.new()
	body.position = pos
	body.rotation.x = tilt
	body.collision_layer = 1
	body.collision_mask = 0

	var shape := CollisionShape3D.new()
	var box_shape := BoxShape3D.new()
	box_shape.size = size
	shape.shape = box_shape
	body.add_child(shape)

	var box_mesh := BoxMesh.new()
	box_mesh.size = size
	var mat := _material_for(Color(0.56, 0.54, 0.5), _get_concrete(), _get_concrete_normal(), _get_concrete_rough(), 0.0, size)
	# 扶手视觉件也合并：body 相对当前父节点带 tilt 旋转，坐标要带上。
	_queue_merge(box_mesh, Transform3D(Basis(Vector3.RIGHT, tilt), pos), mat)

	_parent().add_child(body)
	_box_bodies += 1


## 真实踏步楼梯：一级一级的实体踏步（踏面 0.28、踢面 ≤0.20），视觉和碰撞是同一份几何。
## 以前这里是"一整块斜板 + 16 级无碰撞的观感台阶"：玩家会被卡在斜板和台阶的夹缝里，
## AI 也会因为 37° 坡道贴着导航 45° 上限而丢路。现在每级都是水平踏面：导航按
## agent_max_climb=0.5 逐级抬升，玩家/AI 的 _try_step_up（0.35 / 0.45）也正好踩得上去。
## 整座楼梯只占 1 个 StaticBody3D（每级一个 BoxShape），家具/街道刚体预算不变。
func _add_stair_steps(start: Vector3, dir: float, run := STAIR_RUN, rise := STAIR_RISE,
		width := STAIR_WIDTH, base_y := STAIR_BOTTOM) -> void:
	if run < 0.5 or rise < 0.1 or width < 1.2:
		return
	var steps := _stair_step_count(run, rise)
	var tread := run / float(steps)
	var riser := rise / float(steps)
	# 每级踏面比自己那一格厚 2cm：正好压住下一级的踏面，中间不留缝。
	var thickness := riser + 0.02
	var mat := _material_for(Color(0.78, 0.74, 0.68), _get_wood_color(),
		_get_wood_normal(), _get_wood_rough(), 0.0, Vector3(width, thickness, tread))
	var body := StaticBody3D.new()
	body.name = "StairSteps"
	body.position = Vector3.ZERO
	body.collision_layer = 1
	body.collision_mask = 0
	for i in range(1, steps + 1):
		var top_y := base_y + riser * float(i)
		var center := Vector3(start.x, top_y - thickness * 0.5,
			start.z + dir * (float(i) - 0.5) * tread)
		var size := Vector3(width, thickness, tread)
		var shape := CollisionShape3D.new()
		var box_shape := BoxShape3D.new()
		# 和 _add_box 一样每边放大 1cm：上下两级踏面互咬，不会出现共面接缝。
		box_shape.size = size + Vector3(0.02, 0.02, 0.02)
		shape.shape = box_shape
		shape.position = center
		body.add_child(shape)
		var box := BoxMesh.new()
		box.size = box_shape.size
		_queue_merge(box, Transform3D(Basis(), center), mat)
	_parent().add_child(body)
	_box_bodies += 1


## 踏步级数：先按 0.28 的踏面取整，再把踢面压到 0.20 以内
## （民居 4.6 米 → 16 级 = 0.2875×0.185；公寓 4.0 米 → 15 级 = 0.267×0.197）。
func _stair_step_count(run: float, rise: float) -> int:
	var steps := maxi(1, int(round(run / STAIR_TREAD)))
	while rise / float(steps) > STAIR_RISE_MAX:
		steps += 1
	return steps


## 基类没有街区道具占位表；废墟城区重写这个方法登记阳台外挑。
func _register_prop(_center: Vector3, _size: Vector3) -> void:
	pass


## 外挑阳台：楼板 + 三面护栏，挂在二层（公寓三层）外墙上。
## 只做建筑细节和外部掩体，不打通室内，玩家暂时不能从房间走出去。
func _add_balconies(local_size: Vector2, kind: String, rng: RandomNumberGenerator) -> void:
	var floor_y := APT_FLOOR_H if kind == "apartment" else FLOOR_H
	var count := 2 if kind == "apartment" and rng.randf() < 0.5 else 1
	var faces := [Vector3(0, 0, 1), Vector3(0, 0, -1), Vector3(1, 0, 0), Vector3(-1, 0, 0)]
	for i in count:
		var normal: Vector3 = faces[rng.randi_range(0, faces.size() - 1)]
		var along_z := absf(normal.z) > 0.5
		var face_len := local_size.x if along_z else local_size.y
		var width := minf(4.2, face_len * 0.7)
		var depth := 1.35
		var half := (local_size.y if along_z else local_size.x) * 0.5
		var center := Vector3.ZERO
		if along_z:
			center = Vector3(0, floor_y - 0.1, normal.z * (half + depth * 0.5))
		else:
			center = Vector3(normal.x * (half + depth * 0.5), floor_y - 0.1, 0)
		var platform := Vector3(width, 0.2, depth) if along_z else Vector3(depth, 0.2, width)
		_add_box(center, platform, Color(0.56, 0.54, 0.50), 0.0,
			_get_concrete(), _get_concrete_normal(), _get_concrete_rough())
		# 三面护栏：外沿 + 两侧，留靠墙一侧空着。
		var rail_y := floor_y + 0.42
		var rail_color := Color(0.44, 0.42, 0.39)
		if along_z:
			_add_box(center + Vector3(0, 0.52, normal.z * (depth * 0.5)),
				Vector3(width, 0.9, 0.08), rail_color, 0.0,
				_get_concrete(), _get_concrete_normal(), _get_concrete_rough())
			for side: float in [-1.0, 1.0]:
				_add_box(Vector3(side * width * 0.5, rail_y, center.z),
					Vector3(0.08, 0.9, depth), rail_color, 0.0,
					_get_concrete(), _get_concrete_normal(), _get_concrete_rough())
		else:
			_add_box(center + Vector3(normal.x * (depth * 0.5), 0.52, 0),
				Vector3(0.08, 0.9, width), rail_color, 0.0,
				_get_concrete(), _get_concrete_normal(), _get_concrete_rough())
			for side: float in [-1.0, 1.0]:
				_add_box(Vector3(center.x, rail_y, side * width * 0.5),
					Vector3(depth, 0.9, 0.08), rail_color, 0.0,
					_get_concrete(), _get_concrete_normal(), _get_concrete_rough())
		# 阳台外挑要算进世界障碍，后面随机屋顶坡道才不会穿过它。
		if has_method("_register_prop"):
			var wc := _to_world(center)
			var ext := Vector2(platform.x, platform.z)
			if absf(sin(_group.rotation.y)) > 0.5:
				ext = Vector2(platform.z, platform.x)
			_register_prop(Vector3(wc.x, 0.0, wc.z), Vector3(ext.x, 0.0, ext.y))


func _add_mesh_box(pos: Vector3, size: Vector3, color: Color, tex: Texture2D = null, normal_tex: Texture2D = null, rough_tex: Texture2D = null, rough_override := -1.0, force_surface := false) -> void:
	var box_mesh := BoxMesh.new()
	box_mesh.size = size
	var mat := _material_for(color, tex, normal_tex, rough_tex, 0.0, size, rough_override, force_surface)
	_queue_merge(box_mesh, Transform3D(Basis(), pos), mat)


func _add_interior_furniture(size: Vector2, index: int, extra_room: bool, part_z: float, blockers: Array[Rect2], floor_y: float) -> void:
	# 内墙面到建筑中心的距离：外墙 0.24 居中在轮廓上，再留 1 厘米给家具背面。
	var inset := WALL_T * 0.5 + 0.01
	var hx := size.x * 0.5 - inset
	var hz := size.y * 0.5 - inset
	var left := -hx
	var right := hx
	var near := -hz
	var far := hz
	# 固定 seed：每栋楼摆法不同，但同一种子下完全一致，方便复现和排查。
	var rng := RandomNumberGenerator.new()
	rng.seed = 8117 + index * 197

	var plan_a: Array[String] = []
	var plan_b: Array[String] = []
	if extra_room:
		# 隔墙把空间分成两间：一间办公（桌+柜/书架），一间休息（沙发+柜）。
		if index % 2 == 0:
			plan_a = ["desk", "shelf"]
			plan_b = ["sofa", "table", "cabinet"]
		else:
			plan_a = ["desk", "cabinet"]
			plan_b = ["sofa", "table", "shelf"]
	else:
		match index % 3:
			0:
				plan_a = ["desk", "shelf", "cabinet"]
			1:
				plan_a = ["sofa", "crates", "cabinet"]
			_:
				plan_a = ["table", "bed", "shelf"]

	if extra_room:
		var zone_a := Rect2(left, near, right - left, part_z - 0.35 - near)
		var zone_b := Rect2(left, part_z + 0.35, right - left, far - part_z - 0.35)
		# 隔墙位置可能把一侧压得太窄，宁可少摆也不往门洞 / 楼梯里塞。
		if zone_a.size.y > 1.0:
			for kind: String in plan_a:
				_place_furniture(kind, zone_a, rng, blockers, floor_y)
		if zone_b.size.y > 1.0:
			for kind: String in plan_b:
				_place_furniture(kind, zone_b, rng, blockers, floor_y)
	else:
		var zone := Rect2(left, near, right - left, far - near)
		for kind: String in plan_a:
			_place_furniture(kind, zone, rng, blockers, floor_y)


func _place_furniture(kind: String, zone: Rect2, rng: RandomNumberGenerator, blockers: Array[Rect2], floor_y := 0.04) -> void:
	# 街区多、楼多，刚体快到上限时先放弃家具这种装饰件，楼体和导航优先。
	if _box_bodies >= FURNITURE_BODY_BUDGET:
		return
	var spec: Dictionary = _furniture_spec(kind)
	var half_len: float = spec["len"]
	var offset: float = spec["offset"]
	var depth: float = spec["depth"]
	var candidates: Array[Dictionary] = _wall_slots(zone)
	# 从随机起点开始试，避免每栋楼的家具都挤在同一个墙角。
	var start: int = rng.randi_range(0, candidates.size() - 1)
	for i in candidates.size():
		var slot: Dictionary = candidates[(start + i) % candidates.size()]
		var rot: float = slot["rot"]
		# 沿墙方向做一点随机偏移，配合固定 seed：每栋楼不同、每次运行一致。
		var tangent := Vector2(cos(rot), -sin(rot))
		var anchor: Vector2 = slot["pos"] + tangent * rng.randf_range(-0.12, 0.12)
		# 本地 +z 是家具正面：墙体锚点 + offset 是家具原点，+ depth/2 是占地矩形的中心。
		var normal := Vector2(sin(rot), cos(rot))
		var body_pos: Vector2 = anchor + normal * offset
		var fc: Vector2 = anchor + normal * depth * 0.5
		var fp: Rect2
		if absf(normal.x) > 0.5:
			fp = Rect2(fc - Vector2(depth * 0.5, half_len), Vector2(depth, half_len * 2.0))
		else:
			fp = Rect2(fc - Vector2(half_len, depth * 0.5), Vector2(half_len * 2.0, depth))
		if not _rect_free(fp, blockers):
			continue
		_build_furniture(kind, Vector3(body_pos.x, floor_y, body_pos.y), rot)
		# 占地登记，后面的家具不会再压上来。
		blockers.append(fp.grow(0.25))
		return
	# 所有候选都放不下就跳过，宁可少摆也绝不重叠。


func _build_furniture(kind: String, pos: Vector3, rot: float) -> void:
	var parent := _parent()
	match kind:
		"desk":
			Furniture.build_desk(parent, pos, rot)
			_box_bodies += 1
			# 两把椅子摆在桌子面向屋内的一侧，和桌子同向排开，背朝屋内。
			for off: float in [-0.45, 0.45]:
				if _box_bodies >= FURNITURE_BODY_BUDGET:
					break
				var chair_pos := pos + _rot_offset(Vector3(off, 0.0, 0.62), rot)
				Furniture.build_chair(parent, chair_pos, rot + PI)
				_box_bodies += 1
		"table":
			Furniture.build_table(parent, pos, rot)
			_box_bodies += 1
			for off: float in [-0.5, 0.5]:
				if _box_bodies >= FURNITURE_BODY_BUDGET:
					break
				var table_chair := pos + _rot_offset(Vector3(off, 0.0, 0.65), rot)
				Furniture.build_chair(parent, table_chair, rot + PI)
				_box_bodies += 1
		"shelf":
			var shelf := Furniture.build_shelf(parent, pos, rot)
			furniture_obstacles.append({"pos": _to_world(shelf.position), "height": 1.8})
			_box_bodies += 1
		"sofa":
			Furniture.build_sofa(parent, pos, rot)
			_box_bodies += 1
		"cabinet":
			var cabinet := Furniture.build_cabinet(parent, pos, rot)
			furniture_obstacles.append({"pos": _to_world(cabinet.position), "height": 1.6})
			_box_bodies += 1
		"crates":
			Furniture.build_crates(parent, pos, rot)
			_box_bodies += 1
		"bed":
			Furniture.build_bed(parent, pos, rot)
			_box_bodies += 1
		"counter":
			Furniture.build_counter(parent, pos, rot)
			_box_bodies += 1
		"locker":
			var locker := Furniture.build_locker(parent, pos, rot)
			furniture_obstacles.append({"pos": _to_world(locker.position), "height": 1.9})
			_box_bodies += 1
		"barrel":
			Furniture.build_barrel(parent, pos, rot)
			_box_bodies += 1
		"fridge":
			var fridge := Furniture.build_fridge(parent, pos, rot)
			furniture_obstacles.append({"pos": _to_world(fridge.position), "height": 1.8})
			_box_bodies += 1
		"washer":
			Furniture.build_washer(parent, pos, rot)
			_box_bodies += 1
		"bed_double":
			Furniture.build_bed_double(parent, pos, rot)
			_box_bodies += 1
		"stove":
			Furniture.build_stove(parent, pos, rot)
			_box_bodies += 1
		"sink":
			Furniture.build_sink(parent, pos, rot)
			_box_bodies += 1
		"pallet":
			var pallet := Furniture.build_pallet(parent, pos, rot)
			furniture_obstacles.append({"pos": _to_world(pallet.position), "height": 1.1})
			_box_bodies += 1
		_:
			pass


func _rect_at(pos: Vector3, footprint: Vector2) -> Rect2:
	return Rect2(pos.x - footprint.x * 0.5, pos.z - footprint.y * 0.5, footprint.x, footprint.y)


func _wall_slots(zone: Rect2) -> Array[Dictionary]:
	var slots: Array[Dictionary] = []
	var x0 := zone.position.x
	var z0 := zone.position.y
	var x1 := x0 + zone.size.x
	var z1 := z0 + zone.size.y
	# 四分之一位置附近取四点：中间留给门洞，两端给角落掩体留出余量。
	for f: float in [0.14, 0.28, 0.72, 0.86]:
		var px: float = lerpf(x0, x1, f)
		var pz: float = lerpf(z0, z1, f)
		slots.append({"pos": Vector2(px, z0), "rot": 0.0})
		slots.append({"pos": Vector2(px, z1), "rot": PI})
		slots.append({"pos": Vector2(x0, pz), "rot": PI * 0.5})
		slots.append({"pos": Vector2(x1, pz), "rot": -PI * 0.5})
	return slots


func _rect_free(fp: Rect2, blockers: Array[Rect2]) -> bool:
	for b in blockers:
		# 多留 0.15 的缝，避免贴脸摆导致视觉穿模。
		if b.grow(0.15).intersects(fp):
			return false
	return true


func _furniture_spec(kind: String) -> Dictionary:
	# len：沿墙方向的半长（占地沿墙宽度 = len×2）；offset：墙面到家具原点的距离；
	# depth：垂直于墙的占地进深。数值按 Furniture 里每种家具的实际 AABB 校准
	# （桌子/办公桌的 depth 还含桌前椅子的占地，椅子在 _build_furniture 里另建）。
	match kind:
		"desk":
			return {"len": 0.7, "offset": 0.36, "depth": 0.95}
		"table":
			return {"len": 0.6, "offset": 0.36, "depth": 0.95}
		"shelf":
			return {"len": 0.9, "offset": 0.32, "depth": 0.5}
		"cabinet":
			return {"len": 0.5, "offset": 0.32, "depth": 0.62}
		"sofa":
			return {"len": 1.0, "offset": 0.45, "depth": 0.9}
		"crates":
			return {"len": 0.55, "offset": 0.22, "depth": 0.42}
		"bed":
			return {"len": 0.5, "offset": 1.0, "depth": 2.0}
		"bed_double":
			return {"len": 0.75, "offset": 1.0, "depth": 2.0}
		"counter":
			return {"len": 1.22, "offset": 0.32, "depth": 0.62}
		"locker":
			return {"len": 0.45, "offset": 0.25, "depth": 0.48}
		"barrel":
			return {"len": 0.31, "offset": 0.31, "depth": 0.61}
		"fridge":
			return {"len": 0.35, "offset": 0.38, "depth": 0.74}
		"washer":
			return {"len": 0.31, "offset": 0.33, "depth": 0.65}
		"stove":
			return {"len": 0.3, "offset": 0.32, "depth": 0.63}
		"sink":
			return {"len": 0.4, "offset": 0.25, "depth": 0.5}
		"pallet":
			return {"len": 0.6, "offset": 0.4, "depth": 0.78}
	return {"len": 0.5, "offset": 0.25, "depth": 0.5}


func _rot_offset(off: Vector3, rot_y: float) -> Vector3:
	# 和 Node3D.rotation.y 同一套旋转方向（绕 Y 轴），保证椅子跟着桌子转。
	return Vector3(off.x * cos(rot_y) + off.z * sin(rot_y), off.y, -off.x * sin(rot_y) + off.z * cos(rot_y))


func _add_sidewalks() -> void:
	# 人行道铺在街区外沿"街道那一侧"：每边 2 米宽、路缘高 0.15。
	# 12 米的街道格子两侧各让出 2 米，中间剩 8 米车行道（真实街道 6~8 米），
	# 楼体退界 2.5~3 米，所以楼前还压着 0.5~1 米的收边，立面正对路缘。
	var origins := _block_origins()
	for oz: int in origins:
		for ox: int in origins:
			var c := _block_center(ox, oz)
			var h := BLOCK_SPAN * 0.5
			var sw := SIDEWALK_W
			var y := SIDEWALK_H * 0.5
			# 东西向两条延长半个 sw，把转角包住；南北向只铺中间，转角不叠两层。
			var strips := [
				{"rect": Rect2(c.x - h - sw, c.z - h - sw, BLOCK_SPAN + sw * 2.0, sw),
					"pos": Vector3(c.x, y, c.z - h - sw * 0.5),
					"size": Vector3(BLOCK_SPAN + sw * 2.0, SIDEWALK_H, sw)},
				{"rect": Rect2(c.x - h - sw, c.z + h, BLOCK_SPAN + sw * 2.0, sw),
					"pos": Vector3(c.x, y, c.z + h + sw * 0.5),
					"size": Vector3(BLOCK_SPAN + sw * 2.0, SIDEWALK_H, sw)},
				{"rect": Rect2(c.x - h - sw, c.z - h, sw, BLOCK_SPAN),
					"pos": Vector3(c.x - h - sw * 0.5, y, c.z),
					"size": Vector3(sw, SIDEWALK_H, BLOCK_SPAN)},
				{"rect": Rect2(c.x + h, c.z - h, sw, BLOCK_SPAN),
					"pos": Vector3(c.x + h + sw * 0.5, y, c.z),
					"size": Vector3(sw, SIDEWALK_H, BLOCK_SPAN)},
			]
			for s: Dictionary in strips:
				var r: Rect2 = s["rect"]
				# 出生房间和门外通道所在的位置不铺，避免路缘切进房间。
				if r.intersects(SPAWN_RESERVE):
					continue
				_add_box(s["pos"], s["size"], COLOR_SIDEWALK, 0.0, _get_concrete(),
					_get_concrete_normal(), _get_concrete_rough())


func _add_plaza(center: Vector3, kind: String, rng: RandomNumberGenerator) -> void:
	# 空街区改广场 / 停车场：铺地砖、摆几辆方块车和灯柱，给城区留出疏密变化。
	var tile_tex := _get_tile_color() if kind == "plaza" else _get_concrete()
	var tile_normal := _get_tile_normal() if kind == "plaza" else _get_concrete_normal()
	var tile_rough := _get_tile_rough() if kind == "plaza" else _get_concrete_rough()
	var tint := Color(0.55, 0.53, 0.48) if kind == "plaza" else Color(0.46, 0.46, 0.47)
	# 广场地面几乎铺满整个 36 米街区（只留 1 米收边），不再是飘在中间的小方毯。
	var ground := BLOCK_SPAN - 2.0
	_add_box(Vector3(center.x, 0.03, center.z), Vector3(ground, 0.06, ground), tint, 0.0, tile_tex, tile_normal, tile_rough)

	for off: Vector3 in [Vector3(-13.0, 0.0, -13.0), Vector3(13.0, 0.0, 13.0)]:
		var p := center + off
		_add_pole(p, 5.2)
		_add_lamp(p + Vector3(0, 5.0, 0), Color(0.62, 0.72, 1.0), 1.2, 15.0, false)
		_street_blocked.append(Rect2(p.x - 0.5, p.z - 0.5, 1.0, 1.0))

	var car_z := 8.0
	if kind == "parking":
		# 车位线只做 Mesh，不参与碰撞。
		for i in 4:
			_add_mesh_box(Vector3(center.x - 9.0 + float(i) * 6.0, 0.08, center.z + car_z), Vector3(0.1, 0.02, 5.2), Color(0.82, 0.82, 0.8))
	else:
		# 小广场：两个花坛。
		for off: Vector3 in [Vector3(-7.0, 0.0, 0.0), Vector3(7.0, 0.0, 0.0)]:
			_add_box(center + off + Vector3(0, 0.3, 0), Vector3(3.0, 0.6, 3.0), Color(0.5, 0.42, 0.32), 0.0, _get_concrete(), _get_concrete_normal(), _get_concrete_rough())
			_add_box(center + off + Vector3(0, 0.7, 0), Vector3(2.4, 0.25, 2.4), Color(0.3, 0.42, 0.24), 0.0, _get_concrete(), _get_concrete_normal(), _get_concrete_rough())
	for i in 3:
		_add_car(Vector3(center.x - 6.0 + float(i) * 6.0, 0.06, center.z + car_z), rng)


func _add_car(pos: Vector3, rng: RandomNumberGenerator) -> void:
	# 方块车：车身 + 深色车顶两块，朝向随机 0/90 度，占地登记后出生点和掩体都会避开。
	var palette := [Color(0.5, 0.18, 0.16), Color(0.2, 0.28, 0.45), Color(0.7, 0.7, 0.68), Color(0.25, 0.3, 0.28)]
	var body_color: Color = palette[rng.randi_range(0, palette.size() - 1)]
	var along_x := rng.randf() < 0.5
	var body_size := Vector3(4.2, 0.7, 1.8) if along_x else Vector3(1.8, 0.7, 4.2)
	var cabin_size := Vector3(2.2, 0.55, 1.6) if along_x else Vector3(1.6, 0.55, 2.2)
	_add_box(pos + Vector3(0, 0.35, 0), body_size, body_color, 0.0, _get_metal_color(), _get_metal_normal(), _get_metal_rough())
	_add_box(pos + Vector3(0, 0.95, 0), cabin_size, Color(0.1, 0.12, 0.14), 0.0, _get_metal_color(), _get_metal_normal(), _get_metal_rough())
	_street_blocked.append(Rect2(pos.x - body_size.x * 0.5, pos.z - body_size.z * 0.5, body_size.x, body_size.z).grow(0.3))


func _add_pole(pos: Vector3, height := 7.0) -> void:
	# 细高圆柱 + 横杆，一个静态刚体（碰撞只给立杆）。
	_box_bodies += 1
	var body := StaticBody3D.new()
	body.position = pos
	body.collision_layer = 1
	body.collision_mask = 0

	var shape := CollisionShape3D.new()
	var box_shape := BoxShape3D.new()
	box_shape.size = Vector3(0.32, height, 0.32)
	shape.shape = box_shape
	shape.position = Vector3(0, height * 0.5, 0)
	body.add_child(shape)

	var pole_mesh := MeshInstance3D.new()
	var cyl := CylinderMesh.new()
	cyl.top_radius = 0.11
	cyl.bottom_radius = 0.16
	cyl.height = height
	pole_mesh.mesh = cyl
	pole_mesh.position = Vector3(0, height * 0.5, 0)
	pole_mesh.material_override = _material_for(Color(0.34, 0.32, 0.3), _get_metal_color(), _get_metal_normal(), _get_metal_rough(), 0.0, Vector3(0.32, height, 0.32))
	body.add_child(pole_mesh)

	var arm := MeshInstance3D.new()
	var arm_mesh := BoxMesh.new()
	arm_mesh.size = Vector3(1.5, 0.08, 0.08)
	arm.mesh = arm_mesh
	arm.position = Vector3(0, height - 0.25, 0)
	arm.material_override = _material_for(Color(0.3, 0.3, 0.32), _get_metal_color(), _get_metal_normal(), _get_metal_rough(), 0.0, arm_mesh.size)
	body.add_child(arm)

	_parent().add_child(body)


func _add_street_cover(rng: RandomNumberGenerator) -> void:
	# 约 40 处街道掩体：木箱堆和矮墙贴着路缘放，不挡马路正中，路口和出生门口留空。
	var placed := 0
	var attempts := 0
	while placed < 40 and attempts < 800 and _box_bodies < STATIC_BODY_LIMIT - 120:
		attempts += 1
		var spot := _road_side_spot(rng)
		if spot.is_empty():
			continue
		var x: float = spot["x"]
		var z: float = spot["z"]
		var kind := rng.randi_range(0, 2)
		var cs := Vector3(2.0, 1.6, 2.0)
		match kind:
			0:
				cs = Vector3(2.0, 1.6, 2.0)
			1:
				cs = Vector3(4.2, 1.1, 0.8)
			_:
				cs = Vector3(0.8, 1.1, 4.2)
		var rect := Rect2(x - cs.x * 0.5, z - cs.z * 0.5, cs.x, cs.z)
		if not _street_site_free(rect):
			continue
		_add_cover_block(Vector3(x, cs.y * 0.5, z), cs)
		_street_blocked.append(rect.grow(0.6))
		placed += 1


func _road_side_spot(rng: RandomNumberGenerator) -> Dictionary:
	# 沿街点位只取道路瓦片，横向贴路缘，纵向沿路随机；路口附近不摆。
	var col := rng.randi_range(0, GRID - 1)
	var row := rng.randi_range(0, GRID - 1)
	var col_road := col % STREET_EVERY == 0
	var row_road := row % STREET_EVERY == 0
	if col_road == row_road:
		return {}
	var x := _tile_center(col)
	var z := _tile_center(row)
	var side := 1.0 if rng.randf() < 0.5 else -1.0
	# 12 米宽街道的半幅是 6 米；横向 3.2~4.2 米刚好贴路缘，又不压进 2.5 米人行道。
	var lateral := rng.randf_range(TILE * 0.5 - 2.8, TILE * 0.5 - 1.8)
	var along := rng.randf_range(-TILE * 0.7, TILE * 0.7)
	if col_road:
		x += side * lateral
		z += along
	else:
		z += side * lateral
		x += along
	if _near_intersection(x, z, 7.0):
		return {}
	return {"x": x, "z": z}


func _add_street_clutter(rng: RandomNumberGenerator) -> void:
	# 垃圾桶、木箱堆、路障、油桶、电线杆：全部贴路缘，避开出生保留区和已有掩体。
	var placed := 0
	var attempts := 0
	while placed < 26 and attempts < 600 and _box_bodies < STATIC_BODY_LIMIT - 70:
		attempts += 1
		var spot := _road_side_spot(rng)
		if spot.is_empty():
			continue
		var x: float = spot["x"]
		var z: float = spot["z"]
		var kind := rng.randi_range(0, 4)
		var rect := Rect2(x - 0.6, z - 0.6, 1.2, 1.2)
		match kind:
			0:
				rect = Rect2(x - 0.5, z - 0.5, 1.0, 1.0)
			1:
				rect = Rect2(x - 0.7, z - 0.7, 1.4, 1.4)
			2:
				# 路障可能横放也可能竖放，占地按 2.4×2.4 保守估计。
				rect = Rect2(x - 1.2, z - 1.2, 2.4, 2.4)
			3:
				rect = Rect2(x - 0.5, z - 0.5, 1.0, 1.0)
			4:
				rect = Rect2(x - 0.4, z - 0.4, 0.8, 0.8)
		if not _street_site_free(rect):
			continue
		match kind:
			0:
				# 垃圾桶
				_add_box(Vector3(x, 0.55, z), Vector3(0.8, 1.1, 0.8), Color(0.24, 0.32, 0.26), 0.0, _get_metal_color(), _get_metal_normal(), _get_metal_rough())
			1:
				Furniture.build_crates(self, Vector3(x, 0.0, z), PI * 0.5 * float(rng.randi_range(0, 3)))
				_box_bodies += 1
			2:
				# 路障
				var along_x := rng.randf() < 0.5
				var bs := Vector3(2.2, 1.0, 0.35) if along_x else Vector3(0.35, 1.0, 2.2)
				_add_box(Vector3(x, 0.5, z), bs, Color(0.78, 0.5, 0.18), 0.0, _get_wood_color(), _get_wood_normal(), _get_wood_rough())
			3:
				Furniture.build_barrel(self, Vector3(x, 0.0, z), rng.randf_range(0.0, TAU))
				_box_bodies += 1
			4:
				# 电线杆
				_add_pole(Vector3(x, 0.0, z), 6.5)
		_street_blocked.append(rect.grow(0.6))
		placed += 1


func _street_site_free(rect: Rect2) -> bool:
	if rect.position.x < -EXTENT + 1.0 or rect.position.y < -EXTENT + 1.0:
		return false
	if rect.end.x > EXTENT - 1.0 or rect.end.y > EXTENT - 1.0:
		return false
	if rect.intersects(SPAWN_RESERVE):
		return false
	for r in _street_blocked:
		if rect.grow(0.8).intersects(r):
			return false
	for b: Dictionary in buildings:
		if rect.grow(1.0).intersects(_building_rect(b)):
			return false
	return true


func _near_intersection(x: float, z: float, radius: float) -> bool:
	var r2 := radius * radius
	for i: int in range(0, GRID, STREET_EVERY):
		for j: int in range(0, GRID, STREET_EVERY):
			var dx := x - _tile_center(i)
			var dz := z - _tile_center(j)
			if dx * dx + dz * dz < r2:
				return true
	return false


func _tile_center(index: int) -> float:
	return -EXTENT + TILE * (float(index) + 0.5)


func _building_rect(b: Dictionary) -> Rect2:
	var c: Vector3 = b["center"]
	var s: Vector2 = b["size"]
	return Rect2(c.x - s.x * 0.5, c.z - s.y * 0.5, s.x, s.y)


func _add_spawn_room() -> void:
	var c := SPAWN_ROOM_CENTER
	var half := SPAWN_ROOM_SIZE * 0.5
	var h := SPAWN_ROOM_HEIGHT
	var t := SPAWN_ROOM_WALL_T
	var wall_y := h * 0.5
	# 内墙面坐标：墙面中心线在 c ± half，向内收半个墙厚。
	var inner_west: float = c.x - half + t * 0.5

	# 地板：瓷砖贴图配偏亮的调制色，比室外沥青亮一档；只铺到内墙，避免和墙基穿插。
	_add_box(Vector3(c.x, 0.02, c.z), Vector3(SPAWN_ROOM_SIZE - t, 0.04, SPAWN_ROOM_SIZE - t), Color(0.62, 0.6, 0.55), 0.0, _get_tile_color(), _get_tile_normal(), _get_tile_rough())

	# 天花板：封顶后阳光进不来，室内照明只靠顶灯。
	_add_box(Vector3(c.x, h - 0.05, c.z), Vector3(SPAWN_ROOM_SIZE, 0.1, SPAWN_ROOM_SIZE), Color(0.55, 0.53, 0.5), 0.0, _get_concrete(), _get_concrete_normal(), _get_concrete_rough())

	# 南 / 东 / 西三面实墙，北墙（-z，朝向地图中心）留 2.5 米门洞。
	_add_box(Vector3(c.x, wall_y, c.z + half), Vector3(SPAWN_ROOM_SIZE, h, t), COLOR_WALL, 0.0, _get_concrete(), _get_concrete_normal(), _get_concrete_rough())
	_add_box(Vector3(c.x + half, wall_y, c.z), Vector3(t, h, SPAWN_ROOM_SIZE), COLOR_WALL, 0.0, _get_concrete(), _get_concrete_normal(), _get_concrete_rough())
	_add_box(Vector3(c.x - half, wall_y, c.z), Vector3(t, h, SPAWN_ROOM_SIZE), COLOR_WALL, 0.0, _get_concrete(), _get_concrete_normal(), _get_concrete_rough())
	_add_wall_with_door(Vector3(c.x, wall_y, c.z - half), Vector3(SPAWN_ROOM_SIZE, h, t), SPAWN_ROOM_DOOR_W, true)

	# 暖白顶灯两盏：单盏时房间四角偏暗。只保留中间一盏阴影灯，另一盏和灯板不开阴影。
	_add_lamp(Vector3(c.x, h - 0.3, c.z), LAMP_WARM, ROOM_LIGHT_ENERGY, ROOM_LIGHT_RANGE, true)
	_add_lamp(Vector3(c.x, h - 0.3, c.z - 1.8), LAMP_WARM, ROOM_LIGHT_ENERGY, ROOM_LIGHT_RANGE, false)
	_add_lamp_panel(Vector3(c.x, h - 0.14, c.z), Vector3(2.2, 0.06, 0.7))

	# 靠西墙的长桌：桌背贴墙、面朝屋内（+x），离出生点保持 3 米以上。
	var table_x: float = inner_west + 0.45
	Furniture.build_table(self, Vector3(table_x, 0.04, c.z), PI * 0.5)
	_box_bodies += 1

	# 两个枪架 / 装备箱，沿西墙摆在长桌两侧；不登记 cover_points，避免影响 AI 掩体平衡。
	var rack_color := Color(0.86, 0.82, 0.74)
	_add_box(Vector3(inner_west + 0.3, 0.58, c.z - 2.1), Vector3(0.6, 1.16, 0.7), rack_color, 0.0, _get_wood_color(), _get_wood_normal(), _get_wood_rough())
	_add_box(Vector3(inner_west + 0.3, 0.48, c.z + 2.1), Vector3(0.6, 0.96, 0.65), rack_color, 0.0, _get_wood_color(), _get_wood_normal(), _get_wood_rough())

	# 门外的 3 米引导通道：两侧 1 米矮墙，指向地图中心（-z），让玩家知道该往哪走。
	var guide_len := 3.0
	var guide_h := 1.0
	var guide_z: float = c.z - half - guide_len * 0.5
	var side_off: float = SPAWN_ROOM_DOOR_W * 0.5 + 0.125
	for side: float in [-1.0, 1.0]:
		_add_box(Vector3(c.x + side * side_off, guide_h * 0.5, guide_z), Vector3(0.25, guide_h, guide_len), COLOR_WALL, 0.0, _get_concrete(), _get_concrete_normal(), _get_concrete_rough())


func _add_spawns(rng: RandomNumberGenerator) -> void:
	player_spawn = Vector3(0, 0.1, 137)
	enemy_spawns = _pick_enemy_spawns(rng)


func _pick_enemy_spawns(rng: RandomNumberGenerator) -> Array[Vector3]:
	# Squad 会按地图规模把人数放大的 10~14 人，出生点取 12~16 个。
	# 全部落在街道上，两两间距 ≥25 米、离玩家出生点 ≥80 米，开局不会贴脸。
	var wanted := 12 + rng.randi_range(0, 4)
	var out: Array[Vector3] = []
	var attempts := 0
	while out.size() < wanted and attempts < 4000:
		attempts += 1
		var col := rng.randi_range(0, GRID - 1)
		var row := rng.randi_range(0, GRID - 1)
		if col % STREET_EVERY != 0 and row % STREET_EVERY != 0:
			continue
		# 12 米宽街道里横向抖动 ±4.2 米，仍然留出人行道；两两间距由 _enemy_spawn_ok 守住。
		var p := Vector3(
			_tile_center(col) + rng.randf_range(-TILE * 0.35, TILE * 0.35),
			0.1,
			_tile_center(row) + rng.randf_range(-TILE * 0.35, TILE * 0.35)
		)
		if _enemy_spawn_ok(p, out):
			out.append(p)
	# 随机采样运气差时，按街道瓦片中心兜底，仍遵守 25 米间距，保证凑够数量。
	if out.size() < wanted:
		for row in GRID:
			if out.size() >= wanted:
				break
			for col in GRID:
				if out.size() >= wanted:
					break
				if col % STREET_EVERY != 0 and row % STREET_EVERY != 0:
					continue
				var p := Vector3(_tile_center(col), 0.1, _tile_center(row))
				if _enemy_spawn_ok(p, out):
					out.append(p)
	return out


func _enemy_spawn_ok(p: Vector3, chosen: Array[Vector3]) -> bool:
	var flat := Vector2(p.x, p.z)
	if flat.distance_to(Vector2(player_spawn.x, player_spawn.z)) < 80.0:
		return false
	if SPAWN_RESERVE.has_point(flat):
		return false
	for b: Dictionary in buildings:
		if _building_rect(b).grow(2.0).has_point(flat):
			return false
	for r in _street_blocked:
		if r.grow(1.5).has_point(flat):
			return false
	for q in chosen:
		if flat.distance_to(Vector2(q.x, q.z)) < 25.0:
			return false
	return true


func _add_cover_block(pos: Vector3, size: Vector3) -> void:
	# 三平面投影后不再依赖边长 UV，箱子可以套木箱贴图，比纯色方块像样。
	# 用木而不是金属：Metal032 本身偏深，乘上调制色在室内近乎全黑。
	_add_box(pos, size, Color(0.92, 0.88, 0.82), 0.0, _get_wood_color(), _get_wood_normal(), _get_wood_rough())
	var offsets := [
		Vector3(size.x * 0.5 + 1.1, 0, 0),
		Vector3(-size.x * 0.5 - 1.1, 0, 0),
		Vector3(0, 0, size.z * 0.5 + 1.1),
		Vector3(0, 0, -size.z * 0.5 - 1.1),
	]
	var block_center := _to_world(pos)
	for off in offsets:
		var p: Vector3 = pos + off
		p.y = 0.05
		var wp := _to_world(p)
		if absf(wp.x) > EXTENT - 2.0 or absf(wp.z) > EXTENT - 2.0:
			continue
		cover_points.append({
			"pos": wp,
			"block_center": block_center,
			"height": size.y,
		})


func _add_lamp(pos: Vector3, color: Color, energy: float, light_range: float,
		cast_shadow := false) -> OmniLight3D:
	var light := OmniLight3D.new()
	light.position = pos
	light.light_color = color
	light.light_energy = energy
	light.omni_range = light_range
	light.shadow_enabled = cast_shadow
	# 与室内顶灯同一套距离淡出：一张图 100 多盏路灯/桶灯/房间灯，
	# 远处那些照不到画面有效区域，却会常驻 clustered light 列表每帧参与剔除。
	# 范围 ≤18 米的灯在 50 米外能量必然为 0，淡出不影响任何可见画面。
	light.distance_fade_enabled = true
	light.distance_fade_begin = 30.0
	light.distance_fade_length = 20.0
	# 房间灯 / 广场灯 / 路灯都算"灯"：夜里是主要光源，受玩家总开关（K）控制。
	light.add_to_group("building_lights")
	light.set_meta("night_energy", energy)
	_parent().add_child(light)
	return light


func _add_room_lights(width: float, ceiling_y: float) -> void:
	# 每层两盏顶灯，左右分开照；灯板贴在楼板下方，让"灯"本身有可见的亮面。
	var x_off := clampf(width * 0.22, 1.8, 4.5)
	var lamp_y := ceiling_y - 0.3
	for side: float in [-1.0, 1.0]:
		var x := side * x_off
		_add_lamp(Vector3(x, lamp_y, 0.0), LAMP_WARM, ROOM_LIGHT_ENERGY, ROOM_LIGHT_RANGE, false)
		_add_lamp_panel(Vector3(x, ceiling_y - 0.04, 0.0))


func _add_lamp_panel(pos: Vector3, size: Vector3 = Vector3(1.8, 0.06, 0.6)) -> void:
	# 只做 Mesh：灯板不挡人、不参与导航，也不需要阴影。
	var mesh := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = size
	mesh.mesh = box
	mesh.position = pos
	mesh.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	mesh.material_override = _lamp_panel_material()
	_parent().add_child(mesh)


func _lamp_panel_material() -> StandardMaterial3D:
	if _lamp_panel_mat != null:
		return _lamp_panel_mat
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(1.0, 0.95, 0.85)
	mat.emission_enabled = true
	mat.emission = Color(1.0, 0.86, 0.64)
	mat.emission_energy_multiplier = 1.2
	mat.roughness = 0.65
	_lamp_panel_mat = mat
	return mat


func _add_field_lights() -> void:
	# 每个街道十字路口一盏路灯，统一关阴影；灯杆占地登记后，敌人不会出生在灯里。
	for row: int in range(0, GRID, STREET_EVERY):
		for col: int in range(0, GRID, STREET_EVERY):
			var p := Vector3(_tile_center(col), 0.0, _tile_center(row))
			_add_pole(p, 5.2)
			_add_intersection_lamp(p + Vector3(0, 5.0, 0))
			_street_blocked.append(Rect2(p.x - 0.6, p.z - 0.6, 1.2, 1.2))


## 路口路灯：光只在天黑后点亮，灯头跟着昼夜显隐。
## 之前这里直接建一盏 1.5 能量的冷白灯：白天 36 盏一起亮、又没有灯头，
## 正午的街道上挂着一层来路不明的蓝光。改成和废墟街区/瓦片灯杆同一套约定。
func _add_intersection_lamp(pos: Vector3) -> void:
	var light := _add_lamp(pos, Color(1.0, 0.86, 0.62), 0.0, 16.0, false)
	light.add_to_group("street_lights")
	light.set_meta("night_energy", 1.5)
	# 灯头贴在灯臂末端，白天隐藏：灯亮着却看不见灯本身，是夜景穿帮的常见来源。
	var head := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(0.72, 0.14, 0.34)
	head.mesh = box
	head.position = pos + Vector3(0.58, 0.02, 0.0)
	head.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	head.material_override = _lamp_panel_material()
	head.add_to_group("street_light_heads")
	head.visible = GameState.night_mode
	_parent().add_child(head)


## 通用静态合并：把 root 子树里能安全合并的 MeshInstance3D 按材质合成 ArrayMesh。
## 给瓦片地图（grid_map_builder）用——它不走 _add_box，mesh 是一棵散树，
## 实测 draw call 13234，是废墟地图的四倍。碰撞体是独立的 StaticBody3D，
## 这里只搬视觉件，物理与寻路完全不动。
func _merge_static_tree(root: Node3D) -> void:
	var groups: Dictionary = {}
	var originals: Array[MeshInstance3D] = []
	var stack: Array[Node] = []
	for c in root.get_children():
		stack.append(c)
	while not stack.is_empty():
		var n: Node = stack.pop_back()
		for c in n.get_children():
			stack.append(c)
		if not (n is MeshInstance3D):
			continue
		var mi := n as MeshInstance3D
		# 灯头要单独控制显隐、挂脚本的节点可能被逻辑引用，都不合并。
		# 可击破玻璃的网格也不能合并：它碎了要隐藏的是自己这一块，
		# 一旦并进整面墙的合并网格，隐藏原节点画面也不会消失。
		if mi.is_in_group("street_light_heads") or mi.get_script() != null \
				or _inside_breakable_glass(mi):
			continue
		if mi.mesh == null:
			continue
		var rel := root.global_transform.affine_inverse() * mi.global_transform
		if mi.material_override != null:
			if mi.mesh.get_surface_count() != 1:
				continue
			if not groups.has(mi.material_override):
				groups[mi.material_override] = []
			groups[mi.material_override].append([mi.mesh, 0, rel])
			originals.append(mi)
			continue
		# 道具模型（glb）的材质挂在 surface 上、没有 material_override：按每个 surface
		# 的材质分组，照样合批，否则一个集装箱就是 80 多个 draw call。
		var first := true
		for s in mi.mesh.get_surface_count():
			var smat := mi.mesh.surface_get_material(s)
			if smat == null:
				continue
			if not groups.has(smat):
				groups[smat] = []
			groups[smat].append([mi.mesh, s, rel])
			if first:
				originals.append(mi)
				first = false
	if originals.is_empty():
		return
	for mat: Material in groups:
		var entries: Array = groups[mat]
		if entries.is_empty():
			continue
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		for entry: Array in entries:
			st.append_from(entry[0], entry[1], entry[2])
		var merged: ArrayMesh = st.commit()
		if merged == null:
			continue
		var node := MeshInstance3D.new()
		node.mesh = merged
		node.material_override = mat
		root.add_child(node)
	for mi in originals:
		if is_instance_valid(mi):
			var parent := mi.get_parent()
			if parent != null:
				parent.remove_child(mi)
			mi.queue_free()


## 网格是否挂在 BreakableGlass 下。玻璃碎后要按块隐藏，不能进静态合批。
func _inside_breakable_glass(node: Node) -> bool:
	var p := node.get_parent()
	while p != null:
		if p is BreakableGlass:
			return true
		p = p.get_parent()
	return false


func _parent() -> Node3D:
	# 楼体部件挂到旋转过的楼体节点下；街道 / 出生房间等直接挂到 LevelBuilder。
	return _group if _group != null else self


func _to_world(v: Vector3) -> Vector3:
	if _group == null:
		return v
	return _group.transform * v


func _add_box(pos: Vector3, size: Vector3, color: Color, texture_scale := 0.0, tex: Texture2D = null, normal_tex: Texture2D = null, rough_tex: Texture2D = null, rough_override := -1.0, force_surface := false) -> void:
	_box_bodies += 1
	var body := StaticBody3D.new()
	body.position = pos
	body.collision_layer = 1
	body.collision_mask = 0

	var shape := CollisionShape3D.new()
	var box_shape := BoxShape3D.new()
	# 碰撞盒和视觉盒一样每边放大 1cm。墙体/楼板/地面都是精确对接的，两块相邻的
	# BoxShape 端面共面时，CharacterBody 在同一帧会被两个方向相反的面各推一次，
	# 结果就是走到材质接缝处卡死（像撞上一道看不见的墙）。
	# 放大后相邻碰撞体互相咬进去 2cm，接缝处只有一块能推人。
	# 门洞因此净宽少 2cm（1.6 → 1.58），仍远大于 1.5 的通行要求。
	box_shape.size = size + Vector3(0.02, 0.02, 0.02)
	shape.shape = box_shape
	body.add_child(shape)

	var box_mesh := BoxMesh.new()
	# 视觉盒同样每边大 1cm：两个盒子端面共面会 z-fighting 出一条闪动的细缝，
	# 让相邻盒子互相嵌进去就盖住了。现在碰撞盒与视觉盒尺寸一致，
	# "看得见的墙"和"挡人的墙"是同一个面。
	box_mesh.size = size + Vector3(0.02, 0.02, 0.02)
	# 同色同贴图的方块共用材质，避免几百个 StandardMaterial3D 各自占一份渲染资源。
	var mat := _material_for(color, tex, normal_tex, rough_tex, texture_scale, size, rough_override, force_surface)
	_queue_merge(box_mesh, Transform3D(Basis(), pos), mat)
	_parent().add_child(body)


## 视觉件入合并缓冲：同一父节点下同材质的盒子最后合成一个 ArrayMesh。
## 缓冲按父节点分组：楼体各自一份（楼建完就 flush），街道/地面一份（build 末尾 flush）。
func _queue_merge(a_mesh: Mesh, xform: Transform3D, mat: Material) -> void:
	var parent := _parent()
	var bucket: Dictionary = _merge_buffer.get(parent, {})
	if not _merge_buffer.has(parent):
		_merge_buffer[parent] = bucket
	if not bucket.has(mat):
		bucket[mat] = []
	bucket[mat].append([a_mesh, xform])


## 把一栋楼的缓冲合成若干 ArrayMesh。一个材质一个 mesh，draw call 从
## "盒子数" 降到 "材质种类数"（通常 5~8）。
func _flush_merge(group: Node3D) -> void:
	var bucket: Dictionary = _merge_buffer.get(group, {})
	_merge_buffer.erase(group)
	if bucket.is_empty():
		return
	for mat: Material in bucket:
		var entries: Array = bucket[mat]
		if entries.is_empty():
			continue
		var st := SurfaceTool.new()
		st.begin(Mesh.PRIMITIVE_TRIANGLES)
		for entry: Array in entries:
			st.append_from(entry[0], 0, entry[1])
		var merged: ArrayMesh = st.commit()
		if merged == null:
			continue
		var mesh_instance := MeshInstance3D.new()
		mesh_instance.mesh = merged
		mesh_instance.material_override = mat
		group.add_child(mesh_instance)


## 地面/大平面的污渍 shader：世界坐标双频噪声 → 压暗 + 抬高粗糙度。
## 只给"水平大平面"用：它的纹理坐标只取世界坐标 xz，贴到竖直面上会被拉成竖条。
const GRUNGE_SHADER := preload("res://scripts/game/shaders/grunge_ground.gdshader")
## 立体表面（墙、箱体、车辆……）的三平面材质：任意朝向都不拉伸，方向中性污渍。
const SURFACE_SHADER := preload("res://scripts/game/shaders/surface_triplanar.gdshader")
## 用贴图文件名判断"这是地面"：升级/新增地面瓦片时只要名字里带这些词就自动走污渍 shader。
const GROUND_TEX_HINTS := ["asphalt", "concrete", "dirt", "sidewalk", "rubble",
	"cracked", "sand", "ground"]
## 地面判定的长宽比门槛：水平短边至少是厚度的这么多倍才算"竖面可以忽略"的大平面。
## 12 这个数是按实测尺寸定的：270×340 米的大地面板厚 1 米（比值 270）继续走地面材质，
## 而 5 米见方、1.7 米高的塌方堆底座（比值 2.9）必须走三平面，否则竖面会被拉成竖条。
const GROUND_ASPECT := 12.0
## 粗糙度分层：不同类型的表面反射行为差很多，全给 0.9 会让金属像塑料、水泥像瓷砖。
const ROUGH_CONCRETE := 0.85
## 外墙三种饰面：抹灰比清水混凝土更哑光，砖墙最糙（砖缝不反光）。
const ROUGH_PLASTER := 0.8
const ROUGH_BRICK := 0.88
const ROUGH_METAL := 0.42
const ROUGH_WOOD := 0.62
const ROUGH_TILE := 0.45
const ROUGH_ASPHALT := 0.92
const ROUGH_PLAIN := 0.72
const ROUGH_GLASS := 0.05
## 粗糙度贴图只做 ±variation 的微调（贴图均值在 0.4~0.8 之间，直接乘会把水泥压到 0.5）。
const ROUGH_VARIATION := 0.14
var _grunge_tex: NoiseTexture2D
var _white_tex: ImageTexture


func _is_ground_texture(tex: Texture2D) -> bool:
	if tex == null:
		return false
	var path := tex.resource_path.to_lower()
	for hint in GROUND_TEX_HINTS:
		if path.contains(hint):
			return true
	return false


## 是不是"水平大平面"（地面 / 人行道 / 楼板 / 屋顶）。
##
## 这一步是竖纹的根因所在：以前只按贴图名字判断（concrete_color.jpg 里带 "concrete"），
## 于是**所有水泥墙**都被当成地面丢给 grunge_ground.gdshader，而它只用世界坐标的 xz
## 采样贴图——竖直的墙面在 y 方向根本没有纹理变化，贴图里横向的一条细节就被拉成
## 贯穿全高的竖条。现在再加一道几何条件：只有"薄板"（≤0.6 米）或"长宽比 ≥12:1 的大平面"
## 才算地面。塌方堆底座（1.7 米高、5 米短边）、台阶、碎石这类矮而厚的块走三平面材质。
func _is_ground_material(tex: Texture2D, size: Vector3) -> bool:
	if not _is_ground_texture(tex):
		return false
	return size.y <= 0.6 or minf(size.x, size.z) >= size.y * GROUND_ASPECT


## 按材质类型给粗糙度基准值（贴图文件名即材质类型，和 _is_ground_texture 同一套约定）。
func _roughness_for(tex: Texture2D) -> float:
	if tex == null:
		return ROUGH_PLAIN
	var path := tex.resource_path.to_lower()
	if path.contains("metal"):
		return ROUGH_METAL
	if path.contains("wood"):
		return ROUGH_WOOD
	if path.contains("tile"):
		return ROUGH_TILE
	if path.contains("asphalt"):
		return ROUGH_ASPHALT
	if path.contains("concrete") or path.contains("dirt"):
		return ROUGH_CONCRETE
	return ROUGH_CONCRETE


## 污渍强度：水泥最需要，金属/木器只要一点点过渡，玻璃瓷砖几乎不要。
func _wall_grunge_for(tex: Texture2D) -> float:
	if tex == null:
		return 0.0
	var path := tex.resource_path.to_lower()
	if path.contains("metal"):
		return 0.12
	if path.contains("wood"):
		return 0.16
	if path.contains("tile"):
		return 0.08
	return 0.32


## 污渍遮罩用的可平铺噪声（灰度）。0.03 的低频 + 4 个倍频 = 大片油渍里带细颗粒。
func _get_grunge_texture() -> NoiseTexture2D:
	if _grunge_tex != null:
		return _grunge_tex
	var noise := FastNoiseLite.new()
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = 0.03
	noise.fractal_octaves = 4
	noise.fractal_gain = 0.55
	_grunge_tex = NoiseTexture2D.new()
	_grunge_tex.noise = noise
	_grunge_tex.width = 512
	_grunge_tex.height = 512
	_grunge_tex.seamless = true
	return _grunge_tex


## 1×1 白贴图：材质没有粗糙度贴图时给 shader 一个中性值（roughness = 1.0 = 全漫反射）。
func _get_white_texture() -> ImageTexture:
	if _white_tex != null:
		return _white_tex
	var img := Image.create(1, 1, false, Image.FORMAT_RGB8)
	img.fill(Color.WHITE)
	_white_tex = ImageTexture.create_from_image(img)
	return _white_tex


func _make_grunge_material(color: Color, tex: Texture2D,
		normal_tex: Texture2D, rough_tex: Texture2D) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = GRUNGE_SHADER
	mat.set_shader_parameter("albedo_tex", tex)
	mat.set_shader_parameter("normal_tex",
		normal_tex if normal_tex != null else _get_proc_normal_texture())
	mat.set_shader_parameter("rough_tex",
		rough_tex if rough_tex != null else _get_white_texture())
	mat.set_shader_parameter("grunge_tex", _get_grunge_texture())
	mat.set_shader_parameter("albedo_tint", color)
	mat.set_shader_parameter("uv_scale", 0.25)
	# 污渍强度 0：水泥地不要水渍/油渍。大片暗斑在俯视时读成一张张浮在地上的纸，
	# 边缘还带着程序化噪声的锯齿，比干净的水泥更假。
	# 地面变化交给贴图本身、板缝和裂缝。
	mat.set_shader_parameter("grunge_strength", 0.0)
	mat.set_shader_parameter("grunge_contrast", 1.9)
	return mat


## 立体表面的三平面材质：albedo / 法线 / 粗糙度全部按世界坐标三投影采样，
## 污渍噪声也走三平面，所以不管是竖墙、斜屋顶还是横放的箱子，纹理密度一致、
## 不会被拉成条纹，也不会在所有墙面上重复出同一张图。
func _make_surface_material(color: Color, tex: Texture2D, normal_tex: Texture2D,
		rough_tex: Texture2D, base_rough: float) -> ShaderMaterial:
	var mat := ShaderMaterial.new()
	mat.shader = SURFACE_SHADER
	mat.set_shader_parameter("albedo_tex", tex)
	mat.set_shader_parameter("albedo_tint", color)
	# 一张贴图 4 米循环一次，和原来的 uv1_scale 一致，近处细节密度不变。
	mat.set_shader_parameter("uv_scale", 0.25)
	mat.set_shader_parameter("grunge_tex", _get_grunge_texture())
	mat.set_shader_parameter("grunge_scale", 0.06)
	mat.set_shader_parameter("grunge_strength", _wall_grunge_for(tex))
	mat.set_shader_parameter("rough_base", base_rough)
	mat.set_shader_parameter("rough_variation", ROUGH_VARIATION)
	var has_normal := normal_tex != null
	mat.set_shader_parameter("has_normal", has_normal)
	mat.set_shader_parameter("normal_tex", normal_tex if has_normal else _get_white_texture())
	var has_rough := rough_tex != null
	mat.set_shader_parameter("has_rough", has_rough)
	mat.set_shader_parameter("rough_tex", rough_tex if has_rough else _get_white_texture())
	return mat


## 材质分三路：
##   1) 水平大平面 → 地面污渍 shader（xz 投影 + 污渍，最省）
##   2) 有贴图的立体表面 → 三平面材质（墙、箱体、车辆、家具）
##   3) 纯色 → 标准材质（玻璃、灯罩、纯色道具），粗糙度按类型分层
func _material_for(color: Color, tex: Texture2D, normal_tex: Texture2D, rough_tex: Texture2D, texture_scale: float, size: Vector3, rough_override := -1.0, force_surface := false) -> Material:
	var base_rough := rough_override if rough_override >= 0.0 else _roughness_for(tex)
	var tex_key := "none"
	if tex != null:
		tex_key = tex.resource_path
		if tex_key.is_empty():
			tex_key = "procedural"
	var normal_key: String = normal_tex.resource_path if normal_tex != null else "none"
	var rough_key: String = rough_tex.resource_path if rough_tex != null else "none"

	# force_surface：调用方明确知道这是"矮而厚"的立体块（塌方堆台阶、碎石），
	# 即使厚度不到 0.6 米也不能走只做 xz 投影的地面 shader。
	if not force_surface and _is_ground_material(tex, size):
		var gkey := "grunge|%s|%s|%s|%s" % [tex_key, normal_key, rough_key, color.to_html()]
		var cached_g: Variant = _mat_cache.get(gkey)
		if cached_g != null:
			return cached_g
		var gmat := _make_grunge_material(color, tex, normal_tex, rough_tex)
		_mat_cache[gkey] = gmat
		return gmat

	if tex != null:
		var wkey := "surface|%s|%s|%s|%.2f" % [tex_key, normal_key, color.to_html(), base_rough]
		var cached_w: Variant = _mat_cache.get(wkey)
		if cached_w != null:
			return cached_w
		var wmat := _make_surface_material(color, tex, normal_tex, rough_tex, base_rough)
		_mat_cache[wkey] = wmat
		return wmat

	# 纯色材质没有必要上三平面，标准材质更便宜。
	var uv_key := "fixed"
	if texture_scale > 0.0:
		uv_key = "%.2f" % texture_scale
	var key := "solid|%s|%.2f|%s" % [color.to_html(), base_rough, uv_key]
	var cached: StandardMaterial3D = _mat_cache.get(key)
	if cached != null:
		return cached

	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	if texture_scale > 0.0:
		mat.albedo_texture = _get_noise_texture()
		# 纹理密度必须和盒子尺寸无关：旧代码按边长放大 UV，长条盒子会把噪点拉成条纹。
		mat.uv1_scale = Vector3.ONE * 0.25
	mat.roughness = base_rough
	_mat_cache[key] = mat
	return mat


func _get_concrete() -> Texture2D:
	if _concrete_tex == null:
		# 优先用 HQ 2K 贴图，缺失时回退到旧的 1K concrete.jpg。
		if ResourceLoader.exists("res://textures/hq/concrete_color.jpg"):
			_concrete_tex = load("res://textures/hq/concrete_color.jpg")
		else:
			_concrete_tex = load("res://textures/concrete.jpg")
	return _concrete_tex


func _get_concrete_normal() -> Texture2D:
	if _concrete_normal == null and ResourceLoader.exists("res://textures/hq/concrete_normal.jpg"):
		_concrete_normal = load("res://textures/hq/concrete_normal.jpg")
	return _concrete_normal


func _get_concrete_rough() -> Texture2D:
	if _concrete_rough == null and ResourceLoader.exists("res://textures/hq/concrete_rough.jpg"):
		_concrete_rough = load("res://textures/hq/concrete_rough.jpg")
	return _concrete_rough


func _get_asphalt() -> Texture2D:
	if _asphalt_tex == null:
		# 优先用 HQ 2K 贴图，缺失时回退到旧的 1K asphalt.jpg。
		if ResourceLoader.exists("res://textures/hq/asphalt_color.jpg"):
			_asphalt_tex = load("res://textures/hq/asphalt_color.jpg")
		else:
			_asphalt_tex = load("res://textures/asphalt.jpg")
	return _asphalt_tex


func _get_asphalt_normal() -> Texture2D:
	if _asphalt_normal == null and ResourceLoader.exists("res://textures/hq/asphalt_normal.jpg"):
		_asphalt_normal = load("res://textures/hq/asphalt_normal.jpg")
	return _asphalt_normal


func _get_asphalt_rough() -> Texture2D:
	if _asphalt_rough == null and ResourceLoader.exists("res://textures/hq/asphalt_rough.jpg"):
		_asphalt_rough = load("res://textures/hq/asphalt_rough.jpg")
	return _asphalt_rough


func _get_metal_color() -> Texture2D:
	if _metal_color == null and ResourceLoader.exists("res://textures/hq/metal_color.jpg"):
		_metal_color = load("res://textures/hq/metal_color.jpg")
	return _metal_color


func _get_metal_normal() -> Texture2D:
	if _metal_normal == null and ResourceLoader.exists("res://textures/hq/metal_normal.jpg"):
		_metal_normal = load("res://textures/hq/metal_normal.jpg")
	return _metal_normal


func _get_metal_rough() -> Texture2D:
	if _metal_rough == null and ResourceLoader.exists("res://textures/hq/metal_rough.jpg"):
		_metal_rough = load("res://textures/hq/metal_rough.jpg")
	return _metal_rough


func _get_wood_color() -> Texture2D:
	if _wood_color == null and ResourceLoader.exists("res://textures/hq/wood_color.jpg"):
		_wood_color = load("res://textures/hq/wood_color.jpg")
	return _wood_color


func _get_wood_normal() -> Texture2D:
	if _wood_normal == null and ResourceLoader.exists("res://textures/hq/wood_normal.jpg"):
		_wood_normal = load("res://textures/hq/wood_normal.jpg")
	return _wood_normal


func _get_wood_rough() -> Texture2D:
	if _wood_rough == null and ResourceLoader.exists("res://textures/hq/wood_rough.jpg"):
		_wood_rough = load("res://textures/hq/wood_rough.jpg")
	return _wood_rough


func _get_tile_color() -> Texture2D:
	if _tile_color == null and ResourceLoader.exists("res://textures/hq/tile_color.jpg"):
		_tile_color = load("res://textures/hq/tile_color.jpg")
	return _tile_color


func _get_tile_normal() -> Texture2D:
	if _tile_normal == null and ResourceLoader.exists("res://textures/hq/tile_normal.jpg"):
		_tile_normal = load("res://textures/hq/tile_normal.jpg")
	return _tile_normal


func _get_tile_rough() -> Texture2D:
	if _tile_rough == null and ResourceLoader.exists("res://textures/hq/tile_rough.jpg"):
		_tile_rough = load("res://textures/hq/tile_rough.jpg")
	return _tile_rough


func _get_noise_texture() -> NoiseTexture2D:
	if _noise_tex != null:
		return _noise_tex
	var noise := FastNoiseLite.new()
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = 0.015
	noise.fractal_octaves = 3
	noise.fractal_gain = 0.45
	_noise_tex = NoiseTexture2D.new()
	_noise_tex.noise = noise
	_noise_tex.width = 512
	_noise_tex.height = 512
	_noise_tex.seamless = true
	# 把噪点映射到 0.86~1.0 的浅灰：它只是"水泥麻面"的轻微明暗，
	# 直接输出 0~1 会让整面墙又暗又花，和玩家要的"干净墙面"相反。
	var ramp := Gradient.new()
	ramp.set_color(0, Color(0.86, 0.86, 0.86))
	ramp.set_color(1, Color(1.0, 1.0, 1.0))
	_noise_tex.color_ramp = ramp
	return _noise_tex


## 程序化法线：把噪点当高度图，让 Godot 直接生成法线贴图（NoiseTexture2D.as_normal_map）。
## 墙面/地面只靠 albedo 贴图时，光照打上去是"平的"，近看像贴纸；
## 有了这张 512² 可平铺法线，砖缝、水泥麻面、沥青颗粒在掠射光下才会起凹凸。
## 和材质上的 uv1_scale=0.25 一起用：一张贴图大约 4 米循环一次，近处细节够密。
const PROC_NORMAL_FREQUENCY := 0.11
const PROC_NORMAL_BUMP := 7.0
var _proc_normal_tex: NoiseTexture2D


func _get_proc_normal_texture() -> NoiseTexture2D:
	if _proc_normal_tex != null:
		return _proc_normal_tex
	var noise := FastNoiseLite.new()
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.frequency = PROC_NORMAL_FREQUENCY
	noise.fractal_octaves = 3
	noise.fractal_gain = 0.55
	_proc_normal_tex = NoiseTexture2D.new()
	_proc_normal_tex.noise = noise
	_proc_normal_tex.width = 512
	_proc_normal_tex.height = 512
	_proc_normal_tex.seamless = true
	_proc_normal_tex.as_normal_map = true
	_proc_normal_tex.bump_strength = PROC_NORMAL_BUMP
	return _proc_normal_tex


# ── 窗扇：开合逻辑 ─────────────────────────────────────────────

## 把所有登记的窗扇合成一个 MultiMesh。材质直接复用 BreakableGlass 的共享
## 半透明材质，不新增渲染资源；静止时全关，只有"玩家 3 米内最近的一扇"会缓开。
func _build_window_sashes() -> void:
	if _sash_multi != null and is_instance_valid(_sash_multi):
		_sash_multi.queue_free()
	_sash_multi = null
	_sashes.clear()
	_active_window = -1
	_window_open = false
	if _window_sites.is_empty():
		return
	if _sash_mesh == null:
		var box := BoxMesh.new()
		box.size = Vector3(WIN_SASH_W, WIN_H - 0.14, 0.02)
		_sash_mesh = box
	var mm := MultiMesh.new()
	mm.transform_format = MultiMesh.TRANSFORM_3D
	mm.mesh = _sash_mesh
	mm.instance_count = _window_sites.size()
	for i in _window_sites.size():
		var site: Dictionary = _window_sites[i]
		var sash := {"hinge": site["hinge"], "yaw": site["yaw"], "pos": site["pos"],
			"angle": 0.0}
		_sashes.append(sash)
		mm.set_instance_transform(i, _sash_xform(sash, 0.0))
	# 登记表用完就清：build() 再跑一局时不会把上一局的窗算进来。
	_window_sites.clear()
	var node := MultiMeshInstance3D.new()
	node.name = "WindowSashes"
	node.multimesh = mm
	node.material_override = BreakableGlass.glass_material()
	node.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(node)
	_sash_multi = node
	print("LEVEL: 窗扇 %d 扇（1 个 MultiMesh）" % mm.instance_count)


## 窗扇在某个开度下的变换：绕铰链竖轴转，angle=0 时正好嵌在窗框右半扇。
func _sash_xform(sash: Dictionary, angle: float) -> Transform3D:
	var basis := Basis(Vector3.UP, float(sash["yaw"]) + angle)
	var hinge: Vector3 = sash["hinge"]
	return Transform3D(basis, hinge + basis * Vector3(-WIN_SASH_W * 0.5, 0.0, 0.0))


## 窗扇每帧只做两件事：维护"最近的那扇窗"（0.2 秒一扫）和推进角度。
## 不轮询 Input，不会抢玩家操作。
func _physics_process(delta: float) -> void:
	if _sashes.is_empty() or _sash_multi == null:
		return
	_tick_window_sashes(delta)
	var mm := _sash_multi.multimesh
	for i in _sashes.size():
		var sash: Dictionary = _sashes[i]
		var target := WIN_SASH_OPEN if (i == _active_window and _window_open) else 0.0
		var angle: float = sash["angle"]
		if is_equal_approx(angle, target):
			continue
		angle = move_toward(angle, target, WIN_SASH_SPEED * delta)
		sash["angle"] = angle
		mm.set_instance_transform(i, _sash_xform(sash, angle))


## 开合判定：每 0.2 秒重扫最近的窗，每帧只判"玩家在探针 Area 里 + 3 米内 +
## 朝向窗"。离开就关，整条街不会留下一堆常开的窗。
func _tick_window_sashes(delta: float) -> void:
	var player := _first_player()
	if player == null:
		_active_window = -1
		_window_open = false
		return
	_window_scan -= delta
	if _window_scan <= 0.0:
		_window_scan = WIN_SCAN_STEP
		_pick_nearest_window(player)
	if _active_window < 0:
		_window_open = false
		return
	var win: Vector3 = _sashes[_active_window]["pos"]
	var offset := win - player.global_position
	offset.y = 0.0
	var flat := offset.length()
	if flat > WIN_REACH or flat < 0.01:
		_window_open = false
		return
	# 探针 Area 里必须有玩家：隔着墙、隔着楼板都不会开窗。
	var in_area := _window_area != null and _window_area.get_overlapping_bodies().has(player)
	# 玩家正面（-Z）与"玩家→窗"方向的点积：侧身贴墙时判不通过。
	var facing := (-player.global_transform.basis.z).dot(offset / flat)
	_window_open = in_area and facing >= WIN_FACE_DOT


## 找离玩家最近的那扇窗（同层、3 米内），把公共探针 Area 挪过去。
func _pick_nearest_window(player: Node3D) -> void:
	var eye := player.global_position
	var best := -1
	var best_d := WIN_REACH * WIN_REACH
	for i in _sashes.size():
		var pos: Vector3 = _sashes[i]["pos"]
		# 楼上/楼下的窗不算"窗前"：窗外心在脚底上方 1.65 米（窗台 0.9 + 半窗高 0.75）。
		var rel := pos.y - eye.y
		if rel < -0.25 or rel > 2.2:
			continue
		var dx := pos.x - eye.x
		var dz := pos.z - eye.z
		var d2 := dx * dx + dz * dz
		if d2 < best_d:
			best_d = d2
			best = i
	_active_window = best
	if best < 0:
		return
	if _window_area == null:
		_window_area = Area3D.new()
		_window_area.name = "WindowProbe"
		# 只认玩家所在的碰撞层（player.gd: collision_layer = 2），不扫墙和家具。
		_window_area.collision_layer = 0
		_window_area.collision_mask = 2
		_window_area.monitorable = false
		var shape := CollisionShape3D.new()
		var sphere := SphereShape3D.new()
		sphere.radius = WIN_REACH
		shape.shape = sphere
		_window_area.add_child(shape)
		add_child(_window_area)
	_window_area.global_position = _sashes[best]["pos"]


## 玩家引用缓存：重开局/换场景时自动重查，不依赖外部注入。
func _first_player() -> Node3D:
	if _player_ref != null and is_instance_valid(_player_ref) and _player_ref.is_inside_tree():
		return _player_ref
	_player_ref = get_tree().get_first_node_in_group("player") as Node3D
	return _player_ref


func _bake() -> void:
	# 窗扇先落地：MultiMesh 建好以后 _physics_process 才有东西可推。
	_build_window_sashes()
	_bake_once()
	_schedule_validation()


## 烤一次导航面。0.25 是 Godot 默认地图格子，改大会和引擎设置打架并刷警告。
func _bake_once() -> void:
	var nav := NavigationMesh.new()
	nav.cell_size = 0.25
	nav.cell_height = 0.25
	nav.agent_radius = 0.5
	nav.agent_height = 2.0
	nav.agent_max_climb = 0.5
	nav.geometry_parsed_geometry_type = NavigationMesh.PARSED_GEOMETRY_STATIC_COLLIDERS
	nav.geometry_collision_mask = 1
	navigation_mesh = nav
	var t0 := Time.get_ticks_msec()
	bake_navigation_mesh(false)
	print("LEVEL: bake %d ms polys=%d verts=%d" % [
		Time.get_ticks_msec() - t0, nav.get_polygon_count(), nav.vertices.size()])


## 补烤：同步烘焙偶尔赶在静态碰撞体进物理空间之前，烤出不含出生点的空壳导航面
## （无头连续跑自检时实测复现：导航面离出生点 46 米，随机出生直接退回原点）。
## 建图时先按正常流程烤一次，谁发现出生点贴不上导航面，就调这个再烤一次。
func force_rebake() -> void:
	if not is_inside_tree():
		return
	_bake_once()


## 建图后自检：静态体要等下一个物理帧才进物理空间，导航面也要等服务器同步，
## 所以延后 0.2 秒再查。查完发 cover_points_validated，自检工具等这个信号。
func _schedule_validation() -> void:
	if not is_inside_tree():
		return
	get_tree().create_timer(0.2).timeout.connect(_validate_after_build)


func _validate_after_build() -> void:
	var before := cover_points.size()
	var dropped := _drop_invalid_cover_points()
	_drop_unreachable_enemy_spawns()
	cover_validation_done = true
	cover_points_validated.emit(before, cover_points.size(), dropped)


## 剔除三类无效掩体点：
##   ① 卡实体：站位胸口（0.9 米）处半径 0.3 米的小球和实体相交——AI 根本站不进去；
##   ② 无依托：朝依托点方向 0.9 米与 0.45 米两条射线都打不到东西——面前是空的；
##   ③ 离导航面超过 1 米：烘不出导航面，AI 走不到（导航还没同步时跳过这一条）。
## 旧版卡在集装箱里的点会因为"被遮挡"加 100 分被 AI 优先选中，走过去就卡死。
func _drop_invalid_cover_points() -> Dictionary:
	var dropped := {"inside": 0, "no_blocker": 0, "off_nav": 0}
	if is_inside_tree() and not cover_points.is_empty():
		var space := get_world_3d().direct_space_state
		var sphere := SphereShape3D.new()
		sphere.radius = 0.3
		var sq := PhysicsShapeQueryParameters3D.new()
		sq.shape = sphere
		sq.collision_mask = 1
		var nav_map := get_world_3d().navigation_map
		# 导航没同步时最近点会返回原点：这时不能按导航剔点，否则整张图会被清空。
		var nav_ready := NavigationServer3D.map_get_closest_point(nav_map, player_spawn) \
			.distance_to(player_spawn) < 2.5
		var kept: Array[Dictionary] = []
		for cp in cover_points:
			var p: Vector3 = cp["pos"]
			var block: Vector3 = cp.get("block_center", p)
			sq.transform = Transform3D(Basis(), p + Vector3(0.0, 0.9, 0.0))
			if not space.intersect_shape(sq, 1).is_empty():
				dropped["inside"] += 1
				continue
			var dir := block - p
			dir.y = 0.0
			var dist := dir.length()
			var has_blocker := false
			if dist > 0.05:
				var reach := minf(dist + 1.5, 4.0)
				var n := dir / dist
				for h: float in [0.9, 0.45]:
					var q := PhysicsRayQueryParameters3D.create(
						p + Vector3(0.0, h, 0.0), p + n * reach + Vector3(0.0, h, 0.0), 1)
					if not space.intersect_ray(q).is_empty():
						has_blocker = true
						break
			if not has_blocker:
				dropped["no_blocker"] += 1
				continue
			if nav_ready:
				var near := NavigationServer3D.map_get_closest_point(nav_map, p)
				if near.distance_to(p) > 1.0:
					dropped["off_nav"] += 1
					continue
			kept.append(cp)
		cover_points = kept
	return dropped


## 敌人出生点必须在玩家走得到的导航面上：烘不出导航面、或者被围死在院子里的点
## 刷出来的敌人永远碰不到玩家，等于白送。导航还没同步时整条跳过，不误删。
func _drop_unreachable_enemy_spawns() -> void:
	if not is_inside_tree() or enemy_spawns.is_empty():
		return
	var nav_map := get_world_3d().navigation_map
	var start := NavigationServer3D.map_get_closest_point(nav_map, player_spawn)
	if start.distance_to(player_spawn) > 2.5:
		return
	var kept: Array[Vector3] = []
	for p in enemy_spawns:
		var q := NavigationServer3D.map_get_closest_point(nav_map, p)
		if q.distance_to(p) > 2.0:
			continue
		var path := NavigationServer3D.map_get_path(nav_map, start, q, true)
		if path.is_empty() or path[path.size() - 1].distance_to(q) > 2.0:
			continue
		kept.append(p)
	enemy_spawns = kept

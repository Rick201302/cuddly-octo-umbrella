extends RefCounted

## 废土瓦片几何库：程序化材质 + 地面/墙体/房屋/屋顶，道具委托 TileProps。
## 编辑器与 GridMapBuilder 共用；不依赖 LevelBuilder，避免改现有建图代码。
## 所有瓦片按 4 米网格吸附，返回 cover / building 元数据供建图器登记。

const TileDefsScript := preload("res://scripts/game/tile_defs.gd")
const TilePropsScript := preload("res://scripts/game/tile_props.gd")
## 可击碎玻璃件（窗/橱窗通用）。用 preload 而不是 class_name：
## 新脚本首次 headless 运行时类缓存可能还没建好，preload 一定拿得到。
const BreakableGlassScript := preload("res://scripts/game/breakable_glass.gd")


## 可开启窗扇：绕竖轴缓开的一扇窗（宽 0.5 米），玻璃挂在它下面。
## 开门角度 88°（留 2° 避免和窗框共面 z-fighting），220°/s 约 0.4 秒开完，闭合同速。
## 只有目标状态变化时才开 _process，几百扇窗在关着的时候不耗帧。
class WindowSash extends Node3D:

	const OPEN_ANGLE := 1.5359  # 88°
	const SPEED := 3.8397       # 220°/s
	## 窗所在墙的朝向（绕 Y），开窗是在这个基准上加减。
	var base_yaw := 0.0
	## 开窗方向：+1 向本地 +X 转，-1 反向。固定一个方向就够，窗扇两侧都能看见。
	var open_sign := -1.0
	var open := false
	var _angle := 0.0

	func _ready() -> void:
		add_to_group("window_sash")
		rotation.y = base_yaw
		set_process(false)

	func set_open(value: bool) -> void:
		if value == open:
			return
		open = value
		set_process(true)

	func _process(delta: float) -> void:
		var goal := OPEN_ANGLE if open else 0.0
		_angle = move_toward(_angle, goal, SPEED * delta)
		rotation.y = base_yaw + open_sign * _angle
		if is_equal_approx(_angle, goal):
			set_process(false)


## 开窗调度：每 0.2 秒找一次"3 米内 + 玩家正面朝向"的最近一扇窗，
## 开它、关掉其它。不用 Input 轮询，不抢玩家的按键操作。
## 整张图只挂一个（build 时按关卡根节点上的 meta 去重）。
class WindowOpener extends Node:

	const TICK := 0.2
	const RANGE := 3.0
	## 朝向判据：视线方向和"玩家→窗"的夹角余弦下限（≈69°）。
	const FACING := 0.35

	var _timer := 0.0
	var _active: WindowSash = null

	func _ready() -> void:
		name = "WindowOpener"
		add_to_group("window_opener")
		set_process(true)

	func _process(delta: float) -> void:
		_timer -= delta
		if _timer > 0.0:
			return
		_timer = TICK
		var player := get_tree().get_first_node_in_group("player") as Node3D
		if player == null:
			if _active != null:
				_active.set_open(false)
				_active = null
			return
		var eye := player.global_position + Vector3(0.0, 1.2, 0.0)
		var fwd := -player.global_transform.basis.z
		fwd.y = 0.0
		if fwd.length_squared() < 0.001:
			fwd = Vector3.FORWARD
		fwd = fwd.normalized()
		var best: WindowSash = null
		var best_d := RANGE
		for node in get_tree().get_nodes_in_group("window_sash"):
			if not (node is WindowSash):
				continue
			var sash := node as WindowSash
			var pos := sash.global_position
			var d := eye.distance_to(pos)
			if d > best_d:
				continue
			var to_pane := pos - eye
			to_pane.y = 0.0
			if to_pane.length_squared() < 0.01:
				continue
			if fwd.dot(to_pane.normalized()) < FACING:
				continue
			best = sash
			best_d = d
		if best != _active:
			if _active != null:
				_active.set_open(false)
			if best != null:
				best.set_open(true)
			_active = best

## 真实建筑规格集中在 tile_defs.gd（层高/墙厚/门窗/踢脚线/女儿墙/檐口），
## 这里只做别名，避免两处各写一套数字。
const FLOOR_H := TileDefsScript.FLOOR_H
const CLEAR_H := TileDefsScript.CLEAR_H
const WALL_T := TileDefsScript.WALL_T
const WALL_T_IN := TileDefsScript.WALL_T_IN
const SLAB_T := TileDefsScript.SLAB_T
const DOOR_W := TileDefsScript.DOOR_W
const DOOR_H := TileDefsScript.DOOR_H
const WIN_W := TileDefsScript.WIN_W
const WIN_H := TileDefsScript.WIN_H
const SILL_H := TileDefsScript.WIN_SILL
const LINTEL_H := TileDefsScript.WIN_LINTEL
const SKIRT_H := TileDefsScript.SKIRT_H
const PARAPET_H := TileDefsScript.PARAPET_H
const CORNICE := TileDefsScript.CORNICE_OUT
const DOWNPIPE_D := TileDefsScript.DOWNPIPE_D

## 相邻建筑遮挡：本地四个方向（0=-X, 1=+X, 2=-Z, 3=+Z）上有没有贴着的邻楼。
## 联排楼在共墙处不挑檐口：屋面板、女儿墙、雨落管都收在墙皮上，
## 挑出去会插进邻楼（探针量到 0.15 米檐口穿二层墙、0.08 米雨落管穿屋面）。
## 由建图器按占格表算好传进来；没传就是四面都空，照旧挑檐。
var _party := [false, false, false, false]

## 材质/贴图缓存做成 static：同一进程里建多张地图（map_shot 一次建 14 张）
## 也只保留一份材质，合批分组不会随地图数量线性膨胀。
static var _tex_cache: Dictionary = {}
static var _mat_cache: Dictionary = {}
static var _lamp_mat: StandardMaterial3D
static var _seam_mat: StandardMaterial3D
static var _patch_mat_cache: Dictionary = {}
static var _brick_tex: ImageTexture
static var _corrugated_tex: ImageTexture
static var _fence_tex: ImageTexture
static var _sand_tex: ImageTexture


## 建一块瓦片。center 是格中心（地面 y=0），rot_y 是绕 Y 的弧度。
## 返回 {"node": 瓦片根节点, "cover": Array[Vector3], "building": Dictionary}。
## node 给编辑器/尺寸预览用：要移动或删除一块瓦片时直接操作它，不必反查场景树。
func build(parent: Node3D, id: String, center: Vector3, rot_y: float, visual_only := false,
		ctx: Dictionary = {}) -> Dictionary:
	var meta := {"node": null, "cover": [], "building": {}}
	# 贴着邻楼的方向：那边不挑檐口。
	_party = [false, false, false, false]
	var cp: Array = ctx.get("party", [])
	if cp.size() == 4:
		for i in 4:
			_party[i] = bool(cp[i])
	if not TileDefsScript.has_tile(id):
		push_warning("TILE_KIT: 未知瓦片 %s" % id)
		return meta
	var pivot := Node3D.new()
	pivot.name = id
	pivot.position = center
	pivot.rotation.y = rot_y
	parent.add_child(pivot)
	meta["node"] = pivot

	match id:
		"ground_asphalt": _ground_asphalt(pivot, not visual_only)
		"ground_concrete": _ground_concrete(pivot, not visual_only)
		"ground_dirt": _ground_dirt(pivot, not visual_only)
		"ground_sidewalk": _ground_sidewalk(pivot, not visual_only)
		"ground_rubble": _ground_rubble(pivot, not visual_only)
		"ground_cracked": _ground_cracked(pivot, not visual_only)
		"ground_sand": _ground_sand(pivot, not visual_only)
		"dune_slope": _dune_slope(pivot)
		"dune_crest": _dune_crest(pivot)
		"dune_crest_cap": _dune_crest(pivot, DUNE_H, true)
		"dune_slope_low": _dune_slope(pivot, DUNE_LOW)
		"dune_crest_low": _dune_crest(pivot, DUNE_LOW)
		"dune_crest_cap_low": _dune_crest(pivot, DUNE_LOW, true)
		"dune_slope_high": _dune_slope(pivot, DUNE_HIGH)
		"dune_crest_high": _dune_crest(pivot, DUNE_HIGH)
		"dune_crest_cap_high": _dune_crest(pivot, DUNE_HIGH, true)
		"wall_brick": _wall_brick(pivot)
		"wall_corrugated": _wall_corrugated(pivot)
		"wall_concrete": _wall_concrete(pivot)
		"wall_door": _wall_door(pivot)
		"wall_window": _wall_window(pivot)
		"wall_broken": _wall_broken(pivot)
		"wall_corner": _wall_corner(pivot)
		"wall_fence": _wall_fence(pivot)
		"wall_low": _wall_low(pivot)
		"wall_half": _wall_half(pivot)
		"wall_curb": _wall_curb(pivot)
		"wall_corrugated_half": _wall_corrugated_half(pivot)
		"wall_brick_low": _wall_brick_low(pivot)
		"wall_pier": _wall_pier(pivot)
		"wall_gate": _wall_gate(pivot)
		"house_4x4": _house_4x4(pivot)
		"house_8x4": _house_8x4(pivot)
		"house_8x8": _house_8x8(pivot)
		"house_2story": _house_2story(pivot)
		"house_3story": _house_3story(pivot)
		"house_awning": _house_awning(pivot)
		"house_shopflat": _house_shopflat(pivot)
		"house_cornerstore": _house_cornerstore(pivot)
		"roof_flat": _roof_flat(pivot)
		"roof_slope": _roof_slope(pivot)
		"roof_damaged": _roof_damaged(pivot)
		"roof_awning": _roof_awning(pivot)
		_:
			TilePropsScript.build(self, pivot, id)

	# 掩体点按真实碰撞外形生成（随旋转、随占格），不再四向撒点。
	var shape: Dictionary = TileDefsScript.cover_shape(id)
	if not shape.is_empty():
		var pairs := cover_points_for(id, center, rot_y)
		var pts: Array = []
		var blocks: Array = []
		for pr: Dictionary in pairs:
			pts.append(pr["pos"])
			blocks.append(pr["block"])
		meta["cover"] = pts
		meta["cover_blocks"] = blocks
		meta["cover_height"] = float(shape.get("top", 1.2))
		# 来源瓦片 id：建图后的自检/取证工具按它归类，不参与 AI 逻辑。
		meta["cover_src"] = id
	if TileDefsScript.is_building(id):
		meta["building"] = building_meta(id, center, rot_y)
	return meta


## 按真实碰撞外形生成 AI 掩体点（世界坐标，随 rot_y 旋转）。
## 返回 [{"pos": 站位, "block": 站位正对着的依托点}, ...]：
## block 落在物体表面上，建图后的自检就是从 pos 朝 block 打射线，判断面前有没有依托物。
func cover_points_for(id: String, center: Vector3, rot_y: float) -> Array:
	var shape: Dictionary = TileDefsScript.cover_shape(id)
	var out: Array = []
	if shape.is_empty():
		return out
	var stand := TileDefsScript.COVER_STANDOFF
	var local: Array = []
	# 沙丘坡的坡面下沿随世界坐标起伏，掩体点必须跟着真实坡面走：
	# 写死的元数据要么让掩体点落进坡里（卡实体），要么离坡太远（面前没依托）。
	if id.begins_with("dune_slope"):
		return _dune_cover_points(id, center, rot_y)
	if shape.has("points"):
		var pts: Array = shape["points"]
		var blocks: Array = shape.get("blocks", [])
		for i in pts.size():
			var p: Array = pts[i]
			var b: Array = blocks[i] if i < blocks.size() else p
			local.append([Vector3(float(p[0]), 0.0, float(p[1])),
				Vector3(float(b[0]), 0.0, float(b[1]))])
	else:
		var hx := float(shape.get("hx", 0.0))
		var hz := float(shape.get("hz", 0.0))
		var sides := String(shape.get("sides", ""))
		var side_off: Array = shape.get("along",
			[-hx * 0.5, hx * 0.5] if int(shape.get("nx", 1)) >= 2 else [0.0])
		var end_off: Array = shape.get("along_end",
			[-hz * 0.5, hz * 0.5] if int(shape.get("nz", 1)) >= 2 else [0.0])
		for ch in sides:
			var sgn := -1.0 if ch == "x" or ch == "z" else 1.0
			if ch == "x" or ch == "X":
				for o in end_off:
					local.append([Vector3(sgn * (hx + stand), 0.0, float(o)),
						Vector3(sgn * hx, 0.0, float(o))])
			else:
				for o in side_off:
					local.append([Vector3(float(o), 0.0, sgn * (hz + stand)),
						Vector3(float(o), 0.0, sgn * hz)])
	for pr: Array in local:
		out.append({
			"pos": center + (pr[0] as Vector3).rotated(Vector3.UP, rot_y),
			"block": center + (pr[1] as Vector3).rotated(Vector3.UP, rot_y),
		})
	return out


## 沙丘坡的掩体点：站位在坡脚前的平沙上，依托点落在陡坎下沿。
## 坡面下沿（z0）按世界坐标起伏，这里用同一套噪声算，保证掩体点和几何一致。
func _dune_cover_points(id: String, center: Vector3, rot_y: float) -> Array:
	var height := DUNE_H
	if id.ends_with("_low"):
		height = DUNE_LOW
	elif id.ends_with("_high"):
		height = DUNE_HIGH
	var half := TileDefsScript.CELL * 0.5
	var sample := center + Vector3(0.0, 0.0, -half).rotated(Vector3.UP, rot_y)
	var z0 := -half + _dune_run(sample, height)
	var stand := TileDefsScript.COVER_STANDOFF
	var p := Vector3(0.0, 0.0, z0 + stand)
	var b := Vector3(0.0, 0.0, z0 + 0.05)
	return [{
		"pos": center + p.rotated(Vector3.UP, rot_y),
		"block": center + b.rotated(Vector3.UP, rot_y),
	}]


## 细墙段（0.5 米精度）的掩体点：贴在墙的两个大面外侧 COVER_STANDOFF 米。
## mode = solid 整段都能站；window 只站在窗洞两侧的实墙后；door 不给点（门洞两侧太窄）。
func wall_cover_points(center: Vector3, length: float, along_x: bool, mode: String) -> Array:
	var out: Array = []
	if mode == "door" or length < 1.2:
		return out
	var offs: Array = []
	if mode == "window":
		var ww := minf(WIN_W, maxf(length - 0.24, 0.3))
		var side := (length - ww) * 0.5
		if side < 0.6:
			return out
		offs = [-(ww * 0.5 + side * 0.5), ww * 0.5 + side * 0.5]
	elif length < 5.0:
		offs = [0.0]
	elif length < 10.0:
		offs = [-length * 0.25, length * 0.25]
	else:
		offs = [-length / 3.0, 0.0, length / 3.0]
	var face := WALL_T * 0.5
	var stand := TileDefsScript.COVER_STANDOFF
	for o in offs:
		for sgn in [-1.0, 1.0]:
			var along := Vector3(float(o), 0.0, 0.0) if along_x else Vector3(0.0, 0.0, float(o))
			var normal := Vector3(0.0, 0.0, sgn) if along_x else Vector3(sgn, 0.0, 0.0)
			out.append({
				"pos": center + along + normal * (face + stand),
				"block": center + along + normal * face,
			})
	return out


## 算出一块建筑瓦片的元数据：尺寸随 rot_y 交换长短边，层数与屋面高度按 id 定，
## 并把楼梯起止点、各层楼面锚点和每段梯的几何一并换算到世界坐标。
## 纯计算不建节点；调用方靠 stair/stair_top 与 nav_levels 做上下楼和跨层连通。
func building_meta(id: String, center: Vector3, rot_y: float) -> Dictionary:
	var fp := TileDefsScript.footprint(id)
	var size := Vector2(fp.x * TileDefsScript.CELL, fp.y * TileDefsScript.CELL)
	if absf(sin(rot_y)) > 0.5:
		size = Vector2(size.y, size.x)
	var floors := 2 if (id == "house_2story" or id == "house_shopflat") else 1
	if id == "house_3story":
		floors = 3
	var height := FLOOR_H
	# 楼梯起止点（局部坐标 → 世界坐标）：y 统一取地面 +0.1，和废墟街区的
	# level_builder 一致；调用方（enemy._stair_climb_target）用的是 x/z 与
	# distance_to，高度由它自己按楼层补。没有楼梯的瓦片保持 ZERO。
	# stair_runs 把每段梯的几何（x/z0/dir/rise/run/steps）一并给出，
	# dev/map_check 的楼梯断言直接读这张表，不再把踏步尺寸拄写一份在两边。
	var runs: Array = []
	if id == "house_2story":
		height = FLOOR_H * 2.0
		runs = [_stair_run(TWO_X, TWO_Z0, 1.0, 0.0, TWO_STEPS, TWO_RISE, TWO_RUN, 0.8)]
	elif id == "house_shopflat":
		# 8×4 商住骑楼：东侧 3.96 米通宽门店上空铺二层楼板，西侧保留一条直跑梯。
		height = FLOOR_H * 2.0
		runs = [_stair_run(TWO_X, TWO_Z0, 1.0, 0.0, TWO_STEPS, TWO_RISE, TWO_RUN, 0.8)]
	elif id == "house_3story":
		# 三层公寓：三段直跑梯全部朝 +Z（1F→2F 北半、2F→3F 南半、3F→屋面北半），
		# 第一段的梯口/梯顶仍放在 stair / stair_top（AI 默认走这一段）。
		# height 必须等于真实屋面（TS_ROOF）：AI 的屋顶判定读它，旧版写 FLOOR_H*3=10.5
		# 而屋面其实在 9.93，就差出 0.57 米的谎报。
		height = TS_ROOF
		runs = [
			_stair_run(TS_STAIR_X, TS_Z_N0, 1.0, float(TS_TOP[0]), TS_STEPS, TS_RISE, TS_RUN, TS_LANDING_X),
			_stair_run(TS_STAIR_X, TS_Z_S0, 1.0, float(TS_TOP[1]), TS_STEPS, TS_RISE, TS_RUN, TS_LANDING_X),
			_stair_run(TS_STAIR_X, TS_Z_N0, 1.0, float(TS_TOP[2]), TS_STEPS, TS_RISE, TS_RUN, TS_LANDING_X),
		]
	elif id == "house_8x8":
		height = 5.5
	var stair := Vector3.ZERO
	var stair_top := Vector3.ZERO
	var stair2 := Vector3.ZERO
	var stair2_top := Vector3.ZERO
	var stair3 := Vector3.ZERO
	var stair3_top := Vector3.ZERO
	var floor_tops: Array = [0.0]
	# 每层"确定有导航面"的楼面锚点（局部坐标）：跨层连通性就量这几层之间。
	var nav_levels: Array = []
	if id == "house_2story":
		floor_tops = [0.0, TWO_SLAB_TOP]
		for y in [0.1, TWO_SLAB_TOP + 0.1]:
			nav_levels.append(Vector3(TWO_NAV_X, y, TWO_NAV_Z))
	elif id == "house_shopflat":
		floor_tops = [0.0, TWO_SLAB_TOP]
		for y in [0.1, TWO_SLAB_TOP + 0.1]:
			nav_levels.append(Vector3(TWO_NAV_X, y, TWO_NAV_Z))
	elif id == "house_3story":
		floor_tops = [float(TS_TOP[0]), float(TS_TOP[1]), float(TS_TOP[2]), TS_ROOF]
		for y in [float(TS_TOP[0]) + 0.1, float(TS_TOP[1]) + 0.1, float(TS_TOP[2]) + 0.1, TS_ROOF + 0.1]:
			nav_levels.append(Vector3(TS_NAV_X, y, TS_NAV_Z))
	if not runs.is_empty():
		stair = center + _run_point(runs[0], true).rotated(Vector3.UP, rot_y)
		stair_top = center + _run_point(runs[0], false).rotated(Vector3.UP, rot_y)
	if runs.size() >= 3:
		stair2 = center + _run_point(runs[1], true).rotated(Vector3.UP, rot_y)
		stair2_top = center + _run_point(runs[1], false).rotated(Vector3.UP, rot_y)
		stair3 = center + _run_point(runs[2], true).rotated(Vector3.UP, rot_y)
		stair3_top = center + _run_point(runs[2], false).rotated(Vector3.UP, rot_y)
	return {
		"center": center,
		"size": size,
		"floors": floors,
		"height": height,
		"kind": String(id),
		"rot": rot_y,
		"stair": stair,
		"stair_top": stair_top,
		"stair2": stair2,
		"stair2_top": stair2_top,
		"stair3": stair3,
		"stair3_top": stair3_top,
		"floor_tops": floor_tops,
		"nav_levels": nav_levels,
		"stair_runs": runs,
	}


## 一段梯的几何元数据：首级踏面近端边缘 z0、爬升方向 dir（±1）、梯底高度 y0。
func _stair_run(x: float, z0: float, dir: float, y0: float, steps: int, rise: float,
		run: float, landing_x: float) -> Dictionary:
	return {"x": x, "z0": z0, "dir": dir, "y0": y0, "steps": steps,
		"rise": rise, "run": run, "landing_x": landing_x}


## 梯段首/末级踏面的中心（局部坐标；y 统一 0.1，与旧约定一致）。
func _run_point(run: Dictionary, bottom: bool) -> Vector3:
	var x := float(run["x"])
	var z0 := float(run["z0"])
	var dir := float(run["dir"])
	var run_len := float(run["run"])
	var steps := int(run["steps"])
	var z := z0 + dir * run_len * 0.5
	if not bottom:
		z = z0 + dir * run_len * (float(steps) - 0.5)
	return Vector3(x, 0.1, z)


# ---------------------------------------------------------------- 基础几何

## 带碰撞的方块（层 1，会进导航）。
## into 传了静态体就把碰撞与网格挂进那个体（坐标改按该体的局部空间解释），
## 用来把一面墙、一段楼梯合到一个 StaticBody3D 上：单栋楼的静态体数量是有预算的，
## 12 级台阶各建一个体会让公寓楼的物理节点直接翻倍。
func add_box(parent: Node3D, pos: Vector3, size: Vector3, mat: Material, rot: Vector3 = Vector3.ZERO,
		into: StaticBody3D = null) -> StaticBody3D:
	var body := into
	var local := into != null
	if body == null:
		body = StaticBody3D.new()
		body.collision_layer = 1
		body.collision_mask = 0
		body.position = pos
		body.rotation = rot
		parent.add_child(body)
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	if local:
		shape.position = pos
		shape.rotation = rot
	body.add_child(shape)
	var mesh := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mesh.mesh = bm
	mesh.material_override = mat
	if local:
		mesh.position = pos
		mesh.rotation = rot
	body.add_child(mesh)
	return body


## 只有碰撞、没有网格的盒子：道具接了 Blender 模型之后，碰撞外形仍按原来的程序化
## 盒子摆（掩体点、导航、弹道都不变），只把视觉换成模型。
func add_collider(parent: Node3D, pos: Vector3, size: Vector3, rot: Vector3 = Vector3.ZERO,
		into: StaticBody3D = null) -> StaticBody3D:
	var body := into
	var local := into != null
	if body == null:
		body = StaticBody3D.new()
		body.collision_layer = 1
		body.collision_mask = 0
		body.position = pos
		body.rotation = rot
		parent.add_child(body)
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = size
	shape.shape = box
	if local:
		shape.position = pos
		shape.rotation = rot
	body.add_child(shape)
	return body


## 只有碰撞、没有网格的圆柱：道具接了 Blender 模型之后，油桶/轮胎的碰撞外形仍按
## 原来的程序化圆柱摆（导航按圆柱体素化，换成方盒会多出四个角）。
func add_collider_cyl(parent: Node3D, pos: Vector3, radius: float, height: float,
		rot: Vector3 = Vector3.ZERO) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.collision_layer = 1
	body.collision_mask = 0
	var shape := CollisionShape3D.new()
	var cyl := CylinderShape3D.new()
	cyl.radius = radius
	cyl.height = height
	shape.shape = cyl
	body.add_child(shape)
	body.position = pos
	body.rotation = rot
	parent.add_child(body)
	return body


## 载入 tools/blender 导出的道具模型（只有视觉网格）。
## 三级回落：已导入资源 → 运行时解析 glb（不依赖导入器）→ 返回 false，由调用方走程序化。
## 走运行时解析是为了不去碰 .godot/imported：另一个智能体的编辑器正在并发导入，
## 本会话已经遇到过一次导入缓存被写坏导致的崩溃。
##
## 载入后立刻把整棵场景烘成一个多面 ArrayMesh（每个材质一个 surface）并缓存：
## 一个集装箱在 Blender 里是 80 多个独立物体，直接 instantiate 会给每个道具实例
## 加 80 多个节点；烘完每个实例只剩一个 MeshInstance3D。
static var _model_cache: Dictionary = {}
static var _model_mat_cache: Dictionary = {}

## glb 材质名 → [颜色, 贴图前缀, 金属度]。模型导出时只有平色，烘成网格时按名字换成
## 和地图其它部分同一套带贴图的三平面材质：模型不需要 UV，外观也和墙体/地面统一。
## 表里没有的名字（玻璃、警示条这类本来就该是平色的）保留 glb 自带材质。
const MODEL_MATS := {
	"drum_blue": [Color(0.18, 0.26, 0.4), "metal", 0.0],
	"drum_dark": [Color(0.2, 0.2, 0.22), "metal", 0.55],
	"rubber": [Color(0.07, 0.07, 0.075), "metal", 0.0],
	"rim": [Color(0.52, 0.53, 0.55), "metal", 0.0],
	# 沙袋用 concrete 贴图：hq 的 fabric 是蓝色牛仔布（均值 0.36/0.55/0.75），
	# 配土黄会变成深青色；concrete 是中性灰（0.72），配土黄才是麻袋色。
	"sandbag": [Color(0.58, 0.51, 0.36), "concrete", 0.0],
	"sandbag_dark": [Color(0.46, 0.4, 0.28), "concrete", 0.0],
	"cont_body": [Color(0.5, 0.51, 0.53), "metal", 0.0],
	"cont_frame": [Color(0.2, 0.2, 0.22), "metal", 0.55],
	"cont_rust": [Color(0.42, 0.22, 0.11), "metal", 0.0],
	"car_char": [Color(0.14, 0.13, 0.12), "metal", 0.0],
	"car_rust": [Color(0.42, 0.22, 0.11), "metal", 0.0],
	"car_rubber": [Color(0.07, 0.07, 0.075), "metal", 0.0],
	"bus_char": [Color(0.13, 0.12, 0.11), "metal", 0.0],
	"bus_rust": [Color(0.42, 0.22, 0.11), "metal", 0.0],
	"bus_rubber": [Color(0.07, 0.07, 0.075), "metal", 0.0],
	"crate_wood": [Color(0.44, 0.34, 0.24), "wood", 0.0],
	"crate_dark": [Color(0.3, 0.23, 0.16), "wood", 0.0],
	"crate_metal": [Color(0.2, 0.2, 0.22), "metal", 0.55],
	"bar_conc": [Color(0.58, 0.57, 0.53), "concrete", 0.0],
	"spool_wood": [Color(0.44, 0.34, 0.24), "wood", 0.0],
	"spool_cable": [Color(0.1, 0.1, 0.1), "metal", 0.0],
	"spool_metal": [Color(0.2, 0.2, 0.22), "metal", 0.55],
	"gen_body": [Color(0.32, 0.33, 0.3), "metal", 0.0],
	"gen_dark": [Color(0.2, 0.2, 0.22), "metal", 0.55],
	"gen_rust": [Color(0.42, 0.22, 0.11), "metal", 0.0],
}


func _model_material(src: Material) -> Material:
	if src == null:
		return null
	var nm := src.resource_name
	if _model_mat_cache.has(nm):
		return _model_mat_cache[nm]
	var spec: Array = MODEL_MATS.get(nm, [])
	if spec.is_empty():
		_model_mat_cache[nm] = src
		return src
	# 复制一份再改金属度：_material 是按参数缓存的，直接改会波及共用同一份的其它材质。
	var m := (_material(spec[0], spec[1], Vector3.ONE * 0.45, null, true) as StandardMaterial3D).duplicate()
	m.metallic = spec[2]
	_model_mat_cache[nm] = m
	return m


func add_model(parent: Node3D, id: String, pos := Vector3.ZERO, rot := Vector3.ZERO,
		scale := 1.0) -> bool:
	var mesh: ArrayMesh = null
	if _model_cache.has(id):
		mesh = _model_cache[id]
	else:
		mesh = _load_model_mesh(id)
		_model_cache[id] = mesh
	if mesh == null:
		return false
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.position = pos
	mi.rotation = rot
	if scale != 1.0:
		mi.scale = Vector3.ONE * scale
	parent.add_child(mi)
	return true


func _load_model_mesh(id: String) -> ArrayMesh:
	var path := "res://assets/maps/models/%s.glb" % id
	var root: Node = null
	if ResourceLoader.exists(path):
		var scene: PackedScene = load(path)
		if scene != null:
			root = scene.instantiate()
	if root == null and FileAccess.file_exists(path):
		var doc := GLTFDocument.new()
		var state := GLTFState.new()
		if doc.append_from_file(path, state) == OK:
			root = doc.generate_scene(state)
	if root == null:
		return null
	var mesh := _bake_model_mesh(root)
	root.free()
	return mesh


## 把一棵模型场景的所有 MeshInstance3D 按材质合成一个 ArrayMesh（材质挂在 surface 上）。
func _bake_model_mesh(root: Node) -> ArrayMesh:
	var tools_by_mat: Dictionary = {}
	var order: Array = []
	var stack: Array = [[root, Transform3D.IDENTITY]]
	while not stack.is_empty():
		var item: Array = stack.pop_back()
		var n: Node = item[0]
		var xf: Transform3D = item[1]
		for c in n.get_children():
			var cxf := xf
			if c is Node3D:
				cxf = xf * (c as Node3D).transform
			stack.append([c, cxf])
		if not (n is MeshInstance3D):
			continue
		var mi := n as MeshInstance3D
		if mi.mesh == null:
			continue
		for s in mi.mesh.get_surface_count():
			var mat := _model_material(mi.mesh.surface_get_material(s))
			if mat == null:
				continue
			if not tools_by_mat.has(mat):
				var st := SurfaceTool.new()
				st.begin(Mesh.PRIMITIVE_TRIANGLES)
				tools_by_mat[mat] = st
				order.append(mat)
			var st2: SurfaceTool = tools_by_mat[mat]
			# xf 已经是「父链 × 本节点」的变换，别再乘一次 mi.transform。
			st2.append_from(mi.mesh, s, xf)
	if order.is_empty():
		return null
	var out := ArrayMesh.new()
	for mat: Material in order:
		var st3: SurfaceTool = tools_by_mat[mat]
		st3.commit(out)
		out.surface_set_material(out.get_surface_count() - 1, mat)
	return out


## 隐形斜坡：只有碰撞、没有网格，而且整段都埋在踏步实体里面。
## 用途只有一个：让 Recast 沿坡面烘出一条连续导航带——逐级台阶的踏面只有 0.28 米深，
## 被 agent_radius 0.5 腐蚀后宽度为负，整段楼梯在导航网格上一个面都没有，
## AI 的寻路永远上不了二楼。台阶几何照旧留着做视觉与物理。
##
## 注意：这条坡道的顶面在每一级的 z 区间内都 ≤ 该级踏面（只在踏面外沿与踏面等高），
## 而每一级都是"从楼面立起来的实心柱"，所以玩家胶囊永远先落在踏面上——
## 走起来是踏步，不是斜坡；别把它当成可行走坡道来改。
## a 是坡底、b 是坡顶（都取走路表面上的点），坡道按 a→b 的实际角度倾斜。
func add_ramp(parent: Node3D, a: Vector3, b: Vector3, width: float, thickness := 0.12,
		into: StaticBody3D = null) -> StaticBody3D:
	var dir := b - a
	var length := dir.length()
	if length < 0.1:
		return null
	# 直跑楼梯都沿 ±Z 爬升，绕 X 轴旋转即可；+Z 端抬高时角度取负。
	var ang := -atan2(dir.y, dir.z)
	var body := into
	if body == null:
		body = StaticBody3D.new()
		body.collision_layer = 1
		body.collision_mask = 0
		parent.add_child(body)
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(width, thickness, length)
	shape.shape = box
	# 盒子的顶面压在 a→b 这条线上：沿盒子自身的 +Y 退半个厚度。
	var up := Vector3(0.0, cos(ang), sin(ang))
	shape.position = (a + b) * 0.5 - up * (thickness * 0.5)
	shape.rotation = Vector3(ang, 0.0, 0.0)
	body.add_child(shape)
	return body


## 一段直跑楼梯：所有踏面碰撞 + 隐形导航坡道合成一个 StaticBody3D（视觉网格挂在同一体下）。
## x 是梯段中心，z0 是梯底那一侧的踏面边缘，dir 是爬升方向（+1 沿 +Z），
## y0 是梯底楼面高度。返回末级踏面顶面高度与坡顶 z，供元数据与断言使用。
func add_stair_flight(p: Node3D, x: float, z0: float, dir: float, y0: float, steps: int,
		rise: float, run: float, width: float, mat: Material) -> Dictionary:
	var body := StaticBody3D.new()
	body.collision_layer = 1
	body.collision_mask = 0
	p.add_child(body)
	var top_y := y0
	for i in steps:
		top_y = y0 + rise * float(i + 1)
		var zc := z0 + dir * run * (float(i) + 0.5)
		# 每级做成"从梯底楼面实心立起来"的实体踏步，而不是 0.12 米厚的悬空板：
		# 悬空板在 Recast 里每列只剩一块薄片，相邻列连不上，腐蚀后整段消失；
		# 实心踏步每列只有一根柱子、相邻列高差 0.276 ≤ agent_max_climb，能连成一条。
		add_box(p, Vector3(x, (y0 + top_y) * 0.5, zc), Vector3(width, top_y - y0, run), mat,
			Vector3.ZERO, body)
	var z_end := z0 + dir * run * float(steps)
	# 坡道取满宽：腐蚀后剩下的导航带只有 1.5-2×0.5=0.5 米，再缩就烘不出多边形了。
	add_ramp(p, Vector3(x, y0, z0), Vector3(x, top_y, z_end), width, 0.12, body)
	return {"body": body, "top_y": top_y, "z_end": z_end}


## 只有网格、无碰撞（窗框、接缝、贴花）。
func add_visual(parent: Node3D, pos: Vector3, size: Vector3, mat: Material, rot: Vector3 = Vector3.ZERO) -> MeshInstance3D:
	var mesh := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = size
	mesh.mesh = bm
	mesh.material_override = mat
	mesh.position = pos
	mesh.rotation = rot
	parent.add_child(mesh)
	return mesh


## 带碰撞的圆柱（油桶、轮胎、灯杆）。
func add_cylinder(parent: Node3D, pos: Vector3, radius: float, height: float, mat: Material, rot: Vector3 = Vector3.ZERO, collide := true) -> Node3D:
	var body: Node3D
	if collide:
		body = StaticBody3D.new()
		body.collision_layer = 1
		body.collision_mask = 0
		var shape := CollisionShape3D.new()
		var cyl := CylinderShape3D.new()
		cyl.radius = radius
		cyl.height = height
		shape.shape = cyl
		body.add_child(shape)
	else:
		body = Node3D.new()
	var mesh := MeshInstance3D.new()
	var cm := CylinderMesh.new()
	cm.top_radius = radius
	cm.bottom_radius = radius
	cm.height = height
	cm.radial_segments = 12
	mesh.mesh = cm
	mesh.material_override = mat
	body.add_child(mesh)
	body.position = pos
	body.rotation = rot
	parent.add_child(body)
	return body


## 贴花：0.02 米厚的深色/锈色薄片（弹孔、焦痕、裂缝）。
## 材质按颜色缓存（见 _patch_mat_cache）：全图上千个弹孔只有几种颜色，每个都 new
## 一份会让合批分组从几十个涨到四百多个（_merge_static_tree 是按材质合批的，
## 等价于 draw call）。
func patch(parent: Node3D, pos: Vector3, size: Vector2, color: Color, rot: Vector3 = Vector3.ZERO) -> void:
	var key := color.to_html()
	var m: StandardMaterial3D = _patch_mat_cache.get(key, null)
	if m == null:
		m = _decal_mat(color)
		_patch_mat_cache[key] = m
	add_visual(parent, pos, Vector3(size.x, size.y, 0.02), m, rot)


# ---------------------------------------------------------------- 材质

## world_uv：贴图按世界坐标铺（三平面世界空间）。地面瓦片用它：纹理跨格连续，
## 不会每 4 米一格把同一幅图案重播一遍——那正是「一格一个色块」的来源。
func mat_simple(color: Color, prefix := "concrete", uv := 0.25, world_uv := false) -> StandardMaterial3D:
	return _material(color, prefix, Vector3.ONE * uv, null, true, null, world_uv)


func mat_metal() -> StandardMaterial3D:
	return _material(Color(0.52, 0.53, 0.55), "metal", Vector3.ONE * 0.3, null, true)


func mat_metal_dark() -> StandardMaterial3D:
	var m := _material(Color(0.2, 0.2, 0.22), "metal", Vector3.ONE * 0.4, null, true)
	m.metallic = 0.55
	return m


func mat_rust() -> StandardMaterial3D:
	return _material(Color(0.42, 0.22, 0.11), "metal", Vector3.ONE * 0.5, null, true)


## 室内灯泡材质：无光照 + 自发光，复用一份，别给上百栋楼各建一个。
func mat_lamp() -> StandardMaterial3D:
	if _lamp_mat != null:
		return _lamp_mat
	_lamp_mat = StandardMaterial3D.new()
	_lamp_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_lamp_mat.albedo_color = Color(1.0, 0.92, 0.76)
	_lamp_mat.emission_enabled = true
	_lamp_mat.emission = Color(1.0, 0.88, 0.66)
	_lamp_mat.emission_energy_multiplier = 1.5
	return _lamp_mat


## 室内顶灯：一栋楼一盏，挂在房间中心。
## 关键取舍：**开阴影**。不开阴影时点光源的球面半径必然大于矩形房间的墙距，
## 光会穿墙打到外面的地块与邻楼——玩家看到的就是「建筑接缝漏光」；
## 而把 range 收进房间又会让墙边死黑。开阴影后 range 可以放到覆盖整个房间，
## 光被墙挡住，两头都满足。OmniLight3D 默认就是双抛物面阴影（2 面，比立方体省 3 倍），
## 加上 30 米距离淡出，同屏实际参与渲染的室内灯只有几盏。
func _add_house_lamps(p: Node3D, ceil_y: float, w: float, d: float) -> void:
	_add_one_lamp(p, Vector3(0, ceil_y - 0.4, 0), Vector2(w, d).length() * 0.5 + 0.5)


## 房灯计数器：用来摊薄投影灯数量（见 _add_one_lamp）。
var _lamp_counter := 0


func _add_one_lamp(p: Node3D, pos: Vector3, lamp_range: float, shadow := true) -> void:
	_lamp_counter += 1
	# 投影灯预算：每盏带影 Omni 每帧要渲染 6 面阴影贴图，一张临城街区实测
	# 122 盏投影 = 732 个 shadow pass，是瓦片地图最大的单项开销。
	# 三盏只留一盏投影，室内仍然有明显光影，成本降到三分之一；
	# 低画质档全关（靠同房间的不投影灯照明）。
	if shadow and (GameState.quality_is_low() or (_lamp_counter % 3) != 0):
		shadow = false
	var lamp := OmniLight3D.new()
	lamp.position = pos
	lamp.light_color = Color(1.0, 0.9, 0.72)
	lamp.light_energy = 2.4
	lamp.omni_range = maxf(2.4, lamp_range)
	lamp.omni_attenuation = 1.0
	lamp.shadow_enabled = shadow
	lamp.distance_fade_enabled = true
	lamp.distance_fade_begin = 30.0
	lamp.distance_fade_length = 20.0
	p.add_child(lamp)
	# 灯泡本体：一眼能看出光是从哪来的，不然室内像凭空发亮。
	add_visual(p, pos + Vector3(0, 0.24, 0), Vector3(0.42, 0.06, 0.42), mat_lamp())


func mat_wood() -> StandardMaterial3D:
	return _material(Color(0.44, 0.34, 0.24), "wood", Vector3.ONE * 0.45, null, true)


func mat_glass() -> StandardMaterial3D:
	var key := "glass"
	if _mat_cache.has(key):
		return _mat_cache[key]
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(0.62, 0.72, 0.76, 0.26)
	m.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	# 玻璃：粗糙度 0.05、微金属反射，才有窗玻璃的"镜面感"；两面都渲染，
	# 背面剔除在薄板上会让从室内看过去的窗变成一个洞。
	m.roughness = 0.05
	m.metallic = 0.25
	m.metallic_specular = 0.7
	m.cull_mode = BaseMaterial3D.CULL_DISABLED
	_mat_cache[key] = m
	return m


## 踢脚线 / 门套：深色木线（粗糙度 0.62），和 0.85 的墙面拉开层次。
## 走 _material 的缓存，全图只有一份。
func mat_skirt() -> StandardMaterial3D:
	return _material(Color(0.27, 0.21, 0.16), "wood", Vector3.ONE * 0.45, null, true)


## 窗台板 / 过梁 / 门槛：浅色水泥（0.85），比墙面色浅一档。
func mat_stone_trim() -> StandardMaterial3D:
	return _material(Color(0.64, 0.62, 0.57), "concrete", Vector3.ONE * 0.6, null, true)


## 雨落管 / 窗框：镀锌铁皮（金属 0.42）。
func mat_metal_trim() -> StandardMaterial3D:
	return _material(Color(0.46, 0.47, 0.49), "metal", Vector3.ONE * 0.35, null, false)


## 粗糙度分层（真实规格）：水泥/抹灰/砖/沥青 0.85、木 0.62、金属 0.42。
## 有 rough 贴图的材质会被贴图再调制一次，这里给基准值。
func _base_roughness(prefix: String) -> float:
	match prefix:
		"metal":
			return 0.42
		"wood":
			return 0.62
		_:
			return 0.85


func mat_corrugated() -> StandardMaterial3D:
	return _material(
		Color(0.5, 0.51, 0.53), "metal", Vector3(3.0, 1.0, 1.0),
		_corrugated_normal(), false)


func mat_brick() -> StandardMaterial3D:
	return _material(
		Color(0.86, 0.8, 0.74), "brick", Vector3.ONE,
		null, false, _brick_albedo())


func _material(color: Color, prefix: String, uv_scale: Vector3, normal_tex: Texture2D,
		triplanar: bool, albedo_override: Texture2D = null, world_uv := false) -> StandardMaterial3D:
	var key := "%s|%s|%s|%s|%s|%s|%s" % [
		color.to_html(), prefix, str(uv_scale), str(normal_tex), str(triplanar),
		str(albedo_override), str(world_uv)]
	if _mat_cache.has(key):
		return _mat_cache[key]
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = _base_roughness(prefix)
	var albedo := albedo_override
	if albedo == null:
		albedo = _tex("res://textures/hq/%s_color.jpg" % prefix)
	if albedo != null:
		m.albedo_texture = albedo
		m.uv1_triplanar = triplanar
		m.uv1_world_triplanar = world_uv
		m.uv1_scale = uv_scale
	var nrm := normal_tex
	if nrm == null and prefix != "brick":
		nrm = _tex("res://textures/hq/%s_normal.jpg" % prefix)
	if nrm != null:
		m.normal_enabled = true
		m.normal_texture = nrm
	if prefix != "brick":
		var rough := _tex("res://textures/hq/%s_rough.jpg" % prefix)
		if rough != null:
			m.roughness_texture = rough
	_mat_cache[key] = m
	return m


func _tex(path: String) -> Texture2D:
	if _tex_cache.has(path):
		return _tex_cache[path]
	var tex: Texture2D = null
	if ResourceLoader.exists(path):
		tex = load(path)
	_tex_cache[path] = tex
	return tex


## 程序化砖纹：深灰底、错缝横竖砖缝、斑驳噪声。
func _brick_albedo() -> ImageTexture:
	if _brick_tex != null:
		return _brick_tex
	var img := Image.create(256, 256, true, Image.FORMAT_RGB8)
	img.fill(Color(0.36, 0.31, 0.27))
	var course := 32
	for y in range(0, 256, course):
		for x in 256:
			img.set_pixel(x, y, Color(0.14, 0.12, 0.11))
		var offset := 0 if (y / course) % 2 == 0 else 32
		for x in range(offset, 256, 64):
			for yy in range(y, mini(y + course, 256)):
				img.set_pixel(x, yy, Color(0.14, 0.12, 0.11))
	# 斑驳：隔块调深，模拟烟熏
	for by in range(0, 256, 64):
		for bx in range(0, 256, 64):
			if ((bx + by) / 64) % 3 == 0:
				for yy in range(by + 2, mini(by + 30, 256)):
					for xx in range(bx + 2, mini(bx + 62, 256)):
						var c := img.get_pixel(xx, yy)
						img.set_pixel(xx, yy, c.darkened(0.25))
	img.generate_mipmaps()
	_brick_tex = ImageTexture.create_from_image(img)
	return _brick_tex


## 程序化瓦楞法线：竖向正弦肋，无额外几何。
func _corrugated_normal() -> ImageTexture:
	if _corrugated_tex != null:
		return _corrugated_tex
	var img := Image.create(128, 128, true, Image.FORMAT_RGB8)
	var rib := 16.0
	for x in 128:
		var nx := sin(float(x) / rib * TAU) * 0.8
		var c := Color(clampf(nx * 0.5 + 0.5, 0.0, 1.0), 0.5, 1.0)
		for y in 128:
			img.set_pixel(x, y, c)
	img.generate_mipmaps()
	_corrugated_tex = ImageTexture.create_from_image(img)
	return _corrugated_tex


## 程序化铁丝网格：透明底 + 灰色斜线。
func _fence_albedo() -> ImageTexture:
	if _fence_tex != null:
		return _fence_tex
	var img := Image.create(128, 128, true, Image.FORMAT_RGBA8)
	img.fill(Color(0, 0, 0, 0))
	for i in 128:
		img.set_pixel(i, i, Color(0.55, 0.55, 0.55, 0.9))
		img.set_pixel(127 - i, i, Color(0.55, 0.55, 0.55, 0.9))
	for y in range(0, 128, 32):
		for x in 128:
			img.set_pixel(x, y, Color(0.6, 0.6, 0.6, 0.95))
	img.generate_mipmaps()
	_fence_tex = ImageTexture.create_from_image(img)
	return _fence_tex


# ---------------------------------------------------------------- 地面

## 地面瓦片的顶面高度（_ground 把瓦片顶面抬到 +0.02，lift 再往上加）。
const GROUND_TOP := 0.02


func _ground(p: Node3D, mat: Material, lift := 0.0, collide := true) -> void:
	# 顶面抬到 +0.02：下方的大地面顶面在 -0.02，避免两层面片共面闪烁。
	var center_y := 0.02 + lift - 0.1
	if collide:
		add_box(p, Vector3(0, center_y, 0), Vector3(TileDefsScript.CELL, 0.2, TileDefsScript.CELL), mat)
	else:
		add_visual(p, Vector3(0, center_y, 0), Vector3(TileDefsScript.CELL, 0.2, TileDefsScript.CELL), mat)
	if lift > 0.0:
		add_box(p, Vector3(0, 0.02 + lift - 0.01, 0), Vector3(TileDefsScript.CELL, 0.02, TileDefsScript.CELL), mat)


## 地面贴花：平铺在地表上的薄片。patch() 生成的是竖直墙面板（厚 0.02 沿 Z），
## 贴地要先绕 X 转 90°，再绕 Y 转 yaw。pos.y 传地表高度，lift 是离地间隙。
func ground_patch(parent: Node3D, pos: Vector3, size: Vector2, color: Color,
		yaw := 0.0, lift := 0.016) -> void:
	patch(parent, Vector3(pos.x, pos.y + lift, pos.z), size, color, Vector3(PI * 0.5, yaw, 0.0))


## 贴花材质：平色、零高光、全粗糙。
##
## 高光必须关掉：贴花是平色片，没有法线贴图打散反光，而地面材质有；
## 逆光掠射角下菲涅尔项会把默认 0.5 高光的平色片整片照亮——
## 实测水泥地上 0.13 的深色水渍反而比 0.36 的地面亮，读成一张浮在地上的纸。
func _decal_mat(color: Color) -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = color
	m.roughness = 1.0
	m.metallic_specular = 0.0
	return m


## 地面圆斑：油渍、水渍、潮湿斑。矩形贴花铺在路面上会读成「木板」，
## 圆斑才像洇开的一片。材质与 patch 共用同一份按颜色缓存的平色材质。
func ground_disc(parent: Node3D, pos: Vector3, radius: float, color: Color, lift := 0.012) -> void:
	var key := color.to_html()
	var m: StandardMaterial3D = _patch_mat_cache.get(key, null)
	if m == null:
		m = _decal_mat(color)
		_patch_mat_cache[key] = m
	add_cylinder(parent, Vector3(pos.x, pos.y + lift, pos.z), radius, 0.012, m,
		Vector3.ZERO, false)


## 逐格亮度抖动：按格位置取哈希，量化成 levels 档。
## 量化是必须的：材质按颜色缓存、合批按材质分组，每格一个新颜色会把合批打散。
func _ground_tint(base: Color, pos: Vector3, salt: int, levels := 4, amount := 0.07) -> Color:
	var h: int = house_variant(pos, salt) % levels
	var k := 1.0 + amount * (float(h) / float(maxi(levels - 1, 1)) * 2.0 - 1.0)
	return Color(clampf(base.r * k, 0.0, 1.0), clampf(base.g * k, 0.0, 1.0),
		clampf(base.b * k, 0.0, 1.0))


## 板缝：把一格切成若干块水泥板/铺砖。纯视觉，不进导航。
func _ground_slab_joints(p: Node3D, top: float, step: float, color: Color) -> void:
	var n := int(round(TileDefsScript.CELL / step))
	for i in range(1, n):
		var o := -TileDefsScript.CELL * 0.5 + step * float(i)
		ground_patch(p, Vector3(o, top, 0.0), Vector2(0.05, TileDefsScript.CELL), color)
		ground_patch(p, Vector3(0.0, top, o), Vector2(TileDefsScript.CELL, 0.05), color)


## 沥青地面：逐格抖动 + 修补块 / 裂缝 / 井盖。
##
## 颜色按「有效反照率」定：材质是 albedo × 贴图，而 hq 的 asphalt_color.jpg 平均只有
## 0.267 —— 原来 albedo 0.17 乘完只剩 0.045，路面在街区里几乎全黑。提到 0.75 之后
## 有效值约 0.20，是能读出细节的深灰。贴花是平色（不乘贴图），所以要按有效值取色：
## 比路面（0.20）深才是裂缝，略浅才是补路块。
##
## 地面不放水渍/油渍圆斑：平色圆斑没有法线和粗糙度贴图，在掠射角下要么翻亮成
## 一张浮着的纸、要么读成一摊脏水，比没有更假。路面变化交给贴图、板缝和裂缝。
func _ground_asphalt(p: Node3D, collide := true) -> void:
	_ground(p, mat_simple(_ground_tint(Color(0.75, 0.75, 0.77), p.position, 3),
		"asphalt", 0.18, true), 0.0, collide)
	var v: int = house_variant(p.position, 11)
	var top := GROUND_TOP
	if v < 40:
		# 修补块：比路面略浅的方块（真实补路就是方的，只差一档，别读成木板）
		ground_patch(p, Vector3(0.5, top, -0.4), Vector2(1.3, 0.9), Color(0.25, 0.25, 0.26))
	elif v < 62:
		# 裂缝：三段折线，越细越像裂缝
		var crack := Color(0.04, 0.04, 0.045)
		ground_patch(p, Vector3(-0.5, top, 0.3), Vector2(1.5, 0.045), crack, 0.6)
		ground_patch(p, Vector3(0.35, top, 0.05), Vector2(1.2, 0.04), crack, -0.35)
		ground_patch(p, Vector3(0.9, top, -0.6), Vector2(1.0, 0.035), crack, 0.9)
	elif v < 78:
		add_cylinder(p, Vector3(0.3, top + 0.012, 0.2), 0.36, 0.02, mat_metal_dark(),
			Vector3.ZERO, false)


## 混凝土地面：2 米水泥板 + 板缝（不放水渍，见 _ground_asphalt 的说明）。
func _ground_concrete(p: Node3D, collide := true) -> void:
	_ground(p, mat_simple(_ground_tint(Color(0.5, 0.49, 0.46), p.position, 5),
		"concrete", 0.25, true), 0.0, collide)
	# 混凝土有效反照率 0.5×0.723≈0.36：板缝取 0.18（贴花不乘贴图）。
	_ground_slab_joints(p, GROUND_TOP, 2.0, Color(0.18, 0.18, 0.17))


## 人行道：抬高 0.12，1 米铺砖 + 砖缝（不放水渍，见 _ground_asphalt 的说明）。
func _ground_sidewalk(p: Node3D, collide := true) -> void:
	_ground(p, mat_simple(_ground_tint(Color(0.58, 0.57, 0.53), p.position, 7),
		"concrete", 0.6, true), 0.12, collide)
	var top := GROUND_TOP + 0.12
	# 人行道有效反照率 0.58×0.723≈0.42：砖缝 0.22。
	_ground_slab_joints(p, top, 1.0, Color(0.22, 0.22, 0.21))


## 泥土地面：逐格抖动 + 碎石（不放潮湿深色斑，见 _ground_asphalt 的说明）。
func _ground_dirt(p: Node3D, collide := true) -> void:
	_ground(p, mat_simple(_ground_tint(Color(0.34, 0.29, 0.22), p.position, 9),
		"concrete", 0.4, true), 0.0, collide)
	var v: int = house_variant(p.position, 13)
	if v < 40:
		var m := mat_simple(Color(0.42, 0.4, 0.36), "concrete", 0.5)
		for i in 3:
			var s := 0.12 + 0.06 * float((v + i) % 3)
			add_visual(p, Vector3(-1.2 + float((v + i * 3) % 7) * 0.4, GROUND_TOP + s * 0.3,
				-1.3 + float((v + i * 5) % 7) * 0.4), Vector3(s * 1.4, s, s), m,
				Vector3(0.0, float(i) * 0.7, 0.0))
	elif v < 70:
		# 碎石堆：替代原来的潮湿深色斑
		var m2 := mat_simple(Color(0.38, 0.34, 0.28), "concrete", 0.5)
		for i in 2:
			var s2 := 0.13 + 0.05 * float((v + i * 2) % 3)
			add_visual(p, Vector3(0.3 + float((v + i * 5) % 5) * 0.35, GROUND_TOP + s2 * 0.3,
				-0.2 - float((v + i * 3) % 5) * 0.35), Vector3(s2 * 1.3, s2, s2), m2,
				Vector3(0.0, float(i) * 0.9, 0.0))


func _ground_rubble(p: Node3D, collide := true) -> void:
	_ground(p, mat_simple(_ground_tint(Color(0.3, 0.29, 0.27), p.position, 21),
		"concrete", 0.35, true), 0.0, collide)
	var mat := mat_simple(Color(0.34, 0.33, 0.3), "concrete", 0.5)
	var spots := [Vector3(-1.2, 0.12, -0.9), Vector3(0.8, 0.08, 0.4), Vector3(1.3, 0.1, -1.2), Vector3(-0.4, 0.06, 1.3)]
	for i in spots.size():
		var s := 0.35 + 0.18 * float(i % 3)
		add_box(p, spots[i], Vector3(s, s * 0.7, s), mat)


## 裂开路面：裂缝原来直接用 patch() 贴，而 patch 生成的是竖直墙面板——
## 于是 0.16 米高的竖片插在路面上，看着像横在地上的木棍。改成平铺贴花。
func _ground_cracked(p: Node3D, collide := true) -> void:
	_ground(p, mat_simple(_ground_tint(Color(0.67, 0.67, 0.69), p.position, 23),
		"asphalt", 0.2, true), 0.0, collide)
	var crack := Color(0.04, 0.04, 0.045)
	ground_patch(p, Vector3(-0.6, GROUND_TOP, 0.2), Vector2(1.9, 0.05), crack, 0.5)
	ground_patch(p, Vector3(0.5, GROUND_TOP, -0.1), Vector2(1.4, 0.045), crack, -0.2)
	ground_patch(p, Vector3(0.9, GROUND_TOP, -0.8), Vector2(1.6, 0.045), crack, -0.6)
	var v: int = house_variant(p.position, 29)
	if v < 50:
		ground_patch(p, Vector3(0.2, GROUND_TOP, 0.9), Vector2(1.5, 0.04), crack, 1.3)


# ---------------------------------------------------------------- 墙体

## 0.5 米矮墙：站姿可越过，蹲下是低掩体。
func _wall_low(p: Node3D) -> void:
	var m := mat_simple(Color(0.55, 0.53, 0.48), "concrete")
	add_box(p, Vector3(0, 0.25, 0), Vector3(TileDefsScript.CELL, 0.5, 0.5), m)
	var cap := mat_simple(Color(0.6, 0.58, 0.53), "concrete")
	add_visual(p, Vector3(0, 0.52, 0), Vector3(TileDefsScript.CELL, 0.06, 0.58), cap)
	patch(p, Vector3(0.8, 0.28, 0.26), Vector2(0.9, 0.3), Color(0.06, 0.05, 0.045))
	patch(p, Vector3(-1.1, 0.3, 0.26), Vector2(0.6, 0.2), Color(0.3, 0.17, 0.08))
	# 散落碎块
	add_box(p, Vector3(1.5, 0.1, 0.9), Vector3(0.3, 0.2, 0.26), m)


## 1.2 米半高墙：蹲下完全遮挡，站姿露出上半身。
func _wall_half(p: Node3D) -> void:
	var m := mat_simple(Color(0.5, 0.48, 0.44), "concrete")
	add_box(p, Vector3(0, 0.6, 0), Vector3(TileDefsScript.CELL, 1.2, 0.3), m)
	add_visual(p, Vector3(0, 1.23, 0), Vector3(TileDefsScript.CELL, 0.08, 0.42),
		mat_simple(Color(0.58, 0.57, 0.53), "concrete"))
	patch(p, Vector3(-0.9, 0.7, 0.16), Vector2(0.8, 0.5), Color(0.06, 0.05, 0.045))
	patch(p, Vector3(1.2, 0.4, 0.16), Vector2(0.5, 0.6), Color(0.32, 0.18, 0.08))


## 0.2 米路缘/矮台：可直接登步，用于划分车道与人行道。
func _wall_curb(p: Node3D) -> void:
	var m := mat_simple(Color(0.6, 0.59, 0.55), "concrete", 0.6)
	add_box(p, Vector3(0, 0.1, 0), Vector3(TileDefsScript.CELL, 0.2, 0.6), m)
	patch(p, Vector3(0.6, 0.2, 0.31), Vector2(1.4, 0.03), Color(0.12, 0.11, 0.1))


## 瓦楞铁皮半高墙：1.2 米，带立柱和压顶。
func _wall_corrugated_half(p: Node3D) -> void:
	var m := mat_corrugated()
	add_box(p, Vector3(0, 0.6, 0), Vector3(TileDefsScript.CELL, 1.2, 0.18), m)
	var post := mat_metal_dark()
	for x in [-2.0, 2.0]:
		add_box(p, Vector3(x, 0.6, 0), Vector3(0.12, 1.2, 0.28), post)
	add_box(p, Vector3(0, 1.2, 0), Vector3(TileDefsScript.CELL, 0.1, 0.28), post)
	patch(p, Vector3(-0.5, 0.7, 0.1), Vector2(0.8, 0.6), Color(0.32, 0.17, 0.08))


## 砖砌矮墙：0.5 米，顶缘有一段加高。
func _wall_brick_low(p: Node3D) -> void:
	var m := mat_brick()
	add_box(p, Vector3(0, 0.25, 0), Vector3(TileDefsScript.CELL, 0.5, 0.5), m)
	add_box(p, Vector3(1.5, 0.58, 0), Vector3(0.8, 0.16, 0.5), m)
	patch(p, Vector3(-0.9, 0.3, 0.26), Vector2(0.7, 0.3), Color(0.06, 0.05, 0.045))


## 独立墙垛/立柱：0.6 米见方、一层高（3.0 米）带压顶。
func _wall_pier(p: Node3D) -> void:
	var m := mat_simple(Color(0.5, 0.48, 0.44), "concrete")
	add_box(p, Vector3(0, FLOOR_H * 0.5, 0), Vector3(0.6, FLOOR_H, 0.6), m)
	add_visual(p, Vector3(0, FLOOR_H + 0.04, 0), Vector3(0.72, 0.1, 0.72), mat_stone_trim())
	add_visual(p, Vector3(0, SKIRT_H * 0.5, 0), Vector3(0.64, SKIRT_H, 0.64), mat_stone_trim())
	patch(p, Vector3(0.31, 1.4, 0), Vector2(0.3, 1.0), Color(0.07, 0.06, 0.05))


## 铁栅门：可视栅条 + 整面薄板碰撞，挡人但挡不住子弹。
func _wall_gate(p: Node3D) -> void:
	var fm := mat_metal_dark()
	for x in [-2.0, 2.0]:
		add_box(p, Vector3(x, 1.2, 0), Vector3(0.12, 2.4, 0.14), fm)
	for i in 5:
		add_visual(p, Vector3(0, 0.35 + float(i) * 0.5, 0), Vector3(3.9, 0.06, 0.06), fm)
	for i in 8:
		add_visual(p, Vector3(-1.75 + float(i) * 0.5, 1.2, 0), Vector3(0.05, 2.4, 0.05), fm)
	# 碰撞薄板：挡人；射线仍能穿过栅条间隙（薄板很薄，视觉上可接受）。
	add_box(p, Vector3(0, 1.2, 0), Vector3(3.9, 2.4, 0.08), fm)


func _wall_brick(p: Node3D) -> void:
	var m := mat_brick()
	var h := FLOOR_H
	# 三段不同高度，顶缘参差
	add_box(p, Vector3(0, h * 0.35, 0), Vector3(TileDefsScript.CELL, h * 0.7, WALL_T), m)
	add_box(p, Vector3(-0.9, h * 0.82, 0), Vector3(2.2, h * 0.36, WALL_T), m)
	add_box(p, Vector3(1.2, h * 0.74, 0), Vector3(1.6, h * 0.22, WALL_T), m)
	# 踢脚 / 勒脚：0.12 高一圈深色水泥，墙脚不再直接插进地面
	add_visual(p, Vector3(0, SKIRT_H * 0.5, 0),
		Vector3(TileDefsScript.CELL, SKIRT_H, WALL_T + 0.04), mat_stone_trim())
	# 弹孔与烟熏
	patch(p, Vector3(0.55, 1.7, WALL_T * 0.5 + 0.012), Vector2(0.42, 0.42), Color(0.04, 0.035, 0.03))
	patch(p, Vector3(-1.3, 2.2, WALL_T * 0.5 + 0.012), Vector2(1.1, 1.5), Color(0.06, 0.05, 0.045))


func _wall_corrugated(p: Node3D) -> void:
	var m := mat_corrugated()
	var h := FLOOR_H
	add_box(p, Vector3(0, h * 0.5, 0), Vector3(TileDefsScript.CELL, h, 0.18), m)
	var post := mat_metal_dark()
	for x in [-2.0, 2.0]:
		add_box(p, Vector3(x, h * 0.5, 0), Vector3(0.14, h, 0.3), post)
	add_box(p, Vector3(0, h - 0.08, 0), Vector3(TileDefsScript.CELL, 0.16, 0.3), post)
	add_box(p, Vector3(0, 0.16, 0), Vector3(TileDefsScript.CELL, 0.28, 0.24), mat_rust())
	# 檐口压顶（挑出 0.15）：铁皮墙也要有收头
	add_visual(p, Vector3(0, h + 0.03, 0),
		Vector3(TileDefsScript.CELL + 0.1, 0.06, 0.44), post)
	patch(p, Vector3(-0.7, 2.1, 0.1), Vector2(0.7, 1.2), Color(0.32, 0.17, 0.08))
	patch(p, Vector3(1.1, 1.2, 0.1), Vector2(0.45, 0.45), Color(0.04, 0.035, 0.03))


func _wall_concrete(p: Node3D) -> void:
	var m := mat_simple(Color(0.52, 0.51, 0.47), "concrete")
	var h := FLOOR_H
	add_box(p, Vector3(0, h * 0.5, 0), Vector3(TileDefsScript.CELL, h, WALL_T), m)
	# 水平接缝
	var seam := _seam_material()
	add_visual(p, Vector3(0, 1.6, WALL_T * 0.5), Vector3(TileDefsScript.CELL, 0.03, 0.02), seam)
	add_visual(p, Vector3(0, 2.9, WALL_T * 0.5), Vector3(TileDefsScript.CELL, 0.03, 0.02), seam)
	# 踢脚 / 勒脚
	add_visual(p, Vector3(0, SKIRT_H * 0.5, 0),
		Vector3(TileDefsScript.CELL, SKIRT_H, WALL_T + 0.04), mat_stone_trim())
	# 压顶（挑出 0.15，0.08 厚）
	add_visual(p, Vector3(0, h - 0.04, 0),
		Vector3(TileDefsScript.CELL + 0.3, 0.08, WALL_T + 0.3), mat_stone_trim())
	patch(p, Vector3(-1.2, 1.0, WALL_T * 0.5 + 0.02), Vector2(1.0, 1.6), Color(0.07, 0.06, 0.05))
	patch(p, Vector3(0.9, 2.5, WALL_T * 0.5 + 0.02), Vector2(0.6, 0.8), Color(0.08, 0.07, 0.06))


## 墙面接缝 / 压条用的深色材质，全图共用一份（别再每次 new）。
func _seam_material() -> StandardMaterial3D:
	if _seam_mat == null:
		_seam_mat = StandardMaterial3D.new()
		_seam_mat.albedo_color = Color(0.28, 0.27, 0.25)
		_seam_mat.roughness = 0.9
	return _seam_mat


## 门洞墙：1.2×2.05 的真门洞（真实门洞尺寸），补门套、门槛和过梁。
func _wall_door(p: Node3D) -> void:
	var m := mat_simple(Color(0.5, 0.48, 0.44), "concrete")
	var case_m := mat_skirt()
	var h := FLOOR_H
	var door_w := DOOR_W
	var door_h := DOOR_H
	var side := (TileDefsScript.CELL - door_w) * 0.5
	var off := (door_w + side) * 0.5
	add_box(p, Vector3(-off, h * 0.5, 0), Vector3(side, h, WALL_T), m)
	add_box(p, Vector3(off, h * 0.5, 0), Vector3(side, h, WALL_T), m)
	add_box(p, Vector3(0, door_h + (h - door_h) * 0.5, 0), Vector3(door_w, h - door_h, WALL_T), m)
	# 过梁：门顶以上 0.12 高的梁，两端各搭 0.15
	add_visual(p, Vector3(0, door_h + 0.06, 0), Vector3(door_w + 0.3, 0.12, WALL_T + 0.02),
		mat_stone_trim())
	# 门套：贴在洞口两侧与顶部（不占净宽）
	add_visual(p, Vector3(-door_w * 0.5 - 0.035, door_h * 0.5, 0),
		Vector3(0.07, door_h, WALL_T + 0.04), case_m)
	add_visual(p, Vector3(door_w * 0.5 + 0.035, door_h * 0.5, 0),
		Vector3(0.07, door_h, WALL_T + 0.04), case_m)
	add_visual(p, Vector3(0, door_h + 0.035, 0), Vector3(door_w + 0.14, 0.07, WALL_T + 0.04), case_m)
	# 门槛：0.02 高压条
	add_visual(p, Vector3(0, 0.01, 0), Vector3(door_w, 0.02, WALL_T + 0.02), mat_stone_trim())
	# 两侧墙脚踢脚线
	for sx in [-1.0, 1.0]:
		var seg := side
		add_visual(p, Vector3(sx * (door_w * 0.5 + seg * 0.5), SKIRT_H * 0.5, 0),
			Vector3(seg, SKIRT_H, WALL_T + 0.04), mat_stone_trim())
	patch(p, Vector3(off + 0.3, 1.1, WALL_T * 0.5 + 0.012), Vector2(0.5, 0.9), Color(0.06, 0.05, 0.045))


## 窗玻璃：可击碎的 BreakableGlass 薄板 + 一扇 0.5 米宽可开窗扇（绕竖轴缓开）。
## local_center 是整樘窗玻璃的中心（p 的局部坐标），width 沿墙长方向、height 竖直。
## 窗框 / 窗台板 / 过梁仍由调用方生成，这里只管玻璃本身。
## 玻璃默认半透明（BreakableGlass 的共享材质），任何一发子弹命中就碎；
## 窗扇在玩家 3 米内且正面朝向时自动缓开，走开自动关上。
func _window_glass(p: Node3D, local_center: Vector3, width: float, height: float,
		along_x: bool) -> void:
	if width < 0.2 or height < 0.2:
		return
	var depth := 0.012
	# BreakableGlass.spawn 的 rotation_y 是相对 parent 的局部角：墙沿 X 时玻璃 X 轴
	# 本来就是墙长方向，转 0；墙沿 Z 时把玻璃转 -90°，X 轴才对上墙长。
	var rot := 0.0 if along_x else -PI * 0.5
	# 窗扇宽 0.5 米（proc-fix 规格）。窗洞太窄（<0.55 米）就只做固定扇，别硬塞。
	var sash_w := minf(0.5, width * 0.45) if width >= 0.55 else 0.0
	var fixed_w := width - sash_w
	if fixed_w > 0.05:
		var off := -width * 0.5 + fixed_w * 0.5
		var lp := local_center + (Vector3(off, 0.0, 0.0) if along_x else Vector3(0.0, 0.0, off))
		_spawn_glass(p, p.to_global(lp), rot, Vector3(fixed_w, height, depth))
	if sash_w <= 0.05:
		return
	_ensure_opener(p)
	var sash := WindowSash.new()
	sash.name = "WindowSash"
	p.add_child(sash)
	# 铰链落在中竖梃上：固定扇占 -X 半，窗扇从 0 往 +X 开。
	var hinge := local_center + (Vector3(-width * 0.5 + fixed_w, 0.0, 0.0) if along_x
		else Vector3(0.0, 0.0, -width * 0.5 + fixed_w))
	sash.position = hinge
	sash.base_yaw = rot
	sash.rotation.y = rot
	_spawn_glass(sash, sash.to_global(Vector3(sash_w * 0.5, 0.0, 0.0)), 0.0,
		Vector3(sash_w, height, depth))


## 一块可击碎玻璃。parent 可以是墙的 pivot，也可以是窗扇节点。
##
## 两处细节：
##   ① 碰撞层取 4：子弹射线是 mask 1|4，打得到；玩家贴墙的探墙射线是 mask 1，
##      不会把完好玻璃误判成一堵墙（否则站在窗边开不了枪，也打不碎玻璃）。
##      玩家/敌人的碰撞 mask 里都有 4，所以玻璃完好时照样挡人，碎了才通。
##   ② 关卡最后会调 _merge_static_tree 按材质合批：它会收走 material_override 不为空的
##      单面 mesh，玻璃被合走就再也隐藏不掉。把材质挂到 BoxMesh 上、清空
##      material_override，合批循环就会跳过玻璃，碎后仍能单独隐藏。
func _spawn_glass(parent: Node3D, global_pos: Vector3, rot_y: float, size: Vector3) -> Node3D:
	if parent == null or not parent.is_inside_tree():
		return null
	var glass = BreakableGlassScript.spawn(parent, global_pos, rot_y, size, 1.0)
	if glass == null:
		return null
	glass.collision_layer = 4
	for c in glass.get_children():
		if c is MeshInstance3D:
			var mi: MeshInstance3D = c
			var pm := mi.mesh as PrimitiveMesh
			if pm != null:
				pm.material = BreakableGlassScript.glass_material()
			mi.material_override = null
	return glass


## 整关只挂一个开窗调度节点；挂在关卡根节点上并用 meta 去重。
func _ensure_opener(p: Node3D) -> void:
	var root := p.get_parent()
	if root == null or not root.is_inside_tree():
		return
	if root.has_meta("window_opener"):
		return
	var opener := WindowOpener.new()
	root.add_child(opener)
	root.set_meta("window_opener", true)


## 窗洞墙：1.2×1.5 的真窗（窗台 0.9、窗顶 2.4、过梁 0.35），补窗台板、过梁、窗框、玻璃。
## 窗框是纯视觉件；玻璃是可击碎的 BreakableGlass（默认半透明，命中即碎），
## 碎掉之后窗洞就整扇通开，可以射击、可以翻越。
func _wall_window(p: Node3D) -> void:
	var m := mat_simple(Color(0.5, 0.49, 0.45), "concrete")
	var frame_m := mat_metal_trim()
	var h := FLOOR_H
	var win_w := WIN_W
	var sill := SILL_H
	var win_h := WIN_H
	var side := (TileDefsScript.CELL - win_w) * 0.5
	var off := (win_w + side) * 0.5
	add_box(p, Vector3(0, sill * 0.5, 0), Vector3(TileDefsScript.CELL, sill, WALL_T), m)
	add_box(p, Vector3(0, sill + win_h + (h - sill - win_h) * 0.5, 0),
		Vector3(TileDefsScript.CELL, h - sill - win_h, WALL_T), m)
	add_box(p, Vector3(-off, sill + win_h * 0.5, 0), Vector3(side, win_h, WALL_T), m)
	add_box(p, Vector3(off, sill + win_h * 0.5, 0), Vector3(side, win_h, WALL_T), m)
	# 窗台板（挑出 0.05）、过梁（窗顶以上 0.12，两端各搭 0.15）
	add_visual(p, Vector3(0, sill + 0.03, 0), Vector3(win_w + 0.1, 0.06, WALL_T + 0.1),
		mat_stone_trim())
	add_visual(p, Vector3(0, sill + win_h + 0.06, 0), Vector3(win_w + 0.3, 0.12, WALL_T + 0.02),
		mat_stone_trim())
	# 窗框 + 中竖梃（金属 0.42）+ 玻璃（0.05）
	var fr := 0.05
	add_visual(p, Vector3(-win_w * 0.5 + fr * 0.5, sill + win_h * 0.5, 0),
		Vector3(fr, win_h, WALL_T * 0.8), frame_m)
	add_visual(p, Vector3(win_w * 0.5 - fr * 0.5, sill + win_h * 0.5, 0),
		Vector3(fr, win_h, WALL_T * 0.8), frame_m)
	add_visual(p, Vector3(0, sill + fr * 0.5, 0), Vector3(win_w, fr, WALL_T * 0.8), frame_m)
	add_visual(p, Vector3(0, sill + win_h - fr * 0.5, 0), Vector3(win_w, fr, WALL_T * 0.8), frame_m)
	add_visual(p, Vector3(0, sill + win_h * 0.5, 0), Vector3(0.045, win_h, WALL_T * 0.5), frame_m)
	# 玻璃：可击碎 + 可开窗扇（原来是一块无碰撞的纯视觉薄板，打不碎也开不了）。
	_window_glass(p, Vector3(0, sill + win_h * 0.5, 0), win_w - 0.09, win_h - 0.09, true)
	# 墙脚踢脚线
	add_visual(p, Vector3(0, SKIRT_H * 0.5, 0),
		Vector3(TileDefsScript.CELL, SKIRT_H, WALL_T + 0.04), mat_stone_trim())


func _wall_broken(p: Node3D) -> void:
	var m := mat_brick()
	var h := FLOOR_H
	add_box(p, Vector3(0, 0.65, 0), Vector3(TileDefsScript.CELL, 1.3, WALL_T), m)
	add_box(p, Vector3(-1.76, h * 0.5, 0), Vector3(0.5, h, WALL_T), m)
	add_box(p, Vector3(1.76, h * 0.5, 0), Vector3(0.5, h, WALL_T), m)
	add_box(p, Vector3(0.3, h - 0.15, 0), Vector3(1.0, 0.5, WALL_T), m)
	# 散落碎砖
	var rubble := mat_brick()
	var spots := [Vector3(-0.8, 0.12, 0.5), Vector3(0.2, 0.1, -0.4), Vector3(1.0, 0.13, 0.6)]
	for s in spots:
		add_box(p, s, Vector3(0.34, 0.24, 0.3), rubble)


func _wall_corner(p: Node3D) -> void:
	var m := mat_simple(Color(0.5, 0.48, 0.44), "concrete")
	var h := FLOOR_H
	add_box(p, Vector3(0, h * 0.5, -1.88), Vector3(TileDefsScript.CELL, h, WALL_T), m)
	add_box(p, Vector3(-1.88, h * 0.5, 0.94), Vector3(WALL_T, h, 2.0), m)
	patch(p, Vector3(0.8, 1.8, -1.68), Vector2(0.8, 1.0), Color(0.07, 0.06, 0.05))


func _wall_fence(p: Node3D) -> void:
	var fm := mat_metal_dark()
	var h := 2.3
	add_box(p, Vector3(-2.0, h * 0.5, 0), Vector3(0.08, h, 0.08), fm)
	add_box(p, Vector3(2.0, h * 0.5, 0), Vector3(0.08, h, 0.08), fm)
	var mesh := StandardMaterial3D.new()
	mesh.albedo_texture = _fence_albedo()
	mesh.albedo_color = Color(0.7, 0.7, 0.7)
	mesh.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mesh.uv1_scale = Vector3(4.0, 2.0, 1.0)
	mesh.cull_mode = BaseMaterial3D.CULL_DISABLED
	var panel := add_visual(p, Vector3(0, h * 0.5, 0), Vector3(3.9, h, 0.04), mesh)
	panel.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	# 碰撞用薄板，挡人但视觉效果是网
	add_box(p, Vector3(0, h * 0.5, 0), Vector3(3.9, h, 0.05), fm)
	# 顶部带刺铁丝
	add_visual(p, Vector3(0, h + 0.08, 0), Vector3(3.9, 0.04, 0.04), fm)


# ---------------------------------------------------------------- 房屋

## 通用墙段：mode = solid / door / window / shop（店面：中间门洞 + 两侧橱窗）。
## door_w 是门洞净宽（结构洞口）；door_off 让门可以偏开墙中心；
## sill / win_w / win_h 控制窗台高度与洞口尺寸；into 把这一面墙的碰撞全合到一个 StaticBody3D。
##
## 真实构造分层：墙身走 add_box（有碰撞、进导航烘焙），其余都是 add_visual：
##   踢脚线 0.12（木）、窗台板（挑出 0.05）、过梁（两端各搭 0.15）、门套（木）、
##   窗框（金属 0.42）+ 可击碎玻璃（BreakableGlass，默认半透明；碎后窗洞通开）。
## 装饰件刻意压在墙厚以内或两侧各挑 0.02：不加碰撞，就不会把门洞净宽压到 0.9 以下。
func wall_run(p: Node3D, center: Vector3, length: float, height: float, along_x: bool,
		mat: Material, mode := "solid", door_w := DOOR_W, door_off := 0.0,
		sill := SILL_H, win_w := WIN_W, win_h := WIN_H, into: StaticBody3D = null,
		fx: Dictionary = {}) -> void:
	var t := WALL_T
	var frame_m := mat_metal_trim()
	var case_m := mat_skirt()
	var trim_m := mat_stone_trim()
	# 尺寸小于 0.05 的盒子直接不做：矮墙（不足 2.3 米）配门、或窗高超过墙高时，
	# 原来的算法会算出负尺寸，BoxShape3D 报错后引擎留下一个 1×1×1 默认方块堵在门洞上。
	var put := func(along: float, y: float, w: float, h: float) -> void:
		if w < 0.05 or h < 0.05:
			return
		if along_x:
			add_box(p, center + Vector3(along, y, 0.0), Vector3(w, h, t), mat, Vector3.ZERO, into)
		else:
			add_box(p, center + Vector3(0.0, y, along), Vector3(t, h, w), mat, Vector3.ZERO, into)
	# 装饰件：along 沿墙方向，d 是垂直墙面的厚度（可以比墙厚，用来做挑边）。
	var decor := func(along: float, y: float, w: float, h: float, d: float,
			dm: Material) -> MeshInstance3D:
		if w < 0.02 or h < 0.02:
			return null
		if along_x:
			return add_visual(p, center + Vector3(along, y, 0.0), Vector3(w, h, d), dm)
		return add_visual(p, center + Vector3(0.0, y, along), Vector3(d, h, w), dm)
	# 踢脚线：整段墙绕一圈（两面各鼓出 0.02），纯视觉。
	var skirting := func(a: float, b: float) -> void:
		if b - a < 0.1:
			return
		decor.call((a + b) * 0.5, SKIRT_H * 0.5, b - a, SKIRT_H, t + 0.04, case_m)
	# 在 [a,b] 这段墙上开一个窗洞（下墙裙 + 上墙 + 两侧短墙 + 窗台板/过梁/窗框/玻璃）。
	var open_window := func(a: float, b: float, sill_l: float, win_h_l: float, window_index: int) -> void:
		var span := b - a
		if span < 0.3:
			put.call((a + b) * 0.5, height * 0.5, span, height)
			return
		var want_w := win_w if win_w > 0.0 else WIN_W
		if mode == "shop":
			# 店面模块最小需要 1.5 米宽的洞；旧逻辑沿用 1.2 米住宅窗宽， shop_front 永远走不到。
			want_w = maxf(want_w, SHOP_WIN_W)
		var ww: float = minf(want_w, maxf(span - 0.24, 0.3))
		var wh := clampf(win_h_l, 0.2, maxf(height - sill_l - 0.05, 0.2))
		var mid := (a + b) * 0.5
		var left_w := mid - ww * 0.5 - a
		var right_w := b - (mid + ww * 0.5)
		put.call(a + left_w * 0.5, height * 0.5, left_w, height)
		put.call(b - right_w * 0.5, height * 0.5, right_w, height)
		# 窗下墙裙（窗台高度可以相对本层楼面下移：店面橱窗就靠这个）
		put.call(mid, sill_l * 0.5, ww, sill_l)
		put.call(mid, sill_l + wh + (height - sill_l - wh) * 0.5, ww, height - sill_l - wh)
		# 窗台板：挑出墙面 0.05，两端各压进墙 0.05
		decor.call(mid, sill_l + 0.03, ww + 0.1, 0.06, t + 0.1, trim_m)
		# 过梁：窗顶以上 0.12 高的梁，两端各搭 0.15；配上 0.35 的过梁区读作"窗上是梁"
		decor.call(mid, sill_l + wh + 0.06, ww + 0.3, 0.12, t + 0.02, trim_m)
		# 窗框：细框（0.05）+ 中竖梃，金属 0.42
		var fr := 0.05
		decor.call(mid - ww * 0.5 + fr * 0.5, sill_l + wh * 0.5, fr, wh, t * 0.8, frame_m)
		decor.call(mid + ww * 0.5 - fr * 0.5, sill_l + wh * 0.5, fr, wh, t * 0.8, frame_m)
		decor.call(mid, sill_l + fr * 0.5, ww, fr, t * 0.8, frame_m)
		decor.call(mid, sill_l + wh - fr * 0.5, ww, fr, t * 0.8, frame_m)
		decor.call(mid, sill_l + wh * 0.5, 0.045, wh, t * 0.5, frame_m)
		# 玻璃：换成可击碎的 BreakableGlass（默认半透明 + 一扇 0.5 米可开窗扇）。
		# 窗洞照旧可以射击、可以翻越——玻璃碎了就整扇通开。
		var pane_center: Vector3 = center + (Vector3(mid, sill_l + wh * 0.5, 0.0) if along_x
			else Vector3(0.0, sill_l + wh * 0.5, mid))
		_window_glass(p, pane_center, ww - 0.09, wh - 0.09, along_x)
		_facade_window(p, center, along_x, mid, sill_l, wh, ww, fx, window_index)
	if mode == "solid":
		put.call(0.0, height * 0.5, length, height)
		skirting.call(-length * 0.5, length * 0.5)
		return
	if mode == "window":
		open_window.call(-length * 0.5, length * 0.5, sill, win_h, 0)
		skirting.call(-length * 0.5, length * 0.5)
		return
	# 门（以及带橱窗的店面）：两侧墙 + 门洞过梁 + 门套 + 门槛
	var dw := minf(door_w, maxf(length - 0.2, 0.3))
	var dh := minf(DOOR_H, maxf(height - 0.1, 0.2))
	var lo := -length * 0.5
	var hi := length * 0.5
	var d0 := clampf(door_off - dw * 0.5, lo, hi)
	var d1 := clampf(door_off + dw * 0.5, lo, hi)
	# 同一面店墙可能有两个橱窗，按真正开窗的顺序编号，不把门段算进去。
	var wi := 0
	for seg: Array in [[lo, d0], [d1, hi]]:
		var a := float(seg[0])
		var b := float(seg[1])
		var ws := b - a
		if ws < 0.05:
			continue
		if mode == "shop" and ws > 0.8:
			# 垛 + 橱窗 + 垛：橱窗台面只 0.4 米高，人能直接翻进去架枪
			var pier := 0.35
			put.call(a + pier * 0.5, height * 0.5, pier, height)
			put.call(b - pier * 0.5, height * 0.5, pier, height)
			open_window.call(a + pier, b - pier, 0.4, minf(1.7, height - 0.6), wi)
			wi += 1
		else:
			put.call((a + b) * 0.5, height * 0.5, ws, height)
		skirting.call(a, b)
	put.call((d0 + d1) * 0.5, dh + (height - dh) * 0.5, d1 - d0, maxf(height - dh, 0.0))
	# 门套：贴在洞口两侧与顶部的墙面上（不占洞口净宽），木线 0.07 宽
	var case_w := 0.07
	decor.call(d0 - case_w * 0.5, dh * 0.5, case_w, dh, t + 0.04, case_m)
	decor.call(d1 + case_w * 0.5, dh * 0.5, case_w, dh, t + 0.04, case_m)
	decor.call((d0 + d1) * 0.5, dh + case_w * 0.5, d1 - d0 + case_w * 2.0, case_w, t + 0.04, case_m)
	# 门槛：0.02 高的压条，纯视觉
	decor.call((d0 + d1) * 0.5, 0.01, d1 - d0, 0.02, t + 0.02, trim_m)
	_facade_door(p, center, along_x, (d0 + d1) * 0.5, fx)


## 房屋外墙色板：按所在格子派生，同一栋楼各面同色，相邻楼能看出差别。
## 想加色就往表里追加，材质缓存按颜色串复用，不会多建材质。
const HOUSE_WALL_COLORS := [
	Color(0.52, 0.50, 0.46),  # 水泥灰
	Color(0.59, 0.53, 0.42),  # 土黄
	Color(0.55, 0.45, 0.41),  # 砖红
	Color(0.45, 0.48, 0.49),  # 冷灰
	Color(0.61, 0.58, 0.52),  # 米白
	Color(0.48, 0.45, 0.41),  # 深土
]


## 按世界坐标（4 米一格）挑一个外墙色。用 pivot 位置而不是随机数，
## 保证同一栋楼的墙/地坪/顶板拿同一个颜色，重跑一遍结果也一样。
func house_wall_color(pos: Vector3) -> Color:
	var gx := int(round(pos.x / 4.0))
	var gz := int(round(pos.z / 4.0))
	var h: int = absi((gx * 73856093) ^ (gz * 19349663))
	return HOUSE_WALL_COLORS[h % HOUSE_WALL_COLORS.size()]


## 房屋变体种子（0–99）：按格坐标 + 盐值派生，决定屋顶附件/破损/外墙补丁。
## 用坐标而不是随机数，同一栋楼每次生成一致，重跑地图不会变样。
func house_variant(pos: Vector3, salt: int) -> int:
	var gx := int(round(pos.x / 4.0))
	var gz := int(round(pos.z / 4.0))
	var h: int = absi((gx * 2654435761) ^ (gz * 40503) ^ (salt * 977))
	return h % 100


## 盖一层或多层外墙 + 地坪 + 屋面（不含楼板，楼板由调用方摆）。
## door_sides / window_sides 是面号：0 北(-Z) 1 南(+Z) 2 西(-X) 3 东(+X)，
## 可以给多面（穿堂、双入口）。bases 是各层楼面高度，逐层开门窗：
## 原来一栋楼只开 1.0~2.2 米那一条窗带，两层楼以上的 2F/3F 全是实心墙。
## door_offs 按面号给门洞偏移（米，沿该面墙方向的本地坐标，正值 = +X 或 +Z）：
## 门洞偏开墙中心用，默认全部居中。house_2story 的南门就要靠它让开自家楼梯。
func _house_shell(p: Node3D, w: float, d: float, h: float, door_sides: Array, window_sides: Array,
		floors := 1, bases: Array = [], front_mode := "door", door_clear := DOOR_W,
		door_offs: Dictionary = {}) -> void:
	var wall_color := house_wall_color(p.position)
	var m := mat_simple(wall_color, "concrete")
	# 墙中心线退半个外墙厚：buildings 里的 size 仍是"外墙外皮"，重叠检测与 AI 判定不变语义。
	var hw := w * 0.5 - WALL_T * 0.5
	var hd := d * 0.5 - WALL_T * 0.5
	var seg_bases: Array = bases if not bases.is_empty() else [0.0]
	var door_w := door_clear
	for f in seg_bases.size():
		var base := float(seg_bases[f])
		var cap := float(seg_bases[f + 1]) if f + 1 < seg_bases.size() else h
		var seg_h := cap - base
		if seg_h < 0.1:
			continue
		# 每层一个静态体：一面墙拆成裙墙/过梁/短墙后盒子会变多，但静态体不能跟着涨。
		var body := StaticBody3D.new()
		body.collision_layer = 1
		body.collision_mask = 0
		p.add_child(body)
		# 每层、每个朝向共享的立面装饰预算：同一面墙上的多扇窗不能各挂一套。
		var facade_budget := {"ac": FACADE_FLOOR_AC_BUDGET, "balcony": FACADE_FLOOR_BALCONY_BUDGET}
		for side in 4:
			var along_x := side < 2
			var center := Vector3(0, base, 0)
			# 墙长各短 0.06：原来墙长取整边，转角端面与邻楼墙面共面——z-fighting
			# 而且同一处堆两份碰撞。
			var length := (w if along_x else d) - 0.06
			match side:
				0: center.z = -hd
				1: center.z = hd
				2: center.x = -hw
				3: center.x = hw
			var mode := "solid"
			if f == 0 and door_sides.has(side):
				mode = front_mode
			elif window_sides.has(side) or (f > 0 and door_sides.has(side)):
				mode = "window"
			# 每层同一套窗（1.2×1.5，窗台 0.9）：真实住宅不会因为楼层高就把窗开小，
			# 2F 以上少开的只是"门位"那一面（改成窗）。
			var d_off := float(door_offs.get(side, 0.0)) if f == 0 else 0.0
			var out := Vector3.ZERO
			match side:
				0: out = Vector3(0.0, 0.0, -1.0)
				1: out = Vector3(0.0, 0.0, 1.0)
				2: out = Vector3(-1.0, 0.0, 0.0)
				3: out = Vector3(1.0, 0.0, 0.0)
			var fx := {
				"out": out,
				"side": side,
				"variant": house_variant(p.position, 3),
				"floor": f,
				"shop": 1 if mode == "shop" else 0,
				"budget": facade_budget,
			}
			wall_run(p, center, length, seg_h, along_x, m, mode, door_w,
				d_off, SILL_H, WIN_W, WIN_H, body, fx)
			if f > 0:
				_facade_band(p, center, length, along_x, out, base + 0.09)
	# 地坪与顶板
	add_box(p, Vector3(0, -0.08, 0), Vector3(w, 0.16, d),
		mat_simple(wall_color.darkened(0.16), "concrete"))
	var slab_mat := mat_simple(wall_color.darkened(0.42), "concrete")
	var variant := house_variant(p.position, 1)
	if variant >= 86:
		# 破损屋顶：只铺两块板，留一个角露天，缺口边露出钢筋
		add_box(p, Vector3(-w * 0.25, h + SLAB_T * 0.5, 0), Vector3(w * 0.5, SLAB_T, d + CORNICE * 2.0), slab_mat)
		add_box(p, Vector3(w * 0.25, h + SLAB_T * 0.5, -d * 0.25),
			Vector3(w * 0.5, SLAB_T, d * 0.5), slab_mat)
		add_visual(p, Vector3(w * 0.25, h + SLAB_T + 0.22, d * 0.1), Vector3(0.05, 0.5, 0.05), mat_rust())
		add_visual(p, Vector3(w * 0.1, h + SLAB_T + 0.18, d * 0.22), Vector3(0.05, 0.42, 0.05), mat_rust())
	else:
		# 平屋顶：檐口四周挑出 0.15（slab 比墙外皮各宽 0.15），上沿再砌 0.9 米女儿墙。
		add_box(p, Vector3(0, h + SLAB_T * 0.5, 0),
			Vector3(w + CORNICE * 2.0, SLAB_T, d + CORNICE * 2.0), slab_mat)
		_house_parapet(p, w, d, h, wall_color)
	# 雨落管：φ0.1 竖管贴外墙角（纯视觉，无碰撞），顶部接檐口、底部一个出水弯头。
	_house_downpipe(p, w, d, h)
	_house_roof_details(p, w, d, h, wall_color, variant)
	_add_house_lamps(p, h - SLAB_T, w, d)


## ---- 外立面套件（Blender 建模，assets/maps/models/facade/*.glb）----
## 全部走 add_model → 纯视觉、不进导航烘焙，也不参与合批前的静态体统计。
## 逐窗概率（百分比）。实际是否落件还受每层每立面的共享预算约束。
const FACADE_AC_PCT := 46
const FACADE_BALCONY_PCT := 38
## 每栋每层每个朝向最多 1 台空调、1 个阳台（整层也各 1）。预算由 _house_shell 按层创建，
## 经 fx["budget"] 在四面墙之间共享；装不上模型时不扣预算。
const FACADE_FLOOR_AC_BUDGET := 1
const FACADE_FLOOR_BALCONY_BUDGET := 1
## 店面模块最小洞宽；原先沿用 1.2 米住宅窗宽， shop_front 分支永远不可达。
const SHOP_WIN_W := 2.28


## 逐窗立面散列：楼栋种子、朝向、楼层、同面墙的窗序号、用途盐值全部混合。
## 不碰全局 RNG，同一位置同一栋楼每次生成结果一致。
func _facade_roll(variant: int, side: int, floor_i: int, window_index: int, salt: int) -> int:
	var h: int = (variant * 73856093) ^ ((side + 1) * 19349663) ^ ((floor_i + 1) * 83492791) ^ ((window_index + 1) * 2654435761) ^ (salt * 977)
	h = (h ^ (h >> 13)) & 0x7fffffff
	h = (h * 1274126177) & 0x7fffffff
	h = h ^ (h >> 16)
	return h & 0x7fffffff


func _facade_model(p: Node3D, id: String, pos: Vector3, out: Vector3) -> Node3D:
	if out.is_zero_approx():
		return null
	if not add_model(p, "facade/" + id, pos, Vector3(0.0, atan2(out.x, out.z), 0.0)):
		return null
	var node := p.get_child(p.get_child_count() - 1) as Node3D
	if node != null:
		node.set_meta("facade_id", id)
	return node


func _tag_facade_node(node: Node3D, kind: String, fx: Dictionary, window_index: int) -> void:
	node.set_meta("facade_kind", kind)
	node.set_meta("facade_side", int(fx.get("side", -1)))
	node.set_meta("facade_floor", int(fx.get("floor", 0)))
	node.set_meta("facade_window_index", window_index)


## 标准窗（1.2×1.5）换建模窗套；大橱窗（店面 0.4 米台）用店面模块。
## 只有确认是标准窗才按「楼栋 variant + 朝向 + 楼层 + 窗序」挂空调/阳台；
## 大橱窗、非标窗以及没模型回落的窗一律不挂。
func _facade_window(p: Node3D, center: Vector3, along_x: bool, mid: float,
		sill_l: float, wh: float, ww: float, fx: Dictionary, window_index := 0) -> void:
	var out: Vector3 = fx.get("out", Vector3.ZERO)
	if out.is_zero_approx():
		return
	var side := int(fx.get("side", -1))
	var floor_i := int(fx.get("floor", 0))
	var y := sill_l + wh * 0.5
	var pos := center + (Vector3(mid, y, 0.0) if along_x else Vector3(0.0, y, mid)) + out * (WALL_T * 0.5)
	var kind := "other"
	var win_node: Node3D = null
	if absf(ww - WIN_W) < 0.08 and absf(wh - WIN_H) < 0.08:
		kind = "standard"
		win_node = _facade_model(p, "window_surround", pos, out)
	elif ww >= 1.5:
		kind = "shop"
		# 店面模块原点是台座底边：贴楼面/墙段底，不能挂在窗洞中心（会浮空或顶穿楼板）。
		win_node = _facade_model(p, "shop_front", Vector3(pos.x, center.y, pos.z), out)
	if win_node != null:
		_tag_facade_node(win_node, kind, fx, window_index)
	if kind != "standard":
		return
	var variant := int(fx.get("variant", 0))
	var budget: Dictionary = fx.get("budget", {})
	var ac_left := int(budget.get("ac", 1))
	var balcony_left := int(budget.get("balcony", 1))
	if ac_left > 0 and _facade_roll(variant, side, floor_i, window_index, 0) % 100 < FACADE_AC_PCT:
		var ac_node := _facade_model(p, "ac_unit", pos + Vector3(0.0, -wh * 0.5 - 0.30, 0.0), out)
		if ac_node != null:
			_tag_facade_node(ac_node, kind, fx, window_index)
			budget["ac"] = ac_left - 1
	if floor_i > 0 and balcony_left > 0 and _facade_roll(variant, side, floor_i, window_index, 1) % 100 < FACADE_BALCONY_PCT:
		var balcony_node := _facade_model(p, "balcony", pos + Vector3(0.0, -wh * 0.5 - 0.06, 0.0), out)
		if balcony_node != null:
			_tag_facade_node(balcony_node, kind, fx, window_index)
			budget["balcony"] = balcony_left - 1


func _facade_door(p: Node3D, center: Vector3, along_x: bool, mid: float, fx: Dictionary) -> void:
	var out: Vector3 = fx.get("out", Vector3.ZERO)
	if out.is_zero_approx():
		return
	var pos := center + (Vector3(mid, 0.0, 0.0) if along_x else Vector3(0.0, 0.0, mid)) + out * (WALL_T * 0.5)
	_facade_model(p, "door_surround", pos, out)
	if int(fx.get("shop", 0)) == 1:
		# 店面：招牌挂在自家那道 5 米挑檐之上（挑檐由 _house_awning 程序化生成，
		# 建模雨棚尺寸只有 2.2 米，叠上去会与挑檐互相穿插）。
		_facade_model(p, "signboard", pos + Vector3(0.0, DOOR_H + 1.15, 0.0), out)


## 按指定段长沿墙铺一条构件带（腰线 / 檐口），段数取整避免留缝。
func _facade_strip(p: Node3D, id: String, center: Vector3, along_x: bool, length: float,
		out: Vector3, y: float, seg_len: float) -> void:
	var n: int = maxi(1, int(round(length / seg_len)))
	var step := length / float(n)
	for i in n:
		var off := -length * 0.5 + step * (float(i) + 0.5)
		var pos := center + (Vector3(off, y, 0.0) if along_x else Vector3(0.0, y, off)) + out * (WALL_T * 0.5)
		_facade_model(p, id, pos, out)


## 楼层腰线：按 4 米一段铺（band_4m 的构件长度就是 4 米）。
func _facade_band(p: Node3D, center: Vector3, length: float, along_x: bool, out: Vector3, y: float) -> void:
	_facade_strip(p, "band_4m", center, along_x, length, out, y, 4.0)


## 带非等比缩放的建模构件（雨落管这类"标准长度 + 按楼高拉伸"的件）。
## 模型缺失时返回 false，调用方走程序化回落。
func _facade_model_scaled(p: Node3D, id: String, pos: Vector3, rot: Vector3, s: Vector3) -> bool:
	var key := "facade/" + id
	var mesh: ArrayMesh = null
	if _model_cache.has(key):
		mesh = _model_cache[key]
	else:
		mesh = _load_model_mesh(key)
		_model_cache[key] = mesh
	if mesh == null:
		return false
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.position = pos
	mi.rotation = rot
	mi.scale = s
	p.add_child(mi)
	return true


## 平屋顶女儿墙：四边各 0.9 米高、0.18 米厚，坐在檐口板上（纯视觉，不增加物理体）。
func _house_parapet(p: Node3D, w: float, d: float, h: float, wall_color: Color) -> void:
	var roof_y := h + SLAB_T
	var m := mat_simple(wall_color.darkened(0.08), "concrete")
	var t := 0.18
	var ex := w * 0.5 + CORNICE - t * 0.5
	var ez := d * 0.5 + CORNICE - t * 0.5
	add_visual(p, Vector3(0, roof_y + PARAPET_H * 0.5, -ez),
		Vector3(w + CORNICE * 2.0, PARAPET_H, t), m)
	add_visual(p, Vector3(0, roof_y + PARAPET_H * 0.5, ez),
		Vector3(w + CORNICE * 2.0, PARAPET_H, t), m)
	add_visual(p, Vector3(-ex, roof_y + PARAPET_H * 0.5, 0),
		Vector3(t, PARAPET_H, d + CORNICE * 2.0 - t * 2.0), m)
	add_visual(p, Vector3(ex, roof_y + PARAPET_H * 0.5, 0),
		Vector3(t, PARAPET_H, d + CORNICE * 2.0 - t * 2.0), m)
	# 檐口线脚：贴在女儿墙下沿、外挑 0.22 米，四边各铺一条（4 米一段），
	# 作用是给方盒子加一条水平分界，远看不会像一整块水泥。
	var hw := w * 0.5 - WALL_T * 0.5
	var hd := d * 0.5 - WALL_T * 0.5
	var cy := roof_y - 0.46
	_facade_strip(p, "cornice_4m", Vector3(0.0, 0.0, -hd), true, w - 0.06,
		Vector3(0.0, 0.0, -1.0), cy, 4.0)
	_facade_strip(p, "cornice_4m", Vector3(0.0, 0.0, hd), true, w - 0.06,
		Vector3(0.0, 0.0, 1.0), cy, 4.0)
	_facade_strip(p, "cornice_4m", Vector3(-hw, 0.0, 0.0), false, d - 0.06,
		Vector3(-1.0, 0.0, 0.0), cy, 4.0)
	_facade_strip(p, "cornice_4m", Vector3(hw, 0.0, 0.0), false, d - 0.06,
		Vector3(1.0, 0.0, 0.0), cy, 4.0)


## 雨落管：贴在一只外墙角上的 φ0.1 竖管 + 底部出水弯头。纯视觉。
func _house_downpipe(p: Node3D, w: float, d: float, h: float) -> void:
	var x := w * 0.5 + 0.03
	var z := d * 0.5 + 0.03
	# 建模雨落管：3.0 米标准段按楼高纵向拉伸（管径横向不变），带吊卡与出水弯头。
	if _facade_model_scaled(p, "downpipe", Vector3(x, 0.0, z), Vector3.ZERO,
			Vector3(1.0, h / 3.0, 1.0)):
		return
	var m := mat_metal_trim()
	var r := DOWNPIPE_D * 0.5
	add_cylinder(p, Vector3(x, h * 0.5, z), r, h, m, Vector3.ZERO, false)
	add_cylinder(p, Vector3(x + r + 0.09, 0.09, z), r, 0.18, m, Vector3(0, 0, PI * 0.5), false)


## 屋顶与立面细节：屋顶杂物 / 外墙补丁 / 焦黑墙面。
## 女儿墙与檐口已经在 _house_shell 里统一做（平屋顶必有），这里只按 variant 加附件。
## 都按 variant 分段命中，互不重叠，同一栋楼每次生成结果一致。
## 杂物用 add_visual（无碰撞）：屋顶静态体已经够多，不再加物理开销。
func _house_roof_details(p: Node3D, w: float, d: float, h: float,
		wall_color: Color, variant: int) -> void:
	var roof_y := h + SLAB_T
	if variant < 55:
		# 屋顶杂物：水箱 + 木箱 + 天线，暗示这里曾经有人住
		# 水箱走建模件（带支架/箍带/梯子），模型缺失才回落到方箱。
		if not add_model(p, "facade/roof_tank", Vector3(w * 0.24, roof_y, d * 0.22)):
			add_visual(p, Vector3(w * 0.24, roof_y + 0.6, d * 0.22),
				Vector3(0.9, 1.2, 0.9), mat_metal_dark())
		add_visual(p, Vector3(-w * 0.24, roof_y + 0.45, -d * 0.24),
			Vector3(0.8, 0.9, 0.8), mat_simple(Color(0.42, 0.34, 0.24), "wood"))
		if variant < 40:
			add_visual(p, Vector3(-w * 0.1, roof_y + 1.4, d * 0.1),
				Vector3(0.05, 2.8, 0.05), mat_metal_dark())
	if variant >= 55 and variant < 72:
		# 外墙补丁：一面墙钉了瓦楞铁皮，颜色与墙面形成拼接感
		add_visual(p, Vector3(w * 0.5 + 0.03, h * 0.5, 0),
			Vector3(0.06, h * 0.8, d * 0.55), mat_corrugated())
	elif variant >= 72 and variant < 80:
		# 焦黑墙面：一面墙被烧过，换砖墙材质
		add_visual(p, Vector3(-(w * 0.5 + 0.03), h * 0.5, 0),
			Vector3(0.06, h * 0.9, d * 0.7), mat_brick())


func _house_4x4(p: Node3D) -> void:
	_house_shell(p, 4.0, 4.0, FLOOR_H, [1], [0, 3])
	# 室内家具：桌在北窗下（窗台 0.9 > 桌面 0.78，不挡窗）、椅在桌边、铁皮柜贴西墙。
	# 全部靠墙摆，房间中部和南门（x -0.75..0.75）留空：导航按 agent_radius 0.5 腐蚀后，
	# 室内仍是一整块连通的楼面，门洞照旧通。
	_ts_prop(p, "table_ruined", Vector3(0.0, 0.0, -1.30))
	_ts_prop(p, "chair_ruined", Vector3(1.05, 0.0, -1.25))
	_ts_prop(p, "locker", Vector3(-1.51, 0.0, 0.0), PI * 0.5)


func _house_8x4(p: Node3D) -> void:
	# 南门 + 西门两入口，中间隔墙带门：一间平房也有两个进攻口。
	_house_shell(p, 8.0, 4.0, FLOOR_H, [1, 2], [0, 3])
	# 隔墙带门：内墙 0.12 厚、门洞 1.5×2.05；长度取室内净深 3.52
	# （外墙内皮 ±1.76，原来 4.0 会穿进南北墙）。
	# 隔墙原来在 x=0，正好把居中的南门（x -0.75..0.75）从正中劈成两个 0.75 米的
	# 半洞，导航腐蚀后两侧净宽都是 0，两个房间都进不去。挪到 x=-1.5：南门进东间、
	# 西门进西间，两间各有自己的入口再由隔墙门连通，没有死胡同。
	wall_run(p, Vector3(-1.5, 0, 0), 3.52, CLEAR_H, false,
		mat_simple(house_wall_color(p.position).darkened(0.08), "concrete"), "door", DOOR_W)
	# 家具：西间只有 2.14 米宽、两头都是门，铁皮柜贴西墙北段，不占门洞走廊；
	# 东间北墙一桌一椅、东北角冰箱、东墙南段床垫（床垫高 0.24，在东窗窗台 0.9 以下）。
	# 东间东段因此整条被腐蚀掉，导航面全部落在西侧一大块，不会切出孤岛。
	_ts_prop(p, "locker", Vector3(-3.51, 0.0, -1.25), PI * 0.5)
	_ts_prop(p, "table_ruined", Vector3(1.40, 0.0, -1.30))
	_ts_prop(p, "chair_ruined", Vector3(1.40, 0.0, -0.55), PI)
	_ts_prop(p, "fridge", Vector3(3.26, 0.0, -1.41))
	_ts_prop(p, "mattress", Vector3(3.06, 0.0, 0.70))


func _house_8x8(p: Node3D) -> void:
	# 仓库：南北对穿两个 2.4 米卷帘门（车辆门，不是住宅 0.9~1.2 的门洞）
	_house_shell(p, 8.0, 8.0, 5.5, [1, 0], [2, 3], 1, [], "door", 2.4)
	# 卷帘门：帘板挂在门洞内侧、只放上半段，下半段留着过人（洞口高 2.05）。
	var fm := mat_metal_dark()
	add_visual(p, Vector3(0, 1.98, 3.72), Vector3(2.5, 0.14, 0.2), fm)
	for i in 4:
		add_visual(p, Vector3(0, 1.70 + float(i) * 0.07, 3.72), Vector3(2.4, 0.05, 0.05), mat_rust())


## 二层小楼（4×4）：一楼一间 + 二楼 L 形楼板。
## 楼梯 12 级（rise 0.25 / run 0.28，总升高 3.0 = 二层楼面），末阶顶面与二楼楼板齐平。
## 真实住宅的 0.175 踢面要 17 级、0.28×17 = 4.76 米进深：4×4 的房子净深只有 3.52 米，
## 单跑直梯塞不下（AI 的 _climb_to 只能直线爬，不能做转折梯），所以踢面抬到 0.25、
## 坡度 41.8°（< 45° 的 player floor_max_angle），踏面进深仍是真实的 0.28。
## 踏面只有 0.28 米深，Recast 按 agent_radius 0.5 腐蚀后宽度为负，
## 所以每段梯都配一条隐形坡道烘导航（见 add_stair_flight）。
const TWO_STEPS := 12
const TWO_RISE := 0.25
const TWO_RUN := 0.28
const TWO_X := -0.95
const TWO_Z0 := -1.70
const TWO_SLAB_TOP := FLOOR_H
## 梯段净宽 1.5（≥0.9 的硬要求）：西沿离墙面 0.06，东沿正好与二层楼板 x=-0.2 齐平。
const TWO_STAIR_W := 1.5
# 楼面导航锚点（局部 x/z）：离墙与梯井都 ≥0.6 米，保证烘出来一定有导航面。
# z 取 +0.9：南半是完整一间（北半被梯段切成窄条，偶尔会被 Recast 的最小连通区
# 规则整块剔掉——中西部主街有三栋 house_2story 的格子中间还压着一道编辑器的砖墙，
# 北半只剩 1.6 m²，直接被剔除，锚点放北半就量不到楼面）。
const TWO_NAV_X := 0.7
const TWO_NAV_Z := 0.9


func _house_2story(p: Node3D) -> void:
	var h := FLOOR_H
	# 两层墙体分开生成，2F 自己那一圈窗（同一套 1.2×1.5，窗台 0.9）。门洞 1.5 米结构。
	# 南门偏东 0.85：梯段是实心踏步，x -1.70..-0.20 一直顶到南墙内皮（z 1.66），
	# 居中门洞（x -0.75..0.75）被梯段挡掉西侧 0.55 米，只剩 0.95 米——
	# 导航按 agent_radius 0.5 从洞口两侧各腐蚀 0.5 米，净宽归零，整间一楼成孤岛。
	# 门挪到 x 0.10..1.60 之后正对东侧那 1.96 米宽的通长空地，AI 能进一楼。
	_house_shell(p, 4.0, 4.0, h * 2.0, [1], [0, 3], 2, [0.0, TWO_SLAB_TOP], "door", DOOR_W,
		{1: 0.85})
	# 二层楼板：只铺东侧（x -0.2..1.76），整条梯井上方全开。
	# 旧版给梯脚上方压了一条 0.9 米深的北向楼板，层高降到 3.0 之后楼板底只有
	# 2.8 米：玩家爬到第 3~4 级（y≈0.95，头顶 2.85）正好顶死在楼板下沿，
	# dev/stair_walk_probe 实测卡在 y=1.00。全开之后梯段上方是 2F 的通高。
	var slab_y := TWO_SLAB_TOP - SLAB_T * 0.5
	var slab_mat := mat_simple(Color(0.32, 0.31, 0.29), "concrete")
	add_box(p, Vector3(0.78, slab_y, 0.0), Vector3(1.96, SLAB_T, 3.52), slab_mat)
	# 楼板西沿的挂边梁：站在一层能看出楼板 0.2 米厚，不是一张纸。
	add_box(p, Vector3(-0.15, slab_y - 0.09, 0.0), Vector3(0.10, 0.18, 3.52), slab_mat)
	# 楼梯：12 级，沿 +Z，靠西墙；踏面净宽 1.5，东沿与二层楼板 x=-0.2 齐平。
	add_stair_flight(p, TWO_X, TWO_Z0, 1.0, 0.0, TWO_STEPS, TWO_RISE, TWO_RUN,
		TWO_STAIR_W, mat_metal_dark())
	# 楼梯井护栏：换成有碰撞的矮墙（原来是 4 根无碰撞立柱，一跨就掉进梯井）
	add_box(p, Vector3(-0.23, TWO_SLAB_TOP + 0.45, 0.0), Vector3(0.06, 0.9, 1.9), slab_mat)
	# 一楼单独一盏：_house_shell 那盏挂在了二楼天花板，这盏按 1F 净高（2.8）再挂一盏。
	_add_house_lamps(p, CLEAR_H, 4.0, 4.0)
	# 家具只放二楼北端：一楼是楼梯间——梯段占满西侧（x -1.70..-0.20），东侧那 1.96 米是
	# 南门到梯口的唯一通道，摆什么都会把门洞或梯口堵死。二楼家具离导航链接锚点
	# (TWO_NAV_X, TWO_NAV_Z) 两米以上，不影响"楼上可达"。
	_ts_prop(p, "locker", Vector3(1.31, TWO_SLAB_TOP, -1.51))
	_ts_prop(p, "chair_ruined", Vector3(0.15, TWO_SLAB_TOP, -1.45))
	# 导航链接：两端都落在"确定有导航面"的楼面中心（楼梯格本身烘不出面，见下）。
	# 实测（dev/stair_walk_probe.gd）：Recast 用 agent_radius 0.5 / cell 0.25 烘图时，
	# 梯段那一列在室内环境下不产面，端点悬在梯口会离最近导航面 1 米以上、
	# 链接不生效。摆在室内楼面中央（离墙 ≥1 米）就稳定连上，AI 靠这条链接拿到
	# "楼上可达"的路径；真正的爬楼由 enemy._climb_to 直接平移 + 登步完成。
	# 外墙消防梯：贴西墙（这一面两层的门窗都不开），落地一段 3 米、带两层平台与护笼。
	# 纯装饰、无碰撞：梯段悬在墙外 0.2 米，不改变楼内导航，也不给玩家提供第二条上楼路径。
	add_model(p, "facade/fire_escape", Vector3(-(2.0 + 0.02), 0.0, 0.0),
		Vector3(0.0, -PI * 0.5, 0.0))
	var stair_link := NavigationLink3D.new()
	stair_link.name = "StairLink"
	stair_link.start_position = Vector3(TWO_NAV_X, 0.05, TWO_NAV_Z)
	stair_link.end_position = Vector3(TWO_NAV_X, TWO_SLAB_TOP + 0.05, TWO_NAV_Z)
	stair_link.bidirectional = true
	p.add_child(stair_link)


## 商住骑楼（8×4 = 2×1 格，两层 6 米）：一层南面是双大橱窗 + 雨棚的店面与收银台，
## 二层是东侧 3.96 米通宽、西侧留梯井的住宅层。直跑梯复用 house_2story 已实测的
## 12 级尺寸（TWO_*），楼面/护栏/导航链接的方式保持一致。
func _house_shopflat(p: Node3D) -> void:
	_house_shell(p, 8.0, 4.0, FLOOR_H * 2.0, [1], [0, 2, 3], 2,
		[0.0, TWO_SLAB_TOP], "shop", DOOR_W, {1: 2.6})
	var slab_mat := mat_simple(Color(0.32, 0.31, 0.29), "concrete")
	var slab_y := TWO_SLAB_TOP - SLAB_T * 0.5
	# 二层楼板盖满东侧三开间（x -0.20..3.76），西侧 x < -0.20 上方留作直跑梯井。
	add_box(p, Vector3(1.78, slab_y, 0.0), Vector3(3.96, SLAB_T, 3.52), slab_mat)
	add_box(p, Vector3(-0.15, slab_y - 0.09, 0.0), Vector3(0.10, 0.18, 3.52), slab_mat)
	add_stair_flight(p, TWO_X, TWO_Z0, 1.0, 0.0, TWO_STEPS, TWO_RISE, TWO_RUN,
		TWO_STAIR_W, mat_metal_dark())
	# 梯井护栏：中段让出上梯口（z 0.95..1.76），北端补一段防止从二层翻进梯井。
	add_box(p, Vector3(-0.23, TWO_SLAB_TOP + 0.45, 0.0), Vector3(0.06, 0.9, 1.9), slab_mat)
	add_box(p, Vector3(-0.23, TWO_SLAB_TOP + 0.45, -1.355), Vector3(0.06, 0.9, 0.81), slab_mat)
	_add_house_lamps(p, CLEAR_H, 8.0, 4.0)
	# ---- 一层店面：收银台靠东墙、货架靠北墙，让开南门到梯脚的通道 ----
	var counter_mat := mat_simple(Color(0.28, 0.22, 0.16), "wood", 0.8)
	add_box(p, Vector3(3.43, 0.525, -0.55), Vector3(0.56, 1.05, 2.3), counter_mat)
	add_box(p, Vector3(3.43, 1.085, -0.55), Vector3(0.68, 0.07, 2.42),
		mat_simple(Color(0.52, 0.48, 0.40), "concrete", 0.7))
	var till_mat := mat_simple(Color(0.16, 0.18, 0.18), "metal", 0.8)
	add_visual(p, Vector3(3.42, 1.26, -1.05), Vector3(0.34, 0.27, 0.28), till_mat)
	add_visual(p, Vector3(3.42, 1.44, -1.05), Vector3(0.26, 0.10, 0.03),
		mat_simple(Color(0.25, 0.55, 0.40), "metal", 0.8))
	var shelf_mat := mat_simple(Color(0.25, 0.26, 0.27), "metal", 0.85)
	add_box(p, Vector3(2.55, 1.0, -1.62), Vector3(1.8, 2.0, 0.28), shelf_mat)
	for row in 3:
		add_visual(p, Vector3(2.55, 0.52 + float(row) * 0.55, -1.465),
			Vector3(1.62, 0.07, 0.04), mat_simple(Color(0.50, 0.45, 0.34), "wood", 0.8))
		for col in 4:
			add_visual(p, Vector3(2.03 + float(col) * 0.35, 0.67 + float(row) * 0.55, -1.46),
				Vector3(0.18, 0.22, 0.12),
				mat_simple(Color(0.48, 0.20 + float((col + row) % 2) * 0.16, 0.12), "concrete", 0.8))
	# 骑楼式挑檐：纯视觉、无碰撞，挑出南墙 1.1 米，不改变瓦片占位和导航。
	var awn_mat := mat_simple(Color(0.28, 0.13, 0.10), "metal", 0.85)
	add_visual(p, Vector3(0.0, 2.72, 2.55), Vector3(7.56, 0.10, 1.12), awn_mat)
	add_visual(p, Vector3(0.0, 2.93, 2.04), Vector3(7.56, 0.34, 0.08),
		mat_simple(Color(0.44, 0.31, 0.18), "metal", 0.8))
	for i in 5:
		add_visual(p, Vector3(-2.4 + float(i) * 1.2, 2.93, 2.09), Vector3(0.72, 0.15, 0.02),
			mat_simple(Color(0.82, 0.72, 0.46), "metal", 0.7))
	for bx in [-3.55, 3.55]:
		add_visual(p, Vector3(bx, 2.36, 2.52), Vector3(0.06, 0.06, 1.08), awn_mat, Vector3(-0.55, 0.0, 0.0))
		add_visual(p, Vector3(bx, 2.60, 2.04), Vector3(0.07, 0.42, 0.07), awn_mat)
	# ---- 二层家具靠墙：不碰楼板导航锚点 (TWO_NAV_X, TWO_NAV_Z) 和梯口 ----
	_ts_prop(p, "locker", Vector3(3.18, TWO_SLAB_TOP, -1.47))
	_ts_prop(p, "fridge", Vector3(2.70, TWO_SLAB_TOP, 1.45))
	var stair_link := NavigationLink3D.new()
	stair_link.name = "ShopStairLink"
	stair_link.start_position = Vector3(TWO_NAV_X, 0.05, TWO_NAV_Z)
	stair_link.end_position = Vector3(TWO_NAV_X, TWO_SLAB_TOP + 0.05, TWO_NAV_Z)
	stair_link.bidirectional = true
	p.add_child(stair_link)


## 转角便利店（8×4 = 2×1 格，单层 3 米）：南门偏东、东门偏北，南/东两面橱窗转角
## 相接，单层但有两个独立入口，可从不同方向进出并绕行收银台。无楼梯，默认单层元数据。
func _house_cornerstore(p: Node3D) -> void:
	_house_shell(p, 8.0, 4.0, FLOOR_H, [1, 3], [0, 2], 1, [0.0], "shop", DOOR_W,
		{1: 1.2, 3: -0.95})
	_add_house_lamps(p, CLEAR_H, 8.0, 4.0)
	var wood := mat_simple(Color(0.28, 0.22, 0.16), "wood", 0.8)
	# 收银台靠北墙西半段：南门与东门正前方都留空，不压导航走廊。
	add_box(p, Vector3(-1.7, 0.5, -1.05), Vector3(2.2, 1.0, 0.62), wood)
	add_box(p, Vector3(-1.7, 1.04, -1.05), Vector3(2.32, 0.08, 0.74),
		mat_simple(Color(0.52, 0.48, 0.40), "concrete", 0.7))
	var till := mat_simple(Color(0.16, 0.18, 0.18), "metal", 0.8)
	add_visual(p, Vector3(-1.95, 1.22, -1.05), Vector3(0.36, 0.28, 0.30), till)
	add_visual(p, Vector3(-1.95, 1.41, -1.05), Vector3(0.26, 0.10, 0.03),
		mat_simple(Color(0.25, 0.55, 0.40), "metal", 0.8))
	# 西墙整排货架（厚 0.34 米，不碰西窗）。
	var shelf := mat_simple(Color(0.25, 0.26, 0.27), "metal", 0.85)
	add_box(p, Vector3(-3.58, 0.95, 0.15), Vector3(0.34, 1.9, 2.7), shelf)
	for r in 4:
		add_visual(p, Vector3(-3.40, 0.33 + float(r) * 0.44, 0.15), Vector3(0.04, 0.06, 2.5),
			mat_simple(Color(0.55, 0.50, 0.38), "wood", 0.8))
		for c in 5:
			add_visual(p, Vector3(-3.37, 0.46 + float(r) * 0.44, -0.85 + float(c) * 0.5),
				Vector3(0.10, 0.20, 0.24),
				mat_simple(Color(0.50, 0.26 + float((r + c) % 2) * 0.20, 0.13), "concrete", 0.8))
	# 南面 + 东面转角条纹遮阳篷：只加视觉，不扩碰撞占位。
	var cream := mat_simple(Color(0.76, 0.68, 0.48), "metal", 0.8)
	var orange := mat_simple(Color(0.65, 0.29, 0.11), "metal", 0.8)
	for i in 10:
		var wmat: Material = orange if i % 2 == 0 else cream
		add_visual(p, Vector3(-3.5 + float(i) * 0.76, 2.68, 2.5), Vector3(0.76, 0.10, 1.0), wmat)
	for i in 5:
		var emat: Material = cream if i % 2 == 0 else orange
		add_visual(p, Vector3(4.5, 2.68, -1.5 + float(i) * 0.76), Vector3(1.0, 0.10, 0.76), emat)
	add_visual(p, Vector3(4.3, 2.68, 2.3), Vector3(0.48, 0.10, 0.48), orange)


## 三层公寓（8×8 = 2×2 格，CQB 主楼）：楼面 0 / 3.0 / 6.0，屋面 9.0，building_meta 的
## height 直接取 TS_ROOF —— 声明的楼高与真实屋面一致，不再谎报。
##
## 层高取 3.0 米（而不是 FLOOR_H 的 3.5）是实测逼出来的约束：直跑梯每级踏步进深只有
## 0.28 米，player.gd 的 _try_step_up 探针长 0.62 米、抬高 0.35 米，逐级登步会在第 3 级
## 踢面被挡住，所以玩家实际是踩着 add_stair_flight 那一列实心踏步走的。
## 一段 3.0 米高的直跑梯要 3.1 米进深；8×8 的内进深只有 7.4 米，两段梯 6.2 米之后
## 正好剩 1.2 米给两端平台（各 0.6 米）。
## 层高再高，两段梯加起来就超过 7.4 米，只能牺牲平台或把坡度拉到走不上去的 50° 以上
## —— 旧版就是 3.31 米的楼面配 42.6° 的梯，靠三段梯全贴北墙起步才塞进去。
##
## 旧版实测到的三处问题（就是玩家报的「顶楼上不去 / 内部太窄 / 房间太简陋」）：
##   ① 楼面按 3.31 一档、屋面 9.93，而 building_meta 报 height 10.5 —— 屋面比声明楼高
##      低 0.57 米，AI 的屋顶判定读 height，玩家却站在 9.93 上；
##   ② 三段梯全部贴着北墙起步（第一级踏面北沿 z -3.60，北墙内皮 z -3.70，只剩 0.10
##      米），玩家胶囊半径 0.4 米，梯口根本站不进去，只能从侧面爬上第一级；
##   ③ 3F 楼板护栏 x 2.14..2.20、z -3.20..3.10，北端只剩 0.50 米缺口 —— 0.8 米宽的胶囊
##      挤不过去，于是「上顶层被卡住」。
##
## 现在的做法：
##   · 东侧 1.4 米宽梯井（x 2.30..3.70，贴东外墙），10 级 × rise 0.30 / run 0.31（44.05°）；
##     三段梯全部朝 +Z 爬升（AI 的 _climb_to 是直线推进 + 登步，必须整段同向），按
##     北半 / 南半 / 北半错开 —— 每段梯头顶都是一整层净空，只有梯 3 穿过屋面；
##   · 每层北端 z -3.70..-3.10 留 0.6 米深平台、3F 南端 z 3.10..3.70 留 0.6 米平台，
##     梯口不再顶墙（离北墙 0.6 米），1F 是地坪凹间、2F/3F 是楼板挑出的平台；
##   · 屋面在整段梯 3 的头顶开 1.4×3.1 米洞口（北/西两面 0.9 米翻沿，南面是出口）；
##     梯顶踏面 9.0 与屋面同高，走出去就是屋面，不再差半米；
##   · 每层 2~3 间房：隔墙留 1.2 米门洞 + 过梁 + 门套，外墙每层开窗，楼板 0.22 米
##     厚并带圈梁/封边梁，家具复用 TileProps（桌椅/冰箱/床垫/铁皮柜/木箱/托盘）。
const TS_TOP := [0.0, 3.0, 6.0]
## 屋面标高 = 三层楼面 6.0 + 3.0，与 building_meta 的 height 完全一致。
const TS_ROOF := 9.0
const TS_SPAN := 8.0
## 外墙中线：外皮 ±4.0、内皮 ±3.76（墙厚 0.24 的一半退进来）。
const TS_WALL_X := TS_SPAN * 0.5 - WALL_T * 0.5
const TS_STAIR_W := 1.40
const TS_STAIR_X := 3.00
## 梯井西沿 = 2F/3F 楼板东沿；梯段 2.30..3.70 整个落在梯井里，头顶没有楼板。
const TS_WELL_X := 2.30
## 11 级 × rise 0.2727 = 3.0 一层、run 0.28（真实踏步进深）→ 梯段 3.08 米。
## 真实住宅的 0.175 踢面要 17 级（0.28×17 = 4.76 米），而梯井每段只有 3.1 米可用；
## 本作三层公寓是"两段梯叠在同一列梯井里"的布局，做不了转折梯（AI 是直线爬坡），
## 所以踢面按 3.0/11 定，坡度 44.24°（< 45° 的 floor_max_angle）。
const TS_STEPS := 11
const TS_RISE := 3.0 / 11.0
const TS_RUN := TileDefsScript.STAIR_RUN
## 三段梯的起点：梯 1 / 梯 3 在北半（z -3.10 → -0.02），梯 2 接在南半（0.00 → 3.08）。
const TS_Z_N0 := -3.10
const TS_Z_S0 := 0.00
const TS_Z_S1 := 3.08
## map_check「末级旁边有没有上一层楼面」探针的落点（局部 x，落在梯口西侧的楼面上）。
const TS_LANDING_X := 1.90
## 屋面洞口（局部 z；x 就是梯井 2.30..3.70）：整段梯 3 的头顶全开。
## 只开最后几级是不够的——胶囊在洞口边上必然还有半身在实心屋面底下（半径 0.4），
## 一站上高一级踏步头顶就顶到 8.78 的屋面底，实测就是这么卡在梯 3 第 2 级上的。
const TS_HOLE_Z0 := -3.10
const TS_HOLE_Z1 := 0.00
const TS_PART_T := WALL_T_IN
const TS_DOOR_H := DOOR_H
## 楼面导航锚点（局部 x/z）：每层东侧走廊南段，离两侧隔墙各 1.0 米。
const TS_NAV_X := 1.30
const TS_NAV_Z := 3.10


## 只装碰撞/网格的空静态体（碰撞层 1），把同类盒子合到一个体上。
func _ts_body(p: Node3D) -> StaticBody3D:
	var body := StaticBody3D.new()
	body.collision_layer = 1
	body.collision_mask = 0
	p.add_child(body)
	return body


## 一段隔墙：along_x 时墙沿 X 铺在 z = line 上，否则沿 Z 铺在 x = line 上。
func _ts_wall_piece(p: Node3D, into: StaticBody3D, y: float, along_x: bool, line: float,
		a: float, b: float, h: float, mat: Material) -> void:
	if b - a < 0.05 or h < 0.05:
		return
	var mid := (a + b) * 0.5
	if along_x:
		add_box(p, Vector3(mid, y + h * 0.5, line), Vector3(b - a, h, TS_PART_T), mat, Vector3.ZERO, into)
	else:
		add_box(p, Vector3(line, y + h * 0.5, mid), Vector3(TS_PART_T, h, b - a), mat, Vector3.ZERO, into)


## 隔墙踢脚线：沿墙两面各鼓 0.02、高 0.12，纯视觉。
func _ts_skirting(p: Node3D, base: float, along_x: bool, line: float, a: float, b: float,
		mat: Material) -> void:
	if b - a < 0.1:
		return
	var mid := (a + b) * 0.5
	if along_x:
		add_visual(p, Vector3(mid, base + SKIRT_H * 0.5, line),
			Vector3(b - a, SKIRT_H, TS_PART_T + 0.03), mat)
	else:
		add_visual(p, Vector3(line, base + SKIRT_H * 0.5, mid),
			Vector3(TS_PART_T + 0.03, SKIRT_H, b - a), mat)


## 带门洞的隔墙：洞顶补过梁、洞边加门套、墙脚加踢脚线。
## 门洞净宽一律 ≥1.5 米（和 DOOR_W 一致）：导航按 agent_radius 0.5 从洞口两侧各腐蚀
## 0.5 米，1.2 米的门洞腐蚀后净宽为 0，隔间在导航上成了孤岛——玩家走得进去、AI 寻路
## 进不去，敌出生点也刷不进。1.5 米腐蚀后还剩 0.5 米，够一条导航带。
## 家具别摆在门洞正前方 0.5 米内（同样会被腐蚀掉）。
func _ts_partition(p: Node3D, into: StaticBody3D, base: float, along_x: bool, line: float,
		a: float, b: float, gaps: Array, h: float, mat: Material, _frame: Material) -> void:
	var case_m := mat_skirt()
	var case_w := 0.07
	var cursor := a
	for g: Array in gaps:
		var g0 := maxf(float(g[0]), a)
		var g1 := minf(float(g[1]), b)
		if g1 - g0 < 0.05:
			continue
		_ts_wall_piece(p, into, base, along_x, line, cursor, g0, h, mat)
		_ts_wall_piece(p, into, base + TS_DOOR_H, along_x, line, g0, g1, h - TS_DOOR_H, mat)
		var mid := (g0 + g1) * 0.5
		# 门套贴在洞口两侧/顶部的墙面上，不占净宽（净宽仍是 g1-g0）
		if along_x:
			add_visual(p, Vector3(g0 - case_w * 0.5, base + TS_DOOR_H * 0.5, line),
				Vector3(case_w, TS_DOOR_H, TS_PART_T + 0.04), case_m)
			add_visual(p, Vector3(g1 + case_w * 0.5, base + TS_DOOR_H * 0.5, line),
				Vector3(case_w, TS_DOOR_H, TS_PART_T + 0.04), case_m)
			add_visual(p, Vector3(mid, base + TS_DOOR_H + case_w * 0.5, line),
				Vector3(g1 - g0 + case_w * 2.0, case_w, TS_PART_T + 0.04), case_m)
			_ts_skirting(p, base, true, line, cursor, g0, case_m)
		else:
			add_visual(p, Vector3(line, base + TS_DOOR_H * 0.5, g0 - case_w * 0.5),
				Vector3(TS_PART_T + 0.04, TS_DOOR_H, case_w), case_m)
			add_visual(p, Vector3(line, base + TS_DOOR_H * 0.5, g1 + case_w * 0.5),
				Vector3(TS_PART_T + 0.04, TS_DOOR_H, case_w), case_m)
			add_visual(p, Vector3(line, base + TS_DOOR_H + case_w * 0.5, mid),
				Vector3(TS_PART_T + 0.04, case_w, g1 - g0 + case_w * 2.0), case_m)
			_ts_skirting(p, base, false, line, cursor, g0, case_m)
		cursor = maxf(cursor, g1)
	_ts_skirting(p, base, along_x, line, cursor, b, case_m)
	_ts_wall_piece(p, into, base, along_x, line, cursor, b, h, mat)


## 家具：把 TileProps 里现成的瓦片几何摆到房间某点（局部坐标），绕 Y 转 rot_y。
func _ts_prop(p: Node3D, id: String, pos: Vector3, rot_y := 0.0) -> void:
	var holder := Node3D.new()
	holder.position = pos
	holder.rotation.y = rot_y
	p.add_child(holder)
	TilePropsScript.build(self, holder, id)


func _house_3story(p: Node3D) -> void:
	var wall_color := house_wall_color(p.position)
	var m := mat_simple(wall_color, "concrete")
	var inner := mat_simple(wall_color.darkened(0.08), "concrete")
	var slab_mat := mat_simple(Color(0.32, 0.31, 0.29), "concrete")
	var beam_mat := mat_simple(Color(0.25, 0.24, 0.23), "concrete")
	var step_mat := mat_metal_dark()
	var frame_mat := mat_metal_dark()
	var hw := TS_WALL_X
	var length := TS_SPAN - 0.06
	# 地坪（顶面 0.0）
	add_box(p, Vector3(0, -0.08, 0), Vector3(TS_SPAN, 0.16, TS_SPAN),
		mat_simple(wall_color.darkened(0.16), "concrete"))
	# ---- 2F / 3F 楼板：西侧房间整片 + 北端 0.66 米休息平台（挑到梯井上）----
	var slab_body := _ts_body(p)
	var in_x := TS_SPAN * 0.5 - WALL_T   # 3.76：外墙内皮
	var slab_d := in_x * 2.0             # 7.52：南北内皮之间
	for f in [1, 2]:
		var fy := float(TS_TOP[f])
		var sy := fy - SLAB_T * 0.5
		add_box(p, Vector3((TS_WELL_X - in_x) * 0.5, sy, 0.0),
			Vector3(TS_WELL_X + in_x, SLAB_T, slab_d), slab_mat, Vector3.ZERO, slab_body)
		add_box(p, Vector3(TS_STAIR_X, sy, (TS_Z_N0 - in_x) * 0.5),
			Vector3(TS_STAIR_W, SLAB_T, TS_Z_N0 + in_x), slab_mat, Vector3.ZERO, slab_body)
		# 楼板东沿的挂边梁：站在房间里能看出楼板 0.2 米厚，不是一张纸。
		add_box(p, Vector3(TS_WELL_X - 0.05, fy - SLAB_T - 0.09, 0.0),
			Vector3(0.10, 0.18, slab_d), beam_mat, Vector3.ZERO, slab_body)
		# 两道圈梁贴在天花板下（西墙、北墙）
		add_box(p, Vector3(-in_x + 0.35, fy - SLAB_T - 0.15, 0.0),
			Vector3(0.50, 0.30, slab_d - 0.3), beam_mat, Vector3.ZERO, slab_body)
		add_box(p, Vector3(-0.70, fy - SLAB_T - 0.15, -in_x + 0.31),
			Vector3(6.00, 0.30, 0.44), beam_mat, Vector3.ZERO, slab_body)
	# 3F 南端平台：梯 2 的落点（z 3.08..3.76），玩家从这里走进三层。
	var fy3 := float(TS_TOP[2])
	add_box(p, Vector3(TS_STAIR_X, fy3 - SLAB_T * 0.5, (TS_Z_S1 + in_x) * 0.5),
		Vector3(TS_STAIR_W, SLAB_T, in_x - TS_Z_S1), slab_mat, Vector3.ZERO, slab_body)
	# ---- 外墙：逐层生成，每层自己那一圈窗 ----
	var caps := [float(TS_TOP[1]), float(TS_TOP[2]), TS_ROOF]
	for f in 3:
		var base := float(TS_TOP[f])
		var seg_h := float(caps[f]) - base
		var body := _ts_body(p)
		# 三层楼走独立墙体，旧调用没传 fx，整栋收不到逐窗套件/空调/阳台。
		# 按层共享预算；只给标准窗面传 fx，1F 的 1.5 米门洞保留原有专用门套。
		var facade_budget := {"ac": FACADE_FLOOR_AC_BUDGET, "balcony": FACADE_FLOOR_BALCONY_BUDGET}
		for side in 4:
			var along_x := side < 2
			var center := Vector3(0, base, 0)
			match side:
				0: center.z = -hw
				1: center.z = hw
				2: center.x = -hw
				3: center.x = hw
			var mode := "window"
			var door_w := DOOR_W
			var door_off := 0.55
			if f == 0:
				# 1F：南北各一樘 1.5 米结构洞口（门套/门扇按 0.9 米画），南北直通；东西两面开窗
				match side:
					0:
						mode = "door"
					1:
						mode = "door"
			elif side == 3:
				# 东立面是梯井外墙（梯段贴着它），2F/3F 不开窗
				mode = "solid"
			var fx: Dictionary = {}
			if mode == "window":
				var out := Vector3.ZERO
				match side:
					0: out = Vector3(0.0, 0.0, -1.0)
					1: out = Vector3(0.0, 0.0, 1.0)
					2: out = Vector3(-1.0, 0.0, 0.0)
					3: out = Vector3(1.0, 0.0, 0.0)
				fx = {
					"out": out, "side": side, "floor": f,
					"variant": house_variant(p.position, 3), "budget": facade_budget,
				}
			wall_run(p, center, length, seg_h, along_x, m, mode, door_w, door_off,
				SILL_H, WIN_W, WIN_H, body, fx)
	# ---- 每层隔墙：1F 客厅/厨房/门厅、2F 两间卧室 + 走廊、3F 储物间 + 阁楼 ----
	for f in 3:
		var base := float(TS_TOP[f])
		var body := _ts_body(p)
		var h := CLEAR_H
		if f == 0:
			_ts_partition(p, body, base, false, -0.60, -in_x, in_x,
				[[-1.30, 0.20], [2.00, 3.50]], h, inner, frame_mat)
			_ts_partition(p, body, base, true, 0.90, -in_x, -0.60,
				[[-2.45, -0.95]], h, inner, frame_mat)
		elif f == 1:
			_ts_partition(p, body, base, false, 0.30, -in_x, in_x,
				[[-2.60, -1.10], [1.10, 2.60]], h, inner, frame_mat)
			_ts_partition(p, body, base, true, -0.60, -in_x, 0.30,
				[[-1.55, -0.05]], h, inner, frame_mat)
		else:
			_ts_partition(p, body, base, false, -1.20, -in_x, 1.60,
				[[-2.60, -1.10]], h, inner, frame_mat)
			_ts_partition(p, body, base, true, 1.60, -in_x, -1.20,
				[[-3.05, -1.55]], h, inner, frame_mat)
			_ts_partition(p, body, base, true, -0.40, -1.20, 2.30,
				[[0.00, 1.50]], h, inner, frame_mat)
	# ---- 三段直跑梯：同一列梯井，北半 / 南半 / 北半，全部朝 +Z（AI 直线爬坡用）----
	add_stair_flight(p, TS_STAIR_X, TS_Z_N0, 1.0, float(TS_TOP[0]), TS_STEPS, TS_RISE, TS_RUN,
		TS_STAIR_W, step_mat)
	add_stair_flight(p, TS_STAIR_X, TS_Z_S0, 1.0, float(TS_TOP[1]), TS_STEPS, TS_RISE, TS_RUN,
		TS_STAIR_W, step_mat)
	add_stair_flight(p, TS_STAIR_X, TS_Z_N0, 1.0, float(TS_TOP[2]), TS_STEPS, TS_RISE, TS_RUN,
		TS_STAIR_W, step_mat)
	# ---- 梯井护栏：只护真会掉下去的那几段，梯口与上楼通道全部留开 ----
	var rail_body := _ts_body(p)
	# 2F 北端平台南沿（正下方是梯 1 第一级，落差 2.7 米）
	add_box(p, Vector3(TS_STAIR_X, 3.45, TS_Z_N0), Vector3(TS_STAIR_W, 0.90, 0.10),
		inner, Vector3.ZERO, rail_body)
	# 2F 楼板东沿 z -3.10..-0.45：跨过去会掉到梯 1 上段；-0.45..0 留作 2F 出入口
	add_box(p, Vector3(TS_WELL_X, 3.45, -1.775), Vector3(0.10, 0.90, 2.65),
		inner, Vector3.ZERO, rail_body)
	# 2F 南端空档 z 3.08..3.76：直落 1F 地坪
	add_box(p, Vector3(TS_WELL_X, 3.45, (TS_Z_S1 + in_x) * 0.5),
		Vector3(0.10, 0.90, in_x - TS_Z_S1), inner, Vector3.ZERO, rail_body)
	# 3F 楼板东沿 z 0.00..2.60：跨过去会掉到梯 2 上（落差最大 2.7 米）；
	# 2.60..3.70 留作 3F 落点（梯 2 顶 6.0 与 3F 南平台齐平）
	add_box(p, Vector3(TS_WELL_X, 6.45, 1.30), Vector3(0.10, 0.90, 2.60),
		inner, Vector3.ZERO, rail_body)
	# ---- 屋面：梯井位置开洞，其余满铺；檐口四周挑出 0.15 ----
	var roof_mat := mat_simple(Color(0.30, 0.29, 0.27), "concrete")
	var roof_body := _ts_body(p)
	var oy := TS_ROOF - SLAB_T * 0.5
	var re := TS_SPAN * 0.5 + CORNICE   # 4.15：檐口外沿
	add_box(p, Vector3((TS_WELL_X - re) * 0.5, oy, 0.0),
		Vector3(TS_WELL_X + re, SLAB_T, re * 2.0), roof_mat, Vector3.ZERO, roof_body)
	add_box(p, Vector3((TS_WELL_X + re) * 0.5, oy, (TS_HOLE_Z0 - re) * 0.5),
		Vector3(re - TS_WELL_X, SLAB_T, TS_HOLE_Z0 + re), roof_mat, Vector3.ZERO, roof_body)
	add_box(p, Vector3((TS_WELL_X + re) * 0.5, oy, (TS_HOLE_Z1 + re) * 0.5),
		Vector3(re - TS_WELL_X, SLAB_T, re - TS_HOLE_Z1), roof_mat, Vector3.ZERO, roof_body)
	# 女儿墙（四边 0.9 米）+ 洞口北/西两面翻沿，南面留作梯口出口
	var py := TS_ROOF + PARAPET_H * 0.5
	var pe := re - 0.11
	add_box(p, Vector3(0, py, -pe), Vector3(re * 2.0, PARAPET_H, 0.22), inner, Vector3.ZERO, roof_body)
	add_box(p, Vector3(0, py, pe), Vector3(re * 2.0, PARAPET_H, 0.22), inner, Vector3.ZERO, roof_body)
	add_box(p, Vector3(-pe, py, 0), Vector3(0.22, PARAPET_H, re * 2.0), inner, Vector3.ZERO, roof_body)
	add_box(p, Vector3(pe, py, 0), Vector3(0.22, PARAPET_H, re * 2.0), inner, Vector3.ZERO, roof_body)
	add_box(p, Vector3(TS_STAIR_X, py, TS_HOLE_Z0), Vector3(TS_STAIR_W, PARAPET_H, 0.12),
		inner, Vector3.ZERO, roof_body)
	add_box(p, Vector3(TS_WELL_X, py, (TS_HOLE_Z0 + TS_HOLE_Z1) * 0.5),
		Vector3(0.12, PARAPET_H, TS_HOLE_Z1 - TS_HOLE_Z0), inner, Vector3.ZERO, roof_body)
	# 雨落管：φ0.1 竖管贴两个对角的外墙角，从地面接到檐口下；纯视觉。
	var pipe_m := mat_metal_trim()
	for corner: Vector3 in [Vector3(3.97, 0.0, -3.97), Vector3(-3.97, 0.0, 3.97)]:
		add_cylinder(p, corner + Vector3(0.02, TS_ROOF * 0.5, 0.02), DOWNPIPE_D * 0.5,
			TS_ROOF, pipe_m, Vector3.ZERO, false)
		add_cylinder(p, corner + Vector3(0.02, 0.09, 0.02), DOWNPIPE_D * 0.5, 0.18,
			pipe_m, Vector3(0, 0, PI * 0.5), false)
	# ---- 室内灯：每层按房间各一盏 ----
	var lamp_sets := [
		[Vector3(-2.10, 2.30, -1.60), Vector3(-2.10, 2.30, 2.30), Vector3(1.20, 2.30, 0.60)],
		[Vector3(-2.00, 5.30, -2.10), Vector3(-2.00, 5.30, 1.60), Vector3(1.30, 5.30, 0.80)],
		[Vector3(-2.50, 8.30, -1.20), Vector3(0.80, 8.30, -2.10), Vector3(0.60, 8.30, 2.60)],
	]
	for group: Array in lamp_sets:
		for pos: Vector3 in group:
			_add_one_lamp(p, pos, 3.6, false)
	# ---- 家具：复用 TileProps 的瓦片几何；没有的（灶台）就地补盒子 ----
	# 1F 客厅：木桌 + 椅子；厨房：冰箱 + 灶台
	_ts_prop(p, "table_ruined", Vector3(1.15, 0.0, 1.60))
	_ts_prop(p, "chair_ruined", Vector3(1.15, 0.0, 0.80))
	_ts_prop(p, "fridge", Vector3(-3.00, 0.0, 3.05))
	add_box(p, Vector3(-3.38, 0.45, 1.85), Vector3(0.60, 0.90, 1.40),
		mat_simple(Color(0.55, 0.53, 0.47), "concrete"))
	# 2F 两间卧室：各一张床垫 + 铁皮柜 + 一张桌
	_ts_prop(p, "mattress", Vector3(-2.20, 3.0, -2.10), PI * 0.5)
	_ts_prop(p, "mattress", Vector3(-1.00, 3.0, 2.20))
	_ts_prop(p, "locker", Vector3(-0.30, 3.0, -3.35), PI)
	_ts_prop(p, "table_ruined", Vector3(-2.70, 3.0, 0.60))
	# 3F 阁楼/储物：木箱 + 托盘 + 弹药箱 + 油桶
	_ts_prop(p, "crates", Vector3(-2.60, 6.0, -0.40))
	_ts_prop(p, "pallet", Vector3(-2.40, 6.0, -1.90))
	_ts_prop(p, "ammo_crate", Vector3(0.10, 6.0, -3.30), PI * 0.25)
	_ts_prop(p, "oil_drum", Vector3(1.95, 6.0, -0.90))
	# ---- 导航链接：三段梯各一个，端点全放在每层楼面锚点上 ----
	# 端点高度必须跟着 TS_TOP / TS_ROOF 走：写死 3.55 / 7.05 / 10.55 的话，层高一改
	# 链接端点就离楼面 1 米以上，链接不生效，3F→屋面直接断开。
	var y1 := float(TS_TOP[0]) + 0.05
	var y2 := float(TS_TOP[1]) + 0.05
	var y3 := float(TS_TOP[2]) + 0.05
	var y4 := TS_ROOF + 0.05
	var links := [
		["StairLink_12", Vector3(TS_NAV_X, y1, TS_NAV_Z), Vector3(TS_NAV_X, y2, TS_NAV_Z)],
		["StairLink_23", Vector3(TS_NAV_X, y2, TS_NAV_Z), Vector3(TS_NAV_X, y3, TS_NAV_Z)],
		["StairLink_3R", Vector3(TS_NAV_X, y3, TS_NAV_Z), Vector3(TS_NAV_X, y4, TS_NAV_Z)],
	]
	for e: Array in links:
		var link := NavigationLink3D.new()
		link.name = String(e[0])
		link.start_position = e[1]
		link.end_position = e[2]
		link.bidirectional = true
		p.add_child(link)


func _house_awning(p: Node3D) -> void:
	# 店面：南面整面一次画完「1.5 米门洞 + 两侧橱窗」。
	# 原来又在 z=1.85 叠了一面 3.4 米窗墙：与南墙完全共面（z-fighting），
	# 还把门净宽挤窄。
	_house_shell(p, 8.0, 4.0, FLOOR_H, [1], [0, 3], 1, [], "shop")
	# 雨棚（檐口挑出 0.15，棚架挂在外墙上）
	var fm := mat_metal_dark()
	var awning := add_visual(p, Vector3(1.6, 2.55, 2.55), Vector3(5.0, 0.1, 2.4), mat_corrugated())
	awning.rotation.x = -0.22
	for x in [0.2, 3.0]:
		add_visual(p, Vector3(x, 1.3, 3.4), Vector3(0.08, 2.6, 0.08), fm)


# ---------------------------------------------------------------- 屋顶

func _roof_flat(p: Node3D) -> void:
	# 4.3 = 4.0 的格子 + 两侧檐口各挑 0.15
	add_box(p, Vector3(0, FLOOR_H + SLAB_T * 0.5, 0),
		Vector3(4.3, SLAB_T, 4.3), mat_simple(Color(0.3, 0.29, 0.27), "concrete"))
	# 女儿墙 0.9（纯视觉，不加物理体）
	var m := mat_simple(Color(0.4, 0.39, 0.36), "concrete")
	var pe := 2.15 - 0.09
	add_visual(p, Vector3(0, FLOOR_H + SLAB_T + PARAPET_H * 0.5, -pe),
		Vector3(4.3, PARAPET_H, 0.18), m)
	add_visual(p, Vector3(0, FLOOR_H + SLAB_T + PARAPET_H * 0.5, pe),
		Vector3(4.3, PARAPET_H, 0.18), m)
	add_visual(p, Vector3(-pe, FLOOR_H + SLAB_T + PARAPET_H * 0.5, 0),
		Vector3(0.18, PARAPET_H, 4.3 - 0.36), m)
	add_visual(p, Vector3(pe, FLOOR_H + SLAB_T + PARAPET_H * 0.5, 0),
		Vector3(0.18, PARAPET_H, 4.3 - 0.36), m)


func _roof_slope(p: Node3D) -> void:
	var slab := add_box(p, Vector3(0, FLOOR_H + 0.55, 0), Vector3(4.6, 0.18, 4.4),
		mat_corrugated(), Vector3(-0.2, 0, 0))
	slab.set_meta("slope", true)


func _roof_damaged(p: Node3D) -> void:
	var m := mat_simple(Color(0.3, 0.29, 0.27), "concrete")
	add_box(p, Vector3(-1.1, FLOOR_H + SLAB_T * 0.5, 0), Vector3(2.2, SLAB_T, 4.4), m)
	add_box(p, Vector3(1.1, FLOOR_H + SLAB_T * 0.5, -1.1), Vector3(2.2, SLAB_T, 2.2), m)
	# 缺口露出钢筋
	add_visual(p, Vector3(1.1, FLOOR_H - 0.1, 0.9), Vector3(0.06, 1.0, 0.06), mat_rust())
	add_visual(p, Vector3(0.6, FLOOR_H - 0.2, 1.4), Vector3(0.05, 0.8, 0.05), mat_rust())


func _roof_awning(p: Node3D) -> void:
	var fm := mat_metal_dark()
	var slab := add_visual(p, Vector3(0, 2.9, 0), Vector3(8.4, 0.12, 4.6), mat_corrugated())
	slab.rotation.x = -0.16
	for x in [-3.6, 3.6]:
		add_visual(p, Vector3(x, 1.45, 1.9), Vector3(0.1, 2.9, 0.1), fm)

# ---------------------------------------------------------------- 沙丘 / 沙地

## 沙丘最大高度（米）。2 米配 4 米进深：平均 25°、最陡 36°，
## 玩家能走上去、AI 的导航坡也能过（agent_max_slope 默认 45°）。
const DUNE_H := 2.0
## 另外两档高度：矮 1.2 米（当碎石土坡用）、高 2.8 米（大地图的制高点）。
## 三档混在一张图上，沙丘才有"有高有低"的层次，不是一条等高坝。
const DUNE_LOW := 1.2
const DUNE_HIGH := 2.8
## 脊线在两侧坡顶之上再抬多少（米）。原来脊顶是一整块 4×4 米的平台，
## 从地面看就是一道土堤；抬一道 ~12° 的脊背之后才有沙丘的脊线。
const DUNE_PEAK := 0.45
## 脊线横向摆动多少（米）。脊顶不再是笔直的一条棱，而是左右摆的曲线，
## 摆动量按世界坐标取，所以整条沙丘的脊线是连贯的。
const DUNE_PEAK_SHIFT := 0.7
## 收口件的收口长度（米）：土坎末端的脊背在这段距离里收平。
## 不收口的话脊背在段末会悬出一堵竖墙（鳍），从侧面看就是一块黑板。
const DUNE_TAPER_LEN := 1.6
## 沙丘曲面每格的网格段数（12 段 = 33 厘米一段）。8 段在低角度掠射时看得出折线。
const DUNE_SEG := 12
## 坡脚收坡：侧面底边向外斜出多少米。垂直切面看着像刀切的土块，
## 斜出 1.5 米（2.35 米高 → 57°）才像被风削出来的沙坡脚。
const DUNE_LEAN := 0.7


## 沙地材质：仓库里没有沙子贴图（只有沥青/混凝土/金属/木/布/砖），
## 所以这里程序化生成一张 —— 低频色斑 + 细颗粒 + 风向纹路，
## 比纯色好得多，也避免和大面积沥青地面撞色。
## shade：0~2 三档亮度，逐格抖动用（量化成三份材质，不打散合批）。
func mat_sand(shade := 0) -> StandardMaterial3D:
	var key := "sand_ground_%d" % shade
	var cached = _mat_cache.get(key, null)
	if cached != null:
		return cached
	var m := StandardMaterial3D.new()
	var k := 1.0 - 0.045 * float(shade)
	m.albedo_color = Color(0.93 * k, 0.88 * k, 0.78 * k)
	m.albedo_texture = _sand_albedo()
	m.uv1_triplanar = true
	# 世界空间三平面：贴图跨格连续，不会每 4 米格子重新开始一遍同样的图案。
	m.uv1_world_triplanar = true
	m.uv1_scale = Vector3.ONE * 0.45
	m.roughness = 0.96
	m.metallic = 0.0
	_mat_cache[key] = m
	return m


## 程序化沙地贴图：低频色斑 + 细颗粒 + 沿一个方向的风纹。
## 对比度全部压低：远看是均匀的暖色沙面，近看才有颗粒和十几厘米级的波纹。
## 必须 generate_mipmaps()：Image.create 的 mipmaps=true 只分配空间不填内容，
## 远处会采样到全黑的 mip —— 整片沙丘在二三十米外直接变黑，就是这个原因。
func _sand_albedo() -> ImageTexture:
	if _sand_tex != null:
		return _sand_tex
	var size := 256
	var img := Image.create(size, size, true, Image.FORMAT_RGB8)
	var blotch := FastNoiseLite.new()
	blotch.seed = 20261122
	blotch.frequency = 0.028
	blotch.fractal_octaves = 3
	var grain := FastNoiseLite.new()
	grain.seed = 7717
	grain.frequency = 0.42
	grain.fractal_octaves = 2
	var ripple := FastNoiseLite.new()
	ripple.seed = 331
	ripple.frequency = 0.07
	var base := Color(0.74, 0.68, 0.57)
	for y in size:
		for x in size:
			var b := blotch.get_noise_2d(float(x), float(y)) * 0.5 + 0.5
			var g := grain.get_noise_2d(float(x), float(y))
			# 风纹：条纹方向随噪声缓慢扭动，像被风吹出来的横向波纹。
			var phase := float(y) * 0.45 + ripple.get_noise_2d(float(x) * 1.1, float(y) * 0.45) * 4.0
			var band := sin(phase) * 0.018
			var v := 1.0 + (b - 0.5) * 0.09 + g * 0.035 + band
			img.set_pixel(x, y, Color(
				clampf(base.r * v, 0.0, 1.0),
				clampf(base.g * v, 0.0, 1.0),
				clampf(base.b * v * 0.99, 0.0, 1.0)))
	img.generate_mipmaps()
	_sand_tex = ImageTexture.create_from_image(img)
	return _sand_tex


## 沙土地面：风吹出来的深色斑 + 零星石子（纯视觉）。
##
## 刻意不做逐格亮度抖动：沙地贴图是世界空间连续的，逐格换色会把 4 米网格
## 直接暴露成一张「方格拼布」（俯视尤其明显）。变化交给贴图自带的低频色斑和下面的圆斑。
## 沙面有效亮度约 0.58（贴图基色 0.74/0.68/0.57 × albedo 0.93/0.88/0.78），
## 所以圆斑要压到 0.45 以下才读得出「深色」。
func _ground_sand(p: Node3D, collide := true) -> void:
	_ground(p, mat_sand(0), 0.0, collide)
	var v: int = house_variant(p.position, 37)
	if v < 22:
		ground_disc(p, Vector3(-0.5, GROUND_TOP, 0.4), 0.9, Color(0.52, 0.47, 0.38))
	elif v < 60:
		var m := mat_simple(Color(0.5, 0.46, 0.4), "concrete", 0.5)
		for i in 2:
			var s := 0.14 + 0.05 * float((v + i) % 3)
			add_visual(p, Vector3(-1.0 + float((v + i * 3) % 7) * 0.35, GROUND_TOP + s * 0.3,
				0.9 - float((v + i * 5) % 7) * 0.35), Vector3(s * 1.3, s, s), m,
				Vector3(0.0, float(i), 0.0))


## 沙丘陡坎的水平跨度（米）。俯视时沙丘的边线全靠它起伏：
## 跨度按世界坐标连续变化（1.0~1.4 米），相邻瓦片在公共边上取到同一个值，
## 于是一整条沙丘带的边线是弯的，而不是一条直尺。
const DUNE_RUN_MIN := 0.9
const DUNE_RUN_VAR := 1.0
## 陡坎跨度的绝对上限（米）：再长就成缓坡而不是土坎了。
const DUNE_RUN_MAX := 1.9
## 边线起伏的波长（米）：约两个瓦片一个起伏，幅度够大才看得出弯。
const DUNE_WOBBLE_LEN := 9.0
## 坡脚整体沉到地面以下 6 厘米：坡脚那一段本来就在地面瓦片（顶面 +0.02）底下，
## 与地面贴得只差 2 厘米时导航烘焙会在同一层体素里烘出两套重合的面。
## 沉下去之后地面是唯一的可行走面。
const DUNE_SINK := 0.06
## 起坡处的最小斜率（tan 49° ≈ 1.15）：三档高度都按它反推曲线系数。
## 玩家 floor_max_angle 45°、导航 agent_max_slope 45°，49° 留了 4° 余量。
const DUNE_MIN_SLOPE := 1.15

var _dune_noise: FastNoiseLite


## 沙丘边线的起伏量（0~1）。按世界坐标取噪声：相邻瓦片在公共边上取到同一个值，
## 所以整条沙丘带的边线是连续的，不会一格一格地跳。
func _dune_wobble(w: Vector3) -> float:
	if _dune_noise == null:
		_dune_noise = FastNoiseLite.new()
		_dune_noise.seed = 90210
		_dune_noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
		_dune_noise.frequency = 1.0 / DUNE_WOBBLE_LEN
		_dune_noise.fractal_octaves = 1
	return clampf(_dune_noise.get_noise_2d(w.x, w.z) * 0.5 + 0.5, 0.0, 1.0)


## 沙丘坡面在本地 (x, z) 处的高度。z=+half 是坡脚（沉在地面下），z=-half 是坡顶。
## 陡坎从 -half+run 起、到 -half 抬到顶；run 随世界坐标起伏（1.0~1.4 米）。
##
## **坡度保证**：起坡处的斜率恒为 DUNE_MIN_SLOPE（run 越长曲线越接近直线），
## 越往上越陡，所以整条陡坎处处 ≥ 49°——玩家走不上去（超过 floor_max_angle），
## 导航也烘不上（agent_max_slope 45°），土坎只当掩体和挡视线用。
## run 的上限还额外卡一道 rise/run ≥ DUNE_MIN_SLOPE：矮沙丘（1.2 米）本来就不该
## 有长陡坎，否则会被压到 48° 以下。
func _dune_height(p: Node3D, x: float, z: float, height: float) -> float:
	var half := TileDefsScript.CELL * 0.5
	var rise := height + DUNE_SINK
	# 只沿坡的横向（本地 x）取噪声：竖向也取的话陡坎跨度会随 z 变化，
	# 起坡斜率会被拉平到 48° 以下，坡就可能被踩上去。
	var run := _dune_run(p.transform * Vector3(x, 0.0, -half), height)
	var t := clampf((-half + run - z) / run, 0.0, 1.0)
	var a := minf(1.0, DUNE_MIN_SLOPE * run / rise)
	return -DUNE_SINK + rise * (a * t + (1.0 - a) * t * t)


## 陡坎的水平跨度（米）。sample 是坡面横向上的取样点（世界坐标）：
## 跨度按世界坐标起伏，相邻瓦片在公共边上取到同一个值，
## 所以整条沙丘带的边线是连续的、弯的。
## 上限卡两道：rise/run ≥ DUNE_MIN_SLOPE（否则坡度掉到 48° 以下），
## 以及 DUNE_RUN_MAX（再长就不像土坎了）。
func _dune_run(sample: Vector3, height: float) -> float:
	var rise := height + DUNE_SINK
	var run := DUNE_RUN_MIN + DUNE_RUN_VAR * _dune_wobble(sample)
	return minf(minf(run, rise / DUNE_MIN_SLOPE), DUNE_RUN_MAX)


## 沙丘坡：局部 +Z 侧是坡脚、-Z 侧是坡顶，靠 rot90 摆到四个朝向。
##
## **刻意做成上不去的土坎**：前 60% 进深几乎贴地（沙积出来的坡脚），
## 后 40% 一次抬到顶（1.6 米水平距离内抬 1.2~2.8 米 → 48°~69°）。
## 这样：玩家走不上去（斜坡超过 CharacterBody 的 floor_max_angle，会被当墙）、
## AI 的导航也烘不上（agent_max_slope 45°），土坡只当掩体与挡视线，
## 不会变成"谁先爬上去谁白嫖视野"的制高点。
func _dune_slope(p: Node3D, height := DUNE_H) -> void:
	var mat := mat_sand()
	var seg := DUNE_SEG
	var half := TileDefsScript.CELL * 0.5
	var verts: Array[Vector3] = []
	var uvs: Array[Vector2] = []
	for zi in seg + 1:
		var z := half - TileDefsScript.CELL * float(zi) / float(seg)
		for xi in seg + 1:
			var x := -half + TileDefsScript.CELL * float(xi) / float(seg)
			verts.append(Vector3(x, _dune_height(p, x, z, height), z))
			uvs.append(Vector2(float(xi) / float(seg), float(zi) / float(seg)))
	var row := seg + 1
	var tris: Array[int] = []
	for zi in seg:
		for xi in seg:
			var i0 := zi * row + xi
			var i1 := i0 + 1
			var i2 := i0 + row
			var i3 := i2 + 1
			# 逆时针（从上往下看）：保证法线朝上，否则从上面看是透明的。
			for idx in [i0, i2, i1, i1, i2, i3]:
				tris.append(idx)
	_add_dune_surface(p, verts, uvs, tris, mat)
	# 碰撞：同一批三角形做成 trimesh，走上去是连续的斜面。
	_add_dune_body(p, verts, tris)

	# 坡脚收坡：沿四条边向下拉开 1.5 米。坡件是薄壳，端头又正好垂直于侧坡，
	# 不收坡从坡端看过去就是被背面剔除的空洞；垂直切面又像刀切的土块。
	var ring: Array[Vector3] = []
	for xi in seg + 1:
		ring.append(Vector3(-half + TileDefsScript.CELL * float(xi) / float(seg), 0.0, half))
	for zi in range(1, seg + 1):
		var z := half - TileDefsScript.CELL * float(zi) / float(seg)
		ring.append(Vector3(half, _dune_height(p, half, z, height), z))
	for xi in range(seg - 1, -1, -1):
		ring.append(Vector3(-half + TileDefsScript.CELL * float(xi) / float(seg), height, -half))
	for zi in range(seg - 1, 0, -1):
		var z := half - TileDefsScript.CELL * float(zi) / float(seg)
		ring.append(Vector3(-half, _dune_height(p, -half, z, height), z))
	_add_skirt(p, ring, 0.35)


## 沙丘脊：DUNE_H 高的实心台（碰撞 + 四壁）+ 顶上一条 ~12° 的脊背。
## 台子的四个侧面永远贴着坡件（生成器保证），所以看不见；
## 脊背是三角面。原来脊顶那三条浅色沙纹已删掉 —— 俯视时像跑道标线。
func _dune_crest(p: Node3D, height := DUNE_H, taper := false) -> void:
	var mat := mat_sand()
	var cell := TileDefsScript.CELL
	var body := StaticBody3D.new()
	body.collision_layer = 1
	body.collision_mask = 0
	p.add_child(body)
	add_box(p, Vector3(0, height * 0.5 - 0.1, 0), Vector3(cell, height + 0.2, cell), mat,
		Vector3.ZERO, body)
	# 盒子内部在导航体素里是空心的（Recast 只给面建体素）：2.8 米的台子，盒内地面到
	# 顶有 2.88 米净空，会被烘成一块走不到的孤岛——远郊长街「玩家走不到」里那几十格
	# 就是它。盒内加一块实心板把净空压到 1 米，两层都不再可行走；板比四壁小一圈，
	# 不与任何面共面，不会再引出 edge error。台面本身不受影响。
	var lid := CollisionShape3D.new()
	var lid_box := BoxShape3D.new()
	lid_box.size = Vector3(cell - 0.5, 0.2, cell - 0.5)
	lid.shape = lid_box
	lid.position = Vector3(0.0, 1.1, 0.0)
	body.add_child(lid)

	# 脊背：一条随世界坐标蜿蜒的沙脊（脊线沿本地 X，横向按抛物线隆起）。
	# 俯视时不再是"一格一条直棱"，而是一条连续的弯曲沙脊。
	# 不用"顶面一张皮"：薄壳的开口端会被背面剔除，从某些角度看起来就是空心管/黑腔；
	# 两端各补一片三角封口，碰撞用同一批三角形。
	var rn := 8   # 沿脊线方向的分段
	var rm := 6   # 横跨脊线的分段
	var rhalf := cell * 0.5
	var tverts: Array[Vector3] = []
	var tuvs: Array[Vector2] = []
	var ttris: Array[int] = []
	for zi in rm + 1:
		var z := rhalf - cell * float(zi) / float(rm)
		for xi in rn + 1:
			var x := -rhalf + cell * float(xi) / float(rn)
			var w := p.transform * Vector3(x, 0.0, 0.0)
			# 峰高和峰线位置各用一份错开的噪声：峰高决定脊有多鼓，
			# 峰线偏移决定脊往哪边弯；两者都按世界坐标取，相邻瓦片接得上。
			# 段末收口件：脊背在本地 -X 边收平。不收口的话脊背会在土坎末端
			# 悬出一堵竖墙（鳍），从侧面看就是一块黑板。
			var amp := 1.0
			if taper:
				amp = clampf((x + rhalf) / DUNE_TAPER_LEN, 0.0, 1.0)
				amp = amp * amp * (3.0 - 2.0 * amp)
			var peak_h := DUNE_PEAK * (0.5 + _dune_wobble(w + Vector3(37.0, 0.0, 11.0))) * amp
			var peak_z := DUNE_PEAK_SHIFT * (
				_dune_wobble(w + Vector3(-19.0, 0.0, 53.0)) * 2.0 - 1.0)
			var u := (z - peak_z) / (rhalf - peak_z) if z >= peak_z \
				else (peak_z - z) / (rhalf + peak_z)
			tverts.append(Vector3(x, height + peak_h * (1.0 - u * u), z))
			tuvs.append(Vector2(float(xi) / float(rn), float(zi) / float(rm)))
	var rrow := rn + 1
	for zi in rm:
		for xi in rn:
			var i0 := zi * rrow + xi
			var i1 := i0 + 1
			var i2 := i0 + rrow
			var i3 := i2 + 1
			# 和坡件同一套绕序：从上往下看是逆时针，法线朝上。
			for idx in [i0, i2, i1, i1, i2, i3]:
				ttris.append(idx)
	_add_dune_surface(p, tverts, tuvs, ttris, mat)
	# 两端封口：脊是闭合体，从斜侧面看过去不会看到空心管。
	var cv: Array[Vector3] = []
	var cuv: Array[Vector2] = []
	var ct: Array[int] = []
	for xi: int in [0, rn]:
		var want := Vector3(-1.0, 0.0, 0.0) if xi == 0 else Vector3(1.0, 0.0, 0.0)
		var c0 := tverts[xi]
		for j in range(1, rm):
			_push_tri(cv, ct, c0, tverts[j * rrow + xi], tverts[(j + 1) * rrow + xi], want)
	if cv.size() > 0:
		_add_dune_surface(p, cv, cuv, ct, mat)
	# 碰撞：脊面 + 两端封口（导航烘 STATIC_COLLIDERS，脊顶要能站）。
	# 底面不生成：底面和台子顶面完全共面，两套可行走面叠在同一层体素里，
	# 导航同步会报 edge error。
	var allv: Array[Vector3] = tverts.duplicate()
	allv.append_array(cv)
	var allt: Array[int] = ttris.duplicate()
	for i in ct.size():
		allt.append(ct[i] + tverts.size())
	_add_dune_body(p, allv, allt, body)


## 追加一个三角形，并保证它的正面朝向 want。
## Godot 的正面绕序是顺时针：右手定则法线取反才是朝外的那一面，
## 所以法线和 want 同向时要把后两个顶点对调。
func _push_tri(verts: Array[Vector3], tris: Array[int], a: Vector3, b: Vector3,
		c: Vector3, want: Vector3) -> void:
	var idx := verts.size()
	verts.append(a)
	verts.append(b)
	verts.append(c)
	if (b - a).cross(c - a).dot(want) > 0.0:
		tris.append(idx)
		tris.append(idx + 2)
		tris.append(idx + 1)
	else:
		tris.append(idx)
		tris.append(idx + 1)
		tris.append(idx + 2)


## 沙丘曲面网格：一个 SurfaceTool 面，法线由 generate_normals 平滑生成。
func _add_dune_surface(p: Node3D, verts: Array[Vector3], uvs: Array[Vector2],
		tris: Array[int], mat: Material) -> void:
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for i in tris.size():
		var idx := tris[i]
		if uvs.size() > idx:
			st.set_uv(uvs[idx])
		st.add_vertex(verts[idx])
	st.generate_normals()
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	# material_override 是 GridMapBuilder 合并静态件的分组依据，别只 set_material。
	mi.material_override = mat
	p.add_child(mi)


## 沙丘碰撞：把同一批三角形做成 trimesh（可选的 into 用来和实心台共用一个物理体）。
func _add_dune_body(p: Node3D, verts: Array[Vector3], tris: Array[int],
		into: StaticBody3D = null) -> void:
	var faces := PackedVector3Array()
	for i in tris.size():
		faces.append(verts[tris[i]])
	var body := into
	if body == null:
		body = StaticBody3D.new()
		body.collision_layer = 1
		body.collision_mask = 0
		p.add_child(body)
	var shape := CollisionShape3D.new()
	var concave := ConcavePolygonShape3D.new()
	concave.set_faces(faces)
	shape.shape = concave
	body.add_child(shape)


## 沿一圈轮廓向下拉坡脚（纯视觉，不参与碰撞）。
## 底边沿环外法线斜出 lean 米，坡度约 57°；法线按三角形自己算（不用
## generate_normals），保证朝外，不会出现整片背光黑面。
func _add_skirt(p: Node3D, ring: Array[Vector3], bottom: float, lean := DUNE_LEAN) -> void:
	var count := ring.size()
	if count < 3:
		return
	var outs: Array[Vector3] = []
	for i in count:
		var prev := ring[(i + count - 1) % count]
		var next := ring[(i + 1) % count]
		var out := (next - prev).cross(Vector3.UP)
		if out.length_squared() < 0.000001:
			out = Vector3.ZERO
		else:
			out = out.normalized()
		outs.append(out)
	# 三排顶点：边缘 → 半坡 → 地下。横向按 u^0.7 外扩、竖向按 (1-u)^1.5 下落，
	# 得到"上陡下缓"的凸形沙坡脚；两片垂直坡相交时也不会留下又深又黑的尖沟。
	var rows := 3
	var pts: Array = []
	for j in rows + 1:
		var u := float(j) / float(rows)
		var spread := lean * pow(u, 0.7)
		var drop := pow(1.0 - u, 1.5)
		var row: Array[Vector3] = []
		for i in count:
			row.append(Vector3(
				ring[i].x + outs[i].x * spread,
				-bottom + (ring[i].y + bottom) * drop,
				ring[i].z + outs[i].z * spread))
		pts.append(row)
	var st := SurfaceTool.new()
	st.begin(Mesh.PRIMITIVE_TRIANGLES)
	for j in rows:
		var a: Array = pts[j]
		var b: Array = pts[j + 1]
		for i in count:
			var k := (i + 1) % count
			var nrm: Vector3 = (b[i] - a[i]).cross(a[k] - a[i])
			if nrm.length_squared() < 0.000001:
				continue
			nrm = nrm.normalized()
			for v in [a[i], b[i], a[k], a[k], b[i], b[k]]:
				st.set_normal(nrm)
				st.add_vertex(v)
	var mi := MeshInstance3D.new()
	mi.mesh = st.commit()
	mi.material_override = mat_sand()
	p.add_child(mi)

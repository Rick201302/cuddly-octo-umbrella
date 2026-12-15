extends RefCounted

## 废弃工厂 IND-04 的程序化布局生成器。
##
## 目标：不再维护一张固定 JSON + 三栋整栋场景，而是按部署台选的「地图大小」
## 现算一张「瓦片底图 + 模块化房间」的布局。小型/中型/大型只改格数与房间数，
## 区域关系、门的位置、楼梯与巡逻点都由同一套规则推出来。
##
## 区域：
##   西北主厂房  — 外壳 + 二层维修走廊 + 东侧一排功能房（储存/控制/维修/休息）
##   东侧装卸场  — 装卸台、旧卡车、集装箱、托盘、叉车、路灯
##   东南办公楼  — 两层外壳 + 一层接待/办公/档案、二层会议/经理/走廊
##   南侧道路    — 主入口、门卫室、停车区、废弃车辆与固定掩体
##
## 所有坐标都是格坐标（2.5 m/格），模块构建器按格边界换算世界坐标。

const TileDefsScript := preload("res://scripts/game/tile_defs.gd")

const CELL := 2.5

const SIZES := {
	"small": {"cols": 32, "rows": 28, "strip_rooms": 3, "office_w": 8, "office_d": 6},
	"medium": {"cols": 40, "rows": 34, "strip_rooms": 4, "office_w": 10, "office_d": 8},
	"large": {"cols": 48, "rows": 40, "strip_rooms": 5, "office_w": 12, "office_d": 9},
}

const ROOM_TYPES := {
	3: ["storage", "control", "maintenance"],
	4: ["storage", "storage", "control", "maintenance"],
	5: ["storage", "storage", "control", "maintenance", "break"],
}

var _key := "medium"
var _cols := 40
var _rows := 34
var _origin := Vector3.ZERO

var _fx := 2
var _fz := 2
var _fw := 20
var _fd := 19
var _hall_w := 14
var _yx := 22
var _yw := 16
var _ox := 28
var _oz := 22
var _ow := 10
var _od := 8

var _store_rc := Rect2i()
var _util_rc := Rect2i()
var _lanes: Array[Rect2i] = []

var _tiles: Array = []
var _modules: Array = []
var _spawns: Array = []
var _occupied: Array = []
var _layout: Dictionary = {}


## 生成 IND-04 废弃工厂的整张布局字典：先定格网尺寸与各功能区矩形，
## 再依次搭厂房、办公楼、院子、道路、围栏与远景，最后把刷怪点收进 enemy_spawn_points。
## 返回的字典直接交给 grid_map_builder.build；内部收集数组每次调用都重建。
func build(map_size: String) -> Dictionary:
	_key = map_size if SIZES.has(map_size) else "medium"
	var s: Dictionary = SIZES[_key]
	_cols = int(s["cols"])
	_rows = int(s["rows"])
	_origin = Vector3(-float(_cols) * CELL * 0.5, 0.0, -float(_rows) * CELL * 0.5)
	_tiles = []
	_modules = []
	_spawns = []
	_occupied = []
	_lanes = []

	_plan_zones(s)
	_layout = {
		"name": "废弃工厂IND-04",
		"map_size": _key,
		"version": 2,
		"cell": CELL,
		"cols": _cols,
		"rows": _rows,
		"origin": [_origin.x, 0.0, _origin.z],
		"expand": {"x": 1, "z": 1},
		"rules": [{"type": "ground", "id": "ground_concrete"}],
		# 外围围栏由 _build_perimeter 的纯铁丝网负责，别再让通用围墙围一圈。
		"boundary_walls": false,
		"tiles": _tiles,
		"modules": _modules,
		"enemy_spawn_points": _spawns,
		"player_spawn": [_world(_cols / 2, _rows - 4).x, 0.1,
			_world(_cols / 2, _rows - 4).z],
		"zones": {
			"factory": _zone(_fx, _fz, _fw, _fd),
			"hall": _zone(_fx, _fz, _hall_w, _fd),
			"strip": _zone(_fx + _hall_w, _fz, _fw - _hall_w, _fd),
			"yard": _zone(_yx, _fz, _yw, _fd),
			"office": _zone(_ox, _oz, _ow, _od),
			"road": _zone(0, _rows - 3, _cols, 3),
			"annex_store": _zone(_store_rc.position.x, _store_rc.position.y,
				_store_rc.size.x, _store_rc.size.y),
			"annex_utility": _zone(_util_rc.position.x, _util_rc.position.y,
				_util_rc.size.x, _util_rc.size.y),
		},
	}

	_build_factory(s)
	_build_office(s)
	_build_annexes(s)
	_build_yard(s)
	_build_roads(s)
	_build_perimeter(s)
	_build_backdrop()
	_collect_spawns(s)
	return _layout


# ---------------------------------------------------------------- 区域划分

func _plan_zones(s: Dictionary) -> void:
	_fx = 2
	_fz = 2
	var fx2 := int(round(float(_cols) * 0.56))
	var fz2 := int(round(float(_rows) * 0.56))
	_fw = maxi(14, fx2 - _fx)
	_fd = maxi(13, fz2 - _fz)
	_hall_w = clampi(int(round(float(_fw) * 0.68)), 10, _fw - 4)
	_yx = _fx + _fw
	_yw = maxi(6, _cols - 2 - _yx)

	_ow = clampi(int(s["office_w"]), 7, _cols - 8)
	_od = clampi(int(s["office_d"]), 5, _rows - 6)
	_ox = _cols - 2 - _ow
	_oz = _rows - 4 - _od
	# 办公楼不和老厂房贴在一起：至少留一格消防通道。
	if _oz < _fz + _fd + 1:
		_od = maxi(4, _rows - 4 - (_fz + _fd + 1))
		_oz = _rows - 4 - _od
	_plan_annexes()


## 附属小建筑：南侧缺口西段一座备件库（单层可进入），办公楼西北角一座动力站
## （两层小楼，可上二层）。都放在南侧缺口里，不压到办公楼、货场和停车场。
func _plan_annexes() -> void:
	var gx0 := _fx + 2
	var gz0 := _fz + _fd + 1
	var ecx := _cols / 2
	match _key:
		"small":
			_store_rc = Rect2i(gx0 + 5, gz0, 5, 3)
			_util_rc = Rect2i(ecx + 2, gz0 + 4, 3, 3)
		"large":
			_store_rc = Rect2i(gx0 + 11, gz0, 8, 5)
			_util_rc = Rect2i(ecx + 2, gz0 + 7, 5, 5)
		_:
			_store_rc = Rect2i(gx0 + 8, gz0, 6, 4)
			_util_rc = Rect2i(ecx + 2, gz0 + 6, 5, 4)


func _world(gx: int, gz: int) -> Vector3:
	return _origin + Vector3((float(gx) + 0.5) * CELL, 0.0,
		(float(gz) + 0.5) * CELL)


func _cell_x(gx: float) -> float:
	return _origin.x + gx * CELL


func _cell_z(gz: float) -> float:
	return _origin.z + gz * CELL


## 给自检/截图用的世界矩形：x/z 是左上角，w/d 是米。
func _zone(gx: int, gy: int, gw: int, gd: int) -> Dictionary:
	return {
		"x": _cell_x(float(gx)), "z": _cell_z(float(gy)),
		"w": float(gw) * CELL, "d": float(gd) * CELL,
	}


# ---------------------------------------------------------------- 主厂房

func _build_factory(s: Dictionary) -> void:
	var h := 7.0
	var n := int(s["strip_rooms"])
	var types: Array = ROOM_TYPES.get(n, ROOM_TYPES[4])

	# 外壳：四面都开门，东墙每间房一扇装卸门，北/南/西各留公共入口。
	var doors: Array = [
		{"side": "north", "at": 0.16, "w": 4.0, "kind": "door"},
		{"side": "north", "at": 0.40, "w": 4.0, "kind": "door"},
		{"side": "south", "at": 0.20, "w": 4.6, "kind": "door"},
		{"side": "south", "at": 0.46, "w": 4.6, "kind": "door"},
		# 南侧新入口：正对进场大道，货车从这里直接倒进大厅。
		{"side": "south", "at": 0.88, "w": 4.0, "kind": "door"},
		{"side": "west", "at": 0.5, "w": 4.0, "kind": "door"},
	]
	var windows: Array = [
		{"side": "north", "at": 0.28, "w": 3.0, "kind": "window"},
		{"side": "north", "at": 0.55, "w": 3.0, "kind": "window"},
		{"side": "north", "at": 0.78, "w": 2.6, "kind": "window"},
		{"side": "south", "at": 0.30, "w": 2.6, "kind": "window"},
		{"side": "south", "at": 0.50, "w": 2.6, "kind": "window"},
		{"side": "south", "at": 0.67, "w": 2.4, "kind": "window"},
		{"side": "west", "at": 0.2, "w": 3.0, "kind": "window"},
		{"side": "west", "at": 0.78, "w": 3.0, "kind": "window"},
	]
	# 东墙：每间功能房一扇门，直接落到装卸平台；中段再补两扇窗。
	var bounds := _room_bounds(n)
	for i in n:
		var zc := float(bounds[i] + bounds[i + 1]) * 0.5
		doors.append({"side": "east", "at": (zc - _fz) / float(_fd),
			"w": 3.4, "kind": "door"})
	_add_module({
		"kind": "factory_shell", "x": _fx, "y": _fz, "w": _fw, "d": _fd,
		"height": h, "doors": doors, "windows": windows,
	})
	_occupy(Rect2i(_fx, _fz, _fw, _fd))

	# 东侧功能房：一条纵向隔墙 + 房间之间的横墙，门朝大厅和邻房都开。
	var strip_x := _fx + _hall_w
	var vdoors: Array = []
	var vwins: Array = []
	for i in n:
		var zc := (float(bounds[i]) + float(bounds[i + 1])) * 0.5
		var at := (zc - _fz) / float(_fd)
		vdoors.append({"at": at, "w": 3.0, "kind": "door"})
		if String(types[i]) == "control":
			vwins.append({"at": at + 0.085, "w": 2.0, "kind": "window",
				"sill": 1.0, "h": 1.4})
	_add_module({
		"kind": "wall_run", "axis": "z", "x": strip_x, "y": _fz,
		"length": _fd, "height": h, "thickness": 0.24, "mat": "concrete",
		"doors": vdoors, "windows": vwins,
	})
	for i in range(1, n):
		var bz: int = int(bounds[i])
		_add_module({
			"kind": "wall_run", "axis": "x", "x": strip_x, "y": bz,
			"length": _fw - _hall_w, "height": h, "thickness": 0.2,
			"mat": "concrete",
			"doors": [{"at": 0.5, "w": 2.4, "kind": "door"}],
		})

	# 每个功能房的陈设与局部照明。
	for i in n:
		var rx := strip_x
		var ry: int = int(bounds[i])
		var rw := _fw - _hall_w
		var rd: int = int(bounds[i + 1]) - int(bounds[i])
		_add_module({
			"kind": "fitout", "room": String(types[i]),
			"x": rx, "y": ry, "w": rw, "d": rd, "height": 4.4,
		})

	# 大厅：设备与高棚灯。北侧留出维修走廊和两部楼梯的位置。
	_add_module({
		"kind": "fitout", "room": "hall", "x": _fx, "y": _fz + 2,
		"w": _hall_w, "d": _fd - 2, "height": h,
	})
	_add_module({
		"kind": "catwalk", "x": _fx + 1, "y": _fz + 1,
		"w": _hall_w - 2, "d": 1, "height": 4.2,
	})


func _room_bounds(n: int) -> Array:
	var out: Array = [_fz]
	for i in range(1, n):
		out.append(_fz + int(round(float(_fd) * float(i) / float(n))))
	out.append(_fz + _fd)
	return out


# ---------------------------------------------------------------- 办公楼

func _build_office(s: Dictionary) -> void:
	var h := 7.0
	var stair_x := _ox + _ow - 2
	# 一层南门、西门、北门三处独立入口；二层只留窗。
	var doors: Array = [
		{"side": "west", "at": 0.28, "w": 2.6, "kind": "door"},
		{"side": "north", "at": 0.18, "w": 2.6, "kind": "door"},
		{"side": "south", "at": 0.22, "w": 2.8, "kind": "door"},
	]
	var windows: Array = [
		{"side": "north", "at": 0.42, "w": 2.2, "kind": "window"},
		{"side": "north", "at": 0.66, "w": 2.2, "kind": "window"},
		{"side": "north", "at": 0.88, "w": 1.8, "kind": "window"},
		{"side": "south", "at": 0.52, "w": 2.4, "kind": "window"},
		{"side": "south", "at": 0.78, "w": 2.4, "kind": "window"},
		{"side": "west", "at": 0.62, "w": 2.2, "kind": "window"},
		{"side": "east", "at": 0.35, "w": 2.2, "kind": "window"},
		{"side": "east", "at": 0.70, "w": 2.2, "kind": "window"},
	]
	_add_module({
		"kind": "office_shell", "x": _ox, "y": _oz, "w": _ow, "d": _od,
		"height": h, "doors": doors, "windows": windows,
	})
	_occupy(Rect2i(_ox, _oz, _ow, _od))

	var back_d := _od - 3
	var mid_x := _ox + maxi(3, int(round(float(_ow) * 0.45)))
	# 一层：前台（南侧）、办公室（西北）、档案室（东北）、楼梯间（东侧）。
	_add_module({
		"kind": "wall_run", "axis": "x", "x": _ox, "y": _oz + back_d,
		"length": _ow - 2, "height": 3.2, "thickness": 0.16,
		"doors": [{"at": 0.5, "w": 2.2, "kind": "door"}],
	})
	_add_module({
		"kind": "wall_run", "axis": "z", "x": mid_x, "y": _oz,
		"length": back_d, "height": 3.2, "thickness": 0.16,
		"doors": [{"at": 0.6, "w": 2.0, "kind": "door"}],
	})
	_add_module({
		"kind": "wall_run", "axis": "z", "x": stair_x, "y": _oz,
		"length": _od, "height": 3.2, "thickness": 0.16,
		# 楼梯间门必须对准梯段起步点（z1 往北 1.2 m）；原来门在北侧 1.3 m 处，
		# 推门进去正撞在梯段侧面，人就卡住了。
		# 注意 _od 是格数，墙长要换成米，否则门会跑到楼梯中段。
		"doors": [{"at": 1.0 - 1.2 / (float(_od) * CELL), "w": 2.2, "kind": "door"}],
	})
	_add_module({"kind": "fitout", "room": "reception", "x": _ox,
		"y": _oz + back_d, "w": _ow - 2, "d": 3, "height": 3.2})
	_add_module({"kind": "fitout", "room": "office", "x": _ox, "y": _oz,
		"w": mid_x - _ox, "d": back_d, "height": 3.2})
	_add_module({"kind": "fitout", "room": "archive", "x": mid_x, "y": _oz,
		"w": stair_x - mid_x, "d": back_d, "height": 3.2})

	# 二层：北侧会议室 + 经理室，南侧走廊；楼梯间保持贯通。
	var upper_back := _od - 2
	var meet_x := _ox + maxi(3, int(round(float(_ow) * 0.42)))
	_add_module({
		"kind": "wall_run", "axis": "z", "x": meet_x, "y": _oz,
		"length": upper_back, "height": 3.0, "base": 3.4,
		"thickness": 0.16, "doors": [{"at": 0.55, "w": 2.0, "kind": "door"}],
	})
	_add_module({
		"kind": "wall_run", "axis": "x", "x": _ox, "y": _oz + upper_back,
		"length": _ow - 2, "height": 3.0, "base": 3.4,
		"thickness": 0.16,
		"doors": [{"at": 0.25, "w": 2.0, "kind": "door"},
			{"at": 0.72, "w": 2.0, "kind": "door"}],
	})
	_add_module({"kind": "fitout", "room": "meeting", "x": _ox, "y": _oz,
		"w": meet_x - _ox, "d": upper_back, "height": 3.4})
	_add_module({"kind": "fitout", "room": "manager", "x": meet_x, "y": _oz,
		"w": stair_x - meet_x, "d": upper_back, "height": 3.4})
	_add_module({"kind": "fitout", "room": "corridor", "x": _ox,
		"y": _oz + upper_back, "w": _ow - 2, "d": 2, "height": 3.4})


# ---------------------------------------------------------------- 附属小建筑

## 备件库 + 动力站。备件库是可进入的单层库房（storage 陈设），动力站是两层小楼，
## 首层放发电机与铁皮柜；两座楼都把「厂区南侧缺口」切成有层次的街块而不是空地。
func _build_annexes(s: Dictionary) -> void:
	var store := _store_rc
	var util := _util_rc
	# 备件库：南门正对货车区，四面都有窗。
	_add_module({
		"kind": "factory_shell", "x": store.position.x, "y": store.position.y,
		"w": store.size.x, "d": store.size.y, "height": 4.4,
		# storage 陈设沿南北墙摆货架，只有西侧居中这一条进门通道是空的。
		"doors": [{"side": "west", "at": 0.5, "w": 3.2, "kind": "door"}],
		"windows": [
			{"side": "south", "at": 0.16, "w": 1.6, "kind": "window"},
			{"side": "south", "at": 0.84, "w": 1.6, "kind": "window"},
			{"side": "west", "at": 0.18, "w": 1.6, "kind": "window"},
			{"side": "west", "at": 0.82, "w": 1.6, "kind": "window"},
			{"side": "east", "at": 0.5, "w": 1.6, "kind": "window"},
			{"side": "north", "at": 0.5, "w": 1.6, "kind": "window"},
		],
	})
	_occupy(store)
	_add_module({"kind": "fitout", "room": "storage", "x": store.position.x,
		"y": store.position.y, "w": store.size.x, "d": store.size.y, "height": 4.4})

	# 动力站：西门朝进场大道，两层小楼；首层塞发电机/铁皮柜提供不同高度的掩体。
	_add_module({
		"kind": "office_shell", "x": util.position.x, "y": util.position.y,
		"w": util.size.x, "d": util.size.y, "height": 5.4,
		"doors": [{"side": "west", "at": 0.5, "w": 2.2, "kind": "door"}],
		"windows": [
			{"side": "west", "at": 0.18, "w": 1.6, "kind": "window"},
			{"side": "north", "at": 0.5, "w": 1.6, "kind": "window"},
			{"side": "east", "at": 0.5, "w": 1.6, "kind": "window"},
			{"side": "south", "at": 0.5, "w": 1.6, "kind": "window"},
		],
	})
	if util.size.x >= 4:
		_add_tile("generator", util.position.x + 1, util.position.y, 0)
		_add_tile("locker", util.position.x + 2, util.position.y, 0)
		_add_tile("locker", util.position.x + 2, util.position.y + util.size.y - 1, 0)
	else:
		_add_tile("generator", util.position.x + 1, util.position.y, 0)
	_occupy(util)


# ---------------------------------------------------------------- 装卸货场

func _build_yard(s: Dictionary) -> void:
	# 货场所有摆位都用 _yw/_fd 的比例算，小图 12 格、大图 19 格时不会全挤在西侧。
	var fx: Callable = func(f: float) -> int:
		return _yx + clampi(int(round(float(_yw) * f)), 2, _yw - 2)
	var fz: Callable = func(f: float) -> int:
		return _fz + clampi(int(round(float(_fd) * f)), 1, _fd - 2)

	# 装卸台贴着厂房东墙，房间门直接落到台面上。
	_add_module({
		"kind": "yard_platform", "x": _yx, "y": _fz + 1, "w": 2,
		"d": _fd - 2, "height": 0.45, "canopy": 4.8,
	})
	_occupy(Rect2i(_yx, _fz + 1, 2, _fd - 2))

	# 旧卡车：车头朝北，车尾对平台；放在货场前 1/4 处。
	var truck_x: int = fx.call(0.22)
	var truck_y: int = fz.call(0.52)
	_add_module({"kind": "truck", "x": truck_x, "y": truck_y,
		"w": 2, "d": 3, "rot": 0})
	_occupy(Rect2i(truck_x - 1, truck_y - 1, 3, 4))

	# 叉车：货场中段靠南，离出生点远一点。
	var fork_x: int = fx.call(0.56)
	var fork_y: int = fz.call(0.86)
	_add_module({"kind": "forklift", "x": fork_x, "y": fork_y,
		"w": 1, "d": 2, "rot": 0})
	_occupy(Rect2i(fork_x, fork_y, 1, 2))

	# 货柜：贴着货场北端码放，按比例往东排，避开 x≈0.55 的出生点与南北主通道。
	var box_x: int = fx.call(0.62)
	_add_module({"kind": "container", "x": box_x, "y": _fz + 1,
		"w": 3, "d": 1, "rot": 0, "paint": "red"})
	_add_module({"kind": "container", "x": box_x, "y": _fz + 3,
		"w": 3, "d": 1, "rot": 0, "paint": "blue"})
	_occupy(Rect2i(box_x, _fz + 1, 3, 1))
	_occupy(Rect2i(box_x, _fz + 3, 3, 1))

	# 零散货物：按比例铺开，小图自动跳过放不下的点。
	var props: Array = [
		["crates", 0.30, 0.10, 0], ["crates", 0.62, 0.30, 1],
		["pallet", 0.18, 0.10, 0], ["pallet", 0.22, 0.10, 0],
		["pallet", 0.32, 0.22, 1], ["pallet", 0.36, 0.22, 1],
		["oil_drum", 0.44, 0.24, 0], ["oil_drum", 0.44, 0.30, 0],
		["tire_stack", 0.72, 0.16, 0], ["tire_stack", 0.70, 0.62, 0],
		["cable_spool", 0.66, 0.44, 0], ["cable_spool", 0.24, 0.68, 0],
		["barrel_fire", 0.46, 0.68, 0], ["rubble_pile", 0.14, 0.92, 0],
		["sandbag", 0.14, 0.76, 0], ["sandbag", 0.52, 0.94, 0],
		["barricade", 0.10, 0.42, 1], ["wood_pallet", 0.78, 0.40, 0],
		["concrete_block", 0.78, 0.72, 0], ["concrete_block", 0.82, 0.72, 0],
	]
	for raw: Array in props:
		_add_tile(String(raw[0]), fx.call(float(raw[1])), fz.call(float(raw[2])),
			int(raw[3]))

	# 货场东侧再补三组：大图 _yw 接近 19 格，中段留空会被一眼看穿。
	for extra: Array in [[0.74, 0.52, "crates"], [0.86, 0.34, "cable_spool"],
			[0.64, 0.80, "sandbag"], [0.88, 0.68, "oil_drum"]]:
		_add_tile(String(extra[2]), fx.call(float(extra[0])), fz.call(float(extra[1])), 0)

	# 工业物件：沿货场东缘与南缘摆铁皮柜、发电机、废冰箱，补不同高度的掩体。
	for extra2: Array in [["locker", 0.44, 0.44, 0], ["generator", 0.82, 0.86, 0],
			["fridge", 0.52, 0.24, 0], ["locker", 0.56, 0.34, 0],
			["sandbag", 0.26, 0.86, 0], ["cable_spool", 0.90, 0.20, 0]]:
		_add_tile(String(extra2[0]), fx.call(float(extra2[1])),
			fz.call(float(extra2[2])), int(extra2[3]))

	# 货场路灯：北、南、中央各一盏，按比例放，大图也不会有大片全黑。
	_add_module({"kind": "point_lamp", "x": _yx + 1, "y": _fz + _fd - 1,
		"street": true})
	_add_module({"kind": "point_lamp", "x": fx.call(0.9), "y": fz.call(0.08),
		"street": true})
	_add_module({"kind": "point_lamp", "x": fx.call(0.5), "y": fz.call(0.5),
		"street": true})


# ---------------------------------------------------------------- 道路与入口

func _build_roads(s: Dictionary) -> void:
	var road_z0 := _rows - 3
	# 南侧主路：整幅铺沥青。
	for gx in _cols:
		for gz in range(road_z0, _rows):
			_add_ground("ground_asphalt", gx, gz, 0)
	# 路缘与中心虚线：沥青瓦片本身接近黑色，不加浅色边线会像地图缺了一条。
	var gate_c := int(_cols / 2)
	for gx in _cols:
		if absi(gx - gate_c) > 3:
			_add_ground("ground_sidewalk", gx, road_z0 - 1, 0)
	for gx in range(1, _cols - 1, 4):
		_add_ground("ground_sidewalk", gx, road_z0 + 1, 0)
	# 从大门向北的进场支路。
	for gz in range(_fz + _fd + 1, road_z0):
		for gx in [int(_cols / 2) - 1, int(_cols / 2), int(_cols / 2) + 1]:
			_add_ground("ground_asphalt", gx, gz, 0)

	# 停车区：厂房与办公楼之间，铺人行道砖并放两辆废弃车辆。
	var pz0 := _fz + _fd + 2
	# 备件库占了停车区东端，停车位只能铺到库房西墙之前。
	var px1 := mini(_ox - 2, mini(_fx + 12, _store_rc.position.x))
	# 停车区用混凝土：沥青瓦片是 0.17 的近黑色，和厂区混凝土一对比像个坑。
	for gx in range(_fx + 1, maxi(_fx + 2, px1)):
		for gz in range(pz0, mini(_rows - 5, pz0 + 9)):
			_add_ground("ground_concrete", gx, gz, 0)
	# 停车位分隔线：每 3 格一条人行道砖，远看就是白线。
	for gx in range(_fx + 2, maxi(_fx + 2, px1), 3):
		for gz in range(pz0 + 1, mini(_rows - 5, pz0 + 8)):
			_add_ground("ground_sidewalk", gx, gz, 0)
	# 几块开裂路面打破整片沥青。
	for spec: Array in [[_fx + 2, pz0 + 3], [_fx + 6, pz0 + 6], [_fx + 9, pz0 + 4]]:
		_add_ground("ground_cracked", int(spec[0]), int(spec[1]), 0)
	_add_tile("car_wreck", _fx + 3, pz0 + 2, 0)
	_add_tile("car_wreck", _fx + 8, pz0 + 5, 1)
	_add_tile("concrete_block", _fx + 5, pz0 + 1, 0)
	_add_tile("concrete_block", _fx + 6, pz0 + 1, 0)
	_add_tile("cable_spool", _fx + 10, pz0 + 6, 0)
	_add_tile("traffic_cone", _fx + 2, pz0 + 7, 0)
	_add_tile("traffic_cone", _fx + 3, pz0 + 7, 0)
	_add_tile("tire_stack", _fx + 10, pz0 + 2, 0)
	_add_tile("oil_drum", _fx + 7, pz0 + 8, 0)
	_add_tile("rubble_pile", _fx + 4, pz0 + 6, 0)
	_add_tile("bus_wreck", _fx + 1, pz0 + 4, 1)

	# 厂区中央通道：新加了备件库/动力站，原先的对角线掩体不再适用。
	# 先划出「必须留空」的路线，掩体只落在路线之外，保证每条通道都走得通。
	var gap_x0 := _fx + 2
	var gap_x1 := _ox - 2
	var gap_z0 := _fz + _fd + 1
	var gap_z1 := mini(_rows - 5, _oz + _od)
	_lanes = []
	var road_z := _rows - 3
	var ecx := _cols / 2
	# 进场大道（3 格宽）从厂房南门一路到路缘。
	_lanes.append(Rect2i(ecx - 1, gap_z0, 3, road_z - gap_z0))
	# 办公楼前小广场（只到动力站北墙前一排）。
	_lanes.append(Rect2i(ecx + 2, gap_z0, _ox - ecx - 2,
		maxi(1, _util_rc.position.y - gap_z0 - 1)))
	# 备件库正门出去的两格宽通道。
	_lanes.append(Rect2i(_store_rc.position.x + _store_rc.size.x / 2 - 1,
		_store_rc.end.y, 2, 2))
	# 南侧人行道整条留空；停车场的行车道（靠南两排）也留空。
	_lanes.append(Rect2i(1, road_z - 1, _cols - 2, 1))
	_lanes.append(Rect2i(_fx + 1, pz0 + 3, maxi(1, px1 - _fx - 1), 2))

	# 服务角：备件库东南装卸角、动力站北墙检修角、停车位北端物料角。
	# 三个角都贴着新建筑，掩体高度有高有低（混凝土块/铁皮柜高、沙袋/油桶低）。
	var sc := _store_rc.end.x - 1
	var sy := _store_rc.end.y
	_group_open([
		["oil_drum", sc - 1, sy, 0], ["sandbag", sc, sy, 0],
		["tire_stack", sc, sy + 1, 0], ["crates", sc - 1, sy + 1, 0],
		["concrete_block", sc, sy + 2, 0],
	])
	_group_open([
		["generator", _util_rc.position.x, _util_rc.position.y - 1, 0],
		["oil_drum", _util_rc.position.x + 1, _util_rc.position.y - 1, 0],
		["barricade", _util_rc.position.x + 2, _util_rc.position.y - 1, 0],
	])
	# 停车位北端的铁皮柜组已移除：紧贴既有混凝土块会产生导航薄片（large 实测多 2 条短边）。

	# 备件库南面与西南前区：逐格尝试的补点，撞到通道或已有物件就自动跳过。
	for spec2: Array in [
		[_store_rc.position.x, _store_rc.end.y, "oil_drum"],
		[_store_rc.position.x, _store_rc.end.y + 1, "concrete_block"],
		[_store_rc.position.x + 1, _store_rc.end.y + 1, "oil_drum"],
		[_store_rc.position.x + 2, _store_rc.end.y + 2, "sandbag"],
		[_store_rc.position.x + 3, _store_rc.end.y + 2, "cable_spool"],
		[_store_rc.position.x + 2, _store_rc.end.y + 3, "barricade"],
		[_store_rc.end.x - 2, _store_rc.end.y + 3, "tire_stack"],
		[_store_rc.end.x - 3, _store_rc.end.y + 4, "oil_drum"],
		# 停车场地块保持原有布置：换成沙袋/木箱会加宽碰撞体并让 large 产生导航薄片。
	]:
		_add_tile_open(String(spec2[2]), int(spec2[0]), int(spec2[1]), 0)

	var chain: Array = [
		["concrete_block", 0.0], ["barricade", 0.08], ["sandbag", 0.18],
		["cable_spool", 0.27], ["oil_drum", 0.36], ["tire_stack", 0.45],
		["rubble_pile", 0.54], ["concrete_block", 0.63], ["sandbag", 0.72],
		["barricade", 0.81], ["oil_drum", 0.90], ["tire_stack", 0.97],
	]
	if gap_x1 > gap_x0 + 3 and gap_z1 > gap_z0 + 3:
		for item: Array in chain:
			var t := float(item[1])
			var gx := int(round(lerpf(float(gap_x0), float(gap_x1), t)))
			var gz := int(round(lerpf(float(gap_z0), float(gap_z1),
				0.15 + t * 0.7)))
			# 交错摆放，别排成一条直线，否则一眼看穿整条通道。
			if int(t * 100.0) % 2 == 1:
				gz = clampi(gz + 1, gap_z0, gap_z1)
			_add_tile_open(String(item[0]), gx, gz, 0)
		_add_tile_open("car_wreck", gap_x0 + 2, gap_z0 + 1, 0)
		_add_tile_open("sandbag", gap_x1 - 1, gap_z1 - 1, 0)
		# 再铺几组三点掩体：大图缺口接近 60×40 m，只靠一条对角线还是空。
		# 组的位置用缺口比例，小图自动少铺，大图铺满。
		var clusters: Array = [
			[0.16, 0.26], [0.40, 0.18], [0.64, 0.32], [0.28, 0.58],
			[0.52, 0.66], [0.78, 0.50], [0.12, 0.80], [0.70, 0.82],
		]
		var extra := 8 if gap_x1 - gap_x0 > 24 else 4
		for ci in mini(extra, clusters.size()):
			var c: Array = clusters[ci]
			var cx := int(round(lerpf(float(gap_x0), float(gap_x1), float(c[0]))))
			var cz := int(round(lerpf(float(gap_z0), float(gap_z1), float(c[1]))))
			# 整组落位：任意一格压到路线或已占格就整组跳过，不留半截掩体。
			var group: Array = [
				["concrete_block", cx, cz, 0], ["sandbag", cx + 1, cz, 0],
				["oil_drum", cx, cz + 1, 0],
			]
			if ci % 2 == 0:
				group.append(["tire_stack", cx + 1, cz + 1, 0])
			_group_open(group)

	# 大块混凝土地面太干净，补裂纹/泥土/碎石斑块，把整片平地打散。
	if gap_x1 > gap_x0 + 3 and gap_z1 > gap_z0 + 3:
		var patches: Array = [
			[0.12, 0.18, "ground_cracked"], [0.34, 0.30, "ground_dirt"],
			[0.55, 0.20, "ground_cracked"], [0.72, 0.40, "ground_dirt"],
			[0.20, 0.55, "ground_cracked"], [0.44, 0.62, "ground_rubble"],
			[0.63, 0.70, "ground_cracked"], [0.84, 0.60, "ground_dirt"],
			[0.30, 0.82, "ground_cracked"], [0.58, 0.86, "ground_dirt"],
			[0.08, 0.40, "ground_rubble"], [0.48, 0.48, "ground_cracked"],
		]
		for p: Array in patches:
			_add_ground(String(p[2]),
				int(round(lerpf(float(gap_x0), float(gap_x1), float(p[0])))),
				int(round(lerpf(float(gap_z0), float(gap_z1), float(p[1])))), 0)

	# 厂房西侧外墙的巡逻路线：贴着围墙放两处掩体，别让西侧成死胡同。
	_add_tile("barricade", 1, _fz + int(float(_fd) * 0.35), 1)
	_add_tile("oil_drum", 1, _fz + int(float(_fd) * 0.62), 0)
	_add_tile("tire_stack", 1, _fz + int(float(_fd) * 0.78), 0)

	# 门卫室 + 大门。
	var gate_x := int(_cols / 2)
	_add_module({"kind": "gatehouse", "x": gate_x - 8, "y": _rows - 6,
		"w": 4, "d": 3, "height": 3.2})
	_occupy(Rect2i(gate_x - 8, _rows - 6, 4, 3))
	_add_module({"kind": "gate", "x": gate_x, "y": _rows - 2, "w": 1, "d": 1})

	# 主路路灯与入口掩体。
	for lx in [6, int(_cols * 0.3), int(_cols * 0.7), _cols - 6]:
		_add_module({"kind": "point_lamp", "x": lx, "y": _rows - 2,
			"street": true})
	_add_tile("sandbag", gate_x - 3, _rows - 3, 0)
	_add_tile("sandbag", gate_x + 2, _rows - 3, 0)
	_add_tile("barricade", gate_x - 1, _rows - 2, 0)
	_add_tile("billboard", _cols - 4, _rows - 4, 0)
	_add_tile("dead_tree", 2, _rows - 4, 0)
	_add_tile("traffic_cone", gate_x - 5, _rows - 2, 0)
	_add_tile("traffic_cone", gate_x + 5, _rows - 2, 0)
	_add_tile("hydrant", gate_x + 6, _rows - 3, 0)
	_add_tile("street_sign", gate_x - 6, _rows - 3, 0)
	_add_tile("rubble_pile", 3, _rows - 3, 0)

	# 厂区与办公楼之间的室外通道：补两盏路灯，夜战不摸黑。
	# 避开办公楼西门：灯杆放在西南角，别正好戳在门口。
	_add_module({"kind": "point_lamp", "x": _ox - 1, "y": _oz + _od - 1,
		"street": true})
	_add_module({"kind": "point_lamp", "x": _fx + 1, "y": _fz + _fd + 1,
		"street": true})


# ---------------------------------------------------------------- 厂区外围

## 外围不再只是一圈空地：铁网围栏断断续续围住厂区，四角各一座钢架角楼，
## 西/东各立一根排气烟囱（全图最高的地标），围栏内贴边散着油桶、轮胎、枯树、
## 倒塌的围挡与集装箱堆——从任何角度进来，先认得出这是"废弃工厂"而不是一块空地。
## 全部是视觉与掩体，不给 AI 新增活动区域（导航仍然只认厂区内）。
func _build_perimeter(s: Dictionary) -> void:
	var road_z0 := _rows - 3
	# 1) 外围围栏只有一种东西：和玩家自己拉的部署物铁丝网同款（立柱 + 横丝 + 斜拉），
	#    高度 3.4 米（比玩家部署那版高一截，翻不过去也看不出去）。
	#    四面各拉一整段，段内没有接缝，段与段首尾相接，不留缺口。
	#    南缘留着大门那几格：中间是放下的门扇（高度降到 1.4 米，一眼能认出是门）。
	var fence_h := 3.4
	var fence_end := maxi(8, road_z0 - 6)
	var gate_c := int(_cols / 2)
	_add_module({"kind": "wire_run", "x": 0, "y": 0, "w": _cols, "d": 1,
		"height": fence_h, "axis": "x"})
	_add_module({"kind": "wire_run", "x": 0, "y": 0, "w": 1, "d": _rows,
		"height": fence_h, "axis": "z"})
	_add_module({"kind": "wire_run", "x": _cols - 1, "y": 0, "w": 1, "d": _rows,
		"height": fence_h, "axis": "z"})
	var gate_left := gate_c - 2
	var gate_width := 4
	var gate_right := gate_left + gate_width
	_add_module({"kind": "wire_run", "x": 0, "y": _rows - 1, "w": gate_left, "d": 1,
		"height": fence_h, "axis": "x"})
	_add_module({"kind": "wire_run", "x": gate_right, "y": _rows - 1,
		"w": _cols - gate_right, "d": 1, "height": fence_h, "axis": "x"})
	_add_module({"kind": "wire_run", "x": gate_left, "y": _rows - 1,
		"w": gate_width, "d": 1, "height": 1.4, "axis": "x"})
	# 2) 四角瞭望塔：四个墙角各一座，任何一面靠过来都能先看见人。
	for corner: Array in [[0, 0], [_cols - 2, 0],
			[0, maxi(1, road_z0 - 4)], [_cols - 2, maxi(1, road_z0 - 4)]]:
		_try_module({"kind": "watchtower", "x": int(corner[0]), "y": int(corner[1]),
			"w": 2, "d": 2, "height": 6.2})
	# 3) 烟囱：西墙中段 16 米、东墙中段 13 米、东南角 11 米，
	#    都比厂房内部高，夜间是地图上唯一的垂直剪影。
	_try_module({"kind": "stack", "x": 0, "y": _fz + _fd / 2,
		"w": 1, "d": 1, "height": 16.0, "width": 1.7})
	_try_module({"kind": "stack", "x": _cols - 1, "y": _fz + 3,
		"w": 1, "d": 1, "height": 13.0, "width": 1.5})
	_try_module({"kind": "stack", "x": _cols - 1, "y": maxi(2, _rows - 7),
		"w": 1, "d": 1, "height": 11.0, "width": 1.4})
	# 4) 贴边杂物：油桶、轮胎、枯树、混凝土块、路障，沿铁网内侧散落。
	#    放在第 1 列 / 倒数第 2 列，给铁丝网留出站人的空档。
	var clutter: Array = ["oil_drum", "tire_stack", "dead_tree", "concrete_block",
		"barricade", "rubble_pile", "wood_pallet"]
	for raw in range(4, maxi(5, fence_end - 2), 6):
		var gy: int = raw
		var tid := String(clutter[gy % clutter.size()])
		_add_tile(tid, 1, gy, 0)
		_add_tile(String(clutter[(gy + 3) % clutter.size()]), _cols - 2, gy, 0)
	for raw in range(4, maxi(5, _cols - 3), 5):
		var gx: int = raw
		_add_tile(String(clutter[(gx + 1) % clutter.size()]), gx, 1, 0)
	# 5) 北缘堆场：集装箱、报废大巴、轮胎堆，把北墙外的车辆停放场做出来。
	for i in [0, 1, 2]:
		_add_tile("container", 3 + i * 6, 0, 0)
	_add_tile("container", _fx + _fw - 2, _fz - 1, 0)
	_add_tile("bus_wreck", mini(_cols - 3, _fx + _fw + 2), 0, 1)
	_add_tile("bus_wreck", mini(_cols - 3, _fx + _fw + 4), 1, 1)
	for i in [0, 1, 2, 3]:
		_add_tile("tire_stack", mini(_cols - 2, _fx + _fw + 5 + i), 0, 0)
	_add_tile("billboard", _cols - 8, 1, 0)
	# 5b) 角楼脚边放铁皮柜与发电机：高处有观察，地面也有能用的遮体。
	for wp: Array in [["locker", 2, 2], ["generator", _cols - 4, 2],
			["locker", 2, maxi(1, road_z0 - 6)],
			["generator", _cols - 4, maxi(1, road_z0 - 6)]]:
		_add_tile(String(wp[0]), int(wp[1]), int(wp[2]), 0)
	# 办公楼外：南墙外与西门转角补两台设备，门口本身留空。
	_add_tile("generator", _ox + _ow - 1, _oz + _od, 0)
	_add_tile("locker", _ox + 1, _oz + _od, 0)

	# 6) 四盏探照灯：两盏看东西向大路，两盏照厂房背面，夜战有锚点。
	for spec: Array in [[1, _rows / 2], [_cols - 2, _rows / 2],
			[1, 3], [_cols - 2, 3]]:
		_add_module({"kind": "point_lamp", "x": int(spec[0]), "y": int(spec[1]),
			"street": true})
## 简化外景：地图外面那片空地不该是虚空。
## 交给模块构建器铺一块外场地面 + 远处的厂房/水塔/烟囱剪影，只做视觉。
func _build_backdrop() -> void:
	_modules.append({"kind": "backdrop", "cols": _cols, "rows": _rows})


func _try_module(data: Dictionary) -> bool:
	var rc := Rect2i(int(data.get("x", 0)), int(data.get("y", 0)),
		int(data.get("w", 1)), int(data.get("d", 1)))
	for o: Rect2i in _occupied:
		if o.intersects(rc):
			return false
	_add_module(data)
	_occupy(rc)
	return true


# ---------------------------------------------------------------- 装饰与出生点

func _collect_spawns(s: Dictionary) -> void:
	# 大厅：压机前方、产线北侧、吊车下方各一个。
	_add_spawn(_fx + _hall_w * 0.5, _fz + _fd * 0.5, 0.15)
	_add_spawn(_fx + _hall_w * 0.18, _fz + _fd * 0.58, 0.15)
	_add_spawn(_fx + _hall_w * 0.42, _fz + _fd * 0.88, 0.15)

	# 东侧功能房每间一个。
	var n := int(s["strip_rooms"])
	var bounds := _room_bounds(n)
	var types: Array = ROOM_TYPES.get(n, ROOM_TYPES[4])
	for i in n:
		# 休息室的桌子正好在房间中心，出生点往南挪，别把敌人刷进桌子里。
		var fz := 0.78 if String(types[i]) == "break" else 0.5
		_add_spawn(_fx + _hall_w + (_fw - _hall_w) * 0.5,
			lerpf(float(bounds[i]), float(bounds[i + 1]), fz), 0.15)

	# 维修走廊。
	_add_spawn(_fx + _hall_w * 0.5, _fz + 1.5, 4.45)

	# 办公楼一层前台、二层走廊。
	_add_spawn(_ox + (_ow - 2) * 0.35, _oz + _od - 1.5, 0.15)
	_add_spawn(_ox + (_ow - 2) * 0.35, _oz + _od - 1.0, 3.55)

	# 货场与主路：按货场宽度的比例取点，小/中/大图都在场地内且避开货柜。
	_add_spawn(_yx + float(_yw) * 0.34, _fz + float(_fd) * 0.74, 0.15)
	_add_spawn(_yx + float(_yw) * 0.52, _fz + float(_fd) * 0.44, 0.15)
	# 主路东端：旧版这个点就在玩家出生点东侧 3 格（不到 8 米），开局直接贴脸。
	_add_spawn(_cols - 4, _rows - 2, 0.15)


func _add_spawn(gx: float, gz: float, y: float) -> void:
	var p := Vector3(_cell_x(gx), y, _cell_z(gz))
	# 离玩家出生点 20 米以内不登记：开局贴脸。Squad 激活时还会按玩家实际位置再筛 30 米。
	var ps := Vector3(_cell_x(float(_cols / 2)), 0.0, _cell_z(float(_rows - 4)))
	if Vector2(p.x - ps.x, p.z - ps.z).length() < 20.0:
		return
	_spawns.append([p.x, p.y, p.z])


# ---------------------------------------------------------------- 数据工具

func _add_module(data: Dictionary) -> void:
	if String(data.get("kind", "")) == "point_lamp":
		# 点光源模块不占格：直接换算成世界坐标，交给模块构建器的路灯/室内灯分支。
		var p := Vector3(_cell_x(float(data.get("x", 0)) + 0.5), 0.0,
			_cell_z(float(data.get("y", 0)) + 0.5))
		_modules.append({"kind": "point_lamp", "pos": [p.x, p.y, p.z],
			"street": bool(data.get("street", false))})
		return
	_modules.append(data)


## 路线格判定：落在任何一条保留通道上就不许放掩体。
func _lane_blocked(rc: Rect2i) -> bool:
	for lane: Rect2i in _lanes:
		if lane.intersects(rc):
			return true
	return false


func _tile_footprint(id: String, rot: int) -> Vector2i:
	var fp := TileDefsScript.footprint(id)
	if rot % 2 == 1:
		fp = Vector2i(fp.y, fp.x)
	return fp


## 只在保留通道之外落一格瓦片（其余校验复用 _add_tile）。
func _add_tile_open(id: String, gx: int, gy: int, rot: int) -> bool:
	if not TileDefsScript.has_tile(id):
		return false
	var fp := _tile_footprint(id, rot)
	if _lane_blocked(Rect2i(gx, gy, fp.x, fp.y)):
		return false
	return _add_tile(id, gx, gy, rot)


## 整组落位：任何一格出界/占格/压到通道就整组不落。group 元素是 [id,gx,gy,rot]。
func _group_open(group: Array) -> bool:
	for it: Array in group:
		var id := String(it[0])
		if not TileDefsScript.has_tile(id):
			return false
		var gx := int(it[1])
		var gy := int(it[2])
		var fp := _tile_footprint(id, int(it[3]))
		if gx < 0 or gy < 0 or gx + fp.x > _cols or gy + fp.y > _rows:
			return false
		var rc := Rect2i(gx, gy, fp.x, fp.y)
		if _lane_blocked(rc):
			return false
		for o: Rect2i in _occupied:
			if o.intersects(rc):
				return false
	for it: Array in group:
		_add_tile(String(it[0]), int(it[1]), int(it[2]), int(it[3]))
	return true


func _add_tile(id: String, gx: int, gy: int, rot: int) -> bool:
	if not TileDefsScript.has_tile(id):
		return false
	var fp := TileDefsScript.footprint(id)
	if rot % 2 == 1:
		fp = Vector2i(fp.y, fp.x)
	if gx < 0 or gy < 0 or gx + fp.x > _cols or gy + fp.y > _rows:
		return false
	var rc := Rect2i(gx, gy, fp.x, fp.y)
	for o: Rect2i in _occupied:
		if o.intersects(rc):
			return false
	_tiles.append({"id": id, "x": gx, "y": gy, "rot": rot})
	_occupied.append(rc)
	return true


func _add_ground(id: String, gx: int, gz: int, rot: int) -> void:
	if not TileDefsScript.has_tile(id):
		return
	_tiles.append({"id": id, "x": gx, "y": gz, "rot": rot})


func _occupy(rc: Rect2i) -> void:
	_occupied.append(rc)
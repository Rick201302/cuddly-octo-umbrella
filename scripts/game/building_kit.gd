extends RefCounted

## 自定义建筑预制件：墙段/楼板/楼梯/屋顶/立柱，0.5 米精度。
## 建筑编辑器保存到 user://buildings/<名称>.json；地图编辑器整栋放置；
## GridMapBuilder 在运行时按同一份数据生成几何与导航。

const TileKitScript := preload("res://scripts/game/tile_kit.gd")

const DIR := "user://buildings"
const DEFAULT_NAME := "building"

## 编辑器可循环的高度与材质档位。
const WALL_HEIGHTS := [0.5, 1.2, 2.2, 3.5]
const MATERIALS := ["concrete", "brick", "corrugated", "wood"]

var _tile_kit


func _init() -> void:
	_tile_kit = TileKitScript.new()


## 在 origin 处整栋构建。返回 {"cover": [...], "cover_blocks": [...], "building": {...}}。
## cover 与 cover_blocks 一一对应：前者是墙外 1 米的 AI 站位，后者是它
## 依托的墙面中点；两者都随整栋旋转。building.size 是世界轴对齐的外包尺寸。
func build(parent: Node3D, layout: Dictionary, origin: Vector3, rot_y: float) -> Dictionary:
	var pivot := Node3D.new()
	pivot.name = "Building"
	pivot.position = origin
	pivot.rotation.y = rot_y
	parent.add_child(pivot)

	var parts: Array = layout.get("parts", [])
	var bounds := {
		"min_x": 1e9, "max_x": -1e9, "min_z": 1e9, "max_z": -1e9, "max_y": 0.0,
	}
	for part in parts:
		var p: Dictionary = part
		_build_part(pivot, p)
		_expand_bounds(bounds, p)

	var local_size := Vector2(
		maxf(0.5, float(bounds.max_x) - float(bounds.min_x)),
		maxf(0.5, float(bounds.max_z) - float(bounds.min_z)))
	var stair_pts := _stair_ends(parts, origin, rot_y)
	var center_local := Vector3(
		(float(bounds.min_x) + float(bounds.max_x)) * 0.5, 0.0,
		(float(bounds.min_z) + float(bounds.max_z)) * 0.5)
	var center := origin + center_local.rotated(Vector3.UP, rot_y)
	var axis_x := Vector3(1, 0, 0).rotated(Vector3.UP, rot_y)
	var axis_z := Vector3(0, 0, 1).rotated(Vector3.UP, rot_y)
	# 不能把局部半宽直接加减到世界 center 上：整栋旋转 90° 后局部 X
	# 指向世界 Z，原来的东/西站位会跑到长边外侧，甚至算进旋转后错误的墙面。
	var half_x := local_size.x * 0.5
	var half_z := local_size.y * 0.5
	var faces: Array = [
		center + axis_x * half_x, center - axis_x * half_x,
		center + axis_z * half_z, center - axis_z * half_z,
	]
	var cover: Array = []
	for face: Vector3 in faces:
		cover.append(face + (face - center).normalized())
	# 其他朝向（编辑器/测试允许任意 rot_y）下给真实世界外包尺寸，等同
	# tile_kit.building_meta 对 90° 换长短边的约定，不把局部尺寸谎报给 AI。
	var size := Vector2(
		absf(axis_x.x) * local_size.x + absf(axis_z.x) * local_size.y,
		absf(axis_x.z) * local_size.x + absf(axis_z.z) * local_size.y)
	return {
		"node": pivot,
		"cover": cover,
		"cover_blocks": faces,
		"building": {
			"center": center,
			"size": size,
			"floors": maxi(1, int(ceil(float(bounds.max_y) / 3.5))),
			# 楼板/屋面板的 0.2 米厚度已在各构件的边界里；旧实现再加 0.2
			# 会把 3.2 米高的楼谎报成 3.4，影响 AI 的登顶判定。
			"height": float(bounds.max_y),
			"kind": "custom_building",
			"rot": rot_y,
			"stair": stair_pts[0],
			"stair_top": stair_pts[1],
		},
	}


## 第一个楼梯构件的起止点（世界坐标）。没有楼梯时返回两个 ZERO，
## 让 enemy._stair_climb_target / Squad._stair_assault 直接跳过这栋楼。
## y 取地面 +0.1，与瓦片和废墟街区保持同一套约定，高度由调用方自己补。
func _stair_ends(parts: Array, origin: Vector3, rot_y: float) -> Array:
	for part in parts:
		var p: Dictionary = part
		if String(p.get("kind", "")) != "stair":
			continue
		var height := float(p.get("h", 3.2))
		var steps := maxi(2, int(ceil(height / 0.32)))
		var dir := Vector3(1, 0, 0).rotated(Vector3.UP, float(int(p.get("rot", 0))) * PI * 0.5)
		var bottom := Vector3(float(p.get("x", 0.0)), float(p.get("y", 0.0)) + 0.1,
			float(p.get("z", 0.0)))
		# _stair() 的每级沿 dir 前进 0.3 米，所以整段长度就是 0.3 × 级数。
		var top := bottom + dir * (0.3 * float(steps))
		return [origin + bottom.rotated(Vector3.UP, rot_y),
			origin + top.rotated(Vector3.UP, rot_y)]
	return [Vector3.ZERO, Vector3.ZERO]


func _build_part(pivot: Node3D, part: Dictionary) -> void:
	var kind := String(part.get("kind", "wall"))
	match kind:
		"wall":
			_wall(pivot, part)
		"floor", "roof":
			_slab(pivot, part)
		"stair":
			_stair(pivot, part)
		"pillar":
			_pillar(pivot, part)
		"prop":
			_prop(pivot, part)


func _wall(p: Node3D, part: Dictionary) -> void:
	var x := float(part.get("x", 0.0))
	var y := float(part.get("y", 0.0))
	var z := float(part.get("z", 0.0))
	var length := float(part.get("len", 4.0))
	var height := float(part.get("h", 3.5))
	var along_x := int(part.get("rot", 0)) % 2 == 0
	var mat := _mat(String(part.get("mat", "concrete")))
	var mode := "solid"
	if bool(part.get("door", false)):
		mode = "door"
	elif bool(part.get("window", false)):
		mode = "window"
	_tile_kit.wall_run(p, Vector3(x, y, z), length, height, along_x, mat, mode,
		minf(2.4, length * 0.5))


func _slab(p: Node3D, part: Dictionary) -> void:
	var thickness := 0.2
	var pos := Vector3(
		float(part.get("x", 0.0)), float(part.get("y", 0.0)) + thickness * 0.5,
		float(part.get("z", 0.0)))
	var size := Vector3(
		float(part.get("w", 4.0)), thickness, float(part.get("d", 4.0)))
	_tile_kit.add_box(p, pos, size, _mat(String(part.get("mat", "concrete"))))


func _stair(p: Node3D, part: Dictionary) -> void:
	var x := float(part.get("x", 0.0))
	var y := float(part.get("y", 0.0))
	var z := float(part.get("z", 0.0))
	var width := float(part.get("w", 1.2))
	var height := float(part.get("h", 3.2))
	var rot := int(part.get("rot", 0))
	var steps := maxi(2, int(ceil(height / 0.32)))
	var rise := height / float(steps)
	var run := 0.3
	var dir := Vector3(1, 0, 0).rotated(Vector3.UP, float(rot) * PI * 0.5)
	var mat := _mat("concrete")
	var along_x := rot % 2 == 0
	for i in steps:
		var offset := dir * (run * float(i) + run * 0.5)
		var pos := Vector3(x, y + rise * (float(i) + 0.5), z) + offset
		var size := Vector3(run, rise, width) if along_x else Vector3(width, rise, run)
		_tile_kit.add_box(p, pos, size, mat)


func _pillar(p: Node3D, part: Dictionary) -> void:
	var x := float(part.get("x", 0.0))
	var y := float(part.get("y", 0.0))
	var z := float(part.get("z", 0.0))
	var height := float(part.get("h", 3.5))
	_tile_kit.add_box(p, Vector3(x, y + height * 0.5, z), Vector3(0.3, height, 0.3),
		_mat(String(part.get("mat", "concrete"))))


## 室内/街道小物件：复用瓦片库，按局部坐标挂在建筑 pivot 下。
func _prop(p: Node3D, part: Dictionary) -> void:
	_tile_kit.build(p, String(part.get("id", "")),
		Vector3(float(part.get("x", 0.0)), float(part.get("y", 0.0)), float(part.get("z", 0.0))),
		float(part.get("rot", 0)) * PI * 0.5)


func _mat(name: String) -> Material:
	match name:
		"brick":
			return _tile_kit.mat_brick()
		"corrugated":
			return _tile_kit.mat_corrugated()
		"wood":
			return _tile_kit.mat_wood()
		_:
			return _tile_kit.mat_simple(Color(0.52, 0.5, 0.46), "concrete")


func _expand_bounds(bounds: Dictionary, part: Dictionary) -> void:
	var kind := String(part.get("kind", "wall"))
	var x := float(part.get("x", 0.0))
	var y := float(part.get("y", 0.0))
	var z := float(part.get("z", 0.0))
	var w := 0.3
	var d := 0.3
	var h := 0.2
	match kind:
		"wall":
			var length := float(part.get("len", 4.0))
			h = float(part.get("h", 3.5))
			if int(part.get("rot", 0)) % 2 == 0:
				w = length
			else:
				d = length
		"floor", "roof":
			w = float(part.get("w", 4.0))
			d = float(part.get("d", 4.0))
			h = 0.2
		"stair":
			var height := float(part.get("h", 3.2))
			var width := float(part.get("w", 1.2))
			var steps := maxi(2, int(ceil(height / 0.32)))
			var span := float(steps) * 0.3
			h = height
			if int(part.get("rot", 0)) % 2 == 0:
				w = span
				d = width
			else:
				w = width
				d = span
		"pillar":
			h = float(part.get("h", 3.5))
		"prop":
			w = 1.0
			d = 1.0
			h = 1.0
	bounds.min_x = minf(float(bounds.min_x), x - w * 0.5)
	bounds.max_x = maxf(float(bounds.max_x), x + w * 0.5)
	bounds.min_z = minf(float(bounds.min_z), z - d * 0.5)
	bounds.max_z = maxf(float(bounds.max_z), z + d * 0.5)
	bounds.max_y = maxf(float(bounds.max_y), y + h)


# ---------------------------------------------------------------- 存储

static func ensure_dir() -> void:
	DirAccess.make_dir_recursive_absolute(DIR)


static func sanitize_name(raw: String) -> String:
	var out := ""
	for i in raw.length():
		var code := raw.unicode_at(i)
		var ok := (code >= 48 and code <= 57) \
			or (code >= 65 and code <= 90) \
			or (code >= 97 and code <= 122) \
			or code == 95 or code == 45 \
			or (code >= 0x4e00 and code <= 0x9fa5)
		if ok:
			out += raw.substr(i, 1)
	return out if out != "" else DEFAULT_NAME


static func path_for(name: String) -> String:
	return "%s/%s.json" % [DIR, sanitize_name(name)]


static func save_building(layout: Dictionary, name: String) -> bool:
	ensure_dir()
	var f := FileAccess.open(path_for(name), FileAccess.WRITE)
	if f == null:
		push_warning("BUILDING_KIT: 无法写入 %s" % path_for(name))
		return false
	f.store_string(JSON.stringify(layout, "\t"))
	f.close()
	return true


static func load_building(name: String) -> Dictionary:
	var path := path_for(name)
	if not FileAccess.file_exists(path):
		return {}
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return {}
	var data = JSON.parse_string(f.get_as_text())
	f.close()
	return data if data is Dictionary else {}


static func delete_building(name: String) -> bool:
	var path := path_for(name)
	if not FileAccess.file_exists(path):
		return false
	var dir := DirAccess.open(DIR)
	if dir == null:
		return false
	return dir.remove(path.get_file()) == OK


static func list_buildings() -> Array[String]:
	var out: Array[String] = []
	var dir := DirAccess.open(DIR)
	if dir == null:
		return out
	dir.list_dir_begin()
	var file := dir.get_next()
	while file != "":
		if not dir.current_is_dir() and file.ends_with(".json"):
			out.append(file.get_basename())
		file = dir.get_next()
	dir.list_dir_end()
	out.sort()
	return out

extends Node3D

## IND-04 模块化房间构建器。
##
## 和旧的整栋固定场景不同：这里只提供「房间外壳 / 隔墙 / 室内陈设 / 楼梯 /
## 装卸台 / 卡车」这些可复用的模块，具体摆在哪、多大、门开在哪个方向，
## 全部由 ind04_gen.gd 按地图尺寸程序化生成。
##
## 模块坐标一律用格坐标（格边界），世界坐标由 cell + origin 现算：
##   格 x 的世界坐标 = origin.x + x * cell
## 这样同一份房间计划换到小/中/大三张图上，墙、门、楼梯都自动跟着缩放。
##
## 合并：所有视觉件都带 material_override，最后由 GridMapBuilder 统一合批；
## 可击破玻璃单独挂在 BreakableGlass 下，合批会跳过它（否则碎了画面不消失）。

const TileKitScript := preload("res://scripts/game/tile_kit.gd")
const BreakableGlassScript := preload("res://scripts/game/breakable_glass.gd")

const DOOR_H := 2.6
const FLOOR_H := 3.4
## 工厂外观套件（12 件 GLB，tools/blender/gen_factory_kit.py 生成）的目录。
const FACTORY_MODEL_DIR := "res://assets/maps/models/factory/"

var _cell := 2.5
var _origin := Vector3.ZERO
var _body: StaticBody3D
var _mats: Dictionary = {}
var _kit
var _covers: Array = []
var _build_meta: Array = []
var _model_meshes: Dictionary = {}
var _model_counts: Dictionary = {}


## 入口：由 GridMapBuilder 在放完瓦片后调用。模块必须在 _bake() 之前进场，
## 否则导航网格烘不到室内墙体和楼板。
func build_all(grid: Node3D, modules: Array, cell: float, origin: Vector3) -> void:
	_cell = cell
	_origin = origin
	_kit = TileKitScript.new()
	_init_materials()
	_body = StaticBody3D.new()
	_body.name = "ModuleCollision"
	_body.collision_layer = 1
	_body.collision_mask = 0
	add_child(_body)

	for raw in modules:
		if not raw is Dictionary:
			continue
		_build_module(raw)

	# 模块产出的掩体和建筑元数据直接并进地图构建器，后面的 AI / 导航使用同一份。
	for c in _covers:
		grid.cover_points.append(c)
	for b in _build_meta:
		grid.buildings.append(b)

	# 外观模型的实例总数与分布：每类只加载一次网格，实例只挂一个 MeshInstance3D。
	if not _model_counts.is_empty():
		var ids: Array = _model_counts.keys()
		ids.sort()
		var total := 0
		var parts := PackedStringArray()
		for id: String in ids:
			var n := int(_model_counts[id])
			total += n
			parts.append("%s×%d" % [id, n])
		print("FACTORY_MODELS: %d 个，类型分布 %s" % [total, "、".join(parts)])


func _build_module(m: Dictionary) -> void:
	match String(m.get("kind", "")):
		"factory_shell":
			_factory_shell(m)
		"wall_run":
			_wall_run(m)
		"fitout":
			_fitout(m)
		"catwalk":
			_catwalk(m)
		"office_shell":
			_office_shell(m)
		"yard_platform":
			_yard_platform(m)
		"truck":
			_truck(m)
		"container":
			_cargo_container(m)
		"forklift":
			_forklift(m)
		"gatehouse":
			_gatehouse(m)
		"gate":
			_gate(m)
		"point_lamp":
			_point_lamp(m)
		"watchtower":
			_watchtower(m)
		"stack":
			_stack(m)
		"wire_run":
			_wire_run(m)
		"backdrop":
			_backdrop_far(m)
		_:
			push_warning("IND04: 未知模块 %s" % String(m.get("kind", "")))


# ---------------------------------------------------------------- 基础几何

func _init_materials() -> void:
	_mats = {
		"concrete": _kit.mat_simple(Color(0.52, 0.50, 0.46), "concrete", 0.28),
		"concrete_dark": _kit.mat_simple(Color(0.34, 0.34, 0.31), "concrete", 0.32),
		"steel": _kit.mat_metal(),
		"rust": _kit.mat_rust(),
		"dark": _kit.mat_metal_dark(),
		"yellow": _kit.mat_simple(Color(0.64, 0.47, 0.09), "metal", 0.35),
		"corrugated": _kit.mat_corrugated(),
		"wood": _kit.mat_wood(),
		"paper": _kit.mat_simple(Color(0.68, 0.66, 0.58), "concrete", 0.5),
		"red": _kit.mat_simple(Color(0.35, 0.06, 0.05), "metal", 0.3),
		"oil": _kit.mat_simple(Color(0.05, 0.045, 0.04), "concrete", 0.45),
		"tarp": _kit.mat_simple(Color(0.22, 0.24, 0.22), "concrete", 1.0),
		# 卡车/货柜用偏亮的褪色军绿与锈红，否则逆光时整台车是一块纯黑。
		"truck_body": _kit.mat_simple(Color(0.34, 0.36, 0.29), "metal", 0.5),
		"truck_cab": _kit.mat_simple(Color(0.27, 0.31, 0.30), "metal", 0.45),
		"truck_top": _kit.mat_simple(Color(0.44, 0.45, 0.39), "concrete", 0.6),
		# 天窗：浅蓝灰 + 弱自发光，白天从屋里看是亮的，屋顶本身仍然是封闭的。
		"skylight": _skylight_mat(),
		# 货柜刷漆：锈红/褪蓝两种，瓦楞法线照旧，暗面也能看出是箱子不是黑板。
		"cargo_red": _kit.mat_simple(Color(0.42, 0.19, 0.13), "metal", 0.35),
		"cargo_blue": _kit.mat_simple(Color(0.20, 0.29, 0.35), "metal", 0.35),
		"lamp": _kit.mat_lamp(),
	}
	# 吊顶用纯色哑光材质：贴图法线在低矮室内会反出一片油光，看起来像黑石头。
	var ceiling := StandardMaterial3D.new()
	ceiling.albedo_color = Color(0.74, 0.72, 0.67)
	ceiling.roughness = 0.96
	_mats["ceiling"] = ceiling


func _box(pos: Vector3, size: Vector3, mat: String, collide := true,
		rot_y := 0.0) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = size
	mi.mesh = mesh
	mi.material_override = _mats.get(mat, _mats["concrete"])
	mi.position = pos
	mi.rotation.y = rot_y
	add_child(mi)
	if collide:
		var shape := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = size
		shape.shape = box
		shape.position = pos
		shape.rotation.y = rot_y
		_body.add_child(shape)
	return mi


func _cyl(pos: Vector3, radius: float, height: float, mat: String,
		axis := Vector3.UP, collide := false) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var mesh := CylinderMesh.new()
	mesh.top_radius = radius
	mesh.bottom_radius = radius
	mesh.height = height
	mesh.radial_segments = 12
	mi.mesh = mesh
	mi.material_override = _mats.get(mat, _mats["steel"])
	mi.position = pos
	if axis == Vector3.RIGHT:
		mi.rotation.z = PI * 0.5
	elif axis == Vector3.BACK:
		mi.rotation.x = PI * 0.5
	add_child(mi)
	if collide:
		var shape := CollisionShape3D.new()
		var cyl := CylinderShape3D.new()
		cyl.radius = radius
		cyl.height = height
		shape.shape = cyl
		shape.position = pos
		shape.rotation = mi.rotation
		_body.add_child(shape)
	return mi


## 可击破玻璃：命中一发即碎，碎后网格与碰撞一起消失。
func _glass(pos: Vector3, size: Vector3, rot_y := 0.0) -> void:
	BreakableGlassScript.spawn(self, to_global(pos), rot_y, size, 1.0)


## 室内灯：进 building_lights 组，服从部署台「场景灯光」总开关。
func _light(pos: Vector3, energy := 1.4, light_range := 14.0,
		color := Color(1.0, 0.9, 0.74)) -> void:
	var lamp := OmniLight3D.new()
	lamp.position = pos
	lamp.light_energy = energy
	lamp.omni_range = light_range
	lamp.light_color = color
	lamp.shadow_enabled = false
	lamp.add_to_group("building_lights")
	lamp.set_meta("night_energy", energy)
	add_child(lamp)
	_box(pos + Vector3(0.0, 0.16, 0.0), Vector3(0.86, 0.1, 0.42), "lamp", false)
	_box(pos + Vector3(0.0, 0.25, 0.0), Vector3(1.0, 0.08, 0.55), "dark", false)


## 路灯：灯头与光进 street_light 组，白天由 LightControl 全灭。
func _street_lamp(pos: Vector3, energy := 3.2, light_range := 22.0) -> void:
	_box(pos + Vector3(0, 2.8, 0), Vector3(0.16, 5.6, 0.16), "rust", true)
	_box(pos + Vector3(0.65, 5.55, 0), Vector3(1.4, 0.1, 0.1), "rust", false)
	var head := _box(pos + Vector3(1.32, 5.45, 0), Vector3(0.55, 0.16, 0.3), "lamp", false)
	head.add_to_group("street_light_heads")
	var lamp := OmniLight3D.new()
	lamp.position = pos + Vector3(1.32, 5.2, 0)
	lamp.light_energy = 0.0
	lamp.omni_range = light_range
	lamp.light_color = Color(1.0, 0.82, 0.56)
	lamp.shadow_enabled = false
	lamp.add_to_group("street_lights")
	lamp.set_meta("night_energy", energy)
	add_child(lamp)


func _cover(pos: Vector3, block: Vector3, height := 1.2) -> void:
	_covers.append({"pos": pos, "block_center": block, "height": height, "src": "module"})


# ---------------------------------------------------------------- 工厂模型（GLB）

## 外观套件的运行时装配，和 tile_kit.add_model 同构：
## 整棵 GLB 场景按材质烘成一个 ArrayMesh 后缓存，每个实例只留一个 MeshInstance3D
## （GridMapBuilder 随后按 surface 材质合批，模型自带材质原样保留，不并进 _mats）。
## 纯装饰：不加碰撞、不进导航、不动掩体点/出生点/房间边界。
## 模型约定：正面朝 +Z，原点即安装基准点（贴墙件在墙面，整体建筑在占地中心地面）。

## 放一件模型。id 是 GLB 文件名（不含扩展名）；资源缺失时静默回落 false。
func _model(id: String, pos: Vector3, rot_y := 0.0, scl := Vector3.ONE) -> bool:
	var mesh: ArrayMesh = null
	if _model_meshes.has(id):
		mesh = _model_meshes[id]
	else:
		mesh = _load_model(id)
		_model_meshes[id] = mesh
	if mesh == null:
		return false
	var mi := MeshInstance3D.new()
	mi.mesh = mesh
	mi.position = pos
	mi.rotation.y = rot_y
	mi.scale = scl
	add_child(mi)
	_model_counts[id] = int(_model_counts.get(id, 0)) + 1
	return true


## 贴墙件落位：along 是沿墙坐标，wall 是墙外表面的常数坐标，
## rot_y 让模型的 +Z（正面）朝建筑外侧。
func _place_on_wall(id: String, along_x: bool, wall: float, rot_y: float,
		along: float, y: float, sx: float, sy: float) -> void:
	var pos: Vector3 = Vector3(along, y, wall) if along_x else Vector3(wall, y, along)
	_model(id, pos, rot_y, Vector3(sx, sy, 1.0))


func _load_model(id: String) -> ArrayMesh:
	var path := FACTORY_MODEL_DIR + id + ".glb"
	if ResourceLoader.exists(path):
		var scene: PackedScene = load(path)
		if scene != null:
			var node: Node = scene.instantiate()
			if node != null:
				var baked := _bake_model(node)
				node.free()
				return baked
	if not FileAccess.file_exists(path):
		return null
	# 没导入 .import 时退回直接读 GLB（预览/新克隆仓库的场景）。
	var doc := GLTFDocument.new()
	var state := GLTFState.new()
	if doc.append_from_file(path, state) != OK:
		return null
	var root: Node = doc.generate_scene(state)
	if root == null:
		return null
	var mesh := _bake_model(root)
	root.free()
	return mesh


## 把模型场景的所有 MeshInstance3D 按材质合成一个 ArrayMesh（材质挂在 surface 上）。
func _bake_model(root: Node) -> ArrayMesh:
	var tools_by_mat: Dictionary = {}
	var order: Array = []
	var fallback: StandardMaterial3D = null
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
			var mat: Material = mi.mesh.surface_get_material(s)
			if mat == null:
				if fallback == null:
					fallback = StandardMaterial3D.new()
					fallback.albedo_color = Color(0.55, 0.54, 0.51)
					fallback.roughness = 0.85
				mat = fallback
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


## 沿外墙贴模块：贴板只落在完全不含门窗洞的整跨上；窗按洞位单独放一次，
## 洞口跨两个板跨时也只放一扇（否则同一扇窗会叠两层几何）。
## panel_size / win_size 是模型原始尺寸：按跨宽横向缩放、按层高纵向缩放。
func _facade_run(openings: Array, a0: float, a1: float, along_x: bool, wall: float,
		rot_y: float, base_y: float, panel_id: String, panel_size: Vector2,
		win_id: String, win_size: Vector2, bay: float, gap: float,
		target_h: float, blocks: Array) -> void:
	# 1) 空闲段 = 整段墙减去所有门窗洞，再减去预留区（厂牌）。openings 已按 a 排序。
	var segs: Array = []
	var cursor := a0
	for raw in openings:
		var op: Dictionary = raw
		var oa := maxf(a0, float(op["a"]))
		var ob := minf(a1, float(op["b"]))
		if ob <= oa:
			continue
		if oa > cursor:
			segs.append(Vector2(cursor, oa))
		cursor = maxf(cursor, ob)
	if cursor < a1:
		segs.append(Vector2(cursor, a1))
	for br: Vector2 in blocks:
		var keep: Array = []
		for seg: Vector2 in segs:
			if br.y <= seg.x or br.x >= seg.y:
				keep.append(seg)
				continue
			if br.x > seg.x:
				keep.append(Vector2(seg.x, br.x))
			if br.y < seg.y:
				keep.append(Vector2(br.y, seg.y))
		segs = keep
	# 2) 每段按 bay 均分贴板，段内不留竖缝，段太窄就干脆空着。
	for seg: Vector2 in segs:
		var span := seg.y - seg.x
		var n := maxi(1, int(round(span / bay)))
		var pw := span / float(n)
		if pw < 2.0:
			continue
		for k in n:
			_place_on_wall(panel_id, along_x, wall, rot_y,
				seg.x + pw * (float(k) + 0.5), base_y,
				(pw - gap) / panel_size.x, target_h / panel_size.y)
	# 3) 窗：每个洞只放一扇，正对洞心，按洞宽/洞高缩放。
	for raw in openings:
		var op: Dictionary = raw
		if String(op["kind"]) != "window":
			continue
		var ww := float(op["b"]) - float(op["a"])
		var sill := float(op.get("sill", 1.0))
		var wh := float(op.get("h", 1.6))
		_place_on_wall(win_id, along_x, wall, rot_y,
			(float(op["a"]) + float(op["b"])) * 0.5, base_y + sill,
			ww / win_size.x, wh / win_size.y)


# ---------------------------------------------------------------- 墙体与开口

func _rect(m: Dictionary) -> Dictionary:
	var gx := int(m.get("x", 0))
	var gy := int(m.get("y", 0))
	var gw := maxi(1, int(m.get("w", 1)))
	var gd := maxi(1, int(m.get("d", 1)))
	var x0 := _origin.x + float(gx) * _cell
	var z0 := _origin.z + float(gy) * _cell
	return {
		"x0": x0, "z0": z0,
		"x1": x0 + float(gw) * _cell, "z1": z0 + float(gd) * _cell,
		"cx": x0 + float(gw) * _cell * 0.5, "cz": z0 + float(gd) * _cell * 0.5,
		"w": float(gw) * _cell, "d": float(gd) * _cell,
		"gx": gx, "gy": gy, "gw": gw, "gd": gd,
	}


## 把 {side, at, w, kind} 的开口换算成某面墙上的绝对区间 [a,b]。
func _side_openings(entries: Array, side: String, start: float, span: float) -> Array:
	var out: Array = []
	for raw in entries:
		if not raw is Dictionary:
			continue
		var e: Dictionary = raw
		if String(e.get("side", "")) != side:
			continue
		var w := clampf(float(e.get("w", 3.0)), 0.5, span)
		var c := start + clampf(float(e.get("at", 0.5)), 0.0, 1.0) * span
		out.append({
			"a": c - w * 0.5, "b": c + w * 0.5,
			"kind": String(e.get("kind", "door")),
			"sill": float(e.get("sill", 1.0)),
			"h": float(e.get("h", 1.6)),
		})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.a < b.a)
	return out


func _strip_openings(entries: Array, start: float, span: float) -> Array:
	var out: Array = []
	for raw in entries:
		if not raw is Dictionary:
			continue
		var e: Dictionary = raw
		var w := clampf(float(e.get("w", 2.4)), 0.5, span)
		var c := start + clampf(float(e.get("at", 0.5)), 0.0, 1.0) * span
		out.append({
			"a": c - w * 0.5, "b": c + w * 0.5,
			"kind": String(e.get("kind", "door")),
			"sill": float(e.get("sill", 1.0)),
			"h": float(e.get("h", 1.6)),
		})
	out.sort_custom(func(a: Dictionary, b: Dictionary) -> bool: return a.a < b.a)
	return out


func _wall_x(x1: float, x2: float, z: float, openings: Array, height: float,
		mat := "concrete", thickness := 0.24, base_y := 0.0) -> void:
	var lo := minf(x1, x2)
	var hi := maxf(x1, x2)
	var cursor := lo
	for op: Dictionary in openings:
		var oa := clampf(float(op["a"]), lo, hi)
		var ob := clampf(float(op["b"]), lo, hi)
		if ob <= oa:
			continue
		if oa > cursor:
			_wall_seg_x(cursor, oa, z, height, mat, thickness, base_y)
		var width := ob - oa
		if String(op["kind"]) == "door":
			if height > DOOR_H:
				_box(Vector3((oa + ob) * 0.5, base_y + (DOOR_H + height) * 0.5, z),
					Vector3(width, height - DOOR_H, thickness), mat)
			# 门槛：以前 0.12 m 高的深色块横在门口，远看像一条黑杠；压到 4 cm。
			_box(Vector3((oa + ob) * 0.5, base_y + 0.02, z),
				Vector3(width + 0.1, 0.04, thickness + 0.08), "concrete", false)
		else:
			var sill := clampf(float(op.get("sill", 1.0)), 0.2, height - 0.6)
			var wh := clampf(float(op.get("h", 1.6)), 0.5, height - sill)
			_box(Vector3((oa + ob) * 0.5, base_y + sill * 0.5, z),
				Vector3(width, sill, thickness), mat)
			if height > sill + wh:
				_box(Vector3((oa + ob) * 0.5, base_y + (sill + wh + height) * 0.5, z),
					Vector3(width, height - sill - wh, thickness), mat)
			if width > 0.4:
				_glass(Vector3((oa + ob) * 0.5, base_y + sill + wh * 0.5, z),
					Vector3(width - 0.12, wh, 0.03), 0.0)
				_box(Vector3((oa + ob) * 0.5, base_y + sill + wh + 0.05, z),
					Vector3(width, 0.1, thickness + 0.12), "rust", false)
		cursor = ob
	if cursor < hi:
		_wall_seg_x(cursor, hi, z, height, mat, thickness, base_y)


func _wall_z(z1: float, z2: float, x: float, openings: Array, height: float,
		mat := "concrete", thickness := 0.24, base_y := 0.0) -> void:
	var lo := minf(z1, z2)
	var hi := maxf(z1, z2)
	var cursor := lo
	for op: Dictionary in openings:
		var oa := clampf(float(op["a"]), lo, hi)
		var ob := clampf(float(op["b"]), lo, hi)
		if ob <= oa:
			continue
		if oa > cursor:
			_wall_seg_z(cursor, oa, x, height, mat, thickness, base_y)
		var width := ob - oa
		if String(op["kind"]) == "door":
			if height > DOOR_H:
				_box(Vector3(x, base_y + (DOOR_H + height) * 0.5, (oa + ob) * 0.5),
					Vector3(thickness, height - DOOR_H, width), mat)
			_box(Vector3(x, base_y + 0.02, (oa + ob) * 0.5),
				Vector3(thickness + 0.08, 0.04, width + 0.1), "concrete", false)
		else:
			var sill := clampf(float(op.get("sill", 1.0)), 0.2, height - 0.6)
			var wh := clampf(float(op.get("h", 1.6)), 0.5, height - sill)
			_box(Vector3(x, base_y + sill * 0.5, (oa + ob) * 0.5),
				Vector3(thickness, sill, width), mat)
			if height > sill + wh:
				_box(Vector3(x, base_y + (sill + wh + height) * 0.5, (oa + ob) * 0.5),
					Vector3(thickness, height - sill - wh, width), mat)
			if width > 0.4:
				_glass(Vector3(x, base_y + sill + wh * 0.5, (oa + ob) * 0.5),
					Vector3(width - 0.12, wh, 0.03), PI * 0.5)
				_box(Vector3(x, base_y + sill + wh + 0.05, (oa + ob) * 0.5),
					Vector3(thickness + 0.12, 0.1, width), "rust", false)
		cursor = ob
	if cursor < hi:
		_wall_seg_z(cursor, hi, x, height, mat, thickness, base_y)


func _wall_seg_x(x1: float, x2: float, z: float, height: float, mat: String,
		thickness: float, base_y: float) -> void:
	if x2 - x1 <= 0.01:
		return
	_box(Vector3((x1 + x2) * 0.5, base_y + height * 0.5, z),
		Vector3(x2 - x1, height, thickness), mat)


func _wall_seg_z(z1: float, z2: float, x: float, height: float, mat: String,
		thickness: float, base_y: float) -> void:
	if z2 - z1 <= 0.01:
		return
	_box(Vector3(x, base_y + height * 0.5, (z1 + z2) * 0.5),
		Vector3(thickness, height, z2 - z1), mat)


# ---------------------------------------------------------------- 厂房外壳

## 厂房外墙外观：贴板、换窗、卷帘门、厂牌、角楼，全部落在墙外表面。
## 只装视觉，不参与碰撞/导航/掩体点。
func _factory_facade(r: Dictionary, h: float, t: float, doors: Array, wins: Array) -> void:
	var entries: Array = doors + wins
	# 主入口：南墙最宽的那扇门（大图 4.6 m），厂牌装在门洞正上方。
	var south_ops := _side_openings(entries, "south", float(r.x0), float(r.w))
	var sign_x := float(r.cx)
	var widest := 0.0
	for op: Dictionary in south_ops:
		var dw := float(op["b"]) - float(op["a"])
		if String(op["kind"]) == "door" and dw > widest:
			widest = dw
			sign_x = (float(op["a"]) + float(op["b"])) * 0.5
	# 每侧：[侧名, 是否沿 X, 墙外表面, 朝外 rot_y, 起, 止]
	var sides: Array = [
		["north", true, float(r.z0) - t * 0.5, PI, float(r.x0), float(r.x1)],
		["south", true, float(r.z1) + t * 0.5, 0.0, float(r.x0), float(r.x1)],
		["west", false, float(r.x0) - t * 0.5, -PI * 0.5, float(r.z0), float(r.z1)],
		["east", false, float(r.x1) + t * 0.5, PI * 0.5, float(r.z0), float(r.z1)],
	]
	for raw: Array in sides:
		var side := String(raw[0])
		var along_x := bool(raw[1])
		var wall := float(raw[2])
		var rot := float(raw[3])
		var a0 := float(raw[4])
		var a1 := float(raw[5])
		var ops := _side_openings(entries, side, a0, a1 - a0)
		# 厂牌横跨 6 m，正下方那一跨不贴板，免得板从牌子后面穿出来。
		var blocks: Array = []
		if side == "south":
			blocks.append(Vector2(sign_x - 3.2, sign_x + 3.2))
		_facade_run(ops, a0, a1, along_x, wall, rot, 0.0,
			"hall_wall_panel", Vector2(5.0, 7.0), "hall_window", Vector2(3.0, 1.6),
			5.0, 0.12, h, blocks)
		# 卷帘门：门洞 3.4~4.6 m 宽、2.6 m 高，模型 4.0×2.6 按洞宽横拉。
		for op: Dictionary in ops:
			if String(op["kind"]) != "door":
				continue
			var dw := float(op["b"]) - float(op["a"])
			_place_on_wall("hall_roller_door", along_x, wall, rot,
				(float(op["a"]) + float(op["b"])) * 0.5, 0.0, dw / 4.0, 1.0)
	# 厂牌：面板底边 4.3 m，压在门洞与窗带之间的实墙上。
	_place_on_wall("factory_sign", true, float(r.z1) + t * 0.5, 0.0, sign_x,
		4.3, 1.0, 1.0)
	# 角楼：只放西侧两个外角，塔身完全落在厂房外，不钻室内。
	for zc: float in [float(r.z0) - 2.5, float(r.z1) + 2.5]:
		_model("corner_tower", Vector3(float(r.x0) - 2.5, 0.0, zc))


func _factory_shell(m: Dictionary) -> void:
	var r := _rect(m)
	var h := float(m.get("height", 7.0))
	var t := 0.3
	var doors: Array = m.get("doors", [])
	var wins: Array = m.get("windows", [])
	_wall_x(r.x0, r.x1, r.z0, _side_openings(doors + wins, "north", r.x0, r.w),
		h, "concrete", t)
	_wall_x(r.x0, r.x1, r.z1, _side_openings(doors + wins, "south", r.x0, r.w),
		h, "concrete", t)
	_wall_z(r.z0, r.z1, r.x0, _side_openings(doors + wins, "west", r.z0, r.d),
		h, "concrete", t)
	_wall_z(r.z0, r.z1, r.x1, _side_openings(doors + wins, "east", r.z0, r.d),
		h, "concrete", t)

	# 室内地坪：顶面 0.1 m，比室外高 10 cm，门口自然形成小台阶。
	_box(Vector3(r.cx, 0.05, r.cz), Vector3(r.w - 0.2, 0.1, r.d - 0.2), "concrete")

	# 外墙立柱：每 2 格一根，工业厂房的节奏感，也让外墙不像一块大平板。
	# 落点必须避开门窗洞：柱子正好戳在 4 m 门中央时，门洞会被一根 0.36 m 的
	# 混凝土柱堵死（大图 25 格宽时正好撞上 0.16 处的北门）。
	var ns_spans := _side_openings(doors + wins, "north", r.x0, r.w)
	ns_spans.append_array(_side_openings(doors + wins, "south", r.x0, r.w))
	var we_spans := _side_openings(doors + wins, "west", r.z0, r.d)
	we_spans.append_array(_side_openings(doors + wins, "east", r.z0, r.d))
	var gx := int(r.gx)
	while gx <= int(r.gx) + int(r.gw):
		var wx := _origin.x + float(gx) * _cell
		if not _in_spans(ns_spans, wx):
			for wz in [r.z0, r.z1]:
				_box(Vector3(wx, h * 0.5, wz), Vector3(0.36, h, 0.42), "concrete_dark")
		gx += 2
	var gz := int(r.gy)
	while gz <= int(r.gy) + int(r.gd):
		var wz := _origin.z + float(gz) * _cell
		if not _in_spans(we_spans, wz):
			for wx in [r.x0, r.x1]:
				_box(Vector3(wx, h * 0.5, wz), Vector3(0.42, h, 0.36), "concrete_dark")
		gz += 2

	# 外观套件：外墙贴板 / 换窗 / 卷帘门 / 厂牌 / 角楼。纯装饰，不进碰撞与导航。
	_factory_facade(r, h, t, doors, wins)
	_roof_factory(r, h)
	# 厂房本体进 buildings：小地图靠这份数据画楼块，否则工厂图上只剩一条维修走廊。
	_build_meta.append({
		"name": "厂房", "kind": "factory",
		"center": Vector3(r.cx, h * 0.5, r.cz),
		"size": Vector2(r.w, r.d), "height": h,
	})


## 某坐标是否落在门窗洞口的 [a,b] 区间里（柱子避让用）。
## 天窗采光板：不透明，但带一点自发光，室内看是亮的；不用透明材质，
## 免得俯视时把屋顶设备透出来。
func _skylight_mat() -> StandardMaterial3D:
	var m := StandardMaterial3D.new()
	m.albedo_color = Color(0.58, 0.66, 0.70)
	m.roughness = 0.35
	m.metallic = 0.05
	m.emission_enabled = true
	m.emission = Color(0.55, 0.62, 0.68)
	m.emission_energy_multiplier = 0.45
	return m


func _in_spans(spans: Array, coord: float) -> bool:
	for raw in spans:
		var sp: Dictionary = raw
		if coord > float(sp["a"]) - 0.3 and coord < float(sp["b"]) + 0.3:
			return true
	return false


func _roof_factory(r: Dictionary, h: float) -> void:
	var panel := 5.0
	var nx := maxi(1, int(ceil(float(r.w) / panel)))
	var nz := maxi(1, int(ceil(float(r.d) / panel)))
	var pw := float(r.w) / float(nx)
	var pd := float(r.d) / float(nz)
	for ix in nx:
		for iz in nz:
			var px := float(r.x0) + (float(ix) + 0.5) * pw
			var pz := float(r.z0) + (float(iz) + 0.5) * pd
			# 原来这里用 continue 挖掉整块屋面板，只在洞里放一条小亮片，
			# 结果厂房真的是露天的（抬头能看见天空）。现在屋面板始终封闭，
			# 天窗改成整块浅色采光板，既有天光又不漏雨。
			var sky := (ix * 3 + iz * 5) % 11 == 3
			_box(Vector3(px, h + 0.1, pz),
				Vector3(pw - 0.08, 0.2, pd - 0.08),
				"skylight" if sky else "rust", false)
	# 屋面檩条：沿 X 每 5 m 一道，抬头能看到工业屋架。
	var beams := int(ceil(float(r.d) / panel)) + 1
	for i in beams:
		var bz := float(r.z0) + float(i) * float(r.d) / float(beams - 1)
		_box(Vector3(r.cx, h + 0.28, bz), Vector3(float(r.w) - 0.2, 0.16, 0.16),
			"steel", false)
	# 天窗框：采光板四周压一圈薄钢框，俯视能看出是窗不是补丁。
	for ix in nx:
		for iz in nz:
			if (ix * 3 + iz * 5) % 11 != 3:
				continue
			var px := float(r.x0) + (float(ix) + 0.5) * pw
			var pz := float(r.z0) + (float(iz) + 0.5) * pd
			for sz in [-1.0, 1.0]:
				_box(Vector3(px, h + 0.2, pz + sz * (pd * 0.5 - 0.12)),
					Vector3(pw - 0.1, 0.05, 0.1), "steel", false)
			for sx in [-1.0, 1.0]:
				_box(Vector3(px + sx * (pw * 0.5 - 0.12), h + 0.2, pz),
					Vector3(0.1, 0.05, pd - 0.1), "steel", false)
	# 屋顶设备：排风机、空调机组、排气管、检修口，让俯视不再是一整块褐板。
	var roof_spots := [
		Vector3(float(r.x0) + float(r.w) * 0.18, 0.0, float(r.z0) + float(r.d) * 0.22),
		Vector3(float(r.x0) + float(r.w) * 0.62, 0.0, float(r.z0) + float(r.d) * 0.3),
		Vector3(float(r.x0) + float(r.w) * 0.82, 0.0, float(r.z0) + float(r.d) * 0.68),
	]
	for spot: Vector3 in roof_spots:
		_box(Vector3(spot.x, h + 0.55, spot.z), Vector3(2.4, 0.9, 1.6), "steel", false)
		_box(Vector3(spot.x, h + 1.05, spot.z), Vector3(1.8, 0.2, 1.1), "dark", false)
		_cyl(Vector3(spot.x + 0.4, h + 1.25, spot.z), 0.5, 0.35, "rust", Vector3.UP, false)
	for i in 3:
		_cyl(Vector3(float(r.x0) + float(r.w) * (0.3 + float(i) * 0.22),
			h + 1.4, float(r.z0) + float(r.d) * 0.82), 0.18, 2.6, "steel", Vector3.UP, false)
	_box(Vector3(float(r.x0) + float(r.w) * 0.45, h + 0.22,
		float(r.z0) + float(r.d) * 0.55), Vector3(1.1, 0.24, 1.1), "rust", false)
	# 屋面通风罩：三处、朝向各不相同，别排成一条线。
	var vents: Array = [
		[float(r.x0) + float(r.w) * 0.10, float(r.z0) + float(r.d) * 0.10, 0.0],
		[float(r.x0) + float(r.w) * 0.54, float(r.z0) + float(r.d) * 0.42, PI * 0.5],
		[float(r.x0) + float(r.w) * 0.28, float(r.z0) + float(r.d) * 0.84, PI],
	]
	for raw: Array in vents:
		_model("hall_roof_unit", Vector3(float(raw[0]), h + 0.22, float(raw[1])),
			float(raw[2]))


# ---------------------------------------------------------------- 隔墙

func _wall_run(m: Dictionary) -> void:
	var axis := String(m.get("axis", "x"))
	var gx := int(m.get("x", 0))
	var gy := int(m.get("y", 0))
	var length := float(m.get("length", 1)) * _cell
	var height := float(m.get("height", 5.0))
	var base_y := float(m.get("base", 0.0))
	var mat := String(m.get("mat", "concrete"))
	var t := float(m.get("thickness", 0.16))
	var doors: Array = m.get("doors", [])
	var wins: Array = m.get("windows", [])
	var openings := _strip_openings(doors + wins, 0.0, length)
	# 把相对墙起点的区间平移到世界坐标。
	for op: Dictionary in openings:
		op["a"] = float(op["a"]) + (_origin.x + float(gx) * _cell if axis == "x" \
			else _origin.z + float(gy) * _cell)
		op["b"] = float(op["b"]) + (_origin.x + float(gx) * _cell if axis == "x" \
			else _origin.z + float(gy) * _cell)
	if axis == "x":
		var z := _origin.z + float(gy) * _cell
		_wall_x(_origin.x + float(gx) * _cell,
			_origin.x + float(gx) * _cell + length, z, openings, height, mat, t, base_y)
	else:
		var x := _origin.x + float(gx) * _cell
		_wall_z(_origin.z + float(gy) * _cell,
			_origin.z + float(gy) * _cell + length, x, openings, height, mat, t, base_y)


# ---------------------------------------------------------------- 室内陈设

func _fitout(m: Dictionary) -> void:
	var room := String(m.get("room", ""))
	match room:
		"hall":
			_fit_hall(m)
		"storage":
			_fit_storage(m)
		"control":
			_fit_control(m)
		"maintenance":
			_fit_maintenance(m)
		"break":
			_fit_break(m)
		"locker":
			_fit_locker(m)
		"compressor":
			_fit_compressor(m)
		"reception":
			_fit_reception(m)
		"office":
			_fit_office(m)
		"archive":
			_fit_archive(m)
		"meeting":
			_fit_meeting(m)
		"manager":
			_fit_manager(m)
		"corridor":
			_fit_corridor(m)


func _inset(r: Dictionary, pad := 0.7) -> Dictionary:
	return {
		"x0": float(r.x0) + pad, "x1": float(r.x1) - pad,
		"z0": float(r.z0) + pad, "z1": float(r.z1) - pad,
		"cx": float(r.cx), "cz": float(r.cz),
		"w": maxf(1.0, float(r.w) - pad * 2.0),
		"d": maxf(1.0, float(r.d) - pad * 2.0),
	}


func _fit_hall(m: Dictionary) -> void:
	var r := _inset(_rect(m), 1.0)
	var x0 := float(r.x0)
	var z0 := float(r.z0)
	var w := float(r.w)
	var d := float(r.d)
	var h := float(m.get("height", 7.0))
	var press_w := minf(6.4, w * 0.34)
	var press_d := minf(5.0, d * 0.26)
	var px := x0 + w * 0.24
	var pz := z0 + d * 0.36

	# 大型工业压机：底座、两根立柱、上横梁、滑块、液压站。
	_box(Vector3(px, 0.35, pz), Vector3(press_w, 0.7, press_d), "concrete_dark")
	for sx in [-0.42, 0.42]:
		_box(Vector3(px + press_w * sx, 2.5, pz),
			Vector3(0.9, 5.0, press_d * 0.92), "steel")
	_box(Vector3(px, 4.9, pz), Vector3(press_w, 1.1, press_d * 0.92), "rust")
	_box(Vector3(px, 1.7, pz), Vector3(press_w * 0.48, 2.0, press_d * 0.6), "steel")
	_box(Vector3(px, 0.95, pz), Vector3(press_w * 0.7, 0.5, press_d * 0.82), "dark")
	_box(Vector3(px - press_w * 0.52, 1.0, pz + press_d * 0.52),
		Vector3(1.4, 1.2, 1.0), "dark")
	_box(Vector3(px - press_w * 0.52, 1.7, pz + press_d * 0.52),
		Vector3(0.9, 0.25, 0.65), "yellow", false)
	# 安全围栏：东、南两侧，留出操作口。
	for zz in [pz - press_d * 0.6, pz + press_d * 0.6]:
		_box(Vector3(px + press_w * 0.58, 0.95, zz),
			Vector3(0.12, 1.9, 0.12), "yellow")
	_box(Vector3(px + press_w * 0.58, 1.85, pz),
		Vector3(0.12, 0.12, press_d * 1.2), "yellow")
	_box(Vector3(px + press_w * 0.58, 0.95, pz),
		Vector3(0.12, 0.12, press_d * 1.2), "yellow")
	for i in 4:
		_cyl(Vector3(px - press_w * 0.6 + float(i) * press_w * 0.4, h - 0.9, pz),
			0.13, 3.2, "rust", Vector3.RIGHT)
	# 站位离围栏/机身 0.9 米：旧版贴在围栏上（0.1 米），敌人胶囊根本站不进去。
	_cover(Vector3(px + press_w * 0.58 + 0.9, 0.9, pz),
		Vector3(px + press_w * 0.5, 1.0, pz), 1.6)
	_cover(Vector3(px - press_w * 0.5 - 0.9, 0.9, pz - press_d * 0.2),
		Vector3(px - press_w * 0.5, 1.0, pz - press_d * 0.2), 1.6)

	# 废弃生产线：输送带横贯大厅，辊筒、支腿、检修工位。
	var line_z := z0 + d * 0.72
	var line_x0 := x0 + w * 0.06
	var line_len := w * 0.78
	_box(Vector3(line_x0 + line_len * 0.5, 0.55, line_z),
		Vector3(line_len, 0.7, 1.8), "rust")
	_box(Vector3(line_x0 + line_len * 0.5, 0.95, line_z),
		Vector3(line_len - 0.6, 0.12, 1.45), "dark")
	var rollers := maxi(4, int(line_len / 1.85))
	for i in rollers:
		var rx := line_x0 + line_len * (float(i) + 0.5) / float(rollers)
		_cyl(Vector3(rx, 0.96, line_z), 0.18, 1.5, "steel", Vector3.BACK)
	for i in 4:
		var lx := line_x0 + line_len * (float(i) + 0.5) / 4.0
		_box(Vector3(lx, 0.45, line_z), Vector3(0.5, 0.9, 2.4), "steel")
	_box(Vector3(line_x0 + line_len * 0.9, 1.7, line_z),
		Vector3(2.0, 1.4, 1.4), "yellow")
	# 支腿外沿在 ±1.2 米，站位退到 2.1 米（旧版 1.3 米贴着支腿）。
	_cover(Vector3(line_x0 + line_len * 0.5, 0.9, line_z + 2.1),
		Vector3(line_x0 + line_len * 0.5, 1.0, line_z + 1.2), 1.4)
	_cover(Vector3(line_x0 + line_len * 0.28, 0.9, line_z - 2.1),
		Vector3(line_x0 + line_len * 0.28, 1.0, line_z - 1.2), 1.4)

	# 多台工业电动机：沿大厅东侧排列。
	var motor_x := x0 + w * 0.74
	var motor_z := z0 + d * 0.42
	for i in 3:
		var mz := motor_z + float(i) * 3.6
		_box(Vector3(motor_x, 1.0, mz), Vector3(2.6, 1.5, 2.2), "dark")
		_cyl(Vector3(motor_x, 1.5, mz + 1.25), 0.52, 1.4, "rust", Vector3.BACK)
		_box(Vector3(motor_x, 2.15, mz), Vector3(0.7, 0.9, 0.7), "yellow")
		_cyl(Vector3(motor_x + 1.35, 1.2, mz), 0.3, 2.4, "steel", Vector3.RIGHT)
		# 站西侧：东侧那根传动轴（长 2.4 米）从机身一直伸到 +2.55 米，旧版点正好在轴里。
		_cover(Vector3(motor_x - 2.2, 1.0, mz), Vector3(motor_x - 1.3, 1.0, mz), 1.3)

	# 悬挂式工业吊车：两条轨道 + 桥架 + 吊钩。
	var beam_y := minf(h - 0.8, 6.2)
	for rz in [z0 + d * 0.2, z0 + d * 0.8]:
		_box(Vector3(r.cx, beam_y, rz), Vector3(w - 0.4, 0.3, 0.35), "steel")
		_box(Vector3(r.cx, beam_y - 0.45, rz), Vector3(w - 0.6, 0.14, 0.12), "rust", false)
	_box(Vector3(x0 + w * 0.56, beam_y + 0.1, r.cz),
		Vector3(0.55, 0.3, d * 0.6), "yellow")
	_box(Vector3(x0 + w * 0.56, beam_y - 0.5, z0 + d * 0.42),
		Vector3(1.4, 1.1, 1.5), "dark")
	_box(Vector3(x0 + w * 0.56, beam_y - 2.2, z0 + d * 0.42),
		Vector3(0.08, 2.6, 0.08), "steel", false)
	_box(Vector3(x0 + w * 0.56, beam_y - 3.5, z0 + d * 0.42),
		Vector3(0.9, 0.28, 0.9), "rust")

	# 叉车、钢卷、托盘、包装工位、废料堆。
	_forklift_at(Vector3(x0 + w * 0.86, 0.0, z0 + d * 0.86), 0.0)
	for i in 2:
		_cyl(Vector3(x0 + w * 0.88, 0.7, z0 + d * 0.18 + float(i) * 2.0),
			0.65, 1.4, "steel", Vector3.BACK, true)
	_box(Vector3(x0 + w * 0.72, 0.5, z0 + d * 0.9),
		Vector3(2.6, 0.9, 1.0), "wood")
	_box(Vector3(x0 + w * 0.72, 1.0, z0 + d * 0.9),
		Vector3(2.2, 0.1, 0.8), "dark", false)
	for i in 5:
		_box(Vector3(x0 + w * 0.12 + float(i) * 0.8, 0.22 + float(i % 2) * 0.12,
			z0 + d * 0.94), Vector3(1.1, 0.35, 0.7), "rust", false,
			float(i) * 0.3)

	# 沿墙管线与电缆桥架：不挡人，抬头有内容。
	for side in [0, 1]:
		var wz := float(r.z0) + 0.15 if side == 0 else float(r.z1) - 0.15
		for y in [h - 1.4, h - 1.1, h - 0.8]:
			_box(Vector3(r.cx, y, wz), Vector3(w - 1.0, 0.08, 0.3), "rust", false)
	for zz in [z0 + d * 0.3, z0 + d * 0.55]:
		for i in 2:
			_cyl(Vector3(r.cx, h - 1.0 + float(i) * 0.26, zz + float(i) * 0.4),
				0.11, w - 1.0, "steel", Vector3.RIGHT)
	# 地面油污与警示线。
	for spec: Array in [[x0 + w * 0.35, z0 + d * 0.5, 4.2, 3.0],
			[x0 + w * 0.7, z0 + d * 0.62, 3.6, 2.6]]:
		var stain := _box(Vector3(spec[0], 0.115, spec[1]),
			Vector3(spec[2], 0.02, spec[3]), "oil", false)
		stain.rotation.y = 0.4
	_box(Vector3(px + press_w * 0.75, 0.12, pz),
		Vector3(0.1, 0.02, press_d * 1.4), "yellow", false)

	# 贴东侧隔墙内表面的工业管架：挂在 5.2 m 高处，三根管自带在模型里，不挡人。
	# r.x1 是墙内侧退 1 m 的线，+0.88 正好落在 0.24 m 厚墙的西侧表面。
	for i in 2:
		_model("hall_pipe_rack", Vector3(float(r.x1) + 0.88, 5.2,
			z0 + d * (0.35 + float(i) * 0.3)), -PI * 0.5)

	# 高棚灯：按面积布 3×2 / 3×3 / 4×3 网格。
	var lx := maxi(2, int(round(w / 9.0)))
	var lz := maxi(2, int(round(d / 9.0)))
	for ix in lx:
		for iz in lz:
			var lpx := x0 + w * (float(ix) + 0.5) / float(lx)
			var lpz := z0 + d * (float(iz) + 0.5) / float(lz)
			_light(Vector3(lpx, h - 1.0, lpz), 3.4, 19.0)


func _fit_storage(m: Dictionary) -> void:
	var r := _inset(_rect(m), 0.5)
	var x0 := float(r.x0)
	var z0 := float(r.z0)
	var w := float(r.w)
	var d := float(r.d)
	var h := float(m.get("height", 4.4))
	# 两排货架贴南北墙，中间留 2.5 m 以上通道。
	for side in [0, 1]:
		var sz := z0 + 0.5 if side == 0 else float(r.z1) - 0.5
		var shelves := maxi(2, int(w / 2.4))
		for i in shelves:
			var sx := x0 + (float(i) + 0.5) * w / float(shelves)
			_box(Vector3(sx, 1.5, sz), Vector3(2.2, 0.16, 0.7), "steel")
			_box(Vector3(sx, 2.7, sz), Vector3(2.2, 0.16, 0.7), "steel")
			for lx in [-1.0, 0.0, 1.0]:
				_box(Vector3(sx + lx, 1.5, sz), Vector3(0.1, 3.0, 0.7), "rust")
			for k in 2:
				_box(Vector3(sx - 0.5 + float(k) * 1.0, 1.95, sz),
					Vector3(0.7, 0.7, 0.55), "wood", false)
		# 货架是通透的（只有立柱和搁板挡人），不算掩体；真正能挡的是东墙的货箱。
		if side == 0:
			_cover(Vector3(float(r.x1) - 2.4, 0.9, z0 + d * 0.5),
				Vector3(float(r.x1) - 1.5, 1.0, z0 + d * 0.5), 1.1)
	# 地面货箱沿东墙码放，中间通道和出生点保持空的。
	for i in 3:
		_box(Vector3(float(r.x1) - 0.9, 0.55, z0 + d * (0.28 + float(i) * 0.22)),
			Vector3(1.2, 1.1, 1.0), "wood", true, float(i) * 0.15)
	_box(Vector3(float(r.x1) - 1.8, 0.08, z0 + d * 0.62),
		Vector3(2.4, 0.16, 1.6), "wood")
	_light(Vector3(r.cx, h - 0.5, r.cz), 1.8, 12.0)


func _fit_control(m: Dictionary) -> void:
	var r := _inset(_rect(m), 0.5)
	var x0 := float(r.x0)
	var z0 := float(r.z0)
	var w := float(r.w)
	var d := float(r.d)
	var h := float(m.get("height", 4.0))
	# 控制台沿东墙一字排开：西墙是通往大厅的门，不能堵。
	var consoles := maxi(2, int(d / 2.2))
	for i in consoles:
		var cz := z0 + (float(i) + 0.5) * d / float(consoles)
		_box(Vector3(float(r.x1) - 0.55, 0.55, cz), Vector3(0.8, 1.1, 1.6), "dark")
		_box(Vector3(float(r.x1) - 0.2, 1.15, cz), Vector3(0.08, 0.35, 1.1), "lamp", false)
		_box(Vector3(float(r.x1) - 0.55, 1.15, cz), Vector3(0.7, 0.1, 1.4), "steel", false)
	_cover(Vector3(float(r.x1) - 1.85, 1.1, z0 + d * 0.5),
		Vector3(float(r.x1) - 0.95, 1.2, z0 + d * 0.5), 1.4)
	# 服务器柜与值班桌。
	_box(Vector3(r.cx, 1.0, float(r.z1) - 0.55),
		Vector3(1.0, 2.0, 0.7), "dark")
	_box(Vector3(r.cx, 1.3, float(r.z1) - 0.9),
		Vector3(0.5, 0.18, 0.04), "red", false)
	_box(Vector3(r.cx, 0.72, float(r.z1) - 1.0),
		Vector3(1.8, 0.12, 0.8), "wood")
	_box(Vector3(r.cx, 0.4, float(r.z1) - 1.0),
		Vector3(1.4, 0.7, 0.12), "dark")
	_light(Vector3(r.cx, h - 0.5, r.cz), 1.8, 11.0)


func _fit_maintenance(m: Dictionary) -> void:
	var r := _inset(_rect(m), 0.5)
	var x0 := float(r.x0)
	var z0 := float(r.z0)
	var w := float(r.w)
	var d := float(r.d)
	var h := float(m.get("height", 4.2))
	# 工作台、工具柜、台钳、零件盒。
	_box(Vector3(x0 + w * 0.28, 0.45, z0 + d * 0.3),
		Vector3(w * 0.45, 0.9, 0.8), "wood")
	_box(Vector3(x0 + w * 0.28, 0.95, z0 + d * 0.3),
		Vector3(w * 0.42, 0.1, 0.7), "steel", false)
	_box(Vector3(x0 + w * 0.28, 1.15, z0 + d * 0.3),
		Vector3(0.5, 0.4, 0.35), "dark", false)
	_box(Vector3(float(r.x1) - 0.7, 1.1, z0 + d * 0.35),
		Vector3(0.7, 2.2, 1.2), "dark")
	_box(Vector3(float(r.x1) - 0.7, 1.4, z0 + d * 0.35),
		Vector3(0.04, 0.16, 0.7), "red", false)
	# 备用轮胎与油桶。
	var tires := maxi(3, int(w / 1.4))
	for i in tires:
		_cyl(Vector3(x0 + 1.0 + float(i) * 1.2, 0.35, float(r.z1) - 1.2),
			0.42, 0.7, "dark", Vector3.UP, true)
	for i in 2:
		_cyl(Vector3(x0 + w * 0.72 + float(i) * 1.1, 0.55, z0 + d * 0.7),
			0.34, 1.1, "rust", Vector3.UP, true)
	_box(Vector3(x0 + w * 0.5, 0.6, z0 + d * 0.8),
		Vector3(2.2, 1.2, 0.8), "rust")
	# 工作台南侧：旧版的点落在台面里（台面宽 0.45w，点在 0.5w）。
	_cover(Vector3(x0 + w * 0.28, 1.0, z0 + d * 0.3 + 1.3),
		Vector3(x0 + w * 0.28, 1.0, z0 + d * 0.3 + 0.4), 1.3)
	_light(Vector3(r.cx, h - 0.4, r.cz), 1.6, 11.0)


func _fit_break(m: Dictionary) -> void:
	var r := _inset(_rect(m), 0.5)
	var x0 := float(r.x0)
	var z0 := float(r.z0)
	var w := float(r.w)
	var d := float(r.d)
	var h := float(m.get("height", 3.4))
	_box(Vector3(r.cx, 0.72, r.cz), Vector3(minf(3.2, w * 0.5), 0.12, 1.2), "wood")
	_box(Vector3(r.cx, 0.38, r.cz), Vector3(minf(2.8, w * 0.42), 0.7, 0.3), "dark")
	for i in 4:
		var ang := float(i) * PI * 0.5
		# 椅子压到桌沿以内，别在桌子和椅子之间留一条能塞进人的窄缝。
		var sx: float = float(r.cx) + cos(ang) * minf(1.5, w * 0.26)
		var sz: float = float(r.cz) + sin(ang) * minf(0.72, d * 0.2)
		_box(Vector3(sx, 0.45, sz), Vector3(0.5, 0.9, 0.5), "dark")
	# 铁皮柜、冰箱、饮水机。
	for i in 3:
		_box(Vector3(x0 + 0.6 + float(i) * 0.9, 1.0, z0 + 0.5),
			Vector3(0.8, 2.0, 0.55), "steel")
	_box(Vector3(float(r.x1) - 0.8, 0.9, z0 + 0.6),
		Vector3(0.9, 1.8, 0.7), "paper")
	_box(Vector3(float(r.x1) - 0.8, 1.2, float(r.z1) - 0.6),
		Vector3(0.5, 1.2, 0.5), "paper")
	# 北墙铁皮柜背后：旧版的点在桌子正中心。
	_cover(Vector3(x0 + 0.6, 0.9, z0 + 1.675),
		Vector3(x0 + 0.6, 1.0, z0 + 0.775), 2.0)
	_light(Vector3(r.cx, h - 0.4, r.cz), 1.3, 9.0)


func _fit_locker(m: Dictionary) -> void:
	var r := _inset(_rect(m), 0.5)
	var x0 := float(r.x0)
	var w := float(r.w)
	var z0 := float(r.z0)
	var h := float(m.get("height", 3.4))
	var count := maxi(4, int(w / 1.0))
	for i in count:
		var lx := x0 + (float(i) + 0.5) * w / float(count)
		for side in [0, 1]:
			var lz := z0 + 0.45 if side == 0 else float(r.z1) - 0.45
			_box(Vector3(lx, 1.0, lz), Vector3(0.8, 2.0, 0.5), "steel")
			_box(Vector3(lx, 1.45, lz), Vector3(0.05, 0.12, 0.1), "dark", false)
	# 中间换鞋凳。
	_box(Vector3(r.cx, 0.42, r.cz), Vector3(minf(4.0, w * 0.6), 0.12, 0.6), "wood")
	for sx in [-0.45, 0.45]:
		_box(Vector3(r.cx + minf(4.0, w * 0.6) * sx, 0.2, r.cz),
			Vector3(0.12, 0.4, 0.5), "dark", false)
	_light(Vector3(r.cx, h - 0.4, r.cz), 1.2, 8.0)


func _fit_compressor(m: Dictionary) -> void:
	var r := _inset(_rect(m), 0.5)
	var x0 := float(r.x0)
	var z0 := float(r.z0)
	var w := float(r.w)
	var d := float(r.d)
	var h := float(m.get("height", 4.2))
	_box(Vector3(x0 + w * 0.3, 0.75, z0 + d * 0.4),
		Vector3(2.6, 1.5, 1.5), "dark")
	_box(Vector3(x0 + w * 0.3, 1.65, z0 + d * 0.4),
		Vector3(1.2, 0.55, 1.0), "yellow")
	for i in 2:
		var tx := x0 + w * 0.7 + float(i) * 1.3
		_cyl(Vector3(tx, 1.4, z0 + d * 0.5), 0.55, 2.8, "rust", Vector3.UP, true)
		_cyl(Vector3(tx, 2.55, z0 + d * 0.5), 0.35, 0.5, "steel", Vector3.UP)
		_cyl(Vector3(tx, 3.0, z0 + d * 0.5), 0.12, 0.6, "steel", Vector3.UP)
	for i in 3:
		_cyl(Vector3(r.cx, h - 0.9, z0 + 0.6 + float(i) * 0.35),
			0.1, w * 0.8, "steel", Vector3.RIGHT)
	# 机身南侧：旧版的点在机身正中心。
	_cover(Vector3(x0 + w * 0.3, 1.2, z0 + d * 0.4 + 1.65),
		Vector3(x0 + w * 0.3, 1.2, z0 + d * 0.4 + 0.75), 1.5)
	_light(Vector3(r.cx, h - 0.4, r.cz), 1.2, 8.0)


func _fit_reception(m: Dictionary) -> void:
	var r := _inset(_rect(m), 0.5)
	var x0 := float(r.x0)
	var z0 := float(r.z0)
	var w := float(r.w)
	var d := float(r.d)
	var h := float(m.get("height", 3.4))
	# 前台、沙发、公告板、绿植。
	_box(Vector3(x0 + w * 0.32, 0.55, z0 + d * 0.28),
		Vector3(minf(3.6, w * 0.45), 1.1, 0.75), "wood")
	_box(Vector3(x0 + w * 0.32, 1.18, z0 + d * 0.28),
		Vector3(minf(3.4, w * 0.42), 0.1, 0.55), "dark")
	# 沙发必须离开东侧楼梯门：原来沙发东沿离墙只有 0.75 m，
	# 玩家胶囊直径 0.8 m，被卡在沙发和楼梯间墙之间进不去。
	_box(Vector3(x0 + w * 0.18, 0.35, float(r.z1) - 0.7),
		Vector3(1.6, 0.7, 0.8), "tarp")
	# 公告板贴北墙挂。墙面是格子边界往内 0.15（墙厚 0.3），
	# 之前用内缩矩形（+0.5）算位置，板子离墙 0.5 米，看着像凭空飘着一块板。
	var face_z: float = float(_rect(m).z0) + 0.19
	_box(Vector3(x0 + w * 0.56, 2.1, face_z),
		Vector3(2.26, 1.16, 0.05), "dark", false)
	_box(Vector3(x0 + w * 0.56, 2.1, face_z + 0.05),
		Vector3(2.2, 1.1, 0.05), "paper", false)
	_cyl(Vector3(float(r.x1) - 0.9, 0.55, z0 + 0.7), 0.32, 1.0, "tarp", Vector3.UP, true)
	# 前台南侧：旧版的点在前台正中心。
	_cover(Vector3(x0 + w * 0.32, 0.9, z0 + d * 0.28 + 1.275),
		Vector3(x0 + w * 0.32, 1.0, z0 + d * 0.28 + 0.375), 1.2)
	_light(Vector3(r.cx, h - 0.4, r.cz), 1.1, 9.0)


func _fit_office(m: Dictionary) -> void:
	var r := _inset(_rect(m), 0.5)
	var x0 := float(r.x0)
	var z0 := float(r.z0)
	var w := float(r.w)
	var d := float(r.d)
	var h := float(m.get("height", 3.4))
	# 办公桌：最多 3 张，桌间至少留 1.4 m；椅子收进桌下，
	# 否则桌沿和椅背之间会留一条 0.2 m 的缝，玩家侧着走会卡进去。
	var desks := clampi(int(w / 3.2), 2, 3)
	for i in desks:
		var dx := x0 + (float(i) + 0.5) * w / float(desks)
		_box(Vector3(dx, 0.72, z0 + d * 0.3), Vector3(1.5, 0.12, 0.78), "wood")
		_box(Vector3(dx, 0.4, z0 + d * 0.3), Vector3(1.3, 0.7, 0.12), "dark")
		_box(Vector3(dx, 1.05, z0 + d * 0.26), Vector3(0.5, 0.36, 0.06), "dark")
		_box(Vector3(dx, 0.45, z0 + d * 0.3 + 0.5),
			Vector3(0.52, 0.9, 0.52), "dark")
		_box(Vector3(dx + 0.7, 0.82, z0 + d * 0.3 + 0.1),
			Vector3(0.3, 0.06, 0.4), "paper", false)
	# 铁皮柜靠东墙，但必须让开东墙那樘通往档案室的门（门在墙长 0.6 处）：
	# 旧版柜子在 0.55 处，正堵住门洞北半边，档案室在导航上成了孤岛——
	# 玩家挤得进去，AI 寻路进不去。挪到 0.85（房间东南角）。
	_box(Vector3(float(r.x1) - 0.7, 0.9, z0 + d * 0.85),
		Vector3(0.7, 1.8, 1.2), "steel")
	_box(Vector3(x0 + 0.6, 0.4, float(r.z1) - 0.5),
		Vector3(0.8, 0.8, 0.6), "dark")
	# 铁皮文件柜西侧：旧版的点卡在办公桌里。
	_cover(Vector3(float(r.x1) - 1.95, 0.9, z0 + d * 0.85),
		Vector3(float(r.x1) - 1.05, 1.0, z0 + d * 0.85), 1.8)
	_light(Vector3(r.cx, h - 0.4, r.cz), 1.2, 9.0)


func _fit_archive(m: Dictionary) -> void:
	var r := _inset(_rect(m), 0.5)
	var x0 := float(r.x0)
	var z0 := float(r.z0)
	var w := float(r.w)
	var d := float(r.d)
	var h := float(m.get("height", 3.4))
	for i in 2:
		var sz: float = z0 + d * (0.28 + float(i) * 0.44)
		var count := maxi(2, int((w - 1.0) / 1.9))
		for k in count:
			var sx: float = x0 + 0.5 + (float(k) + 0.5) * (w - 1.0) / float(count)
			_box(Vector3(sx, 1.0, sz), Vector3(1.1, 2.0, 0.45), "steel")
			_box(Vector3(sx, 1.3, sz - 0.25), Vector3(0.85, 0.18, 0.05), "paper", false)
		# 两排书架：第 1 排站南侧过道，第 2 排站北侧过道。旧版的点在书架里。
		var side := 1.0 if i == 0 else -1.0
		_cover(Vector3(r.cx, 1.1, sz + side * 1.125),
			Vector3(r.cx, 1.2, sz + side * 0.225), 1.6)
	for i in 3:
		_box(Vector3(x0 + 0.6 + float(i) * 0.65, 0.2, float(r.z1) - 0.6),
			Vector3(0.55, 0.4, 0.45), "wood", false, float(i) * 0.2)
	_light(Vector3(r.cx, h - 0.4, r.cz), 1.0, 8.0)


func _fit_meeting(m: Dictionary) -> void:
	var r := _inset(_rect(m), 0.5)
	var w := float(r.w)
	var d := float(r.d)
	var h := float(m.get("height", 3.4))
	_box(Vector3(r.cx, 0.73, r.cz), Vector3(minf(5.2, w * 0.65), 0.14, 2.0), "wood")
	_box(Vector3(r.cx, 0.38, r.cz), Vector3(minf(4.6, w * 0.58), 0.7, 0.3), "dark")
	for i in 3:
		var cx: float = float(r.cx) - minf(2.6, w * 0.26) + float(i) * minf(2.6, w * 0.26)
		for side in [-1.0, 1.0]:
			_box(Vector3(cx, 0.45, r.cz + side * 1.15),
				Vector3(0.52, 0.9, 0.52), "dark")
	# 白板与投影幕：贴墙挂。墙面在格子边界往内 0.15，不能用内缩矩形算。
	var face_z: float = float(_rect(m).z0) + 0.19
	_box(Vector3(r.cx - w * 0.2, 2.0, face_z),
		Vector3(minf(3.6, w * 0.45) + 0.06, 1.16, 0.05), "dark", false)
	_box(Vector3(r.cx - w * 0.2, 2.0, face_z + 0.05),
		Vector3(minf(3.6, w * 0.45), 1.1, 0.05), "paper", false)
	_box(Vector3(r.cx + w * 0.24, 1.9, face_z + 0.03),
		Vector3(1.3, 0.8, 0.06), "dark", false)
	# 长桌西端：旧版的点在桌子正中心。
	var table_half := minf(2.6, w * 0.325)
	_cover(Vector3(r.cx - table_half - 0.9, 0.9, r.cz),
		Vector3(r.cx - table_half, 0.8, r.cz), 1.0)
	_light(Vector3(r.cx, h - 0.4, r.cz), 1.3, 10.0)


func _fit_manager(m: Dictionary) -> void:
	var r := _inset(_rect(m), 0.5)
	var x0 := float(r.x0)
	var z0 := float(r.z0)
	var w := float(r.w)
	var d := float(r.d)
	var h := float(m.get("height", 3.4))
	_box(Vector3(x0 + w * 0.35, 0.75, z0 + d * 0.35),
		Vector3(minf(2.8, w * 0.5), 0.14, 0.9), "wood")
	_box(Vector3(x0 + w * 0.35, 0.4, z0 + d * 0.35),
		Vector3(minf(2.4, w * 0.44), 0.7, 0.2), "dark")
	_box(Vector3(x0 + w * 0.35, 1.1, z0 + d * 0.3),
		Vector3(0.55, 0.36, 0.06), "dark")
	_box(Vector3(x0 + w * 0.35, 0.45, z0 + d * 0.35 + 0.5),
		Vector3(0.52, 0.9, 0.52), "dark")
	_box(Vector3(float(r.x1) - 0.7, 1.0, z0 + d * 0.55),
		Vector3(0.7, 2.0, 1.4), "wood")
	for i in 4:
		_box(Vector3(float(r.x1) - 0.7, 0.6 + float(i) * 0.42, z0 + d * 0.55),
			Vector3(0.5, 0.3, 0.4), "paper", false)
	# 资料柜西侧：旧版的点在办公桌里。
	_cover(Vector3(float(r.x1) - 1.95, 0.9, z0 + d * 0.55),
		Vector3(float(r.x1) - 1.05, 1.0, z0 + d * 0.55), 2.0)
	_light(Vector3(r.cx, h - 0.4, r.cz), 1.1, 9.0)


func _fit_corridor(m: Dictionary) -> void:
	var r := _inset(_rect(m), 0.3)
	var x0 := float(r.x0)
	var z0 := float(r.z0)
	var w := float(r.w)
	var h := float(m.get("height", 3.4))
	# 饮水机、绿植、公告板、清洁推车。
	_box(Vector3(x0 + 0.6, 0.55, z0 + 0.5), Vector3(0.55, 1.1, 0.55), "paper")
	_box(Vector3(x0 + 0.6, 1.2, z0 + 0.5), Vector3(0.4, 0.25, 0.4), "steel", false)
	_cyl(Vector3(float(r.x1) - 0.8, 0.5, z0 + 0.5), 0.3, 0.9, "tarp", Vector3.UP, true)
	_box(Vector3(r.cx, 2.15, z0 + 0.2), Vector3(minf(3.0, w * 0.4), 0.9, 0.05),
		"paper", false)
	_box(Vector3(float(r.x1) - 1.4, 0.45, float(r.z1) - 0.5),
		Vector3(0.8, 0.9, 0.55), "rust")
	_light(Vector3(r.cx, h - 0.4, r.cz), 1.0, 8.0)


# ---------------------------------------------------------------- 维修走廊

func _catwalk(m: Dictionary) -> void:
	var r := _rect(m)
	var y := float(m.get("height", 4.2))
	var w := float(r.w)
	var d := float(r.d)
	var x0 := float(r.x0)
	var z0 := float(r.z0)
	var z1 := float(r.z1)
	# 平台与立柱。
	_box(Vector3(r.cx, y - 0.12, r.cz), Vector3(w, 0.24, d), "steel")
	var posts := maxi(2, int(w / 4.0))
	for i in posts + 1:
		var px := x0 + float(i) * w / float(posts)
		_box(Vector3(px, y * 0.5, z0 + 0.3), Vector3(0.18, y, 0.18), "rust")
		_box(Vector3(px, y * 0.5, z1 - 0.3), Vector3(0.18, y, 0.18), "rust")
	# 南侧栏杆与两端封边，楼梯口留空。
	_railing_x(x0 + 2.2, float(r.x1) - 2.2, z1, y)
	_railing_z(z0, z1, x0, y)
	_railing_z(z0, z1, float(r.x1), y)
	# 两端楼梯：从平台往南落到大厅地面。
	var run := minf(5.0, maxf(3.6, y * 1.15))
	var stair_w := 1.7
	# 楼梯顶端必须停在平台外沿（z1），往平台里多伸 0.1 m 会被楼板顶住。
	_stair_z(x0 + 1.2, z1 + run, z1 + 0.05, y, stair_w)
	_stair_z(float(r.x1) - 1.2, z1 + run, z1 + 0.05, y, stair_w)
	_nav_link(Vector3(x0 + 1.2, 0.55, z1 + run + 2.0),
		Vector3(x0 + 1.2, y + 0.5, z1 - 1.2))
	_nav_link(Vector3(float(r.x1) - 1.2, 0.55, z1 + run + 2.0),
		Vector3(float(r.x1) - 1.2, y + 0.5, z1 - 1.2))
	# 走廊上的工具箱与备件架，给二层一点掩体。
	# 工具箱贴北侧栏杆放，别横在 2.5 m 宽的走廊中间：
	# 1 m 深的箱子会把只剩 1.5 m 的通道再切一半，导航直接断成两截。
	_box(Vector3(r.cx - 3.0, y + 0.6, z0 + 0.55),
		Vector3(1.5, 1.2, 0.55), "yellow")
	_box(Vector3(r.cx + 3.5, y + 0.8, z0 + 0.5),
		Vector3(2.0, 1.6, 0.5), "rust")
	# 工具箱/备件架南侧：旧版的点在箱子里面。
	_cover(Vector3(r.cx - 3.0, y + 0.7, z0 + 1.725),
		Vector3(r.cx - 3.0, y + 1.0, z0 + 0.825), 1.3)
	_cover(Vector3(r.cx + 3.5, y + 0.8, z0 + 1.65),
		Vector3(r.cx + 3.5, y + 1.0, z0 + 0.75), 1.5)
	for i in 2:
		_light(Vector3(x0 + w * (0.3 + float(i) * 0.4), y + 2.3, r.cz),
			1.2, 8.0, Color(1.0, 0.86, 0.62))
	# 走廊底板下方再挂两盏，否则从大厅抬头是一片纯黑的钢梁天花板。
	for i in 3:
		_light(Vector3(x0 + w * (0.22 + float(i) * 0.28), y - 0.55, r.cz),
			1.3, 9.0, Color(1.0, 0.88, 0.66))
	_build_meta.append({
		"name": "维修走廊", "kind": "catwalk",
		"center": Vector3(r.cx, y * 0.5, r.cz),
		"size": Vector2(w, d), "height": y,
		"stair": Vector3(x0 + 1.2, 0.15, z1 + run + 0.5),
		"stair_top": Vector3(x0 + 1.2, y + 0.15, z1 - 0.6),
	})


func _railing_x(x1: float, x2: float, z: float, y: float) -> void:
	var lo := minf(x1, x2)
	var hi := maxf(x1, x2)
	if hi - lo <= 0.1:
		return
	_box(Vector3((lo + hi) * 0.5, y + 1.05, z), Vector3(hi - lo, 0.09, 0.09), "rust")
	_box(Vector3((lo + hi) * 0.5, y + 0.55, z), Vector3(hi - lo, 0.07, 0.07), "rust")
	var count := maxi(2, int(ceil((hi - lo) / 2.0)))
	for i in count + 1:
		var x := lerpf(lo, hi, float(i) / float(count))
		_box(Vector3(x, y + 0.55, z), Vector3(0.07, 1.1, 0.07), "rust")


func _railing_z(z1: float, z2: float, x: float, y: float) -> void:
	var lo := minf(z1, z2)
	var hi := maxf(z1, z2)
	if hi - lo <= 0.1:
		return
	_box(Vector3(x, y + 1.05, (lo + hi) * 0.5), Vector3(0.09, 0.09, hi - lo), "rust")
	_box(Vector3(x, y + 0.55, (lo + hi) * 0.5), Vector3(0.07, 0.07, hi - lo), "rust")
	var count := maxi(2, int(ceil((hi - lo) / 2.0)))
	for i in count + 1:
		var z := lerpf(lo, hi, float(i) / float(count))
		_box(Vector3(x, y + 0.55, z), Vector3(0.07, 1.1, 0.07), "rust")


## 直跑楼梯：z_low 是低端，z_high 是高端；12 级，末级与楼面平齐。
##
## 台阶只做视觉，碰撞全部交给一块斜板。玩家的自动登步探针只看前方 0.62 m，
## 12 级实体台阶会在第二、三级就被探针挡住，人永远迈不上第一级（“楼梯卡模型”）。
## 斜板同时解决碰撞和贴地，脚底不会一格一格地跳。
func _stair_z(x: float, z_low: float, z_high: float, y_top: float, width: float) -> void:
	var steps := 12
	var run := (z_high - z_low) / float(steps)
	var rise := y_top / float(steps)
	for i in steps:
		var top_y := rise * float(i + 1)
		var z := z_low + run * (float(i) + 0.5)
		# 只做踏面，不再从地面堆一整块实心：旧版每级都是"从地面到踏面"的方块，
		# 侧面糊成一整片板，挨着栏杆/设备时看着像穿模。
		_box(Vector3(x, top_y - 0.03, z),
			Vector3(width, 0.06, absf(run) + 0.02), "steel", false)
	# 斜板碰撞：顶面正好落在各级踏步的前缘连线上。
	var dz := z_high - z_low
	var length := sqrt(dz * dz + y_top * y_top)
	# 两侧各一根斜梁托住踏面，侧面有明确的梁线，不再是一块平板。
	var beam_slope := atan2(-y_top, dz)
	for sx in [-1.0, 1.0]:
		var beam := _box(Vector3(x + float(sx) * (width * 0.5 - 0.05), y_top * 0.5 - 0.17,
			(z_low + z_high) * 0.5), Vector3(0.09, 0.32, length), "rust", false)
		beam.rotation = Vector3(beam_slope, 0.0, 0.0)
	var normal := Vector3(0.0, -dz, y_top).normalized()
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(width, 0.3, length + 0.06)
	shape.shape = box
	shape.position = Vector3(x, y_top * 0.5, (z_low + z_high) * 0.5) - normal * 0.15
	# 让盒子的局部 +Z 对准「低端 → 高端」。
	shape.rotation.x = atan2(-y_top, dz)
	_body.add_child(shape)
	# 楼梯扶手要跟着坡度走；用普通水平栏杆会横在半空。
	for sx in [-1.0, 1.0]:
		var px: float = x + float(sx) * width * 0.5
		for lift in [1.0, 0.58]:
			var rail := _box(Vector3(px, y_top * 0.5 + lift,
				(z_low + z_high) * 0.5), Vector3(0.07, 0.07, length),
				"rust", false)
			rail.rotation = Vector3(atan2(-y_top, dz), 0.0, 0.0)
		for t in [0.04, 0.36, 0.68, 0.96]:
			var py: float = y_top * float(t)
			var pz: float = lerpf(z_low, z_high, float(t))
			_box(Vector3(px, py + 0.5, pz), Vector3(0.06, 1.0, 0.06), "rust", false)


func _nav_link(bottom: Vector3, top: Vector3) -> void:
	var link := NavigationLink3D.new()
	link.bidirectional = true
	link.start_position = bottom
	link.end_position = top
	add_child(link)


# ---------------------------------------------------------------- 办公楼

## 办公楼外墙外观：两层各贴一层办公板（窗洞换窗、门口装门），只装视觉。
func _office_facade(r: Dictionary, h: float, t: float, doors: Array, wins: Array) -> void:
	var top_h := maxf(3.0, h - FLOOR_H)
	var sides: Array = [
		["north", true, float(r.z0) - t * 0.5, PI, float(r.x0), float(r.x1)],
		["south", true, float(r.z1) + t * 0.5, 0.0, float(r.x0), float(r.x1)],
		["west", false, float(r.x0) - t * 0.5, -PI * 0.5, float(r.z0), float(r.z1)],
		["east", false, float(r.x1) + t * 0.5, PI * 0.5, float(r.z0), float(r.z1)],
	]
	for raw: Array in sides:
		var side := String(raw[0])
		var along_x := bool(raw[1])
		var wall := float(raw[2])
		var rot := float(raw[3])
		var a0 := float(raw[4])
		var a1 := float(raw[5])
		for floor_i in 2:
			var base_y := 0.0 if floor_i == 0 else FLOOR_H
			var layer_h := FLOOR_H if floor_i == 0 else top_h
			var entries: Array = wins if floor_i != 0 else doors + wins
			var ops := _side_openings(entries, side, a0, a1 - a0)
			_facade_run(ops, a0, a1, along_x, wall, rot, base_y,
				"office_wall_panel", Vector2(5.0, 3.4), "office_window",
				Vector2(1.8, 1.5), 5.0, 0.1, layer_h, [])
			if floor_i != 0:
				continue
			# 门洞 2.6~2.8 m 宽、2.6 m 高，模型 1.8×2.4 按洞宽与洞高缩放。
			for op: Dictionary in ops:
				if String(op["kind"]) != "door":
					continue
				var dw := float(op["b"]) - float(op["a"])
				_place_on_wall("office_door", along_x, wall, rot,
					(float(op["a"]) + float(op["b"])) * 0.5, 0.0,
					dw / 1.8, DOOR_H / 2.4)


func _office_shell(m: Dictionary) -> void:
	var r := _rect(m)
	var h := float(m.get("height", 7.0))
	var t := 0.3
	var doors: Array = m.get("doors", [])
	var wins: Array = m.get("windows", [])
	# 一层 / 二层各建一段墙，二层窗是真开洞，不是贴面。
	for base in [0.0, FLOOR_H]:
		var wh := FLOOR_H if base < 0.01 else h - FLOOR_H
		var d_here := doors if base < 0.01 else []
		_wall_x(r.x0, r.x1, r.z0,
			_side_openings(d_here + wins, "north", r.x0, r.w), wh, "concrete", t, base)
		_wall_x(r.x0, r.x1, r.z1,
			_side_openings(d_here + wins, "south", r.x0, r.w), wh, "concrete", t, base)
		_wall_z(r.z0, r.z1, r.x0,
			_side_openings(d_here + wins, "west", r.z0, r.d), wh, "concrete", t, base)
		_wall_z(r.z0, r.z1, r.x1,
			_side_openings(d_here + wins, "east", r.z0, r.d), wh, "concrete", t, base)

	# 外观套件：两层各贴一层办公板，窗洞换窗、门口装门。纯装饰。
	_office_facade(r, h, t, doors, wins)

	# 一层地坪、二层楼板、屋顶。楼梯口留在东南角。
	_box(Vector3(r.cx, 0.05, r.cz), Vector3(r.w - 0.2, 0.1, r.d - 0.2), "concrete")
	# 楼梯间净宽只有 2 m：洞口必须正好开在楼梯间里（以前向屋里多挖了 1 m，
	# 还在墙另一侧留了个洞），并且要覆盖整段楼梯，否则人会顶着二层楼板。
	var stair_cx := float(r.x1) - 1.0
	var stair_w := 1.5
	var stair_bottom := float(r.z1) - 1.2
	var stair_top := float(r.z1) - 6.2
	var stair_x0 := float(r.x1) - 1.95
	var stair_z0 := stair_top - 0.05
	var stair_x1 := float(r.x1) - 0.1
	var stair_z1 := stair_bottom + 0.35
	# 楼板按“避开楼梯口”拆成四块。
	_box(Vector3((float(r.x0) + stair_x0) * 0.5, FLOOR_H - 0.11, r.cz),
		Vector3(stair_x0 - float(r.x0), 0.22, r.d), "concrete")
	_box(Vector3((stair_x1 + float(r.x1)) * 0.5, FLOOR_H - 0.11, r.cz),
		Vector3(float(r.x1) - stair_x1, 0.22, r.d), "concrete")
	_box(Vector3((stair_x0 + stair_x1) * 0.5, FLOOR_H - 0.11,
			(float(r.z0) + stair_z0) * 0.5),
		Vector3(stair_x1 - stair_x0, 0.22, stair_z0 - float(r.z0)), "concrete")
	_box(Vector3((stair_x0 + stair_x1) * 0.5, FLOOR_H - 0.11,
			(stair_z1 + float(r.z1)) * 0.5),
		Vector3(stair_x1 - stair_x0, 0.22, float(r.z1) - stair_z1), "concrete")
	_box(Vector3(r.cx, h - 0.12, r.cz), Vector3(r.w + 0.2, 0.24, r.d + 0.2),
		"concrete_dark")
	# 女儿墙。
	for side in 4:
		var pos := Vector3.ZERO
		var size := Vector3.ZERO
		if side == 0:
			pos = Vector3(r.cx, h + 0.45, float(r.z0) + 0.15)
			size = Vector3(r.w, 0.9, 0.3)
		elif side == 1:
			pos = Vector3(r.cx, h + 0.45, float(r.z1) - 0.15)
			size = Vector3(r.w, 0.9, 0.3)
		else:
			pos = Vector3(float(r.x0) + 0.15 if side == 2 else float(r.x1) - 0.15,
				h + 0.45, r.cz)
			size = Vector3(0.3, 0.9, r.d)
		_box(pos, size, "concrete")

	# 楼梯：一层东南上二层，靠东墙，净宽 1.5 m，顶端留 0.5 m 平台接二层楼板。
	_stair_z(stair_cx, stair_bottom, stair_top, FLOOR_H, stair_w)
	_nav_link(Vector3(stair_cx, 0.55, stair_bottom + 0.9),
		Vector3(stair_cx, FLOOR_H + 0.5, stair_top - 0.7))
	# 二层洞口三面护栏：西侧和南侧，防止从走廊直接掉进楼梯井。
	_railing_x(stair_x0 + 0.1, stair_x1 - 0.05, stair_z1 - 0.12, FLOOR_H)
	_railing_z(stair_z0 + 0.1, stair_z1 - 0.1, stair_x0 + 0.12, FLOOR_H)
	# 楼梯间壁灯：楼梯是深色钢踏步，没有直射光时整段是黑的。
	_light(Vector3(stair_x0 + 0.22, 3.3, stair_bottom - 0.6), 1.1, 8.0,
		Color(1.0, 0.92, 0.78))
	_light(Vector3(stair_x0 + 0.22, 5.9, stair_top + 1.1), 0.9, 7.0,
		Color(1.0, 0.92, 0.78))
	_build_meta.append({
		"name": "办公楼", "kind": "office",
		"center": Vector3(r.cx, h * 0.5, r.cz),
		"size": Vector2(r.w, r.d), "height": h,
		"stair": Vector3(stair_cx, 0.15, stair_bottom + 0.9),
		"stair_top": Vector3(stair_cx, FLOOR_H + 0.15, stair_top - 0.7),
	})

	# 吊顶：把二层楼板底面的深色混凝土盖住，办公室看起来才像办公室。
	# 一层吊顶必须给楼梯口留洞，否则抬头是平的，楼梯却穿天花板上去。
	var cy: float = FLOOR_H - 0.22
	_box(Vector3((float(r.x0) + 0.25 + stair_x0) * 0.5, cy, r.cz),
		Vector3(stair_x0 - float(r.x0) - 0.25, 0.06, r.d - 0.5), "ceiling", false)
	_box(Vector3((stair_x1 + float(r.x1) - 0.25) * 0.5, cy, r.cz),
		Vector3(float(r.x1) - 0.25 - stair_x1, 0.06, r.d - 0.5), "ceiling", false)
	_box(Vector3((stair_x0 + stair_x1) * 0.5, cy,
			(float(r.z0) + 0.25 + stair_z0) * 0.5),
		Vector3(stair_x1 - stair_x0, 0.06, stair_z0 - float(r.z0) - 0.25), "ceiling", false)
	_box(Vector3((stair_x0 + stair_x1) * 0.5, cy,
			(stair_z1 + float(r.z1) - 0.25) * 0.5),
		Vector3(stair_x1 - stair_x0, 0.06, float(r.z1) - 0.25 - stair_z1), "ceiling", false)
	_box(Vector3(r.cx, h - 0.35, r.cz),
		Vector3(r.w - 0.5, 0.06, r.d - 0.5), "ceiling", false)
	# 屋顶空调、排气管与水箱。
	var roof_y := h + 0.15
	for i in 2:
		var ax := float(r.x0) + float(r.w) * (0.25 + float(i) * 0.45)
		var az := float(r.z0) + float(r.d) * 0.3
		_box(Vector3(ax, roof_y + 0.55, az), Vector3(2.0, 1.1, 1.4), "steel", false)
		_box(Vector3(ax, roof_y + 1.15, az), Vector3(1.4, 0.18, 1.0), "dark", false)
		_cyl(Vector3(ax + 0.3, roof_y + 1.35, az), 0.35, 0.3, "rust", Vector3.UP, false)
	for i in 2:
		_cyl(Vector3(float(r.x0) + float(r.w) * (0.72 + float(i) * 0.1), roof_y + 0.8,
			float(r.z0) + float(r.d) * 0.72), 0.16, 1.6, "steel", Vector3.UP, false)
	_cyl(Vector3(float(r.x0) + float(r.w) * 0.82, roof_y + 0.7,
		float(r.z0) + float(r.d) * 0.35), 0.7, 1.4, "concrete_dark", Vector3.UP, false)

	# 南侧走廊/接待区的独立灯：网格灯多半落在隔墙另一侧，走廊本身照不到。
	for base in [0.0, FLOOR_H]:
		for fx in [0.3, 0.72]:
			_light(Vector3(float(r.x0) + float(r.w) * fx, base + 2.65,
				float(r.z1) - 1.4), 1.6, 10.0, Color(1.0, 0.93, 0.8))

	# 两层室内灯。
	for base in [0.0, FLOOR_H]:
		var nx := maxi(2, int(round(float(r.w) / 10.0)))
		var nz := maxi(2, int(round(float(r.d) / 9.0)))
		for ix in nx:
			for iz in nz:
				_light(Vector3(
					float(r.x0) + float(r.w) * (float(ix) + 0.5) / float(nx),
					base + 2.65,
					float(r.z0) + float(r.d) * (float(iz) + 0.5) / float(nz)),
					# 办公室的隔墙把灯挡成一个个小格子，单盏 1.2 能量在走廊里
					# 只剩一片黑；抬到 1.9、半径 12 米，相邻房间互相补一点。
					1.9, 12.0, Color(1.0, 0.93, 0.8))


# ---------------------------------------------------------------- 装卸货场

func _yard_platform(m: Dictionary) -> void:
	var r := _rect(m)
	var ph := float(m.get("height", 0.45))
	var w := float(r.w)
	var d := float(r.d)
	_box(Vector3(r.cx, ph * 0.5, r.cz), Vector3(w, ph, d), "concrete_dark")
	# 南端两级踏步，人物能走上来。
	_box(Vector3(r.cx, ph * 0.33, float(r.z1) + 0.55),
		Vector3(w, ph * 0.66, 1.1), "concrete_dark")
	_box(Vector3(r.cx, ph * 0.17, float(r.z1) + 1.45),
		Vector3(w, ph * 0.34, 0.9), "concrete_dark")
	# 雨棚与立柱。
	var canopy_y := float(m.get("canopy", 4.8))
	_box(Vector3(r.cx + 0.6, canopy_y, r.cz), Vector3(w + 1.2, 0.22, d), "rust")
	var posts := maxi(2, int(d / 6.0))
	for i in posts + 1:
		var pz := float(r.z0) + float(i) * d / float(posts)
		_box(Vector3(float(r.x1) - 0.5, canopy_y * 0.5, pz),
			Vector3(0.24, canopy_y, 0.24), "steel")
	# 边缘黄线、缓冲块、托盘。
	_box(Vector3(r.cx - w * 0.5 + 0.18, ph + 0.03, r.cz),
		Vector3(0.12, 0.06, d - 0.6), "yellow", false)
	for i in maxi(2, int(d / 5.0)):
		var bz := float(r.z0) + 1.0 + float(i) * 4.5
		_box(Vector3(float(r.x0) + 0.35, ph + 0.35, bz),
			Vector3(0.5, 0.7, 0.6), "dark")
	_box(Vector3(r.cx, ph + 0.25, float(r.z1) - 2.0),
		Vector3(1.8, 0.4, 2.4), "wood")
	_box(Vector3(r.cx, ph + 0.9, float(r.z1) - 3.5),
		Vector3(1.4, 1.4, 1.4), "wood")
	# 木箱北侧：旧版的点面前是空的（依托点落在平台上）。
	_cover(Vector3(r.cx, ph + 0.6, float(r.z1) - 5.1),
		Vector3(r.cx, ph + 0.9, float(r.z1) - 4.2), 1.2)
	# 装卸雨棚：挂在厂房东墙的贴板外面（墙外表面 0.15 + 板厚 0.36），
	# 每段 5 m，沿平台长度错开三段；顶板外缘 4.15 m，落在既有 4.8 m 雨棚下方。
	for frac: float in [0.2, 0.5, 0.8]:
		_model("dock_canopy", Vector3(float(r.x0) + 0.51, 3.2,
			float(r.z0) + d * frac), PI * 0.5)
	# 雨棚下两盏灯，接入建筑灯组。
	for i in 2:
		_light(Vector3(r.cx, canopy_y - 0.4,
			float(r.z0) + d * (0.25 + float(i) * 0.5)), 2.2, 14.0,
			Color(1.0, 0.9, 0.72))


## 货柜：2 格长条，带顶底梁、端门锁杆和贴纸；两端各一个 AI 掩体。
func _cargo_container(m: Dictionary) -> void:
	var r := _rect(m)
	var rot := float(m.get("rot", 0)) * PI * 0.5
	var c := Vector3(float(r.cx), 0.0, float(r.cz))
	var long := maxf(float(r.w), float(r.d)) - 0.35
	var deep := minf(float(r.w), float(r.d)) - 0.15
	var paint := "cargo_red" if String(m.get("paint", "red")) == "red" else "cargo_blue"
	var h := 2.55
	_box(c + Vector3(0.0, h * 0.5 + 0.08, 0.0), Vector3(long, h, deep), paint, true, rot)
	# 顶底梁
	_box(c + Vector3(0.0, 0.1, 0.0), Vector3(long + 0.12, 0.2, deep + 0.1),
		"dark", false, rot)
	_box(c + Vector3(0.0, h + 0.08, 0.0), Vector3(long + 0.12, 0.18, deep + 0.1),
		"dark", false, rot)
	# 两端门框与锁杆（沿长边两端）
	var half := long * 0.5
	for sx in [-1.0, 1.0]:
		_box(c + Vector3(sx * half, h * 0.5 + 0.08, 0.0),
			Vector3(0.1, h - 0.3, deep - 0.2), "dark", false, rot)
		for lz in [-0.55, 0.0, 0.55]:
			_box(c + Vector3(sx * (half + 0.07), h * 0.5 + 0.08, lz),
				Vector3(0.05, h - 0.45, 0.05), "rust", false, rot)
	# 侧面贴纸与检修梯
	_box(c + Vector3(0.0, 1.35, deep * 0.5 + 0.01), Vector3(2.0, 1.0, 0.03),
		"paper", false, rot)
	_box(c + Vector3(-half + 0.9, 1.2, deep * 0.5 + 0.02), Vector3(0.35, 2.0, 0.05),
		"dark", false, rot)
	# 两个长面各两个点：旧版把点放在箱体正中心（物体内部），AI 选它就会卡死。
	for sx in [-0.25, 0.25]:
		for sz in [-1.0, 1.0]:
			var stand := Vector3(sx * long, 0.0, sz * (deep * 0.5 + 0.9)).rotated(Vector3.UP, rot)
			var face := Vector3(sx * long, 0.0, sz * deep * 0.5).rotated(Vector3.UP, rot)
			_cover(c + stand + Vector3(0.0, 1.2, 0.0), c + face + Vector3(0.0, 1.2, 0.0), 2.4)


func _truck(m: Dictionary) -> void:
	var r := _rect(m)
	var c := Vector3(float(r.cx), 0.0, float(r.cz))
	var rot := float(m.get("rot", 0)) * PI * 0.5
	# 车身局部坐标：+Z 为车尾，-Z 为车头。rot 旋转整台车。
	var fwd := Vector3(0, 0, -1).rotated(Vector3.UP, rot)
	var right := Vector3(1, 0, 0).rotated(Vector3.UP, rot)
	var at := func(local: Vector3) -> Vector3:
		return c + right * local.x + Vector3(0, local.y, 0) + fwd * local.z
	# 底盘、车厢、驾驶室。车头是偏冷灰绿，车厢是锈红帆布，正面受光也能看出层次。
	_box(at.call(Vector3(0, 1.35, 1.0)), Vector3(2.5, 0.35, 7.2), "dark", true, rot)
	_box(at.call(Vector3(0, 2.05, 1.3)), Vector3(2.4, 2.5, 4.4), "truck_body", true, rot)
	_box(at.call(Vector3(0, 2.05, -2.1)), Vector3(2.2, 2.4, 3.0), "truck_cab", true, rot)
	_box(at.call(Vector3(0, 3.28, 1.3)), Vector3(2.44, 0.1, 4.44), "truck_top", false, rot)
	_box(at.call(Vector3(0, 1.35, -3.65)), Vector3(2.4, 0.32, 0.18), "dark", true, rot)
	_glass(at.call(Vector3(0, 2.25, -2.8)), Vector3(2.0, 0.9, 0.03), rot)
	for sx in [-1.0, 1.0]:
		_box(at.call(Vector3(sx * 1.22, 1.95, -2.9)),
			Vector3(0.12, 0.3, 0.45), "dark", false, rot)
	# 车厢侧板加强筋与尾门。
	for i in 5:
		var rz := 2.9 + float(i) * 0.38
		for sx in [-1.0, 1.0]:
			_box(at.call(Vector3(sx * 1.24, 2.05, rz)),
				Vector3(0.04, 2.1, 0.05), "rust", false, rot)
	_box(at.call(Vector3(0, 1.25, 3.65)), Vector3(2.5, 0.55, 0.25), "dark", true, rot)
	# 车厢上的褪色字块与检修梯，远看不是一整块纯色。
	_box(at.call(Vector3(1.22, 2.45, 1.6)), Vector3(0.03, 1.1, 2.4), "paper", false, rot)
	_box(at.call(Vector3(-1.23, 1.9, 3.2)), Vector3(0.06, 2.2, 0.5), "dark", false, rot)
	# 六个车轮（双后轴）。
	for sx in [-1.0, 1.0]:
		for lz in [-3.0, 1.3, 4.0]:
			var wp: Vector3 = at.call(Vector3(sx * 1.25, 0.55, lz))
			_cyl(wp, 0.48, 0.3, "dark", Vector3.RIGHT if absf(fwd.z) > 0.5 else Vector3.BACK,
				true)
	# 车厢两侧各一个、驾驶室右侧一个：旧版把点放在车厢中心（物体内部）。
	_cover(at.call(Vector3(2.1, 1.0, 1.3)), at.call(Vector3(1.2, 1.2, 1.3)), 2.0)
	_cover(at.call(Vector3(-2.1, 1.0, 1.3)), at.call(Vector3(-1.2, 1.2, 1.3)), 2.0)
	_cover(at.call(Vector3(2.0, 1.0, -2.2)), at.call(Vector3(1.1, 1.2, -2.2)), 1.6)


func _forklift(m: Dictionary) -> void:
	_forklift_at(Vector3(float(_rect(m).cx), 0.0, float(_rect(m).cz)),
		float(m.get("rot", 0)) * PI * 0.5)


func _forklift_at(pos: Vector3, rot_y: float) -> void:
	var c := pos
	var right := Vector3(1, 0, 0).rotated(Vector3.UP, rot_y)
	var fwd := Vector3(0, 0, 1).rotated(Vector3.UP, rot_y)
	_box(c + Vector3(0, 0.62, 0), Vector3(1.2, 0.9, 2.2), "yellow", true, rot_y)
	_box(c + Vector3(0, 1.45, -0.45), Vector3(1.0, 0.7, 0.7), "dark", false, rot_y)
	_box(c + fwd * 0.85 + Vector3(0, 1.65, 0),
		Vector3(0.14, 2.3, 0.14), "steel", true, rot_y)
	_box(c + fwd * 0.85 + Vector3(0, 2.6, 0),
		Vector3(1.0, 0.14, 0.14), "steel", false, rot_y)
	for sx in [-1.0, 1.0]:
		var wheel: Vector3 = c + right * (sx * 0.55) + fwd * -0.55
		_cyl(wheel + Vector3(0, 0.38, 0), 0.34, 0.25, "dark",
			Vector3.RIGHT if absf(right.z) < 0.5 else Vector3.BACK, true)
		var wheel2: Vector3 = c + right * (sx * 0.55) + fwd * 0.7
		_cyl(wheel2 + Vector3(0, 0.38, 0), 0.34, 0.25, "dark",
			Vector3.RIGHT if absf(right.z) < 0.5 else Vector3.BACK, true)
	for sx in [-1.0, 1.0]:
		_box(c + right * (sx * 0.38) + fwd * 1.35 + Vector3(0, 0.15, 0),
			Vector3(0.16, 0.08, 1.2), "steel", false, rot_y)
	# 车尾（配重侧）：旧版的点在车身里。
	_cover(c - fwd * 2.0 + Vector3(0, 1.0, 0), c - fwd * 1.1 + Vector3(0, 1.0, 0), 1.5)


# ---------------------------------------------------------------- 门卫室与大门

func _gatehouse(m: Dictionary) -> void:
	var r := _rect(m)
	var h := float(m.get("height", 3.2))
	# 四面墙：南面开门，北/东开窗。
	var door_at := float(m.get("door_at", 0.5))
	_wall_x(r.x0, r.x1, r.z0, _side_openings([
		{"side": "north", "at": 0.5, "w": 1.6, "kind": "window", "sill": 1.1, "h": 1.2},
	], "north", r.x0, r.w), h, "concrete", 0.24)
	_wall_x(r.x0, r.x1, r.z1, _side_openings([
		{"side": "south", "at": door_at, "w": 2.0, "kind": "door"},
	], "south", r.x0, r.w), h, "concrete", 0.24)
	_wall_z(r.z0, r.z1, r.x0, [], h, "concrete", 0.24)
	_wall_z(r.z0, r.z1, r.x1, _side_openings([
		{"side": "east", "at": 0.35, "w": 1.4, "kind": "window", "sill": 1.1, "h": 1.2},
	], "east", r.z0, r.d), h, "concrete", 0.24)
	_box(Vector3(r.cx, 0.05, r.cz), Vector3(r.w - 0.1, 0.1, r.d - 0.1), "concrete")
	_box(Vector3(r.cx, h + 0.08, r.cz), Vector3(r.w + 0.3, 0.16, r.d + 0.3),
		"concrete_dark")
	# 门卫室外壳：占地正好 10×7.5（4×3 格），均匀放大 4% 套在砖墙外面，
	# 既盖住原盒体又不和 0.24 m 厚的墙 Z 打架。
	_model("guard_booth", Vector3(r.cx, 0.0, r.cz), 0.0, Vector3.ONE * 1.04)
	# 桌、椅、登记本、暖瓶。
	_box(Vector3(float(r.x1) - 1.0, 0.75, r.cz), Vector3(1.4, 0.1, 0.8), "wood")
	_box(Vector3(float(r.x1) - 1.0, 0.4, r.cz), Vector3(1.1, 0.7, 0.2), "dark")
	_box(Vector3(float(r.x1) - 1.0, 0.85, r.cz), Vector3(0.4, 0.06, 0.3), "paper", false)
	_box(Vector3(float(r.x0) + 0.7, 0.45, r.cz), Vector3(0.55, 0.9, 0.55), "dark")
	_light(Vector3(r.cx, h - 0.45, r.cz), 1.0, 7.0)
	# 登记桌西侧：旧版的点在桌面上。
	_cover(Vector3(float(r.x1) - 2.6, 0.9, r.cz),
		Vector3(float(r.x1) - 1.7, 0.9, r.cz), 1.1)


## 独立点光源：生成器只给世界坐标，路灯/室内灯在这里落到组里。
func _point_lamp(m: Dictionary) -> void:
	var raw = m.get("pos", [0.0, 0.0, 0.0])
	var p := Vector3(float(raw[0]), float(raw[1]), float(raw[2]))
	if bool(m.get("street", false)):
		_street_lamp(p)
	else:
		_light(p + Vector3(0, 2.6, 0))


func _gate(m: Dictionary) -> void:
	var r := _rect(m)
	var c := Vector3(float(r.cx), 0.0, float(r.cz))
	# 两根门柱 + 横梁 + 厂牌，纯视觉，不挡路（道路从下面穿过）。
	for sx in [-1.0, 1.0]:
		_box(c + Vector3(sx * 3.2, 2.2, 0), Vector3(0.7, 4.4, 0.7), "concrete")
		_box(c + Vector3(sx * 3.2, 4.5, 0), Vector3(0.9, 0.2, 0.9), "concrete_dark")
	_box(c + Vector3(0, 4.5, 0), Vector3(6.6, 0.35, 0.35), "rust")
	_box(c + Vector3(0, 5.0, 0), Vector3(3.4, 1.0, 0.12), "yellow")
	_box(c + Vector3(0, 5.0, 0.08), Vector3(3.0, 0.7, 0.05), "dark", false)
	# 道闸杆（抬起状态），不参与碰撞。
	var bar := _box(c + Vector3(2.4, 3.0, 0), Vector3(3.6, 0.12, 0.12), "red", false)
	bar.rotation.z = 0.5
	# 门柱背后各一个：旧版把点放在门柱中心（物体内部）。
	_cover(c + Vector3(-3.2, 1.0, 1.25), c + Vector3(-3.2, 1.0, 0.35), 2.2)
	_cover(c + Vector3(3.2, 1.0, -1.25), c + Vector3(3.2, 1.0, -0.35), 2.2)


## 厂区角楼：四根钢柱架空到 6 米平台，铁皮顶 + 沙袋 + 探照灯。
## 纯视觉地标 + 探照灯，平台不参与碰撞（只有柱子会挡人），
## 免得玩家爬到半空把 AI 的视线与导航搞乱。
func _watchtower(m: Dictionary) -> void:
	var r := _rect(m)
	var h := float(m.get("height", 6.2))
	var half_x: float = r.w * 0.5 - 0.5
	var half_z: float = r.d * 0.5 - 0.5
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			_box(Vector3(float(r.cx) + sx * half_x, h * 0.5,
				float(r.cz) + sz * half_z), Vector3(0.24, h, 0.24), "rust")
			# 斜撑：从柱脚斜到平台下，远看是交叉的 X。
			var brace := _box(Vector3(float(r.cx) + sx * half_x * 0.5, h * 0.42,
				float(r.cz) + sz * half_z), Vector3(0.12, h * 1.05, 0.12),
				"rust", false)
			brace.rotation.z = sx * 0.34
			brace.rotation.x = sz * 0.16
	# 平台 + 一圈 1.05 米高的栏板（只挡视觉，不挡子弹：方便玩家看见塔上的人）。
	_box(Vector3(r.cx, h, r.cz), Vector3(r.w - 0.2, 0.2, r.d - 0.2), "concrete_dark")
	var rail_h := 1.05
	for sx in [-1.0, 1.0]:
		_box(Vector3(float(r.cx) + sx * half_x, h + 0.6, r.cz),
			Vector3(0.12, rail_h, r.d - 0.2), "corrugated", false)
	for sz in [-1.0, 1.0]:
		_box(Vector3(r.cx, h + 0.6, float(r.cz) + sz * half_z),
			Vector3(r.w - 0.2, rail_h, 0.12), "corrugated", false)
	# 铁皮顶：一根高柱 + 斜顶，雨夜从远处一眼就能认出这座塔。
	for sx in [-1.0, 1.0]:
		for sz in [-1.0, 1.0]:
			_box(Vector3(float(r.cx) + sx * half_x, h + 1.9,
				float(r.cz) + sz * half_z), Vector3(0.2, 2.2, 0.2), "rust")
	_box(Vector3(r.cx, h + 3.05, r.cz), Vector3(r.w + 0.9, 0.18, r.d + 0.9), "corrugated")
	# 塔上沙袋、探照灯、盘起来的电缆。
	_box(Vector3(float(r.cx) - 0.6, h + 0.35, float(r.cz) + 0.5),
		Vector3(1.1, 0.45, 0.5), "yellow")
	_light(Vector3(r.cx, h + 2.4, r.cz), 1.8, 16.0)
	_box(Vector3(float(r.cx) + 0.8, h + 0.16, float(r.cz) - 0.6),
		Vector3(0.5, 0.12, 0.5), "dark", false)


## 厂房外的排气烟囱：三段筒身 + 两道红白箍 + 顶盖，全图最高的一根地标。
func _stack(m: Dictionary) -> void:
	var r := _rect(m)
	var h := float(m.get("height", 16.0))
	var w := float(m.get("width", 1.6))
	var seg := 3
	for i in seg:
		var t := float(i) / float(seg)
		var seg_h := h / float(seg)
		var seg_w := lerpf(w, w * 0.68, t)
		_box(Vector3(r.cx, seg_h * (float(i) + 0.5), r.cz),
			Vector3(seg_w, seg_h, seg_w), "concrete_dark", i == 0)
		if i > 0:
			# 段间红白警示箍。
			_box(Vector3(r.cx, seg_h * float(i), r.cz),
				Vector3(seg_w + 0.14, 1.1, seg_w + 0.14), "yellow", false)
	# 顶盖与排气管口。
	_box(Vector3(r.cx, h + 0.18, r.cz), Vector3(w * 0.9, 0.36, w * 0.9), "rust")
	_box(Vector3(r.cx, h + 0.5, r.cz), Vector3(w * 0.35, 0.7, w * 0.35), "dark", false)
	_cover(Vector3(float(r.cx) - w, 0.9, float(r.cz)),
		Vector3(float(r.cx) + w, 0.9, float(r.cz)), 1.2)


# ---------------------------------------------------------------- 外围铁丝网

## 纯铁丝网围栏：立柱 + 五道横丝 + 交叉斜拉，比玩家部署的那版更高（默认 2.4 米）。
## 地图外围用它替掉原来的铁皮围挡瓦片，视觉上和玩家自己拉的铁丝网是同一套东西。
func _wire_run(m: Dictionary) -> void:
	var r := _rect(m)
	var h := float(m.get("height", 2.4))
	var axis := String(m.get("axis", "z"))
	var length: float = float(r.d) if axis == "z" else float(r.w)
	if length <= 0.2:
		return
	# 横丝从 0.35 米起每 0.5 米一道，最上一道压着柱顶。
	var wire_heights: Array = []
	var wy := 0.35
	while wy < h - 0.1:
		wire_heights.append(wy)
		wy += 0.5
	# 立柱：每 2.5 米一根，段首段尾各一根。
	var post_count := maxi(2, int(round(length / 2.5)) + 1)
	for i in post_count:
		var t := float(i) / float(post_count - 1)
		var px: float = r.cx if axis == "z" else lerpf(float(r.x0) + 0.12, float(r.x1) - 0.12, t)
		var pz: float = lerpf(float(r.z0) + 0.12, float(r.z1) - 0.12, t) if axis == "z" else float(r.cz)
		_box(Vector3(px, h * 0.5, pz), Vector3(0.09, h, 0.09), "steel")
	for raw in wire_heights:
		var wy2: float = raw
		var wire_size := Vector3(0.028, 0.028, length - 0.24) if axis == "z" 			else Vector3(length - 0.24, 0.028, 0.028)
		_box(Vector3(r.cx, wy2, r.cz), wire_size, "steel", false)
	# 每 5 米一对斜拉，凑成 X。只有视觉，不加碰撞。
	var seg := maxi(1, int(round(length / 5.0)))
	for i in seg:
		var mid := (float(i) + 0.5) / float(seg)
		for side in [-1.0, 1.0]:
			var brace := _box(Vector3(r.cx, h * 0.55, r.cz),
				Vector3(0.03, h * 1.25, 0.03), "steel", false)
			if axis == "z":
				brace.position = Vector3(float(r.cx) - side * 0.1, h * 0.55,
					lerpf(float(r.z0), float(r.z1), mid))
				brace.rotation.x = side * 0.62
			else:
				brace.position = Vector3(lerpf(float(r.x0), float(r.x1), mid), h * 0.55,
					float(r.cz) - side * 0.1)
				brace.rotation.z = side * 0.62
	# 一整段的薄碰撞墙：只给立柱做碰撞的话 AI 会从丝网缝里钻过去。
	var shape := CollisionShape3D.new()
	var solid := BoxShape3D.new()
	solid.size = Vector3(0.22, h, length) if axis == "z" else Vector3(length, h, 0.22)
	shape.shape = solid
	shape.position = Vector3(r.cx, h * 0.5, r.cz)
	_body.add_child(shape)
	# 也进掩体列表，让 AI 知道"这后面能躲"。
	if axis == "z":
		_cover(Vector3(float(r.cx), 1.0, float(r.z0)), Vector3(float(r.cx), 1.0, float(r.z1)), 1.15)
	else:
		_cover(Vector3(float(r.x0), 1.0, float(r.cz)), Vector3(float(r.x1), 1.0, float(r.cz)), 1.15)


# ---------------------------------------------------------------- 外围外景

## 地图外一圈简化外景：铺一块大地，远处摆几栋厂房剪影 + 水塔 + 烟囱。
## 只做视觉：不加碰撞、不进 cover_points / buildings 统计，也不参与导航。
func _backdrop_far(m: Dictionary) -> void:
	var cols := int(m.get("cols", 40))
	var rows := int(m.get("rows", 34))
	var hx := float(cols) * _cell * 0.5
	var hz := float(rows) * _cell * 0.5
	# 1) 外场地面：压在地图地面下方 4 厘米，盖住"走到边缘看见虚空"的断层。
	var ground := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	var span := maxf(hx, hz) * 6.0 + 200.0
	plane.size = Vector2(span, span)
	ground.mesh = plane
	ground.material_override = _kit.mat_simple(Color(0.42, 0.37, 0.29), "sand", 0.92)
	ground.position = Vector3(0.0, -0.04, 0.0)
	ground.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(ground)
	# 2) 远处厂房剪影：位置写死（不用随机数），每次生成一致，回归好比对。
	var far_mat: Material = _kit.mat_simple(Color(0.40, 0.39, 0.37), "concrete", 0.78)
	# [x 方向倍数, z 方向倍数, 宽, 深, 高, 朝向]
	# 倍数要 ≥2.0：机位常在地图边缘外 10~15 米，剪影离得太近会变成贴脸黑墙。
	var blocks: Array = [
		[-2.15, -0.55, 34.0, 22.0, 13.0, 0.18],
		[-1.85, 1.05, 26.0, 16.0, 9.0, -0.32],
		[2.20, -0.75, 30.0, 20.0, 11.0, 0.26],
		[1.95, 1.15, 22.0, 15.0, 8.0, -0.14],
		[0.25, -2.25, 40.0, 18.0, 15.0, 0.05],
		[-0.75, 2.30, 28.0, 16.0, 10.0, -0.08],
	]
	for raw in blocks:
		var b: Array = raw
		var mi := MeshInstance3D.new()
		var mesh := BoxMesh.new()
		mesh.size = Vector3(float(b[2]), float(b[4]), float(b[3]))
		mi.mesh = mesh
		mi.material_override = far_mat
		mi.position = Vector3(float(b[0]) * hx, float(b[4]) * 0.5 - 0.1, float(b[1]) * hz)
		mi.rotation.y = float(b[5])
		mi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(mi)
	# 3) 水塔：三条腿 + 圆罐，放在西北角外面，夜里是一个清晰的剪影。
	var tower_x := -hx - 46.0
	var tower_z := -hz - 34.0
	for i in 3:
		var ang := float(i) * TAU / 3.0
		var leg := MeshInstance3D.new()
		var leg_mesh := BoxMesh.new()
		leg_mesh.size = Vector3(0.5, 22.0, 0.5)
		leg.mesh = leg_mesh
		leg.material_override = far_mat
		leg.position = Vector3(tower_x + cos(ang) * 3.2, 11.0, tower_z + sin(ang) * 3.2)
		leg.rotation.x = sin(ang) * 0.06
		leg.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(leg)
	var tank := MeshInstance3D.new()
	var tank_mesh := CylinderMesh.new()
	tank_mesh.top_radius = 4.6
	tank_mesh.bottom_radius = 4.6
	tank_mesh.height = 7.0
	tank.mesh = tank_mesh
	tank.material_override = far_mat
	tank.position = Vector3(tower_x, 25.5, tower_z)
	tank.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(tank)
	# 4) 远处烟囱：东北角，两根，顶端略收，比地图里的烟囱更细更高。
	for spec: Array in [[hx + 58.0, -hz - 40.0, 34.0], [hx + 74.0, -hz - 26.0, 26.0]]:
		var chim := MeshInstance3D.new()
		var chim_mesh := CylinderMesh.new()
		chim_mesh.top_radius = 1.1
		chim_mesh.bottom_radius = 1.8
		chim_mesh.height = float(spec[2])
		chim.mesh = chim_mesh
		chim.material_override = far_mat
		chim.position = Vector3(float(spec[0]), float(spec[2]) * 0.5, float(spec[1]))
		chim.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(chim)

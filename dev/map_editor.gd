extends Node3D

## 地图编辑器（MAP_EDITOR.bat）：4 米网格上拼废土城市，保存为 user://maps/custom.json，F5 直接试玩。
## 操作：左键放置 / 右键删除 / Q E 旋转 / 滚轮换件 / WASD 平移 / Shift+滚轮缩放 /
##       Ctrl+S 保存 / Ctrl+L 加载 / 1-5 切分类 / F5 试用 / Esc 回大厅。
## 这是开发工具场景，不参与正式导出。

const TileDefsScript := preload("res://scripts/game/tile_defs.gd")
const TileKitScript := preload("res://scripts/game/tile_kit.gd")
const MapStoreScript := preload("res://scripts/game/map_store.gd")
const BuildingKitScript := preload("res://scripts/game/building_kit.gd")

const COLUMNS := 16
const ROWS := 16
const CELL := 4.0
## 精细物件模式：位置按 0.5 米吸附，不受 4 米格限制。
const FINE_GRID := 0.5
const FINE_HEIGHTS := [0.5, 1.2, 2.2, 3.5]
const FINE_MATERIALS := ["concrete", "brick", "corrugated", "wood"]

var _cols := COLUMNS
var _rows := ROWS
var _fine_mode := false
var _fine_root: Node3D
var _fine_items: Array = []
var _fine_kind := "wall"
var _fine_prop_ids: Array[String] = []
var _fine_prop_index := 0
var _fine_len := 2.0
var _fine_height_index := 3
var _fine_mat_index := 0
var _fine_door := false
var _fine_window := false
var _selected_cat := "wall"
var _selected_id := "wall_brick"
var _rot := 0
var _tiles: Dictionary = {}
var _buildings: Array = []
var _building_name := ""
var _building_opt: OptionButton
var _map_name := MapStoreScript.DEFAULT_NAME
## 两段式删除：第一次点只提醒，3 秒内再点才真正删除。
var _delete_armed_msec := -1

var _camera: Camera3D
var _root: Node3D
var _kit
var _building_kit
var _hover: MeshInstance3D
var _grid: MeshInstance3D
var _base: MeshInstance3D
var _focus := Vector3.ZERO
var _zoom := 1.0

var _tile_label: Label
var _status: Label


func _ready() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_setup_environment()
	_setup_world()
	_setup_camera()
	_build_ui()
	_reload_layout()
	if DisplayServer.get_name() == "headless":
		await get_tree().process_frame
		print("MAP_EDITOR: cols=%d rows=%d tiles=%d tile_defs=%d" % [
			_cols, _rows, _tiles.size(), TileDefsScript.TILES.size()])
		get_tree().quit()


func _process(delta: float) -> void:
	var move := Vector3.ZERO
	if Input.is_action_pressed("move_forward"):
		move.z -= 1.0
	if Input.is_action_pressed("move_back"):
		move.z += 1.0
	if Input.is_action_pressed("move_left"):
		move.x -= 1.0
	if Input.is_action_pressed("move_right"):
		move.x += 1.0
	if move != Vector3.ZERO:
		_focus += move.normalized() * 22.0 * _zoom * delta
		_focus.x = clampf(_focus.x, -_cols * CELL * 0.5, _cols * CELL * 0.5)
		_focus.z = clampf(_focus.z, -_rows * CELL * 0.5, _rows * CELL * 0.5)
		_update_camera()
	_update_hover()


func _unhandled_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.pressed:
		match event.button_index:
			MOUSE_BUTTON_LEFT:
				_place()
			MOUSE_BUTTON_RIGHT:
				_remove()
			MOUSE_BUTTON_WHEEL_UP:
				if event.shift_pressed:
					_zoom = clampf(_zoom - 0.1, 0.45, 2.5)
					_update_camera()
				elif _fine_mode:
					_fine_adjust(1)
				else:
					_cycle_tile(1)
			MOUSE_BUTTON_WHEEL_DOWN:
				if event.shift_pressed:
					_zoom = clampf(_zoom + 0.1, 0.45, 2.5)
					_update_camera()
				elif _fine_mode:
					_fine_adjust(-1)
				else:
					_cycle_tile(-1)
		return
	if event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_Q:
				_rotate(-1)
			KEY_E:
				_rotate(1)
			KEY_TAB:
				_toggle_fine()
			KEY_F when _fine_mode:
				_fine_kind = "prop" if _fine_kind == "wall" else "wall"
				_update_fine_label()
			KEY_R when _fine_mode:
				_fine_height_index = (_fine_height_index + 1) % FINE_HEIGHTS.size()
				_update_fine_label()
			KEY_M when _fine_mode:
				_fine_mat_index = (_fine_mat_index + 1) % FINE_MATERIALS.size()
				_update_fine_label()
			KEY_D when _fine_mode:
				_fine_door = not _fine_door
				_fine_window = false
				_update_fine_label()
			KEY_W when _fine_mode:
				_fine_window = not _fine_window
				_fine_door = false
				_update_fine_label()
			KEY_BRACKETLEFT when _fine_mode:
				_fine_adjust(-1)
			KEY_BRACKETRIGHT when _fine_mode:
				_fine_adjust(1)
			KEY_S when event.ctrl_pressed:
				_save()
			KEY_L when event.ctrl_pressed:
				_reload_layout()
			KEY_F5:
				_play()
			KEY_ESCAPE:
				get_tree().change_scene_to_file("res://scenes/lobby.tscn")
			KEY_1:
				_select_category("ground")
			KEY_2:
				_select_category("wall")
			KEY_3:
				_select_category("house")
			KEY_4:
				_select_category("roof")
			KEY_5:
				_select_category("prop")
			KEY_6:
				_select_category("interior")
			KEY_7:
				_select_category("street")


# ---------------------------------------------------------------- 场景搭建

func _setup_environment() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.18, 0.22, 0.28)
	sky_mat.sky_horizon_color = Color(0.56, 0.54, 0.48)
	sky_mat.ground_bottom_color = Color(0.05, 0.05, 0.05)
	sky_mat.ground_horizon_color = Color(0.3, 0.28, 0.25)
	sky.sky_material = sky_mat
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.9
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	var world := WorldEnvironment.new()
	world.environment = env
	add_child(world)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-55, -40, 0)
	sun.light_energy = 1.25
	sun.shadow_enabled = true
	add_child(sun)


func _setup_world() -> void:
	_root = Node3D.new()
	_root.name = "Tiles"
	add_child(_root)
	_fine_root = Node3D.new()
	_fine_root.name = "Fine"
	add_child(_fine_root)
	_kit = TileKitScript.new()
	_building_kit = BuildingKitScript.new()
	_fine_prop_ids = TileDefsScript.in_category("interior")
	_fine_prop_ids.append_array(TileDefsScript.in_category("street"))

	# 默认地面板：空白地图也有落脚视觉，保存时不写入。
	var base_mat := StandardMaterial3D.new()
	base_mat.albedo_color = Color(0.16, 0.16, 0.17)
	base_mat.roughness = 1.0
	_base = MeshInstance3D.new()
	var base_mesh := BoxMesh.new()
	_base.mesh = base_mesh
	_base.material_override = base_mat
	_base.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_base)
	_rebuild_grid()


func _setup_camera() -> void:
	_camera = Camera3D.new()
	_camera.fov = 55.0
	_camera.far = 400.0
	add_child(_camera)
	_update_camera()


func _update_camera() -> void:
	var up := 24.0 * _zoom
	var back := 15.0 * _zoom
	_camera.position = _focus + Vector3(0, up, back)
	_camera.look_at(_focus, Vector3.UP)


func _rebuild_grid() -> void:
	if _grid != null:
		_grid.queue_free()
	var half_x := float(_cols) * CELL * 0.5
	var half_z := float(_rows) * CELL * 0.5
	if _base != null:
		(_base.mesh as BoxMesh).size = Vector3(half_x * 2.0, 0.2, half_z * 2.0)
		_base.position = Vector3(0, -0.13, 0)

	var lines := ImmediateMesh.new()
	lines.surface_begin(Mesh.PRIMITIVE_LINES)
	for i in _cols + 1:
		var x := -half_x + float(i) * CELL
		lines.surface_add_vertex(Vector3(x, 0.03, -half_z))
		lines.surface_add_vertex(Vector3(x, 0.03, half_z))
	for i in _rows + 1:
		var z := -half_z + float(i) * CELL
		lines.surface_add_vertex(Vector3(-half_x, 0.03, z))
		lines.surface_add_vertex(Vector3(half_x, 0.03, z))
	lines.surface_end()
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.42, 0.5, 0.42, 0.45)
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_grid = MeshInstance3D.new()
	_grid.mesh = lines
	_grid.material_override = mat
	_grid.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_grid)

	if _hover == null:
		_hover = MeshInstance3D.new()
		var hm := BoxMesh.new()
		hm.size = Vector3(CELL * 0.96, 0.04, CELL * 0.96)
		_hover.mesh = hm
		var hmat := StandardMaterial3D.new()
		hmat.albedo_color = Color(0.9, 0.75, 0.25, 0.35)
		hmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
		hmat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		_hover.material_override = hmat
		_hover.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		add_child(_hover)


func _build_ui() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)

	var top := PanelContainer.new()
	top.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	top.custom_minimum_size = Vector2(0, 84)
	var top_style := StyleBoxFlat.new()
	top_style.bg_color = Color(0.03, 0.04, 0.05, 0.88)
	top.add_theme_stylebox_override("panel", top_style)
	layer.add_child(top)

	var top_box := VBoxContainer.new()
	top_box.add_theme_constant_override("separation", 4)
	top.add_child(top_box)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	top_box.add_child(row)
	for cat in TileDefsScript.CATEGORIES:
		var b := Button.new()
		b.text = "%d %s" % [TileDefsScript.CATEGORIES.find(cat) + 1, TileDefsScript.CATEGORY_LABELS[cat]]
		b.custom_minimum_size = Vector2(88, 32)
		b.pressed.connect(_select_category.bind(cat))
		row.add_child(b)
	_tile_label = Label.new()
	_tile_label.add_theme_font_size_override("font_size", 16)
	_tile_label.add_theme_color_override("font_color", Color(0.95, 0.9, 0.7))
	row.add_child(_tile_label)

	var building_names := BuildingKitScript.list_buildings()
	if not building_names.is_empty():
		_building_opt = OptionButton.new()
		_building_opt.add_item("仅瓦片")
		for building_name in building_names:
			_building_opt.add_item("建筑:" + building_name)
		_building_opt.custom_minimum_size = Vector2(140, 28)
		_building_opt.item_selected.connect(func(index: int) -> void:
			_building_name = "" if index == 0 else building_names[index - 1]
			_set_status("建筑模式：%s" % _building_name if _building_name != "" else "瓦片模式"))
		row.add_child(_building_opt)

	var map_row := HBoxContainer.new()
	map_row.add_theme_constant_override("separation", 6)
	top_box.add_child(map_row)
	var name_label := Label.new()
	name_label.text = "地图名："
	name_label.add_theme_font_size_override("font_size", 14)
	map_row.add_child(name_label)
	var name_edit := LineEdit.new()
	name_edit.text = _map_name
	name_edit.custom_minimum_size = Vector2(180, 28)
	name_edit.text_changed.connect(func(text: String) -> void:
		_map_name = MapStoreScript.sanitize_name(text))
	map_row.add_child(name_edit)
	for spec: Array in [["保存", _save], ["加载", _load_from_input], ["删除", _confirm_delete]]:
		var b := Button.new()
		b.text = String(spec[0])
		b.custom_minimum_size = Vector2(64, 28)
		b.pressed.connect(spec[1])
		map_row.add_child(b)

	var bottom := PanelContainer.new()
	bottom.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	bottom.custom_minimum_size = Vector2(0, 34)
	var bottom_style := StyleBoxFlat.new()
	bottom_style.bg_color = Color(0.03, 0.04, 0.05, 0.88)
	bottom.add_theme_stylebox_override("panel", bottom_style)
	layer.add_child(bottom)

	_status = Label.new()
	_status.text = "左键放置 · 右键删除 · Q/E 旋转 · 滚轮换件 · Shift+滚轮缩放 · Ctrl+S 保存 · Ctrl+L 加载 · F5 试玩"
	_status.add_theme_font_size_override("font_size", 14)
	_status.add_theme_color_override("font_color", Color(0.78, 0.8, 0.74))
	bottom.add_child(_status)

	_select_category(_selected_cat)


# ---------------------------------------------------------------- 操作

func _select_category(cat: String) -> void:
	_selected_cat = cat
	# 点分类按钮即退出建筑放置模式。
	_building_name = ""
	if _building_opt != null:
		_building_opt.selected = 0
	var ids := TileDefsScript.in_category(cat)
	if ids.is_empty():
		return
	_selected_id = ids[0]
	_rot = 0
	_update_labels()


func _cycle_tile(delta: int) -> void:
	var ids := TileDefsScript.in_category(_selected_cat)
	if ids.is_empty():
		return
	var index := ids.find(_selected_id)
	index = (index + delta) % ids.size()
	_selected_id = ids[index]
	_update_labels()


func _rotate(delta: int) -> void:
	if not TileDefsScript.can_rotate(_selected_id):
		return
	_rot = (_rot + delta + 4) % 4
	_update_labels()


func _update_labels() -> void:
	if _tile_label != null:
		_tile_label.text = "%s ｜ 旋转 %d°" % [TileDefsScript.label(_selected_id), _rot * 90]


func _mouse_cell() -> Vector2i:
	var mouse := get_viewport().get_mouse_position()
	var origin := _camera.project_ray_origin(mouse)
	var dir := _camera.project_ray_normal(mouse)
	var hit = Plane(Vector3.UP, 0.0).intersects_ray(origin, dir)
	if hit == null:
		return Vector2i(-9999, -9999)
	var p: Vector3 = hit
	return Vector2i(
		int(floor((p.x + float(_cols) * CELL * 0.5) / CELL)),
		int(floor((p.z + float(_rows) * CELL * 0.5) / CELL)))


func _update_hover() -> void:
	if _hover == null:
		return
	if _fine_mode:
		var fp := _mouse_fine()
		var half_xp := float(_cols) * CELL * 0.5
		var half_zp := float(_rows) * CELL * 0.5
		if absf(fp.x) > half_xp or absf(fp.z) > half_zp:
			_hover.visible = false
			return
		_hover.visible = true
		_hover.position = fp + Vector3(0, 0.06, 0)
		var fmesh := _hover.mesh as BoxMesh
		var fsize := Vector3(FINE_GRID * 0.96, 0.04, FINE_GRID * 0.96)
		if _fine_kind == "wall":
			var along_x := _rot % 2 == 0
			fsize = Vector3(_fine_len if along_x else FINE_GRID, 0.04,
				FINE_GRID if along_x else _fine_len)
		fmesh.size = fsize
		return
	var cell := _mouse_cell()
	if cell.x < 0 or cell.y < 0 or cell.x >= _cols or cell.y >= _rows:
		_hover.visible = false
		return
	_hover.visible = true
	var fp := _footprint(_selected_id, _rot)
	_hover.position = _cell_world_span(cell.x, cell.y, fp) + Vector3(0, 0.06, 0)
	var mesh := _hover.mesh as BoxMesh
	mesh.size = Vector3(float(fp.x) * CELL * 0.96, 0.04, float(fp.y) * CELL * 0.96)


func _place() -> void:
	if _fine_mode:
		_place_fine()
		return
	var cell := _mouse_cell()
	var fp := _footprint(_selected_id, _rot)
	if cell.x < 0 or cell.y < 0 or cell.x + fp.x > _cols or cell.y + fp.y > _rows:
		_set_status("超出地图边界")
		return
	if not _building_name.is_empty():
		_place_building(cell)
		return
	_clear_cells(cell, fp)
	var key := "%d,%d" % [cell.x, cell.y]
	var node = _kit.build(_root, _selected_id, _cell_world_span(cell.x, cell.y, fp), float(_rot) * PI * 0.5)
	_tiles[key] = {"id": _selected_id, "x": cell.x, "y": cell.y, "rot": _rot, "node": node}
	_set_status("已放置 %s @ (%d,%d)" % [TileDefsScript.label(_selected_id), cell.x, cell.y])


func _remove() -> void:
	if _fine_mode:
		_remove_fine()
		return
	var cell := _mouse_cell()
	for i in _buildings.size():
		var b: Dictionary = _buildings[i]
		if int(b.x) == cell.x and int(b.y) == cell.y:
			b.node.queue_free()
			_buildings.remove_at(i)
			_set_status("已删除建筑 %s" % b.name)
			return
	for key in _tiles.keys().duplicate():
		var t: Dictionary = _tiles[key]
		var fp := _footprint(String(t.id), int(t.rot))
		if cell.x >= int(t.x) and cell.x < int(t.x) + fp.x \
				and cell.y >= int(t.y) and cell.y < int(t.y) + fp.y:
			t.node.queue_free()
			_tiles.erase(key)
			_set_status("已删除 %s" % TileDefsScript.label(String(t.id)))
			return


func _place_building(cell: Vector2i) -> void:
	var layout := BuildingKitScript.load_building(_building_name)
	if layout.is_empty():
		_set_status("建筑 %s 读取失败" % _building_name)
		return
	var meta = _building_kit.build(_root, layout, _cell_world(cell.x, cell.y), float(_rot) * PI * 0.5)
	_buildings.append({
		"name": _building_name, "x": cell.x, "y": cell.y, "rot": _rot,
		"node": meta.get("node"),
	})
	_set_status("已放置建筑 %s @ (%d,%d)" % [_building_name, cell.x, cell.y])


func _load_buildings(entries: Array) -> void:
	for b in _buildings:
		b.node.queue_free()
	_buildings.clear()
	for entry in entries:
		var bname := String(entry.get("name", ""))
		if bname.is_empty():
			continue
		var layout := BuildingKitScript.load_building(bname)
		if layout.is_empty():
			continue
		var gx := int(entry.get("x", 0))
		var gz := int(entry.get("y", 0))
		var rot := int(entry.get("rot", 0))
		var meta = _building_kit.build(_root, layout, _cell_world(gx, gz), float(rot) * PI * 0.5)
		_buildings.append({"name": bname, "x": gx, "y": gz, "rot": rot, "node": meta.get("node")})


func _clear_cells(cell: Vector2i, fp: Vector2i) -> void:
	var new_is_ground := _selected_id.begins_with("ground_")
	for key in _tiles.keys().duplicate():
		var t: Dictionary = _tiles[key]
		var tfp := _footprint(String(t.id), int(t.rot))
		if not _overlaps(cell, fp, Vector2i(int(t.x), int(t.y)), tfp):
			continue
		if String(t.id).begins_with("ground_") != new_is_ground:
			continue
		t.node.queue_free()
		_tiles.erase(key)


func _overlaps(a: Vector2i, asize: Vector2i, b: Vector2i, bsize: Vector2i) -> bool:
	return a.x < b.x + bsize.x and a.x + asize.x > b.x \
		and a.y < b.y + bsize.y and a.y + asize.y > b.y


func _footprint(id: String, rot: int) -> Vector2i:
	var fp := TileDefsScript.footprint(id)
	if rot % 2 == 1:
		return Vector2i(fp.y, fp.x)
	return fp


func _cell_world(gx: int, gz: int) -> Vector3:
	return Vector3(
		(float(gx) + 0.5) * CELL - float(_cols) * CELL * 0.5,
		0.0,
		(float(gz) + 0.5) * CELL - float(_rows) * CELL * 0.5)


## 多格瓦片的锚点取占格区域中心，避免 2×1/2×2 建筑偏半格。
func _cell_world_span(gx: int, gz: int, fp: Vector2i) -> Vector3:
	return Vector3(
		(float(gx) + float(fp.x) * 0.5) * CELL - float(_cols) * CELL * 0.5,
		0.0,
		(float(gz) + float(fp.y) * 0.5) * CELL - float(_rows) * CELL * 0.5)


# ---------------------------------------------------------------- 精细物件（0.5 米）

func _toggle_fine() -> void:
	_fine_mode = not _fine_mode
	if _fine_mode:
		_update_fine_label()
		_set_status("精细物件模式：0.5 米吸附 ｜ F 切墙/物件 ｜ [ ] 长度/换件 ｜ R 高度 ｜ M 材质 ｜ D 门 W 窗 ｜ Tab 返回")
	else:
		_update_labels()
		_set_status("瓦片模式（4 米格）｜ Tab 进入精细物件模式")


func _update_fine_label() -> void:
	if not _fine_mode:
		return
	if _fine_kind == "wall":
		_tile_label.text = "精细墙段 长%.1f 高%.1f %s%s%s" % [
			_fine_len, FINE_HEIGHTS[_fine_height_index], FINE_MATERIALS[_fine_mat_index],
			" 门" if _fine_door else "", " 窗" if _fine_window else ""]
	else:
		var id := _fine_prop_ids[_fine_prop_index] if not _fine_prop_ids.is_empty() else ""
		_tile_label.text = "精细物件 %s ｜ 滚轮换件" % TileDefsScript.label(id)


func _fine_adjust(delta: int) -> void:
	if _fine_kind == "wall":
		_fine_len = clampf(_fine_len + float(delta) * 0.5, 0.5, 4.0)
	elif not _fine_prop_ids.is_empty():
		_fine_prop_index = (_fine_prop_index + delta + _fine_prop_ids.size()) % _fine_prop_ids.size()
	_update_fine_label()


func _mouse_fine() -> Vector3:
	var mouse := get_viewport().get_mouse_position()
	var origin := _camera.project_ray_origin(mouse)
	var dir := _camera.project_ray_normal(mouse)
	var hit = Plane(Vector3.UP, 0.0).intersects_ray(origin, dir)
	if hit == null:
		return Vector3(9999, 0, 9999)
	var p: Vector3 = hit
	return Vector3(roundf(p.x / FINE_GRID) * FINE_GRID, 0.0, roundf(p.z / FINE_GRID) * FINE_GRID)


func _fine_mat() -> Material:
	return _fine_material_by_name(FINE_MATERIALS[_fine_mat_index])


func _fine_material_by_name(name: String) -> Material:
	match name:
		"brick":
			return _kit.mat_brick()
		"corrugated":
			return _kit.mat_corrugated()
		"wood":
			return _kit.mat_wood()
		_:
			return _kit.mat_simple(Color(0.52, 0.5, 0.46), "concrete")


func _place_fine() -> void:
	var p := _mouse_fine()
	var half_x := float(_cols) * CELL * 0.5
	var half_z := float(_rows) * CELL * 0.5
	if absf(p.x) > half_x or absf(p.z) > half_z:
		_set_status("超出地图边界")
		return
	var container := Node3D.new()
	container.position = p
	_fine_root.add_child(container)
	var entry := {"x": p.x, "z": p.z, "rot": _rot, "node": container}
	if _fine_kind == "wall":
		var h: float = FINE_HEIGHTS[_fine_height_index]
		var mode := "solid"
		if _fine_door:
			mode = "door"
		elif _fine_window:
			mode = "window"
		_kit.wall_run(container, Vector3.ZERO, _fine_len, h, _rot % 2 == 0,
			_fine_mat(), mode, minf(1.8, _fine_len * 0.5))
		entry["kind"] = "wall"
		entry["len"] = _fine_len
		entry["h"] = h
		entry["mat"] = FINE_MATERIALS[_fine_mat_index]
		entry["door"] = _fine_door
		entry["window"] = _fine_window
	else:
		var id := _fine_prop_ids[_fine_prop_index] if not _fine_prop_ids.is_empty() else ""
		_kit.build(container, id, Vector3.ZERO, float(_rot) * PI * 0.5)
		entry["kind"] = "prop"
		entry["id"] = id
	_fine_items.append(entry)
	_set_status("已放置精细%s @ (%.1f, %.1f)" % [
		"墙段" if _fine_kind == "wall" else "物件", p.x, p.z])


func _remove_fine() -> void:
	if _fine_items.is_empty():
		return
	var p := _mouse_fine()
	var best := -1
	var best_d := 1.6
	for i in _fine_items.size():
		var it: Dictionary = _fine_items[i]
		var reach := best_d
		if String(it.get("kind", "")) == "wall":
			reach = maxf(reach, float(it.get("len", 1.0)) * 0.5 + 0.4)
		var d := Vector2(float(it.x) - p.x, float(it.z) - p.z).length()
		if d < reach:
			best_d = d
			best = i
	if best >= 0:
		_fine_items[best].node.queue_free()
		_fine_items.remove_at(best)
		_set_status("已删除精细物件")


func _load_fine(entries: Array) -> void:
	for it in _fine_items:
		it.node.queue_free()
	_fine_items.clear()
	for e in entries:
		var x := float(e.get("x", 0.0))
		var z := float(e.get("z", 0.0))
		var rot := int(e.get("rot", 0))
		var container := Node3D.new()
		container.position = Vector3(x, 0.0, z)
		_fine_root.add_child(container)
		var entry := {"x": x, "z": z, "rot": rot, "node": container}
		if String(e.get("kind", "wall")) == "wall":
			var length := float(e.get("len", 2.0))
			var h := float(e.get("h", 3.5))
			var mat_name := String(e.get("mat", "concrete"))
			var mode := "solid"
			if bool(e.get("door", false)):
				mode = "door"
			elif bool(e.get("window", false)):
				mode = "window"
			_kit.wall_run(container, Vector3.ZERO, length, h, rot % 2 == 0,
				_fine_material_by_name(mat_name), mode, minf(1.8, length * 0.5))
			entry["kind"] = "wall"
			entry["len"] = length
			entry["h"] = h
			entry["mat"] = mat_name
			entry["door"] = bool(e.get("door", false))
			entry["window"] = bool(e.get("window", false))
		else:
			var id := String(e.get("id", ""))
			_kit.build(container, id, Vector3.ZERO, float(rot) * PI * 0.5)
			entry["kind"] = "prop"
			entry["id"] = id
		_fine_items.append(entry)


# ---------------------------------------------------------------- 保存 / 加载 / 试玩

func _save() -> bool:
	var tiles: Array = []
	for key in _tiles:
		var t: Dictionary = _tiles[key]
		tiles.append({"id": t.id, "x": t.x, "y": t.y, "rot": t.rot})
	var placed_buildings: Array = []
	for b in _buildings:
		placed_buildings.append({"name": b.name, "x": b.x, "y": b.y, "rot": b.rot})
	var fine: Array = []
	for it in _fine_items:
		var e := {"kind": it.kind, "x": it.x, "z": it.z, "rot": it.rot}
		if String(it.kind) == "wall":
			e["len"] = it.len
			e["h"] = it.h
			e["mat"] = it.mat
			e["door"] = it.door
			e["window"] = it.window
		else:
			e["id"] = it.id
		fine.append(e)
	var layout := {
		"version": 1,
		"cell": CELL,
		"cols": _cols,
		"rows": _rows,
		"player_spawn": [0.0, 0.1, float(_rows) * CELL * 0.5 - 2.0],
		"tiles": tiles,
		"buildings": placed_buildings,
		"fine": fine,
	}
	var ok := MapStoreScript.save_named(layout, _map_name)
	_set_status("已保存 %s（%d 块瓦片）" % [
		MapStoreScript.path_for(_map_name), tiles.size()] if ok else "保存失败")
	return ok


func _load_from_input() -> void:
	_reload_layout()


## 两段式删除：不弹窗，避免窗口焦点/层级问题导致点了没反应。
func _confirm_delete() -> void:
	var now := Time.get_ticks_msec()
	if _delete_armed_msec >= 0 and now - _delete_armed_msec <= 3000:
		_delete_armed_msec = -1
		_delete_current()
		return
	_delete_armed_msec = now
	_set_status("再点一次「删除」确认删除 %s（3 秒内）" % _map_name)


func _delete_current() -> void:
	if MapStoreScript.delete_named(_map_name):
		for t in _tiles.values():
			t.node.queue_free()
		_tiles.clear()
		for b in _buildings:
			b.node.queue_free()
		_buildings.clear()
		for it in _fine_items:
			it.node.queue_free()
		_fine_items.clear()
		_set_status("已删除地图 %s" % _map_name)
	else:
		_set_status("没有可删除的地图 %s" % _map_name)


func _reload_layout() -> void:
	var data := MapStoreScript.load_named(_map_name)
	if data.is_empty():
		_set_status("没有已保存的地图 %s，从空地开始" % _map_name)
		return
	_cols = clampi(int(data.get("cols", COLUMNS)), 4, 64)
	_rows = clampi(int(data.get("rows", ROWS)), 4, 64)
	for t in _tiles.values():
		t.node.queue_free()
	_tiles.clear()
	_focus = Vector3.ZERO
	_rebuild_grid()
	var tiles: Array = data.get("tiles", [])
	for entry in tiles:
		var id := String(entry.get("id", ""))
		if not TileDefsScript.has_tile(id):
			continue
		var gx := int(entry.get("x", 0))
		var gz := int(entry.get("y", 0))
		var rot := int(entry.get("rot", 0))
		var key := "%d,%d" % [gx, gz]
		var fp := _footprint(id, rot)
		var node = _kit.build(_root, id, _cell_world_span(gx, gz, fp), float(rot) * PI * 0.5)
		_tiles[key] = {"id": id, "x": gx, "y": gz, "rot": rot, "node": node}
	_load_buildings(data.get("buildings", []))
	_load_fine(data.get("fine", []))
	_update_camera()
	_set_status("已加载 %d 块瓦片 / %d 栋建筑 / %d 个精细物件" % [
		_tiles.size(), _buildings.size(), _fine_items.size()])


func _play() -> void:
	if not _save():
		return
	GameState.map_id = "custom"
	GameState.custom_map_name = _map_name
	GameState.custom_map_path = MapStoreScript.path_for(_map_name)
	GameState.training_range = false
	get_tree().change_scene_to_file("res://scenes/main.tscn")


func _set_status(text: String) -> void:
	if _status != null:
		_status.text = text

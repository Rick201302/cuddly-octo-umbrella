extends Node3D

## 地图编辑器（MAP_EDITOR.bat）：2.5 米基础网格上拼废土城市，保存为 user://maps/custom.json，F5 直接试玩。
## 操作：左键放置 / 右键删除 / Q E 旋转 / 滚轮换件 / WASD 平移 / Shift+滚轮缩放 /
##       Ctrl+S 保存 / Ctrl+L 加载 / 1-5 切分类 / F5 试用 / Esc 回大厅。
## 这是开发工具场景，不参与正式导出。

const TileDefsScript := preload("res://scripts/game/tile_defs.gd")
const TileKitScript := preload("res://scripts/game/tile_kit.gd")
const MapStoreScript := preload("res://scripts/game/map_store.gd")
const BuildingKitScript := preload("res://scripts/game/building_kit.gd")
const MapPlanScript := preload("res://scripts/game/map_plan.gd")

const COLUMNS := 16
const ROWS := 16
## 既有瓦片的原生尺寸，只用于普通瓦片的等比适配。
const CELL := 4.0
const NEW_CELL := 2.5
## 精细物件模式：位置按 0.5 米吸附，不受基础格限制。
const FINE_GRID := 0.5
const FINE_HEIGHTS := [0.5, 1.2, 2.2, 3.5]
const FINE_MATERIALS := ["concrete", "brick", "corrugated", "wood"]

var _cols := COLUMNS
var _rows := ROWS
## 原点锚定：地图 (0,0) 格左上角的世界坐标。改尺寸时只动它和 cols/rows，
## 已摆好的东西在世界里的位置一律不变（公式与 MapPlan 完全一致）。
var _origin := Vector3(-COLUMNS * NEW_CELL * 0.5, 0.0, -ROWS * NEW_CELL * 0.5)
var _cell := NEW_CELL
## 固定结构：{uid, id/building/scene, x, y, w, d, rot, node}，不会被缩图删掉。
var _fixed: Array = []
## 可扩展规则：ground / road / perimeter / lot。
var _rules: Array = []
var _expand_dir := Vector2i(1, 1)
## 固定结构放置模式（G 键或面板按钮切换）。
var _fixed_mode := false
var _ground_options := ["ground_asphalt", "ground_concrete", "ground_dirt"]
var _ground_index := 0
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
## 自检脚本嵌入编辑器时置 true，避免 _ready 里的 headless 自动退出把测试一起退掉。
var skip_headless_quit := false
var _player_spawn := Vector3(0.0, 0.1, 18.0)
var _spawn_mode := false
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
var _fixed_button: Button
var _ground_button: Button
var _perimeter_button: Button
var _road_button: Button
var _spawn_button: Button
var _cell_option: OptionButton
var _cols_input: SpinBox
var _rows_input: SpinBox
var _dir_x: OptionButton
var _dir_z: OptionButton
var _preview_label: Label
var _apply_button: Button
var _pending_preview: Dictionary = {}


func _ready() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_setup_environment()
	_setup_world()
	_setup_camera()
	_build_ui()
	_reload_layout()
	if DisplayServer.get_name() == "headless" and not skip_headless_quit:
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
		var b := _bounds()
		_focus.x = clampf(_focus.x, b.position.x, b.end.x)
		_focus.z = clampf(_focus.z, b.position.y, b.end.y)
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
			KEY_G:
				_toggle_fixed_mode()
			KEY_B:
				_toggle_spawn_mode()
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
	var half_x := float(_cols) * _cell * 0.5
	var half_z := float(_rows) * _cell * 0.5
	var mid := _origin + Vector3(half_x, 0.0, half_z)
	if _base != null:
		(_base.mesh as BoxMesh).size = Vector3(half_x * 2.0, 0.2, half_z * 2.0)
		_base.position = Vector3(mid.x, -0.13, mid.z)

	var lines := ImmediateMesh.new()
	lines.surface_begin(Mesh.PRIMITIVE_LINES)
	for i in _cols + 1:
		var x := _origin.x + float(i) * _cell
		lines.surface_add_vertex(Vector3(x, 0.03, _origin.z))
		lines.surface_add_vertex(Vector3(x, 0.03, _origin.z + half_z * 2.0))
	for i in _rows + 1:
		var z := _origin.z + float(i) * _cell
		lines.surface_add_vertex(Vector3(_origin.x, 0.03, z))
		lines.surface_add_vertex(Vector3(_origin.x + half_x * 2.0, 0.03, z))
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
		hm.size = Vector3(_cell * 0.96, 0.04, _cell * 0.96)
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

	# ---- 尺寸编辑：先预览，确认后才应用 ----
	var size_row := HBoxContainer.new()
	size_row.add_theme_constant_override("separation", 6)
	top_box.add_child(size_row)
	var size_label := Label.new()
	size_label.text = "尺寸(格)："
	size_label.add_theme_font_size_override("font_size", 14)
	size_row.add_child(size_label)
	_cols_input = SpinBox.new()
	_cols_input.min_value = 4
	_cols_input.max_value = 64
	_cols_input.step = 1
	_cols_input.value = _cols
	_cols_input.custom_minimum_size = Vector2(76, 28)
	_cols_input.tooltip_text = "宽度（格）"
	size_row.add_child(_cols_input)
	_rows_input = SpinBox.new()
	_rows_input.min_value = 4
	_rows_input.max_value = 64
	_rows_input.step = 1
	_rows_input.value = _rows
	_rows_input.custom_minimum_size = Vector2(76, 28)
	_rows_input.tooltip_text = "长度（格）"
	size_row.add_child(_rows_input)
	_dir_x = OptionButton.new()
	_dir_x.add_item("向东")
	_dir_x.add_item("向西")
	_dir_x.custom_minimum_size = Vector2(76, 28)
	size_row.add_child(_dir_x)
	_dir_z = OptionButton.new()
	_dir_z.add_item("向南")
	_dir_z.add_item("向北")
	_dir_z.custom_minimum_size = Vector2(76, 28)
	size_row.add_child(_dir_z)
	var preview_button := Button.new()
	preview_button.text = "预览"
	preview_button.custom_minimum_size = Vector2(64, 28)
	preview_button.pressed.connect(_preview_resize)
	size_row.add_child(preview_button)
	_apply_button = Button.new()
	_apply_button.text = "应用"
	_apply_button.custom_minimum_size = Vector2(64, 28)
	_apply_button.disabled = true
	_apply_button.pressed.connect(_apply_resize)
	size_row.add_child(_apply_button)
	_cell_option = OptionButton.new()
	_cell_option.add_item("网格 2.5m")
	_cell_option.add_item("网格 4.0m")
	_cell_option.custom_minimum_size = Vector2(104, 28)
	_cell_option.item_selected.connect(_on_cell_selected)
	size_row.add_child(_cell_option)
	_spawn_button = Button.new()
	_spawn_button.text = "设出生点"
	_spawn_button.custom_minimum_size = Vector2(92, 28)
	_spawn_button.pressed.connect(_toggle_spawn_mode)
	size_row.add_child(_spawn_button)

	# ---- 固定结构与可扩展规则 ----
	var rule_row := HBoxContainer.new()
	rule_row.add_theme_constant_override("separation", 6)
	top_box.add_child(rule_row)
	_fixed_button = Button.new()
	_fixed_button.custom_minimum_size = Vector2(120, 28)
	_fixed_button.tooltip_text = "开启后放置的瓦片/建筑是固定结构：有唯一 ID，改尺寸不位移不缩放，缩图越界会被拒绝"
	_fixed_button.pressed.connect(_toggle_fixed_mode)
	rule_row.add_child(_fixed_button)
	_ground_button = Button.new()
	_ground_button.custom_minimum_size = Vector2(120, 28)
	_ground_button.tooltip_text = "基础地面材质：扩展出来的新区域自动铺这种地面"
	_ground_button.pressed.connect(_cycle_ground)
	rule_row.add_child(_ground_button)
	_perimeter_button = Button.new()
	_perimeter_button.custom_minimum_size = Vector2(120, 28)
	_perimeter_button.tooltip_text = "沿地图边界一圈围墙，随尺寸自动延长"
	_perimeter_button.pressed.connect(_toggle_perimeter)
	rule_row.add_child(_perimeter_button)
	_road_button = Button.new()
	_road_button.custom_minimum_size = Vector2(120, 28)
	_road_button.tooltip_text = "一条横贯地图的主路，随宽度自动延长"
	_road_button.pressed.connect(_toggle_road)
	rule_row.add_child(_road_button)

	_preview_label = Label.new()
	_preview_label.add_theme_font_size_override("font_size", 13)
	_preview_label.add_theme_color_override("font_color", Color(0.86, 0.88, 0.8))
	_preview_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_preview_label.visible = false
	top_box.add_child(_preview_label)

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
	_sync_rule_buttons()


# ---------------------------------------------------------------- 尺寸 / 固定结构 / 规则

func _toggle_fixed_mode() -> void:
	_fixed_mode = not _fixed_mode
	_sync_rule_buttons()
	_set_status("固定结构模式：放置即钉死，改尺寸不动它" if _fixed_mode else "普通瓦片模式")


func _cycle_ground() -> void:
	_ground_index = (_ground_index + 1) % _ground_options.size()
	for i in range(_rules.size() - 1, -1, -1):
		if String(_rules[i].get("type", "")) == "ground":
			_rules.remove_at(i)
	_rules.append({"type": "ground", "id": _ground_options[_ground_index]})
	_sync_rule_buttons()
	_set_status("基础地面：%s（新增区域自动铺）" % TileDefsScript.label(_ground_options[_ground_index]))


func _has_rule(kind: String) -> bool:
	for r in _rules:
		if String(r.get("type", "")) == kind:
			return true
	return false


func _toggle_perimeter() -> void:
	if _has_rule("perimeter"):
		for i in range(_rules.size() - 1, -1, -1):
			if String(_rules[i].get("type", "")) == "perimeter":
				_rules.remove_at(i)
	else:
		_rules.append({"type": "perimeter", "id": "wall_concrete", "gate": true})
	_sync_rule_buttons()


func _toggle_road() -> void:
	if _has_rule("road"):
		for i in range(_rules.size() - 1, -1, -1):
			if String(_rules[i].get("type", "")) == "road":
				_rules.remove_at(i)
	else:
		_rules.append({"type": "road", "id": "ground_concrete", "axis": "x", "at": -1, "span": 2})
	_sync_rule_buttons()


func _sync_rule_buttons() -> void:
	if _fixed_button != null:
		_fixed_button.text = "固定：开（G）" if _fixed_mode else "固定：关（G）"
	if _ground_button != null:
		_ground_button.text = "地面：%s" % TileDefsScript.label(_ground_options[_ground_index])
	if _perimeter_button != null:
		_perimeter_button.text = "围墙：开" if _has_rule("perimeter") else "围墙：关"
	if _road_button != null:
		_road_button.text = "主路：开" if _has_rule("road") else "主路：关"


func _sync_resize_inputs() -> void:
	if _cols_input != null:
		_cols_input.value = _cols
		_rows_input.value = _rows
		_dir_x.selected = 0 if _expand_dir.x > 0 else 1
		_dir_z.selected = 0 if _expand_dir.y > 0 else 1
	if _cell_option != null:
		_cell_option.selected = 0 if is_equal_approx(_cell, NEW_CELL) else 1
	if _spawn_button != null:
		_spawn_button.text = "点地面放置" if _spawn_mode else "设出生点"


## 预览：只算不改。列出新增/删除格数、受影响的建筑物品、冲突与错误。
func _preview_resize() -> void:
	_pending_preview = MapPlanScript.preview_resize(_current_layout(),
		int(_cols_input.value), int(_rows_input.value),
		Vector2i(1 if _dir_x.selected == 0 else -1, 1 if _dir_z.selected == 0 else -1))
	_update_preview_panel()


func _update_preview_panel() -> void:
	if _preview_label == null:
		return
	if _pending_preview.is_empty():
		_preview_label.visible = false
		if _apply_button != null:
			_apply_button.disabled = true
		return
	var p := _pending_preview
	var lines: Array[String] = []
	lines.append("新尺寸 %d×%d 格（%.0f×%.0f 米，原 %.0f×%.0f）｜ 新增 %d 格 ｜ 删除 %d 格" % [
		int(p.cols), int(p.rows), (p.new_size as Vector2).x, (p.new_size as Vector2).y,
		(p.old_size as Vector2).x, (p.old_size as Vector2).y, int(p.added), int(p.removed)])
	lines.append("裁掉瓦片 %d 块 ｜ 裁掉物品 %d 个 ｜ 固定结构 %d 个 ｜ 受影响建筑 %d 栋" % [
		(p.removed_tiles as Array).size(), (p.removed_fine as Array).size(),
		(p.affected_fixed as Array).size(), (p.affected_buildings as Array).size()])
	if not (p.removed_tiles as Array).is_empty():
		lines.append("将删除：" + "；".join(p.removed_tiles))
	if not (p.removed_fine as Array).is_empty():
		lines.append("将删除物品：" + "；".join(p.removed_fine))
	for w in p.warnings:
		lines.append(String(w))
	for c in p.conflicts:
		lines.append("冲突：" + String(c))
	for e in p.errors:
		lines.append("错误：" + String(e))
	if bool(p.ok):
		lines.append("无冲突，点「应用」确认（固定结构位置与尺寸不变）")
	else:
		lines.append("存在问题，禁止应用")
	_preview_label.text = "
".join(lines)
	_preview_label.visible = true
	_apply_button.disabled = not bool(p.ok)


func _apply_resize() -> void:
	if _pending_preview.is_empty() or not bool(_pending_preview.get("ok", false)):
		return
	var next := MapPlanScript.apply_resize(_current_layout(), _pending_preview)
	if next.is_empty():
		_set_status("尺寸修改被拒绝")
		return
	_apply_layout_data(next)
	_set_status("已改为 %d×%d 格，固定结构未移动；Ctrl+S 保存" % [_cols, _rows])


## 网格尺寸只在空地图上切换，避免既有内容被比例适配搞乱。
func _on_cell_selected(index: int) -> void:
	var want := NEW_CELL if index == 0 else CELL
	if is_equal_approx(want, _cell):
		return
	if not _tiles.is_empty() or not _fixed.is_empty() or not _fine_items.is_empty() 			or not _buildings.is_empty():
		_set_status("只在空地图上切换网格尺寸；固定结构不会被缩放")
		_sync_resize_inputs()
		return
	_cell = want
	_origin = Vector3(-float(_cols) * _cell * 0.5, 0.0, -float(_rows) * _cell * 0.5)
	_rebuild_grid()
	_update_camera()
	_player_spawn = Vector3(_bounds().get_center().x, 0.1, _bounds().end.y - 2.0)
	_set_status("基础网格 %.1f 米" % _cell)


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


func _mouse_ground_point() -> Vector3:
	var mouse := get_viewport().get_mouse_position()
	var origin := _camera.project_ray_origin(mouse)
	var dir := _camera.project_ray_normal(mouse)
	var hit = Plane(Vector3.UP, 0.0).intersects_ray(origin, dir)
	return hit if hit != null else Vector3.INF


func _mouse_cell() -> Vector2i:
	var p := _mouse_ground_point()
	if p == Vector3.INF:
		return Vector2i(-9999, -9999)
	return Vector2i(
		int(floor((p.x - _origin.x) / _cell)),
		int(floor((p.z - _origin.z) / _cell)))


func _update_hover() -> void:
	if _hover == null:
		return
	if _fine_mode:
		var fp := _mouse_fine()
		var b := _bounds()
		if not b.has_point(Vector2(fp.x, fp.z)):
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
	var fp := _placement_footprint()
	_hover.position = _cell_world_span(cell.x, cell.y, fp) + Vector3(0, 0.06, 0)
	var mesh := _hover.mesh as BoxMesh
	mesh.size = Vector3(float(fp.x) * _cell * 0.96, 0.04, float(fp.y) * _cell * 0.96)


## 固定瓦片保持原生物理尺寸，只把它的占格数换算成当前基础网格。
func _placement_footprint() -> Vector2i:
	var native := _footprint(_selected_id, _rot)
	if not _fixed_mode or not _building_name.is_empty():
		return native
	return Vector2i(maxi(1, int(ceil(float(native.x) * CELL / _cell))),
		maxi(1, int(ceil(float(native.y) * CELL / _cell))))


func _toggle_spawn_mode() -> void:
	_spawn_mode = not _spawn_mode
	_fine_mode = false
	_sync_resize_inputs()
	_set_status("点击地图地面设置玩家出生点" if _spawn_mode else "已取消出生点设置")


func _place() -> void:
	if _spawn_mode:
		var point := _mouse_ground_point()
		if _bounds().has_point(Vector2(point.x, point.z)):
			_player_spawn = Vector3(point.x, 0.1, point.z)
			_spawn_mode = false
			_sync_resize_inputs()
			_set_status("出生点已设置 @ %.1f, %.1f（Ctrl+S 保存）" % [point.x, point.z])
		else:
			_set_status("出生点必须放在地图内")
		return
	if _fine_mode:
		_place_fine()
		return
	var cell := _mouse_cell()
	var fp := _placement_footprint()
	if cell.x < 0 or cell.y < 0 or cell.x + fp.x > _cols or cell.y + fp.y > _rows:
		_set_status("超出地图边界")
		return
	if not _building_name.is_empty():
		_place_building(cell)
		return
	if _fixed_overlaps(cell, fp):
		_set_status("这里有固定结构，先删掉它再铺普通瓦片")
		return
	if _fixed_mode:
		_place_fixed(cell, fp)
		return
	_clear_cells(cell, fp)
	var key := "%d,%d" % [cell.x, cell.y]
	var meta = _kit.build(_root, _selected_id, _cell_world_span(cell.x, cell.y, fp), float(_rot) * PI * 0.5)
	var placed = meta.get("node")
	if placed != null:
		placed.scale = Vector3.ONE * (_cell / CELL)
	_tiles[key] = {"id": _selected_id, "x": cell.x, "y": cell.y, "rot": _rot, "node": placed}
	_set_status("已放置 %s @ (%d,%d)" % [TileDefsScript.label(_selected_id), cell.x, cell.y])


## 固定结构：唯一 uid + 占格 + 固定旋转。永不缩放，缩图时越界会被预览直接拦下。
func _place_fixed(cell: Vector2i, fp: Vector2i) -> void:
	_clear_cells(cell, fp)
	var meta = _kit.build(_root, _selected_id, _cell_world_span(cell.x, cell.y, fp), float(_rot) * PI * 0.5)
	var node = meta.get("node")
	if node != null:
		node.scale = Vector3.ONE
	_fixed.append({
		"uid": _next_uid(), "id": _selected_id,
		"x": cell.x, "y": cell.y, "w": fp.x, "d": fp.y, "rot": _rot, "node": node,
	})
	_set_status("已放置固定结构 %s @ (%d,%d)，占 %d×%d 格" % [
		TileDefsScript.label(_selected_id), cell.x, cell.y, fp.x, fp.y])


func _next_uid() -> String:
	return MapPlanScript.make_uid(_current_layout())


## 固定结构（含整栋建筑）是否占住了这个矩形。
func _fixed_overlaps(cell: Vector2i, fp: Vector2i) -> bool:
	var rc := Rect2i(cell, fp)
	for f in _fixed:
		var other := Rect2i(Vector2i(int(f.x), int(f.y)), Vector2i(int(f.get("w", 1)), int(f.get("d", 1))))
		if rc.intersects(other):
			return true
	for b in _buildings:
		var other := Rect2i(Vector2i(int(b.x), int(b.y)), Vector2i(int(b.get("w", 1)), int(b.get("d", 1))))
		if rc.intersects(other):
			return true
	return false


func _remove() -> void:
	if _fine_mode:
		_remove_fine()
		return
	var cell := _mouse_cell()
	for i in _fixed.size():
		var f: Dictionary = _fixed[i]
		var rc := Rect2i(Vector2i(int(f.x), int(f.y)), Vector2i(int(f.get("w", 1)), int(f.get("d", 1))))
		if rc.has_point(cell):
			if is_instance_valid(f.get("node")):
				f.node.queue_free()
			_fixed.remove_at(i)
			_set_status("已删除固定结构 %s" % String(f.get("uid", "")))
			return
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
	var bsize: Vector2 = meta.get("building", {}).get("size", Vector2.ONE * _cell)
	var w := maxi(1, int(ceil(bsize.x / _cell)))
	var d := maxi(1, int(ceil(bsize.y / _cell)))
	if _fixed_overlaps(cell, Vector2i(w, d)):
		if is_instance_valid(meta.get("node")):
			meta.node.queue_free()
		_set_status("建筑占格与固定结构或其它建筑重叠，未放置")
		return
	if _fixed_mode:
		# 整栋建筑也能钉成固定结构：尺寸按建筑实际占地记录，不随网格缩放。
		_fixed.append({
			"uid": _next_uid(), "building": _building_name,
			"x": cell.x, "y": cell.y, "w": w, "d": d, "rot": _rot, "node": meta.get("node"),
		})
		_set_status("已放置固定建筑 %s @ (%d,%d)，占 %d×%d 格" % [_building_name, cell.x, cell.y, w, d])
		return
	_buildings.append({
		"name": _building_name, "x": cell.x, "y": cell.y, "rot": _rot,
		"w": w, "d": d, "node": meta.get("node"),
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
		var bsize: Vector2 = meta.get("building", {}).get("size", Vector2.ONE * _cell)
		_buildings.append({"name": bname, "x": gx, "y": gz, "rot": rot, "node": meta.get("node"),
			"w": maxi(1, int(ceil(bsize.x / _cell))), "d": maxi(1, int(ceil(bsize.y / _cell)))})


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
	return _origin + Vector3((float(gx) + 0.5) * _cell, 0.0, (float(gz) + 0.5) * _cell)


func _bounds() -> Rect2:
	return Rect2(_origin.x, _origin.z, float(_cols) * _cell, float(_rows) * _cell)


## 多格瓦片的锚点取占格区域中心，避免 2×1/2×2 建筑偏半格。
func _cell_world_span(gx: int, gz: int, fp: Vector2i) -> Vector3:
	return _origin + Vector3((float(gx) + float(fp.x) * 0.5) * _cell, 0.0,
		(float(gz) + float(fp.y) * 0.5) * _cell)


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
	if not _bounds().has_point(Vector2(p.x, p.z)):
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

## 把当前编辑器状态序列化成布局（保存与尺寸预览共用同一份数据）。
func _current_layout() -> Dictionary:
	var tiles: Array = []
	for key in _tiles:
		var t: Dictionary = _tiles[key]
		tiles.append({"id": t.id, "x": t.x, "y": t.y, "rot": t.rot})
	var placed_buildings: Array = []
	for b in _buildings:
		placed_buildings.append({"name": b.name, "x": b.x, "y": b.y, "rot": b.rot,
			"w": int(b.get("w", 1)), "d": int(b.get("d", 1))})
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
	var fixed: Array = []
	for f in _fixed:
		var e := {"uid": f.uid, "x": f.x, "y": f.y, "rot": f.rot,
			"w": int(f.get("w", 1)), "d": int(f.get("d", 1))}
		if String(f.get("id", "")) != "":
			e["id"] = f.id
		if String(f.get("building", "")) != "":
			e["building"] = f.building
		if String(f.get("scene", "")) != "":
			e["scene"] = f.scene
		fixed.append(e)
	# 出生点必须留在图内；旧图没存过出生点时给一个图内默认值。
	var b := _bounds()
	var spawn := _player_spawn
	if not b.has_point(Vector2(spawn.x, spawn.z)):
		spawn = Vector3(clampf(spawn.x, b.position.x + 1.0, b.end.x - 1.0), 0.1,
			clampf(spawn.z, b.position.y + 1.0, b.end.y - 1.0))
	return {
		"version": 2,
		"cell": _cell,
		"cols": _cols,
		"rows": _rows,
		"origin": [_origin.x, 0.0, _origin.z],
		"expand": {"x": _expand_dir.x, "z": _expand_dir.y},
		"player_spawn": [spawn.x, spawn.y, spawn.z],
		"tiles": tiles,
		"buildings": placed_buildings,
		"fixed": fixed,
		"rules": _rules.duplicate(true),
		"fine": fine,
	}


func _save() -> bool:
	var layout := _current_layout()
	var problems := MapPlanScript.validate(layout)
	if not problems.is_empty():
		_set_status("保存前自检未过：%s" % "；".join(problems))
		return false
	var ok := MapStoreScript.save_named(layout, _map_name)
	_set_status("已保存 %s（%d 瓦片 / %d 固定 / %d 规则）" % [
		MapStoreScript.path_for(_map_name), (layout.tiles as Array).size(),
		(layout.fixed as Array).size(), _rules.size()] if ok else "保存失败")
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
	_apply_layout_data(data)


## 把一份布局完整铺进编辑器。加载与尺寸修改共用，保证两处结果一致。
func _apply_layout_data(data: Dictionary) -> void:
	_cols = clampi(int(data.get("cols", COLUMNS)), 4, 64)
	_rows = clampi(int(data.get("rows", ROWS)), 4, 64)
	_cell = MapPlanScript.cell_of(data)
	_origin = MapPlanScript.origin_of(data)
	_expand_dir = MapPlanScript.expand_dir(data)
	_rules = (data.get("rules", []) as Array).duplicate(true)
	_player_spawn = MapPlanScript.spawn_of(data)
	_ground_index = maxi(0, _ground_options.find(MapPlanScript.ground_id(data)))

	for t in _tiles.values():
		if is_instance_valid(t.get("node")):
			t.node.queue_free()
	_tiles.clear()
	for f in _fixed:
		if is_instance_valid(f.get("node")):
			f.node.queue_free()
	_fixed.clear()
	_focus = Vector3(_bounds().get_center().x, 0.0, _bounds().get_center().y)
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
		var meta = _kit.build(_root, id, _cell_world_span(gx, gz, fp), float(rot) * PI * 0.5)
		var node = meta.get("node")
		if node != null:
			node.scale = Vector3.ONE * (_cell / CELL)
		_tiles[key] = {"id": id, "x": gx, "y": gz, "rot": rot, "node": node}
	_load_buildings(data.get("buildings", []))
	_load_fixed(data.get("fixed", []))
	_load_fine(data.get("fine", []))
	_sync_rule_buttons()
	_sync_resize_inputs()
	_update_camera()
	_pending_preview = {}
	_update_preview_panel()
	_set_status("已加载 %d 瓦片 / %d 建筑 / %d 固定 / %d 精细 ｜ %d×%d 格（%s）" % [
		_tiles.size(), _buildings.size(), _fixed.size(), _fine_items.size(),
		_cols, _rows, MapPlanScript.bounds_of(data).size])


## 固定结构加载：瓦片 / 整栋建筑 / PackedScene 三种资源，一律不缩放。
func _load_fixed(entries: Array) -> void:
	for entry in entries:
		var gx := int(entry.get("x", 0))
		var gz := int(entry.get("y", 0))
		var rot := int(entry.get("rot", 0))
		var fp := MapPlanScript.footprint_of(entry)
		var f := {
			"uid": MapPlanScript.fixed_uid(entry), "x": gx, "y": gz, "rot": rot,
			"w": fp.x, "d": fp.y, "node": null,
		}
		var scene_path := String(entry.get("scene", ""))
		var building_name := String(entry.get("building", ""))
		var id := String(entry.get("id", ""))
		if scene_path != "" and ResourceLoader.exists(scene_path):
			var packed = load(scene_path)
			if packed is PackedScene:
				var node = (packed as PackedScene).instantiate()
				node.position = _cell_world_span(gx, gz, fp)
				node.rotation.y = float(rot) * PI * 0.5
				_root.add_child(node)
				f["scene"] = scene_path
				f["node"] = node
		elif building_name != "":
			var blayout := BuildingKitScript.load_building(building_name)
			if blayout.is_empty():
				continue
			var meta = _building_kit.build(_root, blayout, _cell_world(gx, gz), float(rot) * PI * 0.5)
			f["building"] = building_name
			f["node"] = meta.get("node")
		elif id != "" and TileDefsScript.has_tile(id):
			var meta = _kit.build(_root, id, _cell_world_span(gx, gz, fp), float(rot) * PI * 0.5)
			f["id"] = id
			f["node"] = meta.get("node")
		else:
			continue
		if f["node"] != null:
			f["node"].scale = Vector3.ONE
		_fixed.append(f)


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

extends Node3D

## 建筑工坊：0.5 米网格拼装墙段/楼板/楼梯/屋顶/立柱，保存为 user://buildings/<名称>.json。
## 操作：1-5 选构件 / 左键放置 / 右键删除 / Q E 旋转 / R 高度档 / [ ] 长度宽度 /
##       D 门洞 / W 窗洞 / M 材质 / PageUp PageDown 放置高度 / Ctrl+S 保存 / Ctrl+L 加载 /
##       Ctrl+D 删除建筑 / F5 回地图编辑器 / Esc 回大厅。
## 这是开发工具场景，不参与正式导出。

const BuildingKitScript := preload("res://scripts/game/building_kit.gd")
const TileKitScript := preload("res://scripts/game/tile_kit.gd")
const TileDefsScript := preload("res://scripts/game/tile_defs.gd")

const GRID := 0.5
const HALF := 8.0
const KINDS := ["wall", "floor", "stair", "roof", "pillar", "prop"]
const KIND_LABELS := {
	"wall": "墙段", "floor": "楼板", "stair": "楼梯", "roof": "屋顶",
	"pillar": "立柱", "prop": "室内物件",
}

var _kind := "wall"
var _rot := 0
var _height_index := 3
var _mat_index := 0
var _wall_len := 4.0
var _slab_w := 4.0
var _slab_d := 4.0
var _stair_w := 1.2
var _stair_h := 3.2
var _place_y := 0.0
var _door := false
var _window := false
var _prop_ids: Array[String] = []
var _prop_index := 0

var _parts: Array = []
var _building_name := "building"
## 两段式删除：第一次点只提醒，3 秒内再点才真正删除。
var _delete_armed_msec := -1
var _kit
var _building_kit
var _root: Node3D
var _camera: Camera3D
var _hover: MeshInstance3D
var _grid: MeshInstance3D
var _status: Label
var _param_label: Label
var _focus := Vector3.ZERO
var _zoom := 1.0


func _ready() -> void:
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_prop_ids = TileDefsScript.in_category("interior")
	_prop_ids.append_array(TileDefsScript.in_category("street"))
	_setup_environment()
	_setup_world()
	_setup_camera()
	_build_ui()
	_reload_building()
	if DisplayServer.get_name() == "headless":
		await get_tree().process_frame
		print("BUILDING_EDITOR: parts=%d kinds=%d mats=%d" % [
			_parts.size(), KINDS.size(), BuildingKitScript.MATERIALS.size()])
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
		_focus += move.normalized() * 14.0 * _zoom * delta
		_focus.x = clampf(_focus.x, -HALF, HALF)
		_focus.z = clampf(_focus.z, -HALF, HALF)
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
					_zoom = clampf(_zoom - 0.1, 0.45, 2.2)
					_update_camera()
			MOUSE_BUTTON_WHEEL_DOWN:
				if event.shift_pressed:
					_zoom = clampf(_zoom + 0.1, 0.45, 2.2)
					_update_camera()
		return
	if event is InputEventKey and event.pressed and not event.echo:
		match event.keycode:
			KEY_1:
				_set_kind("wall")
			KEY_2:
				_set_kind("floor")
			KEY_3:
				_set_kind("stair")
			KEY_4:
				_set_kind("roof")
			KEY_5:
				_set_kind("pillar")
			KEY_6:
				_set_kind("prop")
			KEY_Q:
				_rot = (_rot + 3) % 4
				_update_labels()
			KEY_E:
				_rot = (_rot + 1) % 4
				_update_labels()
			KEY_R:
				_height_index = (_height_index + 1) % BuildingKitScript.WALL_HEIGHTS.size()
				_update_labels()
			KEY_BRACKETLEFT:
				_adjust_size(-0.5)
			KEY_BRACKETRIGHT:
				_adjust_size(0.5)
			KEY_D when event.ctrl_pressed:
				_confirm_delete()
			KEY_D:
				_door = not _door
				_window = false
				_update_labels()
			KEY_W:
				_window = not _window
				_door = false
				_update_labels()
			KEY_M:
				_mat_index = (_mat_index + 1) % BuildingKitScript.MATERIALS.size()
				_update_labels()
			KEY_PAGEUP:
				_place_y = clampf(_place_y + 0.5, 0.0, 12.0)
				_update_labels()
			KEY_PAGEDOWN:
				_place_y = clampf(_place_y - 0.5, 0.0, 12.0)
				_update_labels()
			KEY_S when event.ctrl_pressed:
				_save()
			KEY_L when event.ctrl_pressed:
				_reload_building()
			KEY_F5:
				get_tree().change_scene_to_file("res://dev/map_editor.tscn")
			KEY_ESCAPE:
				get_tree().change_scene_to_file("res://scenes/lobby.tscn")


# ---------------------------------------------------------------- 场景

func _setup_environment() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.18, 0.22, 0.28)
	sky_mat.sky_horizon_color = Color(0.56, 0.54, 0.48)
	sky_mat.ground_bottom_color = Color(0.05, 0.05, 0.05)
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
	_kit = TileKitScript.new()
	_building_kit = BuildingKitScript.new()
	_root = Node3D.new()
	_root.name = "Parts"
	add_child(_root)

	var base_mat := StandardMaterial3D.new()
	base_mat.albedo_color = Color(0.16, 0.16, 0.17)
	base_mat.roughness = 1.0
	var base := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(HALF * 2.0, 0.2, HALF * 2.0)
	base.mesh = bm
	base.material_override = base_mat
	base.position = Vector3(0, -0.13, 0)
	base.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(base)

	var lines := ImmediateMesh.new()
	lines.surface_begin(Mesh.PRIMITIVE_LINES)
	var steps := int(HALF * 2.0 / GRID)
	for i in steps + 1:
		var v := -HALF + float(i) * GRID
		lines.surface_add_vertex(Vector3(v, 0.03, -HALF))
		lines.surface_add_vertex(Vector3(v, 0.03, HALF))
		lines.surface_add_vertex(Vector3(-HALF, 0.03, v))
		lines.surface_add_vertex(Vector3(HALF, 0.03, v))
	lines.surface_end()
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.42, 0.5, 0.42, 0.35)
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_grid = MeshInstance3D.new()
	_grid.mesh = lines
	_grid.material_override = mat
	_grid.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_grid)

	_hover = MeshInstance3D.new()
	var hm := BoxMesh.new()
	hm.size = Vector3(GRID * 0.96, 0.04, GRID * 0.96)
	_hover.mesh = hm
	var hmat := StandardMaterial3D.new()
	hmat.albedo_color = Color(0.9, 0.75, 0.25, 0.35)
	hmat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	hmat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_hover.material_override = hmat
	_hover.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(_hover)


func _setup_camera() -> void:
	_camera = Camera3D.new()
	_camera.fov = 55.0
	_camera.far = 300.0
	add_child(_camera)
	_update_camera()


func _update_camera() -> void:
	_camera.position = _focus + Vector3(0, 14.0 * _zoom, 10.0 * _zoom)
	_camera.look_at(_focus, Vector3.UP)


func _build_ui() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	var top := PanelContainer.new()
	top.set_anchors_and_offsets_preset(Control.PRESET_TOP_WIDE)
	top.custom_minimum_size = Vector2(0, 84)
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.03, 0.04, 0.05, 0.88)
	top.add_theme_stylebox_override("panel", style)
	layer.add_child(top)
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 4)
	top.add_child(box)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)
	box.add_child(row)
	for i in KINDS.size():
		var kind: String = KINDS[i]
		var b := Button.new()
		b.text = "%d %s" % [i + 1, KIND_LABELS[kind]]
		b.custom_minimum_size = Vector2(84, 30)
		b.pressed.connect(_set_kind.bind(kind))
		row.add_child(b)
	_param_label = Label.new()
	_param_label.add_theme_font_size_override("font_size", 14)
	_param_label.add_theme_color_override("font_color", Color(0.95, 0.9, 0.7))
	row.add_child(_param_label)

	var name_row := HBoxContainer.new()
	name_row.add_theme_constant_override("separation", 6)
	box.add_child(name_row)
	var nl := Label.new()
	nl.text = "建筑名："
	nl.add_theme_font_size_override("font_size", 14)
	name_row.add_child(nl)
	var edit := LineEdit.new()
	edit.text = _building_name
	edit.custom_minimum_size = Vector2(180, 28)
	edit.text_changed.connect(func(text: String) -> void:
		_building_name = BuildingKitScript.sanitize_name(text))
	name_row.add_child(edit)
	for spec: Array in [["保存", _save], ["加载", _reload_building], ["删除", _confirm_delete]]:
		var b := Button.new()
		b.text = String(spec[0])
		b.custom_minimum_size = Vector2(64, 28)
		b.pressed.connect(spec[1])
		name_row.add_child(b)

	var bottom := PanelContainer.new()
	bottom.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	bottom.custom_minimum_size = Vector2(0, 34)
	var bstyle := StyleBoxFlat.new()
	bstyle.bg_color = Color(0.03, 0.04, 0.05, 0.88)
	bottom.add_theme_stylebox_override("panel", bstyle)
	layer.add_child(bottom)
	_status = Label.new()
	_status.text = "左键放 / 右键删 / Q E 旋转 / R 高度 / [ ] 尺寸或换物件 / D 门 / W 窗 / M 材质 / PageUp PageDown 层高 / Ctrl+S 保存"
	_status.add_theme_font_size_override("font_size", 14)
	_status.add_theme_color_override("font_color", Color(0.78, 0.8, 0.74))
	bottom.add_child(_status)
	_update_labels()


# ---------------------------------------------------------------- 操作

func _set_kind(kind: String) -> void:
	_kind = kind
	_update_labels()


func _adjust_size(delta: float) -> void:
	match _kind:
		"wall":
			_wall_len = clampf(_wall_len + delta, 0.5, 12.0)
		"floor", "roof":
			_slab_w = clampf(_slab_w + delta, 0.5, 12.0)
			_slab_d = clampf(_slab_d + delta, 0.5, 12.0)
		"stair":
			_stair_w = clampf(_stair_w + delta, 0.5, 4.0)
		"prop":
			if not _prop_ids.is_empty():
				var step := 1 if delta > 0.0 else -1
				_prop_index = (_prop_index + step + _prop_ids.size()) % _prop_ids.size()
	_update_labels()


func _update_labels() -> void:
	if _param_label == null:
		return
	var h: float = BuildingKitScript.WALL_HEIGHTS[_height_index]
	match _kind:
		"wall":
			_param_label.text = "%s 长 %.1f 高 %.1f %s%s%s Y=%.1f" % [
				_material_label(), _wall_len, h,
				"门" if _door else "", "窗" if _window else "",
				" 旋转%d°" % (_rot * 90), _place_y]
		"floor", "roof":
			_param_label.text = "%s %.1f×%.1f %s Y=%.1f" % [
				KIND_LABELS[_kind], _slab_w, _slab_d, _material_label(), _place_y]
		"stair":
			_param_label.text = "楼梯 宽 %.1f 高 %.1f %s Y=%.1f" % [
				_stair_w, _stair_h, " 旋转%d°" % (_rot * 90), _place_y]
		"pillar":
			_param_label.text = "%s 高 %.1f %s Y=%.1f" % [
				_material_label(), h, "", _place_y]
		"prop":
			var prop_id := _prop_ids[_prop_index] if not _prop_ids.is_empty() else ""
			_param_label.text = "物件：%s ｜ [ ] 切换 ｜ Y=%.1f" % [
				TileDefsScript.label(prop_id), _place_y]


func _material_label() -> String:
	return String(BuildingKitScript.MATERIALS[_mat_index])


func _snap(v: float) -> float:
	return roundf(v / GRID) * GRID


func _mouse_point() -> Vector3:
	var mouse := get_viewport().get_mouse_position()
	var origin := _camera.project_ray_origin(mouse)
	var dir := _camera.project_ray_normal(mouse)
	var hit = Plane(Vector3.UP, 0.0).intersects_ray(origin, dir)
	if hit == null:
		return Vector3(9999, 0, 9999)
	var p: Vector3 = hit
	return Vector3(_snap(p.x), 0.0, _snap(p.z))


func _update_hover() -> void:
	if _hover == null:
		return
	var p := _mouse_point()
	if absf(p.x) > HALF or absf(p.z) > HALF:
		_hover.visible = false
		return
	_hover.visible = true
	_hover.position = Vector3(p.x, 0.05, p.z)
	var mesh := _hover.mesh as BoxMesh
	var size := Vector3(GRID * 0.96, 0.04, GRID * 0.96)
	match _kind:
		"wall":
			var along_x := _rot % 2 == 0
			size = Vector3(_wall_len if along_x else GRID, 0.04, GRID if along_x else _wall_len)
		"floor", "roof":
			size = Vector3(_slab_w, 0.04, _slab_d)
		"stair":
			size = Vector3(_stair_w, 0.04, GRID)
		"prop":
			size = Vector3(GRID * 0.96, 0.04, GRID * 0.96)
	mesh.size = size


func _current_part() -> Dictionary:
	var p := _mouse_point()
	var h: float = BuildingKitScript.WALL_HEIGHTS[_height_index]
	match _kind:
		"wall":
			return {
				"kind": "wall", "x": p.x, "y": _place_y, "z": p.z,
				"len": _wall_len, "h": h, "rot": _rot,
				"mat": _material_label(), "door": _door, "window": _window,
			}
		"floor", "roof":
			return {
				"kind": _kind, "x": p.x, "y": _place_y, "z": p.z,
				"w": _slab_w, "d": _slab_d, "mat": _material_label(),
			}
		"stair":
			return {
				"kind": "stair", "x": p.x, "y": _place_y, "z": p.z,
				"w": _stair_w, "h": _stair_h, "rot": _rot,
			}
		"prop":
			var prop_id := _prop_ids[_prop_index] if not _prop_ids.is_empty() else ""
			return {
				"kind": "prop", "id": prop_id, "x": p.x, "y": _place_y,
				"z": p.z, "rot": _rot,
			}
		_:
			return {
				"kind": "pillar", "x": p.x, "y": _place_y, "z": p.z,
				"h": h, "mat": _material_label(),
			}


func _place() -> void:
	var p := _mouse_point()
	if absf(p.x) > HALF or absf(p.z) > HALF:
		_set_status("超出建筑范围")
		return
	_parts.append(_current_part())
	_rebuild()
	_set_status("已放置 %s（共 %d 件）" % [KIND_LABELS[_kind], _parts.size()])


func _remove() -> void:
	if _parts.is_empty():
		return
	var p := _mouse_point()
	var best := -1
	var best_d := 1.2
	for i in _parts.size():
		var part: Dictionary = _parts[i]
		var d := Vector2(float(part.get("x", 0)) - p.x, float(part.get("z", 0)) - p.z).length()
		if d < best_d:
			best_d = d
			best = i
	if best >= 0:
		var removed: Dictionary = _parts[best]
		_parts.remove_at(best)
		_rebuild()
		_set_status("已删除 %s" % KIND_LABELS.get(String(removed.get("kind", "wall")), "构件"))


func _rebuild() -> void:
	for child in _root.get_children():
		child.queue_free()
	_building_kit.build(_root, {"parts": _parts}, Vector3.ZERO, 0.0)


# ---------------------------------------------------------------- 存储

func _save() -> bool:
	var ok := BuildingKitScript.save_building(
		{"version": 1, "name": _building_name, "parts": _parts}, _building_name)
	_set_status("已保存 %s（%d 件）" % [
		BuildingKitScript.path_for(_building_name), _parts.size()] if ok else "保存失败")
	return ok


func _reload_building() -> void:
	var data := BuildingKitScript.load_building(_building_name)
	if data.is_empty():
		_set_status("没有已保存的建筑 %s，从空工坊开始" % _building_name)
		return
	_parts = data.get("parts", [])
	_rebuild()
	_set_status("已加载 %d 件构件" % _parts.size())


func _confirm_delete() -> void:
	var now := Time.get_ticks_msec()
	if _delete_armed_msec >= 0 and now - _delete_armed_msec <= 3000:
		_delete_armed_msec = -1
		_delete_current()
		return
	_delete_armed_msec = now
	_set_status("再点一次「删除」确认删除 %s（3 秒内）" % _building_name)


func _delete_current() -> void:
	if BuildingKitScript.delete_building(_building_name):
		_parts.clear()
		_rebuild()
		_set_status("已删除建筑 %s" % _building_name)
	else:
		_set_status("没有可删除的建筑 %s" % _building_name)


func _set_status(text: String) -> void:
	if _status != null:
		_status.text = text

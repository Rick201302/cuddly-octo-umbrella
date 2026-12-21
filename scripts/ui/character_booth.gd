extends CanvasLayer

## 训练场人物展示台：选原版/真人模型和四件护甲，改一项就立刻套到展示人偶上。
## 界面只拼 cfg 字典，模型本体全部交给 scripts/game/character_stand.gd。

signal closed

const TacticalUIScript := preload("res://scripts/ui/tactical_ui.gd")
const ItemsScript := preload("res://scripts/game/items.gd")
const PlayerVisualScript := preload("res://scripts/player/player_visual.gd")

const PANEL_W := 560.0

var _player: Node
var _stand: Node3D
var _is_open := false
var _root: Control
var _body_base_btn: Button
var _body_real_btn: Button
var _carrier_opt: OptionButton
var _plate_opt: OptionButton
var _helmet_opt: OptionButton
var _rig_opt: OptionButton
var _carrier_ids: Array[String] = []
var _plate_ids: Array[String] = []
var _helmet_ids: Array[String] = []
var _rig_ids: Array[String] = []
var _cfg: Dictionary = {}
var _player_was_process := true
var _player_was_physics := true


func _ready() -> void:
	layer = 90
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_process(false)
	_ensure_built()
	visible = false


# ================================================================ 外部接口

func setup(player_ref: Node, stand_ref: Node3D) -> void:
	_player = player_ref
	_cfg = PlayerVisualScript.default_cfg()
	_ensure_built()
	bind_stand(stand_ref)


func open() -> void:
	if _is_open:
		return
	_ensure_built()
	_is_open = true
	visible = true
	_root.visible = true
	set_process(true)
	if is_instance_valid(_player):
		_player_was_process = _player.is_processing()
		_player_was_physics = _player.is_physics_processing()
		_player.set_process(false)
		_player.set_physics_process(false)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_refresh_body_buttons()


func close() -> void:
	if not _is_open:
		return
	_is_open = false
	visible = false
	if _root != null:
		_root.visible = false
	set_process(false)
	closed.emit()
	if is_instance_valid(_player):
		_player.set_process(_player_was_process)
		_player.set_physics_process(_player_was_physics)
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func is_open() -> bool:
	return _is_open


## 重开场景或换了一张图后重新挂到新的人偶上。
func bind_stand(stand_ref: Node3D) -> void:
	_stand = stand_ref
	if is_instance_valid(_stand) and _stand.has_method("current_cfg"):
		var current: Variant = _stand.call("current_cfg")
		if current is Dictionary and not (current as Dictionary).is_empty():
			_cfg = (current as Dictionary).duplicate(true)
	_refresh_from_cfg()
	_refresh_body_buttons()


func _input(event: InputEvent) -> void:
	if not _is_open:
		return
	if event.is_action_pressed("ui_cancel"):
		close()
		get_viewport().set_input_as_handled()


# ================================================================ 构建

func _ensure_built() -> void:
	if _root != null:
		return
	_root = Control.new()
	_root.name = "BoothRoot"
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_STOP
	_root.theme = TacticalUIScript.get_theme()
	add_child(_root)

	var dim := ColorRect.new()
	dim.color = Color(0.02, 0.03, 0.04, 0.42)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	_root.add_child(dim)

	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(center)

	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(PANEL_W, 0.0)
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	panel.add_theme_stylebox_override("panel",
		TacticalUIScript.make_box(TacticalUIScript.SURFACE,
			TacticalUIScript.BORDER, 0, 1, 18, 14))
	center.add_child(panel)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	panel.add_child(box)

	var title := Label.new()
	title.text = "人物展示台"
	title.add_theme_font_size_override("font_size", TacticalUIScript.FONT_LG)
	title.add_theme_color_override("font_color", TacticalUIScript.TEXT_PRIMARY)
	title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(title)
	box.add_child(TacticalUIScript.hline())

	box.add_child(_build_body_row())

	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 12)
	grid.add_theme_constant_override("v_separation", 8)
	box.add_child(grid)
	_carrier_opt = _build_option_row(grid, "防弹衣", ItemsScript.ARMOR_CARRIERS, _carrier_ids)
	_plate_opt = _build_option_row(grid, "插板", ItemsScript.PLATES, _plate_ids)
	_helmet_opt = _build_option_row(grid, "头盔", ItemsScript.HELMETS, _helmet_ids)
	_rig_opt = _build_option_row(grid, "胸挂", ItemsScript.RIGS, _rig_ids)

	box.add_child(TacticalUIScript.hline())

	var footer := HBoxContainer.new()
	footer.alignment = BoxContainer.ALIGNMENT_END
	footer.add_theme_constant_override("separation", 8)
	box.add_child(footer)

	var apply_btn := Button.new()
	apply_btn.text = "套用当前角色"
	apply_btn.custom_minimum_size = Vector2(0.0, TacticalUIScript.BTN_H)
	TacticalUIScript.style_primary_button(apply_btn)
	apply_btn.pressed.connect(apply_current_character)
	footer.add_child(apply_btn)

	var close_btn := Button.new()
	close_btn.text = "关闭"
	close_btn.custom_minimum_size = Vector2(0.0, TacticalUIScript.BTN_H)
	TacticalUIScript.style_primary_button(close_btn)
	close_btn.pressed.connect(close)
	footer.add_child(close_btn)

	_refresh_from_cfg()
	_refresh_body_buttons()


func _build_body_row() -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	var label := Label.new()
	label.text = "模型"
	label.custom_minimum_size = Vector2(64.0, 0.0)
	label.add_theme_font_size_override("font_size", TacticalUIScript.FONT_BODY)
	label.add_theme_color_override("font_color", TacticalUIScript.TEXT_MUTED)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(label)

	_body_base_btn = Button.new()
	_body_base_btn.text = "原版"
	_body_base_btn.custom_minimum_size = Vector2(96.0, TacticalUIScript.BTN_H)
	_body_base_btn.pressed.connect(_on_body_mode_pressed.bind("classic"))
	row.add_child(_body_base_btn)

	_body_real_btn = Button.new()
	_body_real_btn.text = "真人"
	_body_real_btn.custom_minimum_size = Vector2(130.0, TacticalUIScript.BTN_H)
	_body_real_btn.pressed.connect(_on_body_mode_pressed.bind("real"))
	row.add_child(_body_real_btn)
	return row


func _build_option_row(grid: GridContainer, label_text: String,
		defs: Array, ids_out: Array[String]) -> OptionButton:
	var label := Label.new()
	label.text = label_text
	label.add_theme_font_size_override("font_size", TacticalUIScript.FONT_BODY)
	label.add_theme_color_override("font_color", TacticalUIScript.TEXT_MUTED)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	grid.add_child(label)

	var opt := OptionButton.new()
	opt.custom_minimum_size = Vector2(300.0, TacticalUIScript.BTN_H)
	opt.add_theme_font_size_override("font_size", TacticalUIScript.FONT_BODY)
	ids_out.clear()
	for raw: Variant in defs:
		if not (raw is Dictionary):
			continue
		var entry := raw as Dictionary
		var id := String(entry.get("id", ""))
		if id == "":
			continue
		ids_out.append(id)
		var text := "无" if id.ends_with("_none") else String(entry.get("name", id))
		opt.add_item(text)
	opt.item_selected.connect(func(_index: int) -> void: _on_selection_changed())
	grid.add_child(opt)
	return opt


# ================================================================ 选择 → 人偶

func _on_body_mode_pressed(mode: String) -> void:
	if not is_instance_valid(_stand) or not _stand.has_method("set_body_mode"):
		return
	_stand.call("set_body_mode", mode)
	_refresh_body_buttons()


func _on_selection_changed() -> void:
	_cfg = _compose_cfg()
	if is_instance_valid(_stand) and _stand.has_method("apply_cfg"):
		_stand.call("apply_cfg", _cfg)
	_refresh_body_buttons()


func _compose_cfg() -> Dictionary:
	var cfg := _cfg.duplicate(true)
	cfg["team"] = "blue"
	cfg["faction"] = "player"
	cfg["kind"] = "player"
	cfg["body_color"] = PlayerVisualScript.PLAYER_BODY_COLOR
	cfg["gear_color"] = PlayerVisualScript.PLAYER_GEAR_COLOR
	var carrier_id := _selected_id(_carrier_opt, _carrier_ids)
	var plate_id := _selected_id(_plate_opt, _plate_ids)
	var helmet_id := _selected_id(_helmet_opt, _helmet_ids)
	var rig_id := _selected_id(_rig_opt, _rig_ids)
	# 新护甲系统字段（背心 + 材质/等级插板 + 头盔 id）优先写，旧字段同步保留给只读旧接口的地方。
	cfg["carrier_id"] = carrier_id
	cfg["armor_parts"] = ItemsScript.carrier_parts(carrier_id)
	var plate := ItemsScript.plate(plate_id)
	cfg["armor_level"] = int(plate.get("legacy_level", 0))
	var mapping: Dictionary = ItemsScript.plate_legacy_mapping(plate_id)
	if mapping.is_empty():
		cfg.erase("plate_material")
		cfg.erase("plate_level")
	else:
		cfg["plate_material"] = String(mapping.get("material", "composite"))
		cfg["plate_level"] = int(mapping.get("level", 3))
	cfg["helmet_id"] = helmet_id
	var helmet := ItemsScript.helmet_def(helmet_id)
	var helmet_parts: Array = helmet.get("parts", [])
	cfg["helmet_parts"] = helmet_parts
	cfg["helmet_level"] = int(ItemsScript.helmet_legacy_level(helmet_id)) if helmet_id != "helmet_none" else 0
	if not helmet_parts.is_empty() and int(cfg.get("helmet_level", 0)) <= 0:
		cfg["helmet_level"] = 1
	cfg["mask_id"] = String(cfg.get("mask_id", "mask_none"))
	if String(cfg.get("mask_id")) == "":
		cfg["mask_id"] = "mask_none"
	cfg["rig_id"] = rig_id
	cfg["backpack"] = "backpack_small" if rig_id == "rig_heavy" else ""
	return cfg


## 把玩家当前这套配装搬到人偶上，四个下拉跟着同步。
func apply_current_character() -> void:
	if not is_instance_valid(_player) or not _player.has_method("net_look"):
		return
	var look: Variant = _player.call("net_look")
	if not (look is Dictionary):
		return
	_cfg = (look as Dictionary).duplicate(true)
	if is_instance_valid(_stand) and _stand.has_method("apply_cfg"):
		_stand.call("apply_cfg", _cfg)
	_refresh_from_cfg()
	_refresh_body_buttons()


# ================================================================ 界面同步

func _refresh_from_cfg() -> void:
	if _carrier_opt == null:
		return
	# 先认新字段（carrier_id / plate_material / helmet_id），缺了再按旧字段反推，
	# 这样把玩家当前配装（旧版 net_look）搬过来也能正确显示。
	var carrier_id := String(_cfg.get("carrier_id", ""))
	if carrier_id == "" or not _carrier_ids.has(carrier_id):
		var armor_parts: Array = _parts_of(_cfg, "armor_parts")
		carrier_id = _carrier_for_parts(armor_parts)
	_select_id(_carrier_opt, _carrier_ids, carrier_id)
	var plate_id := ""
	var plate_material := String(_cfg.get("plate_material", ""))
	var plate_level := int(_cfg.get("plate_level", 0))
	if plate_material != "" and plate_level >= 1 and plate_level <= 4:
		plate_id = _plate_for_material_level(plate_material, plate_level)
	if plate_id == "":
		plate_id = _plate_for_level(int(_cfg.get("armor_level", 0)))
	_select_id(_plate_opt, _plate_ids, plate_id)
	var helmet_id := String(_cfg.get("helmet_id", ""))
	if helmet_id == "" or not _helmet_ids.has(helmet_id):
		var helmet_parts: Array = _parts_of(_cfg, "helmet_parts")
		helmet_id = _helmet_for_parts(helmet_parts)
	_select_id(_helmet_opt, _helmet_ids, helmet_id)
	_select_id(_rig_opt, _rig_ids, String(_cfg.get("rig_id", "")))


func _refresh_body_buttons() -> void:
	if _body_base_btn == null or _body_real_btn == null:
		return
	var mode := "real"
	if is_instance_valid(_stand):
		mode = String(_stand.get("body_mode"))
	_body_real_btn.disabled = false
	_body_real_btn.text = "真人"
	TacticalUIScript.style_choice_button(_body_base_btn, mode == "classic")
	TacticalUIScript.style_choice_button(_body_real_btn, mode == "real")


func _parts_of(cfg: Dictionary, key: String) -> Array:
	var raw: Variant = cfg.get(key, [])
	if raw is Array:
		return raw as Array
	return []


func _carrier_for_parts(parts: Array) -> String:
	for id: String in _carrier_ids:
		if _same_parts(ItemsScript.carrier_parts(id), parts):
			return id
	return "carrier_none"


func _plate_for_level(level: int) -> String:
	for id: String in _plate_ids:
		if int(ItemsScript.plate(id).get("legacy_level", 0)) == level:
			return id
	return "plate_none"


## 新版插板（材质+等级）→ 展示台现有旧插板选项：优先同材质，同材质里再找不到同等级
## 就退回该材质对应的旧插板（展示台只提供四档旧插板，不丢材质信息）。
func _plate_for_material_level(material: String, level: int) -> String:
	var same_material := ""
	for id: String in _plate_ids:
		var mapping: Dictionary = ItemsScript.plate_legacy_mapping(id)
		if mapping.is_empty():
			continue
		if String(mapping.get("material", "")) != material:
			continue
		if int(mapping.get("level", 0)) == level:
			return id
		if same_material == "":
			same_material = id
	return same_material


func _helmet_for_parts(parts: Array) -> String:
	for id: String in _helmet_ids:
		var raw: Variant = ItemsScript.helmet_def(id).get("parts", [])
		if raw is Array and _same_parts(raw as Array, parts):
			return id
	return "helmet_none"


func _same_parts(a: Array, b: Array) -> bool:
	if a.size() != b.size():
		return false
	for item: Variant in a:
		if not b.has(item):
			return false
	return true


func _selected_id(opt: OptionButton, ids: Array[String]) -> String:
	if opt == null or ids.is_empty():
		return ""
	var index := clampi(opt.selected, 0, ids.size() - 1)
	return ids[index]


func _select_id(opt: OptionButton, ids: Array[String], id: String) -> void:
	if opt == null:
		return
	var index := ids.find(id)
	opt.select(index if index >= 0 else 0)

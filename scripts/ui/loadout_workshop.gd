extends Control

## 模组 → 制作配装：在游戏里改一套配装，改完"导出"到玩家自己挑的位置。
##
## 跟部署台"保存当前配装"的区别：
##   - 保存写进游戏自己的配装列表（local），只能在游戏里读；
##   - 导出写成一个 .json 文件，能给别人、能放回 mods/loadouts 再导入，
##     也可以在电脑上随便存（点导出会弹系统的另存为对话框）。
##
## 页面改的全部是 GameState 里的真配装（枪、配件、弹药、护甲、医疗、投掷），
## 所以改完直接回部署台也能看到同一份。文件格式与模组导入认的一致：
##   {"version": 1, "presets": [entry]}

const TacticalUIScript := preload("res://scripts/ui/tactical_ui.gd")

const SLOT_KEYS := ["large1", "large2", "sidearm"]
const SLOT_LABELS := {"large1": "主武器 1", "large2": "主武器 2", "sidearm": "手枪"}
const ATTACH_SLOTS := [
	["optic", "瞄具"], ["muzzle", "枪口"], ["grip", "握把"],
	["mag", "弹匣"], ["stock", "枪托"], ["light", "手电"], ["barrel", "枪管"],
]
const EXPORT_DIR := "user://mods/loadouts"
const COLOR_BG := Color(0.02, 0.03, 0.04, 1.0)

var _on_back := Callable()
var _slots := {"large1": "", "large2": "", "sidearm": ""}
var _preset_name := "我的配装"
var _status_text := ""
var _status: Label
var _name_edit: LineEdit
var _body: VBoxContainer
var _scroll: ScrollContainer
var _file_dialog: FileDialog


func setup(on_back: Callable) -> void:
	_on_back = on_back


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	theme = TacticalUI.get_theme()
	_build_layout()
	_build_file_dialog()
	reload()


func _unhandled_input(event: InputEvent) -> void:
	if not visible:
		return
	if event.is_action_pressed("ui_cancel"):
		get_viewport().set_input_as_handled()
		_request_back()


## 每次从模组页进来都重读一遍当前配装，别拿着上一次的旧值改。
func reload() -> void:
	_load_from_state()
	_rebuild()


# ---------------------------------------------------------------- 版面

func _build_layout() -> void:
	var bg := ColorRect.new()
	bg.color = COLOR_BG
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(bg)

	var margin := MarginContainer.new()
	margin.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	margin.add_theme_constant_override("margin_left", 64)
	margin.add_theme_constant_override("margin_right", 64)
	margin.add_theme_constant_override("margin_top", 32)
	margin.add_theme_constant_override("margin_bottom", 32)
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(margin)

	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 16)
	margin.add_child(root)

	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 14)
	root.add_child(head)

	var back := Button.new()
	back.name = "WorkshopBack"
	back.text = "返回"
	back.focus_mode = Control.FOCUS_NONE
	back.custom_minimum_size = Vector2(84, 34)
	back.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	back.add_theme_font_size_override("font_size", 14)
	TacticalUI.style_choice_button(back, false)
	back.pressed.connect(_request_back)
	head.add_child(back)

	var title := Label.new()
	title.text = "制作配装"
	title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 30)
	title.add_theme_color_override("font_color", TacticalUIScript.TEXT_PRIMARY)
	head.add_child(title)

	root.add_child(TacticalUI.hline(TacticalUIScript.ACCENT))

	var body := HBoxContainer.new()
	body.add_theme_constant_override("separation", 28)
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(body)

	# ---- 左栏：配装名 + 导出 + 当前重量
	var side := VBoxContainer.new()
	side.add_theme_constant_override("separation", 10)
	side.custom_minimum_size = Vector2(320, 0)
	body.add_child(side)

	_name_edit = LineEdit.new()
	_name_edit.text = _preset_name
	_name_edit.max_length = 24
	_name_edit.custom_minimum_size = Vector2(0, 34)
	_name_edit.text_changed.connect(_on_name_changed)
	side.add_child(_name_edit)

	side.add_child(_wide_button("导出配装…", _open_export_dialog))
	side.add_child(_wide_button("重新读取当前配装", reload))

	_status = Label.new()
	_status.name = "WorkshopStatus"
	_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status.add_theme_font_size_override("font_size", 13)
	_status.add_theme_color_override("font_color", TacticalUIScript.TEXT_MUTED)
	side.add_child(_status)

	# ---- 右栏：滚动的内容
	_scroll = ScrollContainer.new()
	_scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	body.add_child(_scroll)

	_body = VBoxContainer.new()
	_body.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_body.add_theme_constant_override("separation", 10)
	_scroll.add_child(_body)


func _wide_button(text: String, on_press: Callable) -> Button:
	var button := Button.new()
	button.text = text
	button.focus_mode = Control.FOCUS_NONE
	button.custom_minimum_size = Vector2(0, 38)
	button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	button.add_theme_font_size_override("font_size", 15)
	TacticalUI.style_choice_button(button, false)
	button.pressed.connect(on_press)
	return button


func _section(text: String) -> Control:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", 16)
	label.add_theme_color_override("font_color", TacticalUIScript.ACCENT)
	label.custom_minimum_size = Vector2(0, 30)
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	return label


func _hint(text: String) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", 12)
	label.add_theme_color_override("font_color", TacticalUIScript.TEXT_DIM)
	return label


# ---------------------------------------------------------------- 选择行

## 一行下拉：左标签 + OptionButton。options 是 [{id, text}]，回调只拿 id。
func _select_row(label_text: String, options: Array, current_id: String, on_pick: Callable,
		min_width := 230.0, current_text := "") -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)

	var label := Label.new()
	label.text = label_text
	label.custom_minimum_size = Vector2(96, 26)
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.add_theme_font_size_override("font_size", 13)
	label.add_theme_color_override("font_color", TacticalUIScript.TEXT_MUTED)
	row.add_child(label)

	var picker := OptionButton.new()
	picker.focus_mode = Control.FOCUS_NONE
	picker.custom_minimum_size = Vector2(min_width, 26)
	picker.add_theme_font_size_override("font_size", 13)
	var selected := -1
	for i in options.size():
		var opt: Dictionary = options[i]
		picker.add_item(String(opt.get("text", "")))
		if String(opt.get("id", "")) == current_id:
			selected = i
	if options.is_empty():
		picker.add_item("无")
		selected = 0
	# 当前值不在可选列表里（没买断 / 不兼容）：补一条占位，别让下拉显示成别的件。
	# 占位也要写出是哪件东西，否则玩家看不出身上到底装的什么。
	if selected < 0:
		picker.add_item((current_text + "（未解锁）") if current_text != "" else "（当前不可用）")
		selected = picker.item_count - 1
	picker.select(selected)
	picker.item_selected.connect(_on_option_selected.bind(options, on_pick))
	row.add_child(picker)
	return row


## 按 id 从选项表里找显示名，只用于"当前这件没解锁"时的占位文字。
func _display_name(table: Array, id: String) -> String:
	if id == "":
		return ""
	for item: Dictionary in table:
		if String(item.get("id", "")) == id:
			return String(item.get("name", id))
	return id


func _on_option_selected(index: int, options: Array, on_pick: Callable) -> void:
	if index < 0 or index >= options.size():
		return
	var opt: Dictionary = options[index]
	on_pick.call(String(opt.get("id", "")))


## 一行数量：左标签 + 「− 值 +」。
func _count_row(label_text: String, count: int, on_delta: Callable) -> Control:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 6)

	var label := Label.new()
	label.text = label_text
	label.custom_minimum_size = Vector2(300, 26)
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.add_theme_font_size_override("font_size", 13)
	label.add_theme_color_override("font_color", TacticalUIScript.TEXT_PRIMARY)
	row.add_child(label)

	for entry in [[-1, "−"], [1, "+"]]:
		var button := Button.new()
		button.text = String(entry[1])
		button.focus_mode = Control.FOCUS_NONE
		button.custom_minimum_size = Vector2(34, 26)
		button.add_theme_font_size_override("font_size", 14)
		TacticalUI.style_choice_button(button, false)
		button.pressed.connect(on_delta.bind(int(entry[0])))
		row.add_child(button)
	return row


# ---------------------------------------------------------------- 数据同步

## 从 GameState 的三格武器列表反推槽位；槽位键优先用 deployed_slot_keys。
func _load_from_state() -> void:
	_slots = {"large1": "", "large2": "", "sidearm": ""}
	var ids: Array = GameState.deployed_weapon_ids
	var keys: Array = GameState.deployed_slot_keys
	for i in ids.size():
		var key := String(keys[i]) if i < keys.size() else String(SLOT_KEYS[mini(i, SLOT_KEYS.size() - 1)])
		if not _slots.has(key) or String(_slots[key]) != "":
			continue
		_slots[key] = String(ids[i])


## 槽位字典 → GameState.deployed_weapon_ids（跳过空槽和没买断的枪）。
## 顺手给每把枪补一份弹药配置：新换的枪没配过弹种，导出文件里就会缺字段，
## 导入方读回来会拿到默认弹而不是同一种弹。
func _apply_slots() -> void:
	GameState.deployed_weapon_ids.clear()
	GameState.deployed_slot_keys.clear()
	for raw_key in SLOT_KEYS:
		var slot_key := String(raw_key)
		var weapon_id := String(_slots.get(slot_key, ""))
		if weapon_id == "" or not GameState.weapon_available(weapon_id):
			continue
		GameState.deployed_weapon_ids.append(weapon_id)
		GameState.deployed_slot_keys.append(slot_key)
		var def := WeaponDefs.by_id(weapon_id)
		if def != null:
			GameState.resolve_slot_ammo(slot_key, def.caliber_id)


func _on_name_changed(text: String) -> void:
	_preset_name = text.strip_edges()


func _pick_weapon(slot_key: String, weapon_id: String) -> void:
	_slots[slot_key] = weapon_id
	_apply_slots()
	_rebuild()


func _pick_attachment(weapon_id: String, slot: String, attachment_id: String) -> void:
	var ok := GameState.equip_attachment(weapon_id, slot, attachment_id)
	if not ok:
		_set_status("这把枪装不了这个配件")
	_rebuild()


func _pick_ammo(slot_key: String, ammo_id: String) -> void:
	GameState.set_slot_ammo_type(slot_key, ammo_id)
	_rebuild()


func _pick_magazines(slot_key: String, count_text: String) -> void:
	GameState.set_slot_magazines(slot_key, int(count_text))
	_rebuild()


func _pick_gear(setter: String, id: String) -> void:
	match setter:
		"carrier": GameState.set_carrier(id)
		"material": GameState.set_plate_material(id)
		"level": GameState.set_plate_level(int(id))
		"helmet": GameState.set_helmet(id)
		"mask": GameState.set_mask(id)
		"headset": GameState.set_headset(id)
		"rig": GameState.set_rig(id)
	_rebuild()


func _on_plate_delta(part: String, delta: int) -> void:
	if delta > 0:
		GameState.add_plate(part)
	else:
		GameState.remove_plate(part)
	_rebuild()


func _on_medical_delta(id: String, delta: int) -> void:
	var current := int(GameState.deployed_medical.get(id, 0))
	var next := current + delta
	if delta > 0 and not GameState.can_take_medical(id, 1):
		_set_status("医疗位放不下了")
		return
	if next < 0:
		next = 0
	GameState.set_medical_count(id, next)
	_rebuild()


func _on_throwable_delta(id: String, delta: int) -> void:
	var current := int(GameState.deployed_throwables.get(id, 0))
	var next := current + delta
	if next < 0:
		next = 0
	if delta > 0 and _throwable_total() >= GameState.max_throwables():
		_set_status("投掷物带满了")
		return
	GameState.deployed_throwables[id] = next
	_rebuild()


func _throwable_total() -> int:
	var total := 0
	for raw_id in GameState.THROWABLE_IDS:
		total += int(GameState.deployed_throwables.get(String(raw_id), 0))
	return total


# ---------------------------------------------------------------- 内容

func _rebuild() -> void:
	if _body == null:
		return
	for child in _body.get_children():
		_body.remove_child(child)
		child.queue_free()
	_build_weapons()
	_build_armor()
	_build_medical()
	_build_throwables()
	_build_saved_presets()
	_refresh_status()


func _build_weapons() -> void:
	_body.add_child(_section("武器"))
	for raw_key in SLOT_KEYS:
		var slot_key := String(raw_key)
		var weapon_id := String(_slots.get(slot_key, ""))
		var weapon_text := ""
		if weapon_id != "":
			var def_now := WeaponDefs.by_id(weapon_id)
			weapon_text = def_now.display_name if def_now != null else weapon_id
		_body.add_child(_select_row(String(SLOT_LABELS.get(slot_key, slot_key)),
			_weapon_options(slot_key), weapon_id, _pick_weapon.bind(slot_key), 260.0, weapon_text))
		if weapon_id == "":
			continue

		var def := WeaponDefs.by_id(weapon_id)
		if def == null:
			continue

		var grid := GridContainer.new()
		grid.columns = 2
		grid.add_theme_constant_override("h_separation", 24)
		grid.add_theme_constant_override("v_separation", 6)
		for pair in ATTACH_SLOTS:
			var slot := String(pair[0])
			var equipped := String(GameState.get_attachment(weapon_id, slot))
			grid.add_child(_select_row(String(pair[1]),
				_attachment_options(weapon_id, slot),
				equipped,
				_pick_attachment.bind(weapon_id, slot), 200.0,
				_display_name(Items.attachments_for_slot(slot), equipped)))
		_body.add_child(grid)

		var ammo_row := HBoxContainer.new()
		ammo_row.add_theme_constant_override("separation", 24)
		var ammo_type := String(GameState.slot_ammo_config(slot_key).get("type", ""))
		ammo_row.add_child(_select_row("弹药",
			_ammo_options(def.caliber_id),
			ammo_type,
			_pick_ammo.bind(slot_key), 200.0,
			_display_name(Items.ammo_for_caliber(def.caliber_id), ammo_type)))
		ammo_row.add_child(_select_row("弹匣数",
			_magazine_options(), str(int(GameState.slot_ammo_config(slot_key).get("magazines", 5))),
			_pick_magazines.bind(slot_key), 110.0))
		_body.add_child(ammo_row)


func _build_armor() -> void:
	_body.add_child(_section("防护"))
	var loadout := GameState.player_loadout
	_body.add_child(_gear_select("防弹衣", Items.ARMOR_CARRIERS,
		loadout.carrier_id, _pick_gear.bind("carrier")))
	_body.add_child(_gear_select("插板材质", Items.PLATE_MATERIALS,
		loadout.plate_material, _pick_gear.bind("material")))
	var levels: Array = []
	for item: Dictionary in Items.PLATE_LEVELS:
		levels.append({"id": str(int(item.get("level", 1))), "text": String(item.get("name", ""))})
	_body.add_child(_select_row("插板等级", levels, str(loadout.plate_level),
		_pick_gear.bind("level"), 260.0))

	var parts := GameState.plate_slots()
	if not parts.is_empty():
		var grid := GridContainer.new()
		grid.columns = 2
		grid.add_theme_constant_override("h_separation", 24)
		grid.add_theme_constant_override("v_separation", 6)
		for raw_part in Items.PLATE_PART_ORDER:
			var part := String(raw_part)
			if not parts.has(part):
				continue
			var capacity := GameState.plate_part_capacity(part)
			var count := GameState.plate_part_count(part)
			grid.add_child(_count_row("%s %d/%d" % [
				String(Items.PLATE_PART_LABELS.get(part, part)), count, capacity],
				count, _on_plate_delta.bind(part)))
		_body.add_child(grid)

	_body.add_child(_gear_select("头盔", Items.HELMETS,
		loadout.helmet_id, _pick_gear.bind("helmet")))
	_body.add_child(_gear_select("面罩", Items.MASKS,
		loadout.mask_id, _pick_gear.bind("mask")))
	_body.add_child(_gear_select("耳机", Items.HEADSETS,
		loadout.headset_id, _pick_gear.bind("headset")))
	_body.add_child(_gear_select("胸挂", Items.RIGS,
		GameState.rig_id, _pick_gear.bind("rig")))


func _build_medical() -> void:
	_body.add_child(_section("医疗物资　%d / %d 格" % [
		GameState.medical_carry_used(), GameState.max_medical_carry()]))
	for raw_id in GameState.MEDICAL_IDS:
		var id := String(raw_id)
		var count := int(GameState.deployed_medical.get(id, 0))
		_body.add_child(_count_row("%s　携带 %d" % [
			String(Items.consumable(id).get("name", id)), count],
			count, _on_medical_delta.bind(id)))


func _build_throwables() -> void:
	_body.add_child(_section("投掷物　%d / %d" % [
		_throwable_total(), GameState.max_throwables()]))
	for raw_id in GameState.THROWABLE_IDS:
		var id := String(raw_id)
		var count := int(GameState.deployed_throwables.get(id, 0))
		_body.add_child(_count_row("%s　携带 %d" % [
			String(GameState.THROWABLE_NAMES.get(id, id)), count],
			count, _on_throwable_delta.bind(id)))


## 游戏里已存的配装：可以直接读进当前配装，也可以原样导出成文件。
func _build_saved_presets() -> void:
	_body.add_child(_section("游戏里的配装"))
	var names := GameState.list_loadout_presets()
	if names.is_empty():
		_body.add_child(_hint("还没有保存过配装。"))
		return
	for preset_name: String in names:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 6)

		var label := Label.new()
		label.text = preset_name
		label.custom_minimum_size = Vector2(280, 26)
		label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		label.add_theme_font_size_override("font_size", 13)
		label.add_theme_color_override("font_color", TacticalUIScript.TEXT_PRIMARY)
		row.add_child(label)

		var builtin := GameState.is_builtin_preset(preset_name)
		var load_button := Button.new()
		load_button.text = "读取"
		load_button.focus_mode = Control.FOCUS_NONE
		load_button.custom_minimum_size = Vector2(64, 26)
		load_button.add_theme_font_size_override("font_size", 13)
		TacticalUI.style_choice_button(load_button, false)
		load_button.pressed.connect(_load_preset.bind(preset_name))
		row.add_child(load_button)

		var export_button := Button.new()
		export_button.text = "导出"
		export_button.focus_mode = Control.FOCUS_NONE
		export_button.custom_minimum_size = Vector2(64, 26)
		export_button.add_theme_font_size_override("font_size", 13)
		TacticalUI.style_choice_button(export_button, false)
		export_button.pressed.connect(_export_saved_preset.bind(preset_name))
		row.add_child(export_button)

		if not builtin:
			var delete_button := Button.new()
			delete_button.text = "删除"
			delete_button.focus_mode = Control.FOCUS_NONE
			delete_button.custom_minimum_size = Vector2(64, 26)
			delete_button.add_theme_font_size_override("font_size", 13)
			TacticalUI.style_choice_button(delete_button, false)
			delete_button.pressed.connect(_delete_preset.bind(preset_name))
			row.add_child(delete_button)

		_body.add_child(row)


# ---------------------------------------------------------------- 选项数据

func _weapon_options(slot_key: String) -> Array:
	var out: Array = [{"id": "", "text": "无"}]
	var slot := "sidearm" if slot_key == "sidearm" else "large"
	for def: WeaponDef in WeaponDefs.by_slot(slot):
		if not GameState.weapon_available(def.id):
			continue
		out.append({"id": def.id, "text": "%s　%s" % [def.display_name, def.caliber]})
	return out


func _attachment_options(weapon_id: String, slot: String) -> Array:
	var out: Array = []
	for item: Dictionary in Items.attachments_for_slot(slot):
		var id := String(item.get("id", ""))
		if id == "" or not Items.attachment_allowed(id, weapon_id, slot):
			continue
		if not GameState.owned_attachment(id):
			continue
		out.append({"id": id, "text": String(item.get("name", id))})
	if out.is_empty():
		out.append({"id": "", "text": "无"})
	return out


func _ammo_options(caliber_id: String) -> Array:
	var out: Array = []
	for item: Dictionary in Items.ammo_for_caliber(caliber_id):
		out.append({"id": String(item.get("id", "")), "text": String(item.get("name", ""))})
	if out.is_empty():
		out.append({"id": "", "text": "无"})
	return out


func _magazine_options() -> Array:
	var out: Array = []
	for count: int in Loadout.MAGAZINES:
		out.append({"id": str(count), "text": str(count)})
	return out


## 装具行：选项只列已解锁的，但身上这件没解锁时写成"名字（未解锁）"。
func _gear_select(label_text: String, table: Array, current_id: String, on_pick: Callable) -> Control:
	return _select_row(label_text, _gear_options(table), current_id, on_pick, 260.0,
		_display_name(table, current_id))


func _gear_options(table: Array) -> Array:
	var out: Array = []
	for item: Dictionary in table:
		# 未解锁 / 没买断的不列出来：选了也会在写回时被静默降级。
		var id := String(item.get("id", ""))
		if id == "" or not GameState.gear_available(id):
			continue
		out.append({"id": id, "text": String(item.get("name", id))})
	if out.is_empty():
		out.append({"id": "", "text": "无"})
	return out


# ---------------------------------------------------------------- 读 / 导出

func _load_preset(preset_name: String) -> void:
	var kit := GameState.load_loadout_preset(preset_name)
	if kit.is_empty():
		_set_status("没有可用的配装")
		return
	for raw_key in SLOT_KEYS:
		var slot_key := String(raw_key)
		_slots[slot_key] = String(kit.get(slot_key, ""))
	_apply_slots()
	_rebuild()
	_set_status("已读取「%s」" % preset_name)


func _delete_preset(preset_name: String) -> void:
	if GameState.delete_loadout_preset(preset_name):
		_set_status("已删除「%s」" % preset_name)
	else:
		_set_status("删除失败")
	_rebuild()


func _build_file_dialog() -> void:
	_file_dialog = FileDialog.new()
	_file_dialog.file_mode = FileDialog.FILE_MODE_SAVE_FILE
	_file_dialog.access = FileDialog.ACCESS_FILESYSTEM
	_file_dialog.use_native_dialog = true
	_file_dialog.title = "导出配装"
	_file_dialog.add_filter("*.json", "配装文件")
	add_child(_file_dialog)
	_file_dialog.file_selected.connect(_on_export_path_selected)


func _open_export_dialog() -> void:
	DirAccess.make_dir_recursive_absolute(EXPORT_DIR)
	_file_dialog.current_dir = ProjectSettings.globalize_path(EXPORT_DIR)
	_file_dialog.current_file = _safe_file_name(_current_preset_name()) + ".json"
	_file_dialog.popup_centered_ratio(0.6)


func _on_export_path_selected(path: String) -> void:
	export_to_path(path)


## 把当前这套配装写成文件。返回是否成功；路径没带 .json 会自动补上。
func export_to_path(path: String) -> bool:
	var target := path.strip_edges()
	if target == "":
		return false
	if not target.to_lower().ends_with(".json"):
		target += ".json"
	var entry := GameState.preset_entry_for_export(_current_preset_name(), _slots)
	return _write_entries(target, [entry], "已导出")


## 把游戏里已存的一套原样导出（不改它的内容）。
func _export_saved_preset(preset_name: String) -> void:
	var entry := GameState.loadout_preset_entry(preset_name)
	if entry.is_empty():
		_set_status("找不到「%s」" % preset_name)
		return
	var target := ProjectSettings.globalize_path(EXPORT_DIR).path_join(_safe_file_name(preset_name) + ".json")
	if _write_entries(target, [entry], "已导出"):
		_set_status("已导出「%s」到 %s" % [preset_name, target])


func _write_entries(path: String, entries: Array, verb: String) -> bool:
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		_set_status("写入失败：%s" % path)
		return false
	file.store_string(JSON.stringify({"version": 1, "presets": entries}, "  "))
	file.close()
	_set_status("%s：%s" % [verb, path])
	return true


func _current_preset_name() -> String:
	var name := _preset_name.strip_edges()
	if _name_edit != null:
		name = _name_edit.text.strip_edges()
	if name == "":
		name = "我的配装"
	return name


## 存档名当文件名用：Windows 不允许 \ / : * ? " < > |。
func _safe_file_name(raw: String) -> String:
	var out := ""
	for i in raw.length():
		var ch := raw[i]
		out += "_" if ch in ["\\", "/", ":", "*", "?", "\"", "<", ">", "|"] else ch
	if out.strip_edges() == "":
		out = "配装"
	return out


# ---------------------------------------------------------------- 杂项

func _refresh_status() -> void:
	if _status != null:
		_status.text = _status_text


func _set_status(text: String) -> void:
	_status_text = text
	_refresh_status()


func _request_back() -> void:
	if _on_back.is_valid():
		_on_back.call()

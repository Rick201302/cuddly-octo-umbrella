extends CanvasLayer

## 背包界面（TAB 开关）。
##
## 作为 autoload 常驻：main.gd 不创建它，自己盖在全屏最上层。
## 打开时不暂停游戏：整理背包的同时敌人仍在逼近，不能把它当安全屋。
##
## 左侧是三个专属枪位（两个主武器位 + 一个手枪位），右侧是 8×7 背包网格。
## 网格里的附件 / 消耗品 / 弹药可以左键拖动、按 R 或右键旋转 90°，
## 布局记在 _layout 里，刷新时优先沿用旧格子。背包打开时按 G 丢弃悬停物品。

const DROPPED_ITEM_SCRIPT := preload("res://scripts/items/dropped_item.gd")

var _cols := 8
var _rows := 7
## 胸挂决定的基准行数；物品太多时允许向下扩行并用滚动条查看，不改携带上限。
var _base_rows := 7
var _grid_scroll: ScrollContainer
const CELL := 56
const GAP := 2
const DRAG_THRESHOLD := 6.0

## 三个配装位：两个主武器位 + 一个手枪位，与 Player.loadout_ids 的下标一一对应。
const LOADOUT_KEYS := ["large1", "large2", "sidearm"]
const SLOT_LABEL := {"large1": "主武器 1", "large2": "主武器 2", "sidearm": "手枪位"}

var _is_open := false
var _root: Control
var _equip_box: VBoxContainer
var _grid: Control
var _subtitle: Label
var _footer: Label
var _feedback := ""
# 弹匣清单与当前选中的弹匣。背包打开时游戏暂停，可以慢慢整理子弹。
var _mag_info: Label
var _mag_progress: ProgressBar
var _selected_mag: Dictionary = {}
var _selected_mag_uid := -1
# 装弹进度由 WeaponController 推进，背包只是显示端；关掉界面不会中断。
var _was_filling_mag := false

# 网格布局：物品 key → {"cell": Vector2i, "rot": 0/1}。只在内存里持久。
var _layout: Dictionary = {}
var _cards: Array[Dictionary] = []
var _selected_key := ""
var _hover_key := ""
# 枪位也可以按 G 丢弃；网格卡片和枪位分开记悬停/选中，避免互相覆盖。
var _hover_gun_index := -1
var _selected_gun_index := -1

# 拖拽状态。按下后移动超过 DRAG_THRESHOLD 才算拖拽，否则松开时按点击处理。
var _press_key := ""
var _press_pos := Vector2.ZERO
var _press_rect := Rect2()
var _dragging := false
var _drag_key := ""
var _drag_rot := 0
var _drag_base_w := 1
var _drag_base_h := 1
var _ghost: ColorRect
var _ghost_label: Label


func _ready() -> void:
	layer = 70
	process_mode = Node.PROCESS_MODE_ALWAYS
	visible = false
	_ensure_inventory_action()
	_strip_tab_focus()
	_build()


# ================================================================ 输入

func _ensure_inventory_action() -> void:
	if InputMap.has_action("inventory"):
		return
	InputMap.add_action("inventory", 0.5)
	var event := InputEventKey.new()
	event.physical_keycode = KEY_TAB
	event.device = -1
	InputMap.action_add_event("inventory", event)


func _strip_tab_focus() -> void:
	# TAB 默认还绑在 ui_focus_next 上，不摘掉会和开背包同时触发焦点跳转。
	if not InputMap.has_action("ui_focus_next"):
		return
	for event in InputMap.action_get_events("ui_focus_next"):
		if event is InputEventKey and (event as InputEventKey).physical_keycode == KEY_TAB:
			InputMap.action_erase_event("ui_focus_next", event)


func _input(event: InputEvent) -> void:
	if _is_open:
		# 拖拽中优先处理：鼠标跟随、右键旋转、左键松开落位。
		if _dragging:
			if event is InputEventMouseMotion:
				_ghost.position = (event as InputEventMouseMotion).position \
					- _ghost.size * 0.5
				return
			if event is InputEventMouseButton:
				var drag_click := event as InputEventMouseButton
				if drag_click.pressed and drag_click.button_index == MOUSE_BUTTON_RIGHT:
					_rotate_drag()
					get_viewport().set_input_as_handled()
					return
				if not drag_click.pressed and drag_click.button_index == MOUSE_BUTTON_LEFT:
					_finish_drag()
					get_viewport().set_input_as_handled()
					return
		elif _press_key != "":
			if event is InputEventMouseMotion:
				var motion := event as InputEventMouseMotion
				if motion.position.distance_to(_press_pos) > DRAG_THRESHOLD:
					_begin_drag()
				return
			if event is InputEventMouseButton:
				var click := event as InputEventMouseButton
				if not click.pressed and click.button_index == MOUSE_BUTTON_LEFT:
					var clicked_key := _press_key
					var inside := _press_rect.has_point(click.position)
					_press_key = ""
					if inside:
						_activate_card(clicked_key)
					get_viewport().set_input_as_handled()
					return

		if not (event is InputEventKey):
			return
		var key_event := event as InputEventKey
		if not key_event.pressed or key_event.echo:
			return
		if _dragging and key_event.physical_keycode == KEY_R:
			_rotate_drag()
			get_viewport().set_input_as_handled()
			return
		if not _dragging and key_event.physical_keycode == KEY_G:
			_drop_hovered_or_selected()
			get_viewport().set_input_as_handled()
			return
		if key_event.is_action_pressed("inventory") or key_event.is_action_pressed("pause"):
			close()
			get_viewport().set_input_as_handled()
		return

	if event is InputEventKey:
		var open_event := event as InputEventKey
		if open_event.pressed and not open_event.echo \
				and open_event.is_action_pressed("inventory") \
				and can_open() and not get_tree().paused:
			open()
			get_viewport().set_input_as_handled()


# ================================================================ 开关

func can_open() -> bool:
	var player := _player()
	return player != null and player.is_alive() \
		and not GameState.deploying and not GameState.cheat_mode


## 网格尺寸跟着胸挂走：弹匣位越多，能带的格子越大。
func _apply_rig_grid() -> void:
	var cap := clampi(GameState.max_magazines(), 1, 8)
	var cols := clampi(6 + int(cap / 2.0), 7, 10)
	var rows := clampi(5 + int(cap / 2.0), 6, 9)
	if cols != _cols or rows != _base_rows:
		# 格子尺寸变了，旧布局可能越界，开背包时整体重排一次。
		_layout.clear()
		_cols = cols
		_base_rows = rows
		_rows = rows
	_update_grid_size()


func _update_grid_size() -> void:
	if _grid != null:
		_grid.custom_minimum_size = Vector2(_cols * CELL, _rows * CELL)
		_grid.queue_redraw()


func open() -> void:
	_apply_rig_grid()
	_is_open = true
	visible = true
	_feedback = ""
	# 不暂停：打开背包时时间继续走，玩家仍需为暴露在掩体外负责。
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_refresh()


func close() -> void:
	_is_open = false
	# 装填状态在 WeaponController 里推进，关背包只隐藏进度条，不会中断。
	if _mag_progress != null:
		_mag_progress.visible = false
	_end_drag_state()
	visible = false
	var player := _player()
	if player != null and player.is_alive():
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	else:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func _process(_delta: float) -> void:
	# 装填在武器控制器里推进：这里只把进度条和提示同步到界面。
	if not _is_open:
		return
	var player := _player()
	if player == null or player.weapon == null or _mag_progress == null:
		return
	var filling: bool = player.weapon.is_filling_mag()
	if filling:
		_mag_progress.visible = true
		_mag_progress.value = player.weapon.mag_fill_progress() * 100.0
		_mag_info.text = "装填中… %d%%" % int(round(_mag_progress.value))
		_mag_info.add_theme_color_override("font_color", Color(0.85, 0.82, 0.62))
	elif _was_filling_mag:
		# 刚结束或刚被打断：读一次结果并刷新列表，弹匣余弹/选中项都会变。
		_mag_progress.visible = false
		_mag_progress.value = 0.0
		var message: String = player.weapon.mag_fill_message_text()
		if message != "":
			_feedback = message
		# 正在拖拽时不要重建卡片：等松手落位时 _finish_drag 会统一刷新。
		if not _dragging:
			_refresh()
	_was_filling_mag = filling


func _player() -> Player:
	return get_tree().get_first_node_in_group("player") as Player


func _current_weapon_id(player: Player) -> String:
	if player != null and player.weapon != null and player.weapon.def != null:
		return player.weapon.def.id
	return ""


# ================================================================ 构建

func _build() -> void:
	_root = Control.new()
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_root)

	var dim := ColorRect.new()
	dim.color = Color(0.02, 0.03, 0.04, 0.72)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	# 挡板必须 STOP：点在卡片之间的空隙上不能穿透到游戏里。
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	_root.add_child(dim)

	var panel := PanelContainer.new()
	panel.set_anchors_preset(Control.PRESET_CENTER)
	panel.offset_left = -460
	panel.offset_top = -350
	panel.offset_right = 460
	panel.offset_bottom = 350
	_root.add_child(panel)

	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 24)
	margin.add_theme_constant_override("margin_right", 24)
	margin.add_theme_constant_override("margin_top", 18)
	margin.add_theme_constant_override("margin_bottom", 18)
	panel.add_child(margin)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	margin.add_child(box)

	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 12)
	box.add_child(head)

	var title := Label.new()
	title.text = "装备与物资"
	title.add_theme_font_size_override("font_size", 24)
	title.add_theme_color_override("font_color", Color(0.86, 0.82, 0.66))
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(title)

	_subtitle = Label.new()
	_subtitle.add_theme_font_size_override("font_size", 13)
	_subtitle.add_theme_color_override("font_color", Color(0.58, 0.6, 0.56))
	head.add_child(_subtitle)

	var separator := ColorRect.new()
	separator.color = Color(0.3, 0.28, 0.2, 0.8)
	separator.custom_minimum_size = Vector2(0, 1)
	box.add_child(separator)

	var columns := HBoxContainer.new()
	columns.add_theme_constant_override("separation", 16)
	columns.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.add_child(columns)

	# --- 左：枪位 + 装备信息 ---
	var left := VBoxContainer.new()
	left.custom_minimum_size = Vector2(240, 0)
	left.add_theme_constant_override("separation", 6)
	columns.add_child(left)
	left.add_child(_section_label("装备槽"))

	_equip_box = VBoxContainer.new()
	_equip_box.add_theme_constant_override("separation", 5)
	left.add_child(_equip_box)

	# 弹匣不再单独占一块清单：它们作为物品卡进右侧网格，点选后再装/退弹。
	_mag_info = _equip_label("在物品栏点选弹夹", true)
	_mag_info.custom_minimum_size = Vector2(232, 34)
	_mag_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	left.add_child(_mag_info)

	var mag_actions := HBoxContainer.new()
	mag_actions.add_theme_constant_override("separation", 6)
	left.add_child(mag_actions)
	var load_button := Button.new()
	load_button.text = "装入子弹"
	load_button.custom_minimum_size = Vector2(112, 30)
	load_button.pressed.connect(_load_selected_mag)
	mag_actions.add_child(load_button)
	var unload_button := Button.new()
	unload_button.text = "取出子弹"
	unload_button.custom_minimum_size = Vector2(112, 30)
	unload_button.pressed.connect(_unload_selected_mag)
	mag_actions.add_child(unload_button)

	# 装弹读条：装填时逐帧推进，中弹或关背包即中断，子弹不扣。
	_mag_progress = ProgressBar.new()
	_mag_progress.custom_minimum_size = Vector2(232, 10)
	_mag_progress.min_value = 0.0
	_mag_progress.max_value = 100.0
	_mag_progress.show_percentage = false
	_mag_progress.visible = false
	left.add_child(_mag_progress)

	# --- 右：网格背包 ---
	var right := VBoxContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.add_theme_constant_override("separation", 6)
	columns.add_child(right)
	right.add_child(_section_label("背包"))

	# 网格放进滚动容器：物品多时向下扩行，面板高度不变，携带上限也不缩水。
	_grid_scroll = ScrollContainer.new()
	_grid_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_grid_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	right.add_child(_grid_scroll)

	_grid = Control.new()
	_grid.custom_minimum_size = Vector2(_cols * CELL, _rows * CELL)
	_grid.mouse_filter = Control.MOUSE_FILTER_PASS
	_grid.draw.connect(_draw_grid)
	_grid_scroll.add_child(_grid)

	_footer = Label.new()
	_footer.add_theme_font_size_override("font_size", 12)
	_footer.add_theme_color_override("font_color", Color(0.58, 0.6, 0.56))
	box.add_child(_footer)

	# 拖拽 ghost：最后加进 _root，保证盖在面板和网格之上。
	_ghost = ColorRect.new()
	_ghost.color = Color(0.72, 0.76, 0.58, 0.35)
	_ghost.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ghost.visible = false
	_root.add_child(_ghost)
	_ghost_label = Label.new()
	_ghost_label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_ghost_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_ghost_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_ghost_label.add_theme_font_size_override("font_size", 11)
	_ghost_label.add_theme_color_override("font_color", Color(1, 1, 1, 0.9))
	_ghost_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ghost.add_child(_ghost_label)


func _section_label(text: String) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", 15)
	label.add_theme_color_override("font_color", Color(0.82, 0.84, 0.8))
	return label


# ================================================================ 刷新

func _refresh() -> void:
	_press_key = ""
	for child in _equip_box.get_children():
		_equip_box.remove_child(child)
		child.queue_free()
	for child in _grid.get_children():
		_grid.remove_child(child)
		child.queue_free()

	var player := _player()
	_refresh_equipment(player)
	_refresh_grid()
	_refresh_mag_list()
	_grid.queue_redraw()

	if _hover_key != "" and _card_by_key(_hover_key).is_empty():
		_hover_key = ""
	if _selected_key != "" and _card_by_key(_selected_key).is_empty():
		_selected_key = ""

	_subtitle.text = "配件 %d　物资 %d" % [
		GameState.equipped_attachments.size(), GameState.inventory.size()]
	var prefix: String = "%s　·　" % _feedback if _feedback != "" else ""
	_footer.text = prefix + "拖拽整理 · R 旋转 · G 丢弃 · TAB / ESC 关闭"


func _refresh_equipment(player: Player) -> void:
	for i in range(LOADOUT_KEYS.size()):
		var def := _loadout_def(player, i)
		var slot_key := _slot_key_at(i)
		var small := slot_key == "sidearm"
		var held := player != null and player.weapon != null and player.weapon.index == i
		var slot := Control.new()
		slot.custom_minimum_size = Vector2(160, 48) if small else Vector2(232, 60)
		if small:
			# 手枪位不占满整行，用尺寸本身表达“小格子”。
			slot.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		slot.mouse_filter = Control.MOUSE_FILTER_STOP
		slot.tooltip_text = "点击切换到 %s" % def.display_name if def != null else "空槽位"
		slot.draw.connect(_draw_weapon_slot.bind(slot, def, held, small))
		slot.resized.connect(slot.queue_redraw)
		slot.gui_input.connect(_on_slot_input.bind(i, def))
		slot.mouse_entered.connect(_on_gun_slot_hover.bind(i, true))
		slot.mouse_exited.connect(_on_gun_slot_hover.bind(i, false))
		_equip_box.add_child(slot)

	GameState.sync_plate_from_legacy()
	var lo := GameState.player_loadout
	var plate := Items.plate(lo.plate_id)
	var plate_name := String(plate.get("name", "无插板"))
	var intact := 0
	for part: String in lo.plate_slots():
		intact += lo.part_intact(part)
	if not lo.plate_parts.is_empty():
		# 分部位：档位名之后补一句"每块板各自有耐久"，总数按块算。
		var material_name := String(
			Items.plate_material(lo.plate_material).get("name", ""))
		var level_name := String(Items.plate_level(lo.plate_level).get("name", ""))
		plate_name = "%s %s ×%d（%d 块完好）" % [
			material_name, level_name, lo.plate_parts.size(), intact]
		var parts_text: Array[String] = []
		for part: String in lo.plate_slots():
			var count := lo.part_count(part)
			if count <= 0:
				continue
			parts_text.append("%s%d" % [Items.plate_part_short(part), lo.part_intact(part)])
		if not parts_text.is_empty():
			plate_name += " ｜ " + " ".join(parts_text)
	_equip_box.add_child(_equip_label("防弹插板：%s" % plate_name,
		lo.plate_parts.is_empty()))
	_equip_box.add_child(_equip_label("头盔：%s" % GameState.helmet_label(),
		lo.helmet_id == "helmet_none" and lo.helmet_level == 0))

	# 头盔配件在背包里直接卸下；它们属于部署配置，不回收到背包格子。
	var mask := Items.mask_def(lo.mask_id)
	var mask_row := HBoxContainer.new()
	mask_row.add_child(_equip_label("面罩：%s" % String(mask.get("name", "无")),
		lo.mask_id == "mask_none"))
	if lo.mask_id != "mask_none":
		var mask_btn := Button.new()
		mask_btn.text = "卸下"
		mask_btn.custom_minimum_size = Vector2(56, 24)
		mask_btn.pressed.connect(_detach_mask)
		mask_row.add_child(mask_btn)
	_equip_box.add_child(mask_row)

	var headset := Items.headset_def(lo.headset_id)
	var headset_row := HBoxContainer.new()
	headset_row.add_child(_equip_label("耳机：%s" % String(headset.get("name", "无")),
		lo.headset_id == "headset_none"))
	if lo.headset_id != "headset_none":
		var headset_btn := Button.new()
		headset_btn.text = "卸下"
		headset_btn.custom_minimum_size = Vector2(56, 24)
		headset_btn.pressed.connect(_detach_headset)
		headset_row.add_child(headset_btn)
	_equip_box.add_child(headset_row)

	var rig := Items.gear(GameState.rig_id)
	var rig_name := String(rig.get("name", "无")) if not rig.is_empty() else "无"
	_equip_box.add_child(_equip_label("胸挂：%s" % rig_name, rig.is_empty()))

	if player != null and player.weapon != null and player.weapon.def != null:
		var w := player.weapon
		var spare_text := "备弹 %d 发" % w.reserve if w.def.shell_reload \
			else "备用 %d 弹夹" % w.spare_magazines()
		_equip_box.add_child(_equip_label(
			"当前弹夹：%d 发 · %s" % [w.ammo, spare_text], false))
		var optic_name := String(Items.attachment_in_slot("optic", w.def.optic).get(
			"name", w.def.optic))
		_equip_box.add_child(_equip_label("当前瞄具：%s" % optic_name, false))


func _detach_mask() -> void:
	GameState.set_mask("mask_none")
	_refresh()


func _detach_headset() -> void:
	GameState.set_headset("headset_none")
	_refresh()


## 左侧枪位：程序化线条图标 + 武器名 + 手持标记。点击仍然切换武器。
func _draw_weapon_slot(slot: Control, def: WeaponDef, held: bool, small: bool) -> void:
	var slot_size := slot.size
	var bg := Color(0.15, 0.16, 0.14, 0.92) if held else Color(0.11, 0.12, 0.12, 0.9)
	var border := Color(0.88, 0.70, 0.34, 0.95) if held else Color(0.36, 0.35, 0.29, 0.9)
	slot.draw_rect(Rect2(Vector2.ZERO, slot_size), bg)
	slot.draw_rect(Rect2(Vector2(0.5, 0.5), slot_size - Vector2.ONE), border, false, 1.0)

	var font := slot.get_theme_default_font()
	var icon_color := Color(0.84, 0.83, 0.72) if held else Color(0.64, 0.66, 0.60)
	if def == null:
		if font != null:
			var empty_text := "空"
			var empty_size := font.get_string_size(empty_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 14)
			slot.draw_string(font, Vector2((slot_size.x - empty_size.x) * 0.5,
				slot_size.y * 0.5 + 5.0), empty_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 14,
				Color(0.45, 0.47, 0.43))
		return

	# 图标区域：上方留给枪的线条，下方留给名字。
	var icon_rect := Rect2(10, 5, slot_size.x - 20, slot_size.y - 26)
	if small:
		var icon_w := minf(150.0, icon_rect.size.x)
		icon_rect = Rect2(Vector2((slot_size.x - icon_w) * 0.5, icon_rect.position.y),
			Vector2(icon_w, icon_rect.size.y))
		_draw_pistol_icon(slot, icon_rect, icon_color)
	else:
		_draw_rifle_icon(slot, icon_rect, icon_color)

	if font == null:
		return
	var text_y := slot_size.y - 7.0
	var name_text := String(def.display_name)
	var held_text := "◀ 手持" if held else ""
	var held_width := font.get_string_size(held_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 11).x
	var name_max := slot_size.x - 18.0 - held_width - 8.0
	_draw_text_clipped(slot, font, name_text, Vector2(9, text_y), name_max, 13,
		Color(0.93, 0.92, 0.87) if held else Color(0.78, 0.79, 0.74))
	if held:
		slot.draw_string(font, Vector2(slot_size.x - held_width - 8.0, text_y), held_text,
			HORIZONTAL_ALIGNMENT_LEFT, -1, 11, Color(0.96, 0.78, 0.38))
	slot.tooltip_text = "点击切换到 %s" % name_text


func _p(rect: Rect2, x: float, y: float) -> Vector2:
	return rect.position + Vector2(rect.size.x * x, rect.size.y * y)


## 大枪线条图标：枪托、机匣、枪管、弹匣、握把、准星。
func _draw_rifle_icon(target: Control, rect: Rect2, color: Color) -> void:
	target.draw_polyline(PackedVector2Array([
		_p(rect, 0.02, 0.52), _p(rect, 0.17, 0.44), _p(rect, 0.17, 0.32),
		_p(rect, 0.24, 0.32)]), color, 2.0, true)
	target.draw_rect(Rect2(_p(rect, 0.22, 0.30),
		Vector2(rect.size.x * 0.32, rect.size.y * 0.24)), color, false, 2.0)
	target.draw_line(_p(rect, 0.54, 0.42), _p(rect, 0.97, 0.42), color, 2.0, true)
	target.draw_rect(Rect2(_p(rect, 0.58, 0.36),
		Vector2(rect.size.x * 0.16, rect.size.y * 0.13)), color, false, 1.5)
	target.draw_polyline(PackedVector2Array([
		_p(rect, 0.30, 0.54), _p(rect, 0.27, 0.86), _p(rect, 0.36, 0.86),
		_p(rect, 0.38, 0.54)]), color, 2.0, true)
	target.draw_polyline(PackedVector2Array([
		_p(rect, 0.43, 0.54), _p(rect, 0.40, 0.78), _p(rect, 0.49, 0.78),
		_p(rect, 0.51, 0.54)]), color, 2.0, true)
	target.draw_line(_p(rect, 0.31, 0.22), _p(rect, 0.36, 0.22), color, 2.0, true)


## 手枪线条图标：套筒、枪管、握把、准星。
func _draw_pistol_icon(target: Control, rect: Rect2, color: Color) -> void:
	target.draw_rect(Rect2(_p(rect, 0.18, 0.22),
		Vector2(rect.size.x * 0.58, rect.size.y * 0.26)), color, false, 2.0)
	target.draw_line(_p(rect, 0.76, 0.34), _p(rect, 0.86, 0.34), color, 2.0, true)
	target.draw_polyline(PackedVector2Array([
		_p(rect, 0.28, 0.48), _p(rect, 0.23, 0.86), _p(rect, 0.44, 0.86),
		_p(rect, 0.48, 0.48)]), color, 2.0, true)
	target.draw_line(_p(rect, 0.68, 0.16), _p(rect, 0.73, 0.16), color, 2.0, true)


func _draw_text_clipped(target: Control, font: Font, text: String, pos: Vector2,
		max_width: float, font_size: int, color: Color) -> void:
	var shown := text
	while shown.length() > 1 \
			and font.get_string_size(shown, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x > max_width:
		shown = shown.substr(0, shown.length() - 1)
	target.draw_string(font, pos, shown, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size, color)


func _on_slot_input(event: InputEvent, index: int, def: WeaponDef) -> void:
	if def == null or not (event is InputEventMouseButton):
		return
	var click := event as InputEventMouseButton
	if click.button_index == MOUSE_BUTTON_LEFT and click.pressed:
		_selected_gun_index = index
		_selected_key = ""
		_switch_weapon(index)


func _on_gun_slot_hover(index: int, entered: bool) -> void:
	if entered:
		_hover_gun_index = index
	elif _hover_gun_index == index:
		_hover_gun_index = -1


func _equip_label(text: String, dim: bool) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", 13)
	label.add_theme_color_override("font_color",
		Color(0.58, 0.6, 0.56) if dim else Color(0.9, 0.91, 0.86))
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.custom_minimum_size = Vector2(232, 0)
	return label


func _gear_name_at_level(slot: String, level: int) -> String:
	var gear := Items.gear_by_level(slot, level)
	if gear.is_empty():
		return "无"
	return String(gear.get("name", "无"))


## 按配装下标取武器定义：优先读玩家实际携带的 id，读不到再退回默认三把。
## 注意：部署时"无"会被过滤，loadout_ids 可能只有 1-2 把；
## 超过实际数量的下标必须返回 null，不能退回默认名单里"凑"一把出来。
func _loadout_def(player: Player, index: int) -> WeaponDef:
	var ids: Array[String] = WeaponDefs.default_loadout()
	if player != null and not player.loadout_ids.is_empty():
		ids = player.loadout_ids
	if index < 0 or index >= ids.size():
		return null
	return WeaponDefs.by_id(ids[index])


## 武器实际下标对应的槽位名。部署时"无"会被过滤，武器下标会压缩，
## 所以优先用 GameState.deployed_slot_keys 还原"主武器 1 / 主武器 2 / 手枪位"。
func _slot_key_at(index: int) -> String:
	if index >= 0 and index < GameState.deployed_slot_keys.size():
		return GameState.deployed_slot_keys[index]
	# 槽位键比武器列表短时（旧存档/拾取后的极端情况），按武器自身类型兜底，
	# 不能直接用 LOADOUT_KEYS[index]，否则下标 2 的大枪会被当成手枪位。
	var def := _loadout_def(_player(), index)
	if def != null:
		if def.slot == "sidearm":
			return "sidearm"
		return "large1" if index == 0 else "large2"
	return ""


func _switch_weapon(index: int) -> void:
	var player := _player()
	if player == null or player.weapon == null:
		return
	# 两个主武器位可以选同一把枪，必须按槽位下标切，不能按 id 去找第一把。
	player.weapon.switch_to(index)
	_refresh()


# ================================================================ 网格内容

func _refresh_grid() -> void:
	var attach_col := Color(0.33, 0.28, 0.20)
	var medical_col := Color(0.20, 0.34, 0.24)
	var ammo_col := Color(0.30, 0.24, 0.30)
	# 任务道具用土黄：和医疗绿/弹药紫区分开，一眼看出这不是能吃的也不是能打的。
	var mission_col := Color(0.32, 0.27, 0.16)

	var player := _player()
	var current_id := _current_weapon_id(player)

	var cards: Array[Dictionary] = []
	var attach_index := 0
	for raw_aid in GameState.equipped_attachments:
		var aid := String(raw_aid)
		var attach := Items.attachment(aid)
		attach_index += 1
		if attach.is_empty():
			continue
		var slot := String(attach.get("slot", ""))
		# 瞄具不再是一键装上的“已拥有配件”，改由背包携带、局内耗时更换。
		if slot == "optic":
			continue
		var active := current_id != "" and GameState.get_attachment(current_id, slot) == aid
		var mark := "●" if active else ""
		var tip := "%s\n%s\n价格 %d" % [attach.get("name", ""), attach.get("desc", ""),
			int(attach.get("price", 0))]
		# 弹匣槽补上当前枪的实际容量，避免同一款弹匣在不同口径上读数不同却看不出来。
		var wdef := WeaponDefs.by_id(current_id)
		if slot == "mag" and wdef != null:
			tip += "\n容量 %d 发" % Items.mag_capacity(aid, wdef.caliber_id, wdef.mag_size)
		cards.append({
			"key": "att:%d:%s" % [attach_index, aid],
			"id": aid,
			"kind": "attachment",
			"name": String(attach.get("name", aid)),
			"base_w": 1, "base_h": 1,
			"text": String(attach.get("name", "")).substr(0, 3) + mark,
			"color": attach_col,
			"action": _on_attachment.bind(aid),
			"tip": tip,
		})

	# 背包里携带的备用瞄具：点一下开始耗时更换，换下来的旧镜自动回包。
	var optic_col := Color(0.22, 0.28, 0.34)
	for raw_oid in GameState.carried_optics:
		var oid := String(raw_oid)
		var optic := Items.attachment_in_slot("optic", oid)
		if optic.is_empty():
			continue
		cards.append({
			"key": "optic:%s" % oid,
			"id": oid,
			"kind": "optic",
			"name": String(optic.get("name", oid)),
			"base_w": 2, "base_h": 1,
			"text": String(optic.get("name", oid)),
			"color": optic_col,
			"action": _on_carried_optic.bind(oid),
			"tip": "%s\n%s\n点击更换瞄具（需要时间，中弹会中断）\n按 G 丢弃" % [
				optic.get("name", oid), optic.get("desc", "")],
		})

	# 弹匣作为网格物品出现：点卡片选中，再用左下角按钮装/退弹。
	if player != null and player.weapon != null:
		for mag in player.weapon.all_magazines():
			var mag_uid := int(mag.get("uid", -1))
			var mag_def: WeaponDef = WeaponDefs.by_id(String(mag.get("weapon_id", "")))
			var mag_name := mag_def.display_name if mag_def != null else "弹夹"
			var mag_rounds := int(mag.get("rounds", 0))
			var mag_cap := int(mag.get("capacity", 0))
			var mag_ammo := String(mag.get("ammo_id", ""))
			var mag_ammo_name := String(Items.ammo_def(mag_ammo).get("name", mag_ammo))
			var loaded_mark := "●" if bool(mag.get("loaded", false)) else ""
			cards.append({
				"key": "mag:%d" % mag_uid,
				"id": "mag_%d" % mag_uid,
				"kind": "mag",
				"name": "%s 弹夹" % mag_name,
				"base_w": 2, "base_h": 1,
				"text": "%s%s 弹夹 %d/%d" % [loaded_mark, mag_name, mag_rounds, mag_cap],
				"color": Color(0.30, 0.30, 0.34),
				"action": _select_mag.bind(mag),
				"tip": "%s 弹夹\n%s\n%d/%d 发\n点击选中后装填" % [
					mag_name, mag_ammo_name, mag_rounds, mag_cap],
			})

	# 霰弹枪没有可拆弹匣，备弹存在枪里；单独给一张散弹卡，按 G 可以整叠丢出。
	if player != null and player.weapon != null:
		# 用武器控制器自己的 defs 下标，保证和 shell_reserve_for() 的备弹数组对齐。
		for i in player.weapon.defs.size():
			var sdef: WeaponDef = player.weapon.defs[i]
			if sdef == null or not sdef.shell_reload:
				continue
			var shells := player.weapon.shell_reserve_for(i)
			if shells <= 0:
				continue
			var shell_ammo := String(Items.ammo_def(sdef.ammo_id).get("name", "散弹"))
			cards.append({
				"key": "shell:%d" % i,
				"id": sdef.ammo_id,
				"kind": "shell",
				"name": "%s 散弹" % sdef.display_name,
				"base_w": 2, "base_h": 1,
				"text": "%s ×%d" % [shell_ammo, shells],
				"color": ammo_col,
				"action": Callable(),
				"tip": "%s 枪内散弹 ×%d\n按 G 整叠丢出" % [shell_ammo, shells],
			})

	# 任务道具：只能局内拾取，占格子、不能使用也不能丢，拿在手上就是负重。
	for item: Dictionary in Items.mission_items():
		var mid := String(item.get("id", ""))
		var mcount := GameState.mission_item_count(mid)
		if mcount <= 0:
			continue
		cards.append({
			"key": "mission:%s" % mid,
			"id": mid,
			"kind": "mission",
			"name": String(item.get("name", mid)),
			"base_w": 2, "base_h": 1,
			"text": "%s ×%d" % [item.get("name", mid), mcount],
			"color": mission_col,
			"action": Callable(),
			"tip": "%s\n%s\n任务道具：不能使用、不能丢弃，带着就吃负重" % [
				item.get("name", mid), item.get("desc", "")],
		})

	for item: Dictionary in Items.all_consumables():
		var id := String(item.get("id", ""))
		var count := GameState.item_count(id)
		if count <= 0:
			continue
		cards.append({
			"key": "use:%s" % id,
			"id": id,
			"kind": "consumable",
			"name": String(item.get("name", id)),
			"base_w": 2, "base_h": 1,
			"text": "%s ×%d" % [item.get("name", id), count],
			"color": medical_col,
			"action": _use_consumable.bind(id),
			"tip": "%s\n%s\n点击使用" % [item.get("name", id), item.get("desc", "")],
		})

	for item: Dictionary in Items.all_ammo():
		var id := String(item.get("id", ""))
		var count := GameState.item_count(id)
		if count <= 0:
			continue
		cards.append({
			"key": "ammo:%s" % id,
			"id": id,
			"kind": "ammo",
			"name": String(item.get("name", id)),
			"base_w": 2, "base_h": 1,
			"text": "%s ×%d" % [item.get("name", id), count],
			"color": ammo_col,
			"action": Callable(),
			"tip": "%s\n%s" % [item.get("name", id), item.get("desc", "")],
		})

	# 先回到胸挂决定的基准行数；放不下的卡片靠向下扩行解决，而不是让它们消失。
	_rows = _base_rows
	_layout_items(cards)
	var grow_guard := 0
	while _has_unplaced(cards) and grow_guard < 48:
		_rows += 1
		grow_guard += 1
		_layout_items(cards)
	_update_grid_size()
	_cards = cards
	for card: Dictionary in _cards:
		_make_card(card)


func _has_unplaced(cards: Array[Dictionary]) -> bool:
	for card: Dictionary in cards:
		var cell: Vector2i = card.get("cell", Vector2i(-1, -1))
		if cell.x < 0:
			return true
	return false


## 先放有旧布局的物品，剩下的自动找空位；新物品优先横放，放不下再竖放。
func _layout_items(cards: Array[Dictionary]) -> void:
	var used: Array = []
	used.resize(_cols * _rows)
	used.fill(false)

	var valid := {}
	for card: Dictionary in cards:
		valid[String(card.get("key", ""))] = true
	for key in _layout.keys():
		if not valid.has(key):
			_layout.erase(key)

	var pending: Array[Dictionary] = []
	for card: Dictionary in cards:
		var key := String(card.get("key", ""))
		var base_w := int(card.get("base_w", 1))
		var base_h := int(card.get("base_h", 1))
		var placed := false
		if _layout.has(key):
			var entry: Dictionary = _layout[key]
			var rot := int(entry.get("rot", 0)) % 2
			var dims := _dims_for(base_w, base_h, rot)
			var cell: Vector2i = entry.get("cell", Vector2i(-1, -1))
			if _area_free(used, cell, dims.x, dims.y):
				_mark_used(used, cell, dims.x, dims.y)
				card["cell"] = cell
				card["rot"] = rot
				card["w"] = dims.x
				card["h"] = dims.y
				placed = true
		if not placed:
			pending.append(card)

	for card: Dictionary in pending:
		var key := String(card.get("key", ""))
		var base_w := int(card.get("base_w", 1))
		var base_h := int(card.get("base_h", 1))
		var done := false
		for rot in 2:
			if rot == 1 and base_w == base_h:
				break
			var dims := _dims_for(base_w, base_h, rot)
			var cell := _pack(used, dims.x, dims.y)
			if cell.x < 0:
				continue
			_mark_used(used, cell, dims.x, dims.y)
			card["cell"] = cell
			card["rot"] = rot
			card["w"] = dims.x
			card["h"] = dims.y
			_layout[key] = {"cell": cell, "rot": rot}
			done = true
			break
		if not done:
			card["cell"] = Vector2i(-1, -1)
			card["rot"] = 0
			card["w"] = base_w
			card["h"] = base_h


func _dims_for(base_w: int, base_h: int, rot: int) -> Vector2i:
	if rot % 2 == 1:
		return Vector2i(base_h, base_w)
	return Vector2i(base_w, base_h)


func _mark_used(used: Array, cell: Vector2i, w: int, h: int) -> void:
	for dr in h:
		for dc in w:
			used[(cell.y + dr) * _cols + (cell.x + dc)] = true


func _area_free(used: Array, cell: Vector2i, w: int, h: int) -> bool:
	if cell.x < 0 or cell.y < 0 or cell.x + w > _cols or cell.y + h > _rows:
		return false
	for dr in h:
		for dc in w:
			if bool(used[(cell.y + dr) * _cols + (cell.x + dc)]):
				return false
	return true


## 按 Button 而不是纯 ColorRect：卡片要自己吃掉鼠标，才能收到按下/拖拽起点。
func _make_card(card: Dictionary) -> void:
	var cell: Vector2i = card.get("cell", Vector2i(-1, -1))
	if cell.x < 0 or cell.y < 0:
		return
	var w := int(card.get("w", 1))
	var h := int(card.get("h", 1))
	var key := String(card.get("key", ""))
	var color: Color = card.get("color", Color(0.2, 0.2, 0.2))
	var button := Button.new()
	button.position = Vector2(float(cell.x * CELL + GAP), float(cell.y * CELL + GAP))
	button.size = Vector2(float(w * CELL - GAP * 2), float(h * CELL - GAP * 2))
	button.text = String(card.get("text", ""))
	button.clip_text = true
	button.focus_mode = Control.FOCUS_NONE
	button.add_theme_font_size_override("font_size", 11)
	button.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	button.add_theme_stylebox_override("normal", _card_style(color, 0.85))
	button.add_theme_stylebox_override("hover", _card_style(color.lightened(0.22), 0.95))
	button.add_theme_stylebox_override("pressed", _card_style(color.darkened(0.20), 1.0))
	button.add_theme_color_override("font_color", Color(0.95, 0.95, 0.92))
	button.add_theme_color_override("font_hover_color", Color(1, 1, 1))
	button.tooltip_text = String(card.get("tip", ""))
	button.gui_input.connect(_on_card_input.bind(button, card))
	button.mouse_entered.connect(_on_card_hover.bind(key, true))
	button.mouse_exited.connect(_on_card_hover.bind(key, false))
	_grid.add_child(button)


func _on_card_input(event: InputEvent, button: Button, card: Dictionary) -> void:
	if not (event is InputEventMouseButton):
		return
	var click := event as InputEventMouseButton
	if click.button_index != MOUSE_BUTTON_LEFT or not click.pressed:
		return
	_press_key = String(card.get("key", ""))
	_press_rect = button.get_global_rect()
	_press_pos = _root.get_global_mouse_position()
	_selected_key = _press_key
	_selected_gun_index = -1


func _on_card_hover(key: String, entered: bool) -> void:
	if entered:
		_hover_key = key
	elif _hover_key == key:
		_hover_key = ""


func _card_by_key(key: String) -> Dictionary:
	for card: Dictionary in _cards:
		if String(card.get("key", "")) == key:
			return card
	return {}


## 点击（没有发生拖拽）时执行卡片原动作：装附件 / 用医疗品；弹药没有动作。
func _activate_card(key: String) -> void:
	var card := _card_by_key(key)
	if card.is_empty():
		return
	var action: Callable = card.get("action", Callable())
	if action.is_valid():
		action.call()


# ================================================================ 拖拽 / 旋转

func _begin_drag() -> void:
	var card := _card_by_key(_press_key)
	if card.is_empty():
		_press_key = ""
		return
	_dragging = true
	_drag_key = String(card.get("key", ""))
	_drag_rot = int(card.get("rot", 0)) % 2
	_drag_base_w = int(card.get("base_w", 1))
	_drag_base_h = int(card.get("base_h", 1))
	_ghost.visible = true
	_refresh_ghost()


func _rotate_drag() -> void:
	if not _dragging:
		return
	if _drag_base_w == _drag_base_h:
		# 1×1 的附件旋转后没有变化，直接忽略。
		return
	_drag_rot = 1 - (_drag_rot % 2)
	_refresh_ghost()


func _drag_dims() -> Vector2i:
	return _dims_for(_drag_base_w, _drag_base_h, _drag_rot)


func _refresh_ghost() -> void:
	var dims := _drag_dims()
	_ghost.size = Vector2(dims.x * CELL, dims.y * CELL)
	var card := _card_by_key(_drag_key)
	_ghost_label.text = String(card.get("name", ""))
	_ghost.position = _root.get_global_mouse_position() - _ghost.size * 0.5


func _finish_drag() -> void:
	if not _dragging:
		return
	var key := _drag_key
	var dims := _drag_dims()
	var cell := _cell_at_pointer()
	if cell.x >= 0 and cell.y >= 0:
		# 把散装弹药拖到弹夹卡上 = 开始装填（走读条），不再只是挪格子。
		var dragged := _card_by_key(key)
		var target := _card_at_cell(cell)
		if String(dragged.get("kind", "")) == "ammo" \
				and String(target.get("kind", "")) == "mag":
			_select_mag_by_uid(String(target.get("key", "")).trim_prefix("mag:").to_int())
			_end_drag_state()
			_load_selected_mag()
			return
	if cell.x >= 0 and cell.y >= 0 and _can_drop_at(cell, dims):
		_layout[key] = {"cell": cell, "rot": _drag_rot % 2}
		_feedback = ""
	else:
		_feedback = "放不下，已退回原位"
	_end_drag_state()
	_refresh()


## 指针所在格子里已摆放的物品卡；空格返回空字典。
func _card_at_cell(cell: Vector2i) -> Dictionary:
	for card: Dictionary in _cards:
		var origin: Vector2i = card.get("cell", Vector2i(-1, -1))
		var dims := _dims_for(int(card.get("base_w", 1)), int(card.get("base_h", 1)),
			int(card.get("rot", 0)))
		if cell.x >= origin.x and cell.y >= origin.y \
				and cell.x < origin.x + dims.x and cell.y < origin.y + dims.y:
			return card
	return {}


## 按 uid 从当前武器弹匣里选中某只弹匣，供拖拽装填使用。
func _select_mag_by_uid(uid: int) -> void:
	var player := _player()
	if player == null or player.weapon == null:
		return
	for mag in player.weapon.all_magazines():
		if int(mag.get("uid", -1)) == uid:
			_selected_mag = mag
			_selected_mag_uid = uid
			return


func _end_drag_state() -> void:
	_dragging = false
	_press_key = ""
	_drag_key = ""
	_drag_rot = 0
	_drag_base_w = 1
	_drag_base_h = 1
	if _ghost != null:
		_ghost.visible = false


func _cell_at_pointer() -> Vector2i:
	var local := _grid.get_local_mouse_position()
	if local.x < 0.0 or local.y < 0.0 \
			or local.x >= float(_cols * CELL) or local.y >= float(_rows * CELL):
		return Vector2i(-1, -1)
	return Vector2i(int(floor(local.x / float(CELL))), int(floor(local.y / float(CELL))))


func _can_drop_at(cell: Vector2i, dims: Vector2i) -> bool:
	var used := _grid_used(_drag_key)
	return _area_free(used, cell, dims.x, dims.y)


func _grid_used(ignore_key: String) -> Array:
	var used: Array = []
	used.resize(_cols * _rows)
	used.fill(false)
	for card: Dictionary in _cards:
		if String(card.get("key", "")) == ignore_key:
			continue
		var cell: Vector2i = card.get("cell", Vector2i(-1, -1))
		if cell.x < 0 or cell.y < 0:
			continue
		_mark_used(used, cell, int(card.get("w", 1)), int(card.get("h", 1)))
	return used


# ================================================================ 丢弃

## G：优先丢鼠标悬停的物品，没有悬停就丢最近点击选中的物品。
## 只处理 GameState.inventory 里真实存在的物品；附件不在这里删。
func _drop_hovered_or_selected() -> void:
	# 网格卡片优先；鼠标不在卡片上时才看枪位，避免两个选中状态互相抢。
	if _hover_key == "" and _hover_gun_index >= 0:
		_drop_gun(_hover_gun_index)
		return
	var key := _hover_key
	if key == "":
		key = _selected_key
	if key == "" and _selected_gun_index >= 0:
		_drop_gun(_selected_gun_index)
		return
	if key == "":
		_feedback = "没有可丢弃的物品"
		_refresh()
		return
	var card := _card_by_key(key)
	if card.is_empty():
		_feedback = "没有可丢弃的物品"
		_refresh()
		return
	var id := String(card.get("id", ""))
	var name_text := String(card.get("name", id))
	var kind := String(card.get("kind", ""))
	if kind == "mag":
		_drop_mag(String(card.get("key", "")).trim_prefix("mag:").to_int())
		return
	if kind == "shell":
		_drop_shells(int(String(card.get("key", "")).trim_prefix("shell:").to_int()))
		return
	if kind == "optic":
		_drop_optic(id)
		return
	if kind == "attachment" or Items.is_attachment(id):
		# 已装在枪上的配件挂在 equipped_attachments 上，背包里不对应可删的库存。
		_feedback = "已装备的配件不能丢弃"
		_refresh()
		return
	if id == "" or GameState.item_count(id) <= 0:
		_feedback = "只能丢弃背包里的物品"
		_refresh()
		return
	# 弹药按整叠丢出：一发一个箱子既没用也容易满地垃圾。
	var amount := 1
	if Items.is_ammo(id):
		amount = GameState.item_count(id)
	GameState.remove_item(id, amount)
	_spawn_dropped_item(id, name_text, amount)
	_feedback = "已丢弃 %s ×%d" % [name_text, amount]
	_refresh()


## 丢出一只备用弹夹。已装填在枪上的那只不能丢，避免把枪变成空手。
func _drop_mag(uid: int) -> void:
	var player := _player()
	if player == null or player.weapon == null:
		return
	var dropped: Dictionary = player.weapon.drop_magazine(uid)
	if dropped.is_empty():
		_feedback = "已装填的弹夹不能丢弃"
		_refresh()
		return
	if _selected_mag_uid == uid:
		_selected_mag = {}
		_selected_mag_uid = -1
	var mag_def: WeaponDef = WeaponDefs.by_id(String(dropped.get("weapon_id", "")))
	var name_text := "弹夹"
	if mag_def != null:
		name_text = "%s 弹夹" % mag_def.display_name
	_spawn_dropped_item("mag", name_text, 1, dropped)
	_feedback = "已丢弃 %s（%d 发）" % [name_text, int(dropped.get("rounds", 0))]
	_refresh()


## 丢出一把霰弹枪的全部枪内备弹；箱子拾取后补回同型号霰弹枪。
func _drop_shells(weapon_index: int) -> void:
	var player := _player()
	if player == null or player.weapon == null:
		return
	var dropped: Dictionary = player.weapon.drop_shells(weapon_index)
	if dropped.is_empty():
		_feedback = "枪内没有可丢弃的散弹"
		_refresh()
		return
	var sdef := WeaponDefs.by_id(String(dropped.get("weapon_id", "")))
	var name_text := "%s 散弹" % (sdef.display_name if sdef != null else "霰弹枪")
	var count := int(dropped.get("count", 0))
	_spawn_dropped_item(String(dropped.get("ammo_id", "")), name_text, count, {}, dropped)
	_feedback = "已丢出 %s ×%d" % [name_text, count]
	_refresh()


## 丢出背包里携带的备用瞄具；地上的箱子拾取后会重新进包。
func _drop_optic(id: String) -> void:
	var name_text := String(Items.attachment_in_slot("optic", id).get("name", id))
	if not GameState.uncarry_optic(id):
		_feedback = "背包里没有这件瞄具"
		_refresh()
		return
	# 正在换的就是这件镜时，丢出后必须中断，避免箱子丢了、枪上却装上了。
	var player := _player()
	if player != null and player.weapon != null:
		player.weapon.cancel_optic_swap_if_target(id)
	_spawn_dropped_item(id, name_text)
	_feedback = "已丢弃 %s" % name_text
	_refresh()


## 丢出随身武器：至少保留一把；重建武器列表后按 id 还原其余枪的弹匣。
func _drop_gun(index: int) -> void:
	var player := _player()
	if player == null:
		return
	var def := _loadout_def(player, index)
	if def == null:
		_feedback = "枪位是空的"
		_refresh()
		return
	if player.loadout_ids.size() <= 1:
		_feedback = "至少保留一把枪"
		_refresh()
		return
	var name_text := def.display_name
	var dropped_id := player.drop_weapon(index)
	if dropped_id == "":
		_feedback = "无法丢出这把枪"
		_refresh()
		return
	if index < GameState.deployed_slot_keys.size():
		GameState.deployed_slot_keys.remove_at(index)
	if index < GameState.deployed_weapon_ids.size():
		GameState.deployed_weapon_ids.remove_at(index)
	_hover_gun_index = -1
	_selected_gun_index = -1
	_spawn_dropped_item(dropped_id, name_text)
	_feedback = "已丢出 %s" % name_text
	_refresh()


## 在玩家前方约 1.5m 生成纸箱，用一条向下射线贴地。
## mag_data 非空时按“带子弹的弹夹”生成；shell_data 非空时按霰弹备弹生成。
func _spawn_dropped_item(id: String, name_text: String, amount := 1,
		mag_data: Dictionary = {}, shell_data: Dictionary = {}) -> void:
	var player := _player()
	if player == null:
		return
	var world := player.get_parent()
	if world == null:
		return
	var forward := -player.global_transform.basis.z
	forward.y = 0.0
	if forward.length() < 0.01:
		forward = Vector3.FORWARD
	forward = forward.normalized()
	var drop_pos := player.global_position + forward * 1.5

	var space := player.get_world_3d().direct_space_state
	var query := PhysicsRayQueryParameters3D.create(
		drop_pos + Vector3.UP * 3.0, drop_pos + Vector3.DOWN * 6.0, 1)
	query.exclude = [player.get_rid()]
	var hit := space.intersect_ray(query)
	if not hit.is_empty():
		drop_pos = hit.position + Vector3.UP * 0.02
	else:
		drop_pos.y = player.global_position.y + 0.02

	var drop: Node = DROPPED_ITEM_SCRIPT.new()
	if not shell_data.is_empty():
		drop.call("setup_shells", shell_data, name_text)
	elif mag_data.is_empty():
		drop.call("setup", id, name_text, amount)
	else:
		drop.call("setup_mag", mag_data, name_text)
	world.add_child(drop)
	if drop is Node3D:
		(drop as Node3D).global_position = drop_pos


# ================================================================ 弹匣 / 物品操作

## 弹匣已经改为网格物品：这里只同步选中项和说明文字，不再单独列清单。
func _refresh_mag_list() -> void:
	var player := _player()
	if player == null or player.weapon == null:
		_mag_info.text = ""
		_selected_mag = {}
		_selected_mag_uid = -1
		return
	# 装填中保留“装填中…”这行，避免拖动整理时被余弹信息覆盖。
	if player.weapon.is_filling_mag():
		return

	var selected: Dictionary = {}
	for mag in player.weapon.all_magazines():
		if int(mag.get("uid", -1)) == _selected_mag_uid:
			selected = mag
			break
	if selected.is_empty():
		_selected_mag = {}
		_selected_mag_uid = -1
	else:
		_selected_mag = selected

	if _selected_mag.is_empty():
		_mag_info.text = "在物品栏点选弹夹"
		_mag_info.add_theme_color_override("font_color", Color(0.58, 0.6, 0.56))
	else:
		var ammo_id := String(_selected_mag.get("ammo_id", ""))
		var ammo_name := String(Items.ammo_def(ammo_id).get("name", ammo_id))
		_mag_info.text = "%s\n%d/%d 发 · 背包散装弹药 %d" % [
			ammo_name, int(_selected_mag.get("rounds", 0)),
			int(_selected_mag.get("capacity", 0)), GameState.item_count(ammo_id)]
		_mag_info.add_theme_color_override("font_color", Color(0.9, 0.91, 0.86))


func _select_mag(mag: Dictionary) -> void:
	_selected_mag = mag
	_selected_mag_uid = int(mag.get("uid", -1))
	_feedback = ""
	_refresh()


## 从背包散装弹药里把选中的弹匣补满。进度交给 WeaponController 推进：
## 关掉背包后仍会继续装填，只有中弹/丢失弹夹才会中断。
func _load_selected_mag() -> void:
	var player := _player()
	if player == null or player.weapon == null or _selected_mag.is_empty():
		return
	if player.weapon.is_filling_mag():
		return
	var ammo_id := String(_selected_mag.get("ammo_id", ""))
	var need := int(_selected_mag.get("capacity", 0)) - int(_selected_mag.get("rounds", 0))
	var stock := GameState.item_count(ammo_id)
	if need <= 0:
		_feedback = "弹夹已经满了"
		_refresh()
		return
	if stock <= 0:
		_feedback = "没有可装入的散装弹药"
		_refresh()
		return
	if not player.weapon.begin_mag_fill(_selected_mag):
		_feedback = "无法开始装填"
		_refresh()
		return
	_mag_progress.value = 0.0
	_mag_progress.visible = true
	_mag_info.text = "装填中…"
	_was_filling_mag = true


## 把选中弹匣里的子弹全部退回背包，弹匣留在清单里变空。
func _unload_selected_mag() -> void:
	var player := _player()
	if player == null or player.weapon == null or _selected_mag.is_empty():
		return
	if player.weapon.is_filling_mag():
		_feedback = "装填中，先等装完"
		_refresh()
		return
	var taken := player.weapon.unload_mag_rounds(_selected_mag)
	_feedback = "取出 %d 发" % taken if taken > 0 else "弹夹已经空了"
	_refresh()


## 背包里点医疗品直接使用。投掷物不进这条路径：它们要按 G 蓄力投出。
func _use_consumable(id: String) -> void:
	var player := _player()
	if player == null:
		return
	var name_text := String(Items.consumable(id).get("name", id))
	if id == "grenade" or id == "smoke" or id == "flash" or id == "impact":
		_feedback = "%s 按 G 投出" % name_text
	elif player.use_medical(id):
		# 关掉背包才能看到 HUD 底部的读条；读条本身不依赖暂停。
		close()
		return
	else:
		_feedback = "无法使用 %s（正在包扎或已无库存）" % name_text
	_refresh()


## 点背包里的备用瞄具：开始耗时更换，然后自动关背包让 HUD 进度条可见。
func _on_carried_optic(aid: String) -> void:
	var player := _player()
	if player == null or player.weapon == null:
		return
	var error: String = player.weapon.begin_optic_swap(aid)
	if error != "":
		_feedback = error
		_refresh()
		return
	close()


func _on_attachment(aid: String) -> void:
	var player := _player()
	var weapon_id := _current_weapon_id(player)
	if weapon_id == "":
		return
	var attach := Items.attachment(aid)
	if attach.is_empty():
		return
	var slot := String(attach.get("slot", ""))
	if not Items.attachment_allowed(aid, weapon_id, slot):
		_feedback = "该枪不能安装 %s" % attach.get("name", aid)
		_refresh()
		return
	if GameState.equip_attachment(weapon_id, slot, aid):
		_feedback = "%s 已装到 %s" % [attach.get("name", aid),
			Items.SLOT_NAME.get(slot, slot)]
	else:
		_feedback = "无法安装 %s" % attach.get("name", aid)
	_refresh()


# ================================================================ 绘制与装箱

func _draw_grid() -> void:
	for r in _rows:
		for c in _cols:
			var x := float(c * CELL + GAP)
			var y := float(r * CELL + GAP)
			_grid.draw_rect(Rect2(x, y, CELL - GAP * 2.0, CELL - GAP * 2.0),
				Color(0.10, 0.11, 0.12, 0.85))
	for c in range(0, _cols + 1, 2):
		_grid.draw_line(Vector2(c * CELL, 0.0), Vector2(c * CELL, _rows * CELL),
			Color(0.30, 0.29, 0.25, 0.55), 1.0)
	for r in range(0, _rows + 1, 2):
		_grid.draw_line(Vector2(0.0, r * CELL), Vector2(_cols * CELL, r * CELL),
			Color(0.30, 0.29, 0.25, 0.55), 1.0)


## 简易货架式装箱：从左到右、从上到下找第一个放得下的位置。
func _pack(used: Array, w: int, h: int) -> Vector2i:
	for r in _rows - h + 1:
		for c in _cols - w + 1:
			var ok := true
			for dr in h:
				for dc in w:
					if bool(used[(r + dr) * _cols + (c + dc)]):
						ok = false
						break
				if not ok:
					break
			if ok:
				for dr in h:
					for dc in w:
						used[(r + dr) * _cols + (c + dc)] = true
				return Vector2i(c, r)
	return Vector2i(-1, -1)


func _card_style(color: Color, alpha: float) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = Color(color.r, color.g, color.b, alpha)
	style.border_color = Color(minf(color.r + 0.18, 1.0), minf(color.g + 0.18, 1.0),
		minf(color.b + 0.18, 1.0), 0.9)
	style.set_border_width_all(1)
	return style

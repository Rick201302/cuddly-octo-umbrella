extends CanvasLayer

## 背包界面（TAB 开关）。
##
## 作为 autoload 常驻：main.gd 不创建它，自己盖在全屏最上层。
## 打开时不暂停游戏：整理背包的同时敌人仍在逼近，不能把它当安全屋。
##
## 左侧是三个专属枪位（两个主武器位 + 一个手枪位），右侧是胸挂决定的 W×H 背包网格。
## 网格里的物品占 w×h 格，可左键拖动、按 R 或右键旋转 90°；格子按胸挂模板分快速槽/主仓隔断，
## 越界、跨隔断、类别不符或重叠都会被拒绝。拖到网格外 = 收回物资库（不携带）。
## 网格摆放由 InventoryModel 统一维护并序列化；放不下的物资归入「未携带」，部署前会被拦下。
## 卡片顶部色条区分类别；拖拽时网格实时预览落点可否放置；背包打开时按 G 丢弃悬停物品。
## 「一键整理」按类别重排；布局存 user://inventory_layout.json，重启不丢，旧版布局自动迁移。

const DROPPED_ITEM_SCRIPT := preload("res://scripts/items/dropped_item.gd")
const TacticalUIScript := preload("res://scripts/ui/tactical_ui.gd")
const InventoryModelScript := preload("res://scripts/game/inventory_model.gd")

var _cols := 5
var _rows := 4
## 胸挂模板决定的固定行数；不再自动向下扩行，放不下的物资计入「未携带」并拦住部署。
var _base_rows := 4
var _grid_scroll: ScrollContainer
const CELL := 56
const GAP := 2
const DRAG_THRESHOLD := 6.0
const LAYOUT_PATH := "user://inventory_layout.json"

## 卡片顶部色条：按类别着色，扫一眼就能分出医疗/弹药/配件。
const KIND_COLOR := {
	"attachment": Color(0.42, 0.55, 0.72, 1.0),
	"optic": Color(0.30, 0.68, 0.75, 1.0),
	"mag": Color(0.58, 0.62, 0.68, 1.0),
	"shell": Color(0.78, 0.62, 0.30, 1.0),
	"ammo": Color(0.78, 0.62, 0.30, 1.0),
	"consumable": Color(0.75, 0.32, 0.32, 1.0),
	"mission": Color(0.96, 0.71, 0.24, 1.0),
	"equipment": Color(0.38, 0.62, 0.42, 1.0),
	"deployable": Color(0.38, 0.62, 0.42, 1.0),
	"weapon": Color(0.66, 0.46, 0.32, 1.0),
}
## 一键整理的类别顺序：武器在前，配件/瞄具随后，任务道具压底。
const KIND_ORDER := {
	"weapon": 0, "attachment": 1, "optic": 2, "mag": 3, "shell": 4, "ammo": 5,
	"consumable": 6, "equipment": 7, "deployable": 8, "mission": 9,
}
var _sort_next := false

## 三个配装位：两个主武器位 + 一个手枪位，与 Player.loadout_ids 的下标一一对应。
const LOADOUT_KEYS := ["large1", "large2", "sidearm"]
const SLOT_LABEL := {"large1": "主武器 1", "large2": "主武器 2", "sidearm": "手枪位"}

var _is_open := false
var _root: Control
var _panel: PanelContainer
var _equip_box: VBoxContainer
var _grid: Control
var _grid_scale_label: Label
var _subtitle: Label
var _footer: Label
## 底部说明区：悬停/选中物品的名字、类别和属性。
var _detail_name: Label
var _detail_meta: Label
var _detail_desc: Label
var _feedback := ""
# 弹匣清单与当前选中的弹匣。背包打开时游戏暂停，可以慢慢整理子弹。
var _mag_info: Label
var _mag_progress: ProgressBar
var _selected_mag: Dictionary = {}
var _selected_mag_uid := -1
# 装弹进度由 WeaponController 推进，背包只是显示端；关掉界面不会中断。
var _was_filling_mag := false

# 网格数据模型：唯一真源是 _model 的格子摆放；_layout 仅留作旧脚本/旧布局迁移读取。
var _model = InventoryModelScript.new()
var _deploy_error_text := ""                # 最近一次部署校验失败原因
var _layout: Dictionary = {}
var _pending_extra_layout: Dictionary = {}   # 旧布局里 UI 专属卡（配件/瞄具/弹匣/霰弹）的落点
var _pending_extra_stash: Dictionary = {}    # 旧布局里暂存在物资库的 UI 专属卡
var _pending_legacy_items: Dictionary = {}   # v1 旧布局：库存物品 id → {cell,rot}
var _loaded_grid_raw: Variant = null         # 从磁盘读出的 v2 grid，等库存加载后再灌进模型
var _capacity_label: Label
var _zone_label: Label
var _cards: Array[Dictionary] = []
var _selected_key := ""
var _hover_key := ""
# 枪位也可以按 G 丢弃；网格卡片和枪位分开记悬停/选中，避免互相覆盖。
var _hover_gun_index := -1
var _selected_gun_index := -1
# 旧存档补发只在打开背包时跑一次：每次刷新都补会把刚丢弃/刚装枪的配件又变回来。
var _legacy_restock_done := false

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
	_load_layout()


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
				if _grid != null:
					_grid.queue_redraw()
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


## 网格尺寸与隔断由当前胸挂模板决定（见 inventory_model.gd RIG_TEMPLATES）。
## 每次打开先把 GameState 的真实库存同步进模型，再按当前胸挂重排；不再自动扩行。
func _apply_rig_grid() -> void:
	var rig := GameState.rig_id
	if not _model.RIG_TEMPLATES.has(rig):
		rig = "rig_none"
	_model.replace_counts(GameState.inventory.duplicate(true))
	if _loaded_grid_raw != null:
		_model.load_grid_dict(_loaded_grid_raw)
		_loaded_grid_raw = null
		if _model.current_rig() != rig:
			_model.set_rig(rig)
		else:
			_model.reconcile(rig)
	else:
		_model.reconcile(rig)
		if not _pending_legacy_items.is_empty():
			# v1 旧布局迁移：格子换算到当前胸挂的分区里，放不下的交给 reconcile 自动找位。
			for id in _pending_legacy_items.keys():
				var entry: Dictionary = _pending_legacy_items[id]
				var cell: Vector2i = entry.get("cell", Vector2i(-1, -1))
				var rot := int(entry.get("rot", 0)) % 2
				_model.place(String(id), cell, rot)
			_pending_legacy_items.clear()
			_model.reconcile(rig)
	var size := _model.grid_size()
	_cols = size.x
	_rows = size.y
	_base_rows = size.y
	_update_grid_size()


## 部署前校验入口（deploy_screen 调用）：同步库存 → 按当前胸挂整理 → 仍有放不下的物资则阻止部署。
func validate_deploy() -> bool:
	var rig := GameState.rig_id
	if not _model.RIG_TEMPLATES.has(rig):
		rig = "rig_none"
	_model.replace_counts(GameState.inventory.duplicate(true))
	_model.reconcile(rig)
	var res: Dictionary = _model.deploy_check()
	var size := _model.grid_size()
	_cols = size.x
	_rows = size.y
	_base_rows = size.y
	_update_grid_size()
	if not bool(res.get("ok", false)):
		var names: Array[String] = []
		for raw_id in (res.get("unfit", []) as Array):
			var id := String(raw_id)
			var def: Dictionary = Items.item(id)
			var nm := String(def.get("name", id))
			if nm == "":
				nm = GearDefs.display_name(id)
			if not names.has(nm):
				names.append(nm)
		_deploy_error_text = "背包放不下：%s" % "、".join(names)
		_feedback = _deploy_error_text
		return false
	# 武器负重上限：AA-12 这类极重枪单独已贴近上限，再带第二把枪会超预算被拦。
	# _deploy 已先 _sync_deployed_weapons()，此处 deployed_weapon_ids 即本趟选择。
	var wids: Array = GameState.deployed_weapon_ids.duplicate()
	if Loadout.weapon_overweight(wids):
		_deploy_error_text = "武器超重：%.1fkg 超过上限 %.1fkg，卸下另一把枪" % [Loadout.weapon_weight_of(wids), Loadout.WEAPON_WEIGHT_CAP]
		_feedback = _deploy_error_text
		return false
	_deploy_error_text = ""
	return true


## 最近一次部署校验失败的原因（空串表示通过），供部署页提示行显示。
func deploy_error_text() -> String:
	return _deploy_error_text


## 当前胸挂的快速槽与主仓说明。
func _zone_summary() -> String:
	var quick_names: Array[String] = []
	var main_desc := ""
	for raw in _model.zones():
		var z: Dictionary = raw
		if bool(z.get("quick", false)):
			quick_names.append("%s %d×%d" % [String(z.get("name", z.get("id", "槽"))),
				int(z.get("w", 0)), int(z.get("h", 0))])
		else:
			main_desc = "%s %d×%d" % [String(z.get("name", "主仓")),
				int(z.get("w", 0)), int(z.get("h", 0))]
	var tpl: Dictionary = _model.rig_template(_model.current_rig())
	var quick_desc := " / ".join(quick_names) if not quick_names.is_empty() else "无"
	return "胸挂：%s　快速槽：%s　%s" % [String(tpl.get("name", _model.current_rig())),
		quick_desc, main_desc]


## 卡片 key → 模型里的物品 key：库存物品直接用 id；UI 专属卡保留带前缀的 key。
func _model_key(card_key: String) -> String:
	if card_key.begins_with("att:") or card_key.begins_with("optic:") \
			or card_key.begins_with("mag:") or card_key.begins_with("shell:") \
			or card_key.begins_with("gun:"):
		return card_key
	for prefix in ["gear:", "deploy:", "mission:", "use:", "ammo:"]:
		if card_key.begins_with(prefix):
			return card_key.substr(prefix.length())
	return card_key


func _is_extra_key(key: String) -> bool:
	return key.begins_with("att:") or key.begins_with("optic:") \
		or key.begins_with("mag:") or key.begins_with("shell:") \
		or key.begins_with("gun:")


func _update_grid_size() -> void:
	if _grid != null:
		_grid.custom_minimum_size = Vector2(_cols * CELL, _rows * CELL)
		_grid.queue_redraw()
	if _grid_scroll != null:
		# 网格宽度必须计入面板最小宽度：横向不滚动，最后一列不能被裁掉。
		# 高度封顶 10.5 行：物品多到放不下时在网格内部纵向滚动，面板不顶出屏幕。
		_grid_scroll.custom_minimum_size = Vector2(_cols * CELL + 14,
			minf(_rows * CELL, 588.0))
	if _grid_scale_label != null:
		_grid_scale_label.text = "%d×%d" % [_cols, _rows]


func open() -> void:
	_restock_legacy_attachments()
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
		_mag_info.add_theme_color_override("font_color", TacticalUIScript.TEXT_PRIMARY)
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
	_root.theme = TacticalUIScript.get_theme()
	add_child(_root)

	var dim := ColorRect.new()
	dim.color = TacticalUIScript.BG_DIM
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	# 挡板必须 STOP：点在卡片之间的空隙上不能穿透到游戏里。
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	_root.add_child(dim)

	# 面板不再写死 920×700：放进居中容器，让内容自己撑开尺寸。
	# 胸挂越大网格越宽，面板跟着长，最后一列卡片不会被切掉，也不会留下大片死区。
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(center)

	_panel = PanelContainer.new()
	_panel.mouse_filter = Control.MOUSE_FILTER_STOP
	# 和主菜单/部署台同一套皮肤：深色面板 + 1px 冷灰描边。
	_panel.add_theme_stylebox_override("panel",
		TacticalUIScript.make_box(TacticalUIScript.SURFACE,
			TacticalUIScript.BORDER, 0, 1, 0, 0))
	center.add_child(_panel)

	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 24)
	margin.add_theme_constant_override("margin_right", 24)
	margin.add_theme_constant_override("margin_top", 20)
	margin.add_theme_constant_override("margin_bottom", 16)
	_panel.add_child(margin)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 10)
	margin.add_child(box)

	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 12)
	box.add_child(head)

	var title := Label.new()
	title.text = "装备与物资"
	title.add_theme_font_size_override("font_size", 26)
	title.add_theme_color_override("font_color", TacticalUIScript.TEXT_PRIMARY)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(title)

	_subtitle = Label.new()
	_subtitle.add_theme_font_size_override("font_size", 12)
	_subtitle.add_theme_color_override("font_color", TacticalUIScript.TEXT_DIM)
	_subtitle.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	head.add_child(_subtitle)

	var separator := ColorRect.new()
	separator.color = TacticalUIScript.ACCENT_DIM
	separator.custom_minimum_size = Vector2(0, 1)
	box.add_child(separator)

	var columns := HBoxContainer.new()
	columns.add_theme_constant_override("separation", 18)
	columns.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.add_child(columns)

	# --- 左：枪位 + 装备信息 ---
	var left := VBoxContainer.new()
	left.custom_minimum_size = Vector2(240, 0)
	left.add_theme_constant_override("separation", 8)
	columns.add_child(left)
	left.add_child(_section_label("装备槽"))

	_equip_box = VBoxContainer.new()
	_equip_box.add_theme_constant_override("separation", 6)
	left.add_child(_equip_box)

	# 弹匣不再单独占一块清单：它们作为物品卡进右侧网格，点选后再装/退弹。
	_mag_info = _equip_label("", true)
	_mag_info.add_theme_color_override("font_color", TacticalUIScript.TEXT_DIM)
	_mag_info.custom_minimum_size = Vector2(240, 18)
	_mag_info.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	left.add_child(TacticalUIScript.hline(TacticalUIScript.TEXT_FAINT))
	left.add_child(_mag_info)

	var mag_actions := HBoxContainer.new()
	mag_actions.add_theme_constant_override("separation", 8)
	left.add_child(mag_actions)
	var load_button := Button.new()
	load_button.text = "装入子弹"
	load_button.custom_minimum_size = Vector2(116, 32)
	load_button.pressed.connect(_load_selected_mag)
	mag_actions.add_child(load_button)
	var unload_button := Button.new()
	unload_button.text = "取出子弹"
	unload_button.custom_minimum_size = Vector2(116, 32)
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
	var grid_head := HBoxContainer.new()
	grid_head.add_theme_constant_override("separation", 10)
	right.add_child(grid_head)
	grid_head.add_child(_section_label("背包"))
	var tidy := Button.new()
	tidy.text = "一键整理"
	tidy.custom_minimum_size = Vector2(76, 24)
	tidy.add_theme_font_size_override("font_size", 11)
	tidy.pressed.connect(_auto_arrange)
	grid_head.add_child(tidy)
	var grid_scale := Label.new()
	grid_scale.text = "%d×%d" % [_cols, _rows]
	grid_scale.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	grid_scale.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	grid_scale.add_theme_font_size_override("font_size", 11)
	grid_scale.add_theme_color_override("font_color", TacticalUIScript.TEXT_FAINT)
	grid_head.add_child(grid_scale)
	_grid_scale_label = grid_scale

	# 网格放进滚动容器：物品多时向下扩行；横向永不滚动，宽度由面板跟到底。
	_grid_scroll = ScrollContainer.new()
	_grid_scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_grid_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	_grid_scroll.custom_minimum_size = Vector2(_cols * CELL + 14,
		minf(_rows * CELL, 588.0))
	right.add_child(_grid_scroll)

	_grid = Control.new()
	_grid.custom_minimum_size = Vector2(_cols * CELL, _rows * CELL)
	_grid.mouse_filter = Control.MOUSE_FILTER_PASS
	_grid.draw.connect(_draw_grid)
	_grid_scroll.add_child(_grid)

	_zone_label = Label.new()
	_zone_label.add_theme_font_size_override("font_size", 11)
	_zone_label.add_theme_color_override("font_color", TacticalUIScript.TEXT_DIM)
	_zone_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	right.add_child(_zone_label)
	_capacity_label = Label.new()
	_capacity_label.add_theme_font_size_override("font_size", 11)
	_capacity_label.add_theme_color_override("font_color", TacticalUIScript.TEXT_MUTED)
	_capacity_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	right.add_child(_capacity_label)

	# --- 底：悬停/选中物品的说明 + 操作反馈 ---
	box.add_child(TacticalUIScript.hline(TacticalUIScript.TEXT_FAINT))
	var info_head := HBoxContainer.new()
	info_head.add_theme_constant_override("separation", 10)
	box.add_child(info_head)
	_detail_name = Label.new()
	_detail_name.text = "未选择物品"
	_detail_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_detail_name.add_theme_font_size_override("font_size", 16)
	_detail_name.add_theme_color_override("font_color", TacticalUIScript.TEXT_PRIMARY)
	info_head.add_child(_detail_name)
	_detail_meta = Label.new()
	_detail_meta.add_theme_font_size_override("font_size", 11)
	_detail_meta.add_theme_color_override("font_color", TacticalUIScript.TEXT_DIM)
	_detail_meta.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	info_head.add_child(_detail_meta)

	_detail_desc = Label.new()
	_detail_desc.text = ""
	_detail_desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	# 固定两行高：悬停不同物品时说明文字长短不一会让整个面板跳高跳矮。
	_detail_desc.custom_minimum_size = Vector2(0, 36)
	_detail_desc.max_lines_visible = 2
	_detail_desc.clip_text = true
	_detail_desc.add_theme_font_size_override("font_size", 12)
	_detail_desc.add_theme_color_override("font_color", TacticalUIScript.TEXT_MUTED)
	box.add_child(_detail_desc)

	_footer = Label.new()
	_footer.add_theme_font_size_override("font_size", 11)
	_footer.add_theme_color_override("font_color", TacticalUIScript.TEXT_DIM)
	box.add_child(_footer)

	# 拖拽 ghost：最后加进 _root，保证盖在面板和网格之上。
	_ghost = ColorRect.new()
	_ghost.color = Color(TacticalUIScript.ACCENT.r, TacticalUIScript.ACCENT.g,
		TacticalUIScript.ACCENT.b, 0.22)
	_ghost.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ghost.visible = false
	_root.add_child(_ghost)
	_ghost_label = Label.new()
	_ghost_label.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_ghost_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_ghost_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_ghost_label.add_theme_font_size_override("font_size", 11)
	_ghost_label.add_theme_color_override("font_color", TacticalUIScript.TEXT_PRIMARY)
	_ghost_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ghost.add_child(_ghost_label)


func _section_label(text: String) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", 15)
	label.add_theme_color_override("font_color", TacticalUIScript.TEXT_PRIMARY)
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

	# 用能真正显示出来的堆数：inventory.size() 把目录里查不到的孤儿 id 也算进去了，
	# 于是副标题写着「物资 7」、网格里只有 5 张卡。
	_subtitle.text = "配件 %d　·　物资 %d" % [
		GameState.equipped_attachments.size(), GameState.inventory_stack_count()]
	# 底部只显示实际操作反馈，不再常驻「R 旋转 / G 丢弃 / 按键关闭」等开场操作提示。
	_footer.text = _feedback
	_restyle_cards()
	_refresh_details()


func _refresh_equipment(player: Player) -> void:
	for i in range(LOADOUT_KEYS.size()):
		var def := _loadout_def(player, i)
		var slot_key := _slot_key_at(i)
		var small := slot_key == "sidearm"
		var held := player != null and player.weapon != null and player.weapon.index == i
		var slot := Control.new()
		# 三个枪位同宽：手枪位只矮一点，不再缩成 160 宽的小方块。
		slot.custom_minimum_size = Vector2(240, 56) if small else Vector2(240, 64)
		slot.mouse_filter = Control.MOUSE_FILTER_STOP
		slot.draw.connect(_draw_weapon_slot.bind(slot, def, held, small))
		slot.resized.connect(slot.queue_redraw)
		slot.gui_input.connect(_on_slot_input.bind(i, def))
		slot.mouse_entered.connect(_on_gun_slot_hover.bind(i, true))
		slot.mouse_exited.connect(_on_gun_slot_hover.bind(i, false))
		_equip_box.add_child(slot)

	GameState.sync_plate_from_legacy()
	var lo := GameState.player_loadout
	_equip_box.add_child(TacticalUIScript.hline(TacticalUIScript.TEXT_FAINT))

	var plate := Items.plate(lo.plate_id)
	var plate_name := String(plate.get("name", "无插板"))
	if lo.plate_parts.is_empty():
		_equip_box.add_child(_kv_row("防弹插板", plate_name, true))
	else:
		# 分部位：第一行说"是什么"，第二行说"每个部位还剩几块"，别在 240 宽里挤成一团。
		var material_name := String(
			Items.plate_material(lo.plate_material).get("name", ""))
		var level_name := String(Items.plate_level(lo.plate_level).get("name", ""))
		_equip_box.add_child(_kv_row("防弹插板", "%s %s ×%d" % [
			material_name, level_name, lo.plate_parts.size()], false))
		var parts_text: Array[String] = []
		for part: String in lo.plate_slots():
			# 新装载系统一个部位可能叠多块，旧系统一部位一块：
			# 有 part_count/part_intact 就用，没有就按"一块，看 plate_hp"兜底。
			var count := 1
			if lo.has_method("part_count"):
				count = int(lo.call("part_count", part))
			if count <= 0:
				continue
			var intact := 1 if lo.plate_hp(part) > 0.0 else 0
			if lo.has_method("part_intact"):
				intact = int(lo.call("part_intact", part))
			parts_text.append("%s %d/%d" % [_plate_part_short(part), intact, count])
		if not parts_text.is_empty():
			_equip_box.add_child(_kv_row("", "　".join(parts_text), true))

	_equip_box.add_child(_kv_row("头盔", GameState.helmet_label(),
		lo.helmet_id == "helmet_none" and lo.helmet_level == 0))

	# 头盔配件在背包里直接卸下；它们属于部署配置，不回收到背包格子。
	var mask := Items.mask_def(lo.mask_id)
	_equip_box.add_child(_detachable_row("面罩", String(mask.get("name", "无")),
		lo.mask_id == "mask_none", _detach_mask))
	var headset := Items.headset_def(lo.headset_id)
	_equip_box.add_child(_detachable_row("耳机", String(headset.get("name", "无")),
		lo.headset_id == "headset_none", _detach_headset))

	var rig := Items.gear(GameState.rig_id)
	var rig_name := String(rig.get("name", "无")) if not rig.is_empty() else "无"
	_equip_box.add_child(_kv_row("胸挂", rig_name, rig.is_empty()))

	if player != null and player.weapon != null and player.weapon.def != null:
		var w := player.weapon
		var spare_text := "备弹 %d 发" % w.reserve if w.def.shell_reload \
			else "备用 %d 弹夹" % w.spare_magazines()
		_equip_box.add_child(_kv_row("当前弹夹",
			"%d 发 · %s" % [w.ammo, spare_text], false))
		var optic_name := String(Items.attachment_in_slot("optic", w.def.optic).get(
			"name", w.def.optic))
		_equip_box.add_child(_kv_row("当前瞄具", optic_name, false))


func _detach_mask() -> void:
	GameState.set_mask("mask_none")
	_refresh()


func _detach_headset() -> void:
	GameState.set_headset("headset_none")
	_refresh()


## 左侧枪位：程序化线条图标 + 武器名 + 手持标记。点击仍然切换武器。
func _draw_weapon_slot(slot: Control, def: WeaponDef, held: bool, small: bool) -> void:
	var slot_size := slot.size
	# 手持槽用琥珀色实底（主菜单"选中项"的语言），其余槽是深色卡片。
	var bg := TacticalUIScript.SURFACE_PRESSED if held else TacticalUIScript.SURFACE_CARD
	var border := TacticalUIScript.ACCENT if held else TacticalUIScript.BORDER_SUBTLE
	slot.draw_rect(Rect2(Vector2.ZERO, slot_size), bg)
	slot.draw_rect(Rect2(Vector2(0.5, 0.5), slot_size - Vector2.ONE), border, false, 1.0)

	var font := slot.get_theme_default_font()
	var icon_color := TacticalUIScript.ACCENT_HOVER if held \
		else TacticalUIScript.TEXT_MUTED
	if def == null:
		if font != null:
			var empty_text := "空"
			var empty_size := font.get_string_size(empty_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 14)
			slot.draw_string(font, Vector2((slot_size.x - empty_size.x) * 0.5,
				slot_size.y * 0.5 + 5.0), empty_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 14,
				TacticalUIScript.TEXT_FAINT)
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
		TacticalUIScript.ACCENT_HOVER if held else TacticalUIScript.TEXT_PRIMARY)
	if held:
		slot.draw_string(font, Vector2(slot_size.x - held_width - 8.0, text_y), held_text,
			HORIZONTAL_ALIGNMENT_LEFT, -1, 11, TacticalUIScript.ACCENT_HOVER)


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
		TacticalUIScript.TEXT_DIM if dim else TacticalUIScript.TEXT_PRIMARY)
	label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	label.custom_minimum_size = Vector2(232, 0)
	return label


## 左列统一样式：固定 52px 的灰色标签列 + 白色值。值太长时自动换行到下一行，
## 不再像以前那样把整句塞进一个全角冒号里。
func _kv_row(label_text: String, value_text: String, dim: bool) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 8)
	var key := Label.new()
	key.text = label_text
	key.custom_minimum_size = Vector2(52, 0)
	key.add_theme_font_size_override("font_size", 11)
	key.add_theme_color_override("font_color", TacticalUIScript.TEXT_DIM)
	row.add_child(key)
	var value := Label.new()
	value.text = value_text
	value.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	value.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	value.add_theme_font_size_override("font_size", 12)
	value.add_theme_color_override("font_color",
		TacticalUIScript.TEXT_FAINT if dim else TacticalUIScript.TEXT_PRIMARY)
	row.add_child(value)
	return row


## 可卸下的头盔配件：键值行右侧挂一个 44×20 的小按钮，只在不为空时出现。
func _detachable_row(label_text: String, value_text: String, dim: bool,
		action: Callable) -> HBoxContainer:
	var row := _kv_row(label_text, value_text, dim)
	if not dim:
		var btn := Button.new()
		btn.text = "卸下"
		btn.custom_minimum_size = Vector2(44, 20)
		btn.add_theme_font_size_override("font_size", 11)
		btn.pressed.connect(action)
		row.add_child(btn)
	return row


## 插板部位的短名：240 宽里"胸 1/1 背 1/1"能排一行，写"胸部"就换行了。
## 认不出的部位直接显示原文，不影响功能。
func _plate_part_short(part: String) -> String:
	match part:
		"chest": return "胸"
		"back": return "背"
		"left_side": return "左肋"
		"right_side": return "右肋"
		"shoulders": return "肩"
		"groin": return "腹"
		"upper_arms": return "臂"
		"thighs": return "腿"
		"knees": return "膝"
	return part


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
	var attach_col := Color(0, 0, 0)
	var medical_col := Color(0, 0, 0)
	var ammo_col := Color(0, 0, 0)
	var mission_col := Color(0, 0, 0)

	var player := _player()
	var current_id := _current_weapon_id(player)

	var cards: Array[Dictionary] = []
	var attach_index := 0
	# 塔科夫语义：配件是库存实体，真相源是 item_count（buy_item 已 add_item）。
	# 装上枪时 remove_item、卸下时 add_item；equipped_attachments 只保留“买断权”。
	# 旧存档补发在 open() 里一次性完成（_restock_legacy_attachments），不在每次刷新里跑。
	for raw_attach in Items.all_attachments():
		var attach: Dictionary = raw_attach
		var aid := String(attach.get("id", ""))
		var slot := String(attach.get("slot", ""))
		# 瞄具走下面的 optic 卡通道（carried_optics + 库存），不在这里重复出卡。
		if slot == "optic" or aid == Items.default_attachment(slot):
			continue
		var acount := GameState.item_count(aid)
		if acount <= 0:
			continue
		attach_index += 1
		var active := current_id != "" and GameState.get_attachment(current_id, slot) == aid
		var mark := "●" if active else ""
		var asize := _item_size("attachment", aid, attach)
		cards.append({
			"key": "att:%d:%s" % [attach_index, aid],
			"id": aid,
			"kind": "attachment",
			"name": String(attach.get("name", aid)),
			"base_w": asize.x, "base_h": asize.y,
			"text": String(attach.get("name", "")).substr(0, 3) + mark,
			"color": attach_col,
			"action": _on_attachment.bind(aid),
		})

	# 手持道具与部署物：已经在背包里就直接当格子物品，点一下切换到它/设为默认。
	# 尺寸统一由 _item_size 决定：盾牌 2×2、断线钳 2×1、测距仪 1×1。
	for item_id in GearDefs.equipment_ids():
		var gid := String(item_id)
		var gcount := GameState.item_count(gid)
		if gcount <= 0:
			continue
		var gname := GearDefs.display_name(gid)
		var gsize := _item_size("equipment", gid)
		cards.append({
			"key": "gear:%s" % gid,
			"id": gid,
			"kind": "equipment",
			"name": gname,
			"base_w": gsize.x, "base_h": gsize.y,
			"text": "%s ×%d" % [gname, gcount],
			"color": Color(0, 0, 0),
			"mark": GameState.equipped_equipment == gid,
			"action": _equip_from_inventory.bind(gid),
		})
	for item_id in GearDefs.deployable_ids():
		var did := String(item_id)
		var dcount := GameState.item_count(did)
		if dcount <= 0:
			continue
		var dname := GearDefs.display_name(did)
		var dsize := _item_size("deployable", did)
		cards.append({
			"key": "deploy:%s" % did,
			"id": did,
			"kind": "deployable",
			"name": dname,
			"base_w": dsize.x, "base_h": dsize.y,
			"text": "%s ×%d" % [dname, dcount],
			"color": Color(0, 0, 0),
			"action": _select_deployable.bind(did),
		})

	# 备用瞄具：carried_optics（局内换镜通道）与库存实体取并集出卡。
	# 塔科夫语义：付费镜买断后是库存件，装上枪 remove_item、拆下 add_item；
	# 旧存档补发在 open() 里一次性完成（_restock_legacy_attachments），不在每次刷新里跑。
	var optic_col := Color(0, 0, 0)
	var optic_ids: Array[String] = []
	for raw_oid in GameState.carried_optics:
		var oid := String(raw_oid)
		if not optic_ids.has(oid):
			optic_ids.append(oid)
	for raw_optic in Items.optics():
		var optic_def: Dictionary = raw_optic
		var oid := String(optic_def.get("id", ""))
		if int(optic_def.get("price", 0)) <= 0:
			continue
		if GameState.item_count(oid) <= 0:
			continue
		if not optic_ids.has(oid):
			optic_ids.append(oid)
	for oid in optic_ids:
		var optic := Items.attachment_in_slot("optic", oid)
		if optic.is_empty():
			continue
		var osize := _item_size("optic", oid)
		cards.append({
			"key": "optic:%s" % oid,
			"id": oid,
			"kind": "optic",
			"name": String(optic.get("name", oid)),
			"base_w": osize.x, "base_h": osize.y,
			"text": String(optic.get("name", oid)),
			"color": optic_col,
			"action": _on_carried_optic.bind(oid),
		})

	# 弹匣作为网格物品出现：点卡片选中，再用左下角按钮装/退弹。
	if player != null and player.weapon != null:
		for mag in player.weapon.all_magazines():
			var mag_uid := int(mag.get("uid", -1))
			var mag_def: WeaponDef = WeaponDefs.by_id(String(mag.get("weapon_id", "")))
			var mag_name := mag_def.display_name if mag_def != null else "弹夹"
			var mag_rounds := int(mag.get("rounds", 0))
			var mag_cap := int(mag.get("capacity", 0))
			var loaded_mark := "●" if bool(mag.get("loaded", false)) else ""
			var msize := _item_size("mag", "", {"capacity": mag_cap})
			cards.append({
				"key": "mag:%d" % mag_uid,
				"id": "mag_%d" % mag_uid,
				"kind": "mag",
				"name": "%s 弹夹" % mag_name,
				"base_w": msize.x, "base_h": msize.y,
				"text": "%s%s 弹夹 %d/%d" % [loaded_mark, mag_name, mag_rounds, mag_cap],
				"color": Color(0, 0, 0),
				"action": _select_mag.bind(mag),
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
			var ssize := _item_size("shell", sdef.ammo_id)
			cards.append({
				"key": "shell:%d" % i,
				"id": sdef.ammo_id,
				"kind": "shell",
				"name": "%s 散弹" % sdef.display_name,
				"base_w": ssize.x, "base_h": ssize.y,
				"text": "%s ×%d" % [shell_ammo, shells],
				"color": ammo_col,
				"action": Callable(),
			})

	# 任务道具：只能局内拾取，占格子、不能使用也不能丢，拿在手上就是负重。
	for item: Dictionary in Items.mission_items():
		var mid := String(item.get("id", ""))
		var mcount := GameState.mission_item_count(mid)
		if mcount <= 0:
			continue
		var misize := _item_size("mission", mid)
		cards.append({
			"key": "mission:%s" % mid,
			"id": mid,
			"kind": "mission",
			"name": String(item.get("name", mid)),
			"base_w": misize.x, "base_h": misize.y,
			"text": "%s ×%d" % [item.get("name", mid), mcount],
			"color": mission_col,
			"action": Callable(),
		})

	for item: Dictionary in Items.all_consumables():
		var id := String(item.get("id", ""))
		var count := GameState.item_count(id)
		if count <= 0:
			continue
		var csize := _item_size("consumable", id, item)
		cards.append({
			"key": "use:%s" % id,
			"id": id,
			"kind": "consumable",
			"name": String(item.get("name", id)),
			"base_w": csize.x, "base_h": csize.y,
			"text": "%s ×%d" % [item.get("name", id), count],
			"color": medical_col,
			"action": _use_consumable.bind(id),
		})

	for item: Dictionary in Items.all_ammo():
		var id := String(item.get("id", ""))
		var count := GameState.item_count(id)
		if count <= 0:
			continue
		var am_size := _item_size("ammo", id, item)
		cards.append({
			"key": "ammo:%s" % id,
			"id": id,
			"kind": "ammo",
			"name": String(item.get("name", id)),
			"base_w": am_size.x, "base_h": am_size.y,
			"text": "%s ×%d" % [item.get("name", id), count],
			"color": ammo_col,
			"action": Callable(),
		})

	# 随身枪械：真相源是 player.loadout_ids（枪位），这里只按携带名单补出摆放卡。
	# 枪不写进 GameState.inventory，走 _extras 的 gun: 前缀通道；移除也回到枪位/部署名单上做。
	if player != null:
		for gi in player.loadout_ids.size():
			var wid := String(player.loadout_ids[gi])
			var wdef: WeaponDef = WeaponDefs.by_id(wid)
			if wdef == null:
				continue
			var wsize := _weapon_card_size(wdef)
			var held := player.weapon != null and player.weapon.index == gi
			cards.append({
				"key": "gun:%d:%s" % [gi, wid],
				"id": wid,
				"kind": "weapon",
				"name": wdef.display_name,
				"base_w": wsize.x, "base_h": wsize.y,
				"text": ("●" if held else "") + wdef.display_name,
				"color": attach_col,
				"action": _switch_weapon.bind(gi),
				"gun_index": gi,
			})

	if _sort_next:
		_sort_next = false
		cards.sort_custom(_compare_cards)

	# 把 UI 专属卡（已装/携带配件、瞄具、弹匣、霰弹、随身枪械）登记给模型，和库存物资共用同一张网格与分区规则。
	var extras: Array = []
	for card: Dictionary in cards:
		var key := String(card.get("key", ""))
		if not _is_extra_key(key):
			continue
		extras.append({
			"key": key,
			"id": String(card.get("id", key)),
			"kind": String(card.get("kind", "general")),
			"base_w": int(card.get("base_w", 1)),
			"base_h": int(card.get("base_h", 1)),
		})
	_model.set_extras(extras)
	_model.reconcile()
	# 旧布局里保存的 UI 专属卡落点：合法就摆回去，不合法（越界/跨隔断/被占）则交给模型自动找位。
	for key in _pending_extra_layout.keys():
		var k := String(key)
		if _model.piece(k).is_empty():
			var entry: Dictionary = _pending_extra_layout[key]
			var cell: Vector2i = entry.get("cell", Vector2i(-1, -1))
			_model.place(k, cell, int(entry.get("rot", 0)) % 2)
	_pending_extra_layout.clear()
	for key in _pending_extra_stash.keys():
		_model.unplace_to_stash(String(key))
	_pending_extra_stash.clear()

	# 卡片位置/朝向/占格全部以模型为准；模型放不下的卡片 cell=(-1,-1)，不画在网格里。
	for card: Dictionary in cards:
		var mkey := _model_key(String(card.get("key", "")))
		var p: Dictionary = _model.piece(mkey)
		if p.is_empty():
			card["cell"] = Vector2i(-1, -1)
			card["rot"] = 0
			card["w"] = int(card.get("base_w", 1))
			card["h"] = int(card.get("base_h", 1))
		else:
			card["cell"] = p.get("cell", Vector2i(-1, -1))
			card["rot"] = int(p.get("rot", 0)) % 2
			card["w"] = int(p.get("w", 1))
			card["h"] = int(p.get("h", 1))
	var size := _model.grid_size()
	_cols = size.x
	_rows = size.y
	_base_rows = size.y
	_update_grid_size()
	_cards = cards
	for card: Dictionary in _cards:
		_make_card(card)
	_refresh_capacity_status()
	_save_layout()


## 右上角的分区/携带状态：当前胸挂隔断、物资库暂存数、放不下（未携带）的物品名单。
func _refresh_capacity_status() -> void:
	if _zone_label != null:
		_zone_label.text = _zone_summary()
	if _capacity_label == null:
		return
	var carried := 0
	for card: Dictionary in _cards:
		var cell: Vector2i = card.get("cell", Vector2i(-1, -1))
		if cell.x >= 0 and cell.y >= 0:
			carried += 1
	var stash_names: Array[String] = []
	for key in _model.stash_ids():
		var want: Dictionary = _model._wanted(String(key))
		var id := String(want.get("id", key))
		var card := _card_by_key(String(key))
		var nm := String(card.get("name", "")) if not card.is_empty() else ""
		if nm == "":
			nm = String(Items.item(id).get("name", id))
		stash_names.append(nm)
	var unfit_names: Array[String] = []
	for key in _model.unfit_keys():
		var want: Dictionary = _model._wanted(String(key))
		var id := String(want.get("id", key))
		var card := _card_by_key(String(key))
		var nm := String(card.get("name", "")) if not card.is_empty() else ""
		if nm == "":
			nm = String(Items.item(id).get("name", id))
			if nm == id and id != "":
				nm = GearDefs.display_name(id) if GearDefs.display_name(id) != "" else id
		unfit_names.append(nm)
	var text := "已携带 %d 件　物资库 %d 件" % [carried, stash_names.size()]
	if not stash_names.is_empty():
		text += "（%s）" % "、".join(stash_names)
	if not unfit_names.is_empty():
		text += "　放不下 %d 件：%s" % [unfit_names.size(), "、".join(unfit_names)]
		_capacity_label.add_theme_color_override("font_color", Color(0.92, 0.45, 0.38, 1.0))
	else:
		_capacity_label.add_theme_color_override("font_color", TacticalUIScript.TEXT_MUTED)
	_capacity_label.text = text


func _has_unplaced(cards: Array[Dictionary]) -> bool:
	for card: Dictionary in cards:
		var cell: Vector2i = card.get("cell", Vector2i(-1, -1))
		if cell.x < 0:
			return true
	return false


## 旧接口保留：摆放真源已移到 InventoryModel，这里只把模型里的落点回填到卡片上。
func _layout_items(cards: Array[Dictionary]) -> void:
	_model.reconcile()
	for card: Dictionary in cards:
		var mkey := _model_key(String(card.get("key", "")))
		var p: Dictionary = _model.piece(mkey)
		if p.is_empty():
			card["cell"] = Vector2i(-1, -1)
			card["rot"] = 0
			card["w"] = int(card.get("base_w", 1))
			card["h"] = int(card.get("base_h", 1))
		else:
			card["cell"] = p.get("cell", Vector2i(-1, -1))
			card["rot"] = int(p.get("rot", 0)) % 2
			card["w"] = int(p.get("w", 1))
			card["h"] = int(p.get("h", 1))


func _dims_for(base_w: int, base_h: int, rot: int) -> Vector2i:
	if rot % 2 == 1:
		return Vector2i(base_h, base_w)
	return Vector2i(base_w, base_h)


## 格位尺寸统一入口：按物品真实体积 / 定义差异化，不再一刀切 2×1。
## 医疗随 carry_size（与医疗携带预算、手册「占用格位」一致）；弹药随口径、
## 弹匣随容量、配件随槽位，其余按 id 查表。info 传定义字典或额外字段。
func _item_size(kind: String, id: String, info: Dictionary = {}) -> Vector2i:
	match kind:
		"consumable":
			var cs := int(info.get("carry_size", 1))
			if cs >= 4:
				return Vector2i(2, 2)
			if cs >= 2:
				return Vector2i(cs, 1)
			return Vector2i.ONE
		"ammo":
			var cal := String(info.get("caliber_id", ""))
			if cal in ["9mm", "45", "46", "50ae"]:
				return Vector2i.ONE
			if cal in ["127x99", "127x55"]:
				return Vector2i(2, 2)
			return Vector2i(2, 1)
		"mag":
			var cap := int(info.get("capacity", 30))
			if cap <= 20:
				return Vector2i.ONE
			if cap <= 45:
				return Vector2i(2, 1)
			return Vector2i(2, 2)
		"shell":
			return Vector2i(2, 1)
		"optic":
			if id in ["reddot_micro", "reddot_open"] or id.begins_with("iron_"):
				return Vector2i.ONE
			if id in ["prism_thermal", "scope6x", "flip_1_3", "stack_1_6", "lpvo_1_8"]:
				return Vector2i(3, 1)
			return Vector2i(2, 1)
		"attachment":
			var slot := String(info.get("slot", ""))
			match slot:
				"muzzle":
					if id in ["suppressor", "muzzle_supp_heavy"]:
						return Vector2i(2, 1)
					return Vector2i.ONE
				"stock", "barrel":
					return Vector2i(2, 1)
				"mag":
					if id in ["drum_45", "drum_60"]:
						return Vector2i(2, 2)
					if id in ["extended", "mag_pmag40"]:
						return Vector2i(2, 1)
					return Vector2i.ONE
				"armor", "rig":
					return Vector2i(2, 2)
				"helmet":
					return Vector2i(2, 1)
			return Vector2i.ONE
		"mission":
			if id == "intel_case":
				return Vector2i(2, 2)
			if id == "c4_charge":
				return Vector2i(2, 1)
			return Vector2i.ONE
		"equipment":
			if id == "ballistic_shield":
				return Vector2i(2, 2)
			if id == "bolt_cutter":
				return Vector2i(2, 1)
			return Vector2i.ONE
		"deployable":
			if id == "wire_obstacle":
				return Vector2i(2, 1)
			return Vector2i.ONE
		"weapon":
			return _weapon_card_size(WeaponDefs.by_id(id))
	return Vector2i.ONE


## 武器在网格里的占格：手枪 2×1，狙击枪 4×2，其余长枪 3×1。
func _weapon_card_size(def: WeaponDef) -> Vector2i:
	if def == null:
		return Vector2i.ONE
	if def.slot == "sidearm":
		return Vector2i(2, 1)
	if def.model_style == "sniper":
		return Vector2i(4, 2)
	return Vector2i(3, 1)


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
## 背包格子：不用 Button 而是自绘 Control——这样才能画出"名称 / 副行 / 标记"
## 三级信息，并且让选中（白底黑字）和悬停（提亮描边）不依赖主题。
func _make_card(card: Dictionary) -> void:
	var cell: Vector2i = card.get("cell", Vector2i(-1, -1))
	if cell.x < 0 or cell.y < 0:
		return
	var w := int(card.get("w", 1))
	var h := int(card.get("h", 1))
	var key := String(card.get("key", ""))
	card["mark"] = String(card.get("text", "")).begins_with("●")
	var node := Control.new()
	node.position = Vector2(float(cell.x * CELL + GAP), float(cell.y * CELL + GAP))
	node.size = Vector2(float(w * CELL - GAP * 2), float(h * CELL - GAP * 2))
	node.mouse_filter = Control.MOUSE_FILTER_STOP
	node.clip_contents = true
	node.draw.connect(_draw_card.bind(node, card))
	node.resized.connect(node.queue_redraw)
	node.gui_input.connect(_on_card_input.bind(node, card))
	node.mouse_entered.connect(_on_card_hover.bind(key, true))
	node.mouse_exited.connect(_on_card_hover.bind(key, false))
	_grid.add_child(node)


func _draw_card(node: Control, card: Dictionary) -> void:
	var key := String(card.get("key", ""))
	var selected := key != "" and key == _selected_key
	var hovered := key != "" and key == _hover_key
	var rect := Rect2(Vector2.ZERO, node.size)
	# 选中 = 琥珀描边 + 深琥珀底（不反白，避免一屏亮块）；悬停 = 稍亮一级的卡片底。
	var bg := TacticalUIScript.SURFACE_CARD
	if selected:
		bg = TacticalUIScript.SURFACE_PRESSED
	elif hovered:
		bg = TacticalUIScript.SURFACE_HOVER
	var border := TacticalUIScript.BORDER_SUBTLE
	if selected:
		border = TacticalUIScript.ACCENT
	elif hovered:
		border = TacticalUIScript.BORDER
	node.draw_rect(rect, bg)
	node.draw_rect(Rect2(Vector2(0.5, 0.5), rect.size - Vector2.ONE), border, false, 1.0)
	var kind_color: Color = KIND_COLOR.get(String(card.get("kind", "")),
		TacticalUIScript.BORDER)
	node.draw_rect(Rect2(Vector2(1.0, 1.0), Vector2(rect.size.x - 2.0, 3.0)), kind_color)
	var font := node.get_theme_default_font()
	if font == null:
		return
	var ink := TacticalUIScript.ACCENT_HOVER if selected \
		else TacticalUIScript.TEXT_PRIMARY
	var sub_ink := TacticalUIScript.ACCENT_DIM if selected \
		else TacticalUIScript.TEXT_DIM
	var pad := 5.0
	var inner_w := rect.size.x - pad * 2.0
	if rect.size.x < CELL * 1.5:
		# 1×1 的配件格只放缩写，垂直居中。
		var short := String(card.get("text", "")).replace("●", "")
		var short_size := font.get_string_size(short, HORIZONTAL_ALIGNMENT_LEFT, -1, 11)
		node.draw_string(font, Vector2((rect.size.x - short_size.x) * 0.5,
			rect.size.y * 0.5 + 4.0), short, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, ink)
		_draw_card_mark(node, card, rect, ink)
		return
	var name_text := _fit_text(font, String(card.get("name", "")), 12, inner_w)
	node.draw_string(font, Vector2(pad, 22.0), name_text, HORIZONTAL_ALIGNMENT_LEFT,
		-1, 12, ink)
	var sub := _fit_text(font, _card_sub(card), 10, inner_w)
	if sub != "":
		node.draw_string(font, Vector2(pad, rect.size.y - 8.0), sub,
			HORIZONTAL_ALIGNMENT_LEFT, -1, 10, sub_ink)
	_draw_card_mark(node, card, rect, ink)


## 已装 / 手持标记：右上角 5×5 小方块，比挤在名字前面的 ● 更容易扫到。
func _draw_card_mark(node: Control, card: Dictionary, rect: Rect2,
		ink: Color) -> void:
	if not bool(card.get("mark", false)):
		return
	node.draw_rect(Rect2(Vector2(rect.size.x - 10.0, 6.0), Vector2(5, 5)), ink)


## 副行只放数量/状态，名字里已经出现过的东西不再重复一遍。
func _card_sub(card: Dictionary) -> String:
	var name_text := String(card.get("name", ""))
	var text := String(card.get("text", "")).replace("●", "").strip_edges()
	if name_text != "" and text.begins_with(name_text):
		return text.substr(name_text.length()).strip_edges()
	var times := text.find("×")
	if times > 0:
		return text.substr(times).strip_edges()
	return ""


## 按像素宽度截断并补省略号：卡片是固定 56px 栅格，不能指望自动换行。
func _fit_text(font: Font, text: String, font_size: int, max_width: float) -> String:
	if text == "":
		return ""
	if font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x <= max_width:
		return text
	var out := text
	while out.length() > 1:
		out = out.substr(0, out.length() - 1)
		if font.get_string_size(out + "…", HORIZONTAL_ALIGNMENT_LEFT, -1,
				font_size).x <= max_width:
			return out + "…"
	return ""


func _on_card_input(event: InputEvent, node: Control, card: Dictionary) -> void:
	if not (event is InputEventMouseButton):
		return
	var click := event as InputEventMouseButton
	if click.button_index != MOUSE_BUTTON_LEFT or not click.pressed:
		return
	_press_key = String(card.get("key", ""))
	_press_rect = node.get_global_rect()
	_press_pos = _root.get_global_mouse_position()
	_selected_key = _press_key
	_selected_gun_index = -1
	_restyle_cards()
	_refresh_details()


func _on_card_hover(key: String, entered: bool) -> void:
	if entered:
		_hover_key = key
	elif _hover_key == key:
		_hover_key = ""
	_restyle_cards()
	_refresh_details()


func _restyle_cards() -> void:
	for child in _grid.get_children():
		(child as Control).queue_redraw()


## 底部常驻说明区：替代被删掉的 tooltip，鼠标经过或选中都能读到底部这行。
func _refresh_details() -> void:
	if _detail_name == null:
		return
	var card := _card_by_key(_selected_key)
	if card.is_empty():
		card = _card_by_key(_hover_key)
	if card.is_empty():
		var used := 0
		for c: Dictionary in _cards:
			var ccell: Vector2i = c.get("cell", Vector2i(-1, -1))
			if ccell.x >= 0 and ccell.y >= 0:
				used += int(c.get("w", 1)) * int(c.get("h", 1))
		_detail_name.text = "未选中物品"
		_detail_meta.text = "背包 %d×%d　·　已用 %d / %d 格" % [
			_cols, _rows, used, _cols * _rows]
		_detail_desc.text = ""
		return
	_detail_name.text = String(card.get("name", ""))
	_detail_meta.text = _detail_meta_text(card)
	_detail_desc.text = _detail_desc_text(card)


func _detail_meta_text(card: Dictionary) -> String:
	var kind := String(card.get("kind", ""))
	var id := String(card.get("id", ""))
	var bits: Array[String] = []
	match kind:
		"attachment":
			var attach := Items.attachment(id)
			bits.append(String(Items.SLOT_NAME.get(String(attach.get("slot", "")), "配件")))
			var price := int(attach.get("price", 0))
			if price > 0:
				bits.append("$%d" % price)
		"optic":
			bits.append("携行瞄具")
		"mag":
			bits.append("弹夹　%s" % _card_sub(card))
		"shell":
			bits.append("霰弹备弹")
		"mission":
			var mission := Items.mission_item(id)
			bits.append("任务道具　%.1f kg" % float(mission.get("weight", 0.0)))
			bits.append("不可丢弃")
		"consumable":
			var use := Items.consumable(id)
			bits.append("医疗/投掷物　$%d" % int(use.get("price", 0)))
			if use.has("use_time"):
				bits.append("使用耗时 %.1f 秒" % float(use.get("use_time", 0.0)))
		"ammo":
			var ammo := Items.ammo_def(id)
			bits.append(String(Items.CALIBER_LABELS.get(
				String(ammo.get("caliber_id", "")), "")))
			var weight := Items.ammo_weight(id)
			if weight > 0.0:
				bits.append("单发 %.3f kg" % weight)
		"equipment":
			bits.append("手持道具　%.1f kg" % GearDefs.weight(id))
			var gprice := GearDefs.price(id)
			if gprice > 0:
				bits.append("$%d" % gprice)
		"deployable":
			bits.append("部署物　%.1f kg" % GearDefs.weight(id))
			bits.append("剩余 %d" % GameState.deployable_left(id))
		"weapon":
			var wdef := WeaponDefs.by_id(id)
			if wdef != null:
				bits.append("随身武器　%s" % WeaponDefs.slot_label(wdef.slot))
	if bool(card.get("mark", false)):
		bits.append("● 当前装用")
	return "　·　".join(bits)


func _detail_desc_text(card: Dictionary) -> String:
	var kind := String(card.get("kind", ""))
	var id := String(card.get("id", ""))
	match kind:
		"attachment", "optic":
			return String(Items.attachment(id).get("desc", ""))
		"consumable":
			return String(Items.consumable(id).get("desc", ""))
		"mission":
			return String(Items.mission_item(id).get("desc", ""))
		"ammo":
			var ammo := Items.ammo_def(id)
			return String(ammo.get("desc", ""))
		"equipment", "deployable":
			return String(Items.item(id).get("desc", ""))
		"mag", "shell":
			return ""
		"weapon":
			return "点击切换当前手持，拖到网格外可收回枪库（不携带）；至少保留一把枪。"
	return ""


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
	if _grid != null:
		_grid.queue_redraw()


func _rotate_drag() -> void:
	if not _dragging:
		return
	if _drag_base_w == _drag_base_h:
		# 1×1 的附件旋转后没有变化，直接忽略。
		return
	_drag_rot = 1 - (_drag_rot % 2)
	_refresh_ghost()
	if _grid != null:
		_grid.queue_redraw()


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
	_finish_drag_at(_cell_at_pointer())


## 在指定格子上结算拖拽（cell 任一维为负 = 拖到网格外）。
func _finish_drag_at(cell: Vector2i) -> void:
	if not _dragging:
		return
	var key := _drag_key
	var dims := _drag_dims()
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
		# 配件/瞄具拖到枪卡上 = 安装到那把枪（塔科夫式拖拽装配）。
		var dkind := String(dragged.get("kind", ""))
		if (dkind == "attachment" or dkind == "optic") \
				and String(target.get("kind", "")) == "weapon":
			_end_drag_state()
			_install_attachment_on_gun(String(dragged.get("id", "")), target)
			_refresh()
			_save_layout()
			return
	if cell.x >= 0 and cell.y >= 0:
		# 网格内：越界 / 跨隔断 / 类别不符 / 重叠一律拒绝，保留原位。
		var mkey := _model_key(key)
		if _can_drop_at(cell, dims) and _model.place(mkey, cell, _drag_rot % 2):
			_feedback = ""
			_pending_extra_layout.erase(mkey)
		else:
			_feedback = "放不下（越界 / 跨隔断 / 重叠），已退回原位"
	else:
		# 枪卡拖出网格 = 从携带名单卸下（不是塞进物资库暂存，网格不能变成第二真相）。
		var out_card := _card_by_key(key)
		if String(out_card.get("kind", "")) == "weapon":
			_end_drag_state()
			_drop_gun(int(out_card.get("gun_index", -1)), false)
			return
		# 拖到网格外 = 放回物资库，本次部署不携带；空出格子给别的物资。
		var mkey2 := _model_key(key)
		if _model.unplace_to_stash(mkey2):
			_feedback = "%s 已收回物资库（不携带）" % String(_card_by_key(key).get("name", mkey2))
		else:
			_feedback = "放不下，已退回原位"
	_end_drag_state()
	_refresh()
	_save_layout()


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
	if _grid != null:
		_grid.queue_redraw()


func _cell_at_pointer() -> Vector2i:
	var local := _grid.get_local_mouse_position()
	if local.x < 0.0 or local.y < 0.0 \
			or local.x >= float(_cols * CELL) or local.y >= float(_rows * CELL):
		return Vector2i(-1, -1)
	return Vector2i(int(floor(local.x / float(CELL))), int(floor(local.y / float(CELL))))


func _can_drop_at(cell: Vector2i, dims: Vector2i) -> bool:
	if _drag_key == "":
		# 非拖拽调用（旧校验脚本）：按当前卡片占位判断空位。
		var used := _grid_used("")
		return _area_free(used, cell, dims.x, dims.y)
	var mkey := _model_key(_drag_key)
	return _model.can_place(mkey, cell, _drag_rot % 2, mkey)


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
	if kind == "weapon":
		_drop_gun(int(card.get("gun_index", -1)))
		return
	if kind == "mag":
		_drop_mag(String(card.get("key", "")).trim_prefix("mag:").to_int())
		return
	if kind == "shell":
		_drop_shells(int(String(card.get("key", "")).trim_prefix("shell:").to_int()))
		return
	if kind == "optic":
		_drop_optic(id)
		return
	if kind == "equipment" or kind == "deployable":
		_drop_gear(card)
		return
	# 配件现在是库存实体：att 卡对应 item_count>0 的散件，可以像其它物品一样丢出。
	# 已装在枪上的配件不出 att 卡（装上时已 remove_item），不存在“丢已装备件”的路径。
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


## 丢出手持道具/部署物：先解除"正拿在手上/默认选中"，再扣 1 件并生成带真模型的掉落物。
func _drop_gear(card: Dictionary) -> void:
	var id := String(card.get("id", ""))
	var name_text := String(card.get("name", id))
	var player := _player()
	if player == null:
		return
	if String(card.get("kind", "")) == "equipment":
		if player.equipment != null and player.equipment.current_id == id:
			player.equipment.unequip()
		if GameState.equipped_equipment == id:
			GameState.equipped_equipment = ""
	else:
		if GameState.equipped_deployable == id:
			GameState.equipped_deployable = ""
		if player.deployer != null and player.deployer.selected_id == id:
			player.deployer.clear_selection()
	if GameState.item_count(id) <= 0:
		_feedback = "背包里没有这件物品"
		_refresh()
		return
	GameState.remove_item(id, 1)
	_spawn_dropped_item(id, name_text, 1)
	_feedback = "已丢出 %s" % name_text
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
	if not GameState.uncarry_optic(id) and GameState.item_count(id) <= 0:
		_feedback = "背包里没有这件瞄具"
		_refresh()
		return
	GameState.uncarry_optic(id)
	if GameState.item_count(id) > 0:
		GameState.remove_item(id, 1)
	# 正在换的就是这件镜时，丢出后必须中断，避免箱子丢了、枪上却装上了。
	var player := _player()
	if player != null and player.weapon != null:
		player.weapon.cancel_optic_swap_if_target(id)
	_spawn_dropped_item(id, name_text)
	_feedback = "已丢弃 %s" % name_text
	_refresh()


## 移除随身武器（drop_to_ground=false 表示拖出网格卸下，不生成地面掉落箱）。
## 至少保留一把枪，绝不把空名单交给 weapon.setup_with（那会回退成全部武器）；
## 成功后以 player.loadout_ids 为准同步 GameState.deployed_weapon_ids / deployed_slot_keys。
func _drop_gun(index: int, drop_to_ground: bool = true) -> void:
	var player := _player()
	if player == null:
		return
	if player.loadout_ids.is_empty():
		_feedback = "枪位是空的"
		_refresh()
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
	var old_slots: Array[String] = []
	for raw_slot in GameState.deployed_slot_keys:
		old_slots.append(String(raw_slot))
	var dropped_id := player.drop_weapon(index)
	if dropped_id == "":
		_feedback = "无法丢出这把枪"
		_refresh()
		return
	if index >= 0 and index < old_slots.size():
		old_slots.remove_at(index)
	GameState.deployed_weapon_ids.clear()
	GameState.deployed_slot_keys.clear()
	for i in player.loadout_ids.size():
		var wid := String(player.loadout_ids[i])
		GameState.deployed_weapon_ids.append(wid)
		var slot_key := ""
		if i < old_slots.size():
			slot_key = old_slots[i]
		else:
			var wd := WeaponDefs.by_id(wid)
			if wd != null and wd.slot == "sidearm":
				slot_key = "sidearm"
			else:
				slot_key = "large1" if not GameState.deployed_slot_keys.has("large1") else "large2"
		GameState.deployed_slot_keys.append(slot_key)
	_hover_gun_index = -1
	_selected_gun_index = -1
	if drop_to_ground:
		_spawn_dropped_item(dropped_id, name_text)
		_feedback = "已丢出 %s" % name_text
	else:
		_feedback = "%s 已收回枪库（不携带）" % name_text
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
		_mag_info.text = ""
		_mag_info.add_theme_color_override("font_color", TacticalUIScript.TEXT_DIM)
	else:
		var ammo_id := String(_selected_mag.get("ammo_id", ""))
		var ammo_name := String(Items.ammo_def(ammo_id).get("name", ammo_id))
		_mag_info.text = "%s\n%d/%d 发 · 背包散装弹药 %d" % [
			ammo_name, int(_selected_mag.get("rounds", 0)),
			int(_selected_mag.get("capacity", 0)), GameState.item_count(ammo_id)]
		_mag_info.add_theme_color_override("font_color", TacticalUIScript.TEXT_PRIMARY)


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


## 点背包里的手持道具：切成手上这件（盾/钳/测距仪共享同一个槽）。
func _equip_from_inventory(id: String) -> void:
	var player := _player()
	if player == null or player.equipment == null:
		return
	if GameState.item_count(id) <= 0:
		_feedback = "背包里没有这件道具"
		_refresh()
		return
	if not player.equipment.equip(id):
		_feedback = "%s 现在拿不了" % GearDefs.display_name(id)
		_refresh()
		return
	GameState.equipped_equipment = id
	_feedback = ""
	close()


## 点背包里的部署物：设为建造模式的默认类型，并直接进入建造模式。
func _select_deployable(id: String) -> void:
	var player := _player()
	if player == null or player.deployer == null:
		return
	if GameState.item_count(id) <= 0:
		_feedback = "背包里没有这件部署物"
		_refresh()
		return
	GameState.equipped_deployable = id
	var ids: Array = player.deployer.available_ids()
	if not ids.has(id):
		_feedback = "还剩 0 件 %s" % GearDefs.display_name(id)
		_refresh()
		return
	player.deployer.select(id)
	if not player.deployer.build_mode:
		player.deployer.toggle_build_mode()
	_feedback = ""
	close()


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


## 旧存档迁移：只有买断名单、没有库存实体件的付费配件/瞄具，按名单各补发一件。
## 只在打开背包时跑一次——每次刷新都补会把刚丢弃、刚装到枪上的配件又变回库存。
func _restock_legacy_attachments() -> void:
	if _legacy_restock_done:
		return
	_legacy_restock_done = true
	for raw_aid in GameState.equipped_attachments:
		var aid := String(raw_aid)
		var attach := Items.attachment(aid)
		if attach.is_empty():
			continue
		if int(attach.get("price", 0)) <= 0:
			continue
		if GameState.item_count(aid) > 0 or _attachment_mounted_anywhere(aid):
			continue
		GameState.add_item(aid, 1)


## 某件配件是否正装在任意一把枪上（旧存档补发库存时跳过已装件）。
func _attachment_mounted_anywhere(aid: String) -> bool:
	for raw_wid in GameState.attachments_by_weapon.keys():
		var map: Dictionary = GameState.attachments_by_weapon[raw_wid]
		for raw_slot in map.keys():
			if String(map[raw_slot]) == aid:
				return true
	return false


## 拖拽装配：把配件/瞄具卡装到目标枪卡对应的枪上。
## 非当前手持枪直接 equip_attachment；当前枪的瞄具走现有耗时换镜通道。
func _install_attachment_on_gun(aid: String, gun_card: Dictionary) -> void:
	var wid := String(gun_card.get("id", ""))
	if wid == "" or aid == "":
		_feedback = "无法安装"
		return
	var attach := Items.attachment(aid)
	if attach.is_empty():
		_feedback = "无法安装"
		return
	var slot := String(attach.get("slot", ""))
	if not Items.attachment_allowed(aid, wid, slot):
		_feedback = "该枪不能安装 %s" % attach.get("name", aid)
		return
	var player := _player()
	var current_id := _current_weapon_id(player)
	if slot == "optic" and player != null and player.weapon != null and wid == current_id:
		# 当前手持枪：先确保在 carried_optics 里，再走耗时换镜（中弹/切枪会打断）。
		if not GameState.carried_optics.has(aid):
			GameState.carry_optic(aid)
		var error: String = player.weapon.begin_optic_swap(aid)
		if error != "":
			_feedback = error
			return
		_feedback = "正在更换瞄具…"
		close()
		return
	if GameState.equip_attachment(wid, slot, aid):
		_feedback = "%s 已装到 %s" % [attach.get("name", aid),
			Items.SLOT_NAME.get(slot, slot)]
	else:
		_feedback = "无法安装 %s（未买断或槽位不符）" % attach.get("name", aid)


# ================================================================ 绘制与装箱

func _draw_grid() -> void:
	# 每个格子独立描边：以前每 2 格画一条粗线，空背包看起来像"表格压字"。
	for r in _rows:
		for c in _cols:
			var rect := Rect2(float(c * CELL), float(r * CELL), float(CELL), float(CELL))
			_grid.draw_rect(rect, TacticalUIScript.SURFACE_DISABLED)
			_grid.draw_rect(rect.grow(-0.5), TacticalUIScript.BORDER_SUBTLE, false, 1.0)
	# 胸挂隔断分区：快速槽加一层淡琥珀底 + 分区名，主仓加淡边框，拖拽时能看清哪一格属于哪个区。
	var font := _grid.get_theme_default_font()
	for raw_zone in _model.zones():
		var zone: Dictionary = raw_zone
		var zr := Rect2(float(int(zone.get("x", 0)) * CELL), float(int(zone.get("y", 0)) * CELL),
			float(int(zone.get("w", 0)) * CELL), float(int(zone.get("h", 0)) * CELL))
		if bool(zone.get("quick", false)):
			_grid.draw_rect(zr.grow(-1.0), Color(TacticalUIScript.ACCENT.r,
				TacticalUIScript.ACCENT.g, TacticalUIScript.ACCENT.b, 0.07))
			_grid.draw_rect(zr.grow(-1.0), TacticalUIScript.ACCENT_DIM, false, 1.5)
		else:
			_grid.draw_rect(zr.grow(-1.0), TacticalUIScript.BORDER, false, 1.0)
		if font != null and zr.size.x >= 56.0 and zr.size.y >= 18.0:
			var label := String(zone.get("name", zone.get("id", "")))
			_grid.draw_string(font, Vector2(zr.position.x + 5.0, zr.position.y + 13.0),
				label, HORIZONTAL_ALIGNMENT_LEFT, -1, 10,
				TacticalUIScript.ACCENT_DIM if bool(zone.get("quick", false)) else TacticalUIScript.TEXT_FAINT)
	# 拖拽落点预览：绿=可放，红=放不下，琥珀=弹药拖到弹夹上（装填）。
	if not _dragging:
		return
	var cell := _cell_at_pointer()
	if cell.x < 0 or cell.y < 0:
		return
	var dims := _drag_dims()
	var preview := Rect2(float(cell.x * CELL), float(cell.y * CELL),
		float(dims.x * CELL), float(dims.y * CELL))
	var dragged := _card_by_key(_drag_key)
	var target := _card_at_cell(cell)
	var fill := Color(0.85, 0.30, 0.30, 0.22)
	var edge := Color(0.85, 0.30, 0.30, 0.85)
	var preview_dkind := String(dragged.get("kind", ""))
	var preview_tkind := String(target.get("kind", ""))
	if (preview_dkind == "ammo" and preview_tkind == "mag") \
			or ((preview_dkind == "attachment" or preview_dkind == "optic") and preview_tkind == "weapon"):
		fill = Color(TacticalUIScript.ACCENT.r, TacticalUIScript.ACCENT.g,
			TacticalUIScript.ACCENT.b, 0.22)
		edge = TacticalUIScript.ACCENT
	elif _can_drop_at(cell, dims):
		fill = Color(0.35, 0.75, 0.45, 0.20)
		edge = Color(0.35, 0.75, 0.45, 0.85)
	_grid.draw_rect(preview, fill)
	_grid.draw_rect(preview.grow(-0.5), edge, false, 1.5)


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


# ================================================================ 整理与布局持久化

func _compare_cards(a: Dictionary, b: Dictionary) -> bool:
	var ka := int(KIND_ORDER.get(String(a.get("kind", "")), 9))
	var kb := int(KIND_ORDER.get(String(b.get("kind", "")), 9))
	if ka != kb:
		return ka < kb
	var area_a := int(a.get("base_w", 1)) * int(a.get("base_h", 1))
	var area_b := int(b.get("base_w", 1)) * int(b.get("base_h", 1))
	if area_a != area_b:
		return area_a > area_b
	return String(a.get("name", "")) < String(b.get("name", ""))


## 一键整理：清掉手动布局，按类别 + 面积重新装箱。
func _auto_arrange() -> void:
	# 一键整理：把物资库里的暂存物也取回，按类别顺序从头装箱；仍放不下的继续留在「未携带」名单里。
	_model.clear_stash()
	_layout.clear()
	_pending_extra_layout.clear()
	_sort_next = false
	var order: Array = []
	if _cards.is_empty():
		_refresh()
	var sorted_cards: Array = _cards.duplicate()
	sorted_cards.sort_custom(_compare_cards)
	for card: Dictionary in sorted_cards:
		order.append(_model_key(String(card.get("key", ""))))
	_model.repack(order)
	_sort_next = false
	_feedback = "已按类别整理"
	_refresh()
	_save_layout()


func _save_layout() -> void:
	# v2：完整网格（胸挂、每件物品的格子/朝向/尺码、物资库暂存）；items 保留给旧读取端。
	var grid: Dictionary = _model.grid_dict()
	var items := {}
	var pieces: Dictionary = grid.get("pieces", {})
	for key in pieces.keys():
		var p: Dictionary = pieces[key]
		var cell: Array = p.get("cell", [0, 0])
		items[String(key)] = {"cell": [int(cell[0]), int(cell[1])], "rot": int(p.get("rot", 0))}
	var file := FileAccess.open(LAYOUT_PATH, FileAccess.WRITE)
	if file == null:
		return
	file.store_string(JSON.stringify({
		"version": 2,
		"rig": _model.current_rig(),
		"cols": _cols,
		"rows": _base_rows,
		"grid": grid,
		"items": items,
	}))


func _load_layout() -> void:
	_loaded_grid_raw = null
	_pending_extra_layout.clear()
	_pending_extra_stash.clear()
	_pending_legacy_items.clear()
	_layout.clear()
	if not FileAccess.file_exists(LAYOUT_PATH):
		return
	var file := FileAccess.open(LAYOUT_PATH, FileAccess.READ)
	if file == null:
		return
	var parsed: Variant = JSON.parse_string(file.get_as_text())
	if not (parsed is Dictionary):
		return
	var data: Dictionary = parsed
	if data.has("grid") and typeof(data["grid"]) == TYPE_DICTIONARY:
		# v2 新存档：模型落点先存起来，等 _apply_rig_grid 同步真实库存后再灌入（否则库存 id 会被当成未知）。
		var grid: Dictionary = data["grid"]
		_loaded_grid_raw = grid
		var pieces: Variant = grid.get("pieces", {})
		if typeof(pieces) == TYPE_DICTIONARY:
			for raw_key in (pieces as Dictionary).keys():
				var key := String(raw_key)
				if not _is_extra_key(key):
					continue
				var entry: Variant = (pieces as Dictionary)[raw_key]
				if typeof(entry) != TYPE_DICTIONARY:
					continue
				var cell: Variant = (entry as Dictionary).get("cell", [])
				if typeof(cell) != TYPE_ARRAY or (cell as Array).size() != 2:
					continue
				var carr: Array = cell
				_pending_extra_layout[key] = {
					"cell": Vector2i(int(carr[0]), int(carr[1])),
					"rot": int((entry as Dictionary).get("rot", 0)) % 2,
				}
		var stash: Variant = grid.get("stash", [])
		if typeof(stash) == TYPE_ARRAY:
			for raw_key in (stash as Array):
				var key := String(raw_key)
				if _is_extra_key(key):
					_pending_extra_stash[key] = true
		# 旧读取端仍可能看 items：把非库存卡（配件/瞄具/弹匣/霰弹）的落点也收进 _layout。
		var items: Variant = data.get("items", {})
		if typeof(items) == TYPE_DICTIONARY:
			for raw_key in (items as Dictionary).keys():
				var key := String(raw_key)
				if not _is_extra_key(key):
					continue
				var entry: Variant = (items as Dictionary)[raw_key]
				if typeof(entry) != TYPE_DICTIONARY:
					continue
				var cell: Variant = (entry as Dictionary).get("cell", [])
				if typeof(cell) != TYPE_ARRAY or (cell as Array).size() != 2:
					continue
				if _pending_extra_layout.has(key):
					continue
				var carr2: Array = cell
				_pending_extra_layout[key] = {
					"cell": Vector2i(int(carr2[0]), int(carr2[1])),
					"rot": int((entry as Dictionary).get("rot", 0)) % 2,
				}
		return
	# v1 旧布局：只有 items（key → 格子/朝向），按当前胸挂迁移落点。
	var legacy: Variant = data.get("items", {})
	if typeof(legacy) != TYPE_DICTIONARY:
		return
	for raw_key in (legacy as Dictionary).keys():
		var key := String(raw_key)
		var entry: Variant = (legacy as Dictionary)[raw_key]
		if typeof(entry) != TYPE_DICTIONARY:
			continue
		var cell: Variant = (entry as Dictionary).get("cell", [])
		if typeof(cell) != TYPE_ARRAY or (cell as Array).size() != 2:
			continue
		var carr: Array = cell
		var pos := Vector2i(int(carr[0]), int(carr[1]))
		var rot := int((entry as Dictionary).get("rot", 0)) % 2
		if _is_extra_key(key):
			_pending_extra_layout[key] = {"cell": pos, "rot": rot}
			continue
		var item_id := key
		for prefix in ["gear:", "deploy:", "mission:", "use:", "ammo:"]:
			if key.begins_with(prefix):
				item_id = key.substr(prefix.length())
				break
		_pending_legacy_items[item_id] = {"cell": pos, "rot": rot}

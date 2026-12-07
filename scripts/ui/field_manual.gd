extends Control

## 装备图鉴：把武器 / 医疗物资 / 装备护具 / 配件瞄具 / 弹药 / 投掷物 / 任务道具
## 全部列成一份能查的表。左栏分类、中间列表（带搜索框）、右栏详情。
##
## 数据一律现取：WeaponDefs.all() 和 Items.* 是唯一数据源，这里不另抄一份。
## 平衡数值改了、或者往数据表里加了新条目，图鉴下次打开就跟着变，不用回来改界面。
##
## 版面：这个页面铺满整个大厅（和升级树一样是整屏子页），因为它要同时摆下
## 分类、列表、详情三栏；左栏那 760 宽放不下。
##
## 视觉沿用大厅：纯黑底、直角、1px 边框、琥珀只用于选中态和顶部分隔线。

## 分类：id、显示名。顺序就是左栏从上到下的顺序，「全部」永远排第一。
const CATEGORIES := [
	["all", "全部"],
	["weapon", "武器"],
	["medical", "医疗物资"],
	["gear", "装备护具"],
	["attach", "配件瞄具"],
	["ammo", "弹药"],
	["throw", "投掷物"],
	["mission", "任务道具"],
]

## 投掷物与医疗物资都来自 Items.CONSUMABLES，靠这个白名单分开。
const THROWABLE_IDS := ["grenade", "smoke", "flash", "impact"]

const COLOR_BG := Color(0.02, 0.03, 0.04, 1.0)
const COLOR_RULE := Color(0.96, 0.71, 0.24, 1.0)

## 详情栏固定宽度：列表再窄也要保证说明文字每行能放下十几个字。
const DETAIL_WIDTH := 430
const CATEGORY_WIDTH := 168

var _on_back := Callable()
## 全量条目。每项：cat / name / sub / desc / specs / search。
var _catalog: Array[Dictionary] = []
## 当前分类过滤后的条目，列表就是按它建的。
var _filtered: Array[Dictionary] = []
var _category := "all"
var _selected_index := -1

var _cat_box: VBoxContainer
var _list_box: VBoxContainer
var _detail_box: VBoxContainer
var _search: LineEdit
var _count_label: Label
var _row_buttons: Array[Button] = []


## 大厅把「返回主页」的回调交进来：图鉴不认识大厅的页面表，只负责喊一声。
func setup(on_back: Callable) -> void:
	_on_back = on_back


func _ready() -> void:
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_STOP
	theme = TacticalUI.get_theme()
	_build_layout()
	_build_catalog()
	_build_category_buttons()
	_refresh_list()


func _unhandled_input(event: InputEvent) -> void:
	# Esc 等同左上角「返回」：在整屏子页里，退出这一页是最自然的 Esc 语义。
	if not visible:
		return
	if event.is_action_pressed("ui_cancel"):
		get_viewport().set_input_as_handled()
		_request_back()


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
	root.add_theme_constant_override("separation", 14)
	margin.add_child(root)

	# ---- 顶栏：返回 / 标题 / 条目计数
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 14)
	root.add_child(head)

	var back := Button.new()
	back.name = "ManualBack"
	back.text = "返回"
	back.focus_mode = Control.FOCUS_NONE
	back.custom_minimum_size = Vector2(84, 34)
	back.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	back.add_theme_font_size_override("font_size", 14)
	TacticalUI.style_choice_button(back, false)
	back.pressed.connect(_request_back)
	head.add_child(back)

	var title := Label.new()
	title.text = "装备图鉴"
	title.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	title.add_theme_font_size_override("font_size", 30)
	title.add_theme_color_override("font_color", TacticalUI.TEXT_PRIMARY)
	head.add_child(title)

	var gap := Control.new()
	gap.mouse_filter = Control.MOUSE_FILTER_IGNORE
	gap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(gap)

	_count_label = Label.new()
	_count_label.name = "ManualCount"
	_count_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_count_label.add_theme_font_size_override("font_size", 13)
	_count_label.add_theme_color_override("font_color", TacticalUI.TEXT_DIM)
	head.add_child(_count_label)

	var rule := ColorRect.new()
	rule.color = COLOR_RULE
	rule.custom_minimum_size = Vector2(0, 1)
	rule.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root.add_child(rule)

	# ---- 三栏主体
	var body := HBoxContainer.new()
	body.add_theme_constant_override("separation", 18)
	body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	root.add_child(body)

	# 左：分类
	_cat_box = VBoxContainer.new()
	_cat_box.name = "ManualCategories"
	_cat_box.custom_minimum_size = Vector2(CATEGORY_WIDTH, 0)
	_cat_box.add_theme_constant_override("separation", 4)
	_cat_box.size_flags_vertical = Control.SIZE_SHRINK_BEGIN
	body.add_child(_cat_box)

	# 中：搜索 + 列表
	var mid := VBoxContainer.new()
	mid.add_theme_constant_override("separation", 10)
	mid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mid.size_flags_vertical = Control.SIZE_EXPAND_FILL
	body.add_child(mid)

	_search = LineEdit.new()
	_search.name = "ManualSearch"
	_search.placeholder_text = "搜索名称 / 口径 / 说明"
	_search.clear_button_enabled = true
	_search.add_theme_font_size_override("font_size", 14)
	_search.custom_minimum_size = Vector2(0, 36)
	_search.text_changed.connect(_on_search_changed)
	mid.add_child(_search)

	var scroll := ScrollContainer.new()
	scroll.name = "ManualScroll"
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	mid.add_child(scroll)

	_list_box = VBoxContainer.new()
	_list_box.name = "ManualList"
	_list_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list_box.add_theme_constant_override("separation", 3)
	scroll.add_child(_list_box)

	# 右：详情
	var detail_panel := PanelContainer.new()
	detail_panel.name = "ManualDetail"
	detail_panel.custom_minimum_size = Vector2(DETAIL_WIDTH, 0)
	TacticalUI.style_card(detail_panel, 16, 14)
	body.add_child(detail_panel)

	var detail_scroll := ScrollContainer.new()
	detail_scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	detail_panel.add_child(detail_scroll)

	_detail_box = VBoxContainer.new()
	_detail_box.name = "ManualDetailBody"
	_detail_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_detail_box.add_theme_constant_override("separation", 6)
	detail_scroll.add_child(_detail_box)


func _request_back() -> void:
	if _on_back.is_valid():
		_on_back.call()


func _on_search_changed(_text: String) -> void:
	_refresh_list()


# ---------------------------------------------------------------- 分类栏

func _build_category_buttons() -> void:
	for child in _cat_box.get_children():
		child.queue_free()
	for entry: Array in CATEGORIES:
		var cat_id := String(entry[0])
		var btn := Button.new()
		btn.name = "Cat_" + cat_id
		btn.focus_mode = Control.FOCUS_NONE
		btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		btn.custom_minimum_size = Vector2(0, 34)
		btn.add_theme_font_size_override("font_size", 14)
		btn.set_meta("cat", cat_id)
		# 分类名右边带条数：一眼知道哪一类有多少东西，不用点进去数。
		btn.text = "%s  %d" % [String(entry[1]), _count_for(cat_id)]
		btn.pressed.connect(_on_category_pressed.bind(cat_id))
		_cat_box.add_child(btn)
	_style_category_buttons()


func _on_category_pressed(cat_id: String) -> void:
	_category = cat_id
	_selected_index = -1
	_style_category_buttons()
	_refresh_list()


func _style_category_buttons() -> void:
	for child in _cat_box.get_children():
		var btn := child as Button
		if btn == null:
			continue
		var cat_id := String(btn.get_meta("cat", ""))
		TacticalUI.style_choice_button(btn, cat_id == _category)
		btn.add_theme_font_size_override("font_size", 14)


func _count_for(cat_id: String) -> int:
	if cat_id == "all":
		return _catalog.size()
	var total := 0
	for item in _catalog:
		if String(item.get("cat", "")) == cat_id:
			total += 1
	return total


# ---------------------------------------------------------------- 列表与详情

func _refresh_list() -> void:
	var key := _search.text.strip_edges().to_lower()
	_filtered.clear()
	for item in _catalog:
		if _category != "all" and String(item.get("cat", "")) != _category:
			continue
		if key != "" and not String(item.get("search", "")).contains(key):
			continue
		_filtered.append(item)

	for child in _list_box.get_children():
		_list_box.remove_child(child)
		child.queue_free()
	_row_buttons.clear()

	_count_label.text = "%d / %d 条" % [_filtered.size(), _catalog.size()]

	if _filtered.is_empty():
		var empty := Label.new()
		empty.text = "没有匹配的条目"
		empty.add_theme_font_size_override("font_size", 14)
		empty.add_theme_color_override("font_color", TacticalUI.TEXT_DIM)
		_list_box.add_child(empty)
		_show_detail(-1)
		return

	# 分类过滤后选中项可能已经不在列表里了：掉回第一行，右栏不空着。
	if _selected_index < 0 or _selected_index >= _filtered.size():
		_selected_index = 0
	for i in _filtered.size():
		var row := _make_row(i, _filtered[i])
		_list_box.add_child(row)
		_row_buttons.append(row)
	_style_rows()
	_show_detail(_selected_index)


func _make_row(index: int, item: Dictionary) -> Button:
	var btn := Button.new()
	btn.focus_mode = Control.FOCUS_NONE
	btn.custom_minimum_size = Vector2(0, 40)
	btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
	btn.set_meta("row_index", index)
	btn.pressed.connect(_on_row_pressed.bind(index))

	var pad := MarginContainer.new()
	pad.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	pad.add_theme_constant_override("margin_left", 12)
	pad.add_theme_constant_override("margin_right", 12)
	pad.mouse_filter = Control.MOUSE_FILTER_IGNORE
	btn.add_child(pad)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pad.add_child(row)

	var name_label := Label.new()
	name_label.text = String(item.get("name", ""))
	name_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	name_label.add_theme_font_size_override("font_size", 15)
	name_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	row.add_child(name_label)

	# 右侧副标题放口径或部位：同类条目之间最容易混的地方，差一眼就能看出来。
	var sub := String(item.get("sub", ""))
	if sub != "":
		var sub_label := Label.new()
		sub_label.text = sub
		sub_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		sub_label.add_theme_font_size_override("font_size", 12)
		sub_label.add_theme_color_override("font_color", TacticalUI.TEXT_DIM)
		sub_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_child(sub_label)
	return btn


func _on_row_pressed(index: int) -> void:
	_selected_index = index
	_style_rows()
	_show_detail(index)


func _style_rows() -> void:
	for i in _row_buttons.size():
		TacticalUI.style_choice_button(_row_buttons[i], i == _selected_index)


func _show_detail(index: int) -> void:
	for child in _detail_box.get_children():
		_detail_box.remove_child(child)
		child.queue_free()
	if index < 0 or index >= _filtered.size():
		var tip := Label.new()
		tip.text = "选一条查看详情"
		tip.add_theme_font_size_override("font_size", 14)
		tip.add_theme_color_override("font_color", TacticalUI.TEXT_DIM)
		_detail_box.add_child(tip)
		return

	var item := _filtered[index]

	var name_label := Label.new()
	name_label.text = String(item.get("name", ""))
	name_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	name_label.add_theme_font_size_override("font_size", 24)
	name_label.add_theme_color_override("font_color", TacticalUI.TEXT_PRIMARY)
	_detail_box.add_child(name_label)

	var sub := String(item.get("sub", ""))
	if sub != "":
		var sub_label := Label.new()
		sub_label.text = "%s · %s" % [_category_label(String(item.get("cat", ""))), sub]
		sub_label.add_theme_font_size_override("font_size", 12)
		sub_label.add_theme_color_override("font_color", TacticalUI.TEXT_DIM)
		_detail_box.add_child(sub_label)

	_detail_box.add_child(TacticalUI.hline(TacticalUI.BORDER_SUBTLE))

	for pair: Array in item.get("specs", []):
		_detail_box.add_child(_make_stat_row(String(pair[0]), String(pair[1])))

	var desc := String(item.get("desc", ""))
	if desc != "":
		var spacer := Control.new()
		spacer.custom_minimum_size = Vector2(0, 8)
		spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_detail_box.add_child(spacer)
		var desc_label := Label.new()
		desc_label.text = desc
		desc_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		desc_label.add_theme_font_size_override("font_size", 13)
		desc_label.add_theme_color_override("font_color", TacticalUI.TEXT_MUTED)
		_detail_box.add_child(desc_label)


## 一行的写法固定成「左边字段名、右边数值」：整套图鉴读起来是一张表，
## 不同分类之间的数值也好横向对比。
func _make_stat_row(key: String, value: String) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	row.mouse_filter = Control.MOUSE_FILTER_IGNORE

	var key_label := Label.new()
	key_label.text = key
	key_label.custom_minimum_size = Vector2(92, 0)
	key_label.add_theme_font_size_override("font_size", 12)
	key_label.add_theme_color_override("font_color", TacticalUI.TEXT_DIM)
	row.add_child(key_label)

	var value_label := Label.new()
	value_label.text = value
	value_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	value_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	value_label.add_theme_font_size_override("font_size", 13)
	value_label.add_theme_color_override("font_color", TacticalUI.TEXT_PRIMARY)
	row.add_child(value_label)
	return row


func _category_label(cat_id: String) -> String:
	for entry: Array in CATEGORIES:
		if String(entry[0]) == cat_id:
			return String(entry[1])
	return ""


# ---------------------------------------------------------------- 数据

func _build_catalog() -> void:
	_catalog.clear()
	_add_weapons()
	_add_consumables()
	_add_gear()
	_add_attachments()
	_add_ammo()
	_add_mission_items()


## keys 是额外参与搜索的暗串：数据 id、口径 id、专属弹药 id 这类玩家其实会输入、
## 但界面上不显示的东西。搜 "ar15" 的人要能搜到显示名是 M4A1 的那把枪。
func _add_entry(cat: String, name: String, sub: String, desc: String, specs: Array,
		keys := "") -> void:
	_catalog.append({
		"cat": cat,
		"name": name,
		"sub": sub,
		"desc": desc,
		"specs": specs,
		"search": ("%s %s %s %s" % [name, sub, desc, keys]).to_lower(),
	})


## ---- 武器
func _add_weapons() -> void:
	for w: WeaponDef in WeaponDefs.all():
		var rpm := 0
		if w.fire_interval > 0.0:
			rpm = int(round(60.0 / w.fire_interval))
		var range_m := int(round(w.max_range))
		var specs: Array = [
			["类型", WeaponDefs.slot_label(w.slot)],
			["口径", w.caliber],
			["射击模式", _mode_label(w.firing_mode)],
			["射速", "%d 发/分" % rpm],
			["弹匣", "%d 发" % w.mag_size],
			["备弹", "%d 发" % w.reserve],
			["换弹", "%.1f 秒" % w.reload_time],
			["有效射程", "%d 米" % range_m],
			["单发伤害", "%d" % int(round(w.damage))],
			["人机功效", "%.2f" % w.ergonomics],
			["重量", "%.1f kg" % w.weight],
			["携带代价", _weapon_carry_hint(w)],
			["价格", "%d" % w.price],
		]
		if w.pellets > 1:
			specs.append(["弹丸数", "%d 颗/发" % w.pellets])
		if w.shell_reload:
			specs.append(["装填", "逐发压弹"])
		var desc: String = WeaponLore.text(w.id)
		if desc == "":
			desc = "%s 口径的%s，%d 发弹匣，理论射速 %d 发/分，有效射程 %d 米。" % [
				w.caliber, WeaponDefs.slot_label(w.slot), w.mag_size, rpm, range_m]
		_add_entry("weapon", w.display_name, w.caliber, desc, specs,
				"%s %s %s" % [w.id, w.caliber_id, w.ammo_id])


## 一把枪单独压在背上会带来多少体力代价：超过 1kg 的部分按 Loadout 的系数拖慢站定回复。
## 整身负重（插板、弹药、胸挂）另算，这里只说明"换把更重的枪会怎样"。
func _weapon_carry_hint(w: WeaponDef) -> String:
	var free_kg := Loadout.WEAPON_REGEN_FREE_KG
	var per_kg := Loadout.WEAPON_REGEN_PENALTY_PER_KG
	var loss := maxf(0.0, w.weight - free_kg) * per_kg
	if loss < 0.01:
		return "轻，几乎不拖体力"
	return "站定回复 -%d%%" % int(round(loss * 100.0))


func _mode_label(mode: String) -> String:
	match mode:
		"auto":
			return "全自动"
		"semi":
			return "半自动"
		"burst":
			return "三连发"
		"pump":
			return "泵动"
		"bolt":
			return "栓动"
	return mode


## ---- 消耗品：医疗与投掷物混在一张表里，按 id 分开
func _add_consumables() -> void:
	for c: Dictionary in Items.all_consumables():
		var id := String(c.get("id", ""))
		var is_throwable := id in THROWABLE_IDS
		var specs: Array = []
		if not is_throwable:
			_medical_specs(specs, c)
		var stack := int(c.get("stack_max", 1))
		if stack > 1:
			specs.append(["堆叠", "%d 个" % stack])
		var weight := float(c.get("weight", 0.0))
		if weight > 0.0:
			specs.append(["重量", "%.2f kg" % weight])
		specs.append(["价格", "%d" % int(c.get("price", 0))])
		var cat := "throw" if is_throwable else "medical"
		# 医疗物资的右栏提示给「用多久」而不是再写一次「医疗」——
		# 分类已经在左栏标了，同一列重复同一句话是浪费信息位。
		var sub := "投掷物"
		if not is_throwable and c.has("use_time"):
			sub = "%.1f 秒" % float(c["use_time"])
		elif not is_throwable:
			sub = ""
		_add_entry(cat, String(c.get("name", id)), sub,
				String(c.get("desc", "")), specs, id)


## 医疗物资的效果字段一律按「字段存在就列一行」处理：
## 数据表里没有的效果不写，以后加新药只要往 CONSUMABLES 里加字段。
func _medical_specs(specs: Array, c: Dictionary) -> void:
	if c.has("heal"):
		specs.append(["回复生命", "+%d" % int(c["heal"])])
	if bool(c.get("stop_bleed", false)):
		var ratio := float(c.get("bleed_stop_ratio", 1.0))
		if ratio >= 1.0:
			specs.append(["止血", "完全止住"])
		else:
			specs.append(["止血", "压住 %d%%" % int(round(ratio * 100.0))])
	if bool(c.get("fix_fracture", false)):
		specs.append(["骨折", "可固定"])
	if bool(c.get("stop_pain", false)):
		specs.append(["止痛", "可以"])
	if c.has("pain_block"):
		specs.append(["镇痛时长", "%.0f 秒" % float(c["pain_block"])])
	if c.has("blood"):
		specs.append(["补血量", "%d cc" % int(c["blood"])])
	if c.has("limb_heal_amount"):
		specs.append(["肢体回复", "+%d" % int(round(float(c["limb_heal_amount"])))])
	if c.has("limb_lock"):
		specs.append(["肢体锁定", "%.1f 秒" % float(c["limb_lock"])])
	if c.has("splint_recovery"):
		specs.append(["恢复期", "%.0f 秒" % float(c["splint_recovery"])])
	if bool(c.get("adrenaline", false)):
		specs.append(["效果", "短时加速"])
	if c.has("stamina"):
		specs.append(["回复体力", "+%d" % int(c["stamina"])])
	if bool(c.get("revive", false)):
		specs.append(["用途", "倒地自救"])
	if c.has("use_time"):
		specs.append(["使用耗时", "%.1f 秒" % float(c["use_time"])])
	if c.has("use_move_mult"):
		specs.append(["用药移速", "%d%%" % int(round(float(c["use_move_mult"]) * 100.0))])
	if c.has("carry_size"):
		specs.append(["占用格位", "%d" % int(c["carry_size"])])


## ---- 装备护具：防弹衣 / 头盔 / 耳机 / 面罩 / 胸挂
func _add_gear() -> void:
	for g: Dictionary in Items.armor_carriers():
		var id := String(g.get("id", ""))
		var parts: Array[String] = Items.carrier_parts(id)
		var names: PackedStringArray = PackedStringArray()
		for part in parts:
			names.append(Items.plate_part_label(part))
		var specs: Array = [
			["本体重量", "%.1f kg" % float(g.get("weight", 0.0))],
			["可挂部位", "、".join(names) if names.size() > 0 else "无"],
			["插板容量", "%d 块" % Items.carrier_capacity(id)],
			["价格", "%d" % int(g.get("price", 0))],
		]
		_add_entry("gear", String(g.get("name", id)), "防弹衣", String(g.get("desc", "")), specs, id)

	for h: Dictionary in Items.helmets():
		var specs: Array = [
			["挡弹率", "%d%%" % int(round(float(h.get("block", 0.0)) * 100.0))],
			["重量", "%.2f kg" % float(h.get("weight", 0.0))],
			["视野遮挡", "%d%%" % int(round(float(h.get("vision_occlusion", 0.0)) * 100.0))],
			["切型", String(Items.HELMET_CUT_NAMES.get(
					Items.helmet_cut(String(h.get("id", ""))), "无"))],
			["价格", "%d" % int(h.get("price", 0))],
		]
		_add_entry("gear", String(h.get("name", "")), "头盔", String(h.get("desc", "")), specs,
				String(h.get("id", "")))

	for s: Dictionary in Items.headsets():
		var spec := [
			["耳鸣倍率", "×%.2f" % float(s.get("tinnitus_mult", 1.0))],
			["重量", "%.2f kg" % float(s.get("weight", 0.0))],
			["价格", "%d" % int(s.get("price", 0))],
		]
		_add_entry("gear", String(s.get("name", "")), "耳机", String(s.get("desc", "")), spec,
				String(s.get("id", "")))

	for m: Dictionary in Items.masks():
		var spec := [
			["挡弹率", "%d%%" % int(round(float(m.get("block", 0.0)) * 100.0))],
			["等级", "%d 级" % int(m.get("level", 0))],
			["重量", "%.2f kg" % float(m.get("weight", 0.0))],
			["价格", "%d" % int(m.get("price", 0))],
		]
		_add_entry("gear", String(m.get("name", "")), "面罩", String(m.get("desc", "")), spec,
				String(m.get("id", "")))

	for r: Dictionary in Items.rigs():
		var spec := [
			["弹匣位", "%d" % int(r.get("max_magazines", 0))],
			["投掷物位", "%d" % int(r.get("max_throwables", 0))],
			["医疗位", "%d" % int(r.get("max_medical", 0))],
			["重量", "%.2f kg" % float(r.get("weight", 0.0))],
		]
		# 胸挂自带的人机功效惩罚：没有这项就不占一行，别让"无胸挂 -0%"占位。
		var rig_ergo := float(r.get("ergo_penalty", 0.0))
		if rig_ergo > 0.0:
			spec.append(["人机功效", "-%d%%" % int(round(rig_ergo * 100.0))])
		spec.append(["价格", "%d" % int(r.get("price", 0))])
		_add_entry("gear", String(r.get("name", "")), "胸挂", String(r.get("desc", "")), spec,
				String(r.get("id", "")))


## ---- 配件：枪口 / 瞄具 / 握把 / 弹匣 / 枪托 / 配件 / 枪管
## 倍率字段都是「乘在基准值上」，1.0 等于没影响，所以只列出偏离 1.0 的项；
## 全列出来反而每行都是 ×1.00，看不出这把配件到底改了什么。
func _add_attachments() -> void:
	for a: Dictionary in Items.all_attachments():
		var slot := String(a.get("slot", ""))
		var specs: Array = []
		var spread := float(a.get("spread_mult", 1.0))
		if not is_equal_approx(spread, 1.0):
			specs.append(["散布", "×%.2f" % spread])
		var recoil := float(a.get("recoil_mult", 1.0))
		if not is_equal_approx(recoil, 1.0):
			specs.append(["后坐", "×%.2f" % recoil])
		var flash := float(a.get("flash_mult", 1.0))
		if not is_equal_approx(flash, 1.0):
			specs.append(["枪口焰", "×%.2f" % flash])
		var noise := float(a.get("noise_mult", 1.0))
		if not is_equal_approx(noise, 1.0):
			specs.append(["枪声", "×%.2f" % noise])
		# 每发消耗的体力：枪口和枪托都会乘上去，连射时是实打实的续航代价。
		var shot_stamina := float(a.get("stamina_mult", 1.0))
		if not is_equal_approx(shot_stamina, 1.0):
			specs.append(["每发体力", "×%.2f" % shot_stamina])
		specs.append(["价格", "%d" % int(a.get("price", 0))])
		var sub := String(Items.SLOT_NAME.get(slot, slot))
		_add_entry("attach", String(a.get("name", "")), sub, String(a.get("desc", "")), specs,
				"%s %s" % [String(a.get("id", "")), slot])


## ---- 弹药：按口径分组展示，右栏把伤害倍率与穿甲写清楚
func _add_ammo() -> void:
	for a: Dictionary in Items.all_ammo_defs():
		var caliber_id := String(a.get("caliber_id", ""))
		var caliber := String(Items.CALIBER_LABELS.get(caliber_id, caliber_id))
		var specs: Array = [
			["口径", caliber],
			["伤害倍率", "×%.2f" % float(a.get("damage_mult", 1.0))],
			["穿甲修正", "%+.2f" % float(a.get("armor_pen", 0.0))],
		]
		if bool(a.get("tracer", false)):
			specs.append(["曳光", "是"])
		if a.has("pellets"):
			specs.append(["弹丸数", "%d 颗/发" % int(a["pellets"])])
		_add_entry("ammo", String(a.get("name", "")), caliber, String(a.get("desc", "")), specs,
				caliber_id)


## ---- 任务道具：只能局内捡，占背包也占负重
func _add_mission_items() -> void:
	for m: Dictionary in Items.mission_items():
		var specs: Array = [
			["重量", "%.1f kg" % float(m.get("weight", 0.0))],
			["获取", "仅局内拾取"],
		]
		_add_entry("mission", String(m.get("name", "")), "任务道具",
				String(m.get("desc", "")), specs)

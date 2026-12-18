extends "res://scripts/ui/terminal/terminal_app.gd"

## 军需处（QUARTERMASTER）：暗区网格货架。
## 八个分区：武器与装具按份购买实物 / 医疗物资进背包 / 手雷买断并占携带位 /
## 支援标记物占携带位 / 配件与瞄具首购解锁库存 / 弹药按盒进库存。
## 扣款与拥有状态全部走 GameState 现成入口，这里只管展示与交互：
## 点击商品格，或把商品格拖进右侧「结算背包」都能购买。

const TacticalUIScript := preload("res://scripts/ui/tactical_ui.gd")
const ItemsScript := preload("res://scripts/game/items.gd")
const WeaponDefsScript := preload("res://scripts/weapons/weapon_defs.gd")

const CATEGORIES := [
	{"id": "weapon", "name": "武器"},
	{"id": "gear", "name": "装具"},
	{"id": "item", "name": "物品"},
	{"id": "throwable", "name": "手雷"},
	{"id": "support", "name": "支援标记物"},
	{"id": "attachment", "name": "配件"},
	{"id": "optic", "name": "瞄具"},
	{"id": "ammo", "name": "弹药"},
]
## 装具分区下的二级筛选：按部位/类型看货，和塔科夫商人的装备页一样先分大类再分件。
const GEAR_FILTERS := [
	{"id": "all", "name": "全部"},
	{"id": "helmet", "name": "头盔"},
	{"id": "mask", "name": "面罩"},
	{"id": "headset", "name": "耳机"},
	{"id": "carrier", "name": "防弹衣"},
	{"id": "plate", "name": "插板"},
	{"id": "rig", "name": "胸挂"},
]
const GRID_COLUMNS := 3
const SLOT_SIZE := Vector2(196, 132)
const DRAG_TYPE := "supply_item"


## 一个暗区货格：面板不画默认底，由 _draw 自己铺暗底、细格线与四角定位角标。
class GridSlot extends PanelContainer:
	signal picked

	const TacticalUIScript := preload("res://scripts/ui/tactical_ui.gd")

	var item: Dictionary = {}
	var app: Node = null
	var slot_index := 0
	var _hover := false

	func setup(data: Dictionary, index: int, owner_app: Node) -> void:
		item = data
		slot_index = index
		app = owner_app
		custom_minimum_size = Vector2(196, 132)
		size_flags_horizontal = Control.SIZE_EXPAND_FILL
		mouse_filter = Control.MOUSE_FILTER_STOP
		mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND if bool(item.get("can_buy", false)) else Control.CURSOR_ARROW
		add_theme_stylebox_override("panel", StyleBoxEmpty.new())
		tooltip_text = String(item.get("tip", ""))
		name = "Slot_%s_%s" % [String(item.get("cat", "")), String(item.get("id", ""))]
		set_meta("darkzone_grid_slot", true)
		set_meta("slot_category", String(item.get("cat", "")))
		set_meta("slot_id", String(item.get("id", "")))
		mouse_entered.connect(_on_mouse_entered)
		mouse_exited.connect(_on_mouse_exited)
		build_content()

	func _on_mouse_entered() -> void:
		_hover = true
		queue_redraw()

	func _on_mouse_exited() -> void:
		_hover = false
		queue_redraw()

	func _notification(what: int) -> void:
		if what == NOTIFICATION_RESIZED:
			queue_redraw()

	## 暗区网格绘制：深色槽底 + 16px 细格线 + 内嵌定位框 + 四角角标 + 顶部色条。
	func _draw() -> void:
		var w := size.x
		var h := size.y
		if w <= 0.0 or h <= 0.0:
			return
		var can_buy := bool(item.get("can_buy", false))
		var base := TacticalUIScript.SURFACE_CARD
		if not can_buy:
			base = TacticalUIScript.SURFACE_DISABLED
		if _hover and can_buy:
			base = TacticalUIScript.SURFACE_HOVER
		draw_rect(Rect2(Vector2.ZERO, size), base, true)
		# 暗区背景细格线
		var step := 16.0
		var line_col := Color(1.0, 1.0, 1.0, 0.035)
		var x := step
		while x < w:
			draw_line(Vector2(x, 0.0), Vector2(x, h), line_col, 1.0)
			x += step
		var y := step
		while y < h:
			draw_line(Vector2(0.0, y), Vector2(w, y), line_col, 1.0)
			y += step
		# 内嵌货位框
		var inner := TacticalUIScript.ACCENT_DIM if can_buy else TacticalUIScript.BORDER_SUBTLE
		inner.a = 0.55 if can_buy else 0.5
		draw_rect(Rect2(7.0, 7.0, w - 14.0, h - 14.0), inner, false, 1.0)
		# 四角定位角标
		var mark := TacticalUIScript.ACCENT if (_hover and can_buy) else (TacticalUIScript.ACCENT_DIM if can_buy else TacticalUIScript.TEXT_FAINT)
		var arm := 9.0
		var pad := 2.0
		draw_line(Vector2(pad, pad), Vector2(pad + arm, pad), mark, 2.0)
		draw_line(Vector2(pad, pad), Vector2(pad, pad + arm), mark, 2.0)
		draw_line(Vector2(w - pad, pad), Vector2(w - pad - arm, pad), mark, 2.0)
		draw_line(Vector2(w - pad, pad), Vector2(w - pad, pad + arm), mark, 2.0)
		draw_line(Vector2(pad, h - pad), Vector2(pad + arm, h - pad), mark, 2.0)
		draw_line(Vector2(pad, h - pad), Vector2(pad, h - pad - arm), mark, 2.0)
		draw_line(Vector2(w - pad, h - pad), Vector2(w - pad - arm, h - pad), mark, 2.0)
		draw_line(Vector2(w - pad, h - pad), Vector2(w - pad, h - pad - arm), mark, 2.0)
		# 顶部色条：在售亮琥珀，灰掉则弱描边
		draw_rect(Rect2(0.0, 0.0, w, 2.0), TacticalUIScript.ACCENT if can_buy else TacticalUIScript.BORDER_SUBTLE, true)
		# 右下角条码刻度
		var bar_col := TacticalUIScript.TEXT_FAINT
		bar_col.a = 0.6
		var bx := w - 34.0
		var bars := [3.0, 1.0, 2.0, 1.0, 3.0, 2.0, 1.0]
		for i in bars.size():
			draw_rect(Rect2(bx, h - 11.0, float(bars[i]), 4.0), bar_col, true)
			bx += float(bars[i]) + 1.0

	func build_content() -> void:
		var pad := MarginContainer.new()
		pad.add_theme_constant_override("margin_left", 14)
		pad.add_theme_constant_override("margin_right", 14)
		pad.add_theme_constant_override("margin_top", 12)
		pad.add_theme_constant_override("margin_bottom", 10)
		pad.mouse_filter = Control.MOUSE_FILTER_IGNORE
		add_child(pad)
		var col := VBoxContainer.new()
		col.add_theme_constant_override("separation", 3)
		col.mouse_filter = Control.MOUSE_FILTER_IGNORE
		pad.add_child(col)

		var top := HBoxContainer.new()
		top.mouse_filter = Control.MOUSE_FILTER_IGNORE
		col.add_child(top)
		var code := _make_label("%s-%02d" % [String(item.get("code", "ITM")), slot_index + 1], TacticalUIScript.FONT_XS, TacticalUIScript.ACCENT_DIM)
		code.name = "CodeLabel"
		code.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		top.add_child(code)
		var status_col := TacticalUIScript.SUCCESS if bool(item.get("owned", false)) else (TacticalUIScript.ACCENT if bool(item.get("can_buy", false)) else TacticalUIScript.TEXT_DIM)
		var status := _make_label(String(item.get("status", "")), TacticalUIScript.FONT_XS, status_col)
		status.name = "StatusLabel"
		top.add_child(status)

		var name_label := _make_label(String(item.get("name", "")), TacticalUIScript.FONT_MD, TacticalUIScript.TEXT_PRIMARY)
		name_label.name = "NameLabel"
		name_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		name_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		col.add_child(name_label)

		var sub := _make_label(String(item.get("sub", "")), TacticalUIScript.FONT_XS, TacticalUIScript.TEXT_DIM)
		sub.name = "SubLabel"
		sub.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		sub.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		col.add_child(sub)

		var spacer := Control.new()
		spacer.size_flags_vertical = Control.SIZE_EXPAND_FILL
		spacer.mouse_filter = Control.MOUSE_FILTER_IGNORE
		col.add_child(spacer)

		var bottom := HBoxContainer.new()
		bottom.add_theme_constant_override("separation", 6)
		bottom.mouse_filter = Control.MOUSE_FILTER_IGNORE
		col.add_child(bottom)
		var price := _make_label("$%s" % _money(int(item.get("price", 0))), TacticalUIScript.FONT_MD, TacticalUIScript.ACCENT if bool(item.get("can_buy", false)) else TacticalUIScript.TEXT_DIM)
		price.name = "PriceLabel"
		price.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		bottom.add_child(price)

		var buy := Button.new()
		buy.name = "BuyButton"
		buy.text = String(item.get("action", "购买"))
		buy.custom_minimum_size = Vector2(74, 28)
		buy.focus_mode = Control.FOCUS_NONE
		buy.add_theme_font_size_override("font_size", TacticalUIScript.FONT_SM)
		if bool(item.get("can_buy", false)):
			TacticalUIScript.style_primary_button(buy)
		else:
			buy.disabled = true
		buy.pressed.connect(_on_buy_pressed)
		bottom.add_child(buy)

	func _make_label(text: String, font_size: int, color: Color) -> Label:
		var l := Label.new()
		l.text = text
		l.add_theme_font_size_override("font_size", font_size)
		l.add_theme_color_override("font_color", color)
		l.mouse_filter = Control.MOUSE_FILTER_IGNORE
		return l

	func _money(value: int) -> String:
		var s := str(maxi(value, 0))
		var out := ""
		while s.length() > 3:
			out = "," + s.substr(s.length() - 3) + out
			s = s.substr(0, s.length() - 3)
		return s + out

	func _on_buy_pressed() -> void:
		picked.emit()

	## 点击格子本体（按钮自己会吃掉点击，不会重复触发）也购买。
	func _gui_input(event: InputEvent) -> void:
		if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and not event.pressed:
			accept_event()
			picked.emit()

	## 把在售商品拖进右侧「结算背包」即结算购买。
	func _get_drag_data(_at_position: Vector2) -> Variant:
		if not bool(item.get("can_buy", false)):
			return null
		var preview := PanelContainer.new()
		preview.add_theme_stylebox_override("panel", TacticalUIScript.make_box(TacticalUIScript.SURFACE_PRESSED, TacticalUIScript.ACCENT, 0, 1, 10, 6))
		var pl := Label.new()
		pl.text = "拖入背包  %s  $%d" % [String(item.get("name", "")), int(item.get("price", 0))]
		pl.add_theme_font_size_override("font_size", TacticalUIScript.FONT_SM)
		pl.add_theme_color_override("font_color", TacticalUIScript.ACCENT_HOVER)
		preview.add_child(pl)
		set_drag_preview(preview)
		return drag_payload()

	## 拖拽负载（单独拆出，方便检查脚本直接取用，不触发真实拖拽预览）。
	func drag_payload() -> Dictionary:
		if not bool(item.get("can_buy", false)):
			return {}
		return {"type": "supply_item", "cat": String(item.get("cat", "")), "id": String(item.get("id", ""))}


## 右侧结算背包：既是迷你网格背包，也是拖拽落点。
class BackpackDrop extends PanelContainer:
	var app: Node = null
	var _hot := false

	func _ready() -> void:
		_apply_style()

	func _can_drop_data(_at_position: Vector2, data: Variant) -> bool:
		var ok := data is Dictionary and String(data.get("type", "")) == "supply_item"
		if ok:
			_set_hot(true)
		return ok

	func _drop_data(_at_position: Vector2, data: Variant) -> void:
		_set_hot(false)
		if app != null and data is Dictionary:
			app.call("_purchase_from_drag", String(data.get("cat", "")), String(data.get("id", "")))

	func _notification(what: int) -> void:
		if what == NOTIFICATION_DRAG_END or what == NOTIFICATION_MOUSE_EXIT:
			_set_hot(false)

	func _set_hot(value: bool) -> void:
		if _hot == value:
			return
		_hot = value
		_apply_style()

	func _apply_style() -> void:
		var border := TacticalUIScript.ACCENT if _hot else TacticalUIScript.BORDER_SUBTLE
		var bg := TacticalUIScript.SURFACE_HOVER if _hot else TacticalUIScript.SURFACE_CARD
		add_theme_stylebox_override("panel", TacticalUIScript.make_box(bg, border, 0, 1, 10, 10))


var _grid: GridContainer
var _cash: Label
var _feed: Label
var _limits: Label
var _tray: BackpackDrop
var _tabs: Dictionary = {}
var _gear_row: HBoxContainer = null
var _gear_tabs: Dictionary = {}
var _gear_filter := "all"
var _category := "weapon"
var _last_purchase: Dictionary = {}
var _last_error := ""


func _build() -> void:
	name = "SupplyApp"
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	set_meta("app_id", "supply")
	add_theme_constant_override("separation", 8)
	_build_header()
	_build_tabs()
	add_child(TacticalUIScript.hline())
	_build_body()
	_refresh()


func _build_header() -> void:
	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 12)
	add_child(head)

	var titles := VBoxContainer.new()
	titles.add_theme_constant_override("separation", 0)
	titles.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(titles)

	var title := Label.new()
	title.text = "军需处 · QUARTERMASTER"
	title.add_theme_font_size_override("font_size", TacticalUIScript.FONT_MD)
	title.add_theme_color_override("font_color", TacticalUIScript.ACCENT)
	titles.add_child(title)

	var wallet := VBoxContainer.new()
	wallet.add_theme_constant_override("separation", 0)
	wallet.alignment = BoxContainer.ALIGNMENT_CENTER
	head.add_child(wallet)

	var cash_cap := Label.new()
	cash_cap.text = "CREDITS // 余额"
	cash_cap.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	cash_cap.add_theme_font_size_override("font_size", TacticalUIScript.FONT_XS)
	cash_cap.add_theme_color_override("font_color", TacticalUIScript.TEXT_DIM)
	wallet.add_child(cash_cap)

	_cash = Label.new()
	_cash.name = "CashLabel"
	_cash.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_cash.add_theme_font_size_override("font_size", TacticalUIScript.FONT_LG)
	_cash.add_theme_color_override("font_color", TacticalUIScript.ACCENT)
	wallet.add_child(_cash)


func _build_tabs() -> void:
	var row := HBoxContainer.new()
	row.name = "CategoryTabs"
	row.add_theme_constant_override("separation", 6)
	add_child(row)
	for cat in CATEGORIES:
		var id := String(cat.get("id", ""))
		var btn := Button.new()
		btn.name = "Tab_" + id
		btn.text = String(cat.get("name", ""))
		btn.focus_mode = Control.FOCUS_NONE
		btn.custom_minimum_size = Vector2(108, 32)
		btn.add_theme_font_size_override("font_size", TacticalUIScript.FONT_BODY)
		btn.pressed.connect(_set_category.bind(id))
		btn.set_meta("category", id)
		row.add_child(btn)
		_tabs[id] = btn
	# 装具二级筛选条：只有切到装具分区才显示。
	_gear_row = HBoxContainer.new()
	_gear_row.name = "GearFilters"
	_gear_row.add_theme_constant_override("separation", 4)
	_gear_row.visible = false
	add_child(_gear_row)
	for gf in GEAR_FILTERS:
		var gid := String(gf.get("id", ""))
		var gbtn := Button.new()
		gbtn.name = "GearFilter_" + gid
		gbtn.text = String(gf.get("name", gid))
		gbtn.focus_mode = Control.FOCUS_NONE
		gbtn.custom_minimum_size = Vector2(76, 28)
		gbtn.add_theme_font_size_override("font_size", TacticalUIScript.FONT_SM)
		gbtn.pressed.connect(_set_gear_filter.bind(gid))
		gbtn.set_meta("gear_filter", gid)
		_gear_row.add_child(gbtn)
		_gear_tabs[gid] = gbtn


func _build_body() -> void:
	var split := HBoxContainer.new()
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	split.add_theme_constant_override("separation", 12)
	add_child(split)

	var scroll := ScrollContainer.new()
	scroll.name = "ShopScroll"
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	split.add_child(scroll)

	_grid = GridContainer.new()
	_grid.name = "ShopGrid"
	_grid.columns = GRID_COLUMNS
	_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_grid.add_theme_constant_override("h_separation", 8)
	_grid.add_theme_constant_override("v_separation", 8)
	_grid.set_meta("darkzone_grid", true)
	_grid.set_meta("columns", GRID_COLUMNS)
	scroll.add_child(_grid)

	var rail := PanelContainer.new()
	var rail_box := TacticalUIScript.make_box(TacticalUIScript.SURFACE, TacticalUIScript.BORDER_SUBTLE, 0, 1, 10, 10)
	rail.add_theme_stylebox_override("panel", rail_box)
	rail.custom_minimum_size = Vector2(196, 0)
	rail.size_flags_vertical = Control.SIZE_EXPAND_FILL
	split.add_child(rail)

	var col := VBoxContainer.new()
	col.add_theme_constant_override("separation", 6)
	rail.add_child(col)

	var bag_title := Label.new()
	bag_title.text = "结算背包 // BAG"
	bag_title.add_theme_font_size_override("font_size", TacticalUIScript.FONT_SM)
	bag_title.add_theme_color_override("font_color", TacticalUIScript.ACCENT)
	col.add_child(bag_title)

	_tray = BackpackDrop.new()
	_tray.name = "BackpackTray"
	_tray.app = self
	_tray.set_meta("supply_drop_target", true)
	col.add_child(_tray)

	var tray_col := VBoxContainer.new()
	tray_col.add_theme_constant_override("separation", 6)
	_tray.add_child(tray_col)

	var tray_grid := GridContainer.new()
	tray_grid.name = "TrayGrid"
	tray_grid.columns = 3
	tray_grid.add_theme_constant_override("h_separation", 4)
	tray_grid.add_theme_constant_override("v_separation", 4)
	tray_grid.set_meta("darkzone_grid", true)
	for i in 6:
		var cell := PanelContainer.new()
		cell.custom_minimum_size = Vector2(48, 30)
		cell.add_theme_stylebox_override("panel", TacticalUIScript.make_box(TacticalUIScript.SURFACE_DISABLED, TacticalUIScript.BORDER_SUBTLE, 0, 1, 2, 2))
		var tick := ColorRect.new()
		tick.color = TacticalUIScript.ACCENT_DIM
		tick.custom_minimum_size = Vector2(10, 2)
		tick.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
		tick.size_flags_vertical = Control.SIZE_SHRINK_END
		tick.mouse_filter = Control.MOUSE_FILTER_IGNORE
		cell.add_child(tick)
		tray_grid.add_child(cell)
	tray_col.add_child(tray_grid)

	_feed = Label.new()
	_feed.name = "FeedLabel"
	_feed.text = ""
	_feed.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_feed.custom_minimum_size = Vector2(0, 36)
	_feed.add_theme_font_size_override("font_size", TacticalUIScript.FONT_SM)
	_feed.add_theme_color_override("font_color", TacticalUIScript.TEXT_MUTED)
	col.add_child(_feed)

	col.add_child(TacticalUIScript.hline())

	_limits = Label.new()
	_limits.name = "LimitsLabel"
	_limits.add_theme_font_size_override("font_size", TacticalUIScript.FONT_XS)
	_limits.add_theme_color_override("font_color", TacticalUIScript.TEXT_MUTED)
	col.add_child(_limits)


func _set_category(id: String) -> void:
	if not _tabs.has(id):
		return
	_category = id
	_refresh()


func _set_gear_filter(id: String) -> void:
	if not _gear_tabs.has(id):
		return
	_gear_filter = id
	_refresh()


func _refresh() -> void:
	if _grid == null:
		return
	_cash.text = "$%s" % _money(int(GameState.credits))
	for id in _tabs.keys():
		var btn: Button = _tabs[id]
		var cat_name := String(id)
		for c in CATEGORIES:
			if String(c.get("id", "")) == id:
				cat_name = String(c.get("name", id))
		btn.text = "%s %d" % [cat_name, _tab_count(String(id))]
		TacticalUIScript.style_tab_button(btn, String(id) == _category)
	if _gear_row != null:
		_gear_row.visible = _category == "gear"
	for fid in _gear_tabs.keys():
		TacticalUIScript.style_choice_button(_gear_tabs[fid], String(fid) == _gear_filter)
	for c in _grid.get_children():
		_grid.remove_child(c)
		c.queue_free()
	var rows := _entries(_category)
	for i in rows.size():
		var slot := GridSlot.new()
		slot.setup(rows[i], i, self)
		slot.picked.connect(_on_slot_picked.bind(slot))
		_grid.add_child(slot)
	_limits.text = "携带配额\n手雷 %d / %d\n支援标记 %d / %d" % [
		_throwable_total(), GameState.max_throwables(),
		GameState.support_carry_total(), GameState.support_carry_limit()]


func _on_slot_picked(slot: GridSlot) -> void:
	if slot == null or not is_instance_valid(slot):
		return
	_attempt_purchase(slot.item)


## 生成某个分区的货格数据。字段：cat/id/name/sub/price/owned/status/can_buy/action/tip/code。
func _entries(category: String) -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	match category:
		"gear":
			out.append_array(_gear_entries())
		"weapon":
			for w in WeaponDefsScript.all():
				var wid := String(w.id)
				if WeaponDefsScript.ui_hidden(wid) or WeaponDefsScript.is_special(wid):
					continue
				var copies := GameState.weapon_copies(wid)
				var owned := copies > 0
				var unlocked := GameState.weapon_unlocked(wid)
				var gate: Dictionary = GameState.tree_gate("weapon", wid)
				var wprice := GameState.weapon_price_of(wid)
				var can_buy := unlocked and wprice > 0 and not GameState.armory_active()
				var action := "购买"
				var status := "在售"
				var tip := "每次购买得到一把实物；阵亡只失去带进场的那一把，战备库里的备用枪保留。"
				if owned:
					action = "再购一把"
					status = "已拥有"
					tip = "再购一把会新增一份实物库存；阵亡只失去带进场的那一把。"
				if not unlocked:
					can_buy = false
					action = "未解锁"
					status = "未解锁"
					tip = String(gate.get("text", "升级树尚未解锁"))
				elif GameState.armory_active():
					can_buy = false
					action = "已拥有" if owned else "未解锁"
				var held := "∞" if copies >= 999 else str(copies)
				out.append({
					"cat": "weapon", "id": wid, "code": "WPN",
					"name": String(w.display_name),
					"sub": "口径 %s · 实物 %s" % [String(w.caliber), held],
					"price": wprice,
					"owned": owned, "status": status, "can_buy": can_buy, "action": action, "tip": tip,
				})
		"item":
			for raw_id in GameState.MEDICAL_SHOP_IDS:
				var iid := String(raw_id)
				var item: Dictionary = ItemsScript.item(iid)
				var held := GameState.item_count(iid)
				var stack_cap := GameState.medical_stack_max(iid)
				var full := stack_cap > 0 and held >= stack_cap
				out.append({
					"cat": "item", "id": iid, "code": "MED",
					"name": String(item.get("name", iid)),
					"sub": "医疗物资 · 背包 %d / %d" % [held, stack_cap],
					"price": int(item.get("price", 0)),
					"owned": false, "status": "已满" if full else "在售",
					"can_buy": not full, "action": "已达上限" if full else "购买",
					"tip": "背包里已到堆叠上限。" if full else "付款后直接放进背包。",
				})
		"throwable":
			var t_cap := GameState.max_throwables()
			var t_total := _throwable_total()
			for raw_id in GameState.THROWABLE_IDS:
				var tid := String(raw_id)
				var owned := GameState.throwable_owned(tid)
				var carry := int(GameState.deployed_throwables.get(tid, 0))
				var full := t_total >= t_cap
				var status := "未买断"
				if owned:
					status = "已装备" if carry > 0 else "已买断"
				if full:
					status = "已满"
				out.append({
					"cat": "throwable", "id": tid, "code": "THR",
					"name": String(GameState.THROWABLE_NAMES.get(tid, tid)),
					"sub": "携带 %d · 总配额 %d / %d" % [carry, t_total, t_cap],
					"price": GameState.throwable_price_of(tid),
					"owned": owned, "status": status, "can_buy": not full,
					"action": "已达上限" if full else ("买断" if not owned else "购买"),
					"tip": "手雷携带上限 %d 已满。" % t_cap if full else "购买后立即占 1 个手雷携带位，上限 %d。" % t_cap,
				})
		"support":
			var s_cap := GameState.support_carry_limit()
			var s_total := GameState.support_carry_total()
			for raw_id in GameState.SUPPORT_MARKER_IDS:
				var sid := String(raw_id)
				var owned := GameState.support_owned(sid)
				var unlocked := GameState.support_unlocked(sid)
				var carry := GameState.support_carry_count(sid)
				var full := s_total >= s_cap
				var can_buy := unlocked and not full
				var action := "已达上限" if full else ("买断" if not owned else "购买")
				var status := "已装备" if carry > 0 else ("已买断" if owned else "在售")
				var tip := "购买后立即占 1 个支援标记携带位，上限 %d。" % s_cap
				# 携带位已满优先于未解锁提示：此时任何标记物都买不了，按钮统一显示「已达上限」。
				if full:
					action = "已达上限"
					status = "已满"
					tip = "支援标记携带上限 %d 已满。" % s_cap
				elif not unlocked:
					action = "未解锁"
					status = "未解锁"
					var gate: Dictionary = GameState.tree_gate("support", sid)
					tip = String(gate.get("text", "升级树尚未解锁"))
				out.append({
					"cat": "support", "id": sid, "code": "SUP",
					"name": GameState.support_name(sid),
					"sub": "携带 %d · 总配额 %d / %d" % [carry, s_total, s_cap],
					"price": GameState.support_price(sid),
					"owned": owned, "status": status, "can_buy": can_buy, "action": action, "tip": tip,
				})
		"attachment", "optic":
			# 配件/瞄具买断制：首次购入记买断权并进库存；已买断后按标价补一件实体。
			var want_slot := "optic" if category == "optic" else ""
			for raw_a in ItemsScript.all_attachments():
				var adef: Dictionary = raw_a
				var aid := String(adef.get("id", ""))
				var aslot := String(adef.get("slot", ""))
				var aprice := int(adef.get("price", 0))
				if aprice <= 0 or aid == ItemsScript.default_attachment(aslot):
					continue
				if category == "optic" and aslot != "optic":
					continue
				if category == "attachment" and aslot == "optic":
					continue
				var aowned := GameState.owned_attachment(aid)
				var gate: Dictionary = GameState.tree_gate("attachment", aid)
				var unlocked := bool(gate.get("ok", true))
				var held := GameState.item_count(aid)
				var can_buy := unlocked
				var action := "买断" if not aowned else "补购"
				var status := "已买断" if aowned else "在售"
				var tip := "买断后进背包网格，可拖到枪卡上安装。"
				if not unlocked:
					action = "未解锁"
					status = "未解锁"
					tip = String(gate.get("text", "升级树尚未解锁"))
				out.append({
					"cat": category, "id": aid, "code": "OPT" if category == "optic" else "ATT",
					"name": String(adef.get("name", aid)),
					"sub": "%s · 库存 %d" % [String(ItemsScript.SLOT_NAME.get(aslot, aslot)), held],
					"price": aprice,
					"owned": aowned, "status": status, "can_buy": can_buy, "action": action, "tip": tip,
				})
		"ammo":
			# 弹药按盒（30 发）出售，单价沿用部署整备价 AMMO_DEPLOY_PRICE。
			for raw_ammo in ItemsScript.all_ammo_defs():
				var mdef: Dictionary = raw_ammo
				var mid := String(mdef.get("id", ""))
				var cal := String(mdef.get("caliber_id", ""))
				var held := GameState.item_count(mid)
				out.append({
					"cat": "ammo", "id": mid, "code": "AMO",
					"name": String(mdef.get("name", mid)),
					"sub": "%s · 库存 %d 发" % [String(ItemsScript.CALIBER_LABELS.get(cal, cal)), held],
					"price": GameState.AMMO_DEPLOY_PRICE,
					"owned": false, "status": "在售", "can_buy": true, "action": "购买",
					"tip": "一盒 30 发，付款后直接进入背包；口径须与枪械匹配。",
				})
	return out


## 分区标签上的件数：装具显示全部件数，不被二级筛选影响。
func _tab_count(id: String) -> int:
	if id != "gear":
		return _entries(id).size()
	var keep := _gear_filter
	_gear_filter = "all"
	var total := _gear_entries().size()
	_gear_filter = keep
	return total


## 装具货格：头盔 / 面罩 / 耳机 / 防弹衣 / 插板 / 胸挂，每次购买新增一件实物（走 GameState.buy_gear）。
## 价格、挡弹率、重量直接取 Items 真源，和部署台/升级树同一口径。
func _gear_entries() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	var want := _gear_filter
	if want == "all" or want == "helmet":
		for helmet in ItemsScript.helmets():
			var hid := String(helmet.get("id", ""))
			var hprice := int(helmet.get("price", 0))
			if hprice <= 0:
				continue
			var cut := String(ItemsScript.HELMET_CUT_NAMES.get(ItemsScript.helmet_cut(hid), ""))
			out.append(_gear_card(hid, String(helmet.get("name", hid)), "HLM",
				"%s · 护头 %d%% · %.1f kg" % [cut,
					int(round(float(helmet.get("block", 0.0)) * 100.0)), float(helmet.get("weight", 0.0))],
				hprice))
	if want == "all" or want == "mask":
		for mask in ItemsScript.masks():
			var mkid := String(mask.get("id", ""))
			var mprice := int(mask.get("price", 0))
			if mprice <= 0:
				continue
			out.append(_gear_card(mkid, String(mask.get("name", mkid)), "MSK",
				"挡脸 %d%% · %.2f kg" % [
					int(round(float(mask.get("block", 0.0)) * 100.0)), float(mask.get("weight", 0.0))],
				mprice))
	if want == "all" or want == "headset":
		for headset in ItemsScript.headsets():
			var hsid := String(headset.get("id", ""))
			var hsprice := int(headset.get("price", 0))
			if hsprice <= 0:
				continue
			out.append(_gear_card(hsid, String(headset.get("name", hsid)), "HDS",
				"耳鸣 %d%% · %.2f kg" % [
					int(round(float(headset.get("tinnitus_mult", 1.0)) * 100.0)), float(headset.get("weight", 0.0))],
				hsprice))
	if want == "all" or want == "carrier":
		for carrier in ItemsScript.armor_carriers():
			var cid := String(carrier.get("id", ""))
			var cprice := int(carrier.get("price", 0))
			if cprice <= 0:
				continue
			out.append(_gear_card(cid, String(carrier.get("name", cid)), "ARM",
				"%d 个挂板位 · %.1f kg" % [ItemsScript.carrier_parts(cid).size(), float(carrier.get("weight", 0.0))],
				cprice))
	if want == "all" or want == "plate":
		for mat in ItemsScript.plate_materials():
			var mid := String(mat.get("id", ""))
			for lv in ItemsScript.plate_levels():
				var lvl := int(lv.get("level", 0))
				if lvl <= 0:
					continue
				var pid := GameState.plate_gear_id(mid, lvl)
				out.append(_gear_card(pid, "%s插板 %s" % [String(mat.get("name", mid)), String(lv.get("name", ""))], "PLT",
					"挡弹 %d%% · %.1f kg" % [
						int(round(ItemsScript.plate_block(mid, lvl) * 100.0)), float(mat.get("weight", 0.0))],
					ItemsScript.plate_price(mid, lvl)))
	if want == "all" or want == "rig":
		for rig in ItemsScript.rigs():
			var rid := String(rig.get("id", ""))
			var rprice := int(rig.get("price", 0))
			if rprice <= 0:
				continue
			out.append(_gear_card(rid, String(rig.get("name", rid)), "RIG",
				"弹匣 %d · 投掷 %d · 医疗 %d" % [int(rig.get("max_magazines", 0)),
					int(rig.get("max_throwables", 0)), int(rig.get("max_medical", 0))],
				rprice))
	return out


func _gear_card(id: String, name: String, code: String, sub: String, price: int) -> Dictionary:
	var gate: Dictionary = GameState.tree_gate(GameState.gear_kind(id), GameState.gear_unlock_target(id))
	# gear_unlocked() 额外放行开局三件与 0 价默认件；每次购买新增一件实物库存。
	var unlocked := GameState.gear_unlocked(id)
	var copies := GameState.gear_copies(id)
	var owned := copies > 0
	var can_buy := unlocked and price > 0 and not GameState.armory_active()
	var action := "购买"
	var status := "在售"
	var tip := "每次购买得到一件实物，可在部署台配装上阵。"
	if owned:
		action = "再购一件" if unlocked else "已拥有"
		status = "已拥有"
		tip = "再购一件会新增一份实物库存；阵亡只失去穿进场的这一件，战备库里的备件保留。"
	if not unlocked:
		can_buy = false
		action = "未解锁"
		status = "未解锁"
		tip = String(gate.get("text", "升级树尚未解锁"))
	elif GameState.armory_active():
		can_buy = false
	# 实物库存：和武器货格一样在副标题标出持有份数（全解锁/0 价默认件视为无限）。
	var held := "∞" if copies >= 999 else str(copies)
	var shown_sub := "%s · 实物 %s" % [sub, held] if price > 0 else sub
	return {
		"cat": "gear", "id": id, "code": code, "name": name, "sub": shown_sub, "price": price,
		"owned": owned, "status": status, "can_buy": can_buy, "action": action, "tip": tip,
	}

func _throwable_total() -> int:
	var total := 0
	for raw_id in GameState.THROWABLE_IDS:
		total += int(GameState.deployed_throwables.get(String(raw_id), 0))
	return total


func _purchase_from_drag(category: String, id: String) -> void:
	purchase(category, id)


## 对外统一的购买入口（拖拽落点与自检也走这里）。
func purchase(category: String, id: String) -> bool:
	for e in _entries(category):
		if String(e.get("id", "")) == id:
			return _attempt_purchase(e)
	_last_error = "未找到商品：%s/%s" % [category, id]
	_set_feed(_last_error, TacticalUIScript.DANGER)
	return false


func _attempt_purchase(entry: Dictionary) -> bool:
	if not bool(entry.get("can_buy", false)):
		_last_error = String(entry.get("tip", "该商品当前不可购买。"))
		_set_feed(_last_error, TacticalUIScript.DANGER)
		return false
	var cat := String(entry.get("cat", ""))
	var id := String(entry.get("id", ""))
	var price := int(entry.get("price", 0))
	var display_name := String(entry.get("name", id))
	var before := int(GameState.credits)
	var ok := false
	match cat:
		"gear":
			ok = GameState.buy_gear(id)
		"weapon":
			ok = GameState.buy_weapon(id)
		"item":
			ok = GameState.buy_item(id)
		"throwable":
			ok = _buy_throwable(id, price)
		"support":
			ok = _buy_support(id, price)
		"attachment", "optic":
			ok = _buy_attachment(id, price)
		"ammo":
			ok = _buy_ammo_box(id, price)
	if not ok:
		_last_error = "购买失败：余额不足或未满足购买条件（%s）" % display_name
		_set_feed(_last_error, TacticalUIScript.DANGER)
		return false
	var spent := maxi(0, before - int(GameState.credits))
	_last_purchase = {"cat": cat, "id": id, "name": display_name, "price": price, "spent": spent}
	_last_error = ""
	if spent > 0:
		_set_feed("已购入「%s」  -$%s" % [display_name, _money(spent)], TacticalUIScript.SUCCESS)
	else:
		_set_feed("已购入「%s」" % display_name, TacticalUIScript.SUCCESS)
	_refresh()
	return true


## 手雷：首次购买走 buy_throwable() 买断；再次购买或已买断后按单价补一枚携带，
## 总额受 GameState.max_throwables() 限制，满了不扣款。
func _buy_throwable(id: String, price: int) -> bool:
	if _throwable_total() >= GameState.max_throwables():
		return false
	if not GameState.throwable_owned(id):
		if not GameState.buy_throwable(id):
			return false
		GameState.deployed_throwables[id] = int(GameState.deployed_throwables.get(id, 0)) + 1
		return true
	if not GameState.spend(price):
		return false
	GameState.deployed_throwables[id] = int(GameState.deployed_throwables.get(id, 0)) + 1
	GameState.persist_progress()
	return true


## 支援标记物：首次购买走 buy_support() 买断；再次购买按单价补一枚携带，
## 总额受 GameState.support_carry_limit() 限制，用 bump_support_carry() 占位，满了不扣款。
func _buy_support(id: String, price: int) -> bool:
	if GameState.support_carry_total() >= GameState.support_carry_limit():
		return false
	if not GameState.support_owned(id):
		if not GameState.support_unlocked(id):
			return false
		if not GameState.buy_support(id):
			return false
		GameState.bump_support_carry(id, 1)
		return true
	if not GameState.spend(price):
		return false
	if not GameState.bump_support_carry(id, 1):
		# 抢占失败（并发/上限变化）把刚扣的钱退回去。
		if GameState.economy_enabled and not GameState.infinite_funds:
			GameState.credits += price
		return false
	GameState.persist_progress()
	return true


## 配件/瞄具：首次走 buy_item() 买断（含升级树门禁）；已买断后按标价补一件库存实体。
func _buy_attachment(id: String, price: int) -> bool:
	if not GameState.owned_attachment(id):
		return GameState.buy_item(id)
	if not GameState.spend(price):
		return false
	GameState.add_item(id, 1)
	GameState.persist_progress()
	return true


## 弹药按盒出售：一盒 30 发，扣一次整备价，直接进库存。
func _buy_ammo_box(id: String, price: int) -> bool:
	if not ItemsScript.is_ammo(id):
		return false
	if not GameState.spend(price):
		return false
	GameState.add_item(id, 30)
	GameState.persist_progress()
	return true


func _set_feed(text: String, color: Color) -> void:
	if _feed == null:
		return
	_feed.text = text
	_feed.add_theme_color_override("font_color", color)
	_feed.set_meta("last_text", text)


func _money(value: int) -> String:
	var s := str(maxi(value, 0))
	var out := ""
	while s.length() > 3:
		out = "," + s.substr(s.length() - 3) + out
		s = s.substr(0, s.length() - 3)
	return s + out

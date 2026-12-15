extends "res://scripts/ui/terminal/terminal_app.gd"

## 已停用（2026-12-09）：战利品在撤离结算时自动出售，桌面不再挂 PAWN。
## 代码保留备用，恢复时把本文件加回 terminal_desktop.gd 的 APPS 即可。
##
## PAWN 寄卖：把库存里不要的消耗品挂出去卖。报价与税全部读 GameState.pawn_*，
## 界面只负责列出来和按「卖一件」；先出最破的那件，和医疗使用同一个顺序。

const TacticalUIScript := preload("res://scripts/ui/tactical_ui.gd")
const GearDamageScript := preload("res://scripts/game/gear_damage.gd")

var _list: VBoxContainer
var _detail: VBoxContainer
var _entries: Array[Dictionary] = []
var _selected := ""


func _build() -> void:
	var split := HBoxContainer.new()
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	split.add_theme_constant_override("separation", 14)
	add_child(split)

	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(260, 0)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	split.add_child(scroll)
	_list = VBoxContainer.new()
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.add_theme_constant_override("separation", 2)
	scroll.add_child(_list)

	var right := ScrollContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	split.add_child(right)
	_detail = VBoxContainer.new()
	_detail.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_detail.add_theme_constant_override("separation", 6)
	right.add_child(_detail)

	_refresh()


func _refresh() -> void:
	_entries = GameState.pawn_listing()
	for c in _list.get_children():
		c.queue_free()
	for e in _entries:
		var btn := Button.new()
		btn.text = "%s ×%d" % [String(e.get("name", "")), int(e.get("count", 0))]
		btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		btn.custom_minimum_size = Vector2(0, 28)
		btn.add_theme_font_size_override("font_size", TacticalUIScript.FONT_BODY)
		btn.pressed.connect(_select.bind(String(e.get("id", ""))))
		_list.add_child(btn)
	if not _entries.is_empty():
		var keep := _selected
		var found := false
		for e in _entries:
			if String(e.get("id", "")) == keep:
				found = true
		_select(keep if found else String(_entries[0].get("id", "")))
	else:
		_selected = ""
		_show_empty()


func _show_empty() -> void:
	for c in _detail.get_children():
		c.queue_free()
	var l := Label.new()
	l.text = "库存里没有可卖的东西"
	l.add_theme_font_size_override("font_size", TacticalUIScript.FONT_BODY)
	l.add_theme_color_override("font_color", TacticalUIScript.TEXT_MUTED)
	_detail.add_child(l)


func _select(id: String) -> void:
	_selected = id
	for c in _detail.get_children():
		c.queue_free()
	var entry := {}
	for e in _entries:
		if String(e.get("id", "")) == id:
			entry = e
			break
	if entry.is_empty():
		_show_empty()
		return

	var title := Label.new()
	title.text = String(entry.get("name", ""))
	title.add_theme_font_size_override("font_size", TacticalUIScript.FONT_TITLE)
	title.add_theme_color_override("font_color", TacticalUIScript.TEXT_PRIMARY)
	_detail.add_child(title)

	var market := Label.new()
	market.text = "今日行情 ×%.2f" % GameState.pawn_market_mult()
	market.add_theme_font_size_override("font_size", TacticalUIScript.FONT_SM)
	market.add_theme_color_override("font_color", TacticalUIScript.TEXT_MUTED)
	_detail.add_child(market)

	var tiers: Dictionary = entry.get("tiers", {})
	var prices: Dictionary = entry.get("price", {})
	for t in [GearDamageScript.INTACT, GearDamageScript.WORN, GearDamageScript.BROKEN]:
		var n := int(tiers.get(t, 0))
		if n <= 0:
			continue
		var row := Label.new()
		row.text = "%s ×%d · 每件 $%d" % [GearDamageScript.tier_name(t), n, int(prices.get(t, 0))]
		row.add_theme_font_size_override("font_size", TacticalUIScript.FONT_BODY)
		row.add_theme_color_override("font_color", TacticalUIScript.TEXT_PRIMARY)
		_detail.add_child(row)

	var sell := Button.new()
	sell.text = "卖一件"
	sell.custom_minimum_size = Vector2(120, 34)
	sell.add_theme_font_size_override("font_size", TacticalUIScript.FONT_BODY)
	TacticalUIScript.style_primary_button(sell)
	sell.pressed.connect(_on_sell.bind(id))
	_detail.add_child(sell)

	var cash := Label.new()
	cash.text = "余额 $%d" % int(GameState.credits)
	cash.add_theme_font_size_override("font_size", TacticalUIScript.FONT_SM)
	cash.add_theme_color_override("font_color", TacticalUIScript.ACCENT)
	_detail.add_child(cash)


func _on_sell(id: String) -> void:
	var res := GameState.pawn_sell(id)
	if bool(res.get("ok", false)):
		_refresh()

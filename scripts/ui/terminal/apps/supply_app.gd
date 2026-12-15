extends "res://scripts/ui/terminal/terminal_app.gd"

## SUPPLY.NET：网上商城。左分类、右商品卡片，购买走 GameState.buy_item()，
## 和部署台同一个扣款入口，价格也读同一份定义。

const TacticalUIScript := preload("res://scripts/ui/tactical_ui.gd")
const ItemsScript := preload("res://scripts/game/items.gd")

const CATEGORIES := [
	{"id": "medical", "name": "医疗"},
	{"id": "throwable", "name": "投掷物"},
]

var _grid: VBoxContainer
var _cash: Label
var _category := "medical"


func _build() -> void:
	var split := HBoxContainer.new()
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	split.add_theme_constant_override("separation", 14)
	add_child(split)

	var side := VBoxContainer.new()
	side.custom_minimum_size = Vector2(160, 0)
	side.add_theme_constant_override("separation", 6)
	split.add_child(side)

	for cat in CATEGORIES:
		var btn := Button.new()
		btn.text = String(cat.get("name", ""))
		btn.custom_minimum_size = Vector2(0, 36)
		btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		btn.add_theme_font_size_override("font_size", TacticalUIScript.FONT_BODY)
		btn.pressed.connect(_set_category.bind(String(cat.get("id", ""))))
		side.add_child(btn)

	_cash = Label.new()
	_cash.add_theme_font_size_override("font_size", TacticalUIScript.FONT_SM)
	_cash.add_theme_color_override("font_color", TacticalUIScript.ACCENT)
	side.add_child(_cash)

	var scroll := ScrollContainer.new()
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	split.add_child(scroll)

	_grid = VBoxContainer.new()
	_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_grid.add_theme_constant_override("separation", 6)
	scroll.add_child(_grid)

	_refresh()


func _set_category(id: String) -> void:
	_category = id
	_refresh()


func _refresh() -> void:
	_cash.text = "$%d" % int(GameState.credits)
	for c in _grid.get_children():
		c.queue_free()
	if _category == "throwable":
		for id in GameState.THROWABLE_IDS:
			_add_card(String(id), String(GameState.THROWABLE_NAMES.get(id, id)),
				int(GameState.THROWABLE_PRICES.get(id, 0)))
	else:
		for id in GameState.MEDICAL_SHOP_IDS:
			var item: Dictionary = ItemsScript.item(String(id))
			_add_card(String(id), String(item.get("name", id)), int(item.get("price", 0)))


func _add_card(id: String, display_name: String, price: int) -> void:
	var card := PanelContainer.new()
	card.add_theme_stylebox_override("panel",
		TacticalUIScript.make_box(TacticalUIScript.SURFACE_CARD, TacticalUIScript.BORDER_SUBTLE))
	_grid.add_child(card)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)
	card.add_child(row)

	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	row.add_child(box)

	var name_label := Label.new()
	name_label.text = display_name
	name_label.add_theme_font_size_override("font_size", TacticalUIScript.FONT_BODY)
	name_label.add_theme_color_override("font_color", TacticalUIScript.TEXT_PRIMARY)
	box.add_child(name_label)

	var price_label := Label.new()
	price_label.text = "$%d · 持有 %d" % [price, GameState.item_count(id)]
	price_label.add_theme_font_size_override("font_size", TacticalUIScript.FONT_SM)
	price_label.add_theme_color_override("font_color", TacticalUIScript.TEXT_MUTED)
	box.add_child(price_label)

	var buy := Button.new()
	buy.text = "购买"
	buy.custom_minimum_size = Vector2(96, 34)
	buy.add_theme_font_size_override("font_size", TacticalUIScript.FONT_BODY)
	TacticalUIScript.style_primary_button(buy)
	buy.pressed.connect(_on_buy.bind(id))
	row.add_child(buy)


func _on_buy(id: String) -> void:
	if GameState.buy_item(id):
		_refresh()

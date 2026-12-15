extends "res://scripts/ui/terminal/terminal_app.gd"

## ARMORY 军械库：左边看有哪些枪、能不能用，右边换这把枪的配件。
## 解锁看升级树（weapon_unlocked），买断与装配都走 GameState 现成入口，
## 这里不重复实现规则；特殊武器（WeaponDefs.is_special）不能改装，界面直接不给动。

const TacticalUIScript := preload("res://scripts/ui/tactical_ui.gd")
const ItemsScript := preload("res://scripts/game/items.gd")
const WeaponDefsScript := preload("res://scripts/weapons/weapon_defs.gd")

const SLOT_LABELS := {
	"muzzle": "枪口", "optic": "瞄具", "grip": "握把", "mag": "弹匣",
	"stock": "枪托", "light": "手电/激光", "barrel": "枪管",
}

var _list: VBoxContainer
var _detail: VBoxContainer
var _weapon_id := ""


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


func _weapons() -> Array[Dictionary]:
	var out: Array[Dictionary] = []
	for w in WeaponDefsScript.all():
		if WeaponDefsScript.ui_hidden(String(w.id)):
			continue
		out.append({
			"id": String(w.id),
			"name": String(w.display_name),
			"caliber": String(w.caliber),
			"special": WeaponDefsScript.is_special(String(w.id)),
		})
	return out


func _refresh() -> void:
	for c in _list.get_children():
		c.queue_free()
	var rows := _weapons()
	for row in rows:
		var id := String(row.get("id", ""))
		var btn := Button.new()
		btn.text = "%s%s" % [String(row.get("name", "")), "  ✓" if GameState.weapon_available(id) else ""]
		btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		btn.custom_minimum_size = Vector2(0, 28)
		btn.add_theme_font_size_override("font_size", TacticalUIScript.FONT_BODY)
		btn.pressed.connect(_select.bind(id))
		_list.add_child(btn)
	if rows.is_empty():
		return
	var keep := _weapon_id
	var exists := false
	for row in rows:
		if String(row.get("id", "")) == keep:
			exists = true
	_select(keep if exists else String(rows[0].get("id", "")))


func _select(id: String) -> void:
	_weapon_id = id
	for c in _detail.get_children():
		c.queue_free()
	var def: WeaponDef = WeaponDefsScript.by_id(id)
	if def == null or String(def.id) == "":
		return
	_detail.add_child(_label(def.display_name, TacticalUIScript.FONT_TITLE, TacticalUIScript.TEXT_PRIMARY))
	_detail.add_child(_label("%s · %s" % [def.caliber, _status_text(id)], TacticalUIScript.FONT_SM, TacticalUIScript.TEXT_MUTED))

	if not GameState.weapon_owned(id) and GameState.weapon_unlocked(id):
		var buy := Button.new()
		buy.text = "买断 $%d" % GameState.weapon_price_of(id)
		buy.custom_minimum_size = Vector2(140, 32)
		buy.add_theme_font_size_override("font_size", TacticalUIScript.FONT_BODY)
		TacticalUIScript.style_primary_button(buy)
		buy.pressed.connect(_on_buy.bind(id))
		_detail.add_child(buy)

	if WeaponDefsScript.is_special(id):
		_add_attachment_rows(id, true)
		return
	_add_attachment_rows(id, false)


func _add_attachment_rows(id: String, readonly: bool) -> void:
	for slot in ItemsScript.SLOTS:
		var row := HBoxContainer.new()
		row.add_theme_constant_override("separation", 8)
		row.add_child(_label(String(SLOT_LABELS.get(slot, slot)), TacticalUIScript.FONT_BODY, TacticalUIScript.TEXT_MUTED))
		var options := ItemsScript.attachments_for_slot(slot)
		var option := OptionButton.new()
		option.custom_minimum_size = Vector2(260, 30)
		option.add_theme_font_size_override("font_size", TacticalUIScript.FONT_BODY)
		option.disabled = readonly
		var current := GameState.get_attachment(id, slot)
		var picked := 0
		var idx := 0
		for a in options:
			var aid := String(a.get("id", ""))
			if not ItemsScript.attachment_allowed(aid, id, slot):
				continue
			if not GameState.owned_attachment(aid) and aid != current:
				continue
			option.add_item(String(a.get("name", aid)), idx)
			option.set_item_metadata(idx, aid)
			if aid == current:
				picked = idx
			idx += 1
		if idx > 0:
			option.select(picked)
			option.item_selected.connect(_on_slot_changed.bind(id, slot, option))
		row.add_child(option)
		_detail.add_child(row)


func _on_slot_changed(index: int, weapon_id: String, slot: String, option: OptionButton) -> void:
	var aid := String(option.get_item_metadata(index))
	if GameState.equip_attachment(weapon_id, slot, aid):
		GameState.persist_progress()
	_select(weapon_id)


func _on_buy(id: String) -> void:
	if GameState.buy_weapon(id):
		_refresh()


func _status_text(id: String) -> String:
	if GameState.weapon_available(id):
		return "可用"
	if not GameState.weapon_unlocked(id):
		return "未授权"
	if not GameState.weapon_owned(id):
		return "未买断"
	return "未授权"


func _label(text: String, size: int, color: Color) -> Label:
	var l := Label.new()
	l.text = text
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	return l

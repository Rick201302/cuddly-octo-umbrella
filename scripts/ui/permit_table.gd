extends VBoxContainer

## 授权表 PERMIT：按 kind 分组，一行一项，带「还差什么」和授权按钮。
## 大厅的生涯·许可页和 RAVEN 终端的 PERMIT 软件都用这一份，不各写一遍。

signal unlock_requested(node_id: String)

const TacticalUIScript := preload("res://scripts/ui/tactical_ui.gd")

## 分组名：kind 是 progression.gd 里的内部键，这里是给玩家看的。
const KIND_NAMES := {
	"weapon": "枪械", "attachment": "配件", "consumable": "消耗品",
	"carrier": "携行具", "plate": "插板", "helmet": "头盔",
	"mask": "面罩", "headset": "耳机", "rig": "胸挂", "device": "装置",
	"support": "支援", "equipment": "装具", "deployable": "部署物",
}


func build(profile) -> void:
	add_theme_constant_override("separation", 2)
	var groups := {}
	var order: Array = []
	for raw in profile.NODES:
		var n: Dictionary = raw
		var kind := String(n.get("kind", ""))
		if not groups.has(kind):
			groups[kind] = []
			order.append(kind)
		groups[kind].append(n)

	for kind in order:
		var list: Array = groups[kind]
		var owned := 0
		for n in list:
			if profile.has(String(n.get("id", ""))):
				owned += 1
		add_child(_group_header(String(KIND_NAMES.get(kind, kind)), owned, list.size()))
		for n in list:
			add_child(_permit_row(n, profile))


func _group_header(title: String, owned: int, total: int) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	row.custom_minimum_size = Vector2(0, 30)
	var left := Label.new()
	left.text = title
	left.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	left.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	left.add_theme_font_size_override("font_size", TacticalUIScript.FONT_MD)
	left.add_theme_color_override("font_color", TacticalUIScript.TEXT_PRIMARY)
	row.add_child(left)
	var right := Label.new()
	right.text = "%d / %d" % [owned, total]
	right.add_theme_font_size_override("font_size", TacticalUIScript.FONT_SM)
	right.add_theme_color_override("font_color", TacticalUIScript.TEXT_DIM)
	row.add_child(right)
	return row


## 一行授权项：名字 + 说明 + 还差什么 + 价格按钮。
func _permit_row(node: Dictionary, profile) -> HBoxContainer:
	var node_id := String(node.get("id", ""))
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 12)

	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", 2)
	row.add_child(box)

	var name_label := Label.new()
	name_label.text = String(node.get("name", node_id))
	name_label.add_theme_font_size_override("font_size", 15)
	name_label.add_theme_color_override("font_color", TacticalUIScript.TEXT_PRIMARY)
	box.add_child(name_label)

	var desc := Label.new()
	var desc_text := String(node.get("desc", ""))
	if not profile.has(node_id):
		var req := String(profile.unlock_requirement_text(node_id))
		if req != "":
			desc_text += "　·　" + req
	desc.text = desc_text
	desc.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	desc.add_theme_font_size_override("font_size", 12)
	desc.add_theme_color_override("font_color", TacticalUIScript.TEXT_MUTED)
	box.add_child(desc)

	var state := String(profile.node_state(node_id))
	if state == "unlocked":
		var tag := Label.new()
		tag.text = "已授权"
		tag.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		tag.add_theme_font_size_override("font_size", 13)
		tag.add_theme_color_override("font_color", TacticalUIScript.TEXT_DIM)
		row.add_child(tag)
		return row

	var cost := int(profile.node_price(node_id))
	var button := Button.new()
	button.text = "授权 $%d" % cost
	button.custom_minimum_size = Vector2(150, 36)
	button.add_theme_font_size_override("font_size", TacticalUIScript.FONT_BODY)
	if state == "ready":
		TacticalUIScript.style_primary_button(button)
		button.pressed.connect(func() -> void: unlock_requested.emit(node_id))
	else:
		button.disabled = true
		button.add_theme_color_override("font_color", TacticalUIScript.TEXT_DISABLED)
		button.add_theme_color_override("font_disabled_color", TacticalUIScript.TEXT_DISABLED)
	row.add_child(button)
	return row

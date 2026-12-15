extends "res://scripts/ui/terminal/terminal_app.gd"

## PERMIT：授权表。内容就是大厅那页共用的 PermitTable，解锁后原地重画。

const TacticalUIScript := preload("res://scripts/ui/tactical_ui.gd")
const PermitTableScript := preload("res://scripts/ui/permit_table.gd")


func _build() -> void:
	_rebuild()


func _rebuild() -> void:
	for c in get_children():
		c.queue_free()
	var profile = GameState.profile

	var head := Label.new()
	head.text = "$%d · 等级 %d / %d" % [int(GameState.credits), int(profile.level), int(profile.MAX_LEVEL)]
	head.add_theme_font_size_override("font_size", TacticalUIScript.FONT_MD)
	head.add_theme_color_override("font_color", TacticalUIScript.ACCENT)
	add_child(head)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	add_child(scroll)

	var table := PermitTableScript.new()
	table.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	table.unlock_requested.connect(_on_unlock)
	scroll.add_child(table)
	table.build(profile)


func _on_unlock(node_id: String) -> void:
	if not GameState.profile.unlock(node_id):
		return
	_rebuild()

extends "res://scripts/ui/terminal/terminal_app.gd"

## 升级树 App：生涯基地的 RAVEN 终端里直接打开，与大厅生涯页共用同一份 UpgradeTreeView。
## 节点购买（扣美金、写解锁标记、存档）全在视图里走 GameState.profile.unlock()，这里只管外壳与提示。

const TacticalUIScript := preload("res://scripts/ui/tactical_ui.gd")
const UpgradeTreeViewScript := preload("res://scripts/ui/upgrade_tree_view.gd")

var tree_view: Control = null


func _build() -> void:
	name = "UpgradeApp"
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	set_meta("app_id", "upgrade")
	add_theme_constant_override("separation", 8)

	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 12)
	add_child(head)

	var titles := VBoxContainer.new()
	titles.add_theme_constant_override("separation", 0)
	titles.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(titles)

	var title := Label.new()
	title.text = "升级树 · UPGRADE TREE"
	title.add_theme_font_size_override("font_size", TacticalUIScript.FONT_MD)
	title.add_theme_color_override("font_color", TacticalUIScript.ACCENT)
	titles.add_child(title)

	var sub := Label.new()
	sub.name = "UpgradeHint"
	sub.text = "点节点花美金解锁购买权；解锁后到军火库「购买」页买断（武器在军需处买），再到军火库装备。"
	sub.add_theme_font_size_override("font_size", TacticalUIScript.FONT_XS)
	sub.add_theme_color_override("font_color", TacticalUIScript.TEXT_DIM)
	titles.add_child(sub)
	add_child(TacticalUIScript.hline())

	tree_view = UpgradeTreeViewScript.new()
	tree_view.name = "UpgradeTreeView"
	tree_view.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	tree_view.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(tree_view)
	tree_view.connect("node_unlocked", _on_node_unlocked)


## 视图内部已刷新节点与顶栏；这里留作扩展点（比如以后同步终端其它面板）。
func _on_node_unlocked(_node_id: String) -> void:
	pass

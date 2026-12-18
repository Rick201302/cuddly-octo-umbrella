extends VBoxContainer
## 升级树共享视图：思维导图渲染 + 节点购买交互，大厅生涯页与 RAVEN 终端「升级树」App 共用。
## 只负责树本身（顶栏美金/等级、滚动画布、节点按钮、连线）；页面外壳、返回按钮由宿主提供。
## 交互沿用原大厅 PAGE_TREE：点节点即调 GameState.profile.unlock()（扣美金、写解锁标记、存档），
## 解锁成功后通过 node_unlocked 信号通知宿主刷新自己的头部/每日任务面板。

signal node_unlocked(node_id: String)

const COLOR_ACCENT := Color(0.96, 0.71, 0.24, 1.0)
const COLOR_ACCENT_HOVER := Color(1.0, 0.80, 0.36, 1.0)
const COLOR_TEXT := Color(0.93, 0.95, 0.96, 1.0)
const COLOR_TEXT_SUB := Color(0.70, 0.75, 0.79, 1.0)
const COLOR_TEXT_OFF := Color(0.44, 0.49, 0.53, 1.0)
const COLOR_SURFACE_HI := Color(0.06, 0.075, 0.09, 1.0)
const COLOR_SURFACE_CARD := Color(0.085, 0.105, 0.125, 1.0)
const COLOR_SELECTED := Color(0.45, 0.33, 0.12, 1.0)
const COLOR_BORDER := Color(0.27, 0.32, 0.37, 1.0)
const COLOR_LINE := Color(0.17, 0.21, 0.25, 1.0)
const COLOR_RULE := Color(0.96, 0.71, 0.24, 1.0)
const COLOR_TEXT_DARK := Color(0.04, 0.05, 0.06, 1.0)

## 思维导图布局：根在左、前置链往右长，每条支线各占一条横向带。
## 位置全部按 needs 现算，不写死坐标——以后加节点、改前置，图自己会重新排。
const TREE_ROOT_W := 172.0
const TREE_ROOT_H := 104.0
const TREE_ROOT_X := 8.0
const TREE_CAT_X := 200.0
const TREE_CAT_W := 112.0
const TREE_CAT_H := 34.0
const TREE_ITEM_X := 328.0
const TREE_NODE_W := 158.0
const TREE_NODE_H := 42.0
const TREE_COL_STEP := 180.0
const TREE_ROW_STEP := 56.0
const TREE_BAND_GAP := 24.0

## 支线顺序与显示名。kind 对应 Progression.NODES 里的 kind。
const TREE_BRANCHES := [
	["weapon", "武器"],
	["attachment", "瞄具与配件"],
	["consumable", "医疗与消耗品"],
	["carrier", "护甲载体"],
	["plate", "插板"],
	["helmet", "头盔"],
	["mask", "面罩"],
	["headset", "战术耳机"],
	["rig", "胸挂"],
	["device", "夜视与光学设备"],
	["support", "支援标记弹"],
	["equipment", "手持道具"],
	["deployable", "部署物"],
]

var _tree_canvas: Control = null
var _tree_points: Label = null
var _tree_root_points: Label = null
var _tree_nodes: Dictionary = {}
var _tree_links: Array = []
var _tree_width := 0.0
## 每条支线的分类标签中心 y：用来画主干母线（根 → 母线 → 各条支线）。
var _tree_branch_centers: Array = []
var _built := false


func _init() -> void:
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_theme_constant_override("separation", 8)


func _ready() -> void:
	ensure_built()


## 幂等构建：可以现在就建，也可以等进树后再建。
func ensure_built() -> void:
	if _built:
		return
	_built = true
	_construct()


func _construct() -> void:
	var bar := HBoxContainer.new()
	bar.name = "TreeBar"
	bar.add_theme_constant_override("separation", 18)
	add_child(bar)
	_tree_points = Label.new()
	_tree_points.name = "TreePoints"
	_tree_points.add_theme_font_size_override("font_size", 14)
	_tree_points.add_theme_color_override("font_color", COLOR_TEXT)
	bar.add_child(_tree_points)

	var scroll := ScrollContainer.new()
	scroll.name = "TreeScroll"
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	scroll.vertical_scroll_mode = ScrollContainer.SCROLL_MODE_AUTO
	add_child(scroll)

	var canvas := Control.new()
	canvas.name = "TreeCanvas"
	canvas.custom_minimum_size = Vector2(1200.0, 900.0)
	canvas.draw.connect(_draw_tree_links.bind(canvas))
	scroll.add_child(canvas)
	_tree_canvas = canvas

	_build_tree_graph()
	_refresh_tree_graph()


## 宿主切回本页时调用：重刷节点状态、价格与连线颜色。
func refresh() -> void:
	ensure_built()
	_refresh_tree_graph()


## 购买单个节点（点击节点或程序调用都走这里）。成功返回 true 并发出 node_unlocked。
func unlock_node(node_id: String) -> bool:
	ensure_built()
	if not GameState.profile.unlock(node_id):
		return false
	_refresh_tree_graph()
	node_unlocked.emit(node_id)
	return true


## 树里的节点按钮数量（不含分类标签）。
func node_count() -> int:
	var count := 0
	for id in _tree_nodes:
		if not String(id).begins_with("cat_"):
			count += 1
	return count


func node_button(node_id: String) -> Button:
	if not _tree_nodes.has(node_id):
		return null
	var node = _tree_nodes[node_id]
	return node as Button


## 一次性把根、每条支线、所有节点摆好，并把连线端点记下来。
func _build_tree_graph() -> void:
	_tree_nodes.clear()
	_tree_links.clear()
	_tree_branch_centers.clear()
	_tree_width = 0.0
	for child in _tree_canvas.get_children():
		child.free()

	var y := 18.0
	for branch in TREE_BRANCHES:
		y = _build_tree_branch(String(branch[0]), String(branch[1]), y)
	var total_h := maxf(y + 18.0, 420.0)

	# 根节点竖向居中在整张图的左缘。
	var root_y := total_h * 0.5 - TREE_ROOT_H * 0.5
	_build_tree_root(Vector2(TREE_ROOT_X, root_y))
	_build_tree_spine(root_y + TREE_ROOT_H * 0.5)

	_tree_canvas.custom_minimum_size = Vector2(maxf(_tree_width + 40.0, 980.0), total_h)


## 主干母线：根 → 一条竖线 → 各条支线的分类标签。
## 每条支线各自画一条从根出发的曲线会叠成一团，母线只有一条竖线，读起来是一棵树。
func _build_tree_spine(root_cy: float) -> void:
	if _tree_branch_centers.is_empty():
		return
	var min_y := root_cy
	var max_y := root_cy
	for cy in _tree_branch_centers:
		min_y = minf(min_y, float(cy))
		max_y = maxf(max_y, float(cy))
	var bus_x := TREE_CAT_X - 28.0
	_tree_links.append({
		"from": Vector2(TREE_ROOT_X + TREE_ROOT_W, root_cy),
		"to": Vector2(bus_x, root_cy),
		"child": "",
	})
	_tree_links.append({
		"from": Vector2(bus_x, min_y),
		"to": Vector2(bus_x, max_y),
		"child": "",
	})
	for cy in _tree_branch_centers:
		_tree_links.append({
			"from": Vector2(bus_x, float(cy)),
			"to": Vector2(TREE_CAT_X, float(cy)),
			"child": "",
		})


## 摆一条支线：按 chain_depth 分列（层数 = 列），同列的节点往下排。
## 返回这条支线下方可用的 y，下一条支线接着往下走。
func _build_tree_branch(kind: String, title_text: String, top: float) -> float:
	var by_depth: Dictionary = {}
	var order: Dictionary = {}
	var index := 0
	for n: Dictionary in GameState.profile.NODES:
		if String(n.get("kind", "")) != kind:
			continue
		var d: int = int(GameState.profile.chain_depth(String(n["id"])))
		if not by_depth.has(d):
			by_depth[d] = []
		(by_depth[d] as Array).append(n)
		order[String(n["id"])] = index
		index += 1

	# 行号：同一列里按"父节点落在第几行"排，父在上子也在上。
	# 这样每个分支基本是一条横线，不会两条链的连线来回交叉。
	var row_of: Dictionary = {}
	var depth_keys: Array = by_depth.keys()
	depth_keys.sort()
	for d in depth_keys:
		var items: Array = by_depth[d]
		items.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
			var ra := int(row_of.get(String(a.get("needs", "")), -1))
			var rb := int(row_of.get(String(b.get("needs", "")), -1))
			if ra != rb:
				return ra < rb
			return int(order[String(a["id"])]) < int(order[String(b["id"])]))
		for i in items.size():
			row_of[String((items[i] as Dictionary)["id"])] = i

	var max_rows := 1
	for d in depth_keys:
		max_rows = maxi(max_rows, (by_depth[d] as Array).size())
	var band_h := maxf(float(max_rows) * TREE_ROW_STEP, TREE_CAT_H + 12.0)
	var cat_y := top + band_h * 0.5 - TREE_CAT_H * 0.5

	var cat := _make_tree_category("cat_" + kind, title_text)
	cat.position = Vector2(TREE_CAT_X, cat_y)
	cat.size = Vector2(TREE_CAT_W, TREE_CAT_H)
	_tree_canvas.add_child(cat)
	_tree_nodes["cat_" + kind] = cat
	_tree_branch_centers.append(cat_y + TREE_CAT_H * 0.5)

	for d in depth_keys:
		var items: Array = by_depth[d]
		for n: Dictionary in items:
			var node_id := String(n["id"])
			var btn := _make_tree_node(n)
			var x: float = TREE_ITEM_X + float(d) * TREE_COL_STEP
			var py: float = top + float(row_of[node_id]) * TREE_ROW_STEP
			btn.position = Vector2(x, py)
			btn.size = Vector2(TREE_NODE_W, TREE_NODE_H)
			_tree_canvas.add_child(btn)
			_tree_nodes[node_id] = btn
			_tree_width = maxf(_tree_width, x + TREE_NODE_W)

			# 连线：有前置就连前置，没前置就连到本支线的分类节点。
			var need := String(n.get("needs", ""))
			var from_pos := Vector2(TREE_CAT_X + TREE_CAT_W, cat_y + TREE_CAT_H * 0.5)
			if need != "" and _tree_nodes.has(need):
				var parent: Control = _tree_nodes[need]
				from_pos = Vector2(parent.position.x + parent.size.x,
						parent.position.y + parent.size.y * 0.5)
			_tree_links.append({
				"from": from_pos,
				"to": Vector2(x, py + TREE_NODE_H * 0.5),
				"child": node_id,
			})
	return top + band_h + TREE_BAND_GAP


func _build_tree_root(pos: Vector2) -> void:
	var panel := PanelContainer.new()
	panel.name = "TreeRoot"
	panel.position = pos
	panel.size = Vector2(TREE_ROOT_W, TREE_ROOT_H)
	panel.custom_minimum_size = Vector2(TREE_ROOT_W, TREE_ROOT_H)
	panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	panel.add_theme_stylebox_override("panel", _make_style(COLOR_SURFACE_CARD, COLOR_BORDER, 0, 1))
	_tree_canvas.add_child(panel)

	var pad := MarginContainer.new()
	pad.mouse_filter = Control.MOUSE_FILTER_IGNORE
	pad.add_theme_constant_override("margin_left", 16)
	pad.add_theme_constant_override("margin_right", 14)
	pad.add_theme_constant_override("margin_top", 12)
	pad.add_theme_constant_override("margin_bottom", 12)
	panel.add_child(pad)

	var box := VBoxContainer.new()
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_theme_constant_override("separation", 6)
	pad.add_child(box)

	var title := Label.new()
	title.text = "升级树"
	title.add_theme_font_size_override("font_size", 18)
	title.add_theme_color_override("font_color", COLOR_TEXT)
	box.add_child(title)

	_tree_root_points = Label.new()
	_tree_root_points.add_theme_font_size_override("font_size", 13)
	_tree_root_points.add_theme_color_override("font_color", COLOR_TEXT_SUB)
	_tree_root_points.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_tree_root_points)


func _make_tree_category(cat_name: String, title_text: String) -> Control:
	var box := HBoxContainer.new()
	box.name = cat_name
	box.add_theme_constant_override("separation", 8)
	box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	var bar := ColorRect.new()
	bar.color = COLOR_RULE
	bar.custom_minimum_size = Vector2(2, 0)
	bar.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(bar)
	var label := Label.new()
	label.text = title_text
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	label.add_theme_font_size_override("font_size", 14)
	label.add_theme_color_override("font_color", COLOR_TEXT_SUB)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	box.add_child(label)
	return box


func _make_tree_node(n: Dictionary) -> Button:
	var btn := Button.new()
	btn.name = "Node_" + String(n["id"])
	btn.focus_mode = Control.FOCUS_NONE
	btn.clip_text = true
	btn.alignment = HORIZONTAL_ALIGNMENT_CENTER
	btn.add_theme_font_size_override("font_size", 13)
	btn.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	btn.set_meta("node_id", String(n["id"]))
	btn.pressed.connect(_on_unlock_node.bind(btn, n))
	return btn


## 节点样式：思维导图里的节点比列表按钮窄，左右内边距收到 8px。
func _tree_node_style(bg: Color, border: Color, border_width: int = 1) -> StyleBoxFlat:
	var style := _make_style(bg, border, 0, border_width)
	style.content_margin_left = 8
	style.content_margin_right = 8
	style.content_margin_top = 4
	style.content_margin_bottom = 4
	return style


## 刷新所有节点的文案与三种状态（已解锁 / 可点 / 前置未满足），并重画连线。
func _refresh_tree_graph() -> void:
	var profile = GameState.profile
	var summary := "$%d · 等级 %d / %d" % [
		int(GameState.credits), int(profile.level), int(profile.MAX_LEVEL)]
	if _tree_points != null:
		_tree_points.text = summary
	if _tree_root_points != null:
		_tree_root_points.text = summary

	for id in _tree_nodes:
		var key := String(id)
		if key.begins_with("cat_"):
			continue
		var btn: Button = _tree_nodes[key]
		var n: Dictionary = profile.node_def(key)
		if n.is_empty():
			continue
		var node_name := String(n.get("name", key))
		var desc := String(n.get("desc", ""))
		# 代价按美金显示：树里已经没有技能点这一层货币了。
		var cost := profile.node_price(key)
		var gate := ""
		if int(n.get("level", 1)) > 1:
			gate = "Lv%d" % int(n.get("level", 1))
		elif String(n.get("quest", "")) != "":
			gate = "任务"
		if profile.has(key):
			btn.text = "✓ " + node_name
			btn.tooltip_text = desc
			btn.disabled = true
			var done := _tree_node_style(COLOR_SELECTED, COLOR_ACCENT)
			for state in ["normal", "hover", "pressed", "disabled"]:
				btn.add_theme_stylebox_override(state, done)
			_set_font_colors(btn, COLOR_TEXT_DARK, COLOR_TEXT_DARK)
			btn.add_theme_color_override("font_disabled_color", COLOR_TEXT_DARK)
			continue

		var text := "%s · $%d" % [node_name, cost]
		if gate != "":
			text += " " + gate
		btn.text = text
		if profile.can_unlock(key):
			btn.tooltip_text = desc
			btn.disabled = false
			_bind_hover(btn, _tree_node_style(COLOR_SURFACE_CARD, COLOR_BORDER))
			_set_font_colors(btn, COLOR_TEXT, COLOR_TEXT)
		else:
			btn.tooltip_text = "%s\n缺少：%s" % [desc, profile.unlock_requirement_text(key)]
			btn.disabled = true
			var locked := _tree_node_style(COLOR_SURFACE_HI, COLOR_LINE)
			for state in ["normal", "hover", "pressed", "disabled"]:
				btn.add_theme_stylebox_override(state, locked)
			_set_font_colors(btn, COLOR_TEXT_OFF, COLOR_TEXT_OFF)
			btn.add_theme_color_override("font_disabled_color", COLOR_TEXT_OFF)

	_tree_canvas.queue_redraw()


## 连线画在 canvas 的 draw 信号里：三次贝塞尔，颜色跟着子节点状态走。
func _draw_tree_links(canvas: Control) -> void:
	var profile = GameState.profile
	for link: Dictionary in _tree_links:
		var from: Vector2 = link["from"]
		var to: Vector2 = link["to"]
		var child := String(link.get("child", ""))
		var color := COLOR_LINE
		if child == "":
			# 根 → 支线的主干：比节点连线更实，一眼能顺着读完所有支线。
			color = COLOR_TEXT_SUB
		elif profile.has(child):
			color = COLOR_ACCENT
		elif profile.can_unlock(child):
			color = COLOR_TEXT_SUB
		var width := 2.5 if child == "" else 2.0
		# 母线的竖段和横向短接头走直线，套贝塞尔会鼓成一个圈。
		if absf(to.x - from.x) < 0.5 or absf(to.y - from.y) < 0.5:
			canvas.draw_line(from, to, color, width, true)
		else:
			var dx := clampf((to.x - from.x) * 0.55, 10.0, 64.0)
			var points := PackedVector2Array()
			for i in 17:
				var t := float(i) / 16.0
				points.append(_curve_point(from, from + Vector2(dx, 0.0),
						to - Vector2(dx, 0.0), to, t))
			canvas.draw_polyline(points, color, width, true)
		canvas.draw_circle(to, 3.0 if child == "" else 2.5, color)


func _curve_point(p0: Vector2, p1: Vector2, p2: Vector2, p3: Vector2, t: float) -> Vector2:
	var u := 1.0 - t
	return p0 * (u * u * u) + p1 * (3.0 * u * u * t) + p2 * (3.0 * u * t * t) + p3 * (t * t * t)


func _on_unlock_node(_btn: Button, node: Dictionary) -> void:
	unlock_node(String(node["id"]))


# ---------------------------------------------------------------- 样式工具（与原大厅 PAGE_TREE 一致）

func _make_style(bg: Color, border: Color, _radius: int = 0, border_width: int = 1) -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = bg
	style.border_color = border
	style.set_border_width_all(border_width)
	style.set_corner_radius_all(0)
	style.anti_aliasing = false
	style.content_margin_left = 16
	style.content_margin_right = 16
	style.content_margin_top = 9
	style.content_margin_bottom = 9
	return style


func _bind_hover(button: Button, normal: StyleBoxFlat) -> void:
	var hover := normal.duplicate() as StyleBoxFlat
	hover.border_color = COLOR_ACCENT_HOVER
	button.set_meta("normal_style", normal)
	button.set_meta("hover_style", hover)
	button.set_meta("base_bg", normal.bg_color)
	button.add_theme_stylebox_override("normal", normal)
	button.add_theme_stylebox_override("hover", hover)
	button.add_theme_stylebox_override("pressed", normal)
	button.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND


func _set_font_colors(button: Button, base: Color, hover: Color) -> void:
	button.add_theme_color_override("font_color", base)
	button.add_theme_color_override("font_hover_color", hover)
	button.add_theme_color_override("font_pressed_color", hover)
	button.add_theme_color_override("font_disabled_color", COLOR_TEXT_OFF)

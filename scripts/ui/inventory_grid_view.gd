extends Control

## 部署台 / 军火库的「出战携行网格」：暗区式拖拽摆格（从 inventory_ui.gd 抽出的纯视图组件）。
##
## 只负责显示与拖拽，落格规则、分区与旋转全部交给 InventoryModel（和背包同一套）。
## 已携带的投掷物/医疗按库存 key 建卡（一件一格、副行写数量/规格），三个枪位以
## gun:<slot>:<wid> 的 weapon extra 卡进网格。左键拖动、右键或 R 旋转：放进合法格 = 摆放，
## 拖出网格 = 收回（不携带）；宿主监听 layout_changed 回写 loadout / 部署字典。
## 当前胸挂摆不下的东西不进格子，而是列在网格下方的「未摆下」托盘里，可以再拖回网格。

signal layout_changed
signal card_activated(key: String)
signal feedback(text: String)
## 单击只选中并交给宿主检视；双击才激活携带/装备动作，拖动不被贪心装备打断。
signal card_focused(key: String)
signal card_hovered(key: String)

const TacticalUIScript := preload("res://scripts/ui/tactical_ui.gd")
const InventoryModelScript := preload("res://scripts/game/inventory_model.gd")

const CELL_DEFAULT := 56.0
const GAP := 2.0
const DRAG_THRESHOLD := 6.0
const TRAY_TOP := 8.0
const TRAY_TITLE_H := 20.0
const KIND_COLOR := {
	"weapon": Color(0.66, 0.46, 0.32, 1.0),
	"consumable": Color(0.75, 0.32, 0.32, 1.0),
	"medical": Color(0.75, 0.32, 0.32, 1.0),
	"throwable": Color(0.78, 0.62, 0.30, 1.0),
	"ammo": Color(0.78, 0.62, 0.30, 1.0),
	"equipment": Color(0.38, 0.62, 0.42, 1.0),
	"deployable": Color(0.38, 0.62, 0.42, 1.0),
}

## 模型实例：和背包共用 InventoryModel，但不碰 GameState，写回由宿主完成。
var _model = InventoryModelScript.new()
## 格子边长：背包/补给页默认 56，配装台仓库/出战双盘用 48 以便 1280 宽并排。
var cell_size := CELL_DEFAULT
## 拖出本网格松手时的外部落点回调：(key, rot, global_pos) -> bool，true = 外部已接收。
var external_drop_handler := Callable()
var _grid: Control = null
var _ghost: ColorRect = null
var _ghost_label: Label = null
var _cols := 5
var _rows := 4
var _tray_shown := false
var _tray_offset := 0.0
## key -> 卡片字典（key/id/kind/base_w/base_h/w/h/cell/rot/name/sub/color/node）
var _cards: Dictionary = {}
## 宿主给的 extras 规格（gun:<slot>:<wid> -> {id,kind,base_w,base_h}），托盘排版要用。
var _extra_spec: Dictionary = {}
var _names: Dictionary = {}
var _subs: Dictionary = {}
var _colors: Dictionary = {}
var _selected_key := ""
var _hover_key := ""
var _press_key := ""
var _press_pos := Vector2.ZERO
var _dragging := false
var _drag_key := ""
var _drag_rot := 0
var _drag_base_w := 1
var _drag_base_h := 1
var _last_feedback := ""


# ================================================================ 对外接口

## 用宿主给的数据重建棋盘：rig = 当前胸挂，counts = 已携带物资 id->数量（决定 canonical 卡），
## extras = 枪位 [{key,id,kind:"weapon",base_w,base_h}]。同一胸挂下重复调用会保留仍合法的旧摆放。
func set_state(rig: String, counts: Dictionary, extras: Array, names: Dictionary = {},
		subs: Dictionary = {}, colors: Dictionary = {}) -> void:
	_build_nodes()
	_names = names.duplicate()
	_subs = subs.duplicate()
	_colors = colors.duplicate()
	_extra_spec.clear()
	for raw in extras:
		if typeof(raw) != TYPE_DICTIONARY:
			continue
		var d: Dictionary = raw
		var key := String(d.get("key", ""))
		if key == "":
			continue
		_extra_spec[key] = {
			"id": String(d.get("id", key)), "kind": String(d.get("kind", "general")),
			"base_w": maxi(1, int(d.get("base_w", 1))), "base_h": maxi(1, int(d.get("base_h", 1))),
		}
	_end_drag_state()
	_model.replace_counts(counts)
	_model.set_extras(extras)
	_model.reconcile(rig)
	rebuild()

func rebuild() -> void:
	_build_nodes()
	for ch in _grid.get_children():
		_grid.remove_child(ch)
		ch.queue_free()
	_cards.clear()
	var grid_sz := _model.grid_size()
	_cols = maxi(1, grid_sz.x)
	_rows = maxi(1, grid_sz.y)
	var grid_w := float(_cols) * cell_size
	var grid_h := float(_rows) * cell_size
	# 先给「未摆下」托盘排版，算出网格节点需要的高度。
	var tray_items: Array = []
	var tx := 0.0
	var ty := 0.0
	var row_h := 0.0
	for raw in unfit_keys():
		var key := String(raw)
		var want := _want_for(key)
		if want.is_empty():
			continue
		var cw := float(int(want.get("base_w", 1))) * cell_size
		var chh := float(int(want.get("base_h", 1))) * cell_size
		if tx > 0.0 and tx + cw > grid_w + 0.5:
			tx = 0.0
			ty += row_h + 4.0
			row_h = 0.0
		tray_items.append({"key": key, "pos": Vector2(tx, ty)})
		tx += cw + 4.0
		row_h = maxf(row_h, chh)
	_tray_shown = not tray_items.is_empty()
	_tray_offset = grid_h + TRAY_TOP + (TRAY_TITLE_H if _tray_shown else 0.0)
	var total_h := grid_h if not _tray_shown else _tray_offset + ty + row_h
	_grid.position = Vector2.ZERO
	_grid.size = Vector2(grid_w, total_h)
	_grid.custom_minimum_size = Vector2(grid_w, total_h)
	custom_minimum_size = Vector2(grid_w, total_h)
	size = Vector2(maxf(size.x, grid_w), maxf(size.y, total_h))
	for raw in _model.placed_keys():
		var key := String(raw)
		var p: Dictionary = _model.piece(key)
		if p.is_empty():
			continue
		var cell: Vector2i = p.get("cell", Vector2i.ZERO)
		_make_card(key, p, Vector2(float(cell.x) * cell_size + GAP, float(cell.y) * cell_size + GAP), cell)
	for item: Dictionary in tray_items:
		var key := String(item["key"])
		var want := _want_for(key)
		var tp: Vector2 = item["pos"]
		_make_card(key, want, Vector2(tp.x + GAP, _tray_offset + tp.y + GAP), Vector2i(-1, -1))
	if not _cards.has(_selected_key):
		_selected_key = ""
	if not _cards.has(_hover_key):
		_hover_key = ""
	_grid.queue_redraw()
	_ghost.visible = _dragging
	_refresh_selected()

## 开始拖某张卡（鼠标拖动超过阈值时走这里；测试可直接调用后 finish_drag_at）。
func begin_drag(key: String) -> void:
	if _press_key != "":
		_press_key = ""
	var card := card_for(key)
	if card.is_empty():
		return
	_dragging = true
	_drag_key = key
	_drag_rot = int(card.get("rot", 0)) % 2
	_drag_base_w = int(card.get("base_w", 1))
	_drag_base_h = int(card.get("base_h", 1))
	_selected_key = key
	_ghost.visible = true
	_refresh_ghost()
	_grid.queue_redraw()
	_refresh_selected()

func rotate_drag() -> void:
	if not _dragging or _drag_base_w == _drag_base_h:
		return
	_drag_rot = 1 - posmod(_drag_rot, 2)
	_refresh_ghost()
	_grid.queue_redraw()

## 在指定格位放下当前拖拽的卡。格位非法（含 (-1,-1) 出界）视为拖出网格 = 收回不携带。
func finish_drag_at(cell: Vector2i) -> bool:
	if not _dragging:
		return false
	var key := _drag_key
	var rot := _drag_rot % 2
	var in_grid := cell.x >= 0 and cell.y >= 0 and cell.x < _cols and cell.y < _rows
	var accepted := false
	var note := ""
	if in_grid:
		if _model.can_place(key, cell, rot, key) and _model.place(key, cell, rot):
			accepted = true
		else:
			note = "放不下（越界 / 跨隔断 / 类别不符 / 重叠），已退回原位"
	else:
		# 跨网格拖拽：松手在本网格外（仓库 / 出战盘另一方）时先交给宿主判定。
		if external_drop_handler.is_valid() and bool(external_drop_handler.call(key, rot, get_global_mouse_position())):
			_last_feedback = ""
			_end_drag_state()
			layout_changed.emit()
			return true
		var card_name := String(card_for(key).get("name", key))
		if _model.unplace_to_stash(key):
			accepted = true
			note = "%s 已收回（不携带）" % card_name
		else:
			note = "放不下，已退回原位"
	_last_feedback = note
	_end_drag_state()
	rebuild()
	if accepted:
		layout_changed.emit()
	feedback.emit(_last_feedback)
	return accepted

## 本网格可见格子区（不含托盘）的全局矩形，跨网格命中用。
func _grid_global_rect() -> Rect2:
	if _grid == null or not _grid.is_inside_tree():
		return Rect2()
	var origin := _grid.get_global_transform_with_canvas().origin
	return Rect2(origin, Vector2(float(_cols) * cell_size, float(_rows) * cell_size))


## 全局坐标点是否落在本网格格子区内。
func contains_global(global_pos: Vector2) -> bool:
	return _grid_global_rect().has_point(global_pos)


## 全局坐标对应的格位；落在网格外返回 (-1,-1)。
func cell_at_global(global_pos: Vector2) -> Vector2i:
	if _grid == null or not _grid.is_inside_tree():
		return Vector2i(-1, -1)
	var local := global_pos - _grid.get_global_transform_with_canvas().origin
	if local.x < 0.0 or local.y < 0.0 or local.x >= float(_cols) * cell_size or local.y >= float(_rows) * cell_size:
		return Vector2i(-1, -1)
	return Vector2i(int(local.x / cell_size), int(local.y / cell_size))


func is_dragging() -> bool:
	return _dragging

func drag_dims() -> Vector2i:
	return _drag_dims()

func placed_keys() -> Array:
	return _model.placed_keys()

## 当前胸挂放不下的 key（含摆不下的枪位卡）：部署前宿主据此拦截。
## InventoryModel.unfit_keys() 只看库存物资（枪不拦背包部署）；部署台的枪位卡由本组件
## 自己算：既没摆进网格、也没被拖出收回的 weapon extra 同样进托盘、算未摆下。
func unfit_keys() -> Array:
	var out: Array = _model.unfit_keys()
	for raw in _extra_spec.keys():
		var key := String(raw)
		var spec: Dictionary = _extra_spec[key]
		if String(spec.get("kind", "")) != "weapon":
			continue
		if _model.stash_contains(key) or not _model.piece(key).is_empty():
			continue
		if not out.has(key):
			out.append(key)
	out.sort()
	return out

func stash_keys() -> Array:
	return _model.stash_ids()

func piece(key: String) -> Dictionary:
	return _model.piece(key)

func card_for(key: String) -> Dictionary:
	return _cards.get(key, {})

func card_node(key: String) -> Control:
	var card := card_for(key)
	if card.is_empty():
		return null
	return card.get("node") as Control

func model():
	return _model

func grid_cell_size() -> Vector2i:
	return Vector2i(_cols, _rows)


# ================================================================ 节点与绘制

func _build_nodes() -> void:
	if _grid != null and is_instance_valid(_grid):
		return
	_grid = Control.new()
	_grid.name = "Grid"
	_grid.position = Vector2.ZERO
	_grid.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_grid.draw.connect(_draw_grid)
	add_child(_grid)
	_ghost = ColorRect.new()
	_ghost.name = "Ghost"
	_ghost.color = Color(TacticalUIScript.ACCENT.r, TacticalUIScript.ACCENT.g,
		TacticalUIScript.ACCENT.b, 0.7)
	_ghost.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ghost.visible = false
	add_child(_ghost)
	_ghost_label = Label.new()
	_ghost_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_ghost_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_ghost_label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_ghost_label.add_theme_font_size_override("font_size", 11)
	_ghost_label.add_theme_color_override("font_color", TacticalUIScript.TEXT_PRIMARY)
	_ghost.add_child(_ghost_label)

func _want_for(key: String) -> Dictionary:
	if _extra_spec.has(key):
		var e: Dictionary = _extra_spec[key]
		return {"id": String(e.get("id", key)), "kind": String(e.get("kind", "general")),
			"base_w": int(e.get("base_w", 1)), "base_h": int(e.get("base_h", 1)), "rot": 0}
	if _model.count(key) <= 0:
		return {}
	var kind := _model.item_kind(key)
	if kind == "general":
		return {}
	var sz := _model.item_base_size(key)
	if sz.x <= 0 or sz.y <= 0:
		return {}
	return {"id": key, "kind": kind, "base_w": sz.x, "base_h": sz.y, "rot": 0}

func _make_card(key: String, want: Dictionary, node_pos: Vector2, cell: Vector2i) -> void:
	var kind := String(want.get("kind", "general"))
	var card := {
		"key": key, "id": String(want.get("id", key)), "kind": kind,
		"base_w": maxi(1, int(want.get("base_w", 1))), "base_h": maxi(1, int(want.get("base_h", 1))),
		"w": maxi(1, int(want.get("w", want.get("base_w", 1)))),
		"h": maxi(1, int(want.get("h", want.get("base_h", 1)))),
		"cell": cell, "rot": int(want.get("rot", 0)) % 2,
		"name": String(_names.get(key, key)), "sub": String(_subs.get(key, "")),
		"color": _colors.get(key, KIND_COLOR.get(kind, TacticalUIScript.BORDER)),
	}
	var node := Control.new()
	node.name = "Card"
	node.position = node_pos
	node.size = Vector2(float(int(card["w"]) * cell_size - GAP * 2.0), float(int(card["h"]) * cell_size - GAP * 2.0))
	node.mouse_filter = Control.MOUSE_FILTER_STOP
	node.clip_contents = true
	node.mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND
	node.draw.connect(_draw_card.bind(node, card))
	node.resized.connect(node.queue_redraw)
	node.gui_input.connect(_on_card_input.bind(card))
	node.mouse_entered.connect(_on_card_hover.bind(key, true))
	node.mouse_exited.connect(_on_card_hover.bind(key, false))
	card["node"] = node
	_cards[key] = card
	_grid.add_child(node)

func _draw_card(node: Control, card: Dictionary) -> void:
	var key := String(card.get("key", ""))
	var selected := key != "" and key == _selected_key
	var hovered := key != "" and key == _hover_key
	var rect := Rect2(Vector2.ZERO, node.size)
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
	var kind_color: Color = card.get("color", TacticalUIScript.BORDER)
	node.draw_rect(Rect2(Vector2(1.0, 1.0), Vector2(rect.size.x - 2.0, 3.0)), kind_color)
	var font := node.get_theme_default_font()
	if font == null:
		return
	var ink := TacticalUIScript.ACCENT_HOVER if selected else TacticalUIScript.TEXT_PRIMARY
	var sub_ink := TacticalUIScript.ACCENT_DIM if selected else TacticalUIScript.TEXT_DIM
	var pad := 5.0
	var inner_w := rect.size.x - pad * 2.0
	var name_text := String(card.get("name", ""))
	var sub := String(card.get("sub", ""))
	if rect.size.x < cell_size * 1.5:
		var short := _fit_text(font, name_text, 11, rect.size.x - 6.0)
		var short_size := font.get_string_size(short, HORIZONTAL_ALIGNMENT_LEFT, -1, 11)
		node.draw_string(font, Vector2((rect.size.x - short_size.x) * 0.5, rect.size.y * 0.5 + 4.0),
			short, HORIZONTAL_ALIGNMENT_LEFT, -1, 11, ink)
		return
	node.draw_string(font, Vector2(pad, 22.0), _fit_text(font, name_text, 12, inner_w),
		HORIZONTAL_ALIGNMENT_LEFT, -1, 12, ink)
	if sub != "":
		node.draw_string(font, Vector2(pad, rect.size.y - 8.0), _fit_text(font, sub, 10, inner_w),
			HORIZONTAL_ALIGNMENT_LEFT, -1, 10, sub_ink)

func _draw_grid() -> void:
	if _grid == null:
		return
	for r in _rows:
		for c in _cols:
			var rect := Rect2(float(c) * cell_size, float(r) * cell_size, cell_size, cell_size)
			_grid.draw_rect(rect, TacticalUIScript.SURFACE_DISABLED)
			_grid.draw_rect(rect.grow(-0.5), TacticalUIScript.BORDER_SUBTLE, false, 1.0)
	var font := _grid.get_theme_default_font()
	for raw_zone in _model.zones():
		var zone: Dictionary = raw_zone
		var zr := Rect2(float(int(zone.get("x", 0)) * cell_size), float(int(zone.get("y", 0)) * cell_size),
			float(int(zone.get("w", 0)) * cell_size), float(int(zone.get("h", 0)) * cell_size))
		if bool(zone.get("quick", false)):
			_grid.draw_rect(zr.grow(-1.0), Color(TacticalUIScript.ACCENT.r,
				TacticalUIScript.ACCENT.g, TacticalUIScript.ACCENT.b, 0.07))
			_grid.draw_rect(zr.grow(-1.0), TacticalUIScript.ACCENT_DIM, false, 1.5)
		else:
			_grid.draw_rect(zr.grow(-1.0), TacticalUIScript.BORDER, false, 1.0)
		if font != null and zr.size.x >= 56.0 and zr.size.y >= 18.0:
			_grid.draw_string(font, Vector2(zr.position.x + 5.0, zr.position.y + 13.0),
				String(zone.get("name", zone.get("id", ""))), HORIZONTAL_ALIGNMENT_LEFT, -1, 10,
				TacticalUIScript.ACCENT_DIM if bool(zone.get("quick", false)) else TacticalUIScript.TEXT_FAINT)
	if _tray_shown and font != null:
		_grid.draw_string(font, Vector2(0.0, float(_rows) * cell_size + TRAY_TOP + 14.0),
			"未摆下", HORIZONTAL_ALIGNMENT_LEFT, -1, 11,
			Color(0.85, 0.45, 0.35, 1.0))
	if not _dragging:
		return
	var cell := _cell_at_pointer()
	if cell.x < 0 or cell.y < 0:
		return
	var dims := _drag_dims()
	var preview := Rect2(float(cell.x) * cell_size, float(cell.y) * cell_size,
		float(dims.x) * cell_size, float(dims.y) * cell_size)
	var fill := Color(0.85, 0.30, 0.30, 0.22)
	var edge := Color(0.85, 0.30, 0.30, 0.85)
	if _can_drop_at(cell):
		fill = Color(0.35, 0.75, 0.45, 0.20)
		edge = Color(0.35, 0.75, 0.45, 0.85)
	_grid.draw_rect(preview, fill)
	_grid.draw_rect(preview.grow(-0.5), edge, false, 1.5)

func _fit_text(font: Font, text: String, font_size: int, max_width: float) -> String:
	if text == "":
		return ""
	if font.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x <= max_width:
		return text
	var out := text
	while out.length() > 1:
		out = out.substr(0, out.length() - 1)
		if font.get_string_size(out + "…", HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x <= max_width:
			return out + "…"
	return ""


# ================================================================ 拖拽输入（同 inventory_ui 约定）

func _on_card_input(event: InputEvent, card: Dictionary) -> void:
	if not (event is InputEventMouseButton):
		return
	var click := event as InputEventMouseButton
	if click.button_index != MOUSE_BUTTON_LEFT or not click.pressed:
		return
	var key := String(card.get("key", ""))
	if click.double_click:
		_press_key = ""
		_selected_key = key
		_refresh_selected()
		card_focused.emit(key)
		if _cards.has(key):
			card_activated.emit(key)
		return
	_press_key = key
	_press_pos = get_local_mouse_position()
	_selected_key = key
	_refresh_selected()
	card_focused.emit(key)

func _on_card_hover(key: String, entered: bool) -> void:
	var previous := _hover_key
	if entered:
		_hover_key = key
	elif _hover_key == key:
		_hover_key = ""
	var node := card_node(key)
	if node != null:
		node.queue_redraw()
	if _hover_key != previous:
		card_hovered.emit(_hover_key)

func _input(event: InputEvent) -> void:
	if _grid == null or not is_visible_in_tree():
		return
	if _dragging:
		if event is InputEventMouseMotion:
			_ghost.position = get_local_mouse_position() - _ghost.size * 0.5
			_grid.queue_redraw()
		elif event is InputEventMouseButton:
			var mb := event as InputEventMouseButton
			if mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed:
				rotate_drag()
				_acknowledge()
			elif mb.button_index == MOUSE_BUTTON_LEFT and not mb.pressed:
				finish_drag_at(_cell_at_pointer())
				_acknowledge()
		elif event is InputEventKey:
			var key_event := event as InputEventKey
			if key_event.pressed and not key_event.echo and key_event.keycode == KEY_R:
				rotate_drag()
				_acknowledge()
		return
	if _press_key != "":
		if event is InputEventMouseMotion:
			if get_local_mouse_position().distance_to(_press_pos) > DRAG_THRESHOLD:
				begin_drag(_press_key)
				_acknowledge()
		elif event is InputEventMouseButton:
			var up := event as InputEventMouseButton
			if up.button_index == MOUSE_BUTTON_LEFT and not up.pressed:
				_press_key = ""
				_acknowledge()

func _acknowledge() -> void:
	if is_inside_tree() and get_viewport() != null:
		get_viewport().set_input_as_handled()

func _refresh_ghost() -> void:
	if _ghost == null:
		return
	var dims := _drag_dims()
	_ghost.size = Vector2(float(dims.x) * cell_size, float(dims.y) * cell_size)
	if _ghost_label != null:
		_ghost_label.position = Vector2.ZERO
		_ghost_label.size = _ghost.size
		_ghost_label.text = String(card_for(_drag_key).get("name", ""))
	_ghost.position = get_local_mouse_position() - _ghost.size * 0.5

func _drag_dims() -> Vector2i:
	if posmod(_drag_rot, 2) == 1:
		return Vector2i(_drag_base_h, _drag_base_w)
	return Vector2i(_drag_base_w, _drag_base_h)

func _cell_at_pointer() -> Vector2i:
	if _grid == null or not _grid.is_inside_tree():
		return Vector2i(-1, -1)
	var local := _grid.get_local_mouse_position()
	if local.x < 0.0 or local.y < 0.0 or local.x >= float(_cols) * cell_size or local.y >= float(_rows) * cell_size:
		return Vector2i(-1, -1)
	return Vector2i(int(local.x / cell_size), int(local.y / cell_size))

func _can_drop_at(cell: Vector2i) -> bool:
	if _drag_key == "":
		return false
	return _model.can_place(_drag_key, cell, _drag_rot % 2, _drag_key)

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

func _refresh_selected() -> void:
	for key in _cards.keys():
		var node := card_node(String(key))
		if node != null:
			node.queue_redraw()

extends "res://scripts/ui/terminal/terminal_app.gd"

## ARCHIVE 图鉴：只读。左边分类 + 搜索，中间条目列表，右边条目详情。
## 数据全部读现有定义（WeaponDefs / Items / GameState），不新增一份表。

const TacticalUIScript := preload("res://scripts/ui/tactical_ui.gd")
const ItemsScript := preload("res://scripts/game/items.gd")
const WeaponDefsScript := preload("res://scripts/weapons/weapon_defs.gd")
const WeaponLoreScript := preload("res://scripts/weapons/weapon_lore.gd")
const StoryItemsScript := preload("res://scripts/game/story_items.gd")

const CATEGORIES := [
	{"id": "gun", "name": "枪械"},
	{"id": "attach", "name": "配件"},
	{"id": "plate", "name": "护甲"},
	{"id": "gear", "name": "装备"},
	{"id": "consume", "name": "消耗品"},
	{"id": "story", "name": "剧情档案"},
]

var _list: VBoxContainer
var _detail: VBoxContainer
var _search: LineEdit
var _note: Label
var _count: Label
var _category := "gun"
var _entries: Array[Dictionary] = []
var _selected := 0


func _build() -> void:
	var split := HBoxContainer.new()
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	split.add_theme_constant_override("separation", 14)
	add_child(split)

	var side := VBoxContainer.new()
	side.custom_minimum_size = Vector2(140, 0)
	side.add_theme_constant_override("separation", 6)
	split.add_child(side)
	for cat in CATEGORIES:
		var btn := Button.new()
		btn.text = String(cat.get("name", ""))
		btn.custom_minimum_size = Vector2(0, 34)
		btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		btn.add_theme_font_size_override("font_size", TacticalUIScript.FONT_BODY)
		btn.pressed.connect(_set_category.bind(String(cat.get("id", ""))))
		side.add_child(btn)

	var mid := VBoxContainer.new()
	mid.custom_minimum_size = Vector2(240, 0)
	mid.add_theme_constant_override("separation", 6)
	split.add_child(mid)

	_search = LineEdit.new()
	_search.placeholder_text = "搜索名称 / 口径 / 说明"
	_search.custom_minimum_size = Vector2(0, 32)
	_search.clear_button_enabled = true
	_search.text_changed.connect(func(_t: String) -> void: _rebuild_list())
	# 回车直接跳到第一条命中，不用再点列表。
	_search.text_submitted.connect(func(_t: String) -> void: _select(_first_match(_t.strip_edges().to_lower())))
	mid.add_child(_search)

	_note = _label("", TacticalUIScript.FONT_SM, TacticalUIScript.TEXT_MUTED)
	_note.visible = false
	mid.add_child(_note)

	_count = _label("", TacticalUIScript.FONT_SM, TacticalUIScript.TEXT_MUTED)
	_count.visible = false
	mid.add_child(_count)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	mid.add_child(scroll)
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
	_detail.add_theme_constant_override("separation", 4)
	right.add_child(_detail)

	_collect()
	_rebuild_list()
	# 打开就把焦点放进搜索框：键盘能直接打字，不用先点一下。
	# _build 在节点还没进树时调用，直接 grab_focus 会报 "not inside tree"，延后一帧。
	_search.call_deferred("grab_focus")


func _set_category(id: String) -> void:
	_category = id
	_collect()
	_rebuild_list()


func _collect() -> void:
	_entries.clear()
	_selected = 0
	match _category:
		"gun":
			for w in WeaponDefsScript.all():
				if WeaponDefsScript.ui_hidden(String(w.id)):
					continue
				_entries.append({
					"name": String(w.display_name), "key": String(w.id),
					"meta": "%s · %s" % [String(w.caliber), _slot_label(String(w.slot))],
					"desc": String(WeaponLoreScript.text(String(w.id))),
					"stats": [
						"伤害 %.0f" % w.damage,
						"弹匣 %d+%d" % [w.mag_size, w.reserve],
						"射程 %.0fm" % w.max_range,
						"后坐 %s" % _recoil_label(String(w.firing_mode)),
					],
				})
		"attach":
			for a in ItemsScript.all_attachments():
				_entries.append({
					"name": String(a.get("name", "")), "key": String(a.get("id", "")),
					"meta": "%s · $%d" % [_attach_slot_label(String(a.get("slot", ""))), int(a.get("price", 0))],
					"desc": String(a.get("desc", "")),
					"stats": [],
				})
		"plate":
			for m in ItemsScript.plate_materials():
				_entries.append({
					"name": String(m.get("name", "")), "key": String(m.get("id", "")),
					"meta": "材料 · 等级 %d" % int(m.get("level", 1)),
					"desc": String(m.get("desc", "")),
					"stats": ["减伤 %.0f%%" % (float(m.get("block", 0.0)) * 100.0)],
				})
		"gear":
			for g in ItemsScript.all_gear():
				_entries.append({
					"name": String(g.get("name", "")), "key": String(g.get("id", "")),
					"meta": "%s · $%d" % [String(g.get("slot", "")), int(g.get("price", 0))],
					"desc": String(g.get("desc", "")), "stats": [],
				})
		"story":
			var found: Array = GameState.career.story_found
			for entry in StoryItemsScript.ITEMS:
				var sid := String(entry.get("id", ""))
				var got := found.has(sid)
				var body := String(entry.get("body", ""))
				var tags := [String(entry.get("kind", ""))]
				if body != "":
					tags.append("可阅读")
				_entries.append({
					"name": String(entry.get("name", sid)), "key": sid,
					"meta": "剧情档案 · %s" % ("已发现" if got else "未发现"),
					"desc": String(entry.get("desc", "")) if got else "尚未找到。",
					"body": body if got else "",
					"stats": tags,
				})
		_:
			for id in GameState.MEDICAL_IDS:
				var it: Dictionary = ItemsScript.item(String(id))
				_entries.append({
					"name": String(it.get("name", id)), "key": String(id),
					"meta": "医疗 · $%d" % int(it.get("price", 0)),
					"desc": String(it.get("desc", "")), "stats": [],
				})
			for id in GameState.THROWABLE_IDS:
				_entries.append({
					"name": String(GameState.THROWABLE_NAMES.get(id, id)), "key": String(id),
					"meta": "投掷物 · $%d" % int(GameState.THROWABLE_PRICES.get(id, 0)),
					"desc": "", "stats": [],
				})
	_update_note()


## 剧情档案分类只报收集进度。
func _update_note() -> void:
	if _note == null:
		return
	var story := _category == "story"
	_note.visible = story
	if story:
		_note.text = "已发现 %d / %d" % [
			GameState.career.story_found.size(), StoryItemsScript.TOTAL]


func _rebuild_list() -> void:
	for c in _list.get_children():
		c.queue_free()
	var needle := _search.text.strip_edges().to_lower()
	var shown := 0
	var first := -1
	for i in _entries.size():
		var e: Dictionary = _entries[i]
		if not _matches(e, needle):
			continue
		if first < 0:
			first = i
		var btn := Button.new()
		btn.text = String(e.get("name", ""))
		btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		btn.custom_minimum_size = Vector2(0, 28)
		btn.add_theme_font_size_override("font_size", TacticalUIScript.FONT_BODY)
		btn.pressed.connect(_select.bind(i))
		_list.add_child(btn)
		shown += 1
	# 搜索时给出命中数，空结果要明说，别让玩家以为列表加载失败。
	if _count != null:
		_count.visible = needle != "" or shown == 0
		_count.text = ("无匹配" if shown == 0 else "%d / %d 条" % [shown, _entries.size()])
	if shown > 0:
		_select(first)
	else:
		_clear_detail()


## 搜索命中范围：名称、内部 id、元信息（口径/槽位/价格）、说明、数值行。
## 只匹配名称时玩家搜「.45」「7.62」这种口径是搜不到的。
func _matches(e: Dictionary, needle: String) -> bool:
	if needle == "":
		return true
	if String(e.get("name", "")).to_lower().contains(needle):
		return true
	if String(e.get("key", "")).to_lower().contains(needle):
		return true
	if String(e.get("meta", "")).to_lower().contains(needle):
		return true
	if String(e.get("desc", "")).to_lower().contains(needle):
		return true
	if String(e.get("body", "")).to_lower().contains(needle):
		return true
	for s in (e.get("stats", []) as Array):
		if String(s).to_lower().contains(needle):
			return true
	return false


func _first_match(needle: String) -> int:
	for i in _entries.size():
		if _matches(_entries[i], needle):
			return i
	return 0


func _clear_detail() -> void:
	for c in _detail.get_children():
		c.queue_free()


func _select(index: int) -> void:
	_selected = index
	for c in _detail.get_children():
		c.queue_free()
	if index < 0 or index >= _entries.size():
		return
	var e: Dictionary = _entries[index]
	_detail.add_child(_label(String(e.get("name", "")), TacticalUIScript.FONT_TITLE, TacticalUIScript.TEXT_PRIMARY))
	_detail.add_child(_label(String(e.get("meta", "")), TacticalUIScript.FONT_SM, TacticalUIScript.TEXT_MUTED))
	for s in (e.get("stats", []) as Array):
		_detail.add_child(_label(String(s), TacticalUIScript.FONT_BODY, TacticalUIScript.TEXT_PRIMARY))
	var desc := String(e.get("desc", ""))
	if desc != "":
		_detail.add_child(_label(desc, TacticalUIScript.FONT_BODY, TacticalUIScript.TEXT_MUTED))
	# 可阅读的剧情档案：正文另起一段，前加一行分隔，避免和描述混成一片。
	var body := String(e.get("body", ""))
	if body != "":
		_detail.add_child(_label("—", TacticalUIScript.FONT_SM, TacticalUIScript.TEXT_MUTED))
		_detail.add_child(_label(body, TacticalUIScript.FONT_BODY, TacticalUIScript.TEXT_PRIMARY))


func _label(text: String, size: int, color: Color) -> Label:
	var l := Label.new()
	l.text = text
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	return l


func _slot_label(slot: String) -> String:
	return "主武器" if slot == "large" else "手枪"


func _recoil_label(mode: String) -> String:
	match mode:
		"semi": return "单发"
		"burst": return "三连发"
		"pump": return "泵动"
		"bolt": return "栓动"
	return "全自动"


func _attach_slot_label(slot: String) -> String:
	match slot:
		"mag": return "弹匣"
		"stock": return "枪托"
		"light": return "手电/激光"
		"barrel": return "枪管"
		"optic": return "瞄具"
		"muzzle": return "枪口"
		"grip": return "握把"
	return slot

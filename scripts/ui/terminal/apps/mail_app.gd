extends "res://scripts/ui/terminal/terminal_app.gd"

## MAIL：合同收件箱。左边是已派下来的单子，右边是正文和接单按钮。
## 数据只读 CareerState / CareerContracts，接单动作走 GameState.career_plan + 换场景，
## 和合同板（lobby.gd）同一套，不另写一份。

const TacticalUIScript := preload("res://scripts/ui/tactical_ui.gd")
const CareerContractsScript := preload("res://scripts/game/career_contracts.gd")
const StoryItemsScript := preload("res://scripts/game/story_items.gd")

var _detail: VBoxContainer
var _list: VBoxContainer
var _list_scroll: ScrollContainer
var _selected := 0


func _build() -> void:
	var split := HBoxContainer.new()
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	split.add_theme_constant_override("separation", 14)
	add_child(split)

	var left := VBoxContainer.new()
	left.custom_minimum_size = Vector2(260, 0)
	left.add_theme_constant_override("separation", 4)
	split.add_child(left)

	var right := PanelContainer.new()
	right.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	right.add_theme_stylebox_override("panel",
		TacticalUIScript.make_box(TacticalUIScript.SURFACE, TacticalUIScript.BORDER_SUBTLE))
	split.add_child(right)

	_detail = VBoxContainer.new()
	_detail.add_theme_constant_override("separation", 6)
	right.add_child(_detail)

	var scroll := ScrollContainer.new()
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	# 点条目时按钮会抢焦点，ScrollContainer 的 follow_focus 会把列表弹回选中行；
	# 列表位置由玩家自己滚，这里显式关掉。
	scroll.follow_focus = false
	left.add_child(scroll)
	_list_scroll = scroll

	_list = VBoxContainer.new()
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.add_theme_constant_override("separation", 2)
	scroll.add_child(_list)

	_fill_list()
	_show_slot(_selected)


## 收件箱：打完的几单排在前面（已结），当前这单在最后。
func _fill_list() -> void:
	var state: Object = GameState.career
	var done := int(state.completed) + int(state.failed)
	for i in range(1, done + 1):
		var row := CareerContractsScript.contract_at(int(state.seed_value), i)
		_add_list_row(i, String(row.get("label", "合同 #%d" % i)), true)
	if bool(state.is_finished()):
		_selected = done + 1
		return
	_add_list_row(done + 1, String(state.peek_contract().get("label", "合同 #%d" % (done + 1))), false)
	# 默认选中「当前这单」：以前 _selected 停在 0，开机后右栏是一张空白的「已结」卡，
	# 接单按钮要玩家先去左栏点一下那一行才出现，看起来就像「打不开第一关」。
	if _selected <= 0:
		_selected = done + 1


func _add_list_row(slot: int, label: String, done: bool) -> void:
	var btn := Button.new()
	btn.text = "%d. %s" % [slot, label]
	btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
	btn.custom_minimum_size = Vector2(0, 34)
	btn.add_theme_font_size_override("font_size", TacticalUIScript.FONT_SM)
	btn.add_theme_color_override("font_color",
		TacticalUIScript.TEXT_DIM if done else TacticalUIScript.TEXT_PRIMARY)
	btn.pressed.connect(_show_slot.bind(slot))
	_list.add_child(btn)


## 合同派系 id：优先 career_plan 写入的 faction_id；旧存档行没写时按同一规则从 slot/kind 推出。
static func contract_faction_id(row: Dictionary) -> String:
	var fid := String(row.get("faction_id", ""))
	if fid != "":
		return fid
	var slot := int(row.get("slot", 0))
	if String(row.get("kind", "")) == "boss":
		return "shadow_final" if slot >= int(CareerContractsScript.CONTRACT_TOTAL) else "boss_squad"
	var act := clampi(int(CareerContractsScript.act_of(slot)), 0, GameState.CAREER_ACT_FACTIONS.size() - 1)
	return String(GameState.CAREER_ACT_FACTIONS[act])


## 派系显示：有中文名就「中文名（id）」，未知 id 原样只写 id。
static func faction_text(fid: String) -> String:
	if fid == "":
		return ""
	var label := String(Factions.label(fid))
	return fid if label == fid else "%s（%s）" % [label, fid]


func _show_slot(slot: int) -> void:
	_selected = slot
	# 换右栏内容会触发容器重排，左侧 ScrollContainer 会被重置到顶；先把位置记下来，重排完再放回去。
	var keep_scroll := _list_scroll.scroll_vertical if _list_scroll != null else 0
	for c in _detail.get_children():
		c.queue_free()
	var state: Object = GameState.career
	var done := int(state.completed) + int(state.failed)
	if bool(state.is_finished()) and slot > done:
		_render_finished(state)
		_restore_list_scroll(keep_scroll)
		return
	var is_open := slot == done + 1
	var row: Dictionary = (state.peek_contract() if is_open
		else CareerContractsScript.contract_at(int(state.seed_value), slot))

	var head := Label.new()
	head.text = String(row.get("label", "—"))
	head.add_theme_font_size_override("font_size", TacticalUIScript.FONT_LG)
	head.add_theme_color_override("font_color", TacticalUIScript.TEXT_PRIMARY)
	_detail.add_child(head)

	var meta := Label.new()
	meta.text = String(row.get("meta", ""))
	meta.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	meta.add_theme_font_size_override("font_size", TacticalUIScript.FONT_SM)
	meta.add_theme_color_override("font_color", TacticalUIScript.TEXT_MUTED)
	_detail.add_child(meta)

	var faction_text_value := faction_text(contract_faction_id(row))
	if faction_text_value != "":
		var faction := Label.new()
		faction.name = "ContractFaction"
		faction.text = "合同派系：%s" % faction_text_value
		faction.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		faction.add_theme_font_size_override("font_size", TacticalUIScript.FONT_SM)
		faction.add_theme_color_override("font_color", TacticalUIScript.TEXT_MUTED)
		_detail.add_child(faction)

	var brief := Label.new()
	brief.text = String(row.get("briefing", ""))
	brief.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	brief.add_theme_font_size_override("font_size", TacticalUIScript.FONT_BODY)
	brief.add_theme_color_override("font_color", TacticalUIScript.TEXT_PRIMARY)
	_detail.add_child(brief)

	var objectives: Array = row.get("objectives", [])
	if not objectives.is_empty():
		var obj := Label.new()
		obj.text = " ／ ".join(objectives)
		obj.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		obj.add_theme_font_size_override("font_size", TacticalUIScript.FONT_SM)
		obj.add_theme_color_override("font_color", TacticalUIScript.TEXT_DIM)
		_detail.add_child(obj)

	if is_open:
		var preview := GameState.career_preview(row)
		var money := Label.new()
		money.text = "整备费 $%d · 押金 $%d · 预计佣金 $%d · 经验 %d" % [
			int(preview.get("setup_fee", 0)), int(preview.get("deposit", 0)),
			int(preview.get("pay", 0)), int(preview.get("xp", 0))]
		money.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		money.add_theme_font_size_override("font_size", TacticalUIScript.FONT_SM)
		money.add_theme_color_override("font_color", TacticalUIScript.ACCENT)
		_detail.add_child(money)

		var accept := Button.new()
		accept.text = "接下这张合同"
		accept.custom_minimum_size = Vector2(200, 38)
		accept.add_theme_font_size_override("font_size", TacticalUIScript.FONT_BODY)
		TacticalUIScript.style_primary_button(accept)
		accept.pressed.connect(_on_accept.bind(row))
		_detail.add_child(accept)
	else:
		var mark := Label.new()
		mark.text = "已结"
		mark.add_theme_font_size_override("font_size", TacticalUIScript.FONT_SM)
		mark.add_theme_color_override("font_color", TacticalUIScript.TEXT_DIM)
		_detail.add_child(mark)
	_restore_list_scroll(keep_scroll)


## 恢复左侧收件箱滚动位置：本帧先写一次，等一帧容器重排完再写一次。
func _restore_list_scroll(value: int) -> void:
	if _list_scroll == null or value <= 0:
		return
	_list_scroll.scroll_vertical = value
	_restore_list_scroll_deferred(value)


func _restore_list_scroll_deferred(value: int) -> void:
	await get_tree().process_frame
	if is_instance_valid(_list_scroll):
		_list_scroll.scroll_vertical = value


## 接单被拒时给一行可见的原因，不让按钮点了像没点。
func _show_accept_error() -> void:
	for c in _detail.get_children():
		if String(c.name) == "AcceptError":
			_detail.remove_child(c)
			c.queue_free()
	var reason := "现在无法接单"
	if bool(GameState.career.is_finished()):
		reason = "这段生涯已经结束，先在上面的按钮重新开始生涯"
	elif Net.online():
		reason = "联机中不能接生涯合同，先退出联机"
	var line := Label.new()
	line.name = "AcceptError"
	line.text = reason
	line.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	line.add_theme_font_size_override("font_size", TacticalUIScript.FONT_SM)
	line.add_theme_color_override("font_color", TacticalUIScript.DANGER)
	_detail.add_child(line)


## 生涯走完：收件箱不再有新单，右栏只放这一档的总结。
func _render_finished(state: Object) -> void:
	var head := Label.new()
	head.text = "生涯结束"
	head.add_theme_font_size_override("font_size", TacticalUIScript.FONT_LG)
	head.add_theme_color_override("font_color", TacticalUIScript.TEXT_PRIMARY)
	_detail.add_child(head)

	var stats := Label.new()
	stats.text = "完成 %d ｜ 失败 %d ｜ 情报 %d/%d ｜ 档案 %d/%d" % [
		int(state.completed), int(state.failed), int(state.intel_found),
		CareerContractsScript.INTEL_TOTAL, (state.story_found as Array).size(),
		StoryItemsScript.TOTAL]
	stats.add_theme_font_size_override("font_size", TacticalUIScript.FONT_SM)
	stats.add_theme_color_override("font_color", TacticalUIScript.TEXT_MUTED)
	_detail.add_child(stats)

	var restart := Button.new()
	restart.text = "重新开始生涯"
	restart.custom_minimum_size = Vector2(220, 36)
	TacticalUIScript.style_primary_button(restart)
	restart.pressed.connect(_on_restart_career)
	_detail.add_child(restart)

	var eid := String(state.ending)
	if eid == "":
		return
	var name_text := Label.new()
	name_text.text = String(CareerContractsScript.ENDING_NAMES.get(eid, eid))
	name_text.add_theme_font_size_override("font_size", TacticalUIScript.FONT_BODY)
	name_text.add_theme_color_override("font_color", TacticalUIScript.ACCENT)
	_detail.add_child(name_text)

	var desc := Label.new()
	desc.text = String(CareerContractsScript.ENDING_DESC.get(eid, ""))
	desc.autowrap_mode = TextServer.AUTOWRAP_ARBITRARY
	desc.add_theme_font_size_override("font_size", TacticalUIScript.FONT_SM)
	desc.add_theme_color_override("font_color", TacticalUIScript.TEXT_MUTED)
	_detail.add_child(desc)


## 跟大厅那个按钮同口径：只重置生涯进度，钱和等级不动。
func _on_restart_career() -> void:
	GameState.career_abort()
	GameState.career.roll_new()
	GameState.career.ensure_seed()
	GameState.career.save()
	for c in _list.get_children():
		_list.remove_child(c)
		c.queue_free()
	_fill_list()
	_show_slot(1)


func _on_accept(row: Dictionary) -> void:
	if not GameState.career_plan(row):
		# 以前这里直接 return：按了没反应，看起来就是「进不去第一关」。
		_show_accept_error()
		return
	# 合同已认领：基地配好的装备直接带进这一单，不再走部署台。
	GameState.career_auto_deploy = true
	Net.leave()
	GameState.training_range = false
	GameState.session_mode = "coop"
	LevelBuilder.forced_seed = -1
	# 必须先抓 tree：host.close() 会把当前 app 从树上摘掉（close_app 里有 remove_child），
	# 之后 get_tree() 返回 null，change_scene 静默失败 =「接下合同却进不去第一关」。
	var tree := get_tree()
	host.close()
	if tree != null:
		tree.change_scene_to_file("res://scenes/main.tscn")

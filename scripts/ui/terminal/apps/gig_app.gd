extends "res://scripts/ui/terminal/terminal_app.gd"

## GIG 零工：把今天的四条每日任务当作公司甩给外勤的支线，
## 做完之后把行动记录抵押给买家。任务生成、进度、奖励都还在 DailyTasks 里，
## 这里只多一个「交给买家」的动作，不另发一份钱。

const TacticalUIScript := preload("res://scripts/ui/tactical_ui.gd")

const STATE_OPEN := "open"
const STATE_READY := "ready"
const STATE_DELIVERED := "delivered"

var _list: VBoxContainer
var _detail: VBoxContainer
var _selected := 0


## 三态以「已交付」优先：做完但没交是待交付，交付后锁定；没做完继续去局内推进。
static func task_state(task: Dictionary) -> String:
	if bool(task.get("delivered", false)):
		return STATE_DELIVERED
	if bool(task.get("done", false)):
		return STATE_READY
	return STATE_OPEN


static func state_label(state: String) -> String:
	match state:
		STATE_DELIVERED:
			return "已交付"
		STATE_READY:
			return "待交付"
	return "未完成"


func _build() -> void:
	var difficulty := Label.new()
	difficulty.name = "DailyDifficultyNote"
	difficulty.text = String(GameState.daily.difficulty_note())
	difficulty.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	difficulty.add_theme_font_size_override("font_size", TacticalUIScript.FONT_SM)
	difficulty.add_theme_color_override("font_color", TacticalUIScript.TEXT_MUTED)
	add_child(difficulty)

	var split := HBoxContainer.new()
	split.size_flags_vertical = Control.SIZE_EXPAND_FILL
	split.add_theme_constant_override("separation", 14)
	add_child(split)

	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(300, 0)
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


func _tasks() -> Array:
	return GameState.daily.tasks


func _refresh() -> void:
	for c in _list.get_children():
		_list.remove_child(c)
		c.queue_free()
	var tasks := _tasks()
	for i in tasks.size():
		var task: Dictionary = tasks[i]
		var mark := state_label(task_state(task))
		var btn := Button.new()
		btn.name = "GigTask_%d" % i
		btn.text = "%s  %s" % [mark, String(task.get("name", ""))]
		btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		btn.custom_minimum_size = Vector2(0, 30)
		btn.add_theme_font_size_override("font_size", TacticalUIScript.FONT_BODY)
		btn.pressed.connect(_select.bind(i))
		_list.add_child(btn)
	if not tasks.is_empty() and bool(GameState.daily.all_done()):
		var all_note := _label("今日零工已全部做完并交付", TacticalUIScript.FONT_SM, TacticalUIScript.ACCENT)
		all_note.name = "GigAllDeliveredNote"
		_list.add_child(all_note)
	if tasks.is_empty():
		var l := Label.new()
		l.text = "今天没有零工"
		l.add_theme_font_size_override("font_size", TacticalUIScript.FONT_BODY)
		l.add_theme_color_override("font_color", TacticalUIScript.TEXT_MUTED)
		_list.add_child(l)
		_clear_detail()
		return
	_select(clampi(_selected, 0, tasks.size() - 1))


func _clear_detail() -> void:
	for c in _detail.get_children():
		_detail.remove_child(c)
		c.queue_free()


func _select(index: int) -> void:
	_selected = index
	_clear_detail()
	var tasks := _tasks()
	if index < 0 or index >= tasks.size():
		return
	var task: Dictionary = tasks[index]

	_detail.add_child(_label(String(task.get("name", "")), TacticalUIScript.FONT_TITLE, TacticalUIScript.TEXT_PRIMARY))
	_detail.add_child(_label("%s · %s" % [String(GameState.daily.mode_text(task)), String(task.get("unit", ""))], TacticalUIScript.FONT_SM, TacticalUIScript.TEXT_MUTED))
	_detail.add_child(_label(String(GameState.daily.progress_text(task)), TacticalUIScript.FONT_BODY, TacticalUIScript.TEXT_PRIMARY))
	var state := task_state(task)
	var status := _label("状态：" + state_label(state), TacticalUIScript.FONT_BODY,
		TacticalUIScript.ACCENT if state == STATE_READY else TacticalUIScript.TEXT_PRIMARY)
	status.name = "GigTaskStatus"
	_detail.add_child(status)
	_detail.add_child(_label(String(GameState.daily.how_text(task)), TacticalUIScript.FONT_BODY, TacticalUIScript.TEXT_MUTED))
	var fail_text := String(GameState.daily.fail_text(task))
	if fail_text != "":
		_detail.add_child(_label("不算数：" + fail_text, TacticalUIScript.FONT_SM, TacticalUIScript.TEXT_MUTED))
	_detail.add_child(_label("报酬 %s" % String(GameState.daily.reward_text(task)), TacticalUIScript.FONT_BODY, TacticalUIScript.ACCENT))

	var buyer_line := _label("买家：%s" % String(GameState.daily.buyer_of(task)),
			TacticalUIScript.FONT_BODY, TacticalUIScript.TEXT_PRIMARY)
	_detail.add_child(buyer_line)

	var btn := Button.new()
	btn.name = "GigDeliverButton"
	btn.custom_minimum_size = Vector2(160, 34)
	btn.add_theme_font_size_override("font_size", TacticalUIScript.FONT_BODY)
	TacticalUIScript.style_primary_button(btn)
	if state == STATE_DELIVERED:
		btn.text = "已交付"
		btn.disabled = true
	elif state == STATE_READY:
		btn.text = "交给买家"
		btn.pressed.connect(_on_deliver.bind(index))
	else:
		btn.text = "未完成 · 还不能交付"
		btn.disabled = true
	_detail.add_child(btn)


func _on_deliver(index: int) -> void:
	var tasks := _tasks()
	if index < 0 or index >= tasks.size():
		return
	if GameState.daily.deliver(tasks[index]):
		_refresh()


func _label(text: String, size: int, color: Color) -> Label:
	var l := Label.new()
	l.text = text
	l.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	l.add_theme_font_size_override("font_size", size)
	l.add_theme_color_override("font_color", color)
	return l

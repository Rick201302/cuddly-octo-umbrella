class_name PauseMenu
extends CanvasLayer

## ESC 菜单：继续、存档、音量、按键设置、退出。
## 难度/弹药/护甲/头盔/配件这些能在战斗中随时改数值的入口已经移除：
## 配装只在部署台决定，中途不能再调整战斗平衡。

## 覆盖 project.godot [input] 里的全部 20 个动作。夜视/热成像（N/T）、
## 教程跳过（F2）和背包内丢弃/旋转（G/R）是固定键，不在这个列表里。
const REBINDABLE := [
	["move_forward", "前进"],
	["move_back", "后退"],
	["move_left", "左移"],
	["move_right", "右移"],
	["jump", "跳跃"],
	["sprint", "冲刺"],
	["crouch", "蹲下"],
	["fire", "射击"],
	["aim", "瞄准"],
	["reload", "换弹"],
	["fire_mode", "射击模式"],
	["interact", "互动"],
	["inventory", "背包"],
	["throw_grenade", "手雷"],
	["cycle_throwable", "切换投掷物"],
	["support_throw", "切换投掷模式"],
	["cancel_throw", "取消投掷/治疗"],
	["toggle_light", "手电/激光"],
	["lean_left", "左探头"],
	["lean_right", "右探头"],
	["pause", "暂停"],
]

const SETTINGS_PATH := "user://settings.cfg"

var _root: Control
var _main_panel: Control
var _settings_panel: Control
var _rebind_panel: Control
var _slots_panel: Control
var _slots_title: Label
var _slots_list: VBoxContainer
var _slots_mode := "save"
var _save_button: Button
var _load_button: Button
var _credits_label: Label
var _status_label: Label
var _volume_slider: HSlider
var _volume_label: Label
var _quality_buttons: Array = []
var _vsync_buttons: Array = []
var _rebind_buttons: Dictionary = {}
var _rebinding := ""
var _is_open := false


func _ready() -> void:
	process_mode = Node.PROCESS_MODE_ALWAYS
	layer = 50
	_load_bindings()
	_build()
	visible = false


func _unhandled_input(event: InputEvent) -> void:
	if GameState.deploying or _rebinding != "":
		return
	if event.is_action_pressed("pause"):
		toggle()
		get_viewport().set_input_as_handled()


func _input(event: InputEvent) -> void:
	if _rebinding == "":
		return
	if event is InputEventKey and event.pressed and not event.echo:
		_complete_rebind(event)
	elif event is InputEventMouseButton and event.pressed:
		_complete_rebind(event)


func toggle() -> void:
	if _is_open:
		close()
	else:
		open()


func open() -> void:
	_is_open = true
	visible = true
	_show_main()
	get_tree().paused = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_update_labels()


func close() -> void:
	_is_open = false
	visible = false
	_rebinding = ""
	get_tree().paused = false
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _build() -> void:
	_root = Control.new()
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_root)

	var dim := ColorRect.new()
	dim.color = Color(0.0, 0.0, 0.0, 0.62)
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.add_child(dim)

	_build_main()
	_build_settings()
	_build_rebind()
	_build_slots()


func _build_main() -> void:
	_main_panel = PanelContainer.new()
	_main_panel.set_anchors_preset(Control.PRESET_CENTER)
	_main_panel.offset_left = -185
	# 设置搬到二级页之后主面板只剩七个按钮，高度按内容收紧，不留一大片空白。
	_main_panel.offset_top = -205
	_main_panel.offset_right = 185
	_main_panel.offset_bottom = 205
	_root.add_child(_main_panel)

	var margin := _margin()
	_main_panel.add_child(margin)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 10)
	margin.add_child(vbox)

	var title := Label.new()
	title.text = "暂停"
	title.add_theme_font_size_override("font_size", 30)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vbox.add_child(title)

	vbox.add_child(_button("继续游戏", close))

	_credits_label = Label.new()
	_credits_label.add_theme_font_size_override("font_size", 16)
	_credits_label.add_theme_color_override("font_color", Color(0.92, 0.82, 0.45))
	_credits_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vbox.add_child(_credits_label)

	_save_button = _button("保存进度", _on_save)
	vbox.add_child(_save_button)
	_load_button = _button("读取存档", _on_load)
	vbox.add_child(_load_button)
	vbox.add_child(_button("设置", _show_settings))
	vbox.add_child(_button("回到主菜单", _on_return_to_lobby))
	vbox.add_child(_button("退出游戏", _on_quit))

	_status_label = Label.new()
	_status_label.add_theme_font_size_override("font_size", 14)
	_status_label.add_theme_color_override("font_color", Color(0.72, 0.76, 0.68))
	_status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vbox.add_child(_status_label)


## 设置页：和主菜单同一套二级菜单，暂停面板里不再散着放控件。
func _build_settings() -> void:
	_settings_panel = PanelContainer.new()
	_settings_panel.set_anchors_preset(Control.PRESET_CENTER)
	_settings_panel.offset_left = -185
	_settings_panel.offset_top = -142
	_settings_panel.offset_right = 185
	_settings_panel.offset_bottom = 142
	_root.add_child(_settings_panel)

	var margin := _margin()
	_settings_panel.add_child(margin)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 10)
	margin.add_child(vbox)

	var title := Label.new()
	title.text = "设置"
	title.add_theme_font_size_override("font_size", 24)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vbox.add_child(title)

	# 画质档位：运行时项（雾/SSR/敌人可见距离）立刻生效；
	# 建图项（楼梯踏面、树、室内灯投影）下一局重开才看得到。
	var quality_row := _row(vbox, "画质")
	_quality_buttons = []
	for level in GameState.QUALITY_LABELS.size():
		var qbutton := Button.new()
		qbutton.text = String(GameState.QUALITY_LABELS[level])
		qbutton.custom_minimum_size = Vector2(0, 30)
		qbutton.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		qbutton.pressed.connect(_on_quality.bind(level))
		quality_row.add_child(qbutton)
		_quality_buttons.append(qbutton)
	_refresh_quality_buttons()

	# 垂直同步：默认关。50Hz 屏上开 vsync 时，渲染压在 20ms 边缘就会掉到 25fps。
	var vsync_row := _row(vbox, "垂直同步")
	_vsync_buttons = []
	for option: Array in [["关", false], ["开", true]]:
		var on_flag := bool(option[1])
		var vbutton := Button.new()
		vbutton.text = String(option[0])
		vbutton.custom_minimum_size = Vector2(0, 30)
		vbutton.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		vbutton.pressed.connect(_on_vsync.bind(on_flag))
		vsync_row.add_child(vbutton)
		_vsync_buttons.append([vbutton, on_flag])
	_refresh_vsync_buttons()

	_slider_row(vbox, "主音量", 0.0, 100.0, 1.0,
			Sfx.master_volume * 100.0, _on_volume_changed)
	_slider_row(vbox, "灵敏度", 0.4, 2.5, 0.05,
			GameState.mouse_sens_mult, _on_sens_changed)

	vbox.add_child(_button("按键映射", _show_rebind))
	vbox.add_child(_button("返回", _show_main))
	_settings_panel.visible = false


## 一行设置：左标签 + 右侧控件。控件自己挂到这一行上。
func _row(parent: VBoxContainer, label_text: String) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	var label := Label.new()
	label.text = label_text
	label.custom_minimum_size = Vector2(88, 0)
	label.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	row.add_child(label)
	parent.add_child(row)
	return row


func _slider_row(parent: VBoxContainer, label_text: String, min_value: float,
		max_value: float, step: float, current: float, on_change: Callable) -> void:
	var row := _row(parent, label_text)
	var slider := HSlider.new()
	slider.min_value = min_value
	slider.max_value = max_value
	slider.step = step
	slider.value = current
	slider.custom_minimum_size = Vector2(0, 24)
	slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	row.add_child(slider)

	var value := Label.new()
	value.custom_minimum_size = Vector2(54, 0)
	value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	value.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	value.text = _value_text(label_text, slider.value)
	row.add_child(value)

	slider.value_changed.connect(func(v: float) -> void:
		value.text = _value_text(label_text, v)
		on_change.call(v))


func _value_text(label_text: String, value: float) -> String:
	if label_text == "主音量":
		return "%d%%" % int(round(value))
	return "%.2fx" % value


func _on_sens_changed(value: float) -> void:
	GameState.set_mouse_sens(value)


func _build_rebind() -> void:
	_rebind_panel = PanelContainer.new()
	_rebind_panel.set_anchors_preset(Control.PRESET_CENTER)
	_rebind_panel.offset_left = -270
	# 动作补齐到 17 项又多了一行提示，面板略微加高，滚动区仍会兜住超长列表。
	_rebind_panel.offset_top = -290
	_rebind_panel.offset_right = 270
	_rebind_panel.offset_bottom = 290
	_rebind_panel.visible = false
	_root.add_child(_rebind_panel)

	var margin := _margin()
	_rebind_panel.add_child(margin)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 10)
	margin.add_child(vbox)

	var title := Label.new()
	title.text = "按键设置"
	title.add_theme_font_size_override("font_size", 26)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vbox.add_child(title)

	var hint := Label.new()
	hint.text = "点击按钮后按下新键 / 鼠标键；若已被占用将直接覆盖"
	hint.add_theme_font_size_override("font_size", 13)
	hint.add_theme_color_override("font_color", Color(0.72, 0.76, 0.68))
	hint.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vbox.add_child(hint)

	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(0, 350)
	vbox.add_child(scroll)

	var list := VBoxContainer.new()
	list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	list.add_theme_constant_override("separation", 6)
	scroll.add_child(list)

	for entry in REBINDABLE:
		var row := HBoxContainer.new()
		var label := Label.new()
		label.text = entry[1]
		label.custom_minimum_size = Vector2(120, 0)
		row.add_child(label)

		var button := Button.new()
		button.custom_minimum_size = Vector2(190, 32)
		button.pressed.connect(_start_rebind.bind(entry[0]))
		row.add_child(button)

		list.add_child(row)
		_rebind_buttons[entry[0]] = button

	vbox.add_child(_button("返回", _show_settings))


## 存档槽面板：三个槽各占一行，带存档摘要；点哪一行就存/读哪个槽。
func _build_slots() -> void:
	_slots_panel = PanelContainer.new()
	_slots_panel.set_anchors_preset(Control.PRESET_CENTER)
	_slots_panel.offset_left = -230
	_slots_panel.offset_top = -150
	_slots_panel.offset_right = 230
	_slots_panel.offset_bottom = 150
	_root.add_child(_slots_panel)

	var margin := _margin()
	_slots_panel.add_child(margin)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 8)
	margin.add_child(vbox)

	_slots_title = Label.new()
	_slots_title.text = "保存进度"
	_slots_title.add_theme_font_size_override("font_size", 20)
	_slots_title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vbox.add_child(_slots_title)

	_slots_list = VBoxContainer.new()
	_slots_list.add_theme_constant_override("separation", 6)
	vbox.add_child(_slots_list)

	vbox.add_child(_button("返回", _show_main))

	_slots_panel.visible = false


func _margin() -> MarginContainer:
	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 26)
	margin.add_theme_constant_override("margin_right", 26)
	margin.add_theme_constant_override("margin_top", 20)
	margin.add_theme_constant_override("margin_bottom", 20)
	return margin


func _button(text: String, callback: Callable) -> Button:
	var button := Button.new()
	button.text = text
	button.custom_minimum_size = Vector2(0, 38)
	button.pressed.connect(callback)
	return button


func _show_main() -> void:
	_main_panel.visible = true
	_settings_panel.visible = false
	_rebind_panel.visible = false
	_slots_panel.visible = false
	_rebinding = ""
	_update_rebind_buttons()
	_update_labels()
	# 保存/读取只在单人成立：联机时写盘会和别人的进度打架。
	var online := multiplayer.has_multiplayer_peer()
	if _save_button != null:
		_save_button.disabled = online
	if _load_button != null:
		_load_button.disabled = online


## 存档槽面板。mode = "save" 存进选中的槽，"load" 从选中的槽读。
func _show_slots(mode: String) -> void:
	_slots_mode = mode
	_main_panel.visible = false
	_settings_panel.visible = false
	_rebind_panel.visible = false
	_slots_panel.visible = true
	_slots_title.text = "保存进度" if mode == "save" else "读取存档"
	_refresh_slots()


func _refresh_slots() -> void:
	for child in _slots_list.get_children():
		_slots_list.remove_child(child)
		child.queue_free()
	var online := multiplayer.has_multiplayer_peer()
	for info in SaveSystem.list_slots():
		var slot := int(info["slot"])
		var exists := bool(info["exists"])
		var text := "%d 号槽" % slot
		if exists:
			text += "   ¥%d · 击杀 %d · 任务 %d" % [
				int(info["credits"]), int(info["kills"]), int(info["missions"])]
		else:
			text += "   空"
		var btn := _button(text, func() -> void: _on_pick_slot(slot))
		if online and _slots_mode == "save":
			btn.disabled = true
		if not exists and _slots_mode == "load":
			btn.disabled = true
		_slots_list.add_child(btn)


func _on_pick_slot(slot: int) -> void:
	if _slots_mode == "save":
		if multiplayer.has_multiplayer_peer():
			_set_status("联机时不能保存进度")
			_show_main()
			return
		if SaveSystem.save(slot):
			_set_status("%d 号槽已保存" % slot)
		else:
			_set_status("保存失败，详见输出日志")
	else:
		if SaveSystem.load(slot):
			_set_status("存档已读取，配装立即生效")
		else:
			_set_status("读取失败")
	_show_main()


func _show_settings() -> void:
	_main_panel.visible = false
	_settings_panel.visible = true
	_rebind_panel.visible = false
	_slots_panel.visible = false
	_rebinding = ""


func _show_rebind() -> void:
	_main_panel.visible = false
	_settings_panel.visible = false
	_slots_panel.visible = false
	_rebind_panel.visible = true
	_update_rebind_buttons()


func _on_volume_changed(value: float) -> void:
	Sfx.set_master_volume(value / 100.0)
	if _volume_label:
		_volume_label.text = "音量 %d%%" % int(round(value))


## 画质档位：写 user://settings.cfg，立即影响雾/SSR/敌人可见距离；
## 楼梯踏面、树木数量、室内灯投影要下一局建图才变，提示里说明。
func _on_quality(level: int) -> void:
	GameState.set_quality(level)
	_refresh_quality_buttons()
	_set_status("画质：%s —— %s" % [
		GameState.QUALITY_LABELS[level], GameState.QUALITY_HINTS[level]])


func _refresh_quality_buttons() -> void:
	for i in _quality_buttons.size():
		var button: Button = _quality_buttons[i]
		button.modulate = Color(1, 1, 1) if i == GameState.quality_level \
			else Color(0.6, 0.6, 0.58)


func _on_vsync(enabled: bool) -> void:
	GameState.set_vsync(enabled)
	LightControl._apply_vsync()
	_refresh_vsync_buttons()
	_set_status("垂直同步：%s" % ("开（画面无撕裂，帧率受刷新率限制）" if enabled \
		else "关（帧率更高，可能有轻微撕裂）"))


func _refresh_vsync_buttons() -> void:
	for entry: Array in _vsync_buttons:
		var button: Button = entry[0]
		var on_flag := bool(entry[1])
		button.modulate = Color(1, 1, 1) if on_flag == GameState.vsync_enabled \
			else Color(0.6, 0.6, 0.58)


func _on_save() -> void:
	_show_slots("save")


func _on_load() -> void:
	_show_slots("load")


func _set_status(text: String) -> void:
	if _status_label:
		_status_label.text = text


func _update_labels() -> void:
	if _credits_label:
		_credits_label.text = "资金 ¥%d" % GameState.credits
	if _volume_slider:
		# 用 no_signal 同步，避免打开菜单时触发一次多余的 set_master_volume。
		_volume_slider.set_value_no_signal(Sfx.master_volume * 100.0)
	if _volume_label:
		_volume_label.text = "音量 %d%%" % int(round(Sfx.master_volume * 100.0))


func _start_rebind(action: String) -> void:
	_rebinding = action
	if _rebind_buttons.has(action):
		_rebind_buttons[action].text = "按任意键..."


func _complete_rebind(event: InputEvent) -> void:
	InputMap.action_erase_events(_rebinding)
	InputMap.action_add_event(_rebinding, event)
	_rebinding = ""
	_update_rebind_buttons()
	_save_bindings()
	get_viewport().set_input_as_handled()


func _update_rebind_buttons() -> void:
	for action in _rebind_buttons:
		var events := InputMap.action_get_events(action)
		_rebind_buttons[action].text = _event_text(events[0]) if not events.is_empty() else "未绑定"


func _event_text(event: InputEvent) -> String:
	if event is InputEventKey:
		return OS.get_keycode_string(event.physical_keycode)
	if event is InputEventMouseButton:
		match event.button_index:
			MOUSE_BUTTON_LEFT:
				return "鼠标左键"
			MOUSE_BUTTON_RIGHT:
				return "鼠标右键"
			MOUSE_BUTTON_MIDDLE:
				return "鼠标中键"
			MOUSE_BUTTON_WHEEL_UP:
				return "滚轮上"
			MOUSE_BUTTON_WHEEL_DOWN:
				return "滚轮下"
			_:
				return "鼠标 %d" % event.button_index
	return "?"


func _save_bindings() -> void:
	# 先读取已有配置，只改 input 分区，保留 Sfx 写入的 audio/master_volume。
	var cfg := ConfigFile.new()
	cfg.load(SETTINGS_PATH)
	for entry in REBINDABLE:
		var action: String = entry[0]
		var events := InputMap.action_get_events(action)
		if not events.is_empty():
			cfg.set_value("input", action, var_to_str(events[0]))
	cfg.save(SETTINGS_PATH)


func _load_bindings() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_PATH) != OK:
		return
	# 没有 [input] 段时直接返回：get_value 对缺失的段会往控制台刷错误。
	if not cfg.has_section("input"):
		return
	for entry in REBINDABLE:
		var action: String = entry[0]
		# 必须先查 key 是否存在：get_value 缺 key 时会往控制台刷一条错误，
		# 三参默认值并不能让它闭嘴。
		if not cfg.has_section_key("input", action):
			continue
		var stored = cfg.get_value("input", action, null)
		if stored == null:
			continue
		var event = str_to_var(stored)
		if event is InputEvent:
			InputMap.action_erase_events(action)
			InputMap.action_add_event(action, event)


func _on_return_to_lobby() -> void:
	get_tree().paused = false
	GameState.deploying = false
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	if Net.online():
		Net.leave()
	get_tree().change_scene_to_file("res://scenes/lobby.tscn")


func _on_quit() -> void:
	get_tree().quit()

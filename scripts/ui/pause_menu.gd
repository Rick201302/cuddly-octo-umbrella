class_name PauseMenu
extends CanvasLayer

## ESC 菜单：继续、存档、音量、按键设置、退出。
## 难度/弹药/护甲/头盔/配件这些能在战斗中随时改数值的入口已经移除：
## 配装只在部署台决定，中途不能再调整战斗平衡。

## 覆盖 project.godot [input] 里的全部 21 个动作（含医疗快捷菜单）。
## 夜视/热成像（N/T）、背包内丢弃/旋转（G/R）是固定键，不在这个列表里。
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
	["medical_menu", "医疗菜单"],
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
const TacticalUIScript := preload("res://scripts/ui/tactical_ui.gd")

## 设置分类：画面 / 音频 / 操作。世界内的对局设置不在这里，
## 它是部署台的一页，跟"改设置"不是一回事。
const SETTINGS_TABS := ["视频", "画面", "音频", "操作"]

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
var _footer_rule: Control
var _settings_scroll: ScrollContainer
var _settings_panel_max_h := 800.0
var _settings_tab := 0
var _settings_tab_buttons: Array[Button] = []
var _settings_pages: Array[VBoxContainer] = []
var _display_buttons: Array = []
var _volume_slider: HSlider
var _volume_label: Label
var _quality_buttons: Array = []
var _shadow_buttons: Array = []
var _gi_buttons: Array = []
var _rt_buttons: Array = []
var _fog_buttons: Array = []
var _aa_buttons: Array = []
var _gpu_buttons: Array = []
var _gpu_index_buttons: Array = []
var _gpu_info_label: Label
var _vsync_buttons: Array = []
var _fps_buttons: Array = []
var _resolution_buttons: Array = []
var _ui_scale_buttons: Array = []
var _settings_status: Label
var _rebind_buttons: Dictionary = {}
var _rebinding := ""
var _is_open := false

## 外部场景的闸门：返回 false 时按 ESC 不会打开菜单。
## 基地里终端/军火库打开时把 ESC 让给它们关窗，别同时弹暂停菜单。
var open_guard := Callable()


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
		if not _is_open and open_guard.is_valid() and not bool(open_guard.call()):
			return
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
	_root.theme = TacticalUIScript.get_theme()
	add_child(_root)

	var dim := ColorRect.new()
	dim.color = TacticalUIScript.BG_DIM
	dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.add_child(dim)

	_build_main()
	_build_settings()
	_build_rebind()
	_build_slots()


func _build_main() -> void:
	# 面板尺寸交给内容：写死 ±205 时内容比面板高，按钮会顶出边框。
	# CenterContainer 居中 + 固定宽度 400，高度按实际行数长，按钮永远在边框里。
	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(center)

	_main_panel = PanelContainer.new()
	_main_panel.custom_minimum_size = Vector2(400, 0)
	center.add_child(_main_panel)

	var margin := _margin()
	_main_panel.add_child(margin)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 8)
	margin.add_child(vbox)

	var title := Label.new()
	title.text = "暂停"
	title.add_theme_font_size_override("font_size", 30)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vbox.add_child(title)

	# 资金是"这一局打到哪了"的读数，放在标题下面当副标题，
	# 而不是夹在"继续游戏"和"保存进度"中间把按钮组切成两半。
	_credits_label = Label.new()
	_credits_label.add_theme_font_size_override("font_size", 13)
	_credits_label.add_theme_color_override("font_color", TacticalUIScript.TEXT_MUTED)
	_credits_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vbox.add_child(_credits_label)

	vbox.add_child(TacticalUIScript.hline())

	var resume_btn := _button("继续游戏", close)
	TacticalUIScript.style_primary_button(resume_btn, 6)
	vbox.add_child(resume_btn)

	_save_button = _button("保存进度", _on_save)
	vbox.add_child(_save_button)
	_load_button = _button("读取存档", _on_load)
	vbox.add_child(_load_button)
	vbox.add_child(_button("设置", _show_settings))
	vbox.add_child(_button("回到主菜单", _on_return_to_lobby))
	vbox.add_child(_button("退出游戏", _on_quit))

	# 没有提示文字时不占用高度，否则面板底部会空出小半块。
	_footer_rule = TacticalUIScript.hline()
	_footer_rule.custom_minimum_size = Vector2(0, 1)
	_footer_rule.visible = false
	vbox.add_child(_footer_rule)

	_status_label = Label.new()
	_status_label.add_theme_font_size_override("font_size", 13)
	_status_label.add_theme_color_override("font_color", TacticalUIScript.TEXT_MUTED)
	_status_label.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_status_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_status_label.visible = false
	vbox.add_child(_status_label)


## 设置页：和主菜单同一套二级菜单，暂停面板里不再散着放控件。
## 光影选项比原来多了四项，面板改成固定高度 + 滚动区，1280×720 也不会顶出屏幕。
func _build_settings() -> void:
	# 面板高度跟着窗口走：900p 上给足 800px，720p 也不会顶出屏幕，内容仍在滚动区里。
	var view_h := get_viewport().get_visible_rect().size.y
	var panel_h := clampf(view_h - 80.0, 460.0, 800.0)
	_settings_panel = PanelContainer.new()
	_settings_panel.set_anchors_preset(Control.PRESET_CENTER)
	_settings_panel.offset_left = -380
	_settings_panel.offset_top = -panel_h * 0.5
	_settings_panel.offset_right = 380
	_settings_panel.offset_bottom = panel_h * 0.5
	_root.add_child(_settings_panel)

	var margin := _margin()
	_settings_panel.add_child(margin)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 8)
	margin.add_child(vbox)

	var title := Label.new()
	title.text = "设置"
	title.add_theme_font_size_override("font_size", 24)
	title.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	vbox.add_child(title)

	# 分类页签：画面 / 音频 / 操作。原来一长条滚到底，改音量要翻半屏光影开关。
	var tab_row := HBoxContainer.new()
	tab_row.add_theme_constant_override("separation", 6)
	vbox.add_child(tab_row)
	_settings_tab_buttons.clear()
	for i in SETTINGS_TABS.size():
		var tab_btn := Button.new()
		tab_btn.text = String(SETTINGS_TABS[i])
		tab_btn.custom_minimum_size = Vector2(0, 34)
		tab_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		tab_btn.add_theme_font_size_override("font_size", 14)
		tab_btn.pressed.connect(_set_settings_tab.bind(i))
		tab_row.add_child(tab_btn)
		_settings_tab_buttons.append(tab_btn)

	_settings_panel_max_h = panel_h
	var scroll := ScrollContainer.new()
	_settings_scroll = scroll
	scroll.custom_minimum_size = Vector2(0, panel_h - 150.0)
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	vbox.add_child(scroll)

	var host := VBoxContainer.new()
	host.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.add_child(host)

	_settings_pages.clear()
	for i in SETTINGS_TABS.size():
		var page := VBoxContainer.new()
		page.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		page.add_theme_constant_override("separation", 8)
		host.add_child(page)
		_settings_pages.append(page)

	_build_settings_display(_settings_pages[0])
	_build_settings_video(_settings_pages[1])
	_build_settings_audio(_settings_pages[2])
	_build_settings_input(_settings_pages[3])

	# 底部「应用」：窗口模式/分辨率会闪一下，统一在这里落地并写进 settings.cfg。
	var footer := HBoxContainer.new()
	footer.add_theme_constant_override("separation", 12)
	vbox.add_child(footer)
	var apply_btn := Button.new()
	apply_btn.text = "应用"
	apply_btn.custom_minimum_size = Vector2(120, 34)
	apply_btn.size_flags_horizontal = Control.SIZE_SHRINK_BEGIN
	apply_btn.add_theme_font_size_override("font_size", 14)
	TacticalUIScript.style_primary_button(apply_btn, 0)
	apply_btn.pressed.connect(_on_settings_apply)
	footer.add_child(apply_btn)
	_settings_status = Label.new()
	_settings_status.add_theme_font_size_override("font_size", 12)
	_settings_status.add_theme_color_override("font_color", Color(0.62, 0.62, 0.62))
	_settings_status.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_settings_status.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	footer.add_child(_settings_status)

	_settings_tab = clampi(_settings_tab, 0, SETTINGS_TABS.size() - 1)
	_set_settings_tab(_settings_tab, false)
	_refresh_graphics_buttons()
	_settings_panel.visible = false


## 画面：显示模式 + 画质 + 光影微调。光线追踪/GPU 加速/指定显卡已移除：
## 前两项要么没有硬件加速、要么只在启动时生效，最后一项会要求重启游戏。
## 视频：窗口形态 + 分辨率。跟「画面」（画质/光影）分开。
func _build_settings_display(page: VBoxContainer) -> void:
	var display_row := _row(page, "显示模式")
	_display_buttons = []
	for i in GameState.DISPLAY_LABELS.size():
		var btn := Button.new()
		btn.text = String(GameState.DISPLAY_LABELS[i])
		btn.custom_minimum_size = Vector2(0, 30)
		btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		btn.add_theme_font_size_override("font_size", 13)
		btn.pressed.connect(_on_display_mode.bind(i))
		display_row.add_child(btn)
		_display_buttons.append(btn)
	_refresh_display_buttons()

	# 分辨率只对窗口化生效；全屏/无边框铺满显示器，靠 stretch=expand 适配长宽比。
	_resolution_buttons = _choice_row(page, "分辨率", GameState.RESOLUTION_LABELS,
			GameState.resolution_index, _on_resolution)
	_refresh_choice(_resolution_buttons, GameState.resolution_index)

	# 帧率上限放视频页（和显示模式/分辨率同一类：影响输出，不影响画质）。
	_fps_buttons = _choice_row(page, "帧率上限", GameState.FPS_CAP_LABELS,
			GameState.fps_cap_index, _on_fps_cap)
	_ui_scale_buttons = _choice_row(page, "界面大小", GameState.UI_SCALE_LABELS,
			GameState.ui_scale_index, _on_ui_scale)



func _build_settings_video(page: VBoxContainer) -> void:
	# 画质档：运行时项立刻生效；建图项（楼梯踏面、树、室内灯投影）下一局重开才看得到。
	_quality_buttons = _choice_row(page, "画质", GameState.QUALITY_LABELS,
			GameState.quality_level, _on_quality)

	var gpu_head := Label.new()
	gpu_head.text = "光影 / GPU"
	gpu_head.add_theme_font_size_override("font_size", 13)
	gpu_head.add_theme_color_override("font_color", Color(1, 1, 1))
	page.add_child(gpu_head)

	_shadow_buttons = _choice_row(page, "阴影", GameState.SHADOW_LABELS,
			GameState.shadow_quality, _on_shadow)
	_gi_buttons = _choice_row(page, "全局光照", GameState.GI_LABELS,
			GameState.gi_mode, _on_gi)
	_fog_buttons = _choice_row(page, "体积光", GameState.FOG_LABELS,
			GameState.fog_quality, _on_fog)
	_aa_buttons = _choice_row(page, "抗锯齿", GameState.AA_LABELS,
			GameState.aa_mode, _on_aa)

	# 垂直同步：默认关。50Hz 屏上开 vsync 时，渲染压在 20ms 边缘就会掉到 25fps。
	_vsync_buttons = []
	var vsync_row := _row(page, "垂直同步")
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

	# 和垂直同步一样两等分铺满：2 个 96px 小按钮挤在左边很别扭。
	_gpu_buttons = []
	var gpu_row := _row(page, "显卡加速")
	for option: Array in [["关", false], ["开", true]]:
		var on_flag := bool(option[1])
		var gbutton := Button.new()
		gbutton.text = String(option[0])
		gbutton.custom_minimum_size = Vector2(0, 30)
		gbutton.size_flags_horizontal = Control.SIZE_EXPAND_FILL
		gbutton.pressed.connect(_on_gpu_accel.bind(1 if on_flag else 0))
		gpu_row.add_child(gbutton)
		_gpu_buttons.append([gbutton, on_flag])
	_refresh_gpu_buttons()

	_gpu_info_label = Label.new()
	_gpu_info_label.text = "显卡：" + _gpu_text()
	_gpu_info_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_gpu_info_label.add_theme_font_size_override("font_size", 12)
	_gpu_info_label.add_theme_color_override("font_color", Color(0.72, 0.72, 0.72))
	page.add_child(_gpu_info_label)


func _build_settings_audio(page: VBoxContainer) -> void:
	_slider_row(page, "主音量", 0.0, 100.0, 1.0,
			Sfx.master_volume * 100.0, _on_volume_changed)
	# 世界音效只压 3D 声源（枪声/脚步/爆炸），界面提示音不受影响。
	_slider_row(page, "音乐", 0.0, 100.0, 1.0,
			Sfx.music_volume * 100.0, _on_music_volume_changed)
	_slider_row(page, "世界音效", 0.0, 100.0, 1.0,
			Sfx.world_volume * 100.0, _on_world_volume_changed)
	_slider_row(page, "枪械音效", 0.0, 100.0, 1.0,
			Sfx.gun_volume * 100.0, _on_gun_volume_changed)
	_slider_row(page, "手柄震动", 0.0, 100.0, 1.0,
			GamepadSupport.rumble_scale * 100.0, _on_rumble_changed)


func _build_settings_input(page: VBoxContainer) -> void:
	_slider_row(page, "灵敏度", 0.4, 2.5, 0.05,
			GameState.mouse_sens_mult, _on_sens_changed)
	page.add_child(_button("按键映射", _show_rebind))
	page.add_child(_button("返回", _show_main))


func _set_settings_tab(index: int, reset_scroll := true) -> void:
	_settings_tab = clampi(index, 0, _settings_pages.size() - 1)
	for i in _settings_pages.size():
		_settings_pages[i].visible = i == _settings_tab
	for i in _settings_tab_buttons.size():
		TacticalUIScript.style_choice_button(_settings_tab_buttons[i], i == _settings_tab)
	if reset_scroll and _settings_scroll != null:
		_settings_scroll.scroll_vertical = 0
	_fit_settings_panel()


## 应用并保存（与大厅设置页同一套规则）：改动先留在草稿里，这里才真正落地。
func _on_settings_apply() -> void:
	GameState.commit_settings_draft()
	GameState.apply_display_mode()
	Engine.max_fps = 0 if GameState.vsync_enabled else GameState.fps_cap_value()
	GameState._save_video()
	GameState.begin_settings_draft()
	if _settings_status != null:
		_settings_status.text = "已保存"


func _on_resolution(index: int) -> void:
	GameState.set_resolution(index)
	_refresh_choice(_resolution_buttons, GameState.resolution_index)
	_set_status("分辨率：%s" % String(GameState.RESOLUTION_LABELS[index]))


func _on_display_mode(index: int) -> void:
	GameState.set_display_mode(index)
	_refresh_display_buttons()


func _refresh_display_buttons() -> void:
	_refresh_choice(_display_buttons, GameState.display_mode)


func _on_music_volume_changed(value: float) -> void:
	Sfx.set_music_volume(value / 100.0)


func _on_world_volume_changed(value: float) -> void:
	Sfx.set_world_volume(value / 100.0)


func _on_gun_volume_changed(value: float) -> void:
	Sfx.set_gun_volume(value / 100.0)


func _on_rumble_changed(value: float) -> void:
	GamepadSupport.set_rumble_scale(value / 100.0)


## 面板高度按内容收紧（内容多才出滚动条）。必须在布局完成后量，
## 否则 Label 还没拿到宽度，自动换行会算出虚高的最小高度。
func _fit_settings_panel() -> void:
	if _settings_panel == null or _settings_scroll == null:
		return
	var list := _settings_scroll.get_child(0) as Control
	if list == null:
		return
	var fit := minf(_settings_panel_max_h, list.get_combined_minimum_size().y + 110.0)
	_settings_panel.offset_top = -fit * 0.5
	_settings_panel.offset_bottom = fit * 0.5
	_settings_scroll.custom_minimum_size = Vector2(0, fit - 110.0)


## 一组互斥按钮，返回按钮数组（顺序 = 选项值）。
func _choice_row(parent: VBoxContainer, label_text: String, labels: Array,
		current: int, on_pick: Callable) -> Array:
	var row := _row(parent, label_text)
	# 用流式容器：分辨率 7 档这种一排放不下时自动换行，按钮居中而不是被压扁。
	var flow := HFlowContainer.new()
	flow.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	flow.alignment = FlowContainer.ALIGNMENT_CENTER
	flow.add_theme_constant_override("h_separation", 6)
	flow.add_theme_constant_override("v_separation", 4)
	row.add_child(flow)
	var buttons: Array = []
	for i in labels.size():
		var btn := Button.new()
		btn.text = String(labels[i])
		btn.custom_minimum_size = Vector2(96, 30)
		btn.add_theme_font_size_override("font_size", 13)
		btn.pressed.connect(func() -> void: on_pick.call(i))
		flow.add_child(btn)
		buttons.append(btn)
	return buttons


func _gpu_text() -> String:
	var gpu := get_node_or_null("/root/GpuBoot")
	if gpu != null and gpu.has_method("describe"):
		return String(gpu.describe())
	return "%s（Vulkan %s）" % [GameState.gpu_adapter, GameState.gpu_api]


## 一行设置：左标签 + 右侧控件。控件自己挂到这一行上。
func _row(parent: VBoxContainer, label_text: String) -> HBoxContainer:
	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	var label := Label.new()
	label.text = label_text
	label.custom_minimum_size = Vector2(110, 0)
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
	if label_text == "主音量" or label_text == "音乐" or label_text == "世界音效" \
			or label_text == "枪械音效" or label_text == "手柄震动":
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
	# 从设置页退出：没点「应用」的改动全部回滚，避免半改状态留在内存里。
	if _settings_panel != null and _settings_panel.visible and GameState.settings_draft:
		GameState.revert_settings_draft()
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
			text += "   $%d · 击杀 %d · 任务 %d" % [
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
		# 成长数据也按槽：读档前先把等级/许可/军火库/生涯切过去。
		SaveSystem.select_slot(slot)
		if SaveSystem.load(slot):
			_set_status("存档已读取，配装立即生效")
		else:
			_set_status("读取失败")
	_show_main()


func _show_settings() -> void:
	GameState.begin_settings_draft()
	_main_panel.visible = false
	_settings_panel.visible = true
	_fit_settings_panel.call_deferred()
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


## 画质档位：写 user://settings.cfg；同时把四项光影重置成该档预设。
## 楼梯踏面、树木数量、室内灯投影要下一局建图才变，提示里说明。
func _on_quality(level: int) -> void:
	GameState.set_quality(level)
	_refresh_graphics_buttons()
	_set_status("画质：%s" % GameState.QUALITY_LABELS[level])


func _on_shadow(level: int) -> void:
	GameState.set_graphics_option("shadow", level)
	_refresh_graphics_buttons()
	_set_status("阴影：%s" % GameState.SHADOW_LABELS[level])


func _on_gi(mode: int) -> void:
	GameState.set_graphics_option("gi", mode)
	_refresh_graphics_buttons()
	_set_status("全局光照：%s" % GameState.GI_LABELS[mode])


func _on_rt(on_flag: int) -> void:
	GameState.set_graphics_option("rt", on_flag == 1)
	_refresh_graphics_buttons()
	_set_status("光线追踪：%s" % ("开" if on_flag == 1 else "关"))


func _on_fog(mode: int) -> void:
	GameState.set_graphics_option("fog", mode)
	_refresh_graphics_buttons()
	_set_status("体积光：%s" % GameState.FOG_LABELS[mode])


func _on_aa(mode: int) -> void:
	GameState.set_graphics_option("aa", mode)
	_refresh_graphics_buttons()
	_set_status("抗锯齿：%s" % GameState.AA_LABELS[mode])


func _on_gpu_accel(on_flag: int) -> void:
	GameState.set_graphics_option("gpu_accel", on_flag == 1)
	_refresh_graphics_buttons()
	_set_status("GPU 加速：%s" % ("开" if on_flag == 1 else "关"))


## 指定显卡：按钮 0 = 自动，1..3 = GPU 0..2。切换需要重启进程。
func _on_gpu_index(choice: int) -> void:
	var index := choice - 1
	GameState.set_graphics_option("gpu_index", index)
	_refresh_graphics_buttons()
	var gpu := get_node_or_null("/root/GpuBoot")
	if gpu == null:
		return
	var label := "自动" if index < 0 else "GPU %d" % index
	var err := String(gpu.restart_with_gpu(index, false))
	if err == "":
		_set_status("正在用 %s 重启游戏…" % label)
	else:
		_set_status("%s：%s" % [label, err])


func _on_force_high_perf() -> void:
	var gpu := get_node_or_null("/root/GpuBoot")
	if gpu == null:
		return
	var err := String(gpu.restart_with_gpu(-1, true))
	if err == "":
		_set_status("已写入高性能显卡首选项，正在重启…")
	else:
		_set_status("强制独显失败：%s" % err)


func _refresh_graphics_buttons() -> void:
	_refresh_choice(_quality_buttons, GameState.quality_level)
	_refresh_choice(_shadow_buttons, GameState.shadow_quality)
	_refresh_choice(_gi_buttons, GameState.gi_mode)
	_refresh_choice(_rt_buttons, int(GameState.rt_mode))
	_refresh_choice(_fog_buttons, GameState.fog_quality)
	_refresh_choice(_aa_buttons, GameState.aa_mode)
	_refresh_gpu_buttons()
	_refresh_choice(_gpu_index_buttons, GameState.gpu_index + 1)
	_refresh_choice(_fps_buttons, GameState.fps_cap_index)
	if _gpu_info_label != null:
		_gpu_info_label.text = "显卡：" + _gpu_text()
		_gpu_info_label.add_theme_color_override("font_color",
				Color(1, 1, 1) if GameState.gpu_software \
				else Color(0.72, 0.72, 0.72))


func _refresh_choice(buttons: Array, current: int) -> void:
	# 主题里未选中/选中都是黑底白框，只靠 modulate 压灰看不出谁被选中，
	# 所以统一交给 style_choice_button 做"选中反白"。
	for i in buttons.size():
		var button: Button = buttons[i]
		button.modulate = Color(1, 1, 1)
		TacticalUIScript.style_choice_button(button, i == current)


func _refresh_quality_buttons() -> void:
	_refresh_graphics_buttons()


func _on_ui_scale(index: int) -> void:
	GameState.set_ui_scale(index)
	_refresh_choice(_ui_scale_buttons, GameState.ui_scale_index)


func _on_fps_cap(index: int) -> void:
	GameState.set_fps_cap(index)
	_refresh_choice(_fps_buttons, GameState.fps_cap_index)
	_set_status("帧率上限：%s" % String(GameState.FPS_CAP_LABELS[index]))


func _on_vsync(enabled: bool) -> void:
	GameState.set_vsync(enabled)
	LightControl._apply_vsync()
	_refresh_vsync_buttons()
	_set_status("垂直同步：%s" % ("开" if enabled else "关"))


func _refresh_gpu_buttons() -> void:
	for entry: Array in _gpu_buttons:
		var button: Button = entry[0]
		var on_flag := bool(entry[1])
		button.modulate = Color(1, 1, 1)
		TacticalUIScript.style_choice_button(button, on_flag == GameState.gpu_accel)


func _refresh_vsync_buttons() -> void:
	for entry: Array in _vsync_buttons:
		var button: Button = entry[0]
		var on_flag := bool(entry[1])
		button.modulate = Color(1, 1, 1)
		TacticalUIScript.style_choice_button(button, on_flag == GameState.vsync_enabled)


func _on_save() -> void:
	_show_slots("save")


func _on_load() -> void:
	_show_slots("load")


func _set_status(text: String) -> void:
	if _status_label:
		_status_label.text = text
		_status_label.visible = text != ""
	if _footer_rule:
		_footer_rule.visible = text != ""


func _update_labels() -> void:
	if _credits_label:
		_credits_label.text = "资金 $%d" % GameState.credits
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
	# 暂停菜单直接回大厅也算中途退出：局内拾取与缴获的枪不能带走。
	GameState.career_abort()
	get_tree().paused = false
	GameState.deploying = false
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	if Net.online():
		Net.leave()
	get_tree().change_scene_to_file("res://scenes/lobby.tscn")


func _on_quit() -> void:
	get_tree().quit()

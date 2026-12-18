extends CanvasLayer

## RAVEN 终端桌面：黑底 + 琥珀，开机 → 桌面（图标 + 任务栏）→ 单窗口应用。
## 同一时间只开一个 App；窗口不拖动、不缩放，省输入冲突。
## 整个桌面用 Control 搭，之后要贴到房间显示器的 SubViewport 上可以直接搬。

const TacticalUIScript := preload("res://scripts/ui/tactical_ui.gd")
const MailAppScript := preload("res://scripts/ui/terminal/apps/mail_app.gd")
const PermitAppScript := preload("res://scripts/ui/terminal/apps/permit_app.gd")
const SupplyAppScript := preload("res://scripts/ui/terminal/apps/supply_app.gd")
const ArchiveAppScript := preload("res://scripts/ui/terminal/apps/archive_app.gd")
# 已停用：战利品改为撤离后自动出售，不再提供寄卖软件。代码保留，以后要用直接加回 APPS。
const PawnAppScript := preload("res://scripts/ui/terminal/apps/pawn_app.gd")
const GigAppScript := preload("res://scripts/ui/terminal/apps/gig_app.gd")
const UpgradeAppScript := preload("res://scripts/ui/terminal/apps/upgrade_app.gd")
const ArmoryAppScript := preload("res://scripts/ui/terminal/apps/armory_app.gd")
const InsuranceAppScript := preload("res://scripts/ui/terminal/apps/insurance_app.gd")

## App 表：加软件只加一行。label_zh 是中文显示名；没有就回退到 name。
const APPS := [
	{"id": "mail", "name": "MAIL", "label_zh": "邮件", "script": MailAppScript},
	{"id": "permit", "name": "PERMIT", "label_zh": "许可", "script": PermitAppScript},
	# 升级树：与大厅生涯页共用 UpgradeTreeView；点节点扣美金解锁武器/配件的购买权。
	{"id": "upgrade", "name": "TREE", "label_zh": "升级树", "script": UpgradeAppScript},
	# 军需处：武器 / 物品 / 手雷 / 支援标记物统一在这一个入口买；旧军械库已并入军需处，
	# 不再单独占桌面图标（ArmoryAppScript 保留为军需处武器分区的兼容壳）。
	{"id": "supply", "name": "MARKET", "label_zh": "军需处", "script": SupplyAppScript},
	{"id": "archive", "name": "ARCHIVE", "label_zh": "图鉴", "script": ArchiveAppScript},
	# PAWN 已停用：战利品自动出售。不要删 PawnAppScript / pawn_* 实现，以后可能恢复。
	{"id": "gig", "name": "GIG", "label_zh": "零工", "script": GigAppScript},
	# INS 要打完幕一才出现，用 unlock 标记让桌面自己筛。
	{"id": "ins", "name": "INS", "label_zh": "保险", "script": InsuranceAppScript, "unlock": "insurance"},
]

## 打开/关闭时通知房间：按 F 坐进椅子、退出终端站起来都由 base_room 负责。
signal opened
signal closed

var _root: Control
var _desktop: Control
var _boot: Control
var _window: PanelContainer
var _window_body: VBoxContainer
var _window_title: Label
var _task_name: Label
var _clock: Label
var _open_id := ""
var _is_open := false
var _player: Node
var _player_was_process := true
var _player_was_physics := true

## 桌面画在 SubViewport 里，只贴在房间那台显示器上（画中画）。
## 不再提供全屏层：全屏贴图和房间显示器并存时，玩家分不清鼠标归谁，坐标也容易偏。
const VIEW_SIZE := Vector2i(1280, 720)
var _viewport: SubViewport
var _world_host: Node3D


## 和 darkport 的 terminal_overlay 一样：不暂停整局，只冻结玩家自己的处理。
func setup(player_ref: Node) -> void:
	_player = player_ref


func _ready() -> void:
	layer = 132
	process_mode = Node.PROCESS_MODE_ALWAYS
	set_process(false)

	_viewport = SubViewport.new()
	_viewport.size = VIEW_SIZE
	_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	add_child(_viewport)

	_root = Control.new()
	_root.name = "Root"
	_root.mouse_filter = Control.MOUSE_FILTER_STOP
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_viewport.add_child(_root)

	var bg := ColorRect.new()
	bg.color = Color(0.02, 0.025, 0.03, 0.94)
	bg.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	bg.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(bg)

	_boot = _build_boot()
	_root.add_child(_boot)

	_desktop = Control.new()
	_desktop.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_desktop.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_desktop.visible = false
	_root.add_child(_desktop)

	_build_icons()
	_build_taskbar()
	_build_window()


func _build_boot() -> Control:
	var box := CenterContainer.new()
	box.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	var label := Label.new()
	label.text = "RAVEN"
	label.add_theme_font_size_override("font_size", 44)
	label.add_theme_color_override("font_color", TacticalUIScript.ACCENT)
	box.add_child(label)
	return box


func _build_icons() -> void:
	var grid := VBoxContainer.new()
	grid.position = Vector2(48, 48)
	grid.add_theme_constant_override("separation", 10)
	_desktop.add_child(grid)

	for app in APPS:
		if String(app.get("unlock", "")) == "insurance" and not GameState.insurance_unlocked():
			continue
		var btn := Button.new()
		var label := String(app.get("label_zh", ""))
		if label == "":
			label = String(app.get("name", ""))
		btn.text = label
		btn.custom_minimum_size = Vector2(150, 52)
		btn.alignment = HORIZONTAL_ALIGNMENT_LEFT
		btn.add_theme_font_size_override("font_size", TacticalUIScript.FONT_MD)
		TacticalUIScript.style_choice_button(btn, false)
		btn.pressed.connect(open_app.bind(String(app.get("id", ""))))
		grid.add_child(btn)


func _build_taskbar() -> void:
	var bar := PanelContainer.new()
	bar.set_anchors_and_offsets_preset(Control.PRESET_BOTTOM_WIDE)
	bar.offset_top = -38
	bar.add_theme_stylebox_override("panel",
		TacticalUIScript.make_box(TacticalUIScript.SURFACE_CARD, TacticalUIScript.BORDER, 0, 1, 12, 4))
	_desktop.add_child(bar)

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	bar.add_child(row)

	_task_name = Label.new()
	_task_name.text = "桌面"
	_task_name.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_task_name.add_theme_font_size_override("font_size", TacticalUIScript.FONT_SM)
	_task_name.add_theme_color_override("font_color", TacticalUIScript.TEXT_MUTED)
	row.add_child(_task_name)

	_clock = Label.new()
	_clock.add_theme_font_size_override("font_size", TacticalUIScript.FONT_SM)
	_clock.add_theme_color_override("font_color", TacticalUIScript.TEXT_DIM)
	row.add_child(_clock)

	var quit := Button.new()
	quit.text = "关闭终端"
	quit.custom_minimum_size = Vector2(110, 28)
	quit.add_theme_font_size_override("font_size", TacticalUIScript.FONT_SM)
	quit.pressed.connect(close)
	row.add_child(quit)


func _build_window() -> void:
	_window = PanelContainer.new()
	_window.set_anchors_and_offsets_preset(Control.PRESET_CENTER)
	_window.offset_left = -440
	_window.offset_right = 440
	_window.offset_top = -280
	_window.offset_bottom = 260
	_window.add_theme_stylebox_override("panel",
		TacticalUIScript.make_box(TacticalUIScript.SURFACE, TacticalUIScript.BORDER))
	_window.visible = false
	_desktop.add_child(_window)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 8)
	_window.add_child(box)

	var title_bar := HBoxContainer.new()
	title_bar.add_theme_constant_override("separation", 8)
	box.add_child(title_bar)

	_window_title = Label.new()
	_window_title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_window_title.add_theme_font_size_override("font_size", TacticalUIScript.FONT_MD)
	_window_title.add_theme_color_override("font_color", TacticalUIScript.ACCENT)
	title_bar.add_child(_window_title)

	var close_btn := Button.new()
	close_btn.text = "✕"
	close_btn.custom_minimum_size = Vector2(28, 24)
	close_btn.add_theme_font_size_override("font_size", TacticalUIScript.FONT_SM)
	close_btn.pressed.connect(close_app)
	title_bar.add_child(close_btn)

	box.add_child(TacticalUIScript.hline())

	_window_body = VBoxContainer.new()
	_window_body.size_flags_vertical = Control.SIZE_EXPAND_FILL
	box.add_child(_window_body)


## 打开终端：先黑屏显示 RAVEN，再进桌面。参数是给 terminal_prop 的通用调用留的。
func open(_level_path: String = "") -> void:
	if _is_open:
		return
	_is_open = true
	GameState.terminal_open = true
	if is_instance_valid(_player):
		_player_was_process = _player.is_processing()
		_player_was_physics = _player.is_physics_processing()
		_player.set_process(false)
		_player.set_physics_process(false)
	_root.visible = true
	_boot.visible = true
	_desktop.visible = false
	# 打开即画中画：鼠标交给房间显示器做射线转发，桌面本身不再占全屏。
	if is_instance_valid(_world_host):
		_world_host.call("set_interactive", true)
	opened.emit()
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	set_process(true)
	_update_clock()
	await get_tree().create_timer(0.9).timeout
	if not _is_open:
		return
	_boot.visible = false
	_desktop.visible = true


func close() -> void:
	if not _is_open:
		return
	_is_open = false
	# 先落 terminal_open：mission_director 每帧看这个旗标，留 true 会让局内逻辑停摆。
	GameState.terminal_open = false
	close_app()
	if is_instance_valid(_world_host):
		_world_host.call("set_interactive", false)
	set_process(false)
	# 先通知房间复位玩家（站起来、离开椅子），再恢复玩家自己的处理，
	# 否则玩家 _process 会在复位前把头部高度拉回站姿，表现为起身瞬移。
	closed.emit()
	if is_instance_valid(_player):
		_player.set_process(_player_was_process)
		_player.set_physics_process(_player_was_physics)
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func is_open() -> bool:
	return _is_open


## 绑定房间里的显示器，并把画中画的开关交给它。
func bind_world_host(host: Node3D) -> void:
	_world_host = host
	if is_instance_valid(host):
		host.call("set_screen_texture", _viewport.get_texture())


## 房间显示器把光标换算成 viewport 坐标后，事件从这里进桌面。
func view_size() -> Vector2i:
	return VIEW_SIZE


func push_screen_event(event: InputEvent, viewport_pos: Vector2) -> void:
	if not _is_open:
		return
	var ev := event.duplicate()
	if ev is InputEventMouse:
		ev.position = viewport_pos
		ev.global_position = viewport_pos
	_viewport.push_input(ev)


func open_app(app_id: String) -> void:
	close_app()
	var app: Dictionary = {}
	for entry in APPS:
		if String(entry.get("id", "")) == app_id:
			app = entry
			break
	if app.is_empty():
		return
	_open_id = app_id
	var label := String(app.get("label_zh", ""))
	if label == "":
		label = String(app.get("name", app_id))
	_window_title.text = label
	var script: Script = app.get("script")
	var instance: Node = script.new()
	instance.setup(self)
	_window_body.add_child(instance)
	_window.visible = true
	_task_name.text = label


func close_app() -> void:
	_open_id = ""
	_window.visible = false
	_task_name.text = "桌面"
	for c in _window_body.get_children():
		# 先摘下来再释放：queue_free 要到下一帧才生效，立即读子节点数会读到残留。
		_window_body.remove_child(c)
		c.queue_free()


func _process(_delta: float) -> void:
	_update_clock()


func _update_clock() -> void:
	var t := Time.get_time_dict_from_system()
	_clock.text = "%02d:%02d" % [int(t.hour), int(t.minute)]


func _input(event: InputEvent) -> void:
	if not _is_open:
		return
	# 鼠标不在这里处理：画中画下所有指针事件都由房间显示器射线换算后送进 push_screen_event。
	if event.is_action_pressed("ui_cancel"):
		if _open_id != "":
			close_app()
		else:
			close()
		get_viewport().set_input_as_handled()

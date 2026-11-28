extends CanvasLayer

## 全屏终端层（假画中画）：中间 84% 是 CRT 终端，四周留房间余光。
## 打开时释放鼠标、冻结玩家输入（不动整个世界，敌人照常行动），ESC 关闭。
## 规则与画面都在 addons/darkport 里，本文件只负责"怎么显示、怎么开关"。

const TerminalScreenScene := preload("res://addons/darkport/game/terminal/terminal_screen.tscn")
const CrtShader := preload("res://addons/darkport/game/terminal/crt.gdshader")

## 关卡数据默认值；机柜可以通过 open(路径) 换成别的关。
@export var level_path := "res://addons/darkport/core/breach_core/data/levels/relay_01.json"

signal opened
signal closed

var _player: Node
var _hud: Node
var _open := false
var _screen: Control
var _viewport: SubViewport
var _container: SubViewportContainer
var _dim: ColorRect
var _frame: Control
var _player_was_process := true
var _player_was_physics := true


func setup(player_ref: Node, hud_ref: Node) -> void:
	_player = player_ref
	_hud = hud_ref


func _ready() -> void:
	layer = 50
	process_mode = Node.PROCESS_MODE_ALWAYS
	_build()
	visible = false


func is_open() -> bool:
	return _open


func open(new_level_path: String = "") -> void:
	if _open:
		return
	if new_level_path != "" and _screen != null and String(_screen.get("level_path")) != new_level_path:
		_screen.call("load_level", new_level_path)
	_open = true
	visible = true
	GameState.terminal_open = true

	if is_instance_valid(_player):
		_player_was_process = _player.is_processing()
		_player_was_physics = _player.is_physics_processing()
		# 不暂停整局（敌人要能打死坐在终端前的你），只冻结玩家自己的处理。
		_player.set_process(false)
		_player.set_physics_process(false)
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	if _screen != null and _screen.has_method("grab_terminal_focus"):
		_screen.call("grab_terminal_focus")
	opened.emit()


func close() -> void:
	if not _open:
		return
	_open = false
	visible = false
	GameState.terminal_open = false

	if is_instance_valid(_player):
		_player.set_process(_player_was_process)
		_player.set_physics_process(_player_was_physics)
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	if _screen != null:
		var input := _screen.get_node_or_null("Input")
		if input != null:
			input.release_focus()
	closed.emit()


## 自检/脚本用：等效玩家敲一行，返回规则层输出。
func submit_line(text: String) -> PackedStringArray:
	if _screen == null or not _screen.has_method("submit_line"):
		return PackedStringArray()
	return _screen.call("submit_line", text)


func _input(event: InputEvent) -> void:
	if not _open:
		return
	# ESC 由终端吃掉，不能漏给暂停菜单。
	if event.is_action_pressed("pause"):
		close()
		get_viewport().set_input_as_handled()


# ---------------------------------------------------------------- 构建

func _build() -> void:
	var root := Control.new()
	root.name = "Root"
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)

	_dim = ColorRect.new()
	_dim.name = "Dim"
	_dim.color = Color(0.0, 0.0, 0.0, 0.62)
	_dim.set_anchors_preset(Control.PRESET_FULL_RECT)
	_dim.mouse_filter = Control.MOUSE_FILTER_STOP
	root.add_child(_dim)

	_frame = Control.new()
	_frame.name = "ScreenFrame"
	_frame.anchor_left = 0.08
	_frame.anchor_top = 0.10
	_frame.anchor_right = 0.92
	_frame.anchor_bottom = 0.90
	_frame.offset_left = 0.0
	_frame.offset_top = 0.0
	_frame.offset_right = 0.0
	_frame.offset_bottom = 0.0
	_dim.add_child(_frame)

	var mat := ShaderMaterial.new()
	mat.shader = CrtShader

	_container = SubViewportContainer.new()
	_container.name = "Screen"
	_container.stretch = true
	_container.material = mat
	_container.set_anchors_preset(Control.PRESET_FULL_RECT)
	_frame.add_child(_container)

	_viewport = SubViewport.new()
	_viewport.name = "SubViewport"
	_viewport.disable_3d = true
	_viewport.handle_input_locally = false
	_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_viewport.size = Vector2i(1280, 720)
	_container.add_child(_viewport)

	_screen = TerminalScreenScene.instantiate()
	_screen.name = "TerminalScreen"
	_screen.set("level_path", level_path)
	_viewport.add_child(_screen)

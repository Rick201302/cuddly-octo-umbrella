class_name GamepadSupport
extends Node

## 手柄支持：运行时给现有输入动作补手柄事件，菜单里用右摇杆驱动鼠标。
## 不写进 project.godot，是为了不动键鼠那份配置；按键映射页读的仍是 InputMap，
## 所以这里加进来的手柄绑定在映射页里也看得到。

## Xbox 布局常见编号（Godot 4）：A=0 B=1 X=2 Y=3 BACK=4 START=6 L3=7 R3=8 LB=9 RB=10，
## 十字键上/下/左/右 = 11/13/12/14，扳机轴 LT=4 RT=5。
const BTN_A := 0
const BTN_B := 1
const BTN_X := 2
const BTN_Y := 3
const BTN_BACK := 4
const BTN_START := 6
const BTN_L3 := 7
const BTN_R3 := 8
const BTN_LB := 9
const BTN_RB := 10
const BTN_DPAD_UP := 11
const BTN_DPAD_DOWN := 13
const BTN_DPAD_LEFT := 12
const BTN_DPAD_RIGHT := 14

const AXIS_LEFT_X := 0
const AXIS_LEFT_Y := 1
const AXIS_RIGHT_X := 2
const AXIS_RIGHT_Y := 3
const AXIS_LT := 4
const AXIS_RT := 5

## 菜单里摇杆推动鼠标的速度（像素/秒）。
const CURSOR_SPEED := 1250.0

## 震动预设：[细振, 重振, 时长(秒)]。细振对应"枪机在手里"的高频感，
## 重振对应"炸在脚边"的低频推力，两者按操作类型配比例。
const RUMBLE := {
	"shot": [0.30, 0.10, 0.055],
	"shot_heavy": [0.48, 0.30, 0.075],
	"explosion": [0.90, 1.00, 0.42],
	"explosion_far": [0.45, 0.55, 0.25],
	"hurt": [0.62, 0.85, 0.15],
	"land": [0.50, 0.45, 0.10],
	"jump": [0.16, 0.10, 0.05],
	"reload": [0.22, 0.16, 0.10],
	"pickup": [0.20, 0.14, 0.06],
	"deploy": [0.30, 0.24, 0.08],
	"shield_hit": [0.60, 0.72, 0.13],
	"ui": [0.14, 0.10, 0.035],
}

## 同类反馈的最小间隔（秒）：连发步枪 800rpm ≈ 0.075 秒一发，
## 不留间隔会被切成碎末，反而没有"连发"的手感。
const RUMBLE_GAP := {"shot": 0.045, "shot_heavy": 0.06, "ui": 0.10, "land": 0.12}

static var _last_pulse := {}

const SETTINGS_PATH := "user://settings.cfg"
## 手柄诊断日志：玩家看不到控制台时，把这个文件发过来就能定位"插了但没反应"。
const LOG_PATH := "user://gamepad.log"
## 震动强度 0.0-1.0，设置页可调；0 等于关掉震动。
static var rumble_scale := 1.0


## 读/写 user://settings.cfg 的 gamepad/rumble。只改这一项，保留 audio/input 等分区。
static func load_rumble() -> void:
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_PATH) == OK:
		rumble_scale = clampf(float(cfg.get_value("gamepad", "rumble", 1.0)), 0.0, 1.0)


static func set_rumble_scale(value: float) -> void:
	rumble_scale = clampf(value, 0.0, 1.0)
	var cfg := ConfigFile.new()
	cfg.load(SETTINGS_PATH)
	cfg.set_value("gamepad", "rumble", rumble_scale)
	cfg.save(SETTINGS_PATH)


## 触发一次震动。没有手柄时静默跳过，键盘玩家不受影响。
static func pulse(kind: String) -> void:
	var pads := Input.get_connected_joypads()
	if pads.is_empty():
		var fallback := active_pad()
		if fallback < 0:
			return
		pads = [fallback]
	if rumble_scale <= 0.01:
		return
	var spec: Array = RUMBLE.get(kind, RUMBLE["ui"])
	var gap := float(RUMBLE_GAP.get(kind, 0.0))
	if gap > 0.0:
		var now := Time.get_ticks_msec() / 1000.0
		if now - float(_last_pulse.get(kind, -100.0)) < gap:
			return
		_last_pulse[kind] = now
	# 手柄马达的"振幅"感知是压扁的：线性乘 0.3 常常一点感觉都没有，
	# 这里用平方根抬一抬低档，30% 实际接近 55%，100% 仍是满档。
	var amp := clampf(sqrt(rumble_scale), 0.0, 1.0)
	for pad in pads:
		Input.start_joy_vibration(int(pad), float(spec[0]) * amp,
			float(spec[1]) * amp, float(spec[2]))


## 动作 → 手柄事件列表。动作不存在就跳过，不新建，避免污染按键映射页。
const BINDINGS := {
	"move_forward": [["axis", AXIS_LEFT_Y, -1.0]],
	"move_back": [["axis", AXIS_LEFT_Y, 1.0]],
	"move_left": [["axis", AXIS_LEFT_X, -1.0]],
	"move_right": [["axis", AXIS_LEFT_X, 1.0]],
	"jump": [["btn", BTN_A]],
	"crouch": [["btn", BTN_B]],
	"sprint": [["btn", BTN_L3]],
	"fire": [["axis", AXIS_RT, 0.25]],
	"aim": [["axis", AXIS_LT, 0.25]],
	"reload": [["btn", BTN_X]],
	"interact": [["btn", BTN_Y]],
	"throw_grenade": [["btn", BTN_RB]],
	"support_throw": [["btn", BTN_LB]],
	"cycle_throwable": [["btn", BTN_DPAD_LEFT]],
	"fire_mode": [["btn", BTN_DPAD_RIGHT]],
	"build_mode": [["btn", BTN_DPAD_UP]],
	"deploy_place": [["btn", BTN_DPAD_DOWN]],
	"equip_gear": [["btn", BTN_R3]],
	"pause": [["btn", BTN_START]],
}
## BACK 键是"短按开背包 / 长按开手电"，不直接绑动作，靠 _input 里的时长判定分发。
const BACK_HOLD_SEC := 0.45

var _was_visible := false
var _back_down_at := -1.0
## 蓝牙手柄有时收得到事件、却不在 get_connected_joypads() 里（Windows 归类成 HID），
## 记下最后一条手柄事件的 device id 兜底，视角与震动才不至于全哑。
static var _last_device := -1


func _ready() -> void:
	load_rumble()
	_bind_actions()
	# 手柄/键鼠可以随时切换，这里不缓存设备号，每次现查。
	process_mode = Node.PROCESS_MODE_ALWAYS
	Input.joy_connection_changed.connect(_on_joy_connection_changed)
	_report_pads("启动")


## 插拔手柄时重新补绑定，并把手柄信息打到日志，方便排查"插了但游戏没反应"。
func _on_joy_connection_changed(_device: int, connected: bool) -> void:
	if connected:
		_bind_actions()
	_report_pads("热插拔" if connected else "断开")


func _report_pads(reason: String) -> void:
	var pads := Input.get_connected_joypads()
	var line := ""
	if pads.is_empty():
		line = "[Gamepad] %s：没有检测到手柄（检查 XInput 模式 / 换 USB 口）" % reason
	else:
		var parts: Array[String] = []
		for id in pads:
			parts.append("#%d %s%s" % [int(id), Input.get_joy_name(int(id)),
				"" if Input.is_joy_known(int(id)) else "（未收录映射，按默认编号走）"])
		line = "[Gamepad] %s：%s" % [reason, ", ".join(parts)]
	print(line)
	# 同时写一份到 user://，玩家看不到控制台时也能把文件发过来定位。
	var f := FileAccess.open(LOG_PATH, FileAccess.READ_WRITE if FileAccess.file_exists(LOG_PATH) else FileAccess.WRITE)
	if f != null:
		f.seek_end()
		f.store_line("%s %s" % [Time.get_datetime_string_from_system(), line])
		f.close()


func _bind_actions() -> void:
	for action: String in BINDINGS:
		if not InputMap.has_action(action):
			continue
		for spec: Array in BINDINGS[action]:
			var ev: InputEvent = _make_event(spec)
			if ev == null:
				continue
			# 同一台机器重启游戏会重复调用，先查一遍免得多绑一条。
			var exists := false
			for old in InputMap.action_get_events(action):
				if old.is_match(ev):
					exists = true
					break
			if not exists:
				InputMap.action_add_event(action, ev)


func _make_event(spec: Array) -> InputEvent:
	if String(spec[0]) == "btn":
		var b := InputEventJoypadButton.new()
		b.device = -1
		b.button_index = int(spec[1])
		b.pressed = true
		return b
	var m := InputEventJoypadMotion.new()
	m.device = -1
	m.axis = int(spec[1])
	m.axis_value = float(spec[2])
	return m


func _process(delta: float) -> void:
	var visible_mouse := Input.mouse_mode != Input.MOUSE_MODE_CAPTURED
	# 只有菜单（鼠标可见）才接管光标；进局后鼠标被捕获，右摇杆交给玩家转视角。
	if not visible_mouse:
		_was_visible = false
		return
	var pad := active_pad()
	if pad < 0:
		return
	var stick := Vector2(
		Input.get_joy_axis(pad, AXIS_RIGHT_X),
		Input.get_joy_axis(pad, AXIS_RIGHT_Y))
	var dpad := Vector2(
		Input.get_joy_axis(pad, AXIS_LEFT_X),
		Input.get_joy_axis(pad, AXIS_LEFT_Y))
	var move := stick if stick.length() > 0.2 else dpad
	if move.length() < 0.2:
		_was_visible = true
		return
	var vp := get_viewport()
	var rect := vp.get_visible_rect()
	var pos := vp.get_mouse_position() + move * CURSOR_SPEED * delta
	pos.x = clampf(pos.x, rect.position.x, rect.end.x)
	pos.y = clampf(pos.y, rect.position.y, rect.end.y)
	vp.warp_mouse(pos)
	_was_visible = true


static func active_pad() -> int:
	var pads := Input.get_connected_joypads()
	return int(pads[0]) if not pads.is_empty() else _last_device


func _input(event: InputEvent) -> void:
	if event is InputEventJoypadButton or event is InputEventJoypadMotion:
		if event.device != _last_device:
			_last_device = event.device
			print("[Gamepad] 收到手柄事件 device=%d（连接列表=%s）" % [
				_last_device, str(Input.get_connected_joypads())])
	var button := event as InputEventJoypadButton
	if button == null or button.button_index != BTN_BACK:
		return
	if button.pressed:
		_back_down_at = Time.get_ticks_msec() / 1000.0
		return
	if _back_down_at < 0.0:
		return
	var held := Time.get_ticks_msec() / 1000.0 - _back_down_at
	_back_down_at = -1.0
	pulse("ui")
	_tap_action("toggle_light" if held >= BACK_HOLD_SEC else "inventory")


## 用合成输入触发已有动作，免得为了"一键两用"去改 project.godot 的键位表。
func _tap_action(action: String) -> void:
	if not InputMap.has_action(action):
		return
	Input.action_press(action)
	# 下一帧松开，保证 is_action_just_pressed() 能读到这一次。
	get_tree().create_timer(0.0).timeout.connect(Input.action_release.bind(action), CONNECT_ONE_SHOT)


func _unhandled_input(event: InputEvent) -> void:
	if not (event is InputEventJoypadButton) or not event.pressed:
		return
	if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
		return
	var button := int(event.button_index)
	# 菜单里的确认/返回：A 当左键、B 当右键，交给现有控件自己处理。
	if button == BTN_A:
		pulse("ui")
		_click(MOUSE_BUTTON_LEFT)
		get_viewport().set_input_as_handled()
	elif button == BTN_B:
		pulse("ui")
		_click(MOUSE_BUTTON_RIGHT)
		get_viewport().set_input_as_handled()


func _click(button: int) -> void:
	var pos := get_viewport().get_mouse_position()
	var down := InputEventMouseButton.new()
	down.button_index = button
	down.pressed = true
	down.position = pos
	down.global_position = pos
	Input.parse_input_event(down)
	var up := InputEventMouseButton.new()
	up.button_index = button
	up.pressed = false
	up.position = pos
	up.global_position = pos
	Input.parse_input_event(up)


func _first_joypad() -> int:
	return active_pad()


## 让玩家用右摇杆转视角：把摇杆量换算成鼠标位移交给玩家现有的灵敏度曲线。
static func look_delta(pad: int, delta: float) -> Vector2:
	if pad < 0:
		pad = active_pad()
	if pad < 0:
		return Vector2.ZERO
	var stick := Vector2(
		Input.get_joy_axis(pad, AXIS_RIGHT_X),
		Input.get_joy_axis(pad, AXIS_RIGHT_Y))
	if stick.length() < 0.15:
		return Vector2.ZERO
	# 摇杆推到底约等于每帧 12 像素的鼠标位移，与 0.02 灵敏度手感接近。
	return stick * 720.0 * delta

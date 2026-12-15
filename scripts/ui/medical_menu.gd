extends CanvasLayer

## 医疗菜单（H 键）——左侧人体、右侧药品，生命体征必须"量"出来。
##
## 人体是画出来的（scripts/ui/medical_body.gd）：七个部位各自可命中，颜色跟耐久走，
## 出血画斜纹、骨折画折线。血压和血氧不再直接读玩家真实值：没测过就是「—」，
## 测过才显示读数；没有便携监护仪时读数是估算值，标「约」并给出误差。
## 站在友军旁边按 H 打开的是对方界面，只读：部位与读数照常显示，药品区写明
## 「不是你的背包」，不给用药按钮。

const TacticalUIScript := preload("res://scripts/ui/tactical_ui.gd")
const MedicalBodyScript := preload("res://scripts/ui/medical_body.gd")

## 不列进快捷菜单的医疗品（起搏器有独立的倒地自救流程）。
const EXCLUDED := ["defibrillator"]

const ZONES := ["head", "thorax", "abdomen", "arm_l", "arm_r", "leg_l", "leg_r"]
const ZONE_NAMES := {
	"head": "头部", "thorax": "胸部", "abdomen": "腹部",
	"arm_l": "左臂", "arm_r": "右臂", "leg_l": "左腿", "leg_r": "右腿",
}

const PANEL_W := 800.0
const LIST_W := 430.0
const ITEM_H := 36.0
const BODY_W := 220.0
const BODY_H := 360.0
## 找附近友军的半径（米）。
const FRIENDLY_RANGE := 3.2
## 便携监护仪没有时的读数误差，和 player.gd 的 CUFF_* 常量保持一致。
const CUFF_SYS_ERR := 12
const CUFF_DIA_ERR := 8
const CUFF_SPO2_ERR := 5

## 心电波形：绿色折线在网格上向右滚动，末尾是最新采样。
## 波形是标准 P-QRS-T 的解析近似——不接真实 ECG 数据，但心率、幅度跟着伤情走，
## 所以在菜单里能一眼看出「跳得多快、还有没有搏动」。
class EcgTrace extends Control:
	const SAMPLES := 260
	## 一个完整扫描周期（秒）：整幅波形滚过去的时间。
	const SPAN := 2.6
	## 波形幅度（像素，相对控件高度的一半）。
	const AMP := 0.82
	## 呼吸引起的基线漂移上限（像素）。
	const WANDER_MAX := 3.0

	var bpm := 72.0
	var flatline := false
	var trace_color := Color(0.36, 0.95, 0.62, 1.0)

	var _vals: PackedFloat32Array = PackedFloat32Array()
	var _cursor := 0
	var _phase := 0.0
	var _acc := 0.0
	## 生理状态换算出的形态：振幅、R 波高度、节律不齐、呼吸漂移。
	var _amp_scale: float = 1.0
	var _r_scale: float = 1.0
	var _irregular: float = 0.0
	var _breath: float = 0.0
	var _wander_phase: float = 0.0
	## 当前搏动周期相对标称周期的倍数（不齐时在 1±0.08 内）。
	var _beat_scale: float = 1.0
	## 确定性伪随机状态：每个搏动取一次，不在每帧里抖。
	var _rng_state: int = 20240613

	func _init() -> void:
		custom_minimum_size = Vector2(224.0, 58.0)
		mouse_filter = Control.MOUSE_FILTER_IGNORE
		_vals.resize(SAMPLES)
		_vals.fill(0.0)

	## 生理状态 → 波形形态。pain/stamina/bleed/adrenaline/breath 都是 0..1。
	func set_physio(state: Dictionary) -> void:
		var pain: float = clampf(float(state.get("pain", 0.0)), 0.0, 1.0)
		var stamina: float = clampf(float(state.get("stamina", 1.0)), 0.0, 1.0)
		var bleed: float = clampf(float(state.get("bleed", 0.0)), 0.0, 1.0)
		var adrenaline: float = clampf(float(state.get("adrenaline", 0.0)), 0.0, 1.0)
		# 收缩力度：体力见底、剧痛时整幅波形收小；出血和肾上腺素反而顶得更足。
		_amp_scale = clampf(0.55 + 0.45 * stamina - 0.18 * pain
				+ 0.35 * bleed + 0.30 * adrenaline, 0.40, 1.50)
		# R 波单独再拉：体力低 → 波峰矮，疼痛高 → 波峰尖，范围 0.7..1.3。
		_r_scale = clampf(0.70 + 0.30 * stamina + 0.30 * pain, 0.70, 1.30)
		# 剧痛或明显失血时搏动间期不齐，画出来才像真的在乱跳。
		_irregular = 1.0 if pain > 0.60 or bleed > 0.40 else 0.0
		_breath = clampf(float(state.get("breath", 0.0)), 0.0, 1.0)

	## 每个搏动周期重新取一次 1±0.08 的抖动倍数。用 LCG 而不是 randf：
	## 同样的生理状态每次打开菜单得到同样的节律，不会每帧乱跳。
	func _roll_beat_scale() -> void:
		if _irregular <= 0.0:
			_beat_scale = 1.0
			return
		_rng_state = (_rng_state * 1103515245 + 12345) & 0x7FFFFFFF
		var unit: float = float(_rng_state) / 2147483647.0
		_beat_scale = 1.0 + (unit * 2.0 - 1.0) * 0.08

	func _process(delta: float) -> void:
		if not is_visible_in_tree():
			return
		# 胸廓起伏带慢速基线漂移，频率固定在 0.28Hz 左右。
		_wander_phase = fmod(_wander_phase + delta * TAU * 0.28, TAU)
		if flatline:
			# 直线：仍然推进采样，但值恒为 0，波形会自己抹平。
			_phase = 0.0
		else:
			# 一个搏动周期走完才重新掷一次节律抖动，帧间保持稳定。
			_phase += delta * clampf(bpm, 10.0, 240.0) / 60.0 / _beat_scale
			while _phase >= 1.0:
				_phase -= 1.0
				_roll_beat_scale()
		# 每帧写入的采样数 = 帧时长对应的一格；不足一格也要写一格，否则卡顿时会出平台。
		_acc += delta
		var step := SPAN / float(SAMPLES)
		var n := 0
		while _acc >= step and n < SAMPLES:
			_acc -= step
			n += 1
			_vals[_cursor] = 0.0 if flatline else _wave(_phase)
			_cursor = (_cursor + 1) % SAMPLES
		if n > 0:
			queue_redraw()

	## P-QRS-T：五个高斯脉冲叠加。相位 0 是心室除极起点，往回推一点让 QRS 落在中间。
	func _wave(p: float) -> float:
		var x := p
		var v := 0.0
		v += 0.11 * _pulse(x, 0.16, 0.030)      # P
		v -= 0.13 * _pulse(x, 0.285, 0.008)     # Q
		v += 1.00 * _r_scale * _pulse(x, 0.310, 0.011)  # R
		v -= 0.30 * _pulse(x, 0.338, 0.013)     # S
		v += 0.24 * _pulse(x, 0.470, 0.045)     # T
		return v

	func _pulse(x: float, center: float, width: float) -> float:
		var d := (x - center) / width
		return exp(-d * d)

	func _draw() -> void:
		var w := size.x
		var h := size.y
		# 呼吸越大，整条波形上下漂得越明显，最多 ±3 像素。
		var drift: float = sin(_wander_phase) * WANDER_MAX * _breath
		var mid := h * 0.5 + drift
		var grid := Color(trace_color.r, trace_color.g, trace_color.b, 0.10)
		for i in range(1, 4):
			var gy := h * float(i) / 4.0
			draw_line(Vector2(0.0, gy), Vector2(w, gy), grid, 1.0)
		var cols := 6
		for i in range(1, cols):
			var gx := w * float(i) / float(cols)
			draw_line(Vector2(gx, 0.0), Vector2(gx, h), grid, 1.0)
		var pts: PackedVector2Array = PackedVector2Array()
		pts.resize(SAMPLES)
		var amp := h * 0.5 * AMP * _amp_scale
		for i in SAMPLES:
			var idx := (_cursor + i) % SAMPLES
			var x := w * float(i) / float(SAMPLES - 1)
			var y := mid - _vals[idx] * amp
			pts[i] = Vector2(x, clampf(y, 1.0, h - 1.0))
		draw_polyline(pts, trace_color, 1.6, true)
		# 最右端一个亮点：心跳扫到的位置
		var last := pts[SAMPLES - 1]
		draw_circle(last, 2.2, trace_color)


var _is_open := false
var _root: Control
var _title: Label
var _vitals: Label
var _ecg: EcgTrace
var _bpm_box: VBoxContainer
var _bpm: Label
var _measure_note: Label
var _body: Control
var _zone_title: Label
var _zone_status: Label
var _list: VBoxContainer
var _hint: Label

## 当前在看谁：自己或附近友军。只读目标没有可用的背包。
var _target: Node = null
var _view_self := true
## 当前选中的部位，同时也是测量点：点哪个部位，袖带/探头就落在哪里。
var _selected := "thorax"
## 当前可用的药（数字键按这个下标取）。
var _rows: Array[String] = []
var _row_nodes: Array[Control] = []
var _live_accum := 0.0
var _was_measuring := false
## 人偶静息心跳的相位（0..1），跟 player 的实际心率同步。
var _body_beat_phase := 0.0


func _ready() -> void:
	layer = 69
	process_mode = Node.PROCESS_MODE_ALWAYS
	visible = false
	_build()


func is_open() -> bool:
	return _is_open


func can_open() -> bool:
	var player := _player()
	return player != null and player.is_alive() \
		and not GameState.deploying and not GameState.cheat_mode \
		and not get_tree().paused


# ================================================================ 输入

func _input(event: InputEvent) -> void:
	# 房间终端打开时键盘归桌面系统：否则在搜索框里打 h 会同时把医疗界面顶出来。
	if GameState.terminal_open:
		return
	if not (event is InputEventKey):
		return
	var key_event := event as InputEventKey
	if not key_event.pressed or key_event.echo:
		return
	var code := key_event.physical_keycode
	if _is_open:
		if key_event.is_action_pressed("medical_menu") \
				or key_event.is_action_pressed("pause"):
			close()
			get_viewport().set_input_as_handled()
			return
		# 数字键直接对当前部位用药：1-9 对应右侧从上到下的可用药（只对自己）。
		if code >= KEY_1 and code <= KEY_9 and _view_self:
			var index := int(code - KEY_1)
			if index >= 0 and index < _rows.size():
				_use(_rows[index])
				get_viewport().set_input_as_handled()
		return
	if key_event.is_action_pressed("medical_menu") and can_open():
		# 身边三米二以内有活着的友军 → 打开对方的界面；没有 → 打开自己的。
		var friendly := _find_friendly()
		if friendly != null:
			open_target(friendly)
		else:
			open()
		get_viewport().set_input_as_handled()


func _process(delta: float) -> void:
	if not _is_open:
		return
	if _target == null or not _alive(_target):
		close()
		return
	# 打开背包、角色倒地或阵亡时自动收起，避免两层界面叠在一起。
	if _view_self:
		var player := _player()
		if player == null or not player.is_alive():
			close()
			return
	if InventoryUI != null and InventoryUI.visible:
		close()
		return
	# 人偶微动与心电波形要每帧跟生理状态走，不能等 5Hz 的整页刷新。
	_update_body_vitals(delta)
	_update_ecg_physio()
	_live_accum += delta
	if _live_accum < 0.2:
		return
	_live_accum = 0.0
	_refresh_vitals()
	_refresh_measure()
	var now_measuring := _view_self and _player() != null and _player().measuring()
	if _was_measuring and not now_measuring:
		# 量完了：读数、可用药和部位状态都可能变了，整页重刷。
		_refresh()
	_was_measuring = now_measuring


# ================================================================ 开关

## 打开自己的医疗界面。
func open() -> void:
	var player := _player()
	if player == null:
		return
	open_target(player)


## 打开某个目标的医疗界面；目标是别人时只读。
func open_target(target: Node) -> void:
	if target == null or not _alive(target):
		return
	# 和背包互斥：两层面板都吃鼠标，同时开会互相挡。
	if InventoryUI != null and InventoryUI.visible:
		InventoryUI.close()
	_target = target
	_view_self = target == _player()
	_is_open = true
	visible = true
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	_hint.text = ""
	_measure_note.text = ""
	var self_player := _player()
	_was_measuring = _view_self and self_player != null and self_player.measuring()
	_selected = _auto_select()
	_refresh()


func close() -> void:
	_is_open = false
	visible = false
	_target = null
	_view_self = true
	_rows.clear()
	_was_measuring = false
	var player := _player()
	if player != null and player.is_alive():
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	else:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE


func _player() -> Player:
	return get_tree().get_first_node_in_group("player") as Player


func _alive(node: Node) -> bool:
	if node == null or not is_instance_valid(node):
		return false
	if node.has_method("is_alive"):
		return bool(node.call("is_alive"))
	return true


## 附近最近的活着的友军（排除自己），超过 FRIENDLY_RANGE 不算。
func _find_friendly() -> Node:
	var self_player := _player()
	if self_player == null or not is_instance_valid(self_player):
		return null
	var best: Node = null
	var best_distance := FRIENDLY_RANGE
	for group_name: String in ["player", "friendly"]:
		for node: Node in get_tree().get_nodes_in_group(group_name):
			if node == self_player or not is_instance_valid(node):
				continue
			if not (node is Node3D):
				continue
			if not _alive(node):
				continue
			var reach := self_player.global_position.distance_to((node as Node3D).global_position)
			if reach <= best_distance:
				best_distance = reach
				best = node
	# 最近的就是自己（或根本没有别人）时返回 null：调用方退回自己的界面。
	return best


## 打开时默认落在最该处理的部位：出血点 → 骨折处 → 耐久最低的一段。
func _auto_select() -> String:
	if _target == null:
		return "thorax"
	var bleeding := _flag_prop("bleeding")
	var bleeding_zone := _string_prop("bleed_zone")
	if bleeding and bleeding_zone != "":
		return bleeding_zone
	var fractured := _flag_prop("fracture")
	var fractured_zone := _string_prop("fracture_zone")
	if fractured and fractured_zone != "":
		return fractured_zone
	var worst := "thorax"
	var worst_ratio := 2.0
	for zone: String in ZONES:
		var r := _zone_ratio(zone)
		if r >= 0.0 and r < worst_ratio:
			worst_ratio = r
			worst = zone
	return worst


# ================================================================ 构建

func _build() -> void:
	_root = Control.new()
	_root.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_STOP
	_root.theme = TacticalUIScript.get_theme()
	add_child(_root)

	var dim := ColorRect.new()
	dim.color = Color(0.02, 0.03, 0.04, 0.42)
	dim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	dim.mouse_filter = Control.MOUSE_FILTER_STOP
	_root.add_child(dim)

	var center := CenterContainer.new()
	center.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	center.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(center)

	var panel := PanelContainer.new()
	panel.custom_minimum_size = Vector2(PANEL_W, 0.0)
	panel.mouse_filter = Control.MOUSE_FILTER_STOP
	panel.add_theme_stylebox_override("panel",
		TacticalUIScript.make_box(TacticalUIScript.SURFACE,
			TacticalUIScript.BORDER, 0, 1, 18, 14))
	center.add_child(panel)

	var root_box := VBoxContainer.new()
	root_box.add_theme_constant_override("separation", 8)
	panel.add_child(root_box)

	# 标题：现在看的是谁。
	_title = Label.new()
	_title.text = "医疗"
	_title.add_theme_font_size_override("font_size", 16)
	_title.add_theme_color_override("font_color", TacticalUIScript.TEXT_PRIMARY)
	_title.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root_box.add_child(_title)

	# 生命体征：没量过就是「—」，量过才出数；测量入口在右侧医疗动作区。
	var vitals_row := HBoxContainer.new()
	vitals_row.add_theme_constant_override("separation", 10)
	root_box.add_child(vitals_row)
	_vitals = Label.new()
	_vitals.text = "血压 —/—　血氧 —"
	_vitals.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_vitals.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_vitals.add_theme_font_size_override("font_size", 15)
	_vitals.add_theme_color_override("font_color", TacticalUIScript.TEXT_PRIMARY)
	_vitals.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vitals_row.add_child(_vitals)

	_measure_note = Label.new()
	_measure_note.text = ""
	_measure_note.add_theme_font_size_override("font_size", 12)
	_measure_note.add_theme_color_override("font_color", TacticalUIScript.TEXT_DIM)
	_measure_note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_measure_note.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root_box.add_child(_measure_note)

	# 心电：左边波形，右边心率数字。只有自己（有 pulse_bpm）才显示。
	var ecg_row := HBoxContainer.new()
	ecg_row.add_theme_constant_override("separation", 12)
	root_box.add_child(ecg_row)
	_ecg = EcgTrace.new()
	ecg_row.add_child(_ecg)
	var bpm_box := VBoxContainer.new()
	bpm_box.add_theme_constant_override("separation", 0)
	bpm_box.alignment = BoxContainer.ALIGNMENT_CENTER
	ecg_row.add_child(bpm_box)
	_bpm_box = bpm_box
	_bpm = Label.new()
	_bpm.add_theme_font_size_override("font_size", 22)
	_bpm.add_theme_color_override("font_color", Color(0.36, 0.95, 0.62, 1.0))
	bpm_box.add_child(_bpm)
	var bpm_unit := Label.new()
	bpm_unit.text = "bpm"
	bpm_unit.add_theme_font_size_override("font_size", 11)
	bpm_unit.add_theme_color_override("font_color", TacticalUIScript.TEXT_DIM)
	bpm_box.add_child(bpm_unit)

	var sep := ColorRect.new()
	sep.color = TacticalUIScript.BORDER_SUBTLE
	sep.custom_minimum_size = Vector2(0, 1)
	sep.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root_box.add_child(sep)

	# 主体：左 = 人体，右 = 对这个部位能用的药。
	var cols := HBoxContainer.new()
	cols.add_theme_constant_override("separation", 16)
	root_box.add_child(cols)

	var left := VBoxContainer.new()
	left.custom_minimum_size = Vector2(PANEL_W - LIST_W - 60.0, 0.0)
	left.add_theme_constant_override("separation", 6)
	cols.add_child(left)
	_build_body(left)
	_zone_status = Label.new()
	_zone_status.add_theme_font_size_override("font_size", 13)
	_zone_status.add_theme_color_override("font_color", TacticalUIScript.TEXT_MUTED)
	_zone_status.mouse_filter = Control.MOUSE_FILTER_IGNORE
	left.add_child(_zone_status)

	var right := VBoxContainer.new()
	right.custom_minimum_size = Vector2(LIST_W, 0.0)
	right.add_theme_constant_override("separation", 6)
	cols.add_child(right)
	_zone_title = Label.new()
	_zone_title.add_theme_font_size_override("font_size", 13)
	_zone_title.add_theme_color_override("font_color", TacticalUIScript.TEXT_MUTED)
	right.add_child(_zone_title)
	var scroll := ScrollContainer.new()
	scroll.custom_minimum_size = Vector2(LIST_W, 300.0)
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	right.add_child(scroll)
	_list = VBoxContainer.new()
	_list.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_list.add_theme_constant_override("separation", 6)
	scroll.add_child(_list)

	# 失败提示（例如药品正好用完）。正常打开时是空的。
	_hint = Label.new()
	_hint.text = ""
	_hint.add_theme_font_size_override("font_size", 13)
	_hint.add_theme_color_override("font_color", TacticalUIScript.DANGER)
	_hint.mouse_filter = Control.MOUSE_FILTER_IGNORE
	root_box.add_child(_hint)


func _build_body(parent: Control) -> void:
	var holder := CenterContainer.new()
	holder.custom_minimum_size = Vector2(BODY_W, BODY_H)
	holder.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	holder.mouse_filter = Control.MOUSE_FILTER_IGNORE
	parent.add_child(holder)
	_body = MedicalBodyScript.new() as Control
	_body.custom_minimum_size = Vector2(BODY_W, BODY_H)
	holder.add_child(_body)
	_body.connect("zone_picked", _on_zone_picked)


func _on_zone_picked(zone: String) -> void:
	_selected = zone
	# 点哪个部位，袖带/探头就放在哪个部位：选择本身即测量点，不再有额外一步。
	_hint.text = ""
	_refresh()


# ================================================================ 刷新

func _refresh() -> void:
	if _target == null:
		return
	_refresh_title()
	_refresh_vitals()
	_refresh_measure()
	_refresh_ecg()
	_refresh_body()
	_refresh_items()


func _refresh_title() -> void:
	if _view_self:
		_title.text = "医疗 · 自己"
		return
	_title.text = "医疗 · %s" % _target_name()


func _target_name() -> String:
	if _target == null:
		return ""
	var named := _string_prop("display_name")
	if named.strip_edges() == "":
		# RemotePlayer 把名字放在私有字段里，没有公开的 display_name。
		named = _string_prop("_display_name")
	if named.strip_edges() == "":
		named = String(_target.name)
	return named


func _refresh_vitals() -> void:
	if _target == null:
		return
	var available := _target.has_method("vitals_available") \
		and bool(_target.call("vitals_available"))
	if not available:
		_vitals.text = "血压 —/—　血氧 —"
		_vitals.modulate = Color(1.0, 1.0, 1.0, 1.0)
		return
	var reading := {}
	if _target.has_method("vitals_reading"):
		var raw = _target.call("vitals_reading")
		if raw is Dictionary:
			reading = raw
	var sys := int(reading.get("sys", 0))
	var dia := int(reading.get("dia", 0))
	var spo2 := int(reading.get("spo2", 0))
	var exact := bool(reading.get("exact", true))
	var stale := bool(reading.get("stale", false))
	if _target.has_method("vitals_stale") and bool(_target.call("vitals_stale")):
		stale = true
	if exact:
		_vitals.text = "血压 %d/%d　血氧 %d" % [sys, dia, spo2]
	else:
		_vitals.text = "血压 约 %d/%d ±%d/%d　血氧 约 %d ±%d" % [
			sys, dia, CUFF_SYS_ERR, CUFF_DIA_ERR, spo2, CUFF_SPO2_ERR]
	if stale:
		_vitals.text = "%s　读数过期" % _vitals.text
		_vitals.modulate = Color(1.0, 1.0, 1.0, 0.55)
	else:
		_vitals.modulate = Color(1.0, 1.0, 1.0, 1.0)


func _refresh_measure() -> void:
	# 只读目标不提供测量，也不显示测量提示。
	if not (_view_self and _target != null and _target.has_method("can_measure")):
		_measure_note.text = ""
		return
	var player := _player()
	if player == null:
		_measure_note.text = ""
		return
	if player.measuring():
		var arm: String = player.measure_arm()
		var percent: int = int(round(player.measure_progress() * 100.0))
		_measure_note.text = "正在测量 · %s %d%%" % [
			String(ZONE_NAMES.get(arm, arm)), percent]
		return
	# 当前测量点（= 人体图上点中的部位）不能测时，写清原因。
	var reason: String = player.can_measure(_selected)
	if reason == "":
		_measure_note.text = ""
		return
	# 还有别的部位能测：只说明当前部位为什么不行，玩家换一处点就行。
	for zone: String in ZONES:
		if zone != _selected and player.can_measure(zone) == "":
			_measure_note.text = "%s：%s" % [
				String(ZONE_NAMES.get(_selected, _selected)), reason]
			return
	# 七处都不能测：这是没有可测部位的说明，不是某一处的原因。
	_measure_note.text = "没有可测的部位"


## 医疗动作区的第一行：测量脉搏。测量点就是人体图上点中的部位。
func _make_measure_row(player: Player) -> Control:
	var button := Button.new()
	button.custom_minimum_size = Vector2(LIST_W, ITEM_H)
	button.alignment = HORIZONTAL_ALIGNMENT_LEFT
	button.add_theme_font_size_override("font_size", 13)
	button.mouse_filter = Control.MOUSE_FILTER_STOP
	if player.measuring():
		# 进行中跟真实测量点走，而不是跟后来改选的部位。
		var arm: String = player.measure_arm()
		var percent: int = int(round(player.measure_progress() * 100.0))
		button.disabled = true
		button.text = "测量脉搏 · %s %d%%" % [String(ZONE_NAMES.get(arm, arm)), percent]
		button.modulate = Color(1, 1, 1, 0.55)
		return button
	var part: String = String(ZONE_NAMES.get(_selected, _selected))
	var reason: String = player.can_measure(_selected)
	if reason != "":
		button.disabled = true
		button.text = "测量脉搏 · %s" % reason
		button.modulate = Color(1, 1, 1, 0.55)
		return button
	var cuffed: String = "监护仪读数" if player.device_owned() else "袖带估算"
	button.text = "测量脉搏 · %s（%s）" % [part, cuffed]
	TacticalUIScript.style_choice_button(button, false)
	button.pressed.connect(_on_measure_action)
	return button


func _on_measure_action() -> void:
	if not _view_self:
		return
	var player := _player()
	if player == null:
		return
	if not player.start_measure(_selected):
		var reason: String = player.can_measure(_selected)
		_measure_note.text = "不能测：%s" % reason if reason != "" else ""
		_refresh_measure()
		return
	_measure_note.text = ""
	_refresh()


func _refresh_ecg() -> void:
	# 远端玩家没有脉搏数据，整块心电收起，不留一条假波形。
	var has_pulse := _target != null and _target.has_method("pulse_bpm")
	_ecg.visible = has_pulse
	_bpm_box.visible = has_pulse
	if not has_pulse:
		return
	var bpm := float(_target.call("pulse_bpm"))
	_ecg.bpm = bpm
	# 血容量见底就是濒死：波形抹平，只留一条线。
	var ratio := 1.0
	if _target.has_method("blood_ratio"):
		ratio = float(_target.call("blood_ratio"))
	_ecg.flatline = ratio <= 0.04
	var hot := bpm >= 130.0
	var tint := Color(0.98, 0.42, 0.36, 1.0) if hot else Color(0.36, 0.95, 0.62, 1.0)
	_ecg.trace_color = tint
	_ecg.queue_redraw()
	_bpm.text = "%d" % int(round(bpm))
	_bpm.add_theme_color_override("font_color", tint)


## 心电波形每帧跟着生理状态走：有 physio_state() 就整块用，没有就退回只有心率。
func _update_ecg_physio() -> void:
	if _ecg == null or _target == null:
		return
	if _target.has_method("physio_state"):
		var raw: Variant = _target.call("physio_state")
		if raw is Dictionary:
			var state: Dictionary = raw
			_ecg.bpm = clampf(float(state.get("bpm", _ecg.bpm)), 10.0, 240.0)
			_ecg.set_physio(state)
			return
	# 兜底：远端玩家只有 pulse_bpm，按健康人的形态画，只跟心率。
	if _target.has_method("pulse_bpm"):
		_ecg.bpm = clampf(float(_target.call("pulse_bpm")), 10.0, 240.0)
	_ecg.set_physio({})


## 人偶微动：心跳冲击与呼吸强度都归一化到 0..1，body 自己按时间做缩放/位移。
func _update_body_vitals(delta: float) -> void:
	if _body == null or not _view_self:
		return
	var player := _player()
	if player == null:
		return
	# body 由另一个代理补 set_vitals()，没落地时整段跳过，不能报错。
	if not _body.has_method("set_vitals"):
		return
	var bpm: float = 62.0
	if player.has_method("pulse_bpm"):
		bpm = clampf(float(player.call("pulse_bpm")), 40.0, 180.0)
	_body_beat_phase = fmod(_body_beat_phase + delta * bpm / 60.0, 1.0)
	# 静息心跳：收缩期短、舒张期长，0.35 的幅度只让胸口轻轻一跳。
	var pulse: float = 0.35 * pow(maxf(0.0, sin(_body_beat_phase * TAU)), 3.0)
	if player.has_method("heartbeat_pulse"):
		# 出血时 player 自己有心跳相位，取更明显的那个（0 表示没在出血）。
		pulse = maxf(pulse, clampf(float(player.call("heartbeat_pulse")), 0.0, 1.0))
	var breath: float = 0.25
	if player.has_method("physio_state"):
		var raw: Variant = player.call("physio_state")
		if raw is Dictionary:
			# 再平静也留 0.25 的底噪，否则没伤没累的人偶完全不呼吸。
			breath = maxf(0.25, clampf(float(raw.get("breath", 0.0)), 0.0, 1.0))
	elif player.has_method("stamina_ratio"):
		# 没有生理快照时按剩余体力估：体力越少喘得越重。
		breath = 0.25 + 0.75 * clampf(1.0 - float(player.call("stamina_ratio")), 0.0, 1.0)
	_body.call("set_vitals", pulse, breath)


func _refresh_body() -> void:
	if _body == null:
		return
	var ratios: Dictionary = {}
	for zone: String in ZONES:
		ratios[zone] = _zone_ratio(zone)
	var bleed_zone := ""
	if _flag_prop("bleeding"):
		bleed_zone = _string_prop("bleed_zone")
	var fracture_zone := ""
	if _flag_prop("fracture"):
		fracture_zone = _string_prop("fracture_zone")
	_body.call("set_state", ratios, bleed_zone, fracture_zone)
	_body.call("set_selected", _selected)
	_zone_status.text = _zone_status_text(_selected)


## 目标上的布尔字段（流血/骨折）；没有这个字段就当 false。
func _flag_prop(prop: String) -> bool:
	if _target == null:
		return false
	var raw = _target.get(prop)
	if raw == null:
		return false
	return bool(raw)


## 目标上的字符串字段；字段不存在或为 null 时返回空串。
func _string_prop(prop: String) -> String:
	if _target == null:
		return ""
	var raw = _target.get(prop)
	if raw == null:
		return ""
	return String(raw)


## 部位耐久；远端玩家没有逐部位数据时返回 -1（人体图会画成中性灰）。
func _zone_ratio(zone: String) -> float:
	if _target == null:
		return -1.0
	if not _target.has_method("part_ratio"):
		return -1.0
	return float(_target.call("part_ratio", zone))


func _zone_status_text(zone: String) -> String:
	var name := String(ZONE_NAMES.get(zone, zone))
	var ratio := _zone_ratio(zone)
	if ratio < 0.0:
		return "%s　—" % name
	var bits: Array[String] = []
	if _flag_prop("bleeding") and _string_prop("bleed_zone") == zone:
		bits.append("出血")
	if _flag_prop("fracture") and _string_prop("fracture_zone") == zone:
		bits.append("骨折")
	if ratio <= 0.0:
		bits.append("已废")
	var text := "%s　%d%%" % [name, int(round(ratio * 100.0))]
	if not bits.is_empty():
		text = "%s　%s" % [text, "·".join(bits)]
	return text


func _refresh_items() -> void:
	for node: Control in _row_nodes:
		_list.remove_child(node)
		node.queue_free()
	_row_nodes.clear()
	_rows.clear()
	if not _view_self:
		_zone_title.text = "对方背包"
		var empty := Label.new()
		empty.text = "不是你的背包"
		empty.add_theme_font_size_override("font_size", 13)
		empty.add_theme_color_override("font_color", TacticalUIScript.TEXT_DIM)
		_list.add_child(empty)
		_row_nodes.append(empty)
		return
	var player := _player()
	if player == null:
		return
	_zone_title.text = "对「%s」使用" % String(ZONE_NAMES.get(_selected, _selected))
	var measure_row := _make_measure_row(player)
	_list.add_child(measure_row)
	# 记进 _row_nodes，否则切到友军只读界面时这一行不会被清掉。
	_row_nodes.append(measure_row)
	for raw_id in GameState.MEDICAL_IDS:
		var id := String(raw_id)
		if id in EXCLUDED:
			continue
		var count := GameState.item_count(id)
		if count <= 0:
			continue
		var item := Items.consumable(id)
		if item.is_empty():
			continue
		var reason := player.medical_blocked_reason(id, _selected)
		var index := 0
		if reason == "":
			_rows.append(id)
			index = _rows.size()
		_row_nodes.append(_make_row(index, id, item, count, reason))


## 一行 = 药名 ×余量 + 作用，下面一行写副作用；不能用就把原因写在原位并置灰。
func _make_row(index: int, id: String, item: Dictionary, count: int,
		reason: String) -> Control:
	var row := VBoxContainer.new()
	row.add_theme_constant_override("separation", 0)
	row.size_flags_horizontal = Control.SIZE_EXPAND_FILL

	var head := Button.new()
	head.custom_minimum_size = Vector2(LIST_W, ITEM_H)
	head.alignment = HORIZONTAL_ALIGNMENT_LEFT
	head.add_theme_font_size_override("font_size", 13)
	head.mouse_filter = Control.MOUSE_FILTER_STOP
	var title := "%s%s ×%d" % [
		"" if index == 0 else "%d  " % index, String(item.get("name", id)), count]
	if reason == "":
		head.text = "%s    %s" % [title, _effect_text(id, item, _selected)]
		TacticalUIScript.style_choice_button(head, false)
		head.pressed.connect(_use.bind(id))
	else:
		head.text = "%s    %s" % [title, reason]
		head.disabled = true
		head.modulate = Color(1, 1, 1, 0.55)
	row.add_child(head)

	var side := String(item.get("side_text", ""))
	if side.strip_edges() != "":
		var side_label := Label.new()
		side_label.text = "副作用：%s" % side
		side_label.add_theme_font_size_override("font_size", 11)
		side_label.add_theme_color_override("font_color", Color(0.80, 0.40, 0.38, 1.0))
		side_label.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		side_label.mouse_filter = Control.MOUSE_FILTER_IGNORE
		row.add_child(side_label)
	_list.add_child(row)
	return row


## 一句效果：写这一支药点在这个部位上会改什么。
func _effect_text(id: String, item: Dictionary, zone: String) -> String:
	var bits: Array[String] = []
	var heal := float(item.get("heal", 0))
	if heal > 0.0:
		bits.append("+%dcc" % int(round(heal * 25.0)))
	var blood_gain := float(item.get("blood", 0))
	if blood_gain > 0.0:
		bits.append("+%dcc" % int(round(blood_gain)))
	if bool(item.get("stop_bleed", false)):
		match int(item.get("stop_tier", 1)):
			1:
				bits.append("压渗血")
			2:
				bits.append("止喷血")
			_:
				bits.append("连动脉一起止")
	if bool(item.get("fix_fracture", false)):
		bits.append("固定骨折")
	if bool(item.get("stop_pain", false)):
		bits.append("止痛")
	var block := float(item.get("pain_block", 0.0))
	if block > 0.0:
		bits.append("%d 秒无痛" % int(round(block)))
	if float(item.get("stamina", 0)) > 0.0:
		bits.append("+体力")
	if bool(item.get("adrenaline", false)):
		bits.append("15 秒提速")
	if bits.is_empty():
		return "%s 秒" % String.num(float(item.get("use_time", 0.0)), 1)
	return "，".join(bits)


func _use(id: String) -> void:
	var player := _player()
	if player == null or not _view_self:
		return
	if player.use_medical(id, _selected):
		# 关掉菜单才能看到 HUD 底部的读条；读条本身在 Player 里继续推进。
		close()
		return
	_hint.text = player.medical_blocked_reason(id, _selected)
	if _hint.text == "":
		_hint.text = "现在不能用 %s" % String(Items.consumable(id).get("name", id))

class_name TestMode
extends CanvasLayer

## 调试面板（Ctrl+Alt+F1）：靶场假人、无敌、无限弹药、秒杀、时间缩放、传送、AI 调试。
## 只在本地调试用，不影响正式玩法。

# EnemyAgent.State / Squad.Order 的显示名。
const STATE_LABELS := ["巡逻", "调查", "战斗", "搜索", "死亡"]
# 顺序必须与 Squad.Order 枚举一致，否则调试面板会把职责显示错。
const ORDER_LABELS := ["无", "压制", "包夹", "推进", "固守", "突入", "围房", "诱饵", "狙击待命"]
const TIME_SCALES := [0.25, 0.5, 1.0, 2.0]
const TIME_LABELS := ["0.25x", "0.5x", "1.0x", "2.0x"]
## 移动速度倍率循环档位。
const SPEED_MULTS := [1.0, 1.5, 2.0, 3.0]
const AI_REFRESH_MSEC := 500

var player: Player
var squad: Squad

# 秒杀开关。无敌/无限弹药沿用 GameState 的字段；秒杀只保存在面板里，
# 因为 game_state.gd 不在本次允许修改的文件范围内。
var test_one_shot := false

var _panel: PanelContainer
var _vitals: Label
var _hint: Label
var _switch_status: Label
var _status_panel: PanelContainer
var _status_label: Label
var _ai_panel: PanelContainer
var _ai_label: Label

var _invincible_check: CheckBox
var _ammo_check: CheckBox
var _stamina_check: CheckBox
var _invisible_check: CheckBox
var _speed_label: Label
var _one_shot_check: CheckBox
var _ai_check: CheckBox
var _time_label: Label
var _credits_label: Label

var _time_group: ButtonGroup
var _time_buttons: Dictionary = {}

var _ai_next_msec := 0
# 状态面板刷新节流：每帧拼字符串/刷新金额没有意义，10Hz 足够看清。
var _ui_next_msec := 0


func setup(player_ref: Player, squad_ref: Squad) -> void:
	player = player_ref
	squad = squad_ref
	process_mode = Node.PROCESS_MODE_ALWAYS
	layer = 40
	_build()
	visible = false
	GameState.cheat_mode = false
	# 场景重载时 Engine.time_scale 会保留，进场先复位到 1.0。
	_set_time_scale(1.0)
	GameState.set_meta("test_one_shot", test_one_shot)


func _input(event: InputEvent) -> void:
	if not (event is InputEventKey):
		return
	var key_event := event as InputEventKey
	if not key_event.pressed or key_event.echo:
		return
	# 不走 InputMap，直接按物理键位判断。面板开关要求 Ctrl+Alt+F1，
	# 避免单按 F1 误触（很多游戏把 F1 留给帮助界面）。
	var code := key_event.physical_keycode
	if code == 0:
		code = key_event.keycode
	if code == KEY_F1 and key_event.ctrl_pressed and key_event.alt_pressed:
		_toggle()
		get_viewport().set_input_as_handled()
		return
	if key_event.ctrl_pressed or key_event.alt_pressed:
		return
	match code:
		KEY_F3:
			_cycle_time_scale()
			get_viewport().set_input_as_handled()
		KEY_F4:
			_one_shot_check.button_pressed = not _one_shot_check.button_pressed
			get_viewport().set_input_as_handled()


func _toggle() -> void:
	# 背包打开时鼠标已经被背包接管，此时再打开调试面板会把鼠标模式搅乱。
	if not visible and InventoryUI.visible:
		return
	visible = not visible
	# HUD 的"剩余敌人"只在面板打开时显示：正式游玩不该看到刷怪总数。
	GameState.cheat_mode = visible
	if visible:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		_update_status()
		_update_vitals()
		_update_switch_status()
		_ui_next_msec = 0
	else:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED


func _build() -> void:
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)

	_build_main_panel(root)
	_build_status_panel(root)
	_build_ai_panel(root)
	_update_switch_status()


func _build_main_panel(root: Control) -> void:
	_panel = PanelContainer.new()
	_panel.position = Vector2(16, 16)
	_panel.add_theme_stylebox_override("panel", _panel_style())
	root.add_child(_panel)

	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 14)
	margin.add_theme_constant_override("margin_right", 14)
	margin.add_theme_constant_override("margin_top", 12)
	margin.add_theme_constant_override("margin_bottom", 12)
	_panel.add_child(margin)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 6)
	margin.add_child(vbox)

	var title := Label.new()
	title.text = "调试面板  Ctrl+Alt+F1"
	title.add_theme_font_size_override("font_size", 18)
	vbox.add_child(title)

	_switch_status = Label.new()
	_switch_status.add_theme_font_size_override("font_size", 12)
	_switch_status.add_theme_color_override("font_color", Color(0.6, 0.75, 0.62))
	vbox.add_child(_switch_status)

	_build_player_section(vbox)
	_build_money_section(vbox)
	_build_enemy_section(vbox)
	_build_scene_section(vbox)
	_build_debug_section(vbox)

	_hint = Label.new()
	_hint.text = "F3 时间缩放 ｜ F4 秒杀 ｜ Ctrl+Alt+F1 关闭"
	_hint.add_theme_font_size_override("font_size", 12)
	_hint.add_theme_color_override("font_color", Color(0.62, 0.66, 0.6))
	vbox.add_child(_hint)
	vbox.add_child(_button("关闭面板（Ctrl+Alt+F1）", _toggle))


func _panel_style() -> StyleBoxFlat:
	var style := StyleBoxFlat.new()
	style.bg_color = Color(0.04, 0.055, 0.07, 0.86)
	style.border_color = Color(0.32, 0.4, 0.34, 0.55)
	style.set_border_width_all(1)
	style.set_corner_radius_all(6)
	return style


func _section(parent: VBoxContainer, title: String) -> GridContainer:
	var header := Label.new()
	header.text = "— %s —" % title
	header.add_theme_font_size_override("font_size", 13)
	header.add_theme_color_override("font_color", Color(0.55, 0.7, 0.58))
	parent.add_child(header)

	var grid := GridContainer.new()
	grid.columns = 2
	grid.add_theme_constant_override("h_separation", 6)
	grid.add_theme_constant_override("v_separation", 6)
	parent.add_child(grid)
	return grid


func _build_player_section(parent: VBoxContainer) -> void:
	var grid := _section(parent, "玩家")
	_invincible_check = _check("无敌", GameState.test_invincible)
	_invincible_check.toggled.connect(_on_invincible)
	grid.add_child(_invincible_check)

	_ammo_check = _check("无限弹药", GameState.test_infinite_ammo)
	_ammo_check.toggled.connect(_on_infinite_ammo)
	grid.add_child(_ammo_check)

	_stamina_check = _check("无限体力", GameState.test_infinite_stamina)
	_stamina_check.toggled.connect(_on_infinite_stamina)
	grid.add_child(_stamina_check)

	_invisible_check = _check("隐身（AI 看不见）", GameState.test_invisible)
	_invisible_check.toggled.connect(_on_invisible)
	grid.add_child(_invisible_check)

	_speed_label = Label.new()
	_speed_label.add_theme_font_size_override("font_size", 14)
	_speed_label.add_theme_color_override("font_color", Color(0.82, 0.86, 0.78))
	grid.add_child(_speed_label)
	grid.add_child(_button("切换移动速度", _cycle_speed))
	_refresh_speed_label()

	grid.add_child(_button("重置玩家", _reset_player))
	grid.add_child(_button("传送到出生点", _teleport_spawn))
	grid.add_child(_button("传送到敌人 10m", _teleport_near_enemy))
	grid.add_child(_button("传送到建筑中心", _teleport_building))


## 经济作弊：加钱/清零，方便测试部署费、设备和配装。
func _build_money_section(parent: VBoxContainer) -> void:
	var grid := _section(parent, "经济")
	_credits_label = Label.new()
	_credits_label.text = "资金 $%d" % GameState.credits
	_credits_label.add_theme_font_size_override("font_size", 14)
	_credits_label.add_theme_color_override("font_color", Color(0.92, 0.82, 0.45))
	grid.add_child(_credits_label)
	grid.add_child(_button("资金 +10000", _on_money_add.bind(10000)))
	grid.add_child(_button("资金 +1000", _on_money_add.bind(1000)))
	grid.add_child(_button("资金清零", _on_money_set.bind(0)))
	grid.add_child(_button("资金设 20000", _on_money_set.bind(20000)))
	grid.add_child(_button("解锁全部物品", _on_unlock_everything))


## 一键解锁：升级树全点亮 + 武器/医疗/投掷物全买断 + 设备与标记弹全拥有。
## 用来跳过刷等级验证后期配装，不影响存档之外的任何平衡数值。
func _on_unlock_everything() -> void:
	GameState.debug_unlock_everything()
	_refresh_money()


func _on_money_add(amount: int) -> void:
	# 直接改 credits：走 earn() 会被 economy_enabled 拦住，作弊就该无条件生效。
	GameState.credits = maxi(0, GameState.credits + amount)
	_refresh_money()


func _on_money_set(amount: int) -> void:
	GameState.credits = maxi(0, amount)
	_refresh_money()


func _refresh_money() -> void:
	if _credits_label != null:
		_credits_label.text = "资金 $%d" % GameState.credits


func _build_enemy_section(parent: VBoxContainer) -> void:
	var grid := _section(parent, "敌人")
	_one_shot_check = _check("秒杀 ×100", test_one_shot)
	_one_shot_check.toggled.connect(_on_one_shot)
	grid.add_child(_one_shot_check)

	grid.add_child(_button("生成 5 个靶子", _spawn_dummies))
	grid.add_child(_button("生成一波敌人", _spawn_wave))
	grid.add_child(_button("清空敌人", _clear_enemies))


func _build_scene_section(parent: VBoxContainer) -> void:
	var grid := _section(parent, "场景")
	grid.add_child(_button("播放脚步", _play_step))
	grid.add_child(_button("清空弹孔", _clear_bullet_holes))

	_time_group = ButtonGroup.new()
	_time_group.allow_unpress = false
	for i in TIME_SCALES.size():
		var scale_value: float = TIME_SCALES[i]
		var button := _button(String(TIME_LABELS[i]))
		button.toggle_mode = true
		button.button_group = _time_group
		button.pressed.connect(_set_time_scale.bind(scale_value))
		_time_buttons[scale_value] = button
		grid.add_child(button)


func _build_debug_section(parent: VBoxContainer) -> void:
	var grid := _section(parent, "调试信息")
	_ai_check = _check("显示 AI 调试", false)
	_ai_check.toggled.connect(_on_ai_debug)
	grid.add_child(_ai_check)

	_time_label = Label.new()
	_time_label.text = "时间 1.00x"
	_time_label.add_theme_font_size_override("font_size", 14)
	_time_label.add_theme_color_override("font_color", Color(0.75, 0.8, 0.72))
	grid.add_child(_time_label)

	_vitals = Label.new()
	_vitals.text = "体力 100/100 ｜ 疼痛 0\n失血 否 ｜ 骨折 否 ｜ 血量 100"
	_vitals.add_theme_font_size_override("font_size", 13)
	_vitals.add_theme_color_override("font_color", Color(0.78, 0.84, 0.76))
	parent.add_child(_vitals)


func _build_status_panel(root: Control) -> void:
	_status_panel = PanelContainer.new()
	_status_panel.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	_status_panel.offset_left = -300
	_status_panel.offset_right = -16
	_status_panel.offset_top = 56
	_status_panel.offset_bottom = 166
	_status_panel.add_theme_stylebox_override("panel", _panel_style())
	root.add_child(_status_panel)

	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 10)
	margin.add_theme_constant_override("margin_right", 10)
	margin.add_theme_constant_override("margin_top", 8)
	margin.add_theme_constant_override("margin_bottom", 8)
	_status_panel.add_child(margin)

	_status_label = Label.new()
	_status_label.text = "状态"
	_status_label.add_theme_font_size_override("font_size", 13)
	_status_label.add_theme_color_override("font_color", Color(0.8, 0.88, 0.78))
	margin.add_child(_status_label)


func _build_ai_panel(root: Control) -> void:
	_ai_panel = PanelContainer.new()
	_ai_panel.set_anchors_preset(Control.PRESET_TOP_RIGHT)
	_ai_panel.offset_left = -470
	_ai_panel.offset_right = -16
	_ai_panel.offset_top = 178
	_ai_panel.offset_bottom = 438
	_ai_panel.add_theme_stylebox_override("panel", _panel_style())
	_ai_panel.visible = false
	root.add_child(_ai_panel)

	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 10)
	margin.add_theme_constant_override("margin_right", 10)
	margin.add_theme_constant_override("margin_top", 8)
	margin.add_theme_constant_override("margin_bottom", 8)
	_ai_panel.add_child(margin)

	_ai_label = Label.new()
	_ai_label.text = "AI 调试"
	_ai_label.add_theme_font_size_override("font_size", 12)
	_ai_label.add_theme_color_override("font_color", Color(0.82, 0.86, 0.78))
	margin.add_child(_ai_label)


func _button(text: String, callback: Callable = Callable()) -> Button:
	var button := Button.new()
	button.text = text
	button.custom_minimum_size = Vector2(170, 30)
	button.add_theme_font_size_override("font_size", 14)
	if callback.is_valid():
		button.pressed.connect(callback)
	return button


func _check(text: String, pressed: bool) -> CheckBox:
	var check := CheckBox.new()
	check.text = text
	check.button_pressed = pressed
	check.custom_minimum_size = Vector2(170, 30)
	check.add_theme_font_size_override("font_size", 14)
	return check


func _on_invincible(pressed: bool) -> void:
	GameState.test_invincible = pressed
	_update_switch_status()


func _on_infinite_ammo(pressed: bool) -> void:
	GameState.test_infinite_ammo = pressed
	_update_switch_status()


func _on_infinite_stamina(pressed: bool) -> void:
	GameState.test_infinite_stamina = pressed
	_update_switch_status()


func _on_invisible(pressed: bool) -> void:
	GameState.test_invisible = pressed
	_update_switch_status()


## 1.0 → 1.5 → 2.0 → 3.0 → 1.0 循环；正式游戏倍率恒为 1.0。
func _cycle_speed() -> void:
	var index := SPEED_MULTS.find(GameState.test_speed_mult)
	if index < 0:
		index = 0
	GameState.test_speed_mult = SPEED_MULTS[(index + 1) % SPEED_MULTS.size()]
	_refresh_speed_label()
	_update_switch_status()


func _refresh_speed_label() -> void:
	if _speed_label != null:
		_speed_label.text = "移动速度 %.1fx" % GameState.test_speed_mult


func _on_one_shot(pressed: bool) -> void:
	test_one_shot = pressed
	# game_state.gd 禁改，用元数据留一份记录，方便以后别的调试脚本读取。
	GameState.set_meta("test_one_shot", pressed)
	if pressed:
		_maintain_one_shot()
	else:
		_restore_damage()
	_update_switch_status()


func _on_ai_debug(pressed: bool) -> void:
	if _ai_panel != null:
		_ai_panel.visible = pressed
	if pressed:
		_ai_next_msec = 0
		_update_ai_debug()
	_update_switch_status()


func _spawn_dummies() -> void:
	if player == null:
		return
	var parent := player.get_parent()
	for i in range(5):
		var dummy := TargetDummy.new()
		parent.add_child(dummy)
		dummy.global_position = player.global_position + Vector3(-6.0 + i * 3.0, 0.0, -8.0)
	_hint.text = "已生成 5 个靶子"


func _spawn_wave() -> void:
	if squad == null:
		return
	if squad.enemies.is_empty():
		# 首帧还没 activate 过时直接激活，避免 respawn + activate 生成两波。
		squad.activate()
	else:
		squad.respawn()
	_hint.text = "已按派系 %s 重新生成敌人" % GameState.faction_id


func _clear_enemies() -> void:
	if squad == null:
		return
	for raw_enemy in squad.enemies:
		var enemy: EnemyAgent = raw_enemy
		if enemy != null and is_instance_valid(enemy) and not enemy.is_dead():
			enemy.take_damage(99999.0)
	_hint.text = "已清空敌人"


func _play_step() -> void:
	# 直接验证脚步音效链路：有声音说明播放正常，没声音就是素材或总线问题。
	Sfx.play("step", -5.0)
	_hint.text = "已播放脚步音效"


func _reset_player() -> void:
	if player == null:
		return
	player.blood = player.MAX_BLOOD
	player.call("_reset_parts")
	player.damage_serial = 0
	player.stamina = player.max_stamina
	player.pain = 0.0
	player.bleeding = false
	player.fracture = false
	player.limb_arm = Player.LIMB_MAX
	player.limb_leg = Player.LIMB_MAX
	player.splint_debuff = 0.0
	player.global_position = _spawn_position()
	player.velocity = Vector3.ZERO
	_hint.text = "玩家已重置"


# ================================================================ 传送

func _teleport_spawn() -> void:
	_teleport_to(_spawn_position(), "已传送到出生点")


func _teleport_near_enemy() -> void:
	if player == null or squad == null:
		return
	var nearest: EnemyAgent = null
	var best := 1.0e20
	for raw_enemy in squad.enemies:
		var enemy: EnemyAgent = raw_enemy
		if enemy == null or not is_instance_valid(enemy) or enemy.is_dead():
			continue
		var distance := player.global_position.distance_to(enemy.global_position)
		if distance < best:
			best = distance
			nearest = enemy
	if nearest == null:
		_hint.text = "没有存活的敌人"
		return
	var dir := player.global_position - nearest.global_position
	dir.y = 0.0
	if dir.length() < 0.01:
		dir = Vector3(0, 0, 1)
	dir = dir.normalized()
	var target := nearest.global_position + dir * 10.0
	target.y = 0.1
	_teleport_to(target, "已传送到 %s 附近 10 米" % str(nearest.name))


func _teleport_building() -> void:
	if player == null or squad == null or squad.level == null:
		return
	var level: LevelBuilder = squad.level
	if level.buildings.is_empty():
		return
	# 地图是随机的，建筑列表只能从关卡现取，不能再在调试面板里镜像坐标。
	var best := 1.0e20
	var pick: Dictionary = level.buildings[0]
	for b in level.buildings:
		var center: Vector3 = b["center"]
		var distance := player.global_position.distance_to(center)
		if distance < best:
			best = distance
			pick = b
	var size: Vector2 = pick["size"]
	var pickup: Vector3 = pick["center"]
	# 正中心可能压着室内隔墙、掩体块或楼梯洞，往左后方偏一点落到空地上。
	var target := Vector3(pickup.x - size.x * 0.15, 0.1, pickup.z + size.y * 0.2)
	_teleport_to(target, "已传送到最近的建筑内部")


func _teleport_to(pos: Vector3, note: String) -> void:
	if player == null:
		return
	player.global_position = pos
	player.velocity = Vector3.ZERO
	_hint.text = note


func _spawn_position() -> Vector3:
	var level_ref := _level()
	if level_ref != null:
		return level_ref.player_spawn
	return Vector3(0, 0.1, 34)


func _level() -> LevelBuilder:
	if squad == null:
		return null
	var level_ref: LevelBuilder = squad.level
	if level_ref == null or not is_instance_valid(level_ref):
		return null
	return level_ref


# ================================================================ 场景

func _clear_bullet_holes() -> void:
	# HitFx 没有公开的清理入口，这里直接回收它的 Decal 池并复位游标。
	for decal in HitFx._holes:
		if is_instance_valid(decal):
			decal.queue_free()
	HitFx._holes.clear()
	HitFx._cursor = 0
	_hint.text = "已清空弹孔"


# ================================================================ 开关与状态

func _update_switch_status() -> void:
	if _switch_status == null:
		return
	var ai_on := _ai_check != null and _ai_check.button_pressed
	_switch_status.text = "无敌%s 弹药%s 体力%s 速度%.1fx 隐身%s 秒杀%s AI%s 时间%.2fx" % [
		_on_off(GameState.test_invincible),
		_on_off(GameState.test_infinite_ammo),
		_on_off(GameState.test_infinite_stamina),
		GameState.test_speed_mult,
		_on_off(GameState.test_invisible),
		_on_off(test_one_shot),
		_on_off(ai_on),
		Engine.time_scale,
	]
	if _time_label != null:
		_time_label.text = "时间 %.2fx" % Engine.time_scale


func _on_off(value: bool) -> String:
	return "开" if value else "关"


func _sync_time_buttons() -> void:
	for raw_scale in _time_buttons:
		if is_equal_approx(Engine.time_scale, float(raw_scale)):
			var button: Button = _time_buttons[raw_scale]
			button.button_pressed = true


func _set_time_scale(value: float) -> void:
	Engine.time_scale = value
	_sync_time_buttons()
	_update_switch_status()


func _cycle_time_scale() -> void:
	var next := float(TIME_SCALES[0])
	for i in TIME_SCALES.size():
		if is_equal_approx(Engine.time_scale, float(TIME_SCALES[i])):
			next = float(TIME_SCALES[(i + 1) % TIME_SCALES.size()])
			break
	_set_time_scale(next)


func _update_status() -> void:
	# 资金每帧刷新：击杀、部署、作弊改钱都会反映到面板上。
	_refresh_money()
	if _status_label == null or player == null:
		return
	var enemy_count := squad.alive_count() if squad != null else 0
	var dummy_count := get_tree().get_nodes_in_group("target_dummies").size()
	var pos := player.global_position
	var weapon_line := "无武器"
	if player.weapon != null and player.weapon.def != null:
		var weapon := player.weapon
		weapon_line = "%s ｜ 当前弹夹 %d/%d ｜ 备用 %d 弹夹" % [
			weapon.def.display_name,
			weapon.ammo,
			weapon._mag_capacity(),
			weapon.spare_magazines(),
		]
	_status_label.text = "FPS %d ｜ 敌人 %d ｜ 靶子 %d\n坐标 %.1f, %.1f, %.1f\n%s" % [
		int(Engine.get_frames_per_second()),
		enemy_count,
		dummy_count,
		pos.x,
		pos.y,
		pos.z,
		weapon_line,
	]


func _update_vitals() -> void:
	if _vitals == null or player == null:
		return
	# 肢体血不上面 HUD，只在这个调试面板里给数字；夹板恢复期也跟着显示。
	var limb_line := "手 %.0f/%.0f ｜ 腿 %.0f/%.0f" % [
		player.limb_arm,
		Player.LIMB_MAX,
		player.limb_leg,
		Player.LIMB_MAX,
	]
	if player.splint_debuff > 0.0:
		limb_line += " ｜ 夹板恢复 %.1fs" % player.splint_debuff
	_vitals.text = "体力 %.0f/%.0f ｜ 疼痛 %.0f\n失血 %s ｜ 骨折 %s ｜ 血容量 %.0f cc\n%s" % [
		player.stamina,
		player.max_stamina,
		player.pain,
		"是" if player.bleeding else "否",
		"是" if player.fracture else "否",
		player.blood,
		limb_line,
	]


func _update_ai_debug() -> void:
	if _ai_label == null or squad == null:
		return
	var lines: Array[String] = []
	var alive := 0
	var total := 0
	for raw_enemy in squad.enemies:
		var enemy: EnemyAgent = raw_enemy
		if enemy == null or not is_instance_valid(enemy):
			continue
		total += 1
		if not enemy.is_dead():
			alive += 1
		var state_name := _label_at(STATE_LABELS, enemy.state)
		var order_name := _label_at(ORDER_LABELS, squad.get_order_for(enemy))
		var cover := "有" if enemy.has_cover else "无"
		var hp := "%d/%d" % [int(round(enemy.health)), int(round(enemy.max_health))]
		# 敌人肢体血也只在调试面板可见；玩家只能从它走路的快慢和打枪的准头看出来。
		var limbs := "手%d 腿%d" % [int(round(enemy.limb_arm)), int(round(enemy.limb_leg))]
		lines.append("%s  %s · %s · 掩体%s · %s · %s" % [
			str(enemy.name), state_name, order_name, cover, hp, limbs])
	if lines.is_empty():
		lines.append("（没有敌人）")
	var text := "AI 调试 ｜ 存活 %d/%d" % [alive, total]
	for line in lines:
		text += "\n" + line
	_ai_label.text = text


func _label_at(labels: Array, index: int) -> String:
	if index < 0 or index >= labels.size():
		return "?"
	return String(labels[index])


# ================================================================ 秒杀伤害倍率

## 面板里的秒杀不经过 GameState（禁改），而是把运行时武器数据的 damage_scale 放大 100 倍。
## 实战伤害 = 口径基础伤害 × 弹药倍率 × 配件倍率 × damage_scale，改这里才能生效；
## def.damage 只是部署台的展示值，不参与实战计算。
## 基准值始终取自 WeaponController._base_defs（出厂定义），所以换镜重建、
## 重复调用都是幂等的，不会出现 ×100 之后再 ×100 的情况。
func _maintain_one_shot() -> void:
	if not test_one_shot or player == null:
		return
	var weapon := player.weapon
	if weapon == null or not is_instance_valid(weapon):
		return
	var base_defs: Array[WeaponDef] = weapon._base_defs
	for i in weapon.defs.size():
		if i >= base_defs.size():
			break
		var runtime_def: WeaponDef = weapon.defs[i]
		if runtime_def == null or base_defs[i] == null:
			continue
		runtime_def.damage_scale = base_defs[i].damage_scale * 100.0


func _restore_damage() -> void:
	if player == null or not is_instance_valid(player):
		return
	var weapon := player.weapon
	if weapon == null or not is_instance_valid(weapon):
		return
	var base_defs: Array[WeaponDef] = weapon._base_defs
	for i in weapon.defs.size():
		if i >= base_defs.size():
			break
		var runtime_def: WeaponDef = weapon.defs[i]
		if runtime_def == null or base_defs[i] == null:
			continue
		runtime_def.damage_scale = base_defs[i].damage_scale


# ================================================================ 帧更新

func _process(_delta: float) -> void:
	var now := Time.get_ticks_msec()
	# 失血是直接扣 health 的另一条路径，不走 take_damage，无敌挡不住；
	# 这里补上，保证开着无敌时不会因为失血掉血或死亡。
	if GameState.test_invincible and player != null and player.is_alive() and player.bleeding:
		player.bleeding = false
	_maintain_one_shot()
	if not visible:
		return
	# 10Hz 刷新足够读数；每帧重建字符串只会白白增加 CPU。
	if now < _ui_next_msec:
		return
	_ui_next_msec = now + 100
	_update_status()
	_update_vitals()
	if _ai_check != null and _ai_check.button_pressed and now >= _ai_next_msec:
		_ai_next_msec = now + AI_REFRESH_MSEC
		_update_ai_debug()


func _exit_tree() -> void:
	# 面板被移除时把武器伤害和游戏速度还原，避免调试状态泄漏到正式流程。
	_restore_damage()
	Engine.time_scale = 1.0
	if is_instance_valid(GameState):
		GameState.set_meta("test_one_shot", false)

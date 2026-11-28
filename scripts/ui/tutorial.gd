extends CanvasLayer

## 教程完成/跳过后通知 Main 回主菜单；教程局本身不生成敌人。
signal finished(skipped: bool)

## 首次部署后的新手教程：只观察玩家是否真的做了动作，不暂停、不抢鼠标。
##
## 玩家在教程开始前就做过某个动作（比如提前换过弹）也算完成，避免卡任务；
## 跳过键用 F2，不占用 Esc（暂停/关背包）和 F1（调试面板）。

const SETTINGS_PATH := "user://settings.cfg"
const MOVE_DISTANCE := 3.0
const SKIP_KEY := KEY_F2

const STEPS := [
	{"key": "move", "title": "移动", "text": "用 %s 走动 3 米"},
	{"key": "fire", "title": "射击", "text": "按 %s 开一枪"},
	{"key": "aim", "title": "开镜", "text": "按住 %s 举镜瞄准"},
	{"key": "reload", "title": "换弹", "text": "按 %s 换一个弹匣"},
	{"key": "throw", "title": "投掷", "text": "按 %s 投出手雷"},
	{"key": "inventory", "title": "背包",
		"text": "按 %s 打开背包：把散装弹药拖到弹夹上装填；受伤用绷带/止血粉，失血用血袋，HP 之外还有隐藏血容量（屏幕发灰）"},
	{"key": "info", "title": "倒地与救治",
		"text": "血量低于 90 或血容量流失 70% 之后，每次受伤都有 35% 概率倒地。倒地后只有 30 秒：队友走过来按住 F 三秒能拉起你；PVP 与死亡竞赛还能自己用心电击器，每局 3 次、每次冷却 60 秒"},
	{"key": "info", "title": "每日任务与升级",
		"text": "回大厅有每日任务：每天按日期重新生成四条，完成当场入账，不用手动领。经验升级拿技能点，在升级树里点开永久强化"},
]


## 教程是否已经看过。和 sfx/pause_menu 共用 settings.cfg，只写自己的 [tutorial] 分区。
static func has_seen() -> bool:
	var cfg := ConfigFile.new()
	if cfg.load(SETTINGS_PATH) != OK:
		return false
	return bool(cfg.get_value("tutorial", "seen", false))


static func set_seen(value: bool) -> void:
	var cfg := ConfigFile.new()
	cfg.load(SETTINGS_PATH)
	cfg.set_value("tutorial", "seen", value)
	cfg.save(SETTINGS_PATH)


## 部署台的“重置新手教程”用：下次部署会重新显示。
static func reset_seen() -> void:
	set_seen(false)


var player: Player

var _active := false
var _step := 0
## 纯讲解步骤的停留计时，读满 5 秒自动往下走。
var _info_timer := 0.0
var _distance := 0.0
var _last_pos := Vector3.ZERO
var _fired := false
var _aimed := false
var _reloaded := false
var _thrown := false
var _inventory_opened := false
var _weapon: WeaponController

var _panel: PanelContainer
var _title: Label
var _body: Label
var _hint: Label


func _ready() -> void:
	layer = 30
	visible = false
	set_process(false)
	_build_ui()


## 部署完成后由 Main 调用。
func start(player_ref: Player) -> void:
	if _active or player_ref == null:
		return
	player = player_ref
	_active = true
	visible = true
	_last_pos = player.global_position
	player.died.connect(_on_player_died)
	set_process(true)
	_start_step(0)


func _build_ui() -> void:
	var root := Control.new()
	root.set_anchors_preset(Control.PRESET_FULL_RECT)
	root.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(root)

	_panel = PanelContainer.new()
	_panel.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_panel.anchor_left = 0.5
	_panel.anchor_right = 0.5
	_panel.offset_left = -250.0
	_panel.offset_right = 250.0
	_panel.offset_top = 90.0
	_panel.offset_bottom = 226.0
	root.add_child(_panel)

	var margin := MarginContainer.new()
	margin.add_theme_constant_override("margin_left", 14)
	margin.add_theme_constant_override("margin_right", 14)
	margin.add_theme_constant_override("margin_top", 10)
	margin.add_theme_constant_override("margin_bottom", 10)
	_panel.add_child(margin)

	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	margin.add_child(box)

	_title = Label.new()
	_title.add_theme_font_size_override("font_size", 17)
	box.add_child(_title)

	_body = Label.new()
	_body.add_theme_font_size_override("font_size", 14)
	_body.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	box.add_child(_body)

	_hint = Label.new()
	_hint.text = "F2 跳过"
	_hint.add_theme_font_size_override("font_size", 11)
	_hint.modulate = Color(0.7, 0.7, 0.66)
	box.add_child(_hint)


func _process(_delta: float) -> void:
	if not _active or _step >= STEPS.size():
		return
	if player == null or not is_instance_valid(player) or not player.is_alive():
		return
	_track_weapon()
	if _weapon != null:
		if _weapon.is_aiming():
			_aimed = true
		if _weapon.reloading:
			_reloaded = true
	if InventoryUI.visible:
		_inventory_opened = true
	if _player_grenade_exists():
		_thrown = true

	match String(STEPS[_step]["key"]):
		"move":
			_track_move()
		"fire":
			if _fired:
				_advance()
		"aim":
			if _aimed:
				_advance()
		"reload":
			if _reloaded:
				_advance()
		"throw":
			if _thrown:
				_advance()
		"inventory":
			if _inventory_opened:
				_advance()
		"info":
			# 纯讲解步骤：不要求玩家做什么，读够时间自动往下走。
			_info_timer += _delta
			if _info_timer >= 5.0:
				_info_timer = 0.0
				_advance()


func _track_move() -> void:
	var pos := player.global_position
	_distance += Vector2(pos.x - _last_pos.x, pos.z - _last_pos.z).length()
	_last_pos = pos
	if _distance >= MOVE_DISTANCE:
		_advance()


func _track_weapon() -> void:
	var w: WeaponController = player.weapon
	if w == _weapon:
		return
	_weapon = w
	if _weapon != null and not _weapon.fired.is_connected(_on_fired):
		_weapon.fired.connect(_on_fired)


func _on_fired() -> void:
	_fired = true


## 玩家真正扔出去的手雷会加入 "grenades" 组；只认 from_player，避免把敌人的雷算进来。
func _player_grenade_exists() -> bool:
	for node in get_tree().get_nodes_in_group("grenades"):
		var grenade := node as Grenade
		if grenade != null and grenade.from_player:
			return true
	return false


func _start_step(index: int) -> void:
	_info_timer = 0.0
	_step = index
	if _step >= STEPS.size():
		_finish(false)
		return
	var step: Dictionary = STEPS[_step]
	_title.text = "新手教程 %d/%d · %s" % [
		_step + 1, STEPS.size(), String(step["title"])]
	# 讲解步骤没有对应的按键，别去查键位表。
	var key := String(step["key"])
	var text := String(step["text"])
	_body.text = text if key == "info" else text % _key_text(key)


func _advance() -> void:
	_start_step(_step + 1)


func _finish(skipped: bool) -> void:
	if not _active:
		return
	_active = false
	set_process(false)
	set_seen(true)
	if skipped:
		finished.emit(true)
		queue_free()
		return
	_title.text = "教程完成"
	_body.text = ""
	_hint.visible = false
	await get_tree().create_timer(1.6).timeout
	if is_instance_valid(self):
		finished.emit(false)
		queue_free()


func _unhandled_input(event: InputEvent) -> void:
	if not _active or not (event is InputEventKey):
		return
	var key := event as InputEventKey
	if key.pressed and not key.echo and key.physical_keycode == SKIP_KEY:
		get_viewport().set_input_as_handled()
		_finish(true)


func _on_player_died() -> void:
	# 教程局没有敌人，但摔死/意外死亡也直接回大厅，避免停在空地图里。
	if not _active:
		return
	_active = false
	set_process(false)
	visible = false
	finished.emit(true)


func _key_text(action: String) -> String:
	if action == "move":
		return "%s %s %s %s" % [
			_key_name("move_forward"), _key_name("move_left"),
			_key_name("move_back"), _key_name("move_right")]
	return _key_name(action)


## 和部署台一样从 InputMap 读键名，改键后教程文案跟着变。
func _key_name(action: String) -> String:
	for ev in InputMap.action_get_events(action):
		if ev is InputEventKey:
			return OS.get_keycode_string((ev as InputEventKey).physical_keycode)
		if ev is InputEventMouseButton:
			match (ev as InputEventMouseButton).button_index:
				MOUSE_BUTTON_LEFT:
					return "鼠标左键"
				MOUSE_BUTTON_RIGHT:
					return "鼠标右键"
	return action

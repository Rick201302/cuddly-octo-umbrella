class_name DebugConsole
extends CanvasLayer

## 调试终端（~ 键）。默认没有任何权限，先输入 debug 解锁，且每局都要重新解锁。
## 旧的 Ctrl+Alt+F1 作弊面板已经移除，功能收敛到这里：help 里列全部指令，TAB 补全。

const KEY_TOGGLE := KEY_QUOTELEFT
const LINE_LIMIT := 160
const HISTORY_LIMIT := 32

const TacticalUIScript := preload("res://scripts/ui/tactical_ui.gd")
const CareerContractsScript := preload("res://scripts/game/career_contracts.gd")

## 指令表：名字 -> {usage, desc}。实现按名字分派，免得再维护两份清单。
const COMMANDS := {
	"debug": {"usage": "debug", "desc": "解锁本局调试权限（每局需要输一次）"},
	"hardcore": {"usage": "hardcore [on|off]", "desc": "硬核模式开/关（默认关：单一血条、手点配装、无限体力、无负重移速惩罚）"},
	"help": {"usage": "help [指令]", "desc": "列出全部指令，或查看单条指令用法"},
	"god": {"usage": "god", "desc": "无敌开/关（同时停掉失血）"},
	"ammo": {"usage": "ammo", "desc": "无限弹药开/关"},
	"stamina": {"usage": "stamina", "desc": "无限体力开/关"},
	"ghost": {"usage": "ghost", "desc": "隐身开/关（敌人看不见你）"},
	"speed": {"usage": "speed [倍率]", "desc": "移动速度倍率 0.5~5，省略参数则循环 1/1.5/2/3"},
	"oneshot": {"usage": "oneshot", "desc": "秒杀开/关（伤害 ×100）"},
	"time": {"usage": "time [倍率]", "desc": "时间缩放 0.1~4，省略参数则循环 0.25/0.5/1/2"},
	"money": {"usage": "money [金额]", "desc": "设置资金，省略参数给 1000"},
	"career": {"usage": "career", "desc": "打印生涯进度（合同号、情报、押金）"},
	"contract": {"usage": "contract <序号>", "desc": "把下一张生涯合同跳到第 N 张"},
	"win": {"usage": "win", "desc": "当前生涯合同按成功结算（基地里用）"},
	"lose": {"usage": "lose", "desc": "当前生涯合同按失败结算（基地里用）"},
	"intel": {"usage": "intel [数量]", "desc": "增加情报文件，默认 1"},
	"unlock": {"usage": "unlock", "desc": "解锁全部武器/装备/道具/部署物"},
	"reset": {"usage": "reset", "desc": "重置玩家状态（血量、体力、部位、伤势）"},
	"heal": {"usage": "heal", "desc": "只回满血量并止血"},
	"killall": {"usage": "killall", "desc": "清空场上活着的敌人"},
	"wave": {"usage": "wave", "desc": "重新生成一波敌人"},
	"dummies": {"usage": "dummies [数量]", "desc": "在身边生成靶子，默认 5 个"},
	"give": {"usage": "give <物品id> [数量]", "desc": "给物品（弹药/消耗品/配件/道具/部署物）"},
	"points": {"usage": "points <数量>", "desc": "给美金（1 = $1,500）"},
	"tp": {"usage": "tp <x> <z>", "desc": "传送到地图坐标"},
	"damage": {"usage": "damage <伤害>", "desc": "对自己造成一次伤害（测护甲/血条）"},
	"carry": {"usage": "carry", "desc": "补满全部道具与部署物并全部带上"},
	"fps": {"usage": "fps", "desc": "打印当前帧率、帧率上限与垂直同步模式"},
	"cls": {"usage": "cls", "desc": "清屏"},
	"close": {"usage": "close", "desc": "关闭终端"},
}

const SPEED_MULTS := [1.0, 1.5, 2.0, 3.0]
const TIME_SCALES := [0.25, 0.5, 1.0, 2.0]

var player: Player
var squad: Squad

var _unlocked := false
var _root: Control
var _output: RichTextLabel
var _input_line: LineEdit
var _state_label: Label
var _history: Array[String] = []
var _history_index := -1
var _one_shot := false
var _lines: Array[String] = []


func setup(player_ref: Player, squad_ref: Squad) -> void:
	player = player_ref
	squad = squad_ref


func _ready() -> void:
	layer = 90
	# 暂停时也要能用（比如暂停菜单里看状态）。
	process_mode = Node.PROCESS_MODE_ALWAYS
	_build()
	visible = false
	_apply_mouse_state()


## 每局开始时调用：权限与所有作弊开关都回到关闭状态，避免串到下一局。
func reset_round() -> void:
	_unlocked = false
	GameState.cheat_mode = false
	GameState.test_invincible = false
	GameState.test_infinite_ammo = false
	GameState.test_infinite_stamina = false
	GameState.test_invisible = false
	GameState.test_speed_mult = 1.0
	Engine.time_scale = 1.0
	_set_one_shot(false)
	_lines.clear()
	_history.clear()
	_history_index = -1
	_input_line.clear()
	_apply_locked_style()
	_refresh_output()
	_refresh_state()


func _build() -> void:
	_root = Control.new()
	_root.name = "Root"
	_root.set_anchors_preset(Control.PRESET_FULL_RECT)
	_root.mouse_filter = Control.MOUSE_FILTER_STOP
	add_child(_root)

	var backdrop := ColorRect.new()
	# 作弊终端全屏不透明：打开时不该看见背后的世界与 HUD。
	backdrop.color = Color(0, 0, 0, 1.0)
	backdrop.set_anchors_preset(Control.PRESET_FULL_RECT)
	backdrop.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(backdrop)

	var margin := MarginContainer.new()
	margin.set_anchors_preset(Control.PRESET_FULL_RECT)
	for side in ["left", "right", "top", "bottom"]:
		margin.add_theme_constant_override("margin_" + side, 28)
	margin.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_root.add_child(margin)

	var vbox := VBoxContainer.new()
	vbox.add_theme_constant_override("separation", 8)
	vbox.mouse_filter = Control.MOUSE_FILTER_IGNORE
	margin.add_child(vbox)

	_output = RichTextLabel.new()
	_output.bbcode_enabled = true
	_output.scroll_following = true
	_output.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_output.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_output.add_theme_font_size_override("normal_font_size", 13)
	_output.mouse_filter = Control.MOUSE_FILTER_IGNORE
	vbox.add_child(_output)

	_input_line = LineEdit.new()
	_input_line.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_input_line.placeholder_text = ""
	_input_line.add_theme_font_size_override("font_size", 14)
	_input_line.text_submitted.connect(_on_submit)
	_input_line.focus_entered.connect(_refresh_state)
	_input_line.focus_exited.connect(_refresh_state)
	vbox.add_child(_input_line)

	_apply_locked_style()
	_refresh_state()


## 未解锁时整个终端只是一块纯黑屏：输出、占位、光标、回显一律不可见。
func _apply_locked_style() -> void:
	if _output != null:
		_output.visible = _unlocked
	if _input_line == null:
		return
	var color_keys := ["font_color", "caret_color", "selection_color", "font_placeholder_color"]
	var style_keys := ["normal", "focus", "read_only"]
	if _unlocked:
		for k in color_keys:
			_input_line.remove_theme_color_override(k)
		for k in style_keys:
			_input_line.remove_theme_stylebox_override(k)
	else:
		var invisible := Color(0, 0, 0, 0)
		for k in color_keys:
			_input_line.add_theme_color_override(k, invisible)
		for k in style_keys:
			_input_line.add_theme_stylebox_override(k, StyleBoxEmpty.new())


func _unlock() -> void:
	if _unlocked:
		return
	_unlocked = true
	GameState.cheat_mode = true
	_apply_locked_style()
	_refresh_output()


func _input(event: InputEvent) -> void:
	if not (event is InputEventKey):
		return
	var key := event as InputEventKey
	if not key.pressed or key.echo:
		return
	var code := key.physical_keycode if key.physical_keycode != 0 else key.keycode
	if code == KEY_TOGGLE:
		_toggle()
		get_viewport().set_input_as_handled()
		return
	if not visible:
		return
	if code == KEY_ESCAPE:
		_toggle(false)
		get_viewport().set_input_as_handled()
		return
	if code == KEY_TAB:
		_complete()
		get_viewport().set_input_as_handled()
		return
	if code == KEY_UP:
		_history_step(-1)
		get_viewport().set_input_as_handled()
		return
	if code == KEY_DOWN:
		_history_step(1)
		get_viewport().set_input_as_handled()
		return


func _toggle(force_open := true) -> void:
	var want := force_open if visible == false else not force_open
	if visible == want:
		return
	visible = want
	if visible:
		if not _unlocked:
			_input_line.clear()
		_input_line.grab_focus()
		_refresh_state()
	else:
		if not _unlocked:
			_input_line.clear()
		_input_line.release_focus()
	_apply_mouse_state()


## 终端打开 = 鼠标可见（玩家也就开不了枪）；关掉后恢复捕获。
func _apply_mouse_state() -> void:
	if visible:
		Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
	elif Input.get_mouse_mode() == Input.MOUSE_MODE_VISIBLE and not get_tree().paused:
		Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	# cheat_mode 只表示"终端面板正开着"：权限( _unlocked )另存一根轴。
	# 早前把 cheat_mode 直接写成"已解锁"，关掉终端后它仍为真，
	# 导致 can_open() 永远返回 false、TAB 打不开背包。
	GameState.cheat_mode = visible


func _on_submit(text: String) -> void:
	var line := text.strip_edges()
	_input_line.clear()
	if line.is_empty():
		return
	if not _unlocked:
		# 盲态只认 debug：不记历史、不回显、不提示。
		_execute(line)
		return
	_history.insert(0, line)
	if _history.size() > HISTORY_LIMIT:
		_history.resize(HISTORY_LIMIT)
	_history_index = -1
	_say("[color=#8ab4f8]> %s[/color]" % line)
	_execute(line)


func _execute(line: String) -> void:
	var parts := line.split(" ", false)
	var cmd := parts[0].to_lower()
	var args := parts.slice(1)
	# 没输 debug 之前连 help、未知指令都静默丢弃：终端只认 debug 这一条。
	if not _unlocked:
		if cmd == "debug" and args.is_empty():
			_unlock()
		return
	if not COMMANDS.has(cmd):
		_say("未知指令：%s（输入 help 查看）" % cmd)
		return
	match cmd:
		"debug":
			_say("本局已经解锁过了。")
		"hardcore":
			_hardcore(args)
		"help":
			_help(args)
		"god":
			GameState.test_invincible = not GameState.test_invincible
			_say("无敌：%s" % _on_off(GameState.test_invincible))
		"ammo":
			GameState.test_infinite_ammo = not GameState.test_infinite_ammo
			_say("无限弹药：%s" % _on_off(GameState.test_infinite_ammo))
		"stamina":
			GameState.test_infinite_stamina = not GameState.test_infinite_stamina
			_say("无限体力：%s" % _on_off(GameState.test_infinite_stamina))
		"ghost":
			GameState.test_invisible = not GameState.test_invisible
			_say("隐身：%s" % _on_off(GameState.test_invisible))
		"speed":
			_speed(args)
		"oneshot":
			_set_one_shot(not _one_shot)
			_say("秒杀：%s" % _on_off(_one_shot))
		"time":
			_time_scale(args)
		"money":
			_money(args)
		"career":
			_career(args)
		"contract":
			_career_contract(args)
		"win":
			_career_settle(true)
		"lose":
			_career_settle(false)
		"intel":
			_career_intel(args)
		"unlock":
			GameState.debug_unlock_everything()
			_say("已解锁全部武器、装备、道具与部署物。")
		"reset":
			_reset_player(true)
		"heal":
			_reset_player(false)
		"killall":
			_killall()
		"wave":
			_wave()
		"dummies":
			_dummies(args)
		"give":
			_give(args)
		"points":
			_points(args)
		"tp":
			_teleport(args)
		"damage":
			_damage(args)
		"fps":
			_fps_report()
		"carry":
			_carry()
		"cls":
			_lines.clear()
			_refresh_output()
		"close":
			_toggle(false)
	_refresh_state()


func _help(args: Array) -> void:
	var keys: Array[String] = []
	for key in COMMANDS.keys():
		keys.append(String(key))
	keys.sort()
	if args.is_empty():
		_say("可用指令（共 %d 条，TAB 可补全）：" % keys.size())
		for key in keys:
			var info: Dictionary = COMMANDS[key]
			_say("  [b]%s[/b]  — %s" % [String(info["usage"]), String(info["desc"])])
	else:
		var name := String(args[0]).to_lower()
		if COMMANDS.has(name):
			var info: Dictionary = COMMANDS[name]
			_say("[b]%s[/b]  — %s" % [String(info["usage"]), String(info["desc"])])
		else:
			_say("没有这条指令：%s" % name)


func _hardcore(args: Array) -> void:
	var want := not GameState.hardcore_mode
	if not args.is_empty():
		match String(args[0]).to_lower():
			"on", "1", "true", "开":
				want = true
			"off", "0", "false", "关":
				want = false
			_:
				_say("用法：hardcore [on|off]")
				return
	GameState.set_hardcore_mode(want)
	if player != null and is_instance_valid(player):
		player.apply_hardcore_mode(want)
	var detail := "七部位伤势/流血/骨折/负重体力/塔科夫配装" if want else "单一血条/手点配装/无限体力/无负重移速惩罚"
	_say("硬核模式：%s（%s）" % [_on_off(want), detail])


func _speed(args: Array) -> void:
	var value := 0.0
	if args.is_empty():
		var next := 0
		for i in SPEED_MULTS.size():
			if is_equal_approx(GameState.test_speed_mult, float(SPEED_MULTS[i])):
				next = (i + 1) % SPEED_MULTS.size()
				break
		value = float(SPEED_MULTS[next])
	else:
		value = String(args[0]).to_float()
	GameState.test_speed_mult = clampf(value, 0.5, 5.0)
	_say("移动速度：%.2fx" % GameState.test_speed_mult)


func _time_scale(args: Array) -> void:
	var value := 0.0
	if args.is_empty():
		var next := 0
		for i in TIME_SCALES.size():
			if is_equal_approx(Engine.time_scale, float(TIME_SCALES[i])):
				next = (i + 1) % TIME_SCALES.size()
				break
		value = float(TIME_SCALES[next])
	else:
		value = String(args[0]).to_float()
	Engine.time_scale = clampf(value, 0.1, 4.0)
	_say("时间缩放：%.2fx" % Engine.time_scale)


func _money(args: Array) -> void:
	var amount := 1000
	if not args.is_empty():
		amount = int(String(args[0]))
	GameState.credits = maxi(0, amount)
	_say("资金：$%d" % GameState.credits)


func _career(args: Array) -> void:
	var st: Object = GameState.career
	if st == null:
		_say("没有生涯进度。")
		return
	_say("生涯：下一张 #%d ｜ 完成 %d ｜ 失败 %d ｜ 情报 %d/%d ｜ 押金 $%d ｜ 结局 %s" % [
		int(st.next_slot()), int(st.completed), int(st.failed),
		int(st.intel_found), int(CareerContractsScript.INTEL_TOTAL),
		int(st.deposit), String(st.ending) if String(st.ending) != "" else "—"])
	if GameState.career_active():
		_say("本局合同：#%d %s" % [int(GameState.career_contract.get("slot", 0)),
			String(GameState.career_contract.get("title", ""))])
	elif bool(GameState.career_pending):
		_say("已接单待出击：#%d" % int(GameState.career_contract.get("slot", 0)))


func _career_contract(args: Array) -> void:
	if GameState.career_active():
		_say("局内不能改合同序号，先撤离或退出本局。")
		return
	if args.is_empty():
		_say("用法：contract <序号>（1–%d）" % CareerContractsScript.CONTRACT_TOTAL)
		return
	var slot := clampi(int(String(args[0])), 1, CareerContractsScript.CONTRACT_TOTAL)
	var st: Object = GameState.career
	st.slot = slot
	st.completed = maxi(int(st.completed), slot - 1)
	st.failed = 0
	st.tutorial_done = slot > CareerContractsScript.TRAINING_COUNT
	st.ending = ""
	st.save()
	_say("下一张合同改为 #%d：%s" % [slot, String(st.peek_contract().get("label", ""))])


func _career_settle(cleared: bool) -> void:
	if GameState.career_active():
		_say("局内不能直接结算，先撤离或退出本局。")
		return
	var st: Object = GameState.career
	if bool(st.is_finished()):
		_say("生涯已经结束，先重置生涯。")
		return
	if not bool(GameState.career_pending):
		if not GameState.career_plan(st.peek_contract()):
			_say("接单失败：当前不能接生涯合同。")
			return
	GameState.career_begin(0)
	var out := GameState.career_settle(cleared)
	if out.is_empty():
		_say("结算失败：没有生效的合同。")
		return
	_say("合同 #%d %s：佣金 $%d ｜ 经验 %d ｜ 押金退回 $%d ｜ 情报 %d" % [
		int(out.get("slot", 0)), "成功" if cleared else "失败",
		int(out.get("pay", 0)), int(out.get("xp", 0)),
		int(out.get("deposit_back", 0)), int(out.get("intel", 0))])
	if String(out.get("ending", "")) != "":
		_say("达成结局：%s" % String(CareerContractsScript.ENDING_NAMES.get(
			String(out.get("ending", "")), String(out.get("ending", "")))))


func _career_intel(args: Array) -> void:
	var amount := 1
	if not args.is_empty():
		amount = int(String(args[0]))
	var st: Object = GameState.career
	st.intel_found = clampi(int(st.intel_found) + amount, 0, CareerContractsScript.INTEL_TOTAL)
	st.save()
	_say("情报：%d/%d" % [int(st.intel_found), int(CareerContractsScript.INTEL_TOTAL)])


func _set_one_shot(on: bool) -> void:
	_one_shot = on
	GameState.set_meta("test_one_shot", on)
	_apply_damage_scale(on)


## 秒杀走运行时武器的 damage_scale ×100；基准值永远取出厂定义，重复开关不会越乘越大。
func _apply_damage_scale(on: bool) -> void:
	if player == null or player.weapon == null:
		return
	var weapon := player.weapon
	if not is_instance_valid(weapon):
		return
	var base_defs: Array[WeaponDef] = weapon._base_defs
	for i in weapon.defs.size():
		if i >= base_defs.size():
			break
		var runtime_def: WeaponDef = weapon.defs[i]
		if runtime_def == null or base_defs[i] == null:
			continue
		var base_scale: float = base_defs[i].damage_scale
		runtime_def.damage_scale = base_scale * 100.0 if on else base_scale


func _reset_player(full: bool) -> void:
	if player == null:
		_say("当前没有玩家。")
		return
	player.blood = player.MAX_BLOOD
	player.call("_reset_parts")
	player.damage_serial = 0
	player.stamina = player.max_stamina
	if full:
		player.pain = 0.0
		player.bleeding = false
		player.fracture = false
		player.limb_arm = Player.LIMB_MAX
		player.limb_leg = Player.LIMB_MAX
	else:
		player.bleeding = false
	_say("玩家已重置。" if full else "血量与流血已重置。")


func _killall() -> void:
	if squad == null:
		_say("没有敌人管理器。")
		return
	var killed := 0
	for raw in squad.enemies:
		var enemy: EnemyAgent = raw
		if enemy != null and is_instance_valid(enemy) and not enemy.is_dead():
			enemy.take_damage(99999.0)
			killed += 1
	_say("清空敌人：%d 个" % killed)


func _wave() -> void:
	if squad == null:
		_say("没有敌人管理器。")
		return
	if squad.enemies.is_empty():
		squad.activate()
	else:
		squad.respawn()
	_say("已重新生成敌人。")


func _dummies(args: Array) -> void:
	if player == null:
		return
	var count := 5
	if not args.is_empty():
		count = clampi(int(String(args[0])), 1, 20)
	var parent := player.get_parent()
	for i in count:
		var dummy := TargetDummy.new()
		parent.add_child(dummy)
		dummy.global_position = player.global_position + Vector3(-3.0 * float(count - 1) * 0.5 + i * 3.0, 0.0, -8.0)
	_say("已生成 %d 个靶子。" % count)


func _give(args: Array) -> void:
	if args.is_empty():
		_say("用法：%s" % String(COMMANDS["give"]["usage"]))
		return
	var item_id := String(args[0])
	var count := 1
	if args.size() >= 2:
		count = maxi(1, int(String(args[1])))
	if Items.item(item_id).is_empty() and not GearDefs.is_equipment(item_id) and not GearDefs.is_deployable(item_id):
		_say("没有这个物品：%s（TAB 可补全 id）" % item_id)
		return
	GameState.add_item(item_id, count)
	_say("已给予 %s ×%d" % [item_id, count])


func _points(args: Array) -> void:
	if args.is_empty():
		_say("用法：%s" % String(COMMANDS["points"]["usage"]))
		return
	var amount := maxi(1, int(String(args[0])))
	# 技能点已删除：这条命令改成直接发美金，调试时还是同一个手感。
	GameState.earn(amount * 1500)
	_say("美金 +$%d（当前 $%d）" % [amount * 1500, GameState.credits])


func _teleport(args: Array) -> void:
	if player == null or args.size() < 2:
		_say("用法：%s" % String(COMMANDS["tp"]["usage"]))
		return
	var x := String(args[0]).to_float()
	var z := String(args[1]).to_float()
	player.global_position = Vector3(x, player.global_position.y + 1.0, z)
	_say("已传送到 (%.1f, %.1f)" % [x, z])


func _damage(args: Array) -> void:
	if player == null:
		return
	var amount := 25.0
	if not args.is_empty():
		amount = maxf(0.0, String(args[0]).to_float())
	player.take_hit(amount, "chest")
	if player.is_hardcore():
		_say("造成 %.0f 点伤害（当前血压 %s，血容量 %d cc）。" % [
			amount, player.blood_pressure_text(), int(player.blood)])
	else:
		_say("造成 %.0f 点伤害（当前生命 %d%%）。" % [amount, int(round(player.blood_ratio() * 100.0))])


func _carry() -> void:
	for item_id in GearDefs.equipment_ids():
		if not GameState.owned_gear.has(item_id):
			GameState.owned_gear.append(item_id)
		GameState.set_item_count(item_id, 1)
	for item_id in GearDefs.deployable_ids():
		if not GameState.owned_gear.has(item_id):
			GameState.owned_gear.append(item_id)
		if not GameState.carried_deployables.has(item_id):
			GameState.carried_deployables.append(item_id)
	GameState.carried_deployables.sort()
	GameState.carry_deployables = true
	var first_equipment := ""
	var equipment_ids := GearDefs.equipment_ids()
	if not equipment_ids.is_empty():
		first_equipment = equipment_ids[0]
	GameState.equipped_equipment = first_equipment
	var first_deployable := ""
	var deployable_ids := GearDefs.deployable_ids()
	if not deployable_ids.is_empty():
		first_deployable = deployable_ids[0]
	GameState.equipped_deployable = first_deployable
	GameState.sync_carried_gear()
	_say("已补满道具与部署物并全部带上。")


# ================================================================ 补全与历史

func _complete() -> void:
	if not _unlocked:
		return
	var text := _input_line.text
	var space := text.find(" ")
	if space < 0:
		var names: Array[String] = []
		for key in COMMANDS.keys():
			names.append(String(key))
		_apply_completion(_filter_prefix(names, text.to_lower()), space < 0)
		return
	var head := text.substr(0, space)
	var tail := text.substr(space + 1)
	var cmd := head.to_lower()
	if cmd == "give":
		_apply_completion(_filter_prefix(_item_ids(), tail), false)
	elif cmd == "help":
		var names: Array[String] = []
		for key in COMMANDS.keys():
			names.append(String(key))
		_apply_completion(_filter_prefix(names, tail.to_lower()), false)
	elif cmd == "speed":
		_apply_completion(_filter_prefix(["1", "1.5", "2", "3"], tail), false)
	elif cmd == "time":
		_apply_completion(_filter_prefix(["0.25", "0.5", "1", "2"], tail), false)
	else:
		_say("这条指令没有可补全的参数。")


func _fps_report() -> void:
	# 排查"为什么锁 60fps"用：区分是引擎上限、驱动 vsync 还是显示器刷新率。
	# 这里的几个调用都返回 Variant/float，必须显式标类型，否则编辑器把警告当错误。
	var vsync_mode: int = int(DisplayServer.window_get_vsync_mode())
	var vsync_text: String = String({0: "关", 1: "开", 2: "自适应", 3: "邮箱"}.get(vsync_mode, str(vsync_mode)))
	var refresh: float = DisplayServer.screen_get_refresh_rate()
	# 窗口尺寸也要报：全屏下改分辨率用的是独占全屏，这里能确认真的切过去了。
	var win_mode: int = int(DisplayServer.window_get_mode())
	var win_mode_text: String = String({
		0: "窗口化", 1: "最小化", 2: "最大化", 3: "全屏", 4: "独占全屏"}.get(win_mode, str(win_mode)))
	var win_size: Vector2i = DisplayServer.window_get_size()
	_say("帧率 %d ｜ 上限 %s ｜ 垂直同步 %s ｜ 显示器 %d Hz" % [
		int(Engine.get_frames_per_second()),
		"不限" if Engine.max_fps <= 0 else str(Engine.max_fps),
		vsync_text,
		int(round(refresh))])
	_say("窗口 %s ｜ 输出 %d × %d ｜ 屏幕 %d × %d" % [
		win_mode_text, win_size.x, win_size.y,
		DisplayServer.screen_get_size().x, DisplayServer.screen_get_size().y])


func _filter_prefix(source: Array, prefix: String) -> Array[String]:
	var out: Array[String] = []
	var needle := prefix.to_lower()
	for raw in source:
		var value := String(raw)
		if needle.is_empty() or value.to_lower().begins_with(needle):
			out.append(value)
	return out


func _apply_completion(candidates: Array[String], whole_line: bool) -> void:
	if candidates.is_empty():
		_say("没有匹配项。")
		return
	if candidates.size() > 1:
		# 多个命中时只列出来，让玩家自己再敲一两个字符。
		candidates.sort()
		_say("匹配 %d 项：%s" % [candidates.size(), "  ".join(candidates)])
	if candidates.size() == 1:
		var pick := candidates[0]
		if whole_line:
			_input_line.text = pick + " "
		else:
			var space := _input_line.text.find(" ")
			if space < 0:
				_input_line.text = pick
			else:
				_input_line.text = _input_line.text.substr(0, space + 1) + pick
		_input_line.caret_column = _input_line.text.length()


func _item_ids() -> Array[String]:
	var out: Array[String] = []
	for id in GearDefs.equipment_ids():
		out.append(id)
	for id in GearDefs.deployable_ids():
		out.append(id)
	for table in [Items.ATTACHMENTS, Items.GEAR, Items.CONSUMABLES, Items.AMMO_DEFS, Items.MISSION_ITEMS]:
		for entry in table:
			var entry_id := String(entry.get("id", ""))
			if not entry_id.is_empty() and not out.has(entry_id):
				out.append(entry_id)
	out.sort()
	return out


func _history_step(direction: int) -> void:
	if not _unlocked:
		return
	if _history.is_empty():
		return
	_history_index = clampi(_history_index + direction, -1, _history.size() - 1)
	_input_line.text = "" if _history_index < 0 else _history[_history_index]
	_input_line.caret_column = _input_line.text.length()


# ================================================================ 输出

func _say(text: String) -> void:
	if not _unlocked:
		return
	_lines.append(text)
	if _lines.size() > LINE_LIMIT:
		_lines = _lines.slice(_lines.size() - LINE_LIMIT)
	_refresh_output()


func _refresh_output() -> void:
	if _output == null:
		return
	if not _unlocked:
		_output.text = ""
		return
	var merged := "\n".join(_lines)
	_output.text = merged


func _on_off(value: bool) -> String:
	return "开" if value else "关"


func _refresh_state() -> void:
	if _state_label == null:
		return
	var flags: Array[String] = []
	if GameState.test_invincible:
		flags.append("无敌")
	if GameState.test_infinite_ammo:
		flags.append("弹药")
	if GameState.test_infinite_stamina:
		flags.append("体力")
	if GameState.test_invisible:
		flags.append("隐身")
	if _one_shot:
		flags.append("秒杀")
	if not is_equal_approx(GameState.test_speed_mult, 1.0):
		flags.append("速度 ×%.1f" % GameState.test_speed_mult)
	if not is_equal_approx(Engine.time_scale, 1.0):
		flags.append("时间 ×%.2f" % Engine.time_scale)
	var suffix := "　·　".join(flags) if not flags.is_empty() else "全部关闭"
	_state_label.text = ("已解锁　·　%s" if _unlocked else "未解锁（输入 debug）　·　%s") % suffix


func _process(_delta: float) -> void:
	# 失血直接扣 health，不走 take_damage，无敌挡不住；这里补上。
	if GameState.test_invincible and player != null and is_instance_valid(player) \
			and player.is_alive() and player.bleeding:
		player.bleeding = false
	if _one_shot:
		_apply_damage_scale(true)


func _exit_tree() -> void:
	_apply_damage_scale(false)
	Engine.time_scale = 1.0
	GameState.cheat_mode = false
	GameState.set_meta("test_one_shot", false)

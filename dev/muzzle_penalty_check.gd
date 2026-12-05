extends Node

## 一次性自检：制退器的体力代价（每发消耗 × 枪口 stamina_mult）。
## 用法: godot --headless --path . res://dev/muzzle_penalty_check.tscn

const WeaponControllerScript := preload("res://scripts/weapons/weapon_controller.gd")

var _fail := 0
var _weapons: Array[WeaponController] = []


func _ready() -> void:
	GameState.skip_save_load = true
	GameState._ready()
	# 解析错误时脚本会卡住不退出，25 秒兜底。
	var guard := Timer.new()
	guard.wait_time = 25.0
	guard.one_shot = true
	guard.timeout.connect(func() -> void:
		printerr("MUZZLE_STAMINA: 超时未完成")
		get_tree().quit(2))
	add_child(guard)
	guard.start()

	_check_data()
	_check_shot_costs()
	_check_loadout_combo()
	_check_magazine_cost()
	_check_player_drain()

	for w in _weapons:
		if is_instance_valid(w):
			w.free()
	print("MUZZLE_STAMINA: 失败=%d" % _fail)
	get_tree().quit(0 if _fail == 0 else 1)


func _check(label: String, ok: bool) -> void:
	if not ok:
		_fail += 1
	print("%s %s" % ["OK " if ok else "失败", label])


func _close(a: float, b: float) -> bool:
	return absf(a - b) <= 0.001


## 枪口数据表：只有真把反冲顶回去的枪口才该费体力。
func _check_data() -> void:
	_check("SFMB 制退器 stamina_mult = 1.45",
			_close(float(Items.attachment("compensator").get("stamina_mult", 1.0)), 1.45))
	_check("三室制退器 stamina_mult = 1.70",
			_close(float(Items.attachment("muzzle_brake").get("stamina_mult", 1.0)), 1.70))
	_check("轻型补偿器 stamina_mult = 1.25",
			_close(float(Items.attachment("comp_light").get("stamina_mult", 1.0)), 1.25))
	for aid: String in ["none", "flash_hider", "suppressor"]:
		_check("%s 不额外消耗体力" % aid,
				_close(float(Items.attachment(aid).get("stamina_mult", 1.0)), 1.0))


## 武器实例上的实际值：装什么枪口就扣多少，不装就是基础 0.6。
func _check_shot_costs() -> void:
	_check("无枪口每发 0.6", _close(_cost("", ""), 0.6))
	_check("消焰器每发 0.6", _close(_cost("flash_hider", ""), 0.6))
	_check("三室制退器每发 1.02", _close(_cost("muzzle_brake", ""), 1.02))
	_check("SFMB 制退器每发 0.87", _close(_cost("compensator", ""), 0.87))
	_check("轻型补偿器每发 0.75", _close(_cost("comp_light", ""), 0.75))
	var brake := _cost("muzzle_brake", "")
	var comp := _cost("compensator", "")
	var light := _cost("comp_light", "")
	var hider := _cost("flash_hider", "")
	_check("三室 > SFMB > 轻型 > 消焰器", brake > comp and comp > light and light > hider)


## 枪托会乘在枪口上：重型枪托把制退器的代价压回一部分，但压不掉。
func _check_loadout_combo() -> void:
	var pure_brake := _cost("muzzle_brake", "")
	var braked := _cost("muzzle_brake", "heavy")
	_check("三室制退器 + 重型枪托 每发 0.7344", _close(braked, 0.6 * 1.70 * 0.72))
	_check("重型枪托确实压低体力消耗", braked < pure_brake)
	_check("重型枪托压不掉制退器的代价", braked > 0.6)


## 一个 30 发弹匣的体力账单：这是玩家真正能感觉到的地方。
func _check_magazine_cost() -> void:
	var brake_mag := _cost("muzzle_brake", "") * 30.0
	var hider_mag := _cost("flash_hider", "") * 30.0
	_check("三室制退器一匣 30.6 点体力", _close(brake_mag, 30.6))
	_check("消焰器一匣 18 点体力", _close(hider_mag, 18.0))
	_check("每匣多掏 12 点以上", brake_mag - hider_mag > 12.0)
	_check("一匣不超过体力上限 160", brake_mag < 160.0)


## 真正走玩家体力：drain_stamina 扣的是 weapon.shot_stamina_cost()。
func _check_player_drain() -> void:
	var p := Player.new()
	p.stamina = 160.0
	p.drain_stamina(_cost("muzzle_brake", ""))
	_check("三室制退器一发后 158.98", _close(p.stamina, 158.98))
	p.stamina = 160.0
	p.drain_stamina(_cost("flash_hider", ""))
	_check("消焰器一发后 159.40", _close(p.stamina, 159.4))
	p.stamina = 160.0
	p.adrenaline = 10.0
	p.drain_stamina(_cost("muzzle_brake", ""))
	_check("肾上腺素期间不掉体力", _close(p.stamina, 160.0))
	p.adrenaline = 0.0
	GameState.test_infinite_stamina = true
	p.stamina = 160.0
	p.drain_stamina(_cost("muzzle_brake", ""))
	_check("无限体力调试开关生效", _close(p.stamina, 160.0))
	GameState.test_infinite_stamina = false
	p.free()


## 装一套枪口/枪托，返回这把枪算出来的每发体力消耗。
func _cost(muzzle_id: String, stock_id: String) -> float:
	var w: WeaponController = WeaponControllerScript.new()
	add_child(w)
	GameState.attachments_by_weapon.clear()
	for aid: String in [muzzle_id, stock_id]:
		if aid == "":
			continue
		if not GameState.equipped_attachments.has(aid):
			GameState.equipped_attachments.append(aid)
	if muzzle_id != "":
		GameState.equip_attachment("ar15", "muzzle", muzzle_id)
	if stock_id != "":
		GameState.equip_attachment("ar15", "stock", stock_id)
	var cam := Camera3D.new()
	add_child(cam)
	w.setup_with(null, cam, ["ar15"])
	_weapons.append(w)
	return w.shot_stamina_cost()

extends Node3D

## 一次性自检：三档负重惩罚（体力消耗为主 / 体力上限为中 / 移速为辅），
## 外加"枪的重量计入负重并额外拖慢站定回复"。
## 用法: godot --headless --path . res://dev/loadout_stamina_check.tscn

var _fail := 0


func _ready() -> void:
	GameState.skip_save_load = true
	GameState._ready()
	_check_weapon_weights()
	_check_weapon_weight_sum()
	_check_light_kit()
	_check_heavy_kit()
	_check_tier_ordering()
	_check_weapon_regen()
	_check_clamps()
	_check_player_cap()
	_check_source_hooks()
	print("LOADOUT: 失败=%d" % _fail)
	get_tree().quit(0 if _fail == 0 else 1)


func _check(label: String, ok: bool) -> void:
	if not ok:
		_fail += 1
	print("%s %s" % ["OK " if ok else "失败", label])


## 把携带物清到最轻：无枪、无插板、无弹药、无投掷物、无医疗、轻型胸挂。
func _reset_light() -> void:
	GameState.deployed_weapon_ids.clear()
	GameState.carried_ammo_weight = 0.0
	GameState.set_plate_parts([])
	for raw_id in GameState.THROWABLE_IDS:
		GameState.deployed_throwables[String(raw_id)] = 0
	for raw_id in GameState.MEDICAL_IDS:
		GameState.deployed_medical[String(raw_id)] = 0
	for raw_id in GearDefs.equipment_ids():
		GameState.set_item_count(String(raw_id), 0)
	for raw_id in GearDefs.deployable_ids():
		GameState.set_item_count(String(raw_id), 0)
	GameState.set_rig("rig_light")
	GameState.set_helmet("helmet_none")
	GameState.set_mask("")
	GameState.set_headset("")


## 20 把枪/三把枪必须各自带重量，否则"带什么枪"根本不影响体力。
func _check_weapon_weights() -> void:
	var all := WeaponDefs.all()
	_check("武器数据 22 把", all.size() == 22)
	var bad := 0
	for w: WeaponDef in all:
		if w.weight <= 0.0 or w.weight > 20.0:
			bad += 1
	_check("每把枪重量都在 (0, 20] kg 内", bad == 0)
	_check("M4A1 3.3kg", is_equal_approx(WeaponDefs.by_id("ar15").weight, 3.3))
	_check("M249 8.0kg", is_equal_approx(WeaponDefs.by_id("m249").weight, 8.0))
	_check("AW50 12.0kg", is_equal_approx(WeaponDefs.by_id("m24").weight, 12.0))
	_check("手枪比步枪轻", WeaponDefs.by_id("pistol").weight < WeaponDefs.by_id("ar15").weight)
	_check("机枪比步枪重", WeaponDefs.by_id("m249").weight > WeaponDefs.by_id("ar15").weight)


## 三把枪的重量要真的进总负重。
func _check_weapon_weight_sum() -> void:
	_reset_light()
	var lo := GameState.player_loadout
	_check("没拿枪时枪重 0", is_zero_approx(lo.weapon_weight()))
	for wid in ["ar15", "smg", "pistol"]:
		GameState.deployed_weapon_ids.append(wid)
	_check("M4A1+MP5A3+M9 = 7.05kg", is_equal_approx(lo.weapon_weight(), 7.05))
	_check("总负重 = 枪 + 装备", is_equal_approx(lo.total_weight(),
			lo.weapon_weight() + lo.carried_weight()))
	GameState.deployed_weapon_ids.clear()
	GameState.deployed_weapon_ids.append("m249")
	_check("换成 M249 后枪重 8kg", is_equal_approx(lo.weapon_weight(), 8.0))
	_check("枪重直接抬高总负重", lo.total_weight() > lo.carried_weight())


## 轻装：三档惩罚都接近无惩罚，走路不掉体力。
func _check_light_kit() -> void:
	_reset_light()
	var lo := GameState.player_loadout
	_check("轻装总重低于基准（%.1fkg）" % lo.total_weight(), lo.overweight() <= 0.0)
	_check("轻装走路不掉体力", is_zero_approx(lo.walk_drain_per_sec()))
	_check("轻装体力上限不降", is_equal_approx(lo.stamina_cap_mult(), 1.0))
	_check("轻装站定回复不降", is_equal_approx(lo.stamina_regen_mult(), 1.0))
	_check("轻装冲刺消耗不升", is_equal_approx(lo.stamina_drain_mult(), 1.0))
	_check("轻装移速不降", is_equal_approx(lo.armor_penalty(), 1.0))


## 重装：体力消耗吃大头、体力上限吃中头、移速只吃小头。
func _check_heavy_kit() -> void:
	_reset_light()
	var lo := GameState.player_loadout
	GameState.deployed_weapon_ids.append("m249")
	GameState.deployed_weapon_ids.append("m24")
	GameState.deployed_weapon_ids.append("deagle")
	GameState.set_rig("rig_heavy")
	GameState.deployed_throwables["grenade"] = 20
	var over := lo.overweight()
	_check("重装超出基准 10kg 以上（%.1fkg）" % over, over >= 10.0)
	_check("冲刺体力消耗明显上升（×%.2f）" % lo.stamina_drain_mult(),
			lo.stamina_drain_mult() >= 1.4)
	_check("负重走路开始掉体力（-%.1f/秒）" % lo.walk_drain_per_sec(),
			lo.walk_drain_per_sec() > 0.0)
	_check("体力上限被压低（×%.2f）" % lo.stamina_cap_mult(),
			lo.stamina_cap_mult() < 0.95)
	_check("移速只是轻微下降（×%.2f）" % lo.armor_penalty(),
			lo.armor_penalty() > 0.85 and lo.armor_penalty() < 1.0)
	_check("站定回复变慢（×%.2f）" % lo.stamina_regen_mult(),
			lo.stamina_regen_mult() < 0.85)


## 三档的相对强弱：体力惩罚 > 上限惩罚 > 移速惩罚。
func _check_tier_ordering() -> void:
	_reset_light()
	var lo := GameState.player_loadout
	GameState.deployed_weapon_ids.append("m249")
	GameState.deployed_weapon_ids.append("rpk")
	GameState.deployed_weapon_ids.append("pistol")
	GameState.set_rig("rig_heavy")
	GameState.deployed_throwables["grenade"] = 10
	var stamina_loss := lo.stamina_drain_mult() - 1.0
	var cap_loss := 1.0 - lo.stamina_cap_mult()
	var speed_loss := 1.0 - lo.armor_penalty()
	_check("体力惩罚（%.2f）> 上限惩罚（%.2f）> 移速惩罚（%.2f）" % [
			stamina_loss, cap_loss, speed_loss],
			stamina_loss > cap_loss and cap_loss > speed_loss)
	_check("体力惩罚至少是移速惩罚的 6 倍",
			stamina_loss >= speed_loss * 6.0)


## 换更重的枪，站定回体力更慢；即使总负重相同，枪重也额外压回复。
func _check_weapon_regen() -> void:
	_reset_light()
	var lo := GameState.player_loadout
	GameState.deployed_weapon_ids.append("pistol")
	var light_regen := lo.stamina_regen_mult()
	GameState.deployed_weapon_ids.append("m249")
	var heavy_regen := lo.stamina_regen_mult()
	_check("背 M249 回体力比只带手枪慢（%.2f -> %.2f）" % [light_regen, heavy_regen],
			heavy_regen < light_regen)
	_check("手枪几乎不额外拖回复（%.2f）" % light_regen, light_regen > 0.97)
	# 同重量、不同来源：枪重比普通物资更压回复（枪有单独的系数）。
	_reset_light()
	GameState.carried_ammo_weight = 3.0
	var ammo_regen := lo.stamina_regen_mult()
	_reset_light()
	GameState.deployed_weapon_ids.append("ar15")
	var gun_regen := lo.stamina_regen_mult()
	_check("同样 3kg，枪比弹药更压回复（%.2f < %.2f）" % [gun_regen, ammo_regen],
			gun_regen < ammo_regen - 0.01)


## 极端负重也必须落在封底里，不能出现负数或停止不动的角色。
func _check_clamps() -> void:
	_reset_light()
	var lo := GameState.player_loadout
	GameState.deployed_weapon_ids.append("m249")
	GameState.deployed_weapon_ids.append("m24")
	GameState.deployed_weapon_ids.append("deagle")
	GameState.set_rig("rig_heavy")
	GameState.deployed_throwables["grenade"] = 200
	GameState.carried_ammo_weight = 60.0
	_check("冲刺消耗封顶 2.2", lo.stamina_drain_mult() <= 2.2001)
	_check("回复封底 0.45", lo.stamina_regen_mult() >= 0.4499)
	_check("体力上限封底 0.62", lo.stamina_cap_mult() >= 0.6199)
	_check("移速封底 0.70", lo.armor_penalty() >= 0.6999)
	_check("冲刺移速封底 0.62", lo.sprint_penalty() >= 0.6199)
	_check("负重走路消耗有上限（%.1f/秒）" % lo.walk_drain_per_sec(),
			lo.walk_drain_per_sec() < 5.0)


## Player.stamina_cap() 必须真的乘上负重上限倍率。
func _check_player_cap() -> void:
	_reset_light()
	GameState.deployed_weapon_ids.append("m249")
	GameState.deployed_weapon_ids.append("m24")
	GameState.set_rig("rig_heavy")
	GameState.deployed_throwables["grenade"] = 20
	var lo := GameState.player_loadout
	var player := Player.new()
	add_child(player)
	var cap := player.stamina_cap()
	var expected: float = player.max_stamina * GameState.support_carry_load_mult() \
			* GameState.medical_load_mult() * lo.stamina_cap_mult()
	_check("体力上限 %.1f = 基础上限 × 负重倍率" % cap, is_equal_approx(cap, expected))
	_check("体力上限确实被压到 160 以下（%.1f）" % cap, cap < player.max_stamina)
	player.queue_free()


## 界面和 player.gd 必须真的接了这些倍率，别只在算子里加了个没人用函数。
func _check_source_hooks() -> void:
	var player_src := _read("res://scripts/player/player.gd")
	_check("player 的体力上限乘了 stamina_cap_mult()",
			player_src.contains("stamina_cap_mult()"))
	_check("player 走路扣负重流失",
			player_src.contains("walk_drain_per_sec()"))
	_check("player 站定回复乘了 stamina_regen_mult()",
			player_src.contains("stamina_regen_mult()"))
	var deploy_src := _read("res://scripts/ui/deploy_screen.gd")
	_check("部署台显示体力上限", deploy_src.contains("体力上限"))
	_check("部署台显示枪重", deploy_src.contains("枪 %.1f"))
	var manual_src := _read("res://scripts/ui/field_manual.gd")
	_check("图鉴武器页显示重量", manual_src.contains("[\"重量\""))
	_check("图鉴武器页显示携带代价", manual_src.contains("携带代价"))


func _read(path: String) -> String:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return ""
	return f.get_as_text()

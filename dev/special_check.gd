extends Node

var _fails := 0


func _ready() -> void:
	await get_tree().process_frame
	print("SPECIAL: 开始")
	var hk: WeaponDef = WeaponDefs.by_id("hk416x")
	_expect("HK416·破晓 存在", hk != null)
	if hk != null:
		_expect("special 标记", hk.special)
		_expect("名称 %s" % hk.display_name, hk.display_name == "HK416 · 破晓")
		_expect("价格 0（不进商店）", hk.price == 0)
		_expect("有伤害值 %d" % int(hk.damage), hk.damage > 20.0)
		_expect("换弹 %.2fs" % hk.reload_time, hk.reload_time < 2.0)
	var dm: WeaponDef = WeaponDefs.by_id("dmrx")
	_expect("MK14·猎手 存在", dm != null and dm.special)
	var um: WeaponDef = WeaponDefs.by_id("ump45x")
	_expect("UMP45·寒鸦 存在", um != null and um.special)
	_expect("special_ids 数量 3", WeaponDefs.special_ids().size() == 3)

	var sp: WeaponDef = WeaponDefs.by_id("spas12")
	_expect("SPAS-12 弹丸 9", sp != null and sp.pellets == 9)
	var m40: WeaponDef = WeaponDefs.by_id("m40a5")
	_expect("M40A5 栓动", m40 != null and m40.firing_mode == "bolt")

	var hidden_leak: Array[String] = []
	for wid: String in WeaponDefs.UI_HIDDEN:
		for d: WeaponDef in WeaponDefs.by_slot("large"):
			if d.id == wid:
				hidden_leak.append(wid)
	_expect("by_slot 不含隐藏枪", hidden_leak.is_empty())
	_expect("by_slot(large) 数量 17（原样）", WeaponDefs.by_slot("large").size() == 17)
	var ids: Array[String] = []
	for d: WeaponDef in WeaponDefs.all():
		ids.append(d.id)
	var all_ok := true
	for need: String in ["hk416x", "dmrx", "ump45x", "spas12", "m40a5"]:
		if not ids.has(need):
			all_ok = false
	_expect("all() 含 5 把新枪（%d 把）" % ids.size(), all_ok)

	_expect("hk416x 枪口预设", GameState.get_attachment("hk416x", "muzzle") == "muzzle_supp_heavy")
	_expect("hk416x 弹匣预设", GameState.get_attachment("hk416x", "mag") == "extended")
	_expect("hk416x 瞄具=叠装", GameState.effective_optic("hk416x") == "stack_1_6")
	_expect("特殊枪拒绝改装", not GameState.equip_attachment("hk416x", "muzzle", "compensator"))
	_expect("特殊枪预设槽数 6", WeaponDefs.special_attachments("ump45x").size() == 6)

	var enemy_script: Script = load("res://scripts/ai/enemy.gd")
	var chances: Dictionary = enemy_script.get("SPECIAL_DROP_CHANCE")
	_expect("塔利班 1%%", is_equal_approx(float(chances.get("taliban", 0.0)), 0.01))
	_expect("黑杰克 5%%", is_equal_approx(float(chances.get("blackfox", 0.0)), 0.05))
	_expect("其它兵种不掉", not chances.has("irregular"))

	# 掉落箱的显示名走 WeaponDefs.by_id()，特殊枪必须能解析出中文名。
	var drop: Node = load("res://scripts/items/dropped_item.gd").new()
	drop.call("setup", "hk416x", "HK416 · 破晓", 1)
	_expect("掉落箱带物品 id", String(drop.get("item_id")) == "hk416x")
	drop.free()

	print("SPECIAL: 失败=%d" % _fails)
	get_tree().quit()
	dir_exit()


func dir_exit() -> void:
	pass


func _expect(label: String, ok: bool) -> void:
	if not ok:
		_fails += 1
		print("SPECIAL: 失败 %s" % label)

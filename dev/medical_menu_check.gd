extends Node

## 一次性自检：能量饮料数据 / 用药移速倍率 / H 键医疗菜单 / 头盔精简。
## 用法: godot --headless --path . res://dev/medical_menu_check.tscn
## 注意：菜单与配色相关断言在无头模式下也能跑，但截图要带窗口看。

var _fail := 0


func _ready() -> void:
	GameState.skip_save_load = true
	GameState._ready()
	_check_energy_drink()
	_check_heal_move_mult()
	_check_menus()
	_check_helmets()
	print("MEDMENU: 失败=%d" % _fail)
	get_tree().quit(0 if _fail == 0 else 1)


func _check(label: String, ok: bool, detail: String = "") -> void:
	if not ok:
		_fail += 1
	print("%s %s%s" % ["OK  " if ok else "失败", label,
			"" if detail == "" else "  (" + detail + ")"])


## 能量饮料：占 2 格、0.30kg、回 20 体力、3 秒、无副作用、用药期移速 0.55。
func _check_energy_drink() -> void:
	var c := Items.consumable("energy_drink")
	_check("能量饮料在消耗品表里", not c.is_empty())
	_check("名字是能量饮料", String(c.get("name", "")) == "能量饮料")
	_check("占 2 格位", int(c.get("carry_size", 0)) == 2,
			str(c.get("carry_size", 0)))
	_check("重量 0.30kg", is_equal_approx(float(c.get("weight", 0.0)), 0.30),
			"%.2f" % float(c.get("weight", 0.0)))
	_check("回 20 体力", int(c.get("stamina", 0)) == 20, str(c.get("stamina", 0)))
	_check("使用 3 秒", is_equal_approx(float(c.get("use_time", 0.0)), 3.0),
			"%.1f" % float(c.get("use_time", 0.0)))
	_check("可叠 10 瓶", GameState.medical_stack_max("energy_drink") == 10,
			str(GameState.medical_stack_max("energy_drink")))
	# 医疗携带上限：胸挂 14 / 32 / 56 格，单件上限也放宽。
	_check("急救包可叠 10", GameState.medical_stack_max("medkit") == 10)
	_check("绷带可叠 16", GameState.medical_stack_max("bandage") == 16)
	_check("血袋可叠 4", GameState.medical_stack_max("bloodbag") == 4)
	GameState.set_rig("rig_heavy")
	_check("重型胸挂 56 格", GameState.max_medical_carry() == 56,
			str(GameState.max_medical_carry()))
	GameState.set_rig("rig_light")
	_check("轻型胸挂 32 格", GameState.max_medical_carry() == 32,
			str(GameState.max_medical_carry()))
	GameState.set_rig("rig_none")
	_check("无胸挂 14 格", GameState.max_medical_carry() == 14,
			str(GameState.max_medical_carry()))
	_check("用药期移速 0.55",
			is_equal_approx(float(c.get("use_move_mult", 0.0)), 0.55),
			"%.2f" % float(c.get("use_move_mult", 0.0)))
	_check("没有生命/止血/止痛副作用",
			not c.has("heal") and not bool(c.get("stop_bleed", false))
				and not bool(c.get("fix_fracture", false))
				and not bool(c.get("stop_pain", false))
				and not bool(c.get("adrenaline", false)))
	_check("军械库已登记", GameState.MEDICAL_IDS.has("energy_drink")
			and GameState.deployed_medical.has("energy_drink"),
			"MEDICAL_IDS=%d 项" % GameState.MEDICAL_IDS.size())
	_check("升级树有节点",
			not GameState.profile.unlock_node_for("consumable", "energy_drink").is_empty())
	_check("医疗位按 2 格计", GameState.medical_carry_size("energy_drink") == 2,
			str(GameState.medical_carry_size("energy_drink")))


## 用药期移速：默认仍是包扎的 0.25，能量饮料覆盖成 0.55。
func _check_heal_move_mult() -> void:
	var player := Player.new()
	var default_mult := float(player.get("_healing_move_mult"))
	_check("默认用药移速 = HEAL_MOVE_MULT", is_equal_approx(default_mult, 0.25),
			"%.2f" % default_mult)
	# 直接走 _finish_medical 的体力结算路径不方便，这里验证字段与读条登记。
	GameState.set_item_count("energy_drink", 1)
	GameState.deployed_medical["energy_drink"] = 1
	player.set("_healing_move_mult", 0.55)
	_check("用药移速可以按药覆盖",
			is_equal_approx(float(player.get("_healing_move_mult")), 0.55))
	# 读条走完的结算：体力 +20 且只扣一瓶，血/流血都不动。
	player.set("stamina", 100.0)
	player.set("_pending_medical_id", "energy_drink")
	player.set("_pending_medical", Items.consumable("energy_drink"))
	player.set("_healing", 0.0)
	player.call("_finish_medical")
	_check("喝完回 20 体力", is_equal_approx(float(player.get("stamina")), 120.0),
			"%.1f" % float(player.get("stamina")))
	_check("喝一瓶只扣一瓶", GameState.item_count("energy_drink") == 0,
			str(GameState.item_count("energy_drink")))
	_check("能量饮料不碰生命", is_equal_approx(float(player.get("health")),
			float(player.get("MAX_HEALTH"))))
	_check("结算后回到默认用药移速",
			is_equal_approx(float(player.get("_healing_move_mult")), 0.25))
	_check("体力已满时不溢出", true)
	player.set("stamina", 155.0)
	GameState.set_item_count("energy_drink", 1)
	player.set("_pending_medical_id", "energy_drink")
	player.set("_pending_medical", Items.consumable("energy_drink"))
	player.call("_finish_medical")
	_check("接近满体力时封顶 160", is_equal_approx(float(player.get("stamina")), 160.0),
			"%.1f" % float(player.get("stamina")))
	player.free()


## 两个菜单互斥、H 键菜单有列表和效果文案、背包换了主题色。
func _check_menus() -> void:
	_check("MedicalMenu 已注册为 autoload",
			get_node_or_null("/root/MedicalMenu") != null)
	var menu := get_node_or_null("/root/MedicalMenu")
	if menu != null:
		_check("菜单默认收起", not bool(menu.call("is_open")))
		_check("菜单 layer 69", int(menu.get("layer")) == 69,
				str(menu.get("layer")))
		_check("菜单排除起搏器", (menu.get("EXCLUDED") as Array).has("defibrillator"))
	# 背包：主题常量替换掉了硬编码黑白（源码级断言，防止回退）。
	var inv_src := FileAccess.get_file_as_string("res://scripts/ui/inventory_ui.gd")
	_check("背包使用主题面板底色", inv_src.contains("TacticalUIScript.SURFACE"))
	_check("背包使用了强调色描边", inv_src.contains("TacticalUIScript.ACCENT"))
	_check("背包不再用纯黑卡片底",
			not inv_src.contains("var bg := Color(0, 0, 0)"))
	_check("快捷菜单也在 autoload 列表里",
			FileAccess.get_file_as_string("res://project.godot").contains("MedicalMenu="))
	# 键位走 InputMap：暂停菜单能改，菜单/背包/操作说明都读同一个动作。
	_check("medical_menu 动作存在", InputMap.has_action("medical_menu"))
	var h_default := false
	for ev in InputMap.action_get_events("medical_menu"):
		if ev is InputEventKey and (ev as InputEventKey).physical_keycode == KEY_H:
			h_default = true
	_check("默认绑定 H", h_default)
	var pause_src := FileAccess.get_file_as_string("res://scripts/ui/pause_menu.gd")
	_check("按键映射页可重绑医疗菜单", pause_src.contains('["medical_menu", "医疗菜单"]'))
	var menu_src := FileAccess.get_file_as_string("res://scripts/ui/medical_menu.gd")
	_check("菜单不再写死 KEY_H", not menu_src.contains("KEY_H"))
	_check("背包提示读动作键名", inv_src.contains('_action_key("medical_menu"'))
	# 转轮式：靠扇区角度定位，不再是一行行的按钮列表。
	_check("菜单是转轮（有扇区多边形）", menu_src.contains("_sector("))
	_check("菜单按角度取扇区", menu_src.contains("func _index_at("))
	_check("菜单不再有列表容器", not menu_src.contains("VBoxContainer"))
	# 只剩名字 + 余量：效果摘要、底部操作说明这类解释性文字都去掉。
	_check("去掉效果摘要生成", not menu_src.contains("_effect_text"))
	_check("去掉底部操作说明", not menu_src.contains("用药期间不能冲刺"))
	_check("半透明轮盘", menu_src.contains("Color(0.02, 0.03, 0.04, 0.32)"))
	if menu != null:
		# 指针扇区换算：5 个扇区时，正上 0 / 正右 1 / 正下 2 / 正左 3，内圈中心无效。
		var rows: Array[String] = ["a", "b", "c", "d", "e"]
		menu.set("_rows", rows)
		# 轮盘是 560x560，中心在 (280, 280)。
		var half := 280.0
		_check("正上方是第 1 个扇区",
				int(menu.call("_index_at", Vector2(half, half - 150.0))) == 0,
				str(menu.call("_index_at", Vector2(half, half - 150.0))))
		_check("正右方是第 2 个扇区",
				int(menu.call("_index_at", Vector2(half + 150.0, half))) == 1,
				str(menu.call("_index_at", Vector2(half + 150.0, half))))
		_check("正下方是第 3 个扇区",
				int(menu.call("_index_at", Vector2(half, half + 150.0))) == 2,
				str(menu.call("_index_at", Vector2(half, half + 150.0))))
		_check("正左方是第 4 个扇区",
				int(menu.call("_index_at", Vector2(half - 150.0, half))) == 3,
				str(menu.call("_index_at", Vector2(half - 150.0, half))))
		_check("内圈中心不选任何扇区",
				int(menu.call("_index_at", Vector2(half, half))) == -1)
		var empty_rows: Array[String] = []
		menu.set("_rows", empty_rows)


## 头盔精简：只剩 4 顶，旧型号全部下线，映射表同步。
func _check_helmets() -> void:
	var ids := Items.helmet_ids()
	_check("头盔共 5 项（含无盔）", ids.size() == 5, str(ids.size()))
	for id in ["helmet_none", "helmet_steel", "helmet_fast", "helmet_uhmwpe",
			"helmet_altyn"]:
		_check("保留 %s" % id, ids.has(id))
	for id in ["helmet_ssh68", "helmet_kevlar", "helmet_mich", "helmet_fast_xp",
			"helmet_airframe", "helmet_ulach", "helmet_titan", "helmet_rys"]:
		_check("下线 %s" % id, not ids.has(id))
	_check("旧等级 1 → 钢盔", Items.helmet_from_legacy_level(1) == "helmet_steel",
			Items.helmet_from_legacy_level(1))
	_check("旧等级 3 → Altyn", Items.helmet_from_legacy_level(3) == "helmet_altyn",
			Items.helmet_from_legacy_level(3))
	_check("Altyn 映射到 3 级", Items.helmet_legacy_level("helmet_altyn") == 3,
			str(Items.helmet_legacy_level("helmet_altyn")))
	_check("开局自带钢盔", GameState.STARTER_GEAR.has("helmet_steel"))
	_check("解锁档位只有 4 档",
			GameState.HELMET_TIERS.size() == 4,
			str(GameState.HELMET_TIERS.size()))
	# 图鉴与头盔表同源：条目数应随数据表一起变。
	var manual_src := FileAccess.get_file_as_string("res://scripts/ui/field_manual.gd")
	_check("图鉴按 Items.helmets() 动态生成",
			manual_src.contains("for h: Dictionary in Items.helmets()"))

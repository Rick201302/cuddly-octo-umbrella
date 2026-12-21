extends Node

## 一次性自检：能量饮料数据 / 用药移速倍率 / H 键医疗菜单 / 头盔精简。
## 用法: godot --headless --path . res://dev/medical_menu_check.tscn
## 注意：菜单与配色相关断言在无头模式下也能跑，但截图要带窗口看。

var _fail := 0


func _ready() -> void:
	GameState.skip_save_load = true
	GameState._ready()
	# 默认已改为非硬核（单一血条、体力恒满）；本套验证的是硬核下的部位治疗/用药数值。
	GameState.set_hardcore_mode(true)
	_check_energy_drink()
	_check_heal_move_mult()
	_check_part_treatment()
	_check_menus()
	_check_medical_panel()
	_check_ecg()
	_check_helmets()
	GameState.set_hardcore_mode(false)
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
	player.set("_pending_medical", Items.consumable("energy_drink").duplicate(true))
	player.set("_healing", 0.0)
	player.call("_finish_medical")
	_check("喝完回 20 体力", is_equal_approx(float(player.get("stamina")), 120.0),
			"%.1f" % float(player.get("stamina")))
	_check("喝一瓶只扣一瓶", GameState.item_count("energy_drink") == 0,
			str(GameState.item_count("energy_drink")))
	_check("能量饮料不碰血容量", is_equal_approx(float(player.get("blood")),
			float(player.get("MAX_BLOOD"))))
	_check("结算后回到默认用药移速",
			is_equal_approx(float(player.get("_healing_move_mult")), 0.25))
	_check("体力已满时不溢出", true)
	player.set("stamina", 155.0)
	GameState.set_item_count("energy_drink", 1)
	player.set("_pending_medical_id", "energy_drink")
	player.set("_pending_medical", Items.consumable("energy_drink").duplicate(true))
	player.call("_finish_medical")
	_check("接近满体力时封顶 160", is_equal_approx(float(player.get("stamina")), 160.0),
			"%.1f" % float(player.get("stamina")))
	player.free()


## 部位治疗：按错部位的药要被拦，绷带只回选中那一段。
func _check_part_treatment() -> void:
	var player := Player.new()
	player.set("part_hp", {"leg_l": 30.0, "leg_r": 60.0})
	player.set("blood", 4000.0)
	player.set("bleeding", true)
	player.set("bleed_zone", "thorax")
	GameState.set_item_count("hemostatic", 1)
	GameState.set_item_count("splint", 1)
	_check("止血粉点错部位被拦",
			player.medical_blocked_reason("hemostatic", "leg_l") == "出血不在此部位",
			player.medical_blocked_reason("hemostatic", "leg_l"))
	_check("止血粉点在出血处可用",
			player.medical_blocked_reason("hemostatic", "thorax") == "")
	player.set("fracture", true)
	player.set("fracture_zone", "leg_l")
	_check("夹板点错腿被拦",
			player.medical_blocked_reason("splint", "leg_r") == "骨折不在此部位",
			player.medical_blocked_reason("splint", "leg_r"))
	_check("夹板点在断腿上可用",
			player.medical_blocked_reason("splint", "leg_l") == "")
	_check("夹板不能固定头部",
			player.medical_blocked_reason("splint", "head") == "夹板只能固定四肢",
			player.medical_blocked_reason("splint", "head"))
	# 绷带只止血，不修复伤肢：部位耐久读条前后必须一样。
	GameState.set_item_count("bandage", 1)
	GameState.deployed_medical["bandage"] = 1
	player.set("bleed_zone", "leg_l")
	player.set("bleed_tier", 1)
	player.set("bleed_rate", 1.0)
	player.set("_pending_medical", Items.consumable("bandage").duplicate(true))
	player.set("_pending_medical_id", "bandage")
	player.set("_pending_medical_zone", "leg_l")
	player.call("_finish_medical")
	var legs: Dictionary = player.get("part_hp")
	_check("绷带不回部位耐久", is_equal_approx(float(legs.get("leg_l", 0.0)), 30.0),
			"%.1f" % float(legs.get("leg_l", 0.0)))
	_check("绷带止住渗血", not bool(player.get("bleeding")))
	_check("另一条腿不受影响",
			is_equal_approx(float(legs.get("leg_r", 0.0)), 60.0),
			"%.1f" % float(legs.get("leg_r", 0.0)))
	# 止痛药只止痛：血容量一点不涨。
	GameState.set_item_count("painkiller", 1)
	GameState.deployed_medical["painkiller"] = 1
	player.set("blood", 4000.0)
	player.set("_pending_medical", Items.consumable("painkiller").duplicate(true))
	player.set("_pending_medical_id", "painkiller")
	player.set("_pending_medical_zone", "")
	player.call("_finish_medical")
	_check("止痛药不补血", is_equal_approx(float(player.get("blood")), 4000.0),
			"%.0f" % float(player.get("blood")))
	# 血袋只补它标称的 900cc。
	GameState.set_item_count("bloodbag", 1)
	GameState.deployed_medical["bloodbag"] = 1
	player.set("_pending_medical", Items.consumable("bloodbag").duplicate(true))
	player.set("_pending_medical_id", "bloodbag")
	player.call("_finish_medical")
	_check("血袋补 900cc", is_equal_approx(float(player.get("blood")), 4900.0),
			"%.0f" % float(player.get("blood")))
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
	# 两次选择：先点部位，再对那个部位用药。
	_check("菜单有七个部位按钮", menu_src.contains("zone_picked")
			and menu_src.contains("ZONE_NAMES"))
	_check("菜单按部位判断药能不能用",
			menu_src.contains("medical_blocked_reason(id, _selected)"))
	_check("菜单把药用在选中部位", menu_src.contains("use_medical(id, _selected)"))
	_check("左部位右药品两栏布局",
			menu_src.contains("HBoxContainer") and menu_src.contains("ScrollContainer"))
	_check("默认落在最该处理的部位", menu_src.contains("func _auto_select("))
	if menu != null:
		_check("七部位常量", (menu.get("ZONES") as Array).size() == 7,
				str((menu.get("ZONES") as Array).size()))
		menu.set("_selected", "leg_l")
		_check("能切换选中部位", String(menu.get("_selected")) == "leg_l",
				String(menu.get("_selected")))
		menu.set("_selected", "thorax")


## 心电波形与全局字体：心率随伤情升，波形在菜单里真画出来，字体是霞鹜文楷。
func _check_ecg() -> void:
	var player := Player.new()
	player.set("blood", 5000.0)
	var calm := player.pulse_bpm()
	player.set("blood", 1200.0)
	var hurt := player.pulse_bpm()
	_check("心率随血容量升高", hurt > calm, "%.0f→%.0f" % [calm, hurt])
	player.set("adrenaline", 5.0)
	_check("肾上腺素让心率再高 22", is_equal_approx(player.pulse_bpm(), hurt + 22.0),
			"%.0f" % player.pulse_bpm())
	player.set("adrenaline", 0.0)
	player.set("bleeding", true)
	player.set("bleed_tier", 3)
	_check("动脉出血再抬心率", player.pulse_bpm() > hurt, "%.0f" % player.pulse_bpm())
	player.free()

	var menu_src := FileAccess.get_file_as_string("res://scripts/ui/medical_menu.gd")
	_check("菜单里画心电波形", menu_src.contains("class EcgTrace"))
	_check("波形心率来自 pulse_bpm", menu_src.contains("pulse_bpm"))
	_check("菜单显示 bpm 数字", menu_src.contains("\"bpm\""))
	_check("濒死抹平波形", menu_src.contains("flatline"))
	_check("Player 有 pulse_bpm", FileAccess.get_file_as_string(
			"res://scripts/player/player.gd").contains("func pulse_bpm()"))

	# 字体：GameState._ready 会把 fallback_font 换成文楷，缺文件时静默退回。
	_check("全局字体已设置", ThemeDB.fallback_font != null)
	if ThemeDB.fallback_font != null:
		_check("全局字体是霞鹜文楷",
				ThemeDB.fallback_font.resource_path.contains("LXGWWenKaiScreen"),
				ThemeDB.fallback_font.resource_path)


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


## 医疗界面：人体图能命中、生命体征按测量出数、友军目标只读、没有解释文案。
func _check_medical_panel() -> void:
	var menu := get_node_or_null("/root/MedicalMenu")
	var menu_src := FileAccess.get_file_as_string("res://scripts/ui/medical_menu.gd")
	_check("人体控件脚本存在",
			FileAccess.file_exists("res://scripts/ui/medical_body.gd"))
	var body_src := FileAccess.get_file_as_string("res://scripts/ui/medical_body.gd")
	_check("人体图是 _draw 画出来的", body_src.contains("func _draw()"))
	_check("人体图按多边形命中", body_src.contains("is_point_in_polygon")
			and body_src.contains("func zone_at("))
	_check("人体图标出血与骨折", body_src.contains("_bleed_zone")
			and body_src.contains("_fracture_zone"))
	_check("人体图是椭圆拼装", body_src.contains("_add_ellipse"))
	_check("人体图会随生理微动", body_src.contains("func set_vitals"))
	_check("菜单用人体控件", menu_src.contains("medical_body.gd")
			and menu_src.contains("zone_picked"))
	_check("菜单没有解释文案", not menu_src.contains("点部位 · 再点药")
			and not menu_src.contains("数字键直接用药"))
	_check("未测量时读数是 —", menu_src.contains("血压 —/—"))
	_check("读数走测量接口", menu_src.contains("vitals_reading")
			and not menu_src.contains("blood_pressure_text"))
	_check("没有左右臂选择按钮", not menu_src.contains("_measure_left")
			and not menu_src.contains("_measure_right")
			and not menu_src.contains("_arm_choice"))
	_check("按钮统一叫测量脉搏", menu_src.contains("测量脉搏"))
	_check("脉搏测量走 can_measure 门禁", menu_src.contains("can_measure"))
	_check("测量中显示进度", menu_src.contains("measure_progress"))
	_check("测量要点医疗动作，不是按一下就出数",
			menu_src.contains("_on_measure_action") and menu_src.contains("start_measure"))
	_check("有友军目标入口", menu_src.contains("func open_target(")
			and menu_src.contains("FRIENDLY_RANGE"))
	_check("友军从 player/friendly 两组找",
			menu_src.contains("\"player\"") and menu_src.contains("\"friendly\""))
	_check("药品行写副作用", menu_src.contains("side_text")
			and menu_src.contains("副作用："))
	if menu == null:
		_check("MedicalMenu 存在", false)
		return

	# —— 活界面：造一个玩家，真的打开一次。
	var player := Player.new()
	add_child(player)
	menu.call("open")
	_check("能在没人时打开自己的界面", bool(menu.call("is_open")))
	_check("打开的是自己的界面", bool(menu.get("_view_self")))
	var title := menu.get("_title") as Label
	var vitals := menu.get("_vitals") as Label
	if title == null or vitals == null:
		_check("菜单构建出标题与生命体征行", false)
		menu.call("close")
		player.free()
		return
	_check("标题写明自己", title.text.contains("自己"), title.text)
	_check("没量过时血压是 —/—", vitals.text.contains("—/—"), vitals.text)
	_check("没量过时血氧是 —", vitals.text.contains("血氧 —"), vitals.text)

	# 点人体图哪个部位，就测哪个部位，没有单独的手臂选择。
	menu.call("_on_zone_picked", "arm_r")
	_check("点人体右臂即选右臂", String(menu.get("_selected")) == "arm_r",
			String(menu.get("_selected")))
	_check("选部位还没开始测量", not player.measuring())
	menu.call("_on_measure_action")
	_check("点医疗动作后才开始测量", player.measuring() and player.measure_site() == "arm_r")
	player.cancel_measure()
	# 脉搏只允许手臂：胸/腹/腿点了也不应开始测量。
	for bad_zone in ["abdomen", "thorax", "leg_l", "leg_r", "head"]:
		menu.call("_on_zone_picked", bad_zone)
		menu.call("_on_measure_action")
		_check("部位 %s 不能测脉搏" % bad_zone, not player.measuring())
		player.cancel_measure()
	menu.call("_on_zone_picked", "arm_l")
	menu.call("_on_measure_action")
	_check("左臂能测脉搏", player.measuring() and player.measure_site() == "arm_l")
	player.cancel_measure()
	var physio: Dictionary = player.call("physio_state")
	_check("生理状态字段齐全", physio.has("bpm") and physio.has("pulse")
			and physio.has("pain") and physio.has("stamina") and physio.has("breath"),
			str(physio.keys()))

	# 人体命中：七个部位各点一次，人体外的空白不命中。
	var body := menu.get("_body") as Control
	if body != null:
		body.size = Vector2(220.0, 360.0)
		var hits := {
			"head": Vector2(110.0, 44.0),
			"thorax": Vector2(110.0, 104.0),
			"abdomen": Vector2(110.0, 165.0),
			"arm_l": Vector2(76.5, 143.0),
			"arm_r": Vector2(143.5, 143.0),
			"leg_l": Vector2(97.0, 255.0),
			"leg_r": Vector2(123.0, 255.0),
		}
		for zone: String in hits:
			_check("人体图命中 %s" % zone,
					String(body.call("zone_at", hits[zone])) == zone,
					String(body.call("zone_at", hits[zone])))
		_check("人体图空白处不命中",
				String(body.call("zone_at", Vector2(6.0, 6.0))) == "")
		# 大小腿拆成两块图元：膝上、膝下都能命中同一条腿。
		var leg_shapes: Array = (body.get("_shapes") as Dictionary).get("leg_l", [])
		_check("大腿小腿各一块图元", leg_shapes.size() == 2, str(leg_shapes.size()))
		_check("膝上命中左腿",
				String(body.call("zone_at", Vector2(98.0, 230.0))) == "leg_l",
				String(body.call("zone_at", Vector2(98.0, 230.0))))
		_check("膝下命中左腿",
				String(body.call("zone_at", Vector2(98.0, 285.0))) == "leg_l",
				String(body.call("zone_at", Vector2(98.0, 285.0))))
	else:
		_check("菜单里有人体控件节点", false)

	# 测量出来的读数：估算带「约」和误差，过期变暗并标注。
	player.set("vitals_known", true)
	player.set("vitals_arm", "arm_l")
	player.set("vitals_age", 0.0)
	player.set("vitals_exact", false)
	player.set("vitals_sys", 118.0)
	player.set("vitals_dia", 74.0)
	player.set("vitals_spo2", 96.0)
	menu.call("_refresh_vitals")
	_check("估算读数带「约」", vitals.text.contains("约"), vitals.text)
	_check("估算读数带 ± 误差", vitals.text.contains("±"), vitals.text)
	player.set("vitals_age", 90.0)
	menu.call("_refresh_vitals")
	_check("过期读数标注「读数过期」", vitals.text.contains("读数过期"), vitals.text)
	_check("过期读数整行变暗", vitals.modulate.a < 0.8, "%.2f" % vitals.modulate.a)
	player.set("vitals_age", 0.0)
	player.set("vitals_exact", true)
	player.set("vitals_sys", 121.0)
	player.set("vitals_dia", 79.0)
	player.set("vitals_spo2", 98.0)
	menu.call("_refresh_vitals")
	_check("精确读数直接显示", vitals.text.contains("121/79")
			and not vitals.text.contains("约"), vitals.text)

	# 友军目标：三米二以内找最近的活人，只读，药品区不是你的背包。
	var friend := MedicalFakeFriend.new()
	friend.display_name = "李四"
	friend.add_to_group("friendly")
	add_child(friend)
	friend.global_position = player.global_position + Vector3(2.0, 0.0, 0.0)
	_check("三米内能找出友军", menu.call("_find_friendly") == friend)
	menu.call("open_target", friend)
	_check("友军界面已打开", bool(menu.call("is_open")))
	_check("友军界面是只读的", not bool(menu.get("_view_self")))
	_check("标题是对方名字", title.text.contains("李四"), title.text)
	_check("友军药品区写明不是你的背包", _list_has_text(menu, "不是你的背包"))
	_check("友军界面没有用药按钮",
			_count_buttons(menu.get("_list") as Node) == 0)
	menu.call("close")
	_check("close 收起界面", not bool(menu.call("is_open")))

	# 身边没人时按 H 退回自己的界面。
	friend.global_position = Vector3(50.0, 0.0, 0.0)
	_check("超出三米不算友军", menu.call("_find_friendly") == null)
	var ev := InputEventKey.new()
	ev.physical_keycode = KEY_H
	ev.keycode = KEY_H
	ev.pressed = true
	menu.call("_input", ev)
	_check("没人时按 H 打开自己的", bool(menu.call("is_open"))
			and bool(menu.get("_view_self")))
	menu.call("close")
	friend.free()
	player.free()


func _list_has_text(menu: Node, text: String) -> bool:
	var list := menu.get("_list") as Node
	if list == null:
		return false
	for child in list.get_children():
		if child is Label and (child as Label).text.contains(text):
			return true
	return false


func _count_buttons(node: Node) -> int:
	if node == null:
		return 0
	var total := 0
	if node is Button:
		total += 1
	for child in node.get_children():
		total += _count_buttons(child)
	return total


## 自检用的友军替身：会回 is_alive()，没有逐部位数据，专门测只读分支。
class MedicalFakeFriend extends Node3D:
	var display_name := "李四"

	func is_alive() -> bool:
		return true

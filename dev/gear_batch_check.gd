extends Node

## 一次性自检：医疗携带容量/重量/倍率 + 内置配装。
## 用法: godot --headless --path . res://dev/gear_batch_check.tscn

var _fail := 0


func _ready() -> void:
	GameState.skip_save_load = true
	GameState._ready()
	_check_medical()
	_check_presets()
	print("BATCH: 失败=%d" % _fail)
	get_tree().quit(0 if _fail == 0 else 1)


func _check(label: String, ok: bool) -> void:
	if not ok:
		_fail += 1
	print("%s %s" % ["OK " if ok else "失败", label])


func _check_medical() -> void:
	GameState.set_rig("rig_none")
	_check("无胸挂容量 14", GameState.max_medical_carry() == 14)
	GameState.set_rig("rig_light")
	_check("轻型胸挂容量 32", GameState.max_medical_carry() == 32)
	GameState.set_rig("rig_heavy")
	_check("重型胸挂容量 56", GameState.max_medical_carry() == 56)
	_check("急救包占 3", GameState.medical_carry_size("medkit") == 3)
	_check("血袋占 4", GameState.medical_carry_size("bloodbag") == 4)
	_check("绷带占 1", GameState.medical_carry_size("bandage") == 1)

	GameState.set_rig("rig_light")
	for id in GameState.MEDICAL_IDS:
		GameState.deployed_medical[id] = 0
	_check("初始占用 0", GameState.medical_carry_used() == 0)
	_check("能带 3 个急救包", GameState.set_medical_count("medkit", 3))
	_check("占用 9", GameState.medical_carry_used() == 9)
	_check("急救包还能再塞 2 个", GameState.can_take_medical("medkit", 2))
	GameState.set_medical_count("medkit", 10)
	_check("10 个急救包占 30", GameState.medical_carry_used() == 30)
	_check("第 11 个急救包塞不下", not GameState.can_take_medical("medkit"))
	_check("还能塞 2 条绷带", GameState.can_take_medical("bandage", 2))
	_check("3 条绷带塞不下", not GameState.can_take_medical("bandage", 3))
	GameState.set_medical_count("bandage", 5)
	_check("容量封顶后绷带只加到 2",
			int(GameState.deployed_medical.get("bandage", 0)) == 2)
	_check("总占用不超容量", GameState.medical_carry_used() <= GameState.max_medical_carry())

	var weight_full := GameState.medical_carry_weight()
	GameState.deployed_medical["bandage"] = 0
	var weight_less := GameState.medical_carry_weight()
	_check("拿掉绷带重量下降", weight_full > weight_less)
	_check("满负重倍率 < 1", GameState.medical_load_mult() < 1.0)
	for id in GameState.MEDICAL_IDS:
		GameState.deployed_medical[id] = 0
	_check("空包倍率 1.0", is_equal_approx(GameState.medical_load_mult(), 1.0))


func _check_presets() -> void:
	var names := GameState.list_loadout_presets()
	_check("内置配装至少 4 套", names.size() >= 4)
	var builtin := "突击 · 均衡"
	_check("内置名字在列表里", builtin in names)
	_check("识别为内置", GameState.is_builtin_preset(builtin))
	_check("内置不可删除", not GameState.delete_loadout_preset(builtin))
	_check("内置不可重命名", not GameState.rename_loadout_preset(builtin, "随便改"))
	_check("内置不可同名覆盖", not GameState.save_loadout_preset({}, builtin))
	var weapons := GameState.load_loadout_preset(builtin)
	_check("内置能读出来", not weapons.is_empty())
	_check("读出的主武器是 ar15", String(weapons.get("large1", "")) == "ar15")
	_check("读取后医疗已铺开", GameState.medical_carry_used() > 0)
	var light := GameState.load_loadout_preset("轻装 · 侦察")
	_check("另一套能读", String(light.get("large1", "")) == "smg")
	_check("轻装用了夜视", GameState.equipped_device == "nvg_standard")

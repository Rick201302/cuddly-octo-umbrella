extends Node3D

## P320 / 沙漠之鹰数据与部署台二级菜单探针。
## 断言三件事：两把枪的数据真进了表、.50 AE 口径弹药齐全、
## 部署台每个一级分页的二级菜单都能切且内容非空。

## 后坐力模型没有 class_name，只能按路径 preload。
const RecoilModelScript = preload("res://scripts/weapons/recoil_model.gd")

var _fails := 0


func _check(label: String, ok: bool, detail := "") -> void:
	if ok:
		print("PISTOL: %s OK %s" % [label, detail])
	else:
		_fails += 1
		print("PISTOL: %s 失败 %s" % [label, detail])


func _finish() -> void:
	print("PISTOL: 失败=%d" % _fails)
	get_tree().quit(1 if _fails > 0 else 0)


func _ready() -> void:
	# 看门狗：脚本中途报错时 Godot 不会自己退出，headless 进程会挂住。
	var guard := get_tree().create_timer(20.0)
	guard.timeout.connect(func() -> void:
		print("PISTOL: 看门狗超时，进程未自行退出")
		get_tree().quit(2))
	GameState.skip_save_load = true
	_check_weapons()
	_check_ammo()
	_check_recoil()
	_check_deploy_tabs()
	_finish()


func _check_weapons() -> void:
	var p320 := WeaponDefs.by_id("p320")
	var deagle := WeaponDefs.by_id("deagle")
	_check("P320 在武器表里", p320 != null)
	_check("沙漠之鹰在武器表里", deagle != null)
	if p320 == null or deagle == null:
		return
	_check("P320 是手枪位", p320.slot == "sidearm", p320.slot)
	_check("沙漠之鹰是手枪位", deagle.slot == "sidearm", deagle.slot)
	_check("P320 弹匣 17 发", p320.mag_size == 17, str(p320.mag_size))
	_check("P320 备弹 102 发", p320.reserve == 102, str(p320.reserve))
	_check("沙漠之鹰弹匣 7 发", deagle.mag_size == 7, str(deagle.mag_size))
	_check("沙漠之鹰半自动", deagle.firing_mode == "semi", deagle.firing_mode)
	_check("P320 用 9mm", p320.caliber_id == "9mm", p320.caliber_id)
	_check("沙漠之鹰用 .50 AE", deagle.caliber_id == "50ae", deagle.caliber_id)
	_check("P320 机瞄高度 0.060", is_equal_approx(p320.sight_height, 0.060),
		str(p320.sight_height))
	_check("沙漠之鹰机瞄高度 0.060", is_equal_approx(deagle.sight_height, 0.060),
		str(deagle.sight_height))
	# 展示伤害 = 口径基础伤害 × 缩放：9mm 35 × 1.44、.50 AE 68 × 1.0
	_check("P320 展示伤害 50.4", is_equal_approx(p320.damage, 50.4), str(p320.damage))
	_check("沙漠之鹰展示伤害 68", is_equal_approx(deagle.damage, 68.0), str(deagle.damage))
	_check("两把枪价格不同", p320.price == 1200 and deagle.price == 2600,
		"%d / %d" % [p320.price, deagle.price])
	# 枪模必须能建出来，并且有枪口标记与军绿材质。
	for def: WeaponDef in [p320, deagle]:
		var model: Node3D = WeaponModel.build(def)
		add_child(model)
		var muzzle := model.get_node_or_null("Muzzle") as Marker3D
		_check("%s 有枪口标记" % def.id, muzzle != null)
		_check("%s 枪模有网格" % def.id,
			not model.find_children("*", "MeshInstance3D", true, false).is_empty())
		if def.id == "deagle":
			_check("沙漠之鹰有军绿套筒", _has_material(model, Color(0.255, 0.286, 0.170)))
		model.queue_free()


func _has_material(node: Node, albedo: Color) -> bool:
	for raw in node.find_children("*", "MeshInstance3D", true, false):
		var mi := raw as MeshInstance3D
		var mat := mi.material_override as StandardMaterial3D
		if mat == null:
			continue
		if mat.albedo_color.is_equal_approx(albedo):
			return true
	return false


func _check_ammo() -> void:
	_check(".50 AE 口径伤害 68", is_equal_approx(Items.caliber_damage("50ae"), 68.0),
		str(Items.caliber_damage("50ae")))
	_check(".50 AE 口径名 .50 AE", String(Items.CALIBER_LABELS.get("50ae", "")) == ".50 AE",
		String(Items.CALIBER_LABELS.get("50ae", "")))
	var defs: Array = Items.ammo_for_caliber("50ae")
	_check(".50 AE 有 3 种弹药", defs.size() == 3, str(defs.size()))
	_check("沙漠之鹰默认弹药", Items.default_ammo_for_caliber("50ae") == "ammo_50ae_fmj",
		Items.default_ammo_for_caliber("50ae"))


func _check_recoil() -> void:
	var model = RecoilModelScript
	_check("P320 枪重 0.84kg", is_equal_approx(model.gun_mass(WeaponDefs.by_id("p320")), 0.84),
		str(model.gun_mass(WeaponDefs.by_id("p320"))))
	_check("沙漠之鹰枪重 1.9kg", is_equal_approx(model.gun_mass(WeaponDefs.by_id("deagle")), 1.90),
		str(model.gun_mass(WeaponDefs.by_id("deagle"))))
	var deagle_impulse: float = model.impulse(WeaponDefs.by_id("deagle"))
	var p320_impulse: float = model.impulse(WeaponDefs.by_id("p320"))
	_check("沙漠之鹰冲量大于 P320", deagle_impulse > p320_impulse,
		"%.2f / %.2f" % [deagle_impulse, p320_impulse])


func _check_deploy_tabs() -> void:
	var ds: CanvasLayer = load("res://scripts/ui/deploy_screen.gd").new()
	add_child(ds)
	ds.call("_build")
	_check("默认分页是武器", String(ds.get("_tab")) == "weapons", String(ds.get("_tab")))
	_check("默认二级菜单是主武器 1", String(ds.call("_current_subtab")) == "large1",
		String(ds.call("_current_subtab")))
	var expected := {
		"mission": ["modes", "world"],
		"weapons": ["large1", "large2", "sidearm"],
		"gear": ["optics", "protection", "carry"],
		"supplies": ["throwables", "medical"],
		"purchase": ["weapons", "attachments", "medical", "throwables", "supports", "gear", "devices"],
	}
	for tab_id in expected.keys():
		ds.call("_set_tab", tab_id)
		var row := ds.get("_subtab_row") as HBoxContainer
		var ids: Array = expected[tab_id]
		_check("%s 页二级菜单条可见" % tab_id, row != null and row.visible)
		_check("%s 页二级菜单按钮数" % tab_id, row != null and row.get_child_count() == ids.size(),
			"%d / %d" % [row.get_child_count() if row != null else -1, ids.size()])
		for sub in ids:
			ds.call("_set_subtab", sub)
			var cur := String(ds.call("_current_subtab"))
			var content := ds.get("_content") as VBoxContainer
			_check("%s/%s 切换生效" % [tab_id, sub], cur == sub, cur)
			_check("%s/%s 有内容" % [tab_id, sub],
				content != null and content.get_child_count() > 0,
				str(content.get_child_count() if content != null else -1))
	# 配装页没有二级菜单：整条要隐藏。
	ds.call("_set_tab", "presets")
	var row2 := ds.get("_subtab_row") as HBoxContainer
	_check("配装页隐藏二级菜单条", row2 != null and not row2.visible)
	ds.queue_free()

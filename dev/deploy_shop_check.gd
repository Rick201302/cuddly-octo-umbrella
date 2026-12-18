extends Node3D

## 部署台「购买」页探针：确认弹窗拦截、成交后扣款、装备页不能直接买，
## 以及军械库三段门禁（升级树解锁 → 花钱买断 → 部署费照收）。

var _fails := 0


func _check(label: String, ok: bool, detail := "") -> void:
	if ok:
		print("SHOP: %s OK %s" % [label, detail])
	else:
		_fails += 1
		print("SHOP: %s 失败 %s" % [label, detail])


func _ready() -> void:
	GameState.skip_save_load = true
	GameState.economy_enabled = true
	GameState.credits = 5000
	GameState.owned_devices.clear()
	# 探针会把买断结果写进 user:// 存档，上一次跑完 marker_ir 就已经是"已拥有"了；
	# 每次开跑先重置回初始状态（只有烟雾弹默认拥有），否则扣款断言必然假失败。
	GameState.owned_supports.clear()
	GameState.owned_supports["marker_smoke"] = true
	# 军械库同样重置成新档：三把开局枪 + 两种医疗，其余全部锁着。
	GameState.unlock_all = false
	GameState.training_range = false
	GameState.owned_weapons.clear()
	GameState.owned_medical.clear()
	GameState.owned_throwables.clear()
	GameState.owned_gear.clear()
	GameState.profile.unlocked.clear()
	var ds: CanvasLayer = load("res://scripts/ui/deploy_screen.gd").new()
	add_child(ds)

	_check("删除旧的直购入口", not ds.has_method("_on_buy_attachment") and not ds.has_method("_on_buy_support"))

	# 购买页按二级菜单分段（武器 / 配件 / 医疗 / 投掷物 / 标记弹 / 光学），逐段建出来数商品
	var shop_buttons := 0
	for group in ["weapons", "devices", "supports", "attachments", "medical", "throwables", "gear"]:
		var page := VBoxContainer.new()
		ds._build_purchase_tab(page, group)
		shop_buttons += _buttons_in(page).size()
		page.free()
	_check("购买页列出商品", shop_buttons >= 70, "%d 个购买按钮" % shop_buttons)

	# 开局门禁：只有三把破枪，付费瞄具/投掷物/医疗全锁
	_check("开局只有三把枪",
		GameState.weapon_available("ar15") and GameState.weapon_available("smg") \
			and GameState.weapon_available("pistol"),
		"ar15=%s smg=%s pistol=%s" % [
			GameState.weapon_available("ar15"), GameState.weapon_available("smg"),
			GameState.weapon_available("pistol")])
	_check("大部分枪锁着", not GameState.weapon_available("akm") and not GameState.weapon_available("m24"))
	_check("开局机瞄", String(GameState.DEFAULT_OPTICS.get("ar15", "")) == "iron_ar",
		String(GameState.DEFAULT_OPTICS.get("ar15", "")))
	_check("开局无投掷物", not GameState.throwable_available("grenade") and not GameState.throwable_available("smoke"))
	_check("开局医疗很少",
		GameState.medical_available("bandage") and not GameState.medical_available("hemostatic"),
		"bandage=%s hemostatic=%s" % [
			GameState.medical_available("bandage"), GameState.medical_available("hemostatic")])

	# 三段门禁：没解锁买不了，解锁后要花钱买断，买断后部署费照收
	_check("未解锁的枪买不了", not GameState.buy_weapon("akm") and GameState.credits == 5000,
		"资金 %d" % GameState.credits)
	# akm 的升级树节点叫 gun_akm（gun_ak74 是 AK-74 的节点）。
	GameState.profile.unlocked.append("gun_akm")
	var weapon_before := GameState.credits
	ds.call("_purchase_weapon", "akm")
	_check("武器先弹确认", ds.get("_confirm_layer") != null)
	ds.call("_confirm_purchase", "weapon", "akm", "AKM", 4900)
	_check("武器确认后扣款", GameState.credits == weapon_before - 4900,
		"资金 %d" % GameState.credits)
	_check("武器买断生效", GameState.weapon_owned("akm"))
	_check("部署费取消后枪不再收整备费", GameState.weapon_deploy_fee("akm") == 0,
		"整备 ¥%d" % GameState.weapon_deploy_fee("akm"))
	GameState.credits = 5000

	# 出厂付费镜没买断就退回机瞄
	GameState.call("_set_slot", "ar15", "optic", "scope4x")
	GameState.ensure_weapon_optic("ar15")
	_check("未买断的镜退回机瞄", GameState.effective_optic("ar15") == "iron_ar",
		GameState.effective_optic("ar15"))

	# 携带标记弹与备用瞄具都计入部署费
	GameState.set_support_carry(2)
	_check("部署费取消后标记弹不再收携带费", GameState.support_carry_deploy_fee() == 0,
		"¥%d" % GameState.support_carry_deploy_fee())
	GameState.carried_optics.clear()
	GameState.carried_optics.append("reddot_micro")
	_check("部署费取消后备用瞄具不再收整备费", GameState.carried_optic_deploy_fee() == 0,
		"¥%d" % GameState.carried_optic_deploy_fee())
	GameState.carried_optics.clear()

	# 训练场全解锁
	GameState.training_range = true
	_check("训练场全解锁",
		GameState.weapon_available("m24") and GameState.throwable_available("grenade"),
		"m24=%s grenade=%s" % [GameState.weapon_available("m24"),
			GameState.throwable_available("grenade")])
	GameState.training_range = false

	# 未解锁的光学设备在装备页是禁用态
	var gear := VBoxContainer.new()
	ds.call("_build_device_section", gear)
	# 前 5 个是设备，最后一个是「不佩戴」。
	var dev_buttons := _buttons_in(gear)
	var unowned_disabled := dev_buttons.size() == 6
	for i in range(mini(5, dev_buttons.size())):
		if not dev_buttons[i].disabled:
			unowned_disabled = false
	_check("装备页设备未解锁不可点", unowned_disabled, "%d 个按钮" % dev_buttons.size())

	# 支援标记弹同理：每种一行，行首是名称按钮（禁用），后面是携带量 −/+。
	var sup := VBoxContainer.new()
	ds.call("_build_support_marker_section", sup)
	var marker_rows := 0
	var sup_locked := true
	for child in sup.get_children():
		if not (child is HBoxContainer):
			continue
		var name_button: Variant = child.get_child(0)
		if not (name_button is Button):
			continue
		marker_rows += 1
		if not (name_button as Button).disabled:
			sup_locked = false
	sup_locked = sup_locked and marker_rows == GameState.SUPPORT_PRICES.size()
	_check("装备页标记弹不可直购", sup_locked, "%d 行" % marker_rows)

	# 确认弹窗：未确认前不扣钱
	GameState.profile.unlocked.append("sup_ir")
	var before := GameState.credits
	ds.call("_purchase_support", "marker_ir")
	_check("点击购买先弹确认", ds.get("_confirm_layer") != null)
	_check("确认前不扣款", GameState.credits == before, "资金 %d" % GameState.credits)
	ds.call("_close_confirm")
	_check("取消后关闭弹窗", ds.get("_confirm_layer") == null)
	_check("取消后不扣款", GameState.credits == before)

	# 确认后才成交
	ds.call("_confirm_purchase", "support", "marker_ir", "导弹标记弹（红外）", 1800)
	_check("确认后扣款", GameState.credits == before - 1800, "资金 %d" % GameState.credits)
	_check("确认后解锁", GameState.support_owned("marker_ir"))

	# 老存档：买过但升级树没点 —— 既不能用也不能投（否则开局白拿标记弹）。
	GameState.profile.unlocked.erase("sup_ir")
	_check("老存档未点树不能用标记弹",
		GameState.support_owned("marker_ir") and not GameState.support_available("marker_ir"))
	GameState.profile.unlocked.append("sup_ir")

	# 护甲与装具同样三段门禁：开局三件自带，其余要树 + 买断
	_check("开局装具三件可用",
		GameState.gear_available("carrier_light") \
			and GameState.gear_available("plate_composite_1") \
			and GameState.gear_available("helmet_steel"),
		"%s %s %s" % [GameState.gear_available("carrier_light"),
			GameState.gear_available("plate_composite_1"),
			GameState.gear_available("helmet_steel")])
	_check("高级装具开局锁着",
		not GameState.gear_available("carrier_heavy") \
			and not GameState.gear_available("helmet_altyn") \
			and not GameState.gear_available("plate_ceramic_4"))
	_check("未解锁装具买不了",
		not GameState.buy_gear("helmet_altyn") and GameState.credits == before - 1800,
		"资金 %d" % GameState.credits)
	GameState.profile.unlocked.append("gear_helmet_t4")
	GameState.credits = 6000
	var gear_before := GameState.credits
	ds.call("_purchase_gear", "helmet_altyn")
	_check("装具先弹确认", ds.get("_confirm_layer") != null)
	ds.call("_confirm_purchase", "gear", "helmet_altyn", "Altyn", 4600)
	_check("装具确认后扣款", GameState.credits == gear_before - 4600,
		"资金 %d" % GameState.credits)
	_check("装具买断生效", GameState.gear_available("helmet_altyn"))
	_check("部署费取消后装具不再收整备费", GameState.gear_deploy_fee(4600) == 0,
		"整备 ¥%d" % GameState.gear_deploy_fee(4600))

	# 资金不足：不弹窗，只给提示
	GameState.credits = 100
	ds.call("_purchase_device", "thermal")
	_check("资金不足不弹窗", ds.get("_confirm_layer") == null)
	_check("资金不足给提示", String(ds.get("_purchase_hint")).contains("资金不足"))

	# 修改器一键解锁
	GameState.debug_unlock_everything()
	_check("修改器解锁全部",
		GameState.profile.has("gun_fal") and GameState.weapon_owned("m24") \
			and GameState.medical_owned("adrenaline")
			and GameState.throwable_owned("grenade")
			and GameState.gear_available("helmet_altyn")
			and GameState.support_available("marker_heli"))

	print("SHOP: 失败=%d" % _fails)
	get_tree().quit(1 if _fails > 0 else 0)


func _buttons_in(root: Node) -> Array[Button]:
	var found: Array[Button] = []
	for child in root.get_children():
		if child is Button:
			found.append(child)
		found.append_array(_buttons_in(child))
	return found

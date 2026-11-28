extends Node

## 真实后坐力自检：逐把枪按「弹头动量 → 自由后坐能量 → 抬枪角」核对数值。
##
## 断言：
##   1) 二十把枪在 CARTRIDGES / GUN_MASS 两张表里都有条目（不允许落回默认值）；
##   2) 每把枪单发抬枪角有限且落在 0.8°~12° 的可玩区间；
##   3) 物理排序成立：AW50 > Benelli > MK14/SVD/FAL > AKM > M4A1 > MP7；
##   4) 同弹更重的枪抬枪更小（M249 5.56 < M4A1 5.56）；
##   5) 举镜抬枪小于腰射；热弹（Mk318 ×1.25）比标准弹（M855 ×0.95）更顶肩；
##   6) 霰弹枪一发的冲量按 9 颗弹丸叠加。
##
## 用法: godot --headless --path . res://dev/recoil_check.tscn

const Recoil := preload("res://scripts/weapons/recoil_model.gd")

var failures := 0


func _ready() -> void:
	var defs := WeaponDefs.all()
	if defs.size() != 20:
		_fail("武器数量错误 (%d)" % defs.size())

	print("RECOIL: id           枪重  冲量   自由能   腰射    举镜   水平比")
	for def in defs:
		var mass := Recoil.gun_mass(def)
		var j := Recoil.impulse(def)
		var e := Recoil.free_energy(def)
		var hip := Recoil.pitch_deg(def, 1.0) * Recoil.HIP_GAIN
		var ads := Recoil.pitch_deg(def, 1.0) * Recoil.ADS_GAIN
		print("RECOIL: %-11s %5.2f %6.2f %7.2f %6.2f° %6.2f° %6.2f" % [
			def.id, mass, j, e, hip, ads, Recoil.yaw_ratio(def)])

		# 1) 数据表覆盖
		if Recoil.cartridge(def).is_empty():
			_fail("%s 口径 %s 没有弹道参数" % [def.id, def.caliber_id])
		if not Recoil.GUN_MASS.has(def.id):
			_fail("%s 没有枪重" % def.id)
		# 2) 可玩区间
		if not is_finite(hip) or hip < 0.8 or hip > 12.0:
			_fail("%s 腰射抬枪 %.2f° 越界" % [def.id, hip])
		# 5) 举镜更稳
		if ads >= hip:
			_fail("%s 举镜抬枪不小于腰射" % def.id)

	_check_ordering(defs)
	_check_ammo()
	_check_shotgun()

	if failures == 0:
		print("RECOIL: 失败=0")
	else:
		push_error("RECOIL: 失败=%d" % failures)
	get_tree().quit(0 if failures == 0 else 1)


func _pitch(id: String) -> float:
	var def := WeaponDefs.by_id(id)
	if def == null:
		_fail("找不到武器 %s" % id)
		return 0.0
	return Recoil.pitch_deg(def, 1.0) * Recoil.HIP_GAIN


func _check_ordering(_defs: Array) -> void:
	# 3) 口径 + 枪重共同决定的物理排序。数值来自 recoil_model.gd 的表，
	# 只要有人改弹头质量/枪重导致排序翻转，这里立刻红。
	# SCAR-L 与 HK416 同为 5.56 + 3.6kg，抬枪角完全相等，所以这里是"不递减"而不是严格递增。
	var chain := ["mp7", "m249", "smg", "ak74", "scar_l", "hk416", "ar15", "g36c",
		"ump45", "pistol", "rpk", "glock17", "akm", "m110", "m1911", "dmr",
		"fal", "svd", "m4s90", "m24"]
	var prev := -1.0
	for id in chain:
		var p := _pitch(id)
		if p < prev - 0.001:
			_fail("抬枪排序错误：%s %.2f° 不大于上一档 %.2f°" % [id, p, prev])
		prev = p
	# 4) 同弹更重：M249(8.5kg) 与 M4A1(3.4kg) 同打 5.56，抬枪必须更小。
	if _pitch("m249") >= _pitch("ar15"):
		_fail("M249 抬枪没有低于 M4A1（枪重没起作用）")


func _check_ammo() -> void:
	# 5) 弹种冲量：Mk318 伤害倍率 1.25、M855 0.95，热弹必须更顶肩。
	var ar15 := WeaponDefs.by_id("ar15")
	if ar15 == null:
		_fail("找不到 ar15")
		return
	var std := Recoil.pitch_deg(ar15, sqrt(0.95))
	var hot := Recoil.pitch_deg(ar15, sqrt(1.25))
	if hot <= std:
		_fail("热弹抬枪没有高于标准弹 (%.2f vs %.2f)" % [hot, std])
	else:
		print("RECOIL: 弹种差异 OK (M855 %.2f° < Mk318 %.2f°)" % [std, hot])


func _check_shotgun() -> void:
	# 6) 霰弹枪 9 颗弹丸必须全部计入冲量：单颗 5.56 弹头的动量远小于 9 颗鹿弹。
	var shot := WeaponDefs.by_id("m4s90")
	if shot == null:
		_fail("找不到 m4s90")
		return
	var one_pellet := float(Recoil.CARTRIDGES["12ga"]["mass_g"]) / 1000.0 \
		* float(Recoil.CARTRIDGES["12ga"]["velocity"]) * float(Recoil.CARTRIDGES["12ga"]["gas"])
	if Recoil.impulse(shot) < one_pellet * 8.0:
		_fail("霰弹冲量没有按 9 颗弹丸叠加 (%.2f)" % Recoil.impulse(shot))
	else:
		print("RECOIL: 霰弹叠加 OK (冲量 %.2f N·s)" % Recoil.impulse(shot))


func _fail(msg: String) -> void:
	failures += 1
	push_error("RECOIL: " + msg)

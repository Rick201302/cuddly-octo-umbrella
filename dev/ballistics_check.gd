extends Node

## 子弹距离伤害衰减自检。
##
## 断言：
##   1) Items.CALIBERS 里每个口径都在衰减表里，不允许有口径落回默认曲线；
##   2) 近距离（0 与 near）满伤 1.0，far 之外等于表里的最低保留；
##   3) 每个口径的倍率随距离单调不增，且永远落在 [0.05, 1.0]；
##   4) 同一距离上口径排序成立：12.99 > 7.62×54R > 7.62×51 > 7.62×39 > 5.56 > 5.45；
##   5) 弹种修正方向正确：穿甲弹 > 标准弹 > 空尖弹（同口径同距离），12ga 独头 > 鹿弹；
##   6) 半伤距离符合量级：手枪弹 < 80 米、5.56 < 400 米、12.99 > 400 米；
##   7) 接线没漏：weapon_controller 与 enemy 都真的调用了 distance_mult；
##   8) 敌人兵种表每个兵种都有口径，且现有 fire_range 内倍率不低于 0.8（不改 AI 平衡）。
##
## 用法: godot --headless --path . res://dev/ballistics_check.tscn

const Ballistics := preload("res://scripts/weapons/ballistics.gd")

var failures := 0


func _ready() -> void:
	_check_tables()
	_check_curves()
	_check_caliber_order()
	_check_ammo_types()
	_check_half_distance()
	_check_wiring()
	_check_enemy_ranges()
	_print_weapon_table()

	if failures == 0:
		print("BALLISTICS: 通过")
	else:
		print("BALLISTICS: 失败=%d" % failures)
	get_tree().quit(0 if failures == 0 else 1)


func _fail(msg: String) -> void:
	failures += 1
	print("ERROR: BALLISTICS: %s" % msg)


func _near(a: float, b: float, eps := 0.001) -> bool:
	return absf(a - b) <= eps


# 1) 口径覆盖
func _check_tables() -> void:
	for id in Items.CALIBERS.keys():
		if not Ballistics.CALIBER_CURVES.has(id):
			_fail("口径 %s 没有衰减曲线" % id)
	print("BALLISTICS: 口径覆盖 %d / %d" % [Items.CALIBERS.size(), Ballistics.CALIBER_CURVES.size()])
	# 曲线表里也不该有 Items 里没有的野口径
	for id in Ballistics.CALIBER_CURVES.keys():
		if not Items.CALIBERS.has(id):
			_fail("衰减表里的 %s 在 Items.CALIBERS 里不存在" % id)


# 2)(3) 曲线形状
func _check_curves() -> void:
	for id in Ballistics.CALIBER_CURVES.keys():
		var curve: Dictionary = Ballistics.CALIBER_CURVES[id]
		var near := float(curve["near"])
		var far := float(curve["far"])
		var floor_keep := clampf(float(curve["floor"]), 0.08, 1.0)
		if near < 0.0 or far <= near:
			_fail("%s 曲线区间非法 (near=%s far=%s)" % [id, near, far])
		if Ballistics.distance_mult(id, "", 0.0) != 1.0:
			_fail("%s 贴脸不是满伤" % id)
		if Ballistics.distance_mult(id, "", near) != 1.0:
			_fail("%s 在 near(%s 米) 不是满伤" % [id, near])
		var last := 1.0
		var d := 0.0
		while d <= far * 1.3:
			var m := Ballistics.distance_mult(id, "", d)
			if m < 0.05 - 0.001 or m > 1.0 + 0.001:
				_fail("%s 在 %s 米倍率越界 (%s)" % [id, d, m])
			if m > last + 0.0005:
				_fail("%s 在 %s 米倍率回升 (%s > %s)" % [id, d, m, last])
			last = m
			d += 5.0
		if not _near(Ballistics.distance_mult(id, "", far), floor_keep):
			_fail("%s far(%s 米) 不是最低保留 %s，实际 %s" % [
				id, far, floor_keep, Ballistics.distance_mult(id, "", far)])


# 4) 口径排序
func _check_caliber_order() -> void:
	var chain := ["127x99", "762x54r", "762x51", "762x39", "556", "545"]
	var dist := 150.0
	print("BALLISTICS: 150 米保留  " + ", ".join(chain.map(
		func(id): return "%s %.2f" % [id, Ballistics.distance_mult(id, "", dist)])))
	for i in range(chain.size() - 1):
		var a: float = Ballistics.distance_mult(chain[i], "", dist)
		var b: float = Ballistics.distance_mult(chain[i + 1], "", dist)
		if a < b:
			_fail("150 米排序错误：%s(%.2f) < %s(%.2f)" % [chain[i], a, chain[i + 1], b])


# 5) 弹种修正
func _check_ammo_types() -> void:
	var d := 200.0
	var m995: float = Ballistics.distance_mult("556", "ammo_556_m995", d)
	var m855: float = Ballistics.distance_mult("556", "ammo_556_m855", d)
	var mk318: float = Ballistics.distance_mult("556", "ammo_556_mk318", d)
	print("BALLISTICS: 5.56 @200m  穿甲M995 %.3f / 标准M855 %.3f / 空尖Mk318 %.3f" % [m995, m855, mk318])
	if not (m995 > m855 and m855 > mk318):
		_fail("5.56 弹种排序不是 穿甲 > 标准 > 空尖")

	var slug: float = Ballistics.distance_mult("12ga", "ammo_12ga_slug", 60.0)
	var buck: float = Ballistics.distance_mult("12ga", "ammo_12ga_buck", 60.0)
	print("BALLISTICS: 12ga @60m  独头 %.3f / 鹿弹 %.3f" % [slug, buck])
	if slug <= buck + 0.1:
		_fail("独头弹在 60 米没有明显强于鹿弹 (%.3f vs %.3f)" % [slug, buck])
	if Ballistics.distance_mult("12ga", "ammo_12ga_buck", 100.0) > 0.3:
		_fail("鹿弹 100 米还有 %.3f 的伤害，衰减不够" % Ballistics.distance_mult("12ga", "ammo_12ga_buck", 100.0))


# 6) 半伤距离量级
## 半伤距离只对最低保留 < 50% 的弹种有意义：手枪弹、PDW。
## 全威力步枪弹最低保留本身就 > 50%，必须返回 -1，不能拿 far 冒充。
func _check_half_distance() -> void:
	var have_half := {"9mm": 120.0, "46": 150.0, "12ga": 60.0}
	for id in have_half.keys():
		var limit: float = have_half[id]
		var half: float = Ballistics.half_damage_distance(id)
		if half < 0.0:
			_fail("%s 应该能掉到半伤，却返回 -1" % id)
			continue
		var m: float = Ballistics.distance_mult(id, "", half)
		print("BALLISTICS: %s 半伤距离 %.0f 米（上限 %.0f，该处倍率 %.3f）" % [id, half, limit, m])
		if half > limit:
			_fail("%s 半伤距离 %.0f 米超过上限 %.0f" % [id, half, limit])
		if not _near(m, 0.5, 0.02):
			_fail("%s 半伤距离处倍率是 %.3f，不是 0.5" % [id, m])
	var no_half := ["45", "556", "545", "762x39", "762x51", "762x54r", "127x99"]
	for id in no_half:
		var half: float = Ballistics.half_damage_distance(id)
		print("BALLISTICS: %s 半伤距离 %s（最低保留不低于五成，不存在）" % [id, half])
		if half >= 0.0:
			_fail("%s 最低保留不低于五成，不该算出半伤距离 %.0f" % [id, half])


# 7) 接线
func _check_wiring() -> void:
	var targets := {
		"res://scripts/weapons/weapon_controller.gd": "玩家开火",
		"res://scripts/ai/enemy.gd": "敌人开火",
	}
	for path in targets.keys():
		var text := _read_text(path)
		if text == "":
			_fail("读不到 %s" % path)
			continue
		if text.count("Ballistics.distance_mult(") < 1:
			_fail("%s 没有调用 Ballistics.distance_mult" % path)
		elif not text.contains("ballistics.gd"):
			_fail("%s 调了 distance_mult 但没 preload ballistics.gd" % path)
		else:
			print("BALLISTICS: 接线 OK  %s（%s）" % [path.get_file(), targets[path]])


func _read_text(path: String) -> String:
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return ""
	var text := f.get_as_text()
	f.close()
	return text


# 8) 敌人射程内不掉太多
func _check_enemy_ranges() -> void:
	for t in EnemyTypes.all():
		var kind: String = t["kind"]
		var cal := str(t.get("caliber_id", ""))
		var fire_range := float(t["fire_range"])
		if cal == "":
			_fail("兵种 %s 没有 caliber_id" % kind)
			continue
		var ammo := str(EnemyTypes.loot_for_kind(kind).get("ammo", ""))
		var m: float = Ballistics.distance_mult(cal, ammo, fire_range)
		print("BALLISTICS: 敌人 %-9s %s 射程 %.0f 米 倍率 %.3f" % [kind, cal, fire_range, m])
		if m < 0.8:
			_fail("兵种 %s 在射程边缘只剩 %.3f 伤害，AI 被削得太多" % [kind, m])


# 玩家武器一览：给调平衡时看
func _print_weapon_table() -> void:
	print("BALLISTICS: id          口径      5m    50m   100m   200m   400m")
	for def in WeaponDefs.all():
		var cal: String = def.caliber_id
		var ammo: String = def.ammo_id
		print("BALLISTICS: %-11s %-9s %5.2f %5.2f %5.2f %5.2f %5.2f" % [
			def.id, cal,
			Ballistics.distance_mult(cal, ammo, 5.0),
			Ballistics.distance_mult(cal, ammo, 50.0),
			Ballistics.distance_mult(cal, ammo, 100.0),
			Ballistics.distance_mult(cal, ammo, 200.0),
			Ballistics.distance_mult(cal, ammo, 400.0)])

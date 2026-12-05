extends Node3D

## 制退器代价自检（headless）：
##   ① 三件制退/补偿器枪口件的 flash_mult 都抬到 >= 1.30，三室制退器最高
##   ② 消焰器 / 消音器（flash_mult <= 0.3）完全不吃爆风眩光
##   ③ Items.flash_glare 只按"超出原厂的量"算，峰值 0.34 —— 白天也糊视线
##   ④ Items.flash_dust 让制退器掀起更大的扬尘
##   ⑤ 武器实例：装三室制退器时 muzzle_glare() 到峰值、flash_multiplier() 抬到 1.6
##   ⑥ HUD 有眩光层与衰减函数（不然前四条都只是数据，画面上没有）
## 用法: godot --headless --path . res://dev/muzzle_penalty_check.tscn

const PlayerScript := preload("res://scripts/player/player.gd")
const HudScript := preload("res://scripts/ui/hud.gd")

var _player: CharacterBody3D
var _fail := 0


func _ready() -> void:
	GameState.skip_save_load = true
	GameState._ready()
	var watchdog := Timer.new()
	watchdog.wait_time = 25.0
	watchdog.one_shot = true
	add_child(watchdog)
	watchdog.timeout.connect(func() -> void:
		print("MUZZLE: 超时失败")
		get_tree().quit(2))
	watchdog.start()
	_check_data()
	_check_formulas()
	_check_hud()
	await _check_weapon()
	print("MUZZLE: 失败=%d" % _fail)
	get_tree().quit(0 if _fail == 0 else 1)


func _check(label: String, ok: bool, detail: String) -> void:
	if not ok:
		_fail += 1
	print("MUZZLE: %s %s（%s）" % ["OK " if ok else "失败", label, detail])


func _flash(id: String) -> float:
	return float(Items.attachment(id).get("flash_mult", 1.0))


func _check_data() -> void:
	var comp := _flash("compensator")
	var brake := _flash("muzzle_brake")
	var light := _flash("comp_light")
	_check("SFMB 制退器枪口焰 >= 1.6", comp >= 1.6, "×%.2f" % comp)
	_check("三室制退器枪口焰 >= 2.1", brake >= 2.1, "×%.2f" % brake)
	_check("轻型补偿器枪口焰 >= 1.3", light >= 1.3, "×%.2f" % light)
	_check("三室制退器焰光最大", brake > comp and comp > light, "%.2f > %.2f > %.2f" % [brake, comp, light])
	# 消焰器那一档必须还是"看不出来"，不然等于把三种枪口拉平。
	for raw_id in ["flash_hider", "muzzle_flash_hd", "suppressor", "muzzle_supp_heavy"]:
		var id := String(raw_id)
		_check("%s 仍是压焰装置" % id, _flash(id) <= 0.3, "×%.2f" % _flash(id))


func _check_formulas() -> void:
	_check("原厂枪口没有眩光", is_zero_approx(Items.flash_glare(1.0)), "glare=0")
	_check("消焰器没有眩光", is_zero_approx(Items.flash_glare(0.28)), "glare=0")
	_check("消音器没有眩光", is_zero_approx(Items.flash_glare(0.0)), "glare=0")
	var brake_glare := Items.flash_glare(2.1)
	_check("三室制退器眩光到峰值", is_equal_approx(brake_glare, 0.34), "遮白 %d%%" % int(round(brake_glare * 100.0)))
	_check("眩光随倍数单调上升",
		Items.flash_glare(1.3) < Items.flash_glare(1.6)
			and Items.flash_glare(1.6) < Items.flash_glare(2.1),
		"%.2f < %.2f < %.2f" % [Items.flash_glare(1.3), Items.flash_glare(1.6), brake_glare])
	_check("眩光有上限，不会整屏全白", Items.flash_glare(99.0) <= 0.34, "%.2f" % Items.flash_glare(99.0))
	_check("扬尘：制退器比原厂更大",
		Items.flash_dust(2.1) > Items.flash_dust(1.0) and Items.flash_dust(1.6) > Items.flash_dust(1.0),
		"%.2f / %.2f / %.2f" % [Items.flash_dust(2.1), Items.flash_dust(1.6), Items.flash_dust(1.0)])
	_check("扬尘：消音器仍然是小组烟",
		Items.flash_dust(0.0) < 0.5 and is_equal_approx(Items.flash_dust(0.0), 0.35),
		"%.2f" % Items.flash_dust(0.0))


## 眩光必须有地方画：光有数值没层等于没代价。
func _check_hud() -> void:
	# 只 new 不挂树：不触发 _ready，就不会去建 UI / 绑玩家，但方法表还在。
	var hud = HudScript.new()
	var found_decay: bool = hud.has_method("_update_muzzle_glare")
	_check("HUD 有眩光衰减函数", found_decay, "_update_muzzle_glare")
	hud.free()


func _check_weapon() -> void:
	_player = PlayerScript.new()
	_player.name = "MuzzleTestPlayer"
	add_child(_player)
	await get_tree().physics_frame
	await get_tree().physics_frame
	var w = _player.weapon
	if w == null or w.def == null:
		_check("武器实例就绪", false, "player.weapon == null")
		return
	var gun := String(w.def.id)

	GameState.force_attachment(gun, "muzzle", "muzzle_brake")
	_check("装三室制退器后焰光倍率 2.1", is_equal_approx(w.flash_multiplier(), 1.6),
		"实例 %.2f（钳到 1.6，AI 暴露距离上限）" % w.flash_multiplier())
	_check("装三室制退器后眩光到峰值", is_equal_approx(w.muzzle_glare(), 0.34),
		"%.2f" % w.muzzle_glare())

	GameState.force_attachment(gun, "muzzle", "suppressor")
	_check("装消音器后眩光归零", is_zero_approx(w.muzzle_glare()), "%.2f" % w.muzzle_glare())
	_check("装消音器后焰光倍率 0", is_zero_approx(w.flash_multiplier()), "%.2f" % w.flash_multiplier())

	GameState.force_attachment(gun, "muzzle", "none")
	_check("原厂枪口没有眩光", is_zero_approx(w.muzzle_glare()), "%.2f" % w.muzzle_glare())
	_check("原厂枪口焰倍率 1.0", is_equal_approx(w.flash_multiplier(), 1.0), "%.2f" % w.flash_multiplier())

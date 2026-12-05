extends Node3D

## 新增医疗与支援参数的回归探针：
##   ① 止血带：读条 2 秒（比止血粉 6 秒短）、彻底止血、肢体锁定 4 秒（禁冲刺 / 移速 0.85 / 禁开火）
##   ② 吗啡：7 秒无痛窗口（疼痛不再累加）、40 分钟窗口内第 3 支 → 心动过速 → 倒地并清零
##   ③ 烟雾迫击炮：半径与寿命扩大
##   ④ 轻型导弹：杀伤半径扩大，爆炸球视觉半径 == 伤害半径
## 用法: godot --headless --path . res://dev/medical_new_check.tscn

const PlayerScript := preload("res://scripts/player/player.gd")
const GrenadeScript := preload("res://scripts/combat/grenade.gd")

var _player: CharacterBody3D
var _fails := 0


func _ready() -> void:
	GameState.skip_save_load = true
	var watchdog := Timer.new()
	watchdog.wait_time = 25.0
	watchdog.one_shot = true
	add_child(watchdog)
	watchdog.timeout.connect(func() -> void:
		print("MEDNEW: 超时失败")
		get_tree().quit(2))

	_check_items()
	_check_support_consts()
	await _check_player_effects()

	print("MEDNEW: 失败=%d" % _fails)
	get_tree().quit(1 if _fails > 0 else 0)


func _check(name: String, ok: bool, detail: String) -> void:
	print("MEDNEW: %s %s（%s）" % ["OK " if ok else "FAIL", name, detail])
	if not ok:
		_fails += 1


func _check_items() -> void:
	var hemo := Items.consumable("hemostatic")
	var tour := Items.consumable("tourniquet")
	var mor := Items.consumable("morphine")
	_check("止血带存在", not tour.is_empty(), "id=tourniquet")
	_check("止血带读条 2 秒 / 止血粉 6 秒",
		is_equal_approx(float(tour.get("use_time", 0.0)), 2.0)
			and is_equal_approx(float(hemo.get("use_time", 0.0)), 6.0),
		"止血带 %.1f 秒 / 止血粉 %.1f 秒" % [float(tour.get("use_time", 0.0)), float(hemo.get("use_time", 0.0))])
	_check("止血带比止血粉快",
		float(tour.get("use_time", 0.0)) < float(hemo.get("use_time", 0.0)),
		"%.1f 秒 < %.1f 秒" % [float(tour.get("use_time", 0.0)), float(hemo.get("use_time", 0.0))])
	_check("止血带彻底止血", float(tour.get("bleed_stop_ratio", 0.0)) >= 1.0, "ratio=1.0")
	_check("止血带肢体锁定 4 秒", is_equal_approx(float(tour.get("limb_lock", 0.0)), 4.0),
		"limb_lock=%.1f" % float(tour.get("limb_lock", 0.0)))
	_check("吗啡存在且 7 秒无痛", not mor.is_empty() and is_equal_approx(float(mor.get("pain_block", 0.0)), 7.0),
		"pain_block=%.1f" % float(mor.get("pain_block", 0.0)))
	_check("军械库已登记两种新医疗",
		GameState.MEDICAL_IDS.has("tourniquet") and GameState.MEDICAL_IDS.has("morphine")
			and GameState.deployed_medical.has("tourniquet") and GameState.deployed_medical.has("morphine"),
		"MEDICAL_IDS=%d 项" % GameState.MEDICAL_IDS.size())
	_check("升级树有对应节点",
		not GameState.profile.unlock_node_for("consumable", "tourniquet").is_empty()
			and not GameState.profile.unlock_node_for("consumable", "morphine").is_empty(),
		"consumable/tourniquet + consumable/morphine")


func _check_support_consts() -> void:
	_check("迫击炮烟半径扩大", Support.MORTAR_SMOKE_RADIUS >= 14.0,
		"%.1f 米（原 9）" % Support.MORTAR_SMOKE_RADIUS)
	_check("迫击炮烟更持久", Support.MORTAR_SMOKE_LIFETIME >= 60.0,
		"%.0f 秒（原 35）" % Support.MORTAR_SMOKE_LIFETIME)
	_check("导弹杀伤半径扩大", Support.MISSILE_RADIUS >= 24.0,
		"%.1f 米（原 16）" % Support.MISSILE_RADIUS)
	_check("AI 躲避圈不小于杀伤圈", float(Support.INCOMING_RADIUS["missile"]) >= Support.MISSILE_RADIUS,
		"AI %.0f 米" % float(Support.INCOMING_RADIUS["missile"]))
	var g = GrenadeScript.new()
	g.blast_visual_radius = Support.MISSILE_RADIUS
	_check("爆炸球视觉半径 == 伤害半径",
		is_equal_approx(g.blast_visual_scale() * 3.2, Support.MISSILE_RADIUS),
		"缩放 %.2f 倍 → %.1f 米" % [g.blast_visual_scale(), g.blast_visual_scale() * 3.2])
	var plain = GrenadeScript.new()
	_check("普通手雷保持原观感", is_equal_approx(plain.blast_visual_scale(), 1.0),
		"默认 3.2 米")
	plain.free()
	g.free()


func _check_player_effects() -> void:
	GameState.set_item_count("tourniquet", 5)
	GameState.set_item_count("morphine", 5)
	_player = PlayerScript.new()
	_player.name = "MedTestPlayer"
	add_child(_player)
	await get_tree().physics_frame
	await get_tree().physics_frame

	# ---- 止血带 ----
	_player.bleeding = true
	_player.bleed_rate = 2.0
	var started: bool = _player.use_medical("tourniquet")
	_finish_now()
	_check("止血带能使用并止血", started and not _player.bleeding, "bleeding=false")
	_check("止血带锁住肢体 4 秒", is_equal_approx(_player.limb_lock, 4.0),
		"limb_lock=%.1f 秒" % _player.limb_lock)
	_check("锁定期间不能冲刺", _player.sprint_blocked(), "sprint_blocked=true")
	_check("锁定期间移速 0.85", is_equal_approx(_player.limb_speed_mult(), 0.85),
		"x%.2f" % _player.limb_speed_mult())
	_player._update_limb_lock(4.05)
	_check("4 秒后解锁", not _player.sprint_blocked() and is_equal_approx(_player.limb_speed_mult(), 1.0),
		"limb_lock=0")

	# ---- 吗啡：7 秒无痛 ----
	_player.pain = 80.0
	var used: bool = _player.use_medical("morphine")
	_finish_now()
	_check("吗啡清空疼痛并开 7 秒窗口",
		used and is_zero_approx(_player.pain) and is_equal_approx(_player.pain_block, 7.0),
		"pain=0 pain_block=%.1f" % _player.pain_block)
	_player._apply_fall_damage(10.0)
	_check("窗口内受伤不再涨疼", is_zero_approx(_player.pain), "pain=%.2f" % _player.pain)
	_check("已记 1 支", _player.morphine_doses() == 1 and not _player.morphine_overdosing(),
		"doses=%d" % _player.morphine_doses())
	_player._update_pain_block(7.1)
	_check("7 秒后窗口关闭", not _player.pain_blocked(), "pain_block=0")

	# ---- 第 2 支：还没过量 ----
	_use_morphine()
	_check("第 2 支仍不过量", _player.morphine_doses() == 2 and not _player.morphine_overdosing(),
		"doses=%d" % _player.morphine_doses())

	# ---- 第 3 支：过量 → 倒地 ----
	_use_morphine()
	_check("第 3 支进入过量", _player.morphine_overdosing(), "心动过速中")
	# 过量期间再打针必须被拒绝：否则倒计时被重新拉满，越打越不倒。
	var doses_before: int = _player.morphine_doses()
	var re_dosed: bool = _player.use_medical("morphine")
	_check("过量期间不能再打吗啡",
		not re_dosed and not _player.healing and _player.morphine_doses() == doses_before,
		"返回 %s，计数仍 %d" % [str(re_dosed), _player.morphine_doses()])
	_player._update_morphine(PlayerScript.MORPHINE_OD_TIME + 0.1)
	_check("过量结束倒地并清零计数",
		_player.downed and _player.morphine_doses() == 0,
		"downed=true doses=%d" % _player.morphine_doses())

	# ---- 40 分钟窗口：老记录要先被清掉 ----
	_player._leave_downed()
	var old := Time.get_ticks_msec() - PlayerScript.MORPHINE_WINDOW_MSEC - 60000
	var stale: Array[int] = [old, old]
	_player._morphine_hits = stale
	_player._register_morphine_dose()
	_check("超过 40 分钟的旧剂量不累计",
		_player.morphine_doses() == 1 and not _player.morphine_overdosing(),
		"doses=%d" % _player.morphine_doses())


func _use_morphine() -> void:
	_player.pain = 0.0
	_player.use_medical("morphine")
	_finish_now()


## 把读条直接推到结束，避免探针等 5 秒。
func _finish_now() -> void:
	_player._healing = 0.01
	_player._update_healing(1.0)

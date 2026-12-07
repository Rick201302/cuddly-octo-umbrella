extends Node
## 生涯累计 / 100 杀保底 / 手枪瞄具白名单 / 特殊枪固定配件 的自检。

var _failed := 0


func _ready() -> void:
	GameState.skip_save_load = true
	await get_tree().process_frame

	_check_career()
	_check_special_drop()
	_check_pistol_optics()
	_check_special_attachments()

	print("CAREER: 失败=%d" % _failed)
	get_tree().quit(0 if _failed == 0 else 1)


func _expect(label: String, ok: bool, actual: Variant = null) -> void:
	if ok:
		return
	_failed += 1
	print("CAREER: 失败 %s（%s）" % [label, str(actual)])


func _check_career() -> void:
	GameState.career_kills = 0
	GameState.career_kills_taliban = 0
	GameState.career_kills_blackfox = 0
	GameState.career_best_distance = 0.0
	GameState.career_by_weapon = {}
	GameState.career_maps = {}

	GameState.record_kill("taliban", "ar15", 120.0)
	GameState.record_kill("blackfox", "ar15", 40.0)
	GameState.record_kill("irregular", "hk416", 8.0)

	_expect("总击杀=3", GameState.career_kills == 3, GameState.career_kills)
	_expect("塔利班=1", GameState.career_kills_taliban == 1, GameState.career_kills_taliban)
	_expect("黑杰克=1", GameState.career_kills_blackfox == 1, GameState.career_kills_blackfox)
	_expect("最远=120", is_equal_approx(GameState.career_best_distance, 120.0), GameState.career_best_distance)
	_expect("枪械 m4a1=2", int(GameState.career_by_weapon.get("ar15", 0)) == 2, GameState.career_by_weapon)

	var ranking: Array = GameState.career_weapon_ranking(5)
	_expect("排行首位 m4a1", not ranking.is_empty() and String(ranking[0].get("name", "")) == "M4A1",
			ranking)
	var fav: Dictionary = GameState.career_favorite_weapon()
	_expect("最常用 M4A1", String(fav.get("name", "")) == "M4A1", fav)

	GameState.record_map_play("ruined_medium")
	GameState.record_map_win("ruined_medium")
	var rec: Dictionary = GameState.career_maps.get("ruined_medium", {})
	_expect("地图 1 局 1 胜", int(rec.get("plays", 0)) == 1 and int(rec.get("wins", 0)) == 1, rec)


func _check_special_drop() -> void:
	GameState.special_kill_progress = {"taliban": 0, "blackfox": 0}
	GameState.special_drop_pending = false
	for i in 99:
		GameState.record_kill("taliban", "ar15", 5.0)
	_expect("99 杀不掷骰", int(GameState.special_kill_progress.get("taliban", 0)) == 99, GameState.special_kill_progress)

	GameState.record_kill("taliban", "ar15", 5.0)
	_expect("满 100 归零", int(GameState.special_kill_progress.get("taliban", 0)) == 0, GameState.special_kill_progress)

	GameState.special_drop_pending = true
	var dropped := GameState.take_pending_special_drop()
	_expect("保底取出非空", dropped != "", dropped)
	_expect("取后清空", not GameState.special_drop_pending, GameState.special_drop_pending)
	_expect("取出的是特殊枪", WeaponDefs.is_special(dropped), dropped)


func _check_pistol_optics() -> void:
	_expect("手枪拒 4x", not Items.attachment_allowed("scope4x", "p320", "optic"), Items.attachment_allowed("scope4x", "p320", "optic"))
	_expect("手枪拒热像", not Items.attachment_allowed("thermal", "p320", "optic"), "")
	_expect("手枪收红点", Items.attachment_allowed("reddot_micro", "p320", "optic"), "")
	_expect("手枪收机瞄", Items.attachment_allowed("iron_pistol", "p320", "optic"), "")
	_expect("步枪收 4x", Items.attachment_allowed("scope4x", "ar15", "optic"), "")


func _check_special_attachments() -> void:
	_expect("hk416x 枪口固定", GameState.get_attachment("hk416x", "muzzle") == "muzzle_supp_heavy",
			GameState.get_attachment("hk416x", "muzzle"))
	_expect("hk416x 不能改配件", not GameState.equip_attachment("hk416x", "muzzle", "suppressor"), "")
	_expect("普通枪可改配件", Items.attachment_allowed("suppressor", "ar15", "muzzle"), "")
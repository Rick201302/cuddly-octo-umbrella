extends Node

## 结算面板"下一局配装"自检（headless）。
## 断言：面板改配件只写 GameState.next_round_attachments，不碰当前配装
## （attachments_by_weapon 是当前局的枪，也是存档默认），且重建后能读回改过的值。
## 跑法：godot --headless --path <项目> res://dev/round_panel_probe.tscn

const PanelScript := preload("res://scripts/ui/round_result.gd")

var fails: int = 0


func _ready() -> void:
	print("ROUNDPANEL: 开始")
	GameState.attachments_by_weapon = {}
	GameState.next_round_attachments = {}
	# 面板只允许选已拥有的配件；探针里先把它标成已拥有（equipped_attachments 是 Array[String]）。
	if not GameState.equipped_attachments.has("compensator"):
		GameState.equipped_attachments.append("compensator")
	# 先给当前配装一个配件，确认面板不会把它顶掉。
	GameState.attachments_by_weapon["ar15"] = {"muzzle": "flash_hider", "grip": "vertical"}
	var before := (GameState.attachments_by_weapon["ar15"] as Dictionary).duplicate(true)

	var panel: Control = PanelScript.new()
	add_child(panel)
	var payload := {
		"round_index": 1,
		"winner_id": 1,
		"winner_slot": 0,
		"team_wins": {"slot_0": 1, "slot_1": 0},
		"target_wins": 3,
		"round_scores": {},
		"deadline_unix_msec": int(Time.get_unix_time_from_system() * 1000.0) + 10000,
		"match_over": false,
	}
	panel.show_result(payload, "slot_0")
	_check("面板已弹出", panel.is_inside_tree())

	var ok: bool = panel._apply_round_attachment("ar15", "muzzle", "compensator")
	_check("改配件返回成功", ok)
	var covered: Dictionary = GameState.next_round_attachments.get("ar15", {})
	_check("覆盖写进 next_round_attachments", String(covered.get("muzzle", "")) == "compensator")
	_check("当前配装没被面板改掉",
		(GameState.attachments_by_weapon["ar15"] as Dictionary) == before)
	_check("面板显示读的是覆盖值", panel._round_attachment("ar15", "muzzle") == "compensator")
	_check("没改的槽仍读当前配装", panel._round_attachment("ar15", "grip") == "vertical")

	# 卸下：写空串覆盖，同样不该动当前配装。
	ok = panel._apply_round_attachment("ar15", "muzzle", "")
	_check("卸下返回成功", ok)
	covered = GameState.next_round_attachments.get("ar15", {})
	_check("卸下写成空串覆盖", covered.has("muzzle") and String(covered["muzzle"]) == "")
	_check("卸下也没动当前配装",
		(GameState.attachments_by_weapon["ar15"] as Dictionary) == before)

	# 非法配件要被拒，且不产生覆盖。
	var bad: bool = panel._apply_round_attachment("ar15", "muzzle", "no_such_attachment")
	_check("非法配件被拒", not bad)

	# 覆盖只在"带上的枪"里保留：同步配装时换成 hk416，ar15 的覆盖应被裁掉。
	panel._slot_weapon_ids = {"large1": "hk416", "large2": "", "sidearm": ""}
	panel._sync_contract_arrays()
	_check("换枪后裁剪旧枪覆盖", not (GameState.next_round_attachments as Dictionary).has("ar15"))

	panel.queue_free()
	print("ROUNDPANEL: 失败=%d" % fails)
	if fails == 0:
		print("ROUNDPANEL: 通过")
	get_tree().quit(1 if fails > 0 else 0)


func _check(name: String, ok: bool) -> void:
	if ok:
		print("ROUNDPANEL: OK  ", name)
	else:
		fails += 1
		print("ROUNDPANEL: FAIL ", name)

extends Node

## 配装预设往返自检：散装弹药、背包携带瞄具、佩戴的光学设备、支援携带枚数
## 这几个"容易漏存"的字段能不能存下来再原样读回去，以及同名检测与重命名。
## 用法: godot --headless --path . res://dev/preset_probe.tscn

var _fails := 0


func _ready() -> void:
	GameState.skip_save_load = true
	# 瞄具按"已购买"处理，否则 sanitize 会把携带列表清空。
	if not "scope4x" in GameState.equipped_attachments:
		GameState.equipped_attachments.append("scope4x")
	GameState.owned_devices["nvg_standard"] = true

	var kits := {"large1": "akm", "large2": "smg", "sidearm": "pistol"}
	# 保存前铺一套特征值
	GameState.set_rig("rig_heavy")
	GameState.set_support_carry(3)
	GameState.set_equipped_device("nvg_standard")
	GameState.carried_optics.clear()
	GameState.carried_optics.append("scope4x")
	GameState.ammo_per_slot["large1"] = {
		"type": "ammo_556_m855", "magazines": 4, "loose": 120,
	}
	for id in GameState.THROWABLE_IDS:
		GameState.deployed_throwables[id] = 0
	GameState.deployed_throwables["grenade"] = 4
	GameState.deployed_throwables["smoke"] = 2

	var ok := GameState.save_loadout_preset(kits, "探针甲")
	_check(ok, "保存返回 true")
	# 清空预设里"探针乙"残留，避免同名冲突干扰
	GameState.delete_loadout_preset("探针乙")
	GameState.delete_loadout_preset("探针丙")

	# 打乱成完全不同的状态，再读回来
	GameState.set_rig("rig_none")
	GameState.set_support_carry(0)
	GameState.set_equipped_device("")
	GameState.carried_optics.clear()
	GameState.ammo_per_slot["large1"] = {
		"type": "ammo_556_m855", "magazines": 1, "loose": 0,
	}
	for id in GameState.THROWABLE_IDS:
		GameState.deployed_throwables[id] = 0

	var kit := GameState.load_loadout_preset("探针甲")
	_check(String(kit.get("large1", "")) == "akm", "武器位读回 akm")
	_check(GameState.rig_id == "rig_heavy", "胸挂读回 rig_heavy")
	_check(GameState.support_carry_total() == 3, "支援携带枚数读回 3（实际 %d）" % GameState.support_carry_total())
	_check(GameState.carried_optics.size() == 1 \
			and String(GameState.carried_optics[0]) == "scope4x", "携带瞄具读回 scope4x")
	_check(GameState.equipped_device == "nvg_standard", "光学设备读回 nvg_standard")
	var cfg: Dictionary = GameState.ammo_per_slot.get("large1", {})
	_check(int(cfg.get("magazines", 0)) == 4, "弹匣数读回 4")
	_check(int(cfg.get("loose", 0)) == 120, "散装弹药读回 120（实际 %d）" % int(cfg.get("loose", 0)))
	_check(int(GameState.deployed_throwables.get("grenade", 0)) == 4, "手雷读回 4")
	_check(int(GameState.deployed_throwables.get("smoke", 0)) == 2, "烟雾弹读回 2")

	# 同名检测：卡片上的"保存"靠它决定弹不弹覆盖提示
	_check(GameState.has_loadout_preset_named("探针甲"), "同名检测命中")
	_check(not GameState.has_loadout_preset_named("不存在的配装"), "同名检测不误报")

	# 重命名
	_check(GameState.rename_loadout_preset("探针甲", "探针乙"), "重命名成功")
	_check(not GameState.has_loadout_preset_named("探针甲"), "旧名字已消失")
	_check(GameState.has_loadout_preset_named("探针乙"), "新名字已出现")
	_check(not GameState.rename_loadout_preset("探针乙", "探针乙"), "改成同名被拒")
	GameState.save_loadout_preset(kits, "探针丙")
	_check(not GameState.rename_loadout_preset("探针乙", "探针丙"), "改成已存在的名字被拒")

	# 清理测试文件，别把探针数据留给玩家
	GameState.delete_loadout_preset("探针乙")
	GameState.delete_loadout_preset("探针丙")

	print("PRESET: 失败=%d" % _fails)
	get_tree().quit(1 if _fails > 0 else 0)


func _check(cond: bool, what: String) -> void:
	if cond:
		print("PRESET: OK   %s" % what)
	else:
		_fails += 1
		push_error("PRESET: 失败 %s" % what)

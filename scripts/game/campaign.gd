class_name Campaign
extends RefCounted

## 战役进度与章节数据。只做“选哪一关、锁没锁、通关了没”，
## 具体地图/派系/配装由 GameState.start_campaign_chapter() 钉进本局字段。
## 存档单独放 user://campaign.cfg，和 profile.cfg 分开：删进度不影响升级树。

const MissionDefsScript := preload("res://scripts/game/mission_defs.gd")

const ProgressStoreScript := preload("res://scripts/game/progress_store.gd")

const DlcManagerScript := preload("res://scripts/game/dlc_manager.gd")

## 按存档槽分开存：换槽就是另一套进度。
func _path() -> String:
	return ProgressStoreScript.path_for("campaign")

## 技能点已并入美金：全通奖励不再发点，折算进现金（5 点 × $2,000）。
const REWARD_POINTS := 0
const REWARD_CREDITS := 10000 + 5 * 2000

## 章节列表：优先用启用的 DLC（原版战役已打包成 res://dlc/core_campaign）。
## 一个 DLC 都没启用时退回内置四章，保证游戏永远能玩。
func _chapter_list() -> Array:
	DlcManagerScript.ensure_loaded()
	var dlc: Array = DlcManagerScript.chapters()
	if not dlc.is_empty():
		return dlc
	return CHAPTERS


## 四章顺序解锁。地图只用现有可用瓦片图，第 4 章用远郊长街。
## loadout 里的 id 全部来自 Items/WeaponDefs；ammo 的 type 是真实弹种 id。
const CHAPTERS := [
	{
		"id": "01",
		"name": "入城",
		"subtitle": "清出一条进入废弃城区的通路，取走联络名单。",
		"map_id": "ruined",
		"map_size": "small",
		"time_mode": "day",
		"night": false,
		"faction": "bandit",
		"enemy_count": 6,
		"objectives": ["clear_area", "intel"],
		"extraction": true,
		"boss": false,
		"allies": 2,
		"reward_points": 1,
		"reward_credits": 1500,
		"loadout": {
			"slots": {"large1": "ar15", "sidearm": "pistol"},
			"ammo": {
				"large1": {"type": "ammo_556_m855", "magazines": 4, "loose": 0},
				"sidearm": {"type": "ammo_9mm_fmj", "magazines": 3, "loose": 0},
			},
			"carrier": "carrier_light",
			"plate_material": "composite",
			"plate_level": 2,
			"helmet": "helmet_steel",
			"mask": "mask_none",
			"headset": "headset_none",
			"rig": "rig_light",
			"device": "",
			"attachments": {},
			"medical": {"medkit": 1, "bandage": 2},
			"throwables": {"smoke": 1},
			"support_carry": 0,
		},
		"tips": [
			{"at": 3.0, "text": "走到前面的掩体后。"},
			{"at": 18.0, "text": "举镜打掉 3 个靶。"},
			{"at": 38.0, "text": "弹匣空了按 R。"},
			{"at": 62.0, "text": "靠近情报点，按住 F。"},
		],
	},
	{
		"id": "02",
		"name": "断电",
		"subtitle": "夜里摸进城区腹地，炸掉配电站与无线电台。",
		"map_id": "ruined",
		"map_size": "large",
		"time_mode": "night",
		"night": true,
		"faction": "irregular",
		"enemy_count": 16,
		"objectives": ["sabotage_grid", "destroy_radio"],
		"extraction": true,
		"boss": false,
		"reward_points": 1,
		"reward_credits": 2250,
		"loadout": {
			"slots": {"large1": "smg", "sidearm": "pistol"},
			"ammo": {
				"large1": {"type": "ammo_9mm_fmj", "magazines": 4, "loose": 0},
				"sidearm": {"type": "ammo_9mm_fmj", "magazines": 3, "loose": 0},
			},
			"carrier": "carrier_light",
			"plate_material": "steel",
			"plate_level": 2,
			"helmet": "helmet_steel",
			"mask": "mask_none",
			"headset": "headset_none",
			"rig": "rig_light",
			"device": "nvg_standard",
			"attachments": {},
			"medical": {"medkit": 1, "bandage": 2, "hemostatic": 1},
			"throwables": {"smoke": 2, "flash": 1},
			"support_carry": 0,
		},
		"tips": [
			{"at": 3.0, "text": "按 N 打开夜视仪；再按一次关闭。"},
			{"at": 40.0, "text": "对着设备按住 F 安放炸药，安放时别被打断。"},
		],
	},
	{
		"id": "03",
		"name": "求救",
		"subtitle": "救出被扣在公寓里的人质，守住楼道等接应。",
		"map_id": "district",
		"map_size": "medium",
		"time_mode": "day",
		"night": false,
		"faction": "taliban",
		"enemy_count": 10,
		"objectives": ["rescue", "defend"],
		"extraction": true,
		"boss": false,
		"reward_points": 1,
		"reward_credits": 2750,
		"loadout": {
			"slots": {"large1": "ar15", "sidearm": "pistol"},
			"ammo": {
				"large1": {"type": "ammo_556_m855", "magazines": 4, "loose": 0},
				"sidearm": {"type": "ammo_9mm_fmj", "magazines": 3, "loose": 0},
			},
			"carrier": "carrier_assault",
			"plate_material": "composite",
			"plate_level": 2,
			"helmet": "helmet_fast",
			"mask": "mask_none",
			"headset": "headset_none",
			"rig": "rig_light",
			"device": "",
			"attachments": {},
			"medical": {"medkit": 1, "bandage": 2, "hemostatic": 1},
			"throwables": {"smoke": 2, "flash": 1},
			"support_carry": 0,
		},
		"tips": [
			{"at": 3.0, "text": "按 Tab，用医疗包或绷带。"},
			{"at": 55.0, "text": "回到圈里，计时才会走。"},
		],
	},
	{
		"id": "04",
		"name": "清算",
		"subtitle": "沿长街推进到车队残骸，击毙敌方指挥官。",
		"map_id": "longstreet",
		"map_size": "large",
		"time_mode": "day",
		"night": false,
		"faction": "boss_squad",
		"enemy_count": -1,
		"objectives": ["assassinate"],
		"extraction": false,
		"boss": true,
		"extra_faction": "taliban",
		"extra_count": 14,
		"reward_points": 2,
		"reward_credits": 3500,
		"loadout": {
			"slots": {"large1": "m110", "sidearm": "pistol"},
			"ammo": {
				"large1": {"type": "ammo_762x51_m80", "magazines": 4, "loose": 0},
				"sidearm": {"type": "ammo_9mm_fmj", "magazines": 3, "loose": 0},
			},
			"carrier": "carrier_heavy",
			"plate_material": "ceramic",
			"plate_level": 4,
			"helmet": "helmet_altyn",
			"mask": "mask_altyn",
			"headset": "headset_none",
			"rig": "rig_light",
			"device": "",
			"attachments": {"m110": {"optic": "scope4x"}},
			"medical": {"medkit": 1, "bandage": 2, "bloodbag": 1},
			"throwables": {"smoke": 2, "flash": 2},
			"support_carry": 0,
		},
		"tips": [
			{"at": 4.0, "text": "230 米目标要抬枪。"},
			{"at": 70.0, "text": "Boss 抬手时打它。"},
		],
	},
]

var completed: Array[String] = []
var active_chapter := ""
var run_active := false
var reward_claimed := false


func load_from_disk() -> void:
	if GameState.skip_save_load:
		return
	var cfg := ConfigFile.new()
	if cfg.load(_path()) != OK:
		completed.clear()
		reward_claimed = false
		run_active = false
		active_chapter = ""
		return
	completed.clear()
	var raw: Variant = cfg.get_value("campaign", "completed", [])
	if raw is Array:
		for item in (raw as Array):
			var id := String(item)
			if chapter(id).is_empty():
				continue
			if not completed.has(id):
				completed.append(id)
	reward_claimed = bool(cfg.get_value("campaign", "reward_claimed", false))
	run_active = false
	active_chapter = ""


func save() -> void:
	if GameState.skip_save_load:
		return
	var cfg := ConfigFile.new()
	cfg.set_value("campaign", "completed", completed)
	cfg.set_value("campaign", "reward_claimed", reward_claimed)
	cfg.save(_path())


func chapter(id: String) -> Dictionary:
	for raw in _chapter_list():
		if String(raw.get("id", "")) == id:
			return raw
	return {}


func chapter_at(index: int) -> Dictionary:
	var list := _chapter_list()
	if index < 0 or index >= list.size():
		return {}
	return list[index]


func chapter_index(id: String) -> int:
	var list := _chapter_list()
	for i in list.size():
		if String(list[i].get("id", "")) == id:
			return i
	return -1


## 第一章默认开；之后每章要前一章通关。
func is_unlocked(id: String) -> bool:
	var index := chapter_index(id)
	if index < 0:
		return false
	if index == 0:
		return true
	var previous := String(_chapter_list()[index - 1].get("id", ""))
	return completed.has(previous)


func is_completed(id: String) -> bool:
	return completed.has(id)


func active() -> Dictionary:
	return chapter(active_chapter)


## 大厅点章节：只记录选择并锁死本局参数，真正加载在 main.gd。
func start_chapter(id: String) -> bool:
	if not is_unlocked(id):
		return false
	active_chapter = id
	run_active = true
	return true


func end_run() -> void:
	run_active = false
	active_chapter = ""


## 当前章通关。返回本次是否首通、是否四章全通、以及一次性奖励。
## 奖励只在四章全通时发一次；前三章只记录，重玩不再发。
func complete_active() -> Dictionary:
	var id := active_chapter
	if id == "" or chapter(id).is_empty():
		return {}
	var first := not completed.has(id)
	if first:
		completed.append(id)
	var all_clear := true
	for raw in _chapter_list():
		if not completed.has(String(raw.get("id", ""))):
			all_clear = false
			break
	var award := {}
	if all_clear and not reward_claimed:
		reward_claimed = true
		award = {"points": REWARD_POINTS, "credits": REWARD_CREDITS}
	save()
	end_run()
	return {
		"first_clear": first,
		"all_clear": all_clear,
		"points": int(award.get("points", 0)),
		"credits": int(award.get("credits", 0)),
		"completed": completed.duplicate(),
	}


func total_reward_points() -> int:
	return REWARD_POINTS


func total_reward_credits() -> int:
	return REWARD_CREDITS


func objective_kinds() -> Array[String]:
	var out: Array[String] = []
	var ch := active()
	for raw in ch.get("objectives", []):
		out.append(String(raw))
	return out


func objective_labels() -> Array[String]:
	var out: Array[String] = []
	var ch := active()
	for raw in ch.get("objectives", []):
		out.append(MissionDefsScript.label(String(raw)))
	return out


func loadout() -> Dictionary:
	return active().get("loadout", {})


func tips() -> Array:
	return active().get("tips", [])


func loadout_text() -> String:
	var lo := loadout()
	var slots: Dictionary = lo.get("slots", {})
	var attachments: Dictionary = lo.get("attachments", {})
	var parts: Array[String] = []
	for key in ["large1", "sidearm"]:
		var wid := String(slots.get(key, ""))
		if wid == "":
			continue
		var def: WeaponDef = WeaponDefs.by_id(wid)
		if def == null:
			continue
		var label := def.display_name
		var optic_id := String((attachments.get(wid, {}) as Dictionary).get("optic", ""))
		if optic_id != "":
			label += "（%s）" % String(Optics.by_id(optic_id).get("name", optic_id))
		parts.append(label)
	var carrier := Items.armor_carrier(String(lo.get("carrier", "carrier_light")))
	parts.append(String(carrier.get("name", "携板背心")))
	var plate := String(lo.get("plate_material", "composite"))
	var level := int(lo.get("plate_level", 2))
	var mat := Items.plate_material(plate)
	parts.append("%s %s 级插板" % [String(mat.get("name", plate)), _roman(level)])
	var helmet := Items.helmet_def(String(lo.get("helmet", "")))
	if not helmet.is_empty():
		parts.append(String(helmet.get("name", "头盔")))
	var mask_id := String(lo.get("mask", ""))
	if mask_id != "" and mask_id != "mask_none":
		var mask := Items.mask_def(mask_id)
		if not mask.is_empty():
			parts.append(String(mask.get("name", "面罩")))
	var device := String(lo.get("device", ""))
	if device != "":
		parts.append(String(GameState.DEVICE_NAMES.get(device, device)))
	return " · ".join(parts)


func _roman(level: int) -> String:
	return ["I", "II", "III", "IV"][clampi(level - 1, 0, 3)]

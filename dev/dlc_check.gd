extends Node
## DLC 加载器自检：扫盘、停用/启用、四类覆盖层、坏包降级、内置原版战役。

const DlcManagerScript := preload("res://scripts/game/dlc_manager.gd")
const ItemsScript := preload("res://scripts/game/items.gd")
const WeaponDefsScript := preload("res://scripts/weapons/weapon_defs.gd")
const WeaponGlbScript := preload("res://scripts/weapons/weapon_glb.gd")
const EnemyTypesScript := preload("res://scripts/ai/enemy_types.gd")
const CampaignScript := preload("res://scripts/game/campaign.gd")

const TEST_DIR := "user://dlc/zz_dlc_check"

var _failed := 0


func _expect(label: String, ok: bool, actual: Variant = null) -> void:
	if ok:
		return
	_failed += 1
	print("DLC: 失败 %s（%s）" % [label, str(actual)])


func _ready() -> void:
	GameState.skip_save_load = true
	await get_tree().process_frame
	_cleanup()

	DlcManagerScript.reload()
	_check_core_pack()
	_check_toggle()
	_check_overlays()
	_check_broken_pack()
	_check_story_page()

	_cleanup()
	DlcManagerScript.reload()
	print("DLC: 失败=%d" % _failed)
	get_tree().quit(0 if _failed == 0 else 1)


func _check_core_pack() -> void:
	var pack := DlcManagerScript.find_pack("core_campaign")
	_expect("内置原版战役 DLC 存在", not pack.is_empty(), pack)
	_expect("原版战役默认启用", DlcManagerScript.is_enabled("core_campaign"))
	_expect("原版战役有 4 章", DlcManagerScript.chapters().size() == 4,
			DlcManagerScript.chapters().size())
	var campaign: CampaignScript = CampaignScript.new()
	_expect("章节 01 可从 DLC 取到", not campaign.chapter("01").is_empty())
	_expect("章节 01 名字是入城", String(campaign.chapter("01").get("name", "")) == "入城",
			campaign.chapter("01").get("name", ""))
	_expect("章节 04 存在", not campaign.chapter("04").is_empty())


func _check_toggle() -> void:
	_expect("停用原版战役", DlcManagerScript.set_enabled("core_campaign", false))
	_expect("停用后没有 DLC 章节", DlcManagerScript.chapters().is_empty(),
			DlcManagerScript.chapters().size())
	var campaign: CampaignScript = CampaignScript.new()
	# 一个 DLC 都没启用时，campaign.gd 必须退回内置四章，游戏不能变成无剧情。
	_expect("停用后 campaign 退回内置章节", not campaign.chapter("01").is_empty())
	_expect("重新启用原版战役", DlcManagerScript.set_enabled("core_campaign", true))
	_expect("启用后章节回来", DlcManagerScript.chapters().size() == 4,
			DlcManagerScript.chapters().size())


func _write_pack() -> void:
	DirAccess.make_dir_recursive_absolute(TEST_DIR)
	var manifest := {
		"id": "zz_dlc_check",
		"name": "自检包",
		"version": "9.9.9",
		"description": "只在自检里存在",
		"content": {
			"item_overrides": {"bandage": {"price": 9999, "name": "测试绷带"}},
			"items": [{
				"id": "test_stim", "kind": "consumable", "name": "测试兴奋剂",
				"price": 77, "heal": 15,
			}],
			"weapon_overrides": {"ar15": {"price": 12345, "name": "测试 M4"}},
			"enemy_overrides": {"rifleman": {"health": 505.0}},
			"models": {"weapon:ar15": "res://dlc/zz_dlc_check/不存在.glb"},
		},
	}
	var file := FileAccess.open(TEST_DIR.path_join("dlc.json"), FileAccess.WRITE)
	file.store_string(JSON.stringify(manifest))
	file.close()


func _check_overlays() -> void:
	_write_pack()
	DlcManagerScript.reload()
	_expect("测试包被扫到", not DlcManagerScript.find_pack("zz_dlc_check").is_empty())

	var bandage := ItemsScript.consumable("bandage")
	_expect("物品覆盖：价格", int(bandage.get("price", 0)) == 9999, bandage.get("price", 0))
	_expect("物品覆盖：名字", String(bandage.get("name", "")) == "测试绷带",
			bandage.get("name", ""))

	var stim := ItemsScript.item("test_stim")
	_expect("DLC 新物品可查", not stim.is_empty(), stim)
	_expect("DLC 新物品在消耗品列表里",
			ItemsScript.all_consumables().any(func(c: Dictionary) -> bool:
				return String(c.get("id", "")) == "test_stim"), ItemsScript.all_consumables().size())

	var ar: WeaponDef = WeaponDefsScript.by_id("ar15")
	_expect("武器覆盖：价格", ar != null and ar.price == 12345, ar.price if ar != null else -1)
	_expect("武器覆盖：名字", ar != null and ar.display_name == "测试 M4",
			ar.display_name if ar != null else "")

	var rifle := EnemyTypesScript.by_kind("rifleman")
	_expect("敌人覆盖：血量", is_equal_approx(float(rifle.get("health", 0.0)), 505.0),
			rifle.get("health", 0.0))

	# 模型路径指向不存在的资源时必须回退默认 GLB，不能让枪变成空模型。
	var path := WeaponGlbScript.model_path("ar15")
	_expect("模型覆盖指向坏路径时回退", path.ends_with("assets/weapons/ar15.glb"), path)


func _check_broken_pack() -> void:
	var broken_dir := "user://dlc/zz_broken"
	DirAccess.make_dir_recursive_absolute(broken_dir)
	var file := FileAccess.open(broken_dir.path_join("dlc.json"), FileAccess.WRITE)
	file.store_string("{ 这不是 JSON")
	file.close()
	DlcManagerScript.reload()
	var broken := DlcManagerScript.find_pack("zz_broken")
	_expect("坏包被记录", not broken.is_empty())
	_expect("坏包有错误说明", String(broken.get("error", "")) != "", broken.get("error", ""))
	_expect("坏包不影响内置包", DlcManagerScript.is_enabled("core_campaign"))
	# 坏包不能把物品覆盖带进游戏。
	_expect("坏包不产生章节", DlcManagerScript.chapter("zz") == {})
	_remove_dir(broken_dir)


func _check_story_page() -> void:
	# 大厅「剧情」页依赖这个常量与 DLC 章节数据；入口缺失算是页面挂错。
	var lobby := preload("res://scripts/ui/lobby.gd")
	var entries: Array = lobby.MENU_ENTRIES
	var has_story := false
	for entry: Variant in entries:
		if entry is Array and String((entry as Array)[0]) == "story":
			has_story = true
	_expect("主菜单有剧情入口", has_story, entries.size())


func _cleanup() -> void:
	_remove_dir(TEST_DIR)
	_remove_dir("user://dlc/zz_broken")


func _remove_dir(path: String) -> void:
	var dir := DirAccess.open(path)
	if dir == null:
		return
	dir.list_dir_begin()
	var name := dir.get_next()
	while name != "":
		if not dir.current_is_dir():
			DirAccess.remove_absolute(path.path_join(name))
		name = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(path)

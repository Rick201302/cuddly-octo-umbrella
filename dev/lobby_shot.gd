extends Node

## 大厅（开始菜单）现状截图。用法: godot --path . res://dev/lobby_shot.tscn


## 模组页要有内容才看得出排版：临时放一份示例配装文件，拍完删掉。
const SAMPLE_MOD_FILE := "user://mods/loadouts/示例配装.json"


func _ready() -> void:
	# 先落示例文件再建大厅：模组页在 _ready 里扫一次目录。
	_write_sample_mod()
	var lobby = load("res://scenes/lobby.tscn").instantiate()
	add_child(lobby)
	await get_tree().create_timer(1.2).timeout

	# 主页 + 各子页各拍一张：确认是"点进去"的独立页面，不是原地往下展开。
	for page_id in ["home", "solo", "multi", "settings", "keys", "match", "dlc_action", "story", "career", "tree", "room", "manual", "mods"]:
		lobby.call("_show_page", page_id)
		await get_tree().create_timer(0.35).timeout
		await RenderingServer.frame_post_draw
		var img := get_viewport().get_texture().get_image()
		var path := "res://dev/lobby_%s.png" % page_id
		var err := img.save_png(path)
		print("LOBBY: %s (%s)" % [path, "ok" if err == OK else "失败"])
	# 模组 → 制作配装：整屏二级页，单独拍一张。
	lobby.visible = false
	var workshop: Control = load("res://scripts/ui/loadout_workshop.gd").new()
	workshop.setup(Callable())
	add_child(workshop)
	await get_tree().create_timer(0.5).timeout
	await RenderingServer.frame_post_draw
	var img2 := get_viewport().get_texture().get_image()
	print("LOBBY: res://dev/mods_workshop.png (%s)" % ("ok" if img2.save_png("res://dev/mods_workshop.png") == OK else "失败"))
	# 模组 → 制作模式：另一张整屏二级页（规则编辑器）。
	workshop.visible = false
	var match_workshop: Control = load("res://scripts/ui/match_preset_workshop.gd").new()
	match_workshop.setup(Callable())
	add_child(match_workshop)
	await get_tree().create_timer(0.5).timeout
	await RenderingServer.frame_post_draw
	var img3 := get_viewport().get_texture().get_image()
	print("LOBBY: res://dev/mods_match_workshop.png (%s)" % ("ok" if img3.save_png("res://dev/mods_match_workshop.png") == OK else "失败"))
	_remove_sample_mod()
	get_tree().quit(0)


func _write_sample_mod() -> void:
	DirAccess.make_dir_recursive_absolute("user://mods/loadouts")
	var file := FileAccess.open(SAMPLE_MOD_FILE, FileAccess.WRITE)
	if file == null:
		return
	file.store_string(JSON.stringify({
		"name": "示例配装",
		"weapons": {"primary": "ar15", "secondary": "", "sidearm": "pistol"},
		"rig": "rig_light",
	}))
	file.close()


func _remove_sample_mod() -> void:
	if FileAccess.file_exists(SAMPLE_MOD_FILE):
		DirAccess.remove_absolute(SAMPLE_MOD_FILE)

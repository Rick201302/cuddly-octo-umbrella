extends Node

## 放置预览的"建造模式门控"回归自检（headless）。
##
## 回归背景：新模型下携带的部署物一进局就写进背包，DeployController.available_ids()
## 从第一帧起就非空。旧版 deploy_preview_3d.gd 用"身上有没有货"决定画不画幽灵，
## 于是没打开建造模式时地上也会一直挂着一个半透明幽灵 —— 而建造模式之外
## 左键是开枪，这个幽灵纯属误导。
##
## 正确闸门是 DeployController.build_mode（B 键）：只有开了建造模式才画幽灵。
## 另外旧逻辑会"借用"第一种可部署物去跑 can_place()，那会写后端的 selected_id
## 再 clear_selection()，等于打断正在读条的放置；新逻辑不该替玩家选类型。
##
## 用法: godot --headless --path . res://dev/deploy_preview_gate_check.tscn
##
## 默认测真实文件 res://scripts/ui/deploy_preview_3d.gd。
## 要对比别的版本，用环境变量指定脚本路径（脚本要放在 res:// 下）：
##   set GATE_PREVIEW_SCRIPT=res://dev/_gate/new_preview.gd

const DEFAULT_PREVIEW := "res://scripts/ui/deploy_preview_3d.gd"

var _failures := 0


func _ready() -> void:
	GameState.skip_save_load = true
	# 背包里有一件地雷：模拟"这局带着货进图"。
	GameState.set_item_count("ap_mine", 1)

	var player := Player.new()
	player.name = "GateCheckPlayer"
	add_child(player)
	await get_tree().process_frame
	if player.deployer == null:
		_check("玩家带出 DeployController", false)
		_finish()
		return

	var path := OS.get_environment("GATE_PREVIEW_SCRIPT")
	if path == "":
		path = DEFAULT_PREVIEW
	var preview_script = load(path)
	if preview_script == null:
		_check("预览脚本能加载 %s" % path, false)
		_finish()
		return

	var preview = preview_script.new()
	preview.name = "GatePreview"
	add_child(preview)
	preview.call("setup", player)

	# ① 没开建造模式：身上有货、也选中了类型，依然不该有幽灵。
	player.deployer.build_mode = false
	player.deployer.selected_id = "ap_mine"
	var check: Dictionary = preview.call("poll")
	_check("未开建造模式不报放置结论", check.is_empty())
	_check("未开建造模式没有预览 id", String(preview.get("preview_id")) == "")
	_check("未开建造模式没有落点", not bool(preview.get("has_point")))
	_check("未开建造模式幽灵不可见", not _ghost_visible(preview))

	# ② 打开建造模式：幽灵回来，预览的是当前选中的类型。
	player.deployer.build_mode = true
	player.deployer.selected_id = "ap_mine"
	check = preview.call("poll")
	_check("建造模式里有放置结论", not check.is_empty())
	_check("建造模式里预览当前类型", String(preview.get("preview_id")) == "ap_mine")

	# ③ 再关掉：幽灵立刻收回，不能残留。
	player.deployer.build_mode = false
	check = preview.call("poll")
	_check("关掉建造模式后幽灵收回",
			String(preview.get("preview_id")) == "" and not bool(preview.get("has_point")))
	_check("关掉建造模式后幽灵不可见", not _ghost_visible(preview))

	# ④ 建造模式开着但没选中类型：不该替玩家挑一个类型出来。
	player.deployer.build_mode = true
	player.deployer.selected_id = ""
	check = preview.call("poll")
	_check("没选中类型时不借用", String(preview.get("preview_id")) == "")
	_check("没选中类型时不报结论", check.is_empty())
	_check("没选中类型不写后端选择", player.deployer.selected_id == "")

	_finish()


func _ghost_visible(preview) -> bool:
	var ghost = preview.get("_ghost")
	return ghost != null and is_instance_valid(ghost) and bool(ghost.get("visible"))


func _check(label: String, ok: bool) -> void:
	if not ok:
		_failures += 1
		print("GATE: 失败 %s" % label)


func _finish() -> void:
	print("GATE: 失败=%d" % _failures)
	get_tree().quit(1 if _failures > 0 else 0)

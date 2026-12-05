extends Node

## 变倍镜自检：装配 1-4 倍 / 3-9 倍镜后，倍率必须被 adjust_zoom() 夹在范围内，
## 定倍镜不能被滚轮改倍，灵敏度按当前倍率走。
## 用法: godot --headless --path . res://dev/zoom_check.tscn


var _failed := 0


func _ready() -> void:
	GameState.skip_save_load = true
	var scene: PackedScene = load("res://scenes/main.tscn")
	var main: Node = scene.instantiate()
	add_child(main)
	await get_tree().process_frame
	var deploy := main.get_node_or_null("DeployScreen")
	if deploy != null and deploy.has_method("_deploy"):
		deploy._deploy()
	await get_tree().create_timer(1.2).timeout
	var player: Node = main.get_node_or_null("Player")
	if player == null:
		_check("拿到玩家", false)
		_finish()
		return
	var wc: Variant = player.get("weapon")
	_check("拿到武器", wc != null)
	if wc == null:
		_finish()
		return

	# 1) 定倍镜：范围为空，滚轮不改倍
	GameState.equip_attachment("ar15", "optic", "scope4x")
	wc.call("refresh_optic")
	await get_tree().process_frame
	_check("4 倍镜不可变倍", not bool(wc.call("is_zoomable")))
	_check("4 倍镜倍率 4", is_equal_approx(float(wc.call("effective_zoom")), 4.0))
	_check("4 倍镜 adjust 返回 false", not bool(wc.call("adjust_zoom", 1)))

	# 2) 1-4 倍：开镜后从 1 逐步推到 4，再夹住
	GameState.equip_attachment("ar15", "optic", "lpvo_1_4")
	wc.call("refresh_optic")
	await get_tree().process_frame
	_check("1-4 倍可调", bool(wc.call("is_zoomable")))
	_check("初始 1 倍", is_equal_approx(float(wc.call("effective_zoom")), 1.0))
	var zoom_after: Array[float] = []
	for i in 4:
		wc.call("adjust_zoom", 1)
		zoom_after.append(float(wc.call("effective_zoom")))
	_check("推到 2/3/4/封顶 4", zoom_after == [2.0, 3.0, 4.0, 4.0])
	_check("封顶后 adjust 返回 false", not bool(wc.call("adjust_zoom", 1)))
	for i in 5:
		wc.call("adjust_zoom", -1)
	_check("退到底夹在 1 倍", is_equal_approx(float(wc.call("effective_zoom")), 1.0))

	# 3) 3-9 倍：跨度更大，且灵敏度按倍率下调
	GameState.equip_attachment("ar15", "optic", "scope_3_9")
	wc.call("refresh_optic")
	await get_tree().process_frame
	_check("3-9 倍初始 3", is_equal_approx(float(wc.call("effective_zoom")), 3.0))
	for i in 8:
		wc.call("adjust_zoom", 1)
	_check("推到 9 倍", is_equal_approx(float(wc.call("effective_zoom")), 9.0))
	var sens_at_9: float = Player.look_sens_scale(9.0)
	var sens_at_3: float = Player.look_sens_scale(3.0)
	_check("9 倍灵敏度低于 3 倍", sens_at_9 < sens_at_3)

	# 4) 数据完整性：两把新镜必须同时在 Optics 与 Items 里
	for optic_id in ["lpvo_1_4", "scope_3_9"]:
		var def: Dictionary = Optics.by_id(optic_id)
		_check("%s 在 Optics" % optic_id, String(def.get("id", "")) == optic_id)
		var item: Dictionary = Items.item(optic_id)
		_check("%s 在 Items" % optic_id, String(item.get("slot", "")) == "optic")
	_finish()


func _check(label: String, ok: bool) -> void:
	if ok:
		print("ZOOM: %s OK" % label)
	else:
		_failed += 1
		print("ZOOM: %s 失败" % label)


func _finish() -> void:
	print("ZOOM: 失败=%d" % _failed)
	get_tree().quit(0 if _failed == 0 else 1)

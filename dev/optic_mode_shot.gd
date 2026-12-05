extends Node

## 组合瞄具（翻转 / 叠装）自检 + 截图：
##   godot --path . res://dev/optic_mode_shot.tscn
## 打印 OC: 行并保存 dev/optic_flip_m0|m1.png、dev/optic_stack_m0|m1.png。

var _main: Node
var _player: Player


func _ready() -> void:
	GameState.skip_save_load = true
	var scene: PackedScene = load("res://scenes/main.tscn")
	_main = scene.instantiate()
	add_child(_main)
	await get_tree().create_timer(1.4).timeout
	var deploy := _main.get_node_or_null("DeployScreen")
	if deploy != null and deploy.has_method("_deploy"):
		deploy._deploy()
	await get_tree().create_timer(1.4).timeout
	for child in _main.get_children():
		if child is CanvasLayer:
			(child as CanvasLayer).visible = false
	_player = _main.get_node_or_null("Player") as Player
	if _player != null and _player.weapon == null:
		_player.equip_weapons(["ar15"])
		await get_tree().create_timer(0.6).timeout
	if _player == null or _player.weapon == null:
		print("OC: 没有玩家或武器")
		get_tree().quit(1)
		return
	get_tree().paused = false
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED

	var failed := 0
	# refresh_optic() 会拿基线瞄具过一遍 "是否解锁" 的校验，探针里没解锁就会被还原成机瞄，
	# 所以先把升级树全解开（等价于玩家点满），再装镜。
	GameState.debug_unlock_everything()
	for optic_id in ["flip_1_3", "stack_1_6"]:
		var w: WeaponController = _player.weapon
		if w.defs.is_empty():
			print("OC: 武器列表为空")
			failed += 1
			break
		# 运行时 refresh_optic() 会按 _base_defs 重解析瞄具，所以探针必须连基线一起改，
		# 否则 0.4 秒后 defs 又被还原成原配（之前的断言全红就是这个原因）。
		w._base_defs[0].optic = optic_id
		w._rebuild_weapon_model(0, optic_id)
		print("OC: 装镜后 defs[0].optic=%s def.optic=%s index=%d models=%d" % [String(w.defs[0].optic), String(w.def.optic), w.index, w.models.size()])
		print("OC: 静态查询 mode_count=%d by_id=%s" % [Optics.mode_count(optic_id), String(Optics.by_id(optic_id).get("name", "<none>"))])
		print("OC: 实例查询 w.mode_count=%d defs[0]=%s" % [w.mode_count(), String(w.defs[0].optic)])
		await get_tree().create_timer(0.4).timeout
		var count: int = w.mode_count()
		failed += _expect("OC: %s 档位数=2" % optic_id, count == 2, count)
		var z0: float = w.effective_zoom()
		var r0: String = w.effective_reticle()
		var scoped0: bool = w.scope_mode_active()
		failed += _expect("OC: %s 第 0 档倍率 1 倍" % optic_id, is_equal_approx(z0, 1.0), z0)
		failed += _expect("OC: %s 第 0 档不是镜内" % optic_id, not scoped0, scoped0)
		if optic_id == "flip_1_3":
			failed += _expect("OC: flip 第 0 档准星 holo_box", r0 == "holo_box", r0)
		else:
			failed += _expect("OC: stack 第 0 档准星 dot", r0 == "dot", r0)
			failed += _expect("OC: stack 第 0 档光轴抬高 0.05", is_equal_approx(w.effective_sight_dy(), 0.05), w.effective_sight_dy())

		# 滚轮只改倍率：开镜状态下推一格
		await _aim(true)
		Input.parse_input_event(_wheel(MOUSE_BUTTON_WHEEL_DOWN))
		await get_tree().create_timer(0.35).timeout
		var z1: float = w.effective_zoom()
		var r1: String = w.effective_reticle()
		var scoped1: bool = w.scope_mode_active()
		if optic_id == "flip_1_3":
			failed += _expect("OC: flip 滚轮后到 3 倍", is_equal_approx(z1, 3.0), z1)
			failed += _expect("OC: flip 3 倍档没有准星", r1 == "none", r1)
		else:
			failed += _expect("OC: stack 滚轮后到 6 倍", is_equal_approx(z1, 6.0), z1)
			failed += _expect("OC: stack 6 倍档保留密位", r1 == "mil_cross", r1)
		failed += _expect("OC: %s 第 1 档走镜内" % optic_id, scoped1, scoped1)
		failed += _expect("OC: %s 滚轮没有切枪" % optic_id, w.index == 0 if w.index >= 0 else true, w.index)

		await get_tree().create_timer(0.25).timeout
		await _shot("res://dev/optic_%s_m1.png" % ("flip" if optic_id == "flip_1_3" else "stack"))
		Input.parse_input_event(_wheel(MOUSE_BUTTON_WHEEL_UP))
		await get_tree().create_timer(0.35).timeout
		await _shot("res://dev/optic_%s_m0.png" % ("flip" if optic_id == "flip_1_3" else "stack"))
		await _aim(false)

	# 不开镜时滚轮什么都不做
	var idx_before: int = _player.weapon.index
	Input.parse_input_event(_wheel(MOUSE_BUTTON_WHEEL_DOWN))
	await get_tree().create_timer(0.2).timeout
	failed += _expect("OC: 腰射滚轮不切枪", _player.weapon.index == idx_before, "%d -> %d" % [idx_before, _player.weapon.index])

	print("OC: 失败=%d" % failed)
	get_tree().quit(0 if failed == 0 else 1)


func _expect(label: String, ok: bool, actual: Variant) -> int:
	print("%s（%s）" % [label if ok else "OC: 失败 " + label, str(actual)])
	return 0 if ok else 1


func _aim(down: bool) -> void:
	if down:
		Input.action_press("aim")
	else:
		Input.action_release("aim")
	await get_tree().create_timer(0.45).timeout


func _wheel(button: int) -> InputEventMouseButton:
	var ev := InputEventMouseButton.new()
	ev.button_index = button
	ev.pressed = true
	ev.position = Vector2(640.0, 360.0)
	return ev


func _shot(path: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var err := img.save_png(path)
	print("OC: %s err=%d" % [path, err])

extends Node

## 一次性自检：盾牌尺寸/贴近镜头、测距仪画中画、4/8/16 倍率、3 秒测距读条（必须按住）与打断。
## 用法: godot --path . res://dev/rangefinder_measure_check.tscn

const MAIN_SCENE := "res://scenes/main.tscn"

var _fail := 0
var _main: Node
var _player: Player


func _ready() -> void:
	GameState.skip_save_load = true
	# 解析错误时脚本会卡住不退出，40 秒兜底。
	var guard := Timer.new()
	guard.wait_time = 40.0
	guard.one_shot = true
	guard.timeout.connect(func() -> void:
		printerr("RANGEFINDER: 超时未完成")
		get_tree().quit(2))
	add_child(guard)
	guard.start()

	_check_geometry()
	_check_zoom_table()

	_main = load(MAIN_SCENE).instantiate()
	add_child(_main)
	await get_tree().create_timer(2.0).timeout
	var deploy = _main.get_node_or_null("DeployScreen")
	if deploy != null:
		deploy.call("_deploy")
	await get_tree().create_timer(1.2).timeout
	_player = _main.get_node_or_null("Player")
	if _player == null:
		print("RANGEFINDER: 没有 Player")
		get_tree().quit(1)
		return
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	await get_tree().process_frame

	await _check_gear_ads_and_models()
	await _check_equipped()
	await _check_measure_interrupts()
	await _check_measure_completes()
	_check_failure_is_silent()

	Input.action_release("fire")
	Input.action_release("aim")
	print("RANGEFINDER: 失败=%d" % _fail)
	get_tree().quit(0 if _fail == 0 else 1)


func _check(label: String, ok: bool) -> void:
	if not ok:
		_fail += 1
	print("%s %s" % ["OK " if ok else "失败", label])


func _close(a: float, b: float) -> bool:
	return absf(a - b) <= 0.01


## 盾牌：盾面更大，而且整块推到镜头前 0.34 米（改造前是 0.58x0.92、0.50 米）。
func _check_geometry() -> void:
	_check("盾面宽 0.70", _close(GearHoldView.PLATE_W, 0.70))
	_check("盾面高 1.02", _close(GearHoldView.PLATE_H, 1.02))
	_check("盾面比改造前更大", GearHoldView.PLATE_W > 0.58 and GearHoldView.PLATE_H > 0.92)
	_check("盾牌离镜头 0.34 米", _close(absf(GearHoldView.REST_POS.z), 0.34))
	_check("盾牌比改造前更近", absf(GearHoldView.REST_POS.z) < 0.50)
	_check("观察窗跟着放大", GearHoldView.WIN_W > 0.30 and GearHoldView.WIN_H > 0.14)
	_check("测距仪抬起位置在眼前", absf(GearHoldView.RF_ADS_POS.z) < absf(GearHoldView.RF_REST_POS.z))


## 倍率表就是 4 / 8 / 16（整体调大一档），滚轮到两端停住。
func _check_zoom_table() -> void:
	_check("倍率档位 4/8/16", RangefinderScope.ZOOM_LEVELS == [4.0, 8.0, 16.0])
	var scope := RangefinderScope.new()
	scope.zoom = 8.0
	_check("上滚拉近到 16", _close(scope.step_zoom(1), 16.0))
	_check("16 倍再上滚仍停 16", _close(scope.step_zoom(1), 16.0))
	_check("下滚回到 8", _close(scope.step_zoom(-1), 8.0))
	_check("再下滚到 4", _close(scope.step_zoom(-1), 4.0))
	_check("4 倍再下滚仍停 4", _close(scope.step_zoom(-1), 4.0))
	scope.free()
	_check("测距仪模型放大系数 1.35", _close(Player.RF_VIEW_SCALE, 1.35))


## 拿着道具时右键不该开镜；断线钳有自己的模型；测距仪模型留了替换接口。
func _check_gear_ads_and_models() -> void:
	var gear = _player.get("_gear_view")
	_prepare("ballistic_shield")
	_player.equipment.equip("ballistic_shield")
	Input.action_press("aim")
	await get_tree().create_timer(0.5).timeout
	_check("拿盾牌时右键不开镜", _player.weapon.ads_blend() < 0.05)
	_check("拿盾牌时也没冒出枪的准星", not _player.weapon.is_aiming())
	Input.action_release("aim")

	_prepare("bolt_cutter")
	_player.equipment.equip("bolt_cutter")
	await get_tree().create_timer(0.4).timeout
	_check("拿断线钳时有模型", gear != null and bool(gear.get("_cutter").visible))
	_check("拿断线钳时测距仪模型收起",
			gear != null and not bool(gear.get("_rf").visible))
	_check("断线钳贴图不参与画中画剔除问题",
			gear != null and (gear.get("_cutter").get_child(0) as MeshInstance3D).layers == (1 << 2))

	_check("测距仪模型可替换", gear != null and gear.has_method("set_rangefinder_model"))
	_check("测距仪屏面可取", gear != null and gear.has_method("rangefinder_screen"))
	_check("屏面尺寸对外可查", _close(GearHoldView.RF_SCREEN_SIZE.x, 0.15))


## 拿起测距仪、右键抬起：模型出现、屏面接上画中画、视野进入 8 倍。
func _check_equipped() -> void:
	_prepare("laser_rangefinder")
	_player.equipment.equip("laser_rangefinder")
	Input.action_press("aim")
	_player.set("_pitch", -0.30)
	await get_tree().create_timer(0.6).timeout

	var gear = _player.get("_gear_view")
	var scope = _player.get("_ranger_scope")
	_check("拿起测距仪就有模型", gear != null and bool(gear.get("_rf").visible))
	_check("抬起来后目镜屏点亮", gear != null and bool(gear.get("_rf_screen").visible))
	var mat: StandardMaterial3D = gear.get("_rf_screen").material_override
	_check("目镜屏贴的是画中画贴图", mat != null and mat.albedo_texture != null
			and mat.albedo_texture == scope.feed_texture())
	var vp: SubViewport = scope.get("_viewport")
	_check("画中画在举镜时持续刷新",
			vp.render_target_update_mode == SubViewport.UPDATE_ALWAYS)
	var cam: Camera3D = scope.get("_camera")
	_check("画中画相机剔除了枪模与测距仪机身",
			(cam.cull_mask & (1 << 2)) == 0 and (cam.cull_mask & (1 << 1)) == 0)
	_check("画中画视场是主相机除以倍率",
			_close(cam.fov, clampf(float(GameState.fov_setting) / 8.0, 1.2, 60.0)))
	_check("默认 8 倍", _close(scope.zoom, 8.0))
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_WHEEL_UP
	ev.pressed = true
	scope._input(ev)
	_check("滚轮上滚到 16 倍", _close(scope.zoom, 16.0))
	_check("模型整体被放大", _close(gear.get("_rf").scale.x, Player.RF_VIEW_SCALE))


## 3 秒读条：中途不发力，移动与受击都打断，且打断后不产生读数。
func _check_measure_interrupts() -> void:
	var equip = _player.equipment
	# 真按住左键：玩家每帧看到 fire 没按下就会 release_use()，不按住会被立刻取消。
	Input.action_press("fire")
	_check("左键开始读条", bool(equip.start_measure().get("started", false)))
	_check("刚开始读条 0%", _close(equip.measure_progress(), 0.0))
	await get_tree().create_timer(0.9).timeout
	await _shot("res://dev/rangefinder_measuring.png")
	var progress := equip.measure_progress()
	_check("0.9 秒时才走到 30%", progress > 0.15 and progress < 0.55)
	_check("读条没满时不出读数",
			not bool((equip.state().get("last_measure", {}) as Dictionary).get("ok", false)))

	_player.velocity = Vector3(1.6, 0.0, 0.0)
	equip._advance_measure(0.1)
	_player.velocity = Vector3.ZERO
	_check("移动打断读条", not equip.is_measuring())
	_check("移动打断原因 moved",
			String((equip.state().get("last_measure", {}) as Dictionary).get("reason", "")) == "moved")
	_check("打断后进度归零", _close(equip.measure_progress(), 0.0))

	_check("再次开始读条", bool(equip.start_measure().get("started", false)))
	await get_tree().create_timer(0.4).timeout
	_player.take_damage(5.0)
	_check("受击打断读条", not equip.is_measuring())
	_check("受击打断原因 hit",
			String((equip.state().get("last_measure", {}) as Dictionary).get("reason", "")) == "hit")
	_check("受击打断后进度归零", _close(equip.measure_progress(), 0.0))

	# 必须一直按住：松手就断，读数攒不满。
	_check("松开左键后可以重新开始", bool(equip.start_measure().get("started", false)))
	await get_tree().create_timer(0.3).timeout
	Input.action_release("fire")
	await get_tree().process_frame
	await get_tree().process_frame
	_check("松手打断读条", not equip.is_measuring())
	_check("松手打断原因 released",
			String((equip.state().get("last_measure", {}) as Dictionary).get("reason", "")) == "released")
	_check("松手后进度归零", _close(equip.measure_progress(), 0.0))
	_check("松手打断没出读数",
			not bool((equip.state().get("last_measure", {}) as Dictionary).get("ok", false)))


## 测距失败一律不给文字：HUD 不许再弹"测距失败：…"，读数只在镜内。
func _check_failure_is_silent() -> void:
	var f := FileAccess.open("res://scripts/ui/hud.gd", FileAccess.READ)
	_check("能读到 hud.gd", f != null)
	if f == null:
		return
	var src := f.get_as_text()
	f.close()
	_check("HUD 不再提示测距失败", not src.contains("测距失败"))
	_check("HUD 仍按结果去重", src.contains("_last_measure_shown"))


## 站定 3 秒才真正打出激光，读数就在画中画里显示。
func _check_measure_completes() -> void:
	var equip = _player.equipment
	# 再来一次：按住左键，站定不动攒满 3 秒。
	Input.action_press("fire")
	_check("第三次开始读条", bool(equip.start_measure().get("started", false)))
	await get_tree().create_timer(2.6).timeout
	_check("2.6 秒还没出读数", equip.is_measuring())
	await get_tree().create_timer(0.8).timeout
	var measure: Dictionary = equip.state().get("last_measure", {})
	_check("3 秒后读条结束", not equip.is_measuring())
	_check("3 秒后拿到读数", bool(measure.get("ok", false)))
	_check("读数距离大于 0", float(measure.get("distance", 0.0)) > 0.0)
	var scope = _player.get("_ranger_scope")
	var label: Label = scope.get("_label")
	_check("画中画显示米数", label.text.ends_with(" m"))


## 只在有渲染器时截图；headless 下 frame_post_draw 不会来，直接跳过。
func _shot(path: String) -> void:
	if DisplayServer.get_name() == "headless":
		return
	await RenderingServer.frame_post_draw
	var image := get_window().get_texture().get_image()
	if image != null and not image.is_empty():
		image.save_png(path)
		print("RANGEFINDER: %s" % path)


func _prepare(equipment_id: String) -> void:
	if not GameState.gear_owned(equipment_id):
		GameState.owned_gear.append(equipment_id)
	GameState.equipped_equipment = equipment_id
	GameState.equipped_deployable = ""
	GameState.carried_deployables.clear()
	GameState.sync_carried_gear()

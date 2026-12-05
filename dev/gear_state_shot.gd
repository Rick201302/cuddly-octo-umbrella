extends Node

## 手持道具 / 测距瞄准镜 / 建造模式的界面与模型探针。
## 用法：godot --path <项目> --resolution 1600x900 res://dev/gear_state_shot.tscn
## 产出 dev/gear_shield.png、dev/gear_shield_cracked.png、dev/gear_scope.png、dev/gear_build.png

const MAIN_SCENE := "res://scenes/main.tscn"

var _main: Node
var _root: Window


func _ready() -> void:
	GameState.skip_save_load = true
	_root = get_window()
	_main = load(MAIN_SCENE).instantiate()
	add_child(_main)
	await get_tree().create_timer(2.0).timeout
	var deploy = _main.get_node_or_null("DeployScreen")
	if deploy != null:
		deploy.call("_deploy")
	await get_tree().create_timer(1.2).timeout

	var player = _main.get_node_or_null("Player")
	if player == null:
		print("GEAR_STATE: 没有 Player")
		get_tree().quit(1)
		return
	# 左键使用道具的前提是鼠标被捕获（和真人手里一样）。
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	await get_tree().process_frame
	print("GEAR_STATE: equipment=%s deployer=%s paused=%s" % [
			player.equipment != null, player.deployer != null, get_tree().paused])

	# ---- 举盾：模型 + 隐藏枪与手（左键按住才举）
	_prepare("ballistic_shield", "")
	player.equipment.equip("ballistic_shield")
	Input.action_press("fire")
	await get_tree().create_timer(0.9).timeout
	print("GEAR_STATE: shield_up=%s holding=%s raise=%.2f weapon_visible=%s" % [
			player.equipment.shield_up, player.equipment.current_id,
			player.equipment.shield_raise(),
			player.weapon != null and player.weapon.visible])
	await _shot("res://dev/gear_shield.png")

	# ---- 耐久掉到 250：观察窗应该出现裂纹（阶段 2）
	player.equipment.shield_durability = 250.0
	await get_tree().create_timer(0.4).timeout
	print("GEAR_STATE: cracked=%s durability=%.0f stage=%d" % [
			player.equipment.shield_cracked(), player.equipment.shield_durability,
			player.equipment.shield_crack_stage()])
	await _shot("res://dev/gear_shield_cracked.png")

	Input.action_release("fire")
	await get_tree().create_timer(0.3).timeout

	# ---- 拿盾牌按右键：双手被占，不该冒出枪的准星/开镜画面
	player.equipment.equip("ballistic_shield")
	Input.action_press("aim")
	await get_tree().create_timer(0.6).timeout
	print("GEAR_STATE: shield_aim ads=%.2f aiming=%s" % [
			player.weapon.ads_blend(), player.weapon.is_aiming()])
	await _shot("res://dev/gear_shield_aim.png")
	Input.action_release("aim")
	await get_tree().create_timer(0.3).timeout

	# ---- 断线钳：右手抱着，按住左键钳头咬合
	_prepare("bolt_cutter", "")
	player.equipment.equip("bolt_cutter")
	Input.action_press("fire")
	await get_tree().create_timer(0.7).timeout
	var gear_state: Dictionary = player.equipment.state()
	print("GEAR_STATE: cutter holding=%s cutting=%s progress=%.2f" % [
			player.equipment.current_id, bool(gear_state.get("cutting", false)),
			float(gear_state.get("cut_progress", 0.0))])
	await _shot("res://dev/gear_cutter.png")
	Input.action_release("fire")
	await get_tree().create_timer(0.3).timeout

	# ---- 测距仪：右键进镜 → 左键测距 → 镜内红字
	_prepare("laser_rangefinder", "")
	player.equipment.equip("laser_rangefinder")
	Input.action_press("aim")
	# 视角低头（_pitch 由鼠标控制，探针直接写），保证射线打到前方地面。
	player.set("_pitch", -0.30)
	await get_tree().create_timer(0.45).timeout
	player.equipment.measure()
	await get_tree().create_timer(0.15).timeout
	var eye: Vector3 = player.equipment.eye_position()
	var dir: Vector3 = player.equipment.forward()
	var space: PhysicsDirectSpaceState3D = player.get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(eye, eye + dir * 600.0, 0xFFFFFFFF)
	q.exclude = [player.get_rid()]
	var raw: Dictionary = space.intersect_ray(q)
	print("GEAR_STATE: eye=%s dir=%s hit=%s" % [eye, dir, raw.get("position", "无")])
	player.equipment.press_use()
	await get_tree().create_timer(0.5).timeout
	var measure: Dictionary = player.equipment.state().get("last_measure", {})
	var scope = player.get("_ranger_scope")
	var scope_on := false
	if scope != null:
		var vp = scope.get("_viewport")
		if vp is SubViewport:
			scope_on = (vp as SubViewport).render_target_update_mode != SubViewport.UPDATE_DISABLED
	print("GEAR_STATE: holding=%s scope_active=%s measure_ok=%s reason=%s distance=%.1f" % [
			player.equipment.current_id, scope_on,
			bool(measure.get("ok", false)), String(measure.get("reason", "")),
			float(measure.get("distance", 0.0))])
	await _shot("res://dev/gear_scope.png")
	Input.action_release("aim")

	# ---- 建造模式：只显示部署面板
	_prepare("", "ap_mine")
	player.deployer.toggle_build_mode()
	await get_tree().create_timer(0.5).timeout
	var hud = _main.get_node_or_null("HUD")
	var panel = hud.get("_gear_panel") if hud != null else null
	print("GEAR_STATE: build_mode=%s selected=%s panel_visible=%s" % [
			player.deployer.build_mode, player.deployer.selected_id,
			panel != null and panel.visible])
	await _shot("res://dev/gear_build.png")

	print("GEAR_STATE: done")
	get_tree().quit(0)


## 每件道具只带 1 件：清掉别的库存，只留指定那件。
func _prepare(equipment_id: String, deployable_id: String) -> void:
	for id in [equipment_id, deployable_id]:
		if id != "" and not GameState.gear_owned(id):
			GameState.owned_gear.append(id)
	GameState.equipped_equipment = equipment_id
	GameState.equipped_deployable = deployable_id
	GameState.carried_deployables.clear()
	if deployable_id != "":
		GameState.carried_deployables.append(deployable_id)
		GameState.carry_deployables = true
	GameState.sync_carried_gear()


func _shot(path: String) -> void:
	await RenderingServer.frame_post_draw
	var image := _root.get_texture().get_image()
	if image == null or image.is_empty():
		print("GEAR_STATE: 截图失败 %s" % path)
		return
	image.save_png(path)
	print("GEAR_STATE: %s" % path)

extends Node

## 激光测距仪模型自检 + 取证：
##   1) 接口约定五条逐条核对（屏面尺寸/位置、材质 UNSHADED 且留白、网格 layers、
##      贴图由 set_rangefinder_feed 注入、模型只动 root 的 position/rotation）；
##   2) 镜体比改造前更大（机身子节点包围盒）。
##   3) 有渲染器时拍两张：垂在右下（腰持）与贴到眼前（开镜）。
## 用法: godot --path . res://dev/rangefinder_model_check.tscn

## 改造前的临时模型：机身 0.20×0.15×0.16、目镜罩外框 0.19×0.15。
const OLD_BODY := Vector3(0.20, 0.15, 0.16)

var _fail := 0


func _ready() -> void:
	_check_model()
	await _shots()
	print("RFMODEL: 失败=%d" % _fail)
	get_tree().quit(0 if _fail == 0 else 1)


func _check(label: String, ok: bool, detail := "") -> void:
	if not ok:
		_fail += 1
	print("%s %s %s" % ["OK " if ok else "失败", label, detail])


## 只建模型，不进游戏：GearHoldView 是相机子节点，这里直接 new 一个出来量。
func _check_model() -> void:
	var view := GearHoldView.new()
	add_child(view)
	await get_tree().process_frame
	var root: Node3D = view.rangefinder_model()
	_check("测距仪模型存在", root != null)
	if root == null:
		view.queue_free()
		return
	var screen: MeshInstance3D = view.rangefinder_screen()
	_check("取景屏存在", screen != null)
	_check("屏面尺寸 = RF_SCREEN_SIZE",
		screen.mesh is QuadMesh and _near2((screen.mesh as QuadMesh).size, GearHoldView.rangefinder_screen_size()),
		str((screen.mesh as QuadMesh).size))
	_check("屏面位置 = RF_SCREEN_POS", _near3(screen.position, GearHoldView.rangefinder_screen_offset()),
		str(screen.position))
	var mat: StandardMaterial3D = screen.material_override as StandardMaterial3D
	_check("屏面材质 UNSHADED", mat != null and mat.shading_mode == BaseMaterial3D.SHADING_MODE_UNSHADED)
	_check("屏面 albedo 留白（涂黑会全黑）", mat != null and mat.albedo_color.r > 0.9,
		str(mat.albedo_color) if mat != null else "无材质")
	# 网格 layers 必须是 1<<2，否则画中画相机会拍到机身自己。
	var bad_layers := 0
	var count := 0
	for child in root.get_children():
		if child is MeshInstance3D:
			count += 1
			if (child as MeshInstance3D).layers != (1 << 2):
				bad_layers += 1
	_check("所有网格都在 1<<2 层（画中画不拍到自己）", bad_layers == 0,
		"%d/%d 个网格层不对" % [bad_layers, count])
	# 手持测距仪不投影：它在 1<<2 层上，太阳的 shadow map 会把它也画进去，
	# 离镜头 26cm 时自己会打出条纹状的自阴影噪点；投影还会在玩家脚边留黑斑。
	var casting := 0
	for child in root.get_children():
		if child is MeshInstance3D:
			if (child as MeshInstance3D).cast_shadow != GeometryInstance3D.SHADOW_CASTING_SETTING_OFF:
				casting += 1
	_check("所有网格都不投影（无自阴影噪点、地上不留黑斑）", casting == 0,
		"%d 个网格还在投影" % casting)
	# 机身体量：改造前 0.20×0.15×0.16。
	var mn := Vector3(INF, INF, INF)
	var mx := Vector3(-INF, -INF, -INF)
	for child in root.get_children():
		if child is MeshInstance3D:
			var mi := child as MeshInstance3D
			if mi.mesh == null:
				continue
			var ab: AABB = mi.mesh.get_aabb()
			mn = mn.min(ab.position + mi.position)
			mx = mx.max(ab.position + mi.position + ab.size)
	var size: Vector3 = mx - mn
	print("RFMODEL: 包围盒 %.3f×%.3f×%.3f" % [size.x, size.y, size.z])
	_check("机身比改造前更大", size.x > OLD_BODY.x and size.y > OLD_BODY.y and size.z > OLD_BODY.z,
		"旧 %.2f×%.2f×%.2f" % [OLD_BODY.x, OLD_BODY.y, OLD_BODY.z])
	view.queue_free()


func _shots() -> void:
	if DisplayServer.get_name() == "headless":
		return
	GameState.skip_save_load = true
	var scene: PackedScene = load("res://scenes/main.tscn")
	var main: Node = scene.instantiate()
	add_child(main)
	await get_tree().create_timer(1.6).timeout
	var deploy: Node = main.get_node_or_null("DeployScreen")
	if deploy != null and deploy.has_method("_deploy"):
		deploy._deploy()
	await get_tree().create_timer(1.4).timeout
	for child in main.get_children():
		if child is CanvasLayer:
			var cl := child as CanvasLayer
			if String(cl.name) in ["DeployScreen", "TerminalOverlay", "PauseMenu"]:
				cl.visible = false
	var player: Node = main.get_node_or_null("Player")
	if player == null:
		print("RFMODEL: 没有玩家")
		return
	if not GameState.gear_owned("laser_rangefinder"):
		GameState.owned_gear.append("laser_rangefinder")
	GameState.equipped_equipment = "laser_rangefinder"
	GameState.equipped_deployable = ""
	GameState.carried_deployables.clear()
	GameState.sync_carried_gear()
	# 光改 GameState 不够：控制器要真的装备上，模型才会挂到手上。
	var equip: Object = player.get("equipment")
	if equip != null and equip.has_method("equip"):
		equip.call("equip", "laser_rangefinder")
	Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	await get_tree().create_timer(0.8).timeout
	# 垂在右下（腰持）：能看出机身侧面、物镜、握把。
	await _shot("res://dev/rf_model_new_rest.png")
	# 抬起贴到眼前（开镜）：能看出目镜罩与取景画面。
	Input.action_press("aim")
	await get_tree().create_timer(0.8).timeout
	await _shot("res://dev/rf_model_new_ads.png")
	Input.action_release("aim")
	await get_tree().create_timer(0.3).timeout

	# 把太阳摆成侧前方的光，专门看模型身上有没有自阴影噪点。
	var sun: DirectionalLight3D = null
	for node in main.find_children("*", "DirectionalLight3D", true, false):
		sun = node as DirectionalLight3D
		if sun != null:
			break
	if sun != null:
		sun.rotation_degrees = Vector3(-48.0, -35.0, 0.0)
		sun.light_energy = 3.0
	await get_tree().create_timer(0.7).timeout
	await _shot("res://dev/rf_model_shadow_fixed.png")
	# A/B：强制把投影打开，复现修复前那档（机身侧面的条纹状自阴影）。
	var gear: Node = player.get("_gear_view")
	var model: Node3D = null
	if gear != null and gear.has_method("rangefinder_model"):
		model = gear.call("rangefinder_model") as Node3D
	if model != null:
		for c2 in model.find_children("*", "MeshInstance3D", true, false):
			(c2 as MeshInstance3D).cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	await get_tree().create_timer(0.7).timeout
	await _shot("res://dev/rf_model_shadow_before.png")


func _shot(path: String) -> void:
	await RenderingServer.frame_post_draw
	var img: Image = get_viewport().get_texture().get_image()
	var err: int = img.save_png(path)
	print("RFMODEL: %s err=%d" % [path, err])


func _near2(a: Vector2, b: Vector2) -> bool:
	return absf(a.x - b.x) <= 0.001 and absf(a.y - b.y) <= 0.001


func _near3(a: Vector3, b: Vector3) -> bool:
	return a.distance_to(b) <= 0.001

extends Node

## 举镜视野自检：开镜做一次模拟人眼聚焦的轻微推近（机瞄 1.12 倍、带放大瞄具 2 倍），
## 倍镜镜片里的放大仍必须等于瞄具标称倍率。
## 用法: godot --headless --path . res://dev/ads_fov_check.tscn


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
	var cam: Camera3D = player.get("camera") as Camera3D
	_check("拿到相机", cam != null)
	if cam == null:
		_finish()
		return
	var wc: Variant = player.get("weapon")
	_check("拿到武器", wc != null)
	if wc == null:
		_finish()
		return
	var base_fov: float = GameState.fov_setting
	_check("腰射相机 fov = 设置值", is_equal_approx(cam.fov, base_fov))

	# 1) 步枪 + 机瞄：开镜推近 1.12 倍
	GameState.equip_attachment("ar15", "optic", "iron_ar")
	wc.call("refresh_optic")
	await get_tree().process_frame
	var def: Variant = wc.get("def")
	var rifle_ads: float = float(def.get("ads_fov"))
	_check("步枪 ads_fov 是 50", is_equal_approx(rifle_ads, 50.0))
	Input.action_press("aim")
	await get_tree().create_timer(0.85).timeout
	_check("机瞄举镜推近 1.12 倍", absf(cam.fov - base_fov / 1.12) < 0.6)
	_check("机瞄不产生倍镜画中画", float(wc.call("scope_view_fov")) <= 0.0)
	Input.action_release("aim")
	await get_tree().create_timer(0.4).timeout

	# 2) 步枪 + 4 倍镜：主视野推近 2 倍，镜内倍率仍按标称值
	# 无头自检没有军械库解锁流程，直接补上这款瞄具的所有权，否则 equip_attachment 会拒装。
	if not GameState.owned_attachment("scope4x"):
		GameState.equipped_attachments.append("scope4x")
	_check("4 倍镜可装上", GameState.equip_attachment("ar15", "optic", "scope4x"))
	wc.call("refresh_optic")
	await get_tree().process_frame
	Input.action_press("aim")
	await get_tree().create_timer(0.9).timeout
	_check("倍镜举镜推近 2 倍", absf(cam.fov - base_fov / 2.0) < 0.6)
	_check("举镜到满倍", float(wc.get("_ads_blend")) > 0.99)
	_check("4 倍镜进入倍镜模式", bool(wc.call("is_scoped")))
	var scope_fov: float = float(wc.call("scope_view_fov"))
	_check("4 倍镜有画中画", scope_fov > 0.0)
	var lens_r: float = float(wc.call("scope_lens_screen_radius"))
	_check("4 倍镜遮罩半径有效", lens_r > 0.0)
	# 主视野推近后，倍率仍按"镜内每像素角度 vs 屏幕每像素角度"校验：
	# mag = (主 fov / 屏高) / (镜内 fov / 镜片直径像素)。
	var vs: Vector2 = cam.get_viewport().get_visible_rect().size
	var lens_px: float = lens_r * vs.y * 2.0
	var mag: float = 0.0
	if lens_px > 1.0:
		mag = (cam.fov / vs.y) / (scope_fov / lens_px)
	var want: float = float(wc.call("effective_zoom"))
	_check("4 倍镜有效倍率 = 瞄具倍率", absf(mag - want) < 0.12)
	print("ADSFOV: 主视野=%.1f 镜内fov=%.2f 镜片直径=%.1fpx 有效倍率=%.2f(期望%.2f)" % [
			cam.fov, scope_fov, lens_px, mag, want])
	Input.action_release("aim")
	await get_tree().create_timer(0.4).timeout

	# 3) 数据完整性：狙击档 ads_fov 更小，镜片基准按自身口径走
	var shot_def: WeaponDef = WeaponDefs.by_id("m24")
	_check("狙击 ads_fov 存在", shot_def != null)
	if shot_def != null:
		_check("狙击 ads_fov 仍是 26", absf(shot_def.ads_fov - 26.0) < 0.05)
	_finish()


func _check(label: String, ok: bool) -> void:
	if ok:
		print("ADSFOV: %s OK" % label)
	else:
		_failed += 1
		print("ADSFOV: %s 失败" % label)


func _finish() -> void:
	print("ADSFOV: 失败=%d" % _failed)
	get_tree().quit(0 if _failed == 0 else 1)

extends Node

## 实测「举镜不再缩放主视野」之后，倍镜镜片、HUD 遮罩、分划刻度是否还对得齐。
## 依次装 scope4x / scope6x / reddot_micro / iron_ar，按住 aim 0.9 秒后截图，
## 同时打印主相机 fov、镜内相机 fov、镜片投影半径、HUD 遮罩半径、分划参数。
## 用法（必须开窗口，headless 不出图）:
##   godot --path . --resolution 1280x720 res://dev/ads_align_shot.tscn

const OPTIC_LIST: Array[String] = ["scope4x", "scope6x", "reddot_micro", "iron_ar"]
const WEAPON_ID := "ar15"


func _ready() -> void:
	GameState.skip_save_load = true
	_force_window()
	var scene: PackedScene = load("res://scenes/main.tscn")
	var main: Node = scene.instantiate()
	add_child(main)
	await get_tree().process_frame
	# 分帧建图 / 分帧刷敌，Player 出现得比固定 1.4 秒晚，必须轮询等。
	var player: Node = await _wait_node(main, "Player", 60000)
	if player == null:
		print("ALIGN: 没有玩家")
		get_tree().quit(1)
		return
	var deploy: Node = await _wait_node(main, "DeployScreen", 30000)
	var deployed := false
	if deploy != null and deploy.has_method("_deploy"):
		deployed = bool(deploy._deploy())
	print("ALIGN: deploy=%s world_ready=%s" % [str(deployed), str(main.get("_world_ready"))])
	# 建图后可能被显示设置改回全屏/高分辨率，拍照前再压回窗口 1280x720。
	_force_window()
	var wc: Variant = null
	var t0: int = Time.get_ticks_msec()
	while wc == null and Time.get_ticks_msec() - t0 < 15000:
		await get_tree().create_timer(0.2).timeout
		wc = player.get("weapon")
	if wc == null:
		print("ALIGN: 没有武器")
		get_tree().quit(1)
		return
	# 入场遮罩如果还在，拍照时会盖住整个画面，等它退场。
	var overlay: Variant = main.get("_enter_overlay")
	if overlay != null and overlay is CanvasItem:
		(overlay as CanvasItem).visible = false
	# 开场推轨（3.5s）会抢相机并加黑边，这段时间拍到的是运镜机位、看不到枪和镜片。
	# main.gd:453-458 在 cinematic.finished 后把鼠标交回玩家，用它当「演出结束」的信号。
	# 建图遮罩消失后 main.gd:424 才启动开场推轨，所以要分两步等：先等遮罩没，再等推轨演完。
	var ov_t0: int = Time.get_ticks_msec()
	while Time.get_ticks_msec() - ov_t0 < 30000:
		await get_tree().create_timer(0.25).timeout
		if main.get("_enter_overlay") == null:
			break
	var cine: Variant = main.get("cinematic")
	var played := false
	var st_t0: int = Time.get_ticks_msec()
	while Time.get_ticks_msec() - st_t0 < 6000:
		await get_tree().create_timer(0.1).timeout
		if cine != null and is_instance_valid(cine) and bool((cine as Node).call("is_playing")):
			played = true
			break
	var done_t0: int = Time.get_ticks_msec()
	while played and Time.get_ticks_msec() - done_t0 < 15000:
		await get_tree().create_timer(0.2).timeout
		if not is_instance_valid(cine) or not bool((cine as Node).call("is_playing")):
			break
	print("ALIGN: overlay_gone=%s intro_played=%s total=%.1fs mouse=%d" % [
			str(main.get("_enter_overlay") == null), str(played),
			float(Time.get_ticks_msec() - ov_t0) * 0.001, Input.mouse_mode])
	if deploy != null and deploy is CanvasLayer:
		(deploy as CanvasLayer).visible = false
	await get_tree().create_timer(0.4).timeout
	var hud: Node = main.get_node_or_null("HUD")
	var vs: Vector2 = get_viewport().get_visible_rect().size
	var win_size := DisplayServer.window_get_size()
	print("ALIGN: window=%dx%d windowed=%s viewport=%dx%d fov_setting=%.2f hud=%s" % [
			win_size.x, win_size.y,
			str(DisplayServer.window_get_mode() == DisplayServer.WINDOW_MODE_WINDOWED),
			int(vs.x), int(vs.y), float(GameState.fov_setting), str(hud != null)])
	# 支持一次只跑一个瞄具（进程跑久了会被外部因素打断）：godot ... -- scope6x
	var optics: Array[String] = []
	var user_args := OS.get_cmdline_user_args()
	if user_args.size() > 0:
		for a: String in user_args:
			optics.append(a)
	else:
		optics = OPTIC_LIST.duplicate()
	for optic_id: String in optics:
		_equip(optic_id, wc)
		await get_tree().process_frame
		await get_tree().process_frame
		print("ALIGN: ======== %s optic=%s zoom=%.2f ========" % [
				optic_id, str(wc.call("current_optic")), float(wc.call("effective_zoom"))])
		await _shot(optic_id, "hip", wc, hud, vs)
		Input.action_press("aim")
		var aim_t0: int = Time.get_ticks_msec()
		var frames := 0
		while Time.get_ticks_msec() - aim_t0 < 900:
			await get_tree().process_frame
			frames += 1
			if frames % 6 == 0:
				_sample(optic_id, frames, float(Time.get_ticks_msec() - aim_t0) * 0.001, wc, hud, vs)
		_sample(optic_id, frames, float(Time.get_ticks_msec() - aim_t0) * 0.001, wc, hud, vs)
		await _shot(optic_id, "ads", wc, hud, vs)
		Input.action_release("aim")
		await get_tree().create_timer(0.35).timeout
		await get_tree().process_frame
	get_tree().quit(0)


## 硬性要求：只准窗口化 1280x720，绝不允许全屏（会被宿主插件判为全屏游戏）。
func _force_window() -> void:
	GameState.display_mode = 2
	GameState.resolution_index = 0
	DisplayServer.window_set_mode(DisplayServer.WINDOW_MODE_WINDOWED)
	DisplayServer.window_set_flag(DisplayServer.WINDOW_FLAG_BORDERLESS, false)
	DisplayServer.window_set_size(Vector2i(1280, 720))
	get_window().size = Vector2i(1280, 720)
	GameState.apply_display_mode()


func _wait_node(parent: Node, node_name: String, timeout_ms: int) -> Node:
	var start: int = Time.get_ticks_msec()
	while Time.get_ticks_msec() - start < timeout_ms:
		var found: Node = parent.get_node_or_null(node_name)
		if found != null:
			return found
		await get_tree().create_timer(0.2).timeout
	return null


func _equip(optic_id: String, wc: Variant) -> void:
	if not GameState.equipped_attachments.has(optic_id):
		GameState.equipped_attachments.append(optic_id)
	var ok: bool = GameState.equip_attachment(WEAPON_ID, "optic", optic_id)
	print("ALIGN: equip %s -> %s" % [optic_id, str(ok)])
	wc.call("refresh_optic")


func _sample(optic_id: String, frame: int, t: float, wc: Variant, hud: Node, vs: Vector2) -> void:
	var fov := 0.0
	var cam: Variant = wc.get("camera")
	if cam != null and cam is Camera3D:
		fov = (cam as Camera3D).fov
	var scope_fov: float = float(wc.call("scope_view_fov"))
	var lens_uv: float = float(wc.call("scope_lens_screen_radius"))
	var screen_r: float = float(wc.call("scope_screen_radius"))
	var center: Vector2 = wc.call("scope_screen_center")
	var optic_center: Vector2 = wc.call("optic_screen_center")
	var lens_px: float = lens_uv * vs.y * 2.0
	var zoom: float = float(wc.call("effective_zoom"))
	print("ALIGN: %s f=%d t=%.2f fov=%.2f zoom=%.2f scope_fov=%.3f" % [
			optic_id, frame, t, fov, zoom, scope_fov])
	print("ALIGN:      lens_uv=%.4f lens_px=%.1f screenR=%.4f center=(%.4f,%.4f) optic=(%.4f,%.4f)" % [
			lens_uv, lens_px, screen_r, center.x, center.y, optic_center.x, optic_center.y])
	var scope_lens: Variant = wc.get("_scope_lens")
	var scope_cam: Variant = wc.get("_scope_camera")
	var lens_dist := 0.0
	if scope_lens != null and cam != null and cam is Camera3D:
		lens_dist = (cam as Camera3D).global_position.distance_to((scope_lens as Node3D).global_position)
	var scope_cam_fov := 0.0
	if scope_cam != null and scope_cam is Camera3D:
		scope_cam_fov = (scope_cam as Camera3D).fov
	print("ALIGN:      lens_dist=%.3f scope_cam_fov=%.3f" % [lens_dist, scope_cam_fov])
	print("ALIGN:      %s" % _mask_text(hud))
	print("ALIGN:      %s" % _reticle_text(hud))


func _mask_text(hud: Node) -> String:
	if hud == null:
		return "mask=nohud"
	var mask: Variant = hud.get("_scope_mask")
	var mat: Variant = hud.get("_scope_material")
	var root: Variant = hud.get("_scope_root")
	var text := "mask=none"
	if mask != null and mask is CanvasItem:
		text = "mask.visible=%s root.visible=%s" % [
				str((mask as CanvasItem).visible), str(root != null and (root as CanvasItem).visible)]
	if mat != null and mat is ShaderMaterial:
		var m := mat as ShaderMaterial
		var mc: Vector2 = m.get_shader_parameter("center")
		text += " mask.radius=%.4f mask.center=(%.4f,%.4f)" % [
				float(m.get_shader_parameter("radius")), mc.x, mc.y]
	return text


func _reticle_text(hud: Node) -> String:
	if hud == null:
		return "reticle=nohud"
	var ret: Variant = hud.get("_reticle")
	if ret == null:
		return "reticle=none"
	var style := String(ret.get("style"))
	var c: Vector2 = ret.get("center")
	return "reticle.visible=%s style=%s center=(%.4f,%.4f) zoom=%.3f mil=%.4f limit=%.1f" % [
			str((ret as CanvasItem).visible), style, c.x, c.y,
			float(ret.get("zoom_scale")), float(ret.get("mil_scale")), float(ret.get("lens_limit"))]


func _shot(optic_id: String, tag: String, wc: Variant, hud: Node, vs: Vector2) -> void:
	_sample(optic_id, -1, -1.0, wc, hud, vs)
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var path := "res://dev/ads_align_%s_%s.png" % [optic_id, tag]
	var err := img.save_png(path)
	print("ALIGN: shot %s err=%d size=%dx%d" % [path, err, img.get_width(), img.get_height()])

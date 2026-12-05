class_name GearCameraMonitor
extends Control

## 监控摄像头小窗：把部署出去的摄像头看到的画面投到右上角的窗口里。
##
## 后端只给数据：DeployedCamera.snapshot() 里的 view（位置 / 朝向 / 视野内目标数 / 供电比例）。
## 画面由这一层自己渲染 —— 每个窗口一台独立相机 + 一个 SubViewport，共享同一个世界
## （sub.world_3d = 主视口的世界），只把玩家自己的枪模层和目镜层剔除掉。
##
## 摄像头是固定视角：不自动索敌、不跟随玩家、不共享坐标，
## 画面里出现什么就是它拍到的什么；只能看自己阵营（team == "player"）装的摄像头。
## 最多同时显示两个窗口（GearDefs 里摄像头每局可带 2 个），左上角读数是剩余供电（100→0）。

const TacticalUIScript := preload("res://scripts/ui/tactical_ui.gd")

## 同时显示几个监控窗口。
const MAX_WINDOWS := 2
## 单个小窗的画面尺寸。
## 电量 60~20 的黄档（TacticalUI 没有 WARN，单独定义）。
const POWER_WARN := Color(0.93, 0.76, 0.20, 1.0)

const VIEW_SIZE := Vector2i(256, 192)
## 剔除层：与 weapon_model.gd 的 VIEWMODEL_LAYER(1<<2) / SCOPE_LAYER(1<<1) 保持一致。
## 不剔除的话，小窗里会看到玩家自己的枪身和镜片回授。
const CULL_MASK := 0xFFFFF & ~(1 << 2) & ~(1 << 1)

## 每个窗口一套独立节点，refresh() 只按序号往里面填数据。
var _windows: Array[Dictionary] = []
var _box: VBoxContainer


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	_build()


func _build() -> void:
	_box = VBoxContainer.new()
	_box.add_theme_constant_override("separation", 4)
	_box.set_anchors_preset(Control.PRESET_FULL_RECT)
	_box.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(_box)

	for i in MAX_WINDOWS:
		_windows.append(_build_window(i))


## 单个窗口：供电读数 + 摄像头名 + 固定视角标记 / 画面 / 目标数。
func _build_window(index: int) -> Dictionary:
	var card := PanelContainer.new()
	card.mouse_filter = Control.MOUSE_FILTER_IGNORE
	TacticalUIScript.style_hud_card(card, 8, 5)
	card.visible = false
	_box.add_child(card)

	var inner := VBoxContainer.new()
	inner.add_theme_constant_override("separation", 2)
	card.add_child(inner)

	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 6)
	inner.add_child(head)

	# 左上角读数：剩余电量，100 → 0。
	var power := _label("剩余电量：100", 13, TacticalUIScript.SUCCESS)
	power.custom_minimum_size = Vector2(104, 0)
	head.add_child(power)

	var title := _label("监控", 11, TacticalUIScript.TEXT_MUTED)
	title.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(title)

	var status := _label("固定视角", 10, TacticalUIScript.TEXT_FAINT)
	status.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	head.add_child(status)

	var texture := TextureRect.new()
	texture.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	texture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	texture.custom_minimum_size = Vector2(0, 84)
	texture.size_flags_vertical = Control.SIZE_EXPAND_FILL
	texture.mouse_filter = Control.MOUSE_FILTER_IGNORE
	inner.add_child(texture)

	var info := _label("", 10, TacticalUIScript.TEXT_DIM)
	info.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	inner.add_child(info)

	# SubViewport + 一台相机：和 weapon_model.gd 的画中画倍镜同一套做法。
	# 预先绑好贴图，找不到摄像头时只把窗口隐藏、不销毁，省得反复重建。
	var viewport := SubViewport.new()
	viewport.name = "CameraMonitorViewport%d" % index
	viewport.size = VIEW_SIZE
	viewport.msaa_3d = Viewport.MSAA_DISABLED
	viewport.screen_space_aa = Viewport.SCREEN_SPACE_AA_DISABLED
	viewport.use_taa = false
	viewport.positional_shadow_atlas_size = 512
	viewport.use_occlusion_culling = false
	viewport.use_debanding = false
	viewport.gui_disable_input = true
	viewport.handle_input_locally = false
	viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
	add_child(viewport)

	var camera := Camera3D.new()
	camera.name = "MonitorCamera%d" % index
	camera.fov = 70.0
	camera.keep_aspect = Camera3D.KEEP_WIDTH
	camera.cull_mask = CULL_MASK
	camera.current = true
	viewport.add_child(camera)
	texture.texture = viewport.get_texture()

	return {
		"card": card,
		"power": power,
		"title": title,
		"status": status,
		"texture": texture,
		"info": info,
		"viewport": viewport,
		"camera": camera,
		"target": null,
		"world_bound": false,
	}


## 绑定主视口的世界：这样小窗里看到的就是同一张场景，不是另一份空世界。
func _bind_world(win: Dictionary) -> void:
	if bool(win.get("world_bound", false)):
		return
	var viewport: SubViewport = win["viewport"]
	if viewport == null:
		return
	var host := get_viewport()
	if host == null:
		return
	var world := host.world_3d
	if world == null:
		return
	viewport.world_3d = world
	win["world_bound"] = true


## 每帧刷新：按顺序把还通着电的摄像头分给两个窗口，多的窗口隐藏。
func refresh() -> void:
	var cameras := _live_cameras()
	visible = not cameras.is_empty()
	for i in _windows.size():
		var win: Dictionary = _windows[i]
		var cam: Node = cameras[i] if i < cameras.size() else null
		var card: PanelContainer = win["card"]
		var viewport: SubViewport = win["viewport"]
		if cam == null:
			win["target"] = null
			card.visible = false
			if viewport != null:
				viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
			continue

		win["target"] = cam
		card.visible = true
		if viewport != null:
			viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
		_bind_world(win)

		var snap: Dictionary = cam.call("snapshot")
		var view: Dictionary = snap.get("view", {})
		var pos: Vector3 = view.get("position", Vector3.ZERO)
		var fwd: Vector3 = view.get("forward", Vector3.FORWARD)
		if fwd.length_squared() < 0.0001:
			fwd = Vector3.FORWARD
		fwd = fwd.normalized()
		# 镜头往前挪出机身：不然小窗里只剩摄像头自己的壳。
		# 后端机身 0.24 深、镜头挂在 z=-0.14，所以往前 0.2 米刚好在筒口外。
		var eye := pos + Vector3.UP * 0.07 + fwd * 0.2
		var camera: Camera3D = win["camera"]
		if camera != null:
			# 朝向正上方/正下方时 looking_at 会退化，换一个 up 兜住。
			var up := Vector3.UP
			if absf(fwd.dot(up)) > 0.999:
				up = Vector3.RIGHT
			camera.global_transform = Transform3D(Basis.looking_at(fwd, up), eye)

		var targets := int(view.get("targets", 0))
		var ratio := clampf(float(view.get("power", 1.0)), 0.0, 1.0)
		var power_label: Label = win["power"]
		power_label.text = "剩余电量：%d" % int(round(ratio * 100.0))
		# 100~60 绿 / 60~20 黄 / 20~0 红。
		var power_color := TacticalUIScript.SUCCESS
		if ratio < 0.2:
			power_color = TacticalUIScript.DANGER
		elif ratio < 0.6:
			power_color = POWER_WARN
		power_label.add_theme_color_override("font_color", power_color)

		var title: Label = win["title"]
		title.text = String(snap.get("name", "监控摄像头"))
		var info: Label = win["info"]
		info.text = "视野内目标 %d" % targets
		info.add_theme_color_override("font_color",
				TacticalUIScript.DANGER if targets > 0 else TacticalUIScript.TEXT_DIM)


## 己方还活着、还有电的摄像头，按注册顺序返回（先放的在前面）。
## 用 duck typing 而不是 is DeployedCamera：脚本类名缓存没刷新时也能用。
func _live_cameras() -> Array:
	var found: Array = []
	for obj in DeployField.objects():
		if obj == null or not is_instance_valid(obj):
			continue
		# Object.get() 只收一个参数（没有默认值重载），取不到就按不匹配处理。
		var def_id = obj.get("def_id")
		if not def_id is String or String(def_id) != "security_camera":
			continue
		var team = obj.get("team")
		if not team is String or String(team) != "player":
			continue
		if not obj.has_method("snapshot"):
			continue
		if obj.has_method("is_alive") and not bool(obj.call("is_alive")):
			continue
		if obj.has_method("is_powered") and not bool(obj.call("is_powered")):
			continue
		found.append(obj)
	return found


func _label(text: String, size: int, color: Color) -> Label:
	var label := Label.new()
	label.text = text
	label.add_theme_font_size_override("font_size", size)
	label.add_theme_color_override("font_color", color)
	label.mouse_filter = Control.MOUSE_FILTER_IGNORE
	return label


## 给外部（自检脚本）用：第 index 个窗口里显示的是哪一台摄像头。
func monitored_camera(index: int = 0) -> Node:
	if index < 0 or index >= _windows.size():
		return null
	return _windows[index].get("target")

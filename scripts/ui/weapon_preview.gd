class_name WeaponPreview
extends Control

## 配装页的枪械 3D 预览：独立 SubViewport，只放枪模和两盏灯，
## 不参与主场景渲染，也不会盖住任何面板 —— 它是详情列里的一块普通控件。

const VIEW_SIZE := Vector2i(560, 320)
const BG := Color(0.055, 0.055, 0.065, 1.0)
## 机位：斜前上方，能同时看到枪身侧面和顶部导轨。
const CAM_DIR := Vector3(0.95, 0.34, 0.30)
## 拖拽灵敏度（每像素转多少弧度）：横向是左右转，纵向是绕枪管轴滚转。
const DRAG_YAW := 0.011
const DRAG_ROLL := 0.011
const ROLL_LIMIT := 1.15
const DEFAULT_YAW := 0.35
## 滚轮缩放：1.0 是默认取景，往下缩小、往上放大。
const ZOOM_STEP := 1.12
const ZOOM_MIN := 0.55
const ZOOM_MAX := 2.2

var _viewport: SubViewport
var _camera: Camera3D
var _holder: Node3D
## 俯仰（上下翻转）挂在外圈、偏航（左右转）挂在内圈：
## 外圈绕世界 X 轴，所以无论左右转到什么角度，上下都只是把枪翻起来/压下去，
## 不会像单节点欧拉旋转那样叠出“乱转”。
var _yaw_node: Node3D
## 滚转（绕枪管轴）挂在内圈，左右转不影响它，两者互不干扰。
var _roll_node: Node3D
var _yaw := DEFAULT_YAW
var _roll := 0.0
## 换配件会整页重建预览节点，所以视角状态存在 static 上：
## 同一把枪换了配件，镜头保持原角度，不会“啪”地转回去。
static var _sticky_weapon := ""
static var _sticky_yaw := DEFAULT_YAW
static var _sticky_roll := 0.0
static var _sticky_zoom := 1.0
var _zoom := 1.0
var _base_dist := 1.0
var _center := Vector3.ZERO
var _dragging := false
var _last_roll := 0.0
var _current := ""
var _pending := ""


func _ready() -> void:
	custom_minimum_size = Vector2(0, 150)
	size_flags_horizontal = Control.SIZE_EXPAND_FILL
	# 要接收鼠标拖拽，就不能 IGNORE；但只吃自己矩形内的左键，滚轮仍交给外层滚动容器。
	mouse_filter = Control.MOUSE_FILTER_STOP
	mouse_default_cursor_shape = Control.CURSOR_DRAG
	clip_contents = true

	_viewport = SubViewport.new()
	_viewport.size = VIEW_SIZE
	_viewport.own_world_3d = true
	_viewport.transparent_bg = false
	_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_viewport.msaa_3d = Viewport.MSAA_4X
	add_child(_viewport)

	var env := WorldEnvironment.new()
	var e := Environment.new()
	e.background_mode = Environment.BG_COLOR
	e.background_color = BG
	e.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	e.ambient_light_color = Color(0.64, 0.65, 0.67)
	e.ambient_light_energy = 0.55
	env.environment = e
	_viewport.add_child(env)

	var key := DirectionalLight3D.new()
	key.rotation_degrees = Vector3(-42.0, 38.0, 0.0)
	key.light_energy = 1.15
	key.light_color = Color(1.0, 0.97, 0.92)
	_viewport.add_child(key)

	var rim := DirectionalLight3D.new()
	rim.rotation_degrees = Vector3(-16.0, -150.0, 0.0)
	rim.light_energy = 0.85
	rim.light_color = Color(0.80, 0.83, 0.88)
	_viewport.add_child(rim)

	# 顶光：只打顶面。瞄具装在导轨最高处，顶部会明显偏冷，枪身侧面仍是主光的暖灰。
	var top := DirectionalLight3D.new()
	top.rotation_degrees = Vector3(-88.0, 12.0, 0.0)
	top.light_energy = 0.45
	top.light_color = Color(0.88, 0.89, 0.92)
	_viewport.add_child(top)

	_holder = Node3D.new()
	_viewport.add_child(_holder)
	_yaw_node = Node3D.new()
	_holder.add_child(_yaw_node)
	_roll_node = Node3D.new()
	_yaw_node.add_child(_roll_node)

	_camera = Camera3D.new()
	_camera.fov = 32.0
	_camera.near = 0.02
	_camera.far = 20.0
	_viewport.add_child(_camera)

	var tex := TextureRect.new()
	tex.texture = _viewport.get_texture()
	tex.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	# 视口尺寸跟着控件走，画面按比例铺满，不再出现黑边框把枪挤小。
	# 控件是宽扁的（详情列很宽），等比居中缩放，枪不会被横向拉长。
	tex.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	tex.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	tex.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(tex)

	set_process(true)
	_sync_viewport()
	# 调用方常常先 show_weapon() 再 add_child()，这里补上排队的那把枪。
	if _pending != "":
		var queued := _pending
		_pending = ""
		show_weapon(queued)


func show_weapon(weapon_id: String) -> void:
	if _holder == null:
		_pending = weapon_id
		return
	if weapon_id == _current and _roll_node.get_child_count() > 0:
		return
	_dragging = false
	if weapon_id == _sticky_weapon:
		_yaw = _sticky_yaw
		_roll = _sticky_roll
		_zoom = _sticky_zoom
	else:
		_yaw = DEFAULT_YAW
		_roll = 0.0
		_zoom = 1.0
		_sticky_weapon = weapon_id
	_current = weapon_id
	for child in _roll_node.get_children():
		child.queue_free()
	if weapon_id == "":
		return
	var def: WeaponDef = WeaponDefs.by_id(weapon_id)
	if def == null:
		return
	var attachments: Dictionary = {}
	for slot: String in Items.SLOTS:
		var aid := GameState.get_attachment(weapon_id, slot)
		if aid != "":
			attachments[slot] = aid
	# 瞄具是挂在 WeaponDef.optic 上的（不是按 slot 查表），默认值来自枪本身；
	# 换瞄具时必须把选中的那只塞进副本，否则预览永远显示出厂瞄具。
	var preview_def: WeaponDef = def
	var optic_id := String(attachments.get("optic", ""))
	if optic_id != "" and optic_id != def.optic:
		preview_def = def.duplicate() as WeaponDef
		preview_def.optic = optic_id
		preview_def.optic_mode = 0
	var model: Node3D = WeaponModel.build(preview_def, false, attachments)
	if model == null:
		return
	_roll_node.add_child(model)
	_frame_model(model)


## 按模型包围盒摆机位：长枪与手枪都用同一个视锥，不需要各调一遍。
func _frame_model(model: Node3D) -> void:
	# 量包围盒前先归零：上一把枪留下的轴心位移/旋转会被算进 AABB，
	# 换枪次数一多枪就会越跑越偏。
	_holder.position = Vector3.ZERO
	_holder.rotation = Vector3.ZERO
	_yaw_node.position = Vector3.ZERO
	_yaw_node.rotation = Vector3.ZERO
	_roll_node.rotation = Vector3.ZERO
	model.position = Vector3.ZERO
	var box := AABB()
	var has := false
	for node in model.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		var b: AABB = mi.global_transform * mi.mesh.get_aabb()
		if not has:
			box = b
			has = true
		else:
			box = box.merge(b)
	if not has:
		box = AABB(Vector3(-0.4, -0.1, -0.4), Vector3(0.8, 0.4, 0.8))
	var center := box.get_center()
	var radius := maxf(box.size.length() * 0.5, 0.12)
	# 视口是宽扁的（外面套了 2.4:1 的 AspectRatioContainer），
	# 垂直视角是窄边，按它算距离、系数 0.7 让枪撑到画面的六成左右。
	var dist := radius / tan(deg_to_rad(_camera.fov * 0.5)) * 0.5
	_base_dist = dist
	_center = center
	# 旋转轴放在模型包围盒中心：滚转与左右转动都是“原地转”，
	# 否则绕模型原点转会整把枪甩出画框（以前像乱转就是这个原因）。
	_holder.position = center
	model.position = -center
	_place_camera()


## 视口尺寸跟控件一致；只改尺寸不重建，切换选中枪时不会闪。
func _sync_viewport() -> void:
	if _viewport == null:
		return
	var target := Vector2i(maxi(int(size.x), 64), maxi(int(size.y), 64))
	if _viewport.size != target:
		_viewport.size = target


func _notification(what: int) -> void:
	if what == NOTIFICATION_RESIZED:
		_sync_viewport()


func _gui_input(event: InputEvent) -> void:
	var button := event as InputEventMouseButton
	if button != null and button.button_index == MOUSE_BUTTON_WHEEL_UP and button.pressed:
		_apply_zoom(1.0 / ZOOM_STEP)
		accept_event()
		return
	if button != null and button.button_index == MOUSE_BUTTON_WHEEL_DOWN and button.pressed:
		_apply_zoom(ZOOM_STEP)
		accept_event()
		return
	if button != null and button.button_index == MOUSE_BUTTON_LEFT:
		_dragging = button.pressed
		accept_event()
		return
	var motion := event as InputEventMouseMotion
	if motion != null and _dragging:
		_apply_drag(motion.relative)
		accept_event()


func _input(event: InputEvent) -> void:
	# 光标拖出预览框之后也要继续跟手，否则快速一划就断掉。
	if not _dragging:
		return
	var button := event as InputEventMouseButton
	if button != null and button.button_index == MOUSE_BUTTON_LEFT and not button.pressed:
		# 在预览框外面松手也要结束拖拽，不然会一直粘着鼠标转。
		_dragging = false
		return
	var motion := event as InputEventMouseMotion
	if motion != null:
		_apply_drag(motion.relative)


## 拖拽换算成模型自转：横向左右转，纵向绕枪管轴滚转（能看到枪的顶面/底面）。
func _apply_drag(relative: Vector2) -> void:
	_yaw = fposmod(_yaw + relative.x * DRAG_YAW, TAU)
	_roll = clampf(_roll - relative.y * DRAG_ROLL, -ROLL_LIMIT, ROLL_LIMIT)


## 滚轮缩放只改机位距离，模型与灯光不动，所以不会出现明暗跳变。
func _apply_zoom(factor: float) -> void:
	_zoom = clampf(_zoom * factor, ZOOM_MIN, ZOOM_MAX)
	_place_camera()


func _place_camera() -> void:
	if _camera == null:
		return
	# 滚转角越大画面越高，退一点保证枪不被窄带切掉。
	var pull := 1.0 + absf(sin(_roll)) * 0.35
	_camera.global_position = _center + CAM_DIR.normalized() * _base_dist * _zoom * pull
	_camera.look_at(_center, Vector3.UP)


func _process(_delta: float) -> void:
	if _roll_node.get_child_count() == 0:
		return
	_yaw_node.rotation = Vector3(0.0, _yaw, 0.0)
	_roll_node.rotation = Vector3(0.0, 0.0, _roll)
	_sticky_yaw = _yaw
	_sticky_roll = _roll
	_sticky_zoom = _zoom
	if not is_equal_approx(_roll, _last_roll):
		_last_roll = _roll
		_place_camera()


## 探针用：当前摆件数量与包围盒尺寸。
func debug_info() -> Dictionary:
	var box := AABB()
	var has := false
	for node in _roll_node.find_children("*", "MeshInstance3D", true, false):
		var mi := node as MeshInstance3D
		if mi == null or mi.mesh == null:
			continue
		var b: AABB = mi.global_transform * mi.mesh.get_aabb()
		box = b if not has else box.merge(b)
		has = true
	return {"id": _current, "meshes": _roll_node.find_children("*", "MeshInstance3D", true, false).size(),
		"size": box.size if has else Vector3.ZERO}

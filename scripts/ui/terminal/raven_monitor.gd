extends Node3D

## 房间显示器：桌面系统渲染在 terminal_desktop 的 SubViewport 里，这里只负责
## 屏幕面、外壳、支架，以及把鼠标光标换算成 viewport 坐标（画中画模式）。

const TacticalUIScript := preload("res://scripts/ui/tactical_ui.gd")
const SCREEN_SIZE := Vector2(2.0, 1.125)

var screen: MeshInstance3D
var _desktop: Node
var _interactive := false


func _ready() -> void:
	_build_shell()


func _build_shell() -> void:
	screen = MeshInstance3D.new()
	var quad := QuadMesh.new()
	quad.size = SCREEN_SIZE
	screen.mesh = quad
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	screen.material_override = mat
	# 屏幕面贴在机柜朝观察者的一侧：face() 用 look_at 让节点 -Z 指向观察者，
	# 所以观察者在 -Z 那一侧；框盒 z 跨 -0.02..0.02，屏幕面放 -0.021 才不会被框挡住。
	screen.position = Vector3(0.0, 0.0, -0.021)
	# QuadMesh 的正面是 +Z、UV 也按正面定义。不转 180° 的话观察者看到的是背面，
	# 桌面在显示器上是左右镜像的（玩家报的「终端显示错误」）。
	screen.rotation_degrees.y = 180.0
	add_child(screen)

	var frame := MeshInstance3D.new()
	var box := BoxMesh.new()
	box.size = Vector3(SCREEN_SIZE.x + 0.06, SCREEN_SIZE.y + 0.06, 0.04)
	frame.mesh = box
	var fmat := StandardMaterial3D.new()
	fmat.albedo_color = Color(0.06, 0.06, 0.07)
	frame.material_override = fmat
	add_child(frame)

	var stand := MeshInstance3D.new()
	var post := BoxMesh.new()
	# 支柱高度决定屏幕在桌面上的高度：屏幕中心与坐姿视线同高（1.44 m）。
	post.size = Vector3(0.06, 0.16, 0.06)
	stand.mesh = post
	stand.position = Vector3(0.0, -SCREEN_SIZE.y * 0.5 - 0.08, -0.02)
	var smat := StandardMaterial3D.new()
	smat.albedo_color = Color(0.08, 0.08, 0.09)
	stand.material_override = smat
	add_child(stand)


## 让屏幕正面朝着观察者。
func face(viewer_point: Vector3) -> void:
	var flat := Vector3(viewer_point.x, global_position.y, viewer_point.z)
	if flat.distance_to(global_position) < 0.01:
		return
	look_at(flat, Vector3.UP)


func set_screen_texture(tex: Texture2D) -> void:
	if screen == null:
		return
	var mat: StandardMaterial3D = screen.material_override
	mat.albedo_texture = tex
	mat.emission_enabled = true
	mat.emission_texture = tex
	mat.emission_energy_multiplier = 0.8


func bind_desktop(desktop: Node) -> void:
	_desktop = desktop
	desktop.call("bind_world_host", self)


func set_interactive(on: bool) -> void:
	_interactive = on


## 屏幕坐标 → 屏幕面上的 UV；没打中返回 (-1, -1)。
## 必须用屏幕面自己的变换求交：它离机柜中心有 -0.021 的偏移，且绕 Y 转了 180°，
## 用机柜节点的 to_local 会让 uv.x 左右颠倒，点左边命中右边（画中画点击错位）。
func _ray_to_uv(at: Vector2) -> Vector2:
	var cam := get_viewport().get_camera_3d()
	if cam == null or screen == null:
		return Vector2(-1.0, -1.0)
	var from := cam.project_ray_origin(at)
	var dir := cam.project_ray_normal(at)
	# 平面法线取屏幕面正面（局部 +Z）在世界里的方向。
	var normal := screen.global_transform.basis.z.normalized()
	var denom := dir.dot(normal)
	if abs(denom) < 0.0001:
		return Vector2(-1.0, -1.0)
	# 平面方程用屏幕面自身中心；t 必须为正才在摄像机前方。
	var t := (screen.global_position - from).dot(normal) / denom
	if t <= 0.0:
		return Vector2(-1.0, -1.0)
	var local := screen.to_local(from + dir * t)
	# QuadMesh 居中：x∈[-w/2,w/2]、y∈[-h/2,h/2]；UV 左上 (0,0) 右下 (1,1)。
	var uv := Vector2(local.x / SCREEN_SIZE.x + 0.5, 0.5 - local.y / SCREEN_SIZE.y)
	if uv.x < 0.0 or uv.x > 1.0 or uv.y < 0.0 or uv.y > 1.0:
		return Vector2(-1.0, -1.0)
	return uv


func _input(event: InputEvent) -> void:
	if not _interactive or not is_instance_valid(_desktop):
		return
	# 桌面开着时键盘也要进 SubViewport：搜索框、关闭窗口的 ESC 都靠它。
	# 以前只转发鼠标，ARCHIVE 的搜索框根本打不进字（玩家报的「搜索用不了」）。
	if event is InputEventKey:
		if not bool(_desktop.call("is_open")):
			return
		_desktop.call("push_screen_event", event, Vector2.ZERO)
		get_viewport().set_input_as_handled()
		return
	if not (event is InputEventMouse):
		return
	var uv := _ray_to_uv(event.position)
	if uv.x < 0.0:
		return
	var vp_size: Vector2i = _desktop.call("view_size")
	_desktop.call("push_screen_event", event, uv * Vector2(vp_size))
	get_viewport().set_input_as_handled()

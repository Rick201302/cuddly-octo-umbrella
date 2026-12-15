extends StaticBody3D

## 可接入的终端机柜：桌体 + 显示器 + 键盘 + 机箱。
## 走近并面向它按 F 打开全屏终端；标签常显在机柜上方。
## 关卡/任务系统只认 interact_radius()，和 mission_prop 的约定保持一致。

const INTERACT_RADIUS := 2.6

var title := "中继终端"
## 走近时显示的提示文案；RAVEN 桌面用「使用 · 终端」，darkport 入侵机柜保持默认。
var hint_text := "[F] 接入终端"
## 关卡数据路径（addons 下的副本）；由 main.gd 在 setup 时指定。
var level_path := "res://addons/darkport/core/breach_core/data/levels/relay_01.json"

var _player: Node3D
var _overlay: Node
var _hint: Label3D
var _screen_mat: StandardMaterial3D
var _own_display: Node3D


func setup(text: String, hint: String = "") -> void:
	title = text
	if hint != "":
		hint_text = hint


func bind(player_ref: Node3D, overlay_ref: Node) -> void:
	_player = player_ref
	_overlay = overlay_ref


## 由真显示器接管时调用：藏掉自带的假屏幕与外壳，只留桌体和机箱。
func hide_own_display() -> void:
	if _own_display != null:
		_own_display.visible = false


## 由整套房间模型接管时调用：藏掉机柜自己拼的桌子、键盘、机箱与指示灯。
## 碰撞、提示标签、OwnDisplay 都保留，所以接入逻辑不受影响。
func hide_builtin_models() -> void:
	for child in get_children():
		if child is MeshInstance3D:
			child.visible = false


## 与 MissionDirector 的判定保持一致。
func interact_radius() -> float:
	return INTERACT_RADIUS


func _ready() -> void:
	add_to_group("terminal_prop")
	_build_body()
	_build_label()


func _process(_delta: float) -> void:
	if _player == null or not is_instance_valid(_player):
		return
	if _overlay == null or not is_instance_valid(_overlay):
		return
	# 终端打开时仍要每帧检查关闭状态，否则 is_open=true 会直接 return，
	# 导致关掉桌面后 _hint 永远不再显示、F 也不再响应（用户报的「进一次就再也进不去」）。
	var overlay_open := _overlay != null and is_instance_valid(_overlay) and bool(_overlay.call("is_open"))

	var to := _player.global_position - global_position
	var flat := Vector3(to.x, 0.0, to.z)
	# 只看距离，不再要求玩家朝着机柜：以前背对/侧对就不显示提示也按不了 F，
	# 玩家感受到的是「绕到某个方向才能进」。机柜就摆在房间正中，靠得够近就该能用。
	var near := not overlay_open and flat.length() <= INTERACT_RADIUS
	if _hint != null:
		_hint.visible = near
	if near and Input.is_action_just_pressed("interact"):
		_overlay.call("open", level_path)


# ---------------------------------------------------------------- 建模

func _build_body() -> void:
	# 桌面
	_box(Vector3(0.0, 0.74, 0.0), Vector3(2.30, 0.06, 0.78), Color(0.30, 0.28, 0.26))
	for sx in [-1.06, 1.06]:
		for sz in [-0.30, 0.30]:
			_box(Vector3(sx, 0.36, sz), Vector3(0.06, 0.72, 0.06), Color(0.24, 0.23, 0.22))
	# 自带的假显示器收进 _own_display：房间里有真屏幕（RAVEN 桌面）时整块藏掉，
	# 否则两块屏叠在一起，玩家看到的是「显示器内容和实际操作对不上」。
	_own_display = Node3D.new()
	_own_display.name = "OwnDisplay"
	add_child(_own_display)
	# 显示器底座与支柱
	_box(Vector3(0.0, 0.78, -0.06), Vector3(0.34, 0.03, 0.22), Color(0.20, 0.20, 0.21), _own_display)
	_box(Vector3(0.0, 0.92, -0.06), Vector3(0.07, 0.28, 0.07), Color(0.20, 0.20, 0.21), _own_display)
	# 显示器外壳与前框
	_box(Vector3(0.0, 1.16, -0.10), Vector3(0.92, 0.58, 0.07), Color(0.14, 0.14, 0.15), _own_display)
	# 屏幕（自发光，看起来是开着的）
	var screen := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = Vector3(0.84, 0.50, 0.02)
	screen.mesh = mesh
	_screen_mat = StandardMaterial3D.new()
	_screen_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_screen_mat.albedo_color = Color(0.04, 0.10, 0.05)
	_screen_mat.emission_enabled = true
	_screen_mat.emission = Color(0.10, 0.55, 0.16)
	_screen_mat.emission_energy_multiplier = 0.9
	screen.material_override = _screen_mat
	screen.position = Vector3(0.0, 1.16, -0.135)
	screen.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	_own_display.add_child(screen)
	# 键盘
	_box(Vector3(0.0, 0.78, -0.30), Vector3(0.52, 0.03, 0.17), Color(0.18, 0.18, 0.19))
	# 机箱
	_box(Vector3(0.95, 0.24, 0.10), Vector3(0.22, 0.48, 0.46), Color(0.16, 0.16, 0.17))
	# 机柜工作灯
	var led := MeshInstance3D.new()
	var led_mesh := BoxMesh.new()
	led_mesh.size = Vector3(0.04, 0.04, 0.02)
	led.mesh = led_mesh
	var led_mat := StandardMaterial3D.new()
	led_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	led_mat.albedo_color = Color(0.35, 1.0, 0.45)
	led_mat.emission_enabled = true
	led_mat.emission = Color(0.35, 1.0, 0.45)
	led_mat.emission_energy_multiplier = 3.0
	led.material_override = led_mat
	led.position = Vector3(0.95, 0.45, -0.14)
	add_child(led)
	# 碰撞：一个整体方块，子弹能打中、玩家撞不进去
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(2.4, 1.5, 0.9)
	shape.shape = box
	shape.position = Vector3(0.0, 0.75, -0.02)
	add_child(shape)


func _box(pos: Vector3, size: Vector3, color: Color, parent: Node = null) -> void:
	var mi := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = size
	mi.mesh = mesh
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = 0.8
	mi.material_override = mat
	mi.position = pos
	(parent if parent != null else self).add_child(mi)


func _build_label() -> void:
	_hint = Label3D.new()
	_hint.text = hint_text
	_hint.font_size = 40
	_hint.pixel_size = 0.004
	_hint.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	_hint.outline_size = 8
	_hint.modulate = Color(0.45, 1.0, 0.55)
	# 显示器（真屏幕）占 y≈0.88~2.00，提示字要压在它上沿之上，否则被屏幕挡住看不见。
	_hint.position = Vector3(0.0, 2.15, 0.0)
	_hint.visible = false
	add_child(_hint)

class_name C130Flyby
extends Node3D

## 空投前的运输机过场：一架 C-130 从地图一侧低空掠过投放点，飞到时从尾舱口放箱子。
## 纯程序化几何，尺寸按真机（长 29.8m / 翼展 40.4m / 高 11.7m），放大尺度看轮廓就够。
## 飞机不参与物理和碰撞，只是过场动画，飞完自己 queue_free。

signal finished

const BODY_LEN := 29.8
const WING_SPAN := 40.4
## 巡航速度。原来 78 米/秒太赶，从进场到离场只有几秒，玩家刚抬头就没了。
const CRUISE_SPEED := 42.0
## 投放到落点的水平偏差容忍：飞机在落点上方这个半径内就算过顶。
const DROP_RADIUS := 26.0
## 机体离地高度。压低到 64 米：太高的话从地面看只剩一个淡点，
## 玩家根本看不出头顶飞过去的是运输机。
const FLY_HEIGHT := 64.0
## 从地图外多远处进场，够远才不会凭空出现。
const ENTRY_MARGIN := 320.0
## 桨叶转一圈的秒数。0.14 秒一圈（约 7 转/秒）在 60 帧下每帧转 43°，
## 四片桨叶间隔正好 90°，两步就跨过一个桨叶位，看上去像静止或倒转；
## 0.40 秒一圈每帧约 15°，肉眼能明确看出在正转。
const PROP_TURN_PERIOD := 0.40

var _drop_pos := Vector3.ZERO
var _on_drop := Callable()
var _dropped := false
var _dir := Vector3.FORWARD
var _propellers: Array[Node3D] = []
var _engine: AudioStreamPlayer3D
var _ended := false


func _ready() -> void:
	_build()
	_build_engine_audio()


## 涡桨声挂在机体上跟着飞。3D 衰减负责"由远及近再远去"，
## pitch 按径向速度算多普勒：飞机朝你飞时被压缩、掠过时音高会往下掉。
func _build_engine_audio() -> void:
	_engine = AudioStreamPlayer3D.new()
	_engine.name = "Engine"
	_engine.stream = Sfx.c130_loop()
	_engine.unit_size = 46.0
	_engine.max_distance = 900.0
	_engine.attenuation_model = AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE
	_engine.volume_db = -1.0
	add_child(_engine)
	_engine.play()


func _update_doppler() -> void:
	if _engine == null or not is_instance_valid(_engine):
		return
	var listener := get_tree().get_first_node_in_group("player") as Node3D
	if listener == null:
		return
	var to_listener := listener.global_position - global_position
	var dist := maxf(to_listener.length(), 1.0)
	# 正数 = 正在远离。声速取 343 m/s。
	var radial := _dir.dot(to_listener / dist) * CRUISE_SPEED
	_engine.pitch_scale = clampf(343.0 / (343.0 + radial), 0.72, 1.34)


## 从 drop_pos 的反方向飞过来，过顶时回调 on_drop（只回调一次）。
func flyover(drop_pos: Vector3, on_drop: Callable) -> void:
	_drop_pos = drop_pos
	_on_drop = on_drop
	# 航向随机取一个方位，避免每局都从同一个方向来。
	var yaw := randf() * TAU
	_dir = Vector3(sin(yaw), 0.0, cos(yaw))
	var start := drop_pos - _dir * ENTRY_MARGIN
	start.y = drop_pos.y + FLY_HEIGHT
	global_position = start
	look_at(global_position + _dir, Vector3.UP)


func _process(delta: float) -> void:
	if _ended:
		return
	global_position += _dir * CRUISE_SPEED * delta
	_update_doppler()
	if not _dropped:
		var flat := Vector2(global_position.x - _drop_pos.x, global_position.z - _drop_pos.z)
		if flat.length() <= DROP_RADIUS:
			_dropped = true
			if _on_drop.is_valid():
				_on_drop.call()
	var passed := Vector2(global_position.x - _drop_pos.x, global_position.z - _drop_pos.z)
	if passed.length() > ENTRY_MARGIN:
		_ended = true
		finished.emit()
		queue_free()


func _build() -> void:
	var skin := StandardMaterial3D.new()
	# metallic 必须为 0：金属度会把天空整片反射到机身上，远看整机就变成和天空一样的浅色。
	# 机身高光的来源是 roughness，不是金属度。
	skin.albedo_color = Color(0.20, 0.22, 0.19)
	skin.metallic = 0.0
	skin.roughness = 0.95
	var dark := StandardMaterial3D.new()
	dark.albedo_color = Color(0.08, 0.09, 0.08)
	dark.metallic = 0.0
	dark.roughness = 0.95
	# 桨叶单独用浅灰：机体在 64 米高空，近黑的桨叶从地面看只是个黑点，看不出在转。
	var blade_mat := StandardMaterial3D.new()
	blade_mat.albedo_color = Color(0.62, 0.64, 0.60)
	blade_mat.metallic = 0.0
	blade_mat.roughness = 0.9
	# 桨尖亮黄：四片桨叶同色、四台同相位时，远看只是一团灰，分不出在转也没有方向感。
	var blade_tip_mat := StandardMaterial3D.new()
	blade_tip_mat.albedo_color = Color(0.72, 0.56, 0.10)
	blade_tip_mat.metallic = 0.0
	blade_tip_mat.roughness = 0.8

	# 机身：一段方中带圆的长条（用八棱柱近似），机头略收。
	var body := MeshInstance3D.new()
	var body_mesh := CylinderMesh.new()
	body_mesh.top_radius = 2.05
	body_mesh.bottom_radius = 2.05
	body_mesh.height = BODY_LEN
	body_mesh.radial_segments = 8
	body_mesh.rings = 1
	body.mesh = body_mesh
	body.rotation_degrees = Vector3(90, 0, 0)
	body.material_override = skin
	add_child(body)

	# 机头锥
	_box(Vector3(2.6, 2.2, 3.4), Vector3(0, 0.35, -BODY_LEN * 0.5 - 1.2), skin)
	# 上单翼：机背上方一块扁平长板
	_box(Vector3(WING_SPAN, 0.34, 4.2), Vector3(0, 1.55, -1.2), skin)
	# 平尾
	_box(Vector3(13.0, 0.28, 2.6), Vector3(0, 1.10, BODY_LEN * 0.5 - 1.4), skin)
	# 垂尾
	_box(Vector3(0.32, 6.4, 4.6), Vector3(0, 4.2, BODY_LEN * 0.5 - 1.6), skin)

	# 四台涡桨：短舱挂在内侧机翼前缘，桨盘正贴在短舱前端（短舱前端 z = -3.9）。
	# 桨轴就是机身纵轴（局部 -Z 是机头），所以桨盘绕局部 Z 转、盘面正对前方。
	for x in [-11.5, -5.6, 5.6, 11.5]:
		var nacelle := _box(Vector3(2.0, 1.5, 4.6), Vector3(x, 1.30, -1.6), dark)
		nacelle.name = "Nacelle_%d" % int(x)
		var prop := Node3D.new()
		prop.name = "Prop_%d" % int(x)
		# 原来放在 -4.1，跟短舱之间留了 0.2 米缝，从侧面看桨盘像悬空的一片板。
		prop.position = Vector3(x, 1.30, -4.02)
		# 四台初相位各自错开：同一相位时四片桨叶一起闪，会被看成一块整体在抖。
		prop.rotation.z = deg_to_rad(randf_range(0.0, 90.0))
		add_child(prop)
		# 四片桨叶按 90° 均分（原来写 45°，四片挤在半个桨盘里，重心偏、不是风车形）。
		# 桨径取 4.1 米，和真机 C-130 的桨盘同尺寸。
		for i in 4:
			var blade := MeshInstance3D.new()
			var bm := BoxMesh.new()
			bm.size = Vector3(0.26, 4.1, 0.10)
			blade.mesh = bm
			blade.material_override = blade_mat
			blade.rotation_degrees = Vector3(0, 0, i * 90.0)
			# 27° 桨距：绕桨叶自身长轴扭一下，转动时迎光面一直在变，
			# 平面十字无论转到哪都长一个样，加了桨距才看得出"真的在转"。
			blade.rotate_object_local(Vector3.UP, deg_to_rad(27.0))
			prop.add_child(blade)
			var tip := MeshInstance3D.new()
			var tm := BoxMesh.new()
			tm.size = Vector3(0.27, 0.52, 0.11)
			tip.mesh = tm
			tip.material_override = blade_tip_mat
			tip.position = Vector3(0.0, 1.76, 0.0)
			blade.add_child(tip)
		# 桨毂整流罩：尖头朝机头（-Z），把桨盘中心固定在短舱轴线上。
		var spinner := MeshInstance3D.new()
		var sm := CylinderMesh.new()
		sm.top_radius = 0.34
		sm.bottom_radius = 0.02
		sm.height = 0.55
		sm.radial_segments = 12
		spinner.mesh = sm
		spinner.material_override = blade_mat
		spinner.rotation_degrees = Vector3(90, 0, 0)
		spinner.position = Vector3(0.0, 0.0, -0.30)
		prop.add_child(spinner)
		# 淡扫掠盘：只负责给远处一个"在转"的圆面提示，不投阴影、不挡机身。
		var disc := MeshInstance3D.new()
		var dm := CylinderMesh.new()
		dm.top_radius = 2.05
		dm.bottom_radius = 2.05
		dm.height = 0.04
		dm.radial_segments = 24
		disc.mesh = dm
		disc.rotation_degrees = Vector3(90, 0, 0)
		disc.material_override = _disc_material()
		disc.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
		prop.add_child(disc)
		# 转速/写法照直升机主旋翼（support_director.gd 的 MainRotor）：
		# 用 tween 而不是 _process 累加，帧率不影响转速、节点销毁时 tween 自动释放；
		# as_relative() 不能省，绝对值写法只在第一圈有效。
		var spin := prop.create_tween().set_loops()
		spin.tween_property(prop, "rotation:z", TAU, PROP_TURN_PERIOD).as_relative()
		_propellers.append(prop)

	# 尾舱口：一块比机身暗的板，箱子从这里"放下"
	_box(Vector3(2.4, 2.4, 0.2), Vector3(0, -0.9, BODY_LEN * 0.5 + 0.2), dark)


## 桨盘扫掠面：不写深度、不投阴影，只提供"在转"的视觉提示。
func _disc_material() -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.75, 0.78, 0.72, 0.14)
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	return mat


func _box(size: Vector3, pos: Vector3, mat: Material) -> MeshInstance3D:
	var mi := MeshInstance3D.new()
	var mesh := BoxMesh.new()
	mesh.size = size
	mi.mesh = mesh
	mi.material_override = mat
	mi.position = pos
	add_child(mi)
	return mi

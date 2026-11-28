extends Node3D

## 现有地图实验场：加载 Grab3D 的 CC0 Neighborhood Diorama，
## 放大 30 倍、补碰撞后让现有玩家控制器直接在里面走。
## 这是 dev 场景，不参与正式导出，也不改 main.tscn。

const MAP_SCENE := "res://assets/maps/neighborhood/neighborhood-diorama.glb"
const MAP_SCALE := 30.0
# GLB 的底面在 y=0，地台顶面约 0.032m（0.3192 是屋顶高度）。
# 放大后按地台顶面下移，让街道落在 y=0，而不是把整块地图埋到地下。
const MAP_TOP := 0.032
const SPAWN_CANDIDATES := [
	Vector3(0, 0, 9), Vector3(0, 0, -9),
	Vector3(9, 0, 0), Vector3(-9, 0, 0),
	Vector3(0, 0, 0),
]

var player: Player
var map_root: Node3D
var _collision_count := 0


func _ready() -> void:
	_setup_environment()
	_build_ground()
	_build_map()
	await _spawn_player()
	_build_overlay()

	if DisplayServer.get_name() == "headless":
		await get_tree().create_timer(1.0).timeout
		print("MAP_LAB: map=%s player_y=%.2f colliders=%d" % [
			str(map_root != null), player.global_position.y if player != null else -1.0,
			_collision_count])
		get_tree().quit()


func _setup_environment() -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.16, 0.22, 0.32)
	sky_mat.sky_horizon_color = Color(0.62, 0.64, 0.66)
	sky_mat.ground_bottom_color = Color(0.10, 0.11, 0.10)
	sky_mat.ground_horizon_color = Color(0.32, 0.33, 0.30)
	sky.sky_material = sky_mat
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_energy = 0.85
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	var world := WorldEnvironment.new()
	world.environment = env
	add_child(world)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-52, -38, 0)
	sun.light_energy = 1.35
	sun.shadow_enabled = true
	add_child(sun)


## 街区模型只有 30×30m，外面补一块大地面，避免走出去直接掉进虚空。
func _build_ground() -> void:
	var body := StaticBody3D.new()
	body.name = "Ground"
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(200, 0.2, 200)
	shape.shape = box
	shape.position.y = -0.12
	body.add_child(shape)
	add_child(body)

	var mesh := MeshInstance3D.new()
	var plane := PlaneMesh.new()
	plane.size = Vector2(200, 200)
	mesh.mesh = plane
	mesh.position.y = -0.02
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.16, 0.18, 0.15)
	mat.roughness = 0.95
	mesh.material_override = mat
	add_child(mesh)


func _build_map() -> void:
	var packed := load(MAP_SCENE)
	if packed == null:
		push_error("MAP_LAB: 无法加载 %s" % MAP_SCENE)
		return
	map_root = packed.instantiate() as Node3D
	if map_root == null:
		push_error("MAP_LAB: 地图根节点不是 Node3D")
		return
	map_root.name = "Neighborhood"
	map_root.scale = Vector3.ONE * MAP_SCALE
	map_root.position.y = -MAP_TOP * MAP_SCALE
	add_child(map_root)
	_add_collision(map_root)


## 给静态网格生成三角形碰撞。树木和灯杆跳过，减少无意义的细碎碰撞。
## Godot 的凹面碰撞不会跟随父节点缩放，所以这里把顶点直接烘焙到世界坐标，
## 再挂到根节点下未缩放的 StaticBody3D，避免整张地图只有 1m 大。
func _add_collision(node: Node) -> void:
	if node is MeshInstance3D:
		var name_lower := String(node.name).to_lower()
		var skip := name_lower.contains("greenery") or name_lower.contains("lamps")
		if not skip and node.mesh != null:
			# 先用引擎自带辅助方法生成局部坐标的凹面碰撞，再把顶点烘焙到世界坐标，
			# 最后把碰撞体从缩放父节点下移出来，避免凹面碰撞忽略父级缩放。
			node.create_trimesh_collision()
			var body := node.get_child(node.get_child_count() - 1) as StaticBody3D
			if body != null and body.get_child_count() > 0:
				var shape_node := body.get_child(0) as CollisionShape3D
				var shape: ConcavePolygonShape3D = null
				if shape_node != null:
					shape = shape_node.shape as ConcavePolygonShape3D
				if shape != null:
					var faces: PackedVector3Array = shape.get_faces()
					var xf: Transform3D = node.global_transform
					for i in faces.size():
						faces[i] = xf * faces[i]
					shape.set_faces(faces)
					node.remove_child(body)
					body.transform = Transform3D.IDENTITY
					add_child(body)
					_collision_count += 1
	for child in node.get_children():
		_add_collision(child)


func _spawn_player() -> void:
	player = Player.new()
	player.name = "Player"
	add_child(player)
	player.global_position = await _find_spawn()


## 从候选点向下打射线，只接受接近 y=0 的街道/地面，避免出生在屋顶上。
func _find_spawn() -> Vector3:
	# 三角形碰撞体刚挂进物理世界时，宽相位需要几帧才会包含它。
	await get_tree().create_timer(0.2).timeout
	var space := get_world_3d().direct_space_state
	for point: Vector3 in SPAWN_CANDIDATES:
		var from: Vector3 = point + Vector3(0, 50, 0)
		var to: Vector3 = point + Vector3(0, -50, 0)
		var query := PhysicsRayQueryParameters3D.create(from, to)
		query.collision_mask = 1
		var hit := space.intersect_ray(query)
		if not hit.is_empty() and absf(float(hit["position"].y)) < 1.0:
			return hit["position"] + Vector3(0, 0.1, 0)
	return Vector3(0, 2, 0)


func _build_overlay() -> void:
	var layer := CanvasLayer.new()
	add_child(layer)
	var label := Label.new()
	label.text = "MAP LAB · Neighborhood Diorama (CC0)\nWASD 移动 · Shift 冲刺 · 左键射击 · Esc 释放/捕获鼠标 · F1 重载"
	label.position = Vector2(24, 20)
	label.add_theme_font_size_override("font_size", 16)
	label.add_theme_color_override("font_color", Color(0.92, 0.94, 0.88))
	label.add_theme_color_override("font_outline_color", Color(0, 0, 0, 0.8))
	label.add_theme_constant_override("outline_size", 4)
	layer.add_child(label)

	var cross := Label.new()
	cross.text = "+"
	cross.set_anchors_preset(Control.PRESET_CENTER)
	cross.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	cross.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	cross.add_theme_font_size_override("font_size", 22)
	cross.add_theme_color_override("font_color", Color(1, 1, 1, 0.8))
	layer.add_child(cross)


func _unhandled_input(event: InputEvent) -> void:
	if event.is_action_pressed("ui_cancel"):
		if Input.mouse_mode == Input.MOUSE_MODE_CAPTURED:
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
		else:
			Input.mouse_mode = Input.MOUSE_MODE_CAPTURED
	elif event is InputEventKey and event.pressed and event.keycode == KEY_F1:
		get_tree().reload_current_scene()

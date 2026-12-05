extends Node
## 废弃工厂外围的目视检查：站到厂区外面，看塔、烟囱、围栏、堆场认不认得出来。
## 只读探针，不参与游戏逻辑。

const SHOTS := [
	{"name": "nw", "pos": Vector3(-62, 21, -58), "look": Vector3(-16, 4, -20)},
	{"name": "ne", "pos": Vector3(60, 17, -56), "look": Vector3(18, 4, -20)},
	{"name": "south", "pos": Vector3(-14, 12, 34), "look": Vector3(-4, 6, -4)},
	{"name": "wire", "pos": Vector3(-66, 4.2, -6), "look": Vector3(-50, 1.5, -6)},
]


func _ready() -> void:
	await get_tree().process_frame
	var main: Node = load("res://scenes/main.tscn").instantiate()
	GameState.map_id = "ind04"
	GameState.map_size = "medium"
	GameState.skip_save_load = true
	add_child(main)
	await get_tree().process_frame
	var deploy := get_node_or_null("DeployScreen")
	if deploy != null and deploy.has_method("_deploy"):
		deploy._deploy()
	await get_tree().create_timer(1.4).timeout
	# 部署台/HUD 都是 CanvasLayer，会盖住 3D 画面；拍外围前把主场景里的画布层全收起来。
	for child in main.get_children():
		if child is CanvasLayer:
			(child as CanvasLayer).visible = false
	if deploy != null:
		deploy.visible = false
	await get_tree().process_frame
	await get_tree().process_frame
	var player: Node3D = get_node_or_null("Player")
	if player != null:
		player.set_physics_process(false)
		player.set_process(false)
	var cam := Camera3D.new()
	cam.fov = 70.0
	cam.far = 600.0
	add_child(cam)
	cam.current = true
	for spec: Dictionary in SHOTS:
		cam.global_position = spec["pos"]
		cam.look_at(spec["look"], Vector3.UP)
		await _shot("res://dev/ind04_perimeter_%s.png" % String(spec["name"]))
	print("PERIM_SHOT: done")
	get_tree().quit(0)


func _shot(path: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var err := img.save_png(path)
	print("PERIM_SHOT: %s err=%d %dx%d" % [path, err, img.get_width(), img.get_height()])

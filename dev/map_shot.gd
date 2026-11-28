extends Node3D

## 地图俯视截图：把每张预设/自定义地图单独构建出来，从东南上方拍一张全景。
## 用法: godot --path . --quit-after 3600 res://dev/map_shot.tscn
## 产出 dev/map_shot_<序号>.png，序号顺序同 MapStore.list_names()。

const MapStoreScript := preload("res://scripts/game/map_store.gd")
const GridMapBuilderScript := preload("res://scripts/game/grid_map_builder.gd")

var _cam: Camera3D
var _sun: DirectionalLight3D
var _env: WorldEnvironment
## 已拍过的地图：Godot 会给同名节点自动改名，不能用名字找，只能留引用。
var _shot_maps: Array = []


func _ready() -> void:
	GameState.skip_save_load = true
	_setup_environment()
	var names: Array = MapStoreScript.list_names()
	# 单张模式：godot ... res://dev/map_shot.tscn -- <地图名>
	# 一次拍七张大图会叠加七套网格把显存吃满并崩溃，所以按名字分批跑。
	# 单张模式：只拍指定地图，但保留它在总列表里的序号，文件名不乱。
	var user_args := OS.get_cmdline_user_args()
	var only := String(user_args[0]) if not user_args.is_empty() else ""
	if only != "" and not names.has(only):
		push_error("MAP_SHOT: 没有名为 %s 的地图" % only)
		get_tree().quit(1)
		return
	# 第二个参数传 night 就按夜战光照拍：验证室内顶灯在夜里到底有没有用。
	if user_args.size() > 1 and String(user_args[1]) == "night":
		_sun.light_energy = 0.08
		_env.environment.ambient_light_energy = 0.09
		_env.environment.background_color = Color(0.02, 0.03, 0.05)
		print("MAP_SHOT: 夜景模式")
	print("MAP_SHOT: 共 %d 张 — %s（本次：%s）" % [
		names.size(), ", ".join(names), "全部" if only == "" else only])
	for i in names.size():
		var map_name := String(names[i])
		if only != "" and map_name != only:
			continue
		var data: Dictionary = MapStoreScript.load_named(map_name)
		if data.is_empty():
			push_error("MAP_SHOT: %s 读取失败" % map_name)
			continue
		var grid = GridMapBuilderScript.new()
		grid.name = "Shot%d" % i
		add_child(grid)
		grid.configure(data)
		grid.build()
		var size: Vector2 = grid.world_size()
		# 东南上方 40° 俯视：能看到街道走向、屋顶和道具分布。
		var span := maxf(size.x, size.y)
		_cam.position = Vector3(size.x * 0.42, span * 0.95, size.y * 0.72)
		_cam.look_at(Vector3(0.0, 0.0, 0.0), Vector3.UP)
		await get_tree().create_timer(0.5).timeout
		await _capture("res://dev/map_shot_%d.png" % i)
		# 再拍一张边角近景：确认新加的外围围墙没有和边缘房屋共面穿模。
		_cam.position = Vector3(size.x * 0.5 - 7.0, 3.5, size.y * 0.5 - 7.0)
		_cam.look_at(Vector3(size.x * 0.5 + 2.0, 1.6, size.y * 0.5 + 2.0), Vector3.UP)
		await get_tree().create_timer(0.35).timeout
		await _capture("res://dev/map_shot_%d_edge.png" % i)
		# 室内视角：确认房屋里不再是一片死黑，顶灯能照亮地板与墙面。
		if not grid.buildings.is_empty():
			var house: Dictionary = grid.buildings[0]
			var center: Vector3 = house.get("center", Vector3.ZERO)
			_cam.position = center + Vector3(1.2, 1.7, 1.2)
			_cam.look_at(center + Vector3(0.0, 1.2, 0.0), Vector3.UP)
			await get_tree().create_timer(0.35).timeout
			await _capture("res://dev/map_shot_%d_inside.png" % i)
		print("MAP_SHOT: %d %s (%.0f×%.0f m)" % [i, map_name, size.x, size.y])
		_shot_maps.append(grid)
		await get_tree().process_frame
	get_tree().quit(0)


func _setup_environment() -> void:
	_env = WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.52, 0.56, 0.6)
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.72, 0.75, 0.8)
	env.ambient_light_energy = 1.15
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	_env.environment = env
	add_child(_env)

	_sun = DirectionalLight3D.new()
	_sun.rotation_degrees = Vector3(-52.0, -38.0, 0.0)
	_sun.light_energy = 1.35
	_sun.shadow_enabled = true
	add_child(_sun)

	_cam = Camera3D.new()
	_cam.fov = 62.0
	_cam.far = 800.0
	add_child(_cam)
	_cam.make_current()


func _capture(path: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var err := img.save_png(path)
	if err != OK:
		push_error("MAP_SHOT: 保存失败 %s -> %s" % [path, err])

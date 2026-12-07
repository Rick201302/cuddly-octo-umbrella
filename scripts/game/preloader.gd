extends Node

## 提前加载（Preload）：进主菜单时把「四张地图 + 任务 / Boss / 训练场」要用的
## 着色器先编译掉，玩家点开始就少一次卡顿。
##
## 分两段，和设置页里的「提前加载」一一对应：
##   第一段（主菜单，挡在加载画面后面）：线程加载场景/模型资源 + 编译基础着色器。
##     **不编译光影**——SDFGI、SSIL、体积雾、SSR、阴影这几套着色器很贵，
##     在主菜单就编完会让"进游戏"变成等十几秒。
##   第二段（玩家点开模式选择时）：补编光影那一批。这时玩家还在看菜单，
##     编译的几百毫秒被菜单动画盖住，比进图那一瞬间卡住好得多。
##
## 关掉设置里的开关后，两段都不跑，行为和以前完全一样。

signal phase_progress(phase: int, ratio: float, text: String)
signal phase_finished(phase: int)

const PHASE_RESOURCE := 1
const PHASE_SHADER := 2
const PHASE_LIGHT := 3

## 四张可玩地图：程序化废墟街区 + 两张预设图 + 自定义图。
## 它们共用同一套关卡构建器，提前编译的着色器对四张都生效。
const MAP_IDS := ["ruined", "longstreet", "district", "custom"]

## 预热用的资源根目录：地图建筑、武器、角色用的都是这几类材质。
## assets/maps/models 是关卡会摆的静态道具（掩体、车残骸、集装箱、发电机），
## 大厅那张实景背景建图时也要用，提前读进内存能让它建得更快。
const ASSET_DIRS := [
	"res://assets/weapons",
	"res://assets/characters",
	"res://assets/maps/models",
]

var phase1_done := false
var phase2_done := false
var busy := false

var _vp: SubViewport = null


func enabled() -> bool:
	return GameState.preload_enabled


## 第一段：主菜单阶段。返回时 phase1_done 为 true。
func run_phase_one() -> void:
	if phase1_done or busy:
		return
	if not enabled():
		phase1_done = true
		phase_finished.emit(PHASE_RESOURCE)
		return
	busy = true
	await _load_resources()
	await _warm_shaders(false)
	phase1_done = true
	busy = false
	phase_finished.emit(PHASE_SHADER)


## 第二段：玩家点开模式选择时补光影。重复调用只会执行一次。
func warm_lighting() -> void:
	if phase2_done or busy or not enabled():
		return
	busy = true
	await _warm_shaders(true)
	phase2_done = true
	busy = false
	phase_finished.emit(PHASE_LIGHT)


# ---------------------------------------------------------------- 资源加载

func _resource_paths() -> Array:
	var paths: Array = ["res://scenes/main.tscn"]
	for dir in ASSET_DIRS:
		var da := DirAccess.open(dir)
		if da == null:
			continue
		da.list_dir_begin()
		var fname: String = da.get_next()
		while fname != "":
			if not da.current_is_dir() and (fname.ends_with(".glb") or fname.ends_with(".gltf")):
				paths.append("%s/%s" % [dir, fname])
			fname = da.get_next()
		da.list_dir_end()
	return paths


## 线程加载：把 main.tscn 及其依赖（武器/角色模型）先拉进内存，
## 进图时 change_scene 只是实例化，不再等磁盘。
func _load_resources() -> void:
	var paths := _resource_paths()
	var pending: Array = []
	for path in paths:
		if not ResourceLoader.exists(path):
			continue
		if ResourceLoader.load_threaded_request(path) == OK:
			pending.append(path)
	var total: int = maxi(pending.size(), 1)
	var deadline := Time.get_ticks_msec() + 15000
	while not pending.is_empty():
		if Time.get_ticks_msec() > deadline:
			# 15 秒还没读完就放弃剩下的（缺资源/磁盘慢），菜单不能一直被挡着。
			pending.clear()
			break
		var done_count := 0
		for path in pending.duplicate():
			var progress: Array = []
			var status := ResourceLoader.load_threaded_get_status(path, progress)
			if status == ResourceLoader.THREAD_LOAD_LOADED:
				ResourceLoader.load_threaded_get(path)
				pending.erase(path)
				done_count += 1
			elif status == ResourceLoader.THREAD_LOAD_FAILED or status == ResourceLoader.THREAD_LOAD_INVALID_RESOURCE:
				pending.erase(path)
				done_count += 1
			elif not progress.is_empty():
				done_count += float(progress[0])
		var ratio := clampf(float(done_count) / float(total), 0.0, 1.0)
		phase_progress.emit(PHASE_RESOURCE, ratio * 0.45,
			"正在载入场景资源 %d%%" % int(ratio * 100.0))
		await get_tree().process_frame


# ---------------------------------------------------------------- 着色器预热

## 用一块藏在 SubViewport 里的小场景，把地图会用到的材质各画一遍。
## with_lighting=false：只编译基础着色器（天空 + 直射光，不开 GI / 阴影 / 体积雾）。
## with_lighting=true ：把这些昂贵的光影特性打开再画一遍，编译它们的变体。
func _warm_shaders(with_lighting: bool) -> void:
	if DisplayServer.get_name() == "headless":
		return
	_vp = _build_warm_viewport(with_lighting)
	# 两帧：第一帧把资源提交给渲染服务器并编译管线，第二帧确保变体都落了地。
	for i in 2:
		await get_tree().process_frame
		await RenderingServer.frame_post_draw
		phase_progress.emit(PHASE_LIGHT if with_lighting else PHASE_SHADER,
			0.45 + 0.55 * float(i + 1) / 2.0,
			"正在预热光影着色器" if with_lighting else "正在预编译着色器")
	_teardown()


func _build_warm_viewport(with_lighting: bool) -> SubViewport:
	var vp := SubViewport.new()
	vp.name = "PreloadWarmup"
	vp.size = Vector2i(192, 128)
	vp.own_world_3d = true
	vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	vp.msaa_3d = Viewport.MSAA_2X if with_lighting else Viewport.MSAA_DISABLED
	add_child(vp)

	var root := Node3D.new()
	vp.add_child(root)

	var cam := Camera3D.new()
	cam.position = Vector3(0.0, 1.4, 3.6)
	root.add_child(cam)
	cam.look_at(Vector3(0.0, 0.6, 0.0))

	# 环境：不发光影特性时保持最简，避免提前编译 SDFGI / 体积雾的管线。
	var world_env := WorldEnvironment.new()
	var env := Environment.new()
	var sky := Sky.new()
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.32, 0.42, 0.55)
	sky_mat.sky_horizon_color = Color(0.62, 0.66, 0.7)
	sky.sky_material = sky_mat
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	if with_lighting:
		env.ssao_enabled = true
		env.ssil_enabled = true
		env.sdfgi_enabled = true
		env.ssr_enabled = true
		env.glow_enabled = true
		env.volumetric_fog_enabled = true
		env.tonemap_mode = Environment.TONE_MAPPER_FILMIC
	world_env.environment = env
	root.add_child(world_env)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-48.0, 34.0, 0.0)
	sun.light_energy = 1.1
	if with_lighting:
		sun.shadow_enabled = true
		sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS
	root.add_child(sun)

	if with_lighting:
		# 点光源 + 阴影：路灯/室内灯的变体只在光影阶段编。
		var lamp := OmniLight3D.new()
		lamp.position = Vector3(-1.2, 1.8, 0.6)
		lamp.omni_range = 6.0
		lamp.shadow_enabled = true
		root.add_child(lamp)

	# 地面：两张自定义着色器（地形与墙面程序化材质）。
	_add_quad(root, Vector3(0.0, 0.0, 0.0), Vector3(6.0, 0.0, 0.0), 0.0,
		_script_shader("res://scripts/game/shaders/grunge_ground.gdshader"))
	_add_quad(root, Vector3(0.0, 1.2, -1.6), Vector3(0.0, 0.0, 0.0), 0.0,
		_script_shader("res://scripts/game/shaders/surface_triplanar.gdshader"))

	# 建筑/道具用的 StandardMaterial3D 三种典型组合。
	_add_box(root, Vector3(-1.0, 0.35, 0.4), _std_material(Color(0.42, 0.4, 0.36), 0.85, 0.0, false))
	_add_box(root, Vector3(0.6, 0.3, 0.2), _std_material(Color(0.22, 0.24, 0.26), 0.35, 0.8, false))
	# 玻璃：透明 + 高光，窗户用的就是这一类。
	_add_box(root, Vector3(1.3, 0.5, -0.2), _std_material(Color(0.7, 0.8, 0.85, 0.28), 0.1, 0.4, true))
	# 枪口焰 / 曳光：无光照自发光。
	_add_box(root, Vector3(-1.6, 0.9, 0.2), _emissive_material(Color(1.0, 0.72, 0.32)))
	return vp


func _script_shader(path: String) -> Material:
	if not ResourceLoader.exists(path):
		return null
	var shader := load(path) as Shader
	if shader == null:
		return null
	var mat := ShaderMaterial.new()
	mat.shader = shader
	return mat


func _std_material(color: Color, roughness: float, metallic: float, transparent: bool) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = roughness
	mat.metallic = metallic
	if transparent:
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	return mat


func _emissive_material(color: Color) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.albedo_color = color
	mat.emission_enabled = true
	mat.emission = color
	mat.emission_energy_multiplier = 4.0
	return mat


func _add_box(parent: Node3D, pos: Vector3, mat: Material) -> void:
	var mesh := BoxMesh.new()
	mesh.size = Vector3(0.7, 0.7, 0.7)
	var inst := MeshInstance3D.new()
	inst.mesh = mesh
	inst.position = pos
	inst.material_override = mat
	parent.add_child(inst)


func _add_quad(parent: Node3D, pos: Vector3, _unused: Vector3, _rot: float, mat: Material) -> void:
	var mesh := PlaneMesh.new()
	mesh.size = Vector2(8.0, 8.0)
	var inst := MeshInstance3D.new()
	inst.mesh = mesh
	inst.position = pos
	if mat != null:
		inst.material_override = mat
	parent.add_child(inst)

	if pos.y > 1.0:
		# 竖起来当墙，让 triplanar 着色器走一遍侧面投影。
		inst.rotation_degrees = Vector3(90.0, 0.0, 0.0)


func _teardown() -> void:
	if _vp != null and is_instance_valid(_vp):
		# 立即释放而不是 queue_free：预热用的 SubViewport 带着自己的 World3D 和
		# 一堆 RID，等到帧末才释放的话，退出游戏时会报 ObjectDB 泄漏。
		if _vp.get_parent() != null:
			_vp.get_parent().remove_child(_vp)
		_vp.free()
	_vp = null

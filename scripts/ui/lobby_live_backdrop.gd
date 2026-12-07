class_name LobbyLiveBackdrop
extends Control

## 大厅实时实景背景：菜单后面跑的是一局真的游戏世界，不是画出来的图。
##
## 做法：SubViewport（自带 World3D）里自己搭一套最小世界——真实的地图构建器、
## 与对局同款的天空/太阳/雾、真实的 Player / Squad / 战役友军。三个镜头轮播：
##   0 电影机位巡航 —— 镜头沿街道低空推进，空镜
##   1 真实交火     —— 玩家 + 友军对抗一整支 AI 小队，镜头环绕
##   2 第一人称实机 —— 用玩家自己的相机，边走边打
## 每个镜头停留 MODE_HOLD 秒，切换时经黑场过渡（不硬切）。
##
## 副作用防护（背景世界绝不能影响玩家存档与菜单操作）：
##   - 敌人全部打 campaign_ally_kill 标记：击杀不走 GameState.on_enemy_killed，玩家拿不到钱。
##   - 玩家血量与弹药定时回满：背景里不会阵亡，也就不会弹倒地层。
##   - Sfx.world_muted：背景世界的枪声/脚步不出声。
##   - 鼠标保持可见：Player._ready 会抢鼠标，加进树后立刻改回可见。

signal world_ready

const GridMapBuilderScript := preload("res://scripts/game/grid_map_builder.gd")
const MapStoreScript := preload("res://scripts/game/map_store.gd")
const CampaignAllyScript := preload("res://scripts/game/campaign_ally.gd")

const MODE_FLY := 0
const MODE_FIGHT := 1
const MODE_FIRST := 2
const MODE_COUNT := 3
const MODE_NAMES := ["电影机位巡航", "真实交火", "第一人称实机"]
## 单个镜头停留时长（秒）。
const MODE_HOLD := 20.0
## 黑场过渡时长（秒）。
const FADE_TIME := 0.9
const ALLY_COUNT := 3
## 敌人摆位：沿通视方向的距离与横向错开（米）。
const ENEMY_STAGE := [16.0, 21.0, 26.0, 31.0, 36.0, 41.0, 46.0, 51.0]

## 是否给左侧菜单区压暗。大厅要（左栏菜单），别的场合可以关掉。
var menu_scrim := true
## 取证时打开：把选中的舞台点打出来。
var debug_log := false

var _container: SubViewportContainer
var _viewport: SubViewport
var _world: Node3D
var _level: LevelBuilder
var _player: Player
var _squad: Squad
var _allies: Array = []
var _cam: Camera3D
var _sun: DirectionalLight3D
var _black: ColorRect

var _mode := -1
var _pending_mode := -1
var _held := 0.0
var _fade := 0.0
var _fade_target := 0.0
var _keeper := 0.0
var _fire_cd := 0.0
var _orbit := 0.0
var _fly_t := 0.0
var _stage := Vector3.ZERO
var _stage_dir := Vector3.FORWARD
var _stage_len := 0.0
var _built := false
## 世界建完、镜头摆好之后置 true。加载画面靠它判断实景能不能露脸。
var world_ready_emitted := false


func _ready() -> void:
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)

	_container = SubViewportContainer.new()
	_container.name = "Live"
	_container.stretch = true
	_container.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_container.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_container)

	_viewport = SubViewport.new()
	_viewport.name = "Viewport"
	# 自己的 World3D：物理、导航、渲染都跟主视口隔开，背景里死人不影响别的。
	_viewport.own_world_3d = true
	_viewport.handle_input_locally = false
	_viewport.msaa_3d = Viewport.MSAA_DISABLED
	# 菜单后面不需要满分辨率：0.7 倍已经看不出糊，显卡压力小一大截。
	_viewport.scaling_3d_scale = 0.7
	_viewport.audio_listener_enable_3d = false
	_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	_container.add_child(_viewport)

	_black = ColorRect.new()
	_black.name = "Fade"
	_black.color = Color(0.0, 0.0, 0.0, 1.0)
	_black.mouse_filter = Control.MOUSE_FILTER_IGNORE
	_black.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	add_child(_black)

	if menu_scrim:
		add_child(_make_scrim())

	# 建图要花几秒，先让菜单画出来再建。
	call_deferred("_deferred_build")


## 建图要花几秒。这里**不**等「提前加载」遮罩消失才建，而是等它把资源与基础
## 着色器编完就立刻建：那几秒主线程卡顿仍然被启动图盖住，但遮罩一撤，
## 菜单后面已经是跑起来的实景，不用再对着矢量图等世界淡入。
## 「提前加载」关掉时遮罩不存在（或 phase1 会瞬间置位），立即建图，行为跟以前一致。
func _deferred_build() -> void:
	var guard := 0
	while guard < 900 and is_inside_tree():
		if get_tree().root.find_child("PreloadOverlay", true, false) == null:
			break
		# Preloader 是另一个模块的自动加载：不在（或没开提前加载）就按"没有遮罩"处理，
		# 这样本文件不依赖它也能单独编译运行。
		var pre := get_tree().root.get_node_or_null("Preloader")
		if pre != null and bool(pre.get("phase1_done")):
			break
		await get_tree().process_frame
		guard += 1
	await get_tree().process_frame
	_build_world()


func _make_scrim() -> Control:
	var grad := Gradient.new()
	# 菜单只占左侧四成：那一栏压重保证文字可读，往右很快放开，
	# 否则整幅实景被压成一片黑，等于白做。
	grad.set_color(0, Color(0.02, 0.03, 0.04, 0.68))
	grad.set_color(1, Color(0.02, 0.03, 0.04, 0.0))
	grad.add_point(0.34, Color(0.02, 0.03, 0.04, 0.55))
	grad.add_point(0.58, Color(0.02, 0.03, 0.04, 0.12))
	var tex := GradientTexture2D.new()
	tex.gradient = grad
	tex.fill_from = Vector2(0.0, 0.0)
	tex.fill_to = Vector2(1.0, 0.0)
	tex.width = 256
	tex.height = 4
	var scrim := TextureRect.new()
	scrim.name = "Scrim"
	scrim.texture = tex
	scrim.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	scrim.stretch_mode = TextureRect.STRETCH_SCALE
	scrim.mouse_filter = Control.MOUSE_FILTER_IGNORE
	scrim.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	return scrim


# ================================================================ 搭世界

func _build_world() -> void:
	if _built or not is_inside_tree():
		return
	_built = true
	Sfx.world_muted = true

	var t0 := Time.get_ticks_msec()
	var saved_map := GameState.map_id
	var saved_size := GameState.map_size
	var saved_night := GameState.night_mode
	# 临城街区小号：比废墟街区小一圈，建图快，菜单不用干等。
	GameState.map_id = "district"
	GameState.map_size = "small"
	GameState.night_mode = false

	_world = Node3D.new()
	_world.name = "World"
	_viewport.add_child(_world)
	_setup_environment()
	var preset := MapStoreScript.load_named("临城街区_small")
	if preset.is_empty():
		preset = MapStoreScript.load_named("临城街区_medium")
	# 预加载出来的脚本没有 class_name，按 Variant 用：configure 不在 LevelBuilder 上。
	var builder = GridMapBuilderScript.new()
	builder.name = "Level"
	_world.add_child(builder)
	builder.configure(preset)
	builder.build()
	_level = builder
	if debug_log:
		print("BG: 建图耗时=%d ms 预设=%s" % [Time.get_ticks_msec() - t0, "临城街区_small" if not preset.is_empty() else "空"])

	_cam = Camera3D.new()
	_cam.name = "Director"
	_cam.fov = 52.0
	_cam.near = 0.1
	_cam.far = 400.0
	_world.add_child(_cam)

	GameState.map_id = saved_map
	GameState.map_size = saved_size
	GameState.night_mode = saved_night

	# 导航要等一帧才同步，敌人摆位放在这之后。
	await get_tree().process_frame
	await get_tree().process_frame
	_pick_stage()
	_apply_mode(MODE_FLY)
	_fade = 0.0
	_fade_target = 1.0
	world_ready_emitted = true
	world_ready.emit()


## 与对局同一套天空/雾/色调映射，只砍掉最贵的几项（体积雾、SSR、SDFGI）。
func _setup_environment() -> void:
	var we := WorldEnvironment.new()
	we.name = "Environment"
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	var mat := ProceduralSkyMaterial.new()
	mat.sky_curve = 0.11
	mat.ground_curve = 0.04
	mat.sky_top_color = Color(0.26, 0.34, 0.47)
	mat.sky_horizon_color = Color(0.65, 0.69, 0.73)
	mat.ground_bottom_color = Color(0.09, 0.09, 0.09)
	mat.ground_horizon_color = Color(0.34, 0.34, 0.33)
	mat.sun_angle_max = 12.0
	mat.sun_curve = 0.12
	sky.sky_material = mat
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_SKY
	env.ambient_light_sky_contribution = 1.0
	env.reflected_light_source = Environment.REFLECTION_SOURCE_SKY
	env.fog_enabled = true
	env.fog_light_color = Color(0.58, 0.62, 0.66)
	env.fog_density = 0.0018
	env.fog_aerial_perspective = 0.35
	env.fog_sun_scatter = 0.25
	env.tonemap_mode = Environment.TONE_MAPPER_AGX
	env.tonemap_exposure = 1.12
	env.glow_enabled = true
	env.glow_intensity = 0.45
	env.glow_hdr_threshold = 1.15
	env.glow_blend_mode = Environment.GLOW_BLEND_MODE_SCREEN
	env.adjustment_enabled = true
	env.adjustment_contrast = 1.1
	we.environment = env
	_world.add_child(we)

	_sun = DirectionalLight3D.new()
	_sun.name = "Sun"
	_sun.rotation_degrees = Vector3(-26.0, -52.0, 0.0)
	_sun.light_energy = 1.9
	_sun.light_color = Color(1.0, 0.94, 0.86)
	_sun.light_angular_distance = 0.6
	_sun.shadow_enabled = true
	_sun.directional_shadow_mode = DirectionalLight3D.SHADOW_PARALLEL_2_SPLITS
	_sun.directional_shadow_max_distance = 110.0
	_sun.shadow_blur = 0.9
	_sun.shadow_bias = 0.02
	_sun.shadow_normal_bias = 1.0
	_world.add_child(_sun)


# ================================================================ 找舞台

## 在地图里找一段最长的通视街道：交火与巡航都摆在这里。
## 候选点优先用关卡自己的敌人出生点——那些点保证落在街道上、导航可达，
## 不会像网格搜索那样选到地图角落的边缘空地。
func _pick_stage() -> void:
	if _level == null or not is_inside_tree():
		return
	var space := _level.get_world_3d().direct_space_state
	var candidates: Array[Vector3] = []
	for s in _level.enemy_spawns:
		candidates.append(s)
	candidates.append(_level.player_spawn)
	_measure_candidates(space, candidates)
	if _stage_len < 30.0:
		# 出生点都不够开阔（极少见）：退回网格搜索。
		var grid: Array[Vector3] = []
		for ix in range(-3, 4):
			for iz in range(-3, 4):
				grid.append(Vector3(ix * 24.0, 0.0, iz * 24.0))
		_measure_candidates(space, grid)
	if debug_log:
		print("BG: 舞台=%s 方向=%s 通视=%.1f 米 出生点=%d 可玩范围=%s" % [
			str(_stage), str(_stage_dir), _stage_len,
			_level.enemy_spawns.size(), str(_level.get("play_bounds"))])


func _measure_candidates(space: PhysicsDirectSpaceState3D, list: Array[Vector3]) -> void:
	var bounds = _level.get("play_bounds")
	var best := 0.0
	for c in list:
		# 可玩范围之外的点直接跳过：那些方向看出去是地图外的空地。
		if bounds is Rect2 and not (bounds as Rect2).grow(-4.0).has_point(Vector2(c.x, c.z)):
			continue
		var p := c + Vector3(0.0, 1.5, 0.0)
		if not _ground_ok(space, p):
			continue
		for i in 16:
			var ang := TAU * float(i) / 16.0
			var dir := Vector3(-sin(ang), 0.0, -cos(ang))
			var q := PhysicsRayQueryParameters3D.create(p, p + dir * 60.0)
			q.collision_mask = 1
			var hit := space.intersect_ray(q)
			var dist := 60.0
			if not hit.is_empty():
				dist = p.distance_to(hit["position"])
			# 评分不直接用通视距离：一眼望到 60 米头的方向多半是朝地图外面看，
			# 画面里什么都没有。真正好看的是"通视二三十米、尽头有楼"的街道。
			var score := dist
			if dist >= 58.0:
				score = 18.0
			elif dist < 22.0:
				score = dist * 0.5
			if score > best:
				best = score
				_stage = Vector3(p.x, 0.0, p.z)
				_stage_dir = dir
				_stage_len = dist


## 落脚点合格：有地面，而且头顶露天。
## 只判"脚下有地"会选进仓库/厂房大厅——通视最长的是室内，镜头一摆进去整片是黑的。
func _ground_ok(space: PhysicsDirectSpaceState3D, p: Vector3) -> bool:
	var q := PhysicsRayQueryParameters3D.create(p, p - Vector3(0.0, 4.0, 0.0))
	q.collision_mask = 1
	var hit := space.intersect_ray(q)
	if hit.is_empty():
		return false
	var n: Vector3 = hit["normal"]
	if n.y <= 0.9:
		return false
	return _open_sky(space, p)


## 头顶 30 米内没有屋顶。
func _open_sky(space: PhysicsDirectSpaceState3D, p: Vector3) -> bool:
	var q := PhysicsRayQueryParameters3D.create(p, p + Vector3(0.0, 30.0, 0.0))
	q.collision_mask = 1
	return space.intersect_ray(q).is_empty()


## 从上往下打到地面，返回落脚点。
func _ground_at(space: PhysicsDirectSpaceState3D, p: Vector3) -> Vector3:
	var q := PhysicsRayQueryParameters3D.create(p + Vector3(0.0, 2.5, 0.0), p - Vector3(0.0, 4.0, 0.0))
	q.collision_mask = 1
	var hit := space.intersect_ray(q)
	if hit.is_empty():
		return p
	return hit["position"]


# ================================================================ 镜头切换

func _process(delta: float) -> void:
	if _world == null:
		return
	if not is_visible_in_tree():
		_viewport.render_target_update_mode = SubViewport.UPDATE_DISABLED
		return
	_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS

	_fade = move_toward(_fade, _fade_target, delta / FADE_TIME)
	_black.color.a = 1.0 - _fade
	_black.visible = _fade < 0.999

	if _pending_mode >= 0 and _fade <= 0.0:
		_apply_mode(_pending_mode)
		_pending_mode = -1
		_fade_target = 1.0
	_held += delta
	if _held >= MODE_HOLD and _pending_mode < 0:
		_held = 0.0
		_pending_mode = (_mode + 1) % MODE_COUNT
		_fade_target = 0.0

	match _mode:
		MODE_FLY:
			_update_fly(delta)
		MODE_FIGHT:
			_update_orbit(delta)
			_update_combat(delta)
		MODE_FIRST:
			_update_combat(delta)
	_keep_alive(delta)


## 立刻切到某个镜头（取证场景用）。
func force_mode(mode: int) -> void:
	if _world == null:
		return
	_held = 0.0
	_pending_mode = -1
	_apply_mode(clampi(mode, 0, MODE_COUNT - 1))
	_fade_target = 1.0


func current_mode() -> int:
	return _mode


func _apply_mode(mode: int) -> void:
	_clear_actors()
	_mode = mode
	_pick_stage()
	match mode:
		MODE_FLY:
			_cam.current = true
			_fly_t = 0.0
		MODE_FIGHT:
			_spawn_actors()
			_cam.current = true
			_orbit = 0.6
		MODE_FIRST:
			_spawn_actors()
			_player.camera.current = true
			Input.action_press("move_forward")


func _clear_actors() -> void:
	Input.action_release("move_forward")
	if _squad != null and is_instance_valid(_squad):
		_squad.queue_free()
	_squad = null
	for a in _allies:
		if a != null and is_instance_valid(a):
			a.queue_free()
	_allies.clear()
	if _player != null and is_instance_valid(_player):
		_player.queue_free()
	_player = null


func _spawn_actors() -> void:
	var space := _level.get_world_3d().direct_space_state
	var saved_map := GameState.map_id
	var saved_size := GameState.map_size
	var saved_night := GameState.night_mode
	GameState.map_id = "district"
	GameState.map_size = "small"
	GameState.night_mode = false

	_player = Player.new()
	_player.name = "Player"
	_world.add_child(_player)
	_player.global_position = _ground_at(space, _stage) + Vector3(0.0, 0.1, 0.0)
	_player.rotation.y = atan2(-_stage_dir.x, -_stage_dir.z)
	_player.set("_pitch", 0.0)
	# Player._ready 会把鼠标抓走，菜单还要点，立刻改回可见。
	Input.mouse_mode = Input.MOUSE_MODE_VISIBLE

	_squad = Squad.new()
	_squad.name = "Squad"
	_world.add_child(_squad)
	_squad.setup(_level, _player)
	_squad.activate()

	var side := Vector3(-_stage_dir.z, 0.0, _stage_dir.x)
	var i := 0
	for e in _squad.enemies:
		if e == null or not is_instance_valid(e):
			continue
		# 敌人出生点离玩家 80 米开外，摆在镜头里才看得见交火。
		var along: float = float(ENEMY_STAGE[i % ENEMY_STAGE.size()])
		var lateral := side * (2.5 if i % 2 == 0 else -2.5) * float(1 + i / 4)
		var spot := _ground_at(space, _stage + _stage_dir * along + lateral)
		# 敌人也必须站在露天：室内点会把人摆进黑屋子里。
		if not _open_sky(space, spot + Vector3(0.0, 1.5, 0.0)):
			spot = _ground_at(space, _stage + _stage_dir * minf(along, 12.0))
		(e as Node3D).global_position = spot + Vector3(0.0, 0.1, 0.0)
		e.set_meta("campaign_ally_kill", true)
		i += 1

	for k in ALLY_COUNT:
		var ally := CampaignAllyScript.new()
		_world.add_child(ally)
		ally.bind(_player, _squad, k)
		# 摆在玩家前侧：跟队推进的样子，也不会挡住第一人称镜头。
		var off := side * (2.8 * (float(k) - 1.0)) + _stage_dir * (1.8 + 1.2 * float(k))
		ally.global_position = _ground_at(space, _stage + off) + Vector3(0.0, 0.1, 0.0)
		_allies.append(ally)

	GameState.map_id = saved_map
	GameState.map_size = saved_size
	GameState.night_mode = saved_night


# ================================================================ 三个镜头

## 巡航：沿通视街道低空推进，镜头略微左右摆。
func _update_fly(delta: float) -> void:
	_fly_t += delta / (MODE_HOLD * 0.92)
	var t := clampf(_fly_t, 0.0, 1.0)
	var span := maxf(20.0, _stage_len - 10.0)
	var side := Vector3(-_stage_dir.z, 0.0, _stage_dir.x)
	# 街道不宽：摆幅收到 0.7 米，镜头才不会蹭到墙。
	var sway := sin(t * TAU * 0.75) * 0.7
	var pos := _stage + _stage_dir * (t * span + 2.0) + side * sway
	pos.y = 2.4 + sin(t * PI) * 0.8
	_cam.global_position = pos
	var look := pos + _stage_dir * 14.0 + side * sin(t * TAU * 0.75 + 0.9) * 2.4
	look.y = 1.5
	_cam.look_at(look, Vector3.UP)
	_cam.fov = 52.0


## 交火：绕着战场中段转，被墙挡住就拉近。
func _update_orbit(delta: float) -> void:
	_orbit += delta * 0.16
	var focus := _stage + _stage_dir * 14.0 + Vector3(0.0, 1.3, 0.0)
	var want := focus + Vector3(cos(_orbit) * 8.5, 3.2, sin(_orbit) * 8.5)
	var space := _level.get_world_3d().direct_space_state
	var q := PhysicsRayQueryParameters3D.create(focus, want)
	q.collision_mask = 1
	var hit := space.intersect_ray(q)
	if not hit.is_empty():
		var wall: Vector3 = hit["position"]
		var dir := (want - focus).normalized()
		want = wall - dir * 0.6
	_cam.global_position = want
	_cam.look_at(focus, Vector3.UP)
	_cam.fov = 55.0


## 玩家自己打：瞄最近的可见敌人，点射；没目标就沿街道走。
func _update_combat(delta: float) -> void:
	if _player == null or not is_instance_valid(_player):
		return
	var eye := _player.global_position + Vector3(0.0, 1.55, 0.0)
	var target := _nearest_visible_enemy(eye)
	_fire_cd -= delta
	if target != Vector3.INF:
		var to := target - eye
		var dir := to.normalized()
		_player.rotation.y = atan2(-dir.x, -dir.z)
		_player.set("_pitch", -asin(clampf(dir.y, -0.5, 0.5)))
		if _fire_cd <= 0.0 and to.length() < 70.0:
			_player.weapon.try_fire()
			# 八成是连发，两成是停一下，像人在压枪而不是机枪。
			_fire_cd = randf_range(0.08, 0.14) if randf() < 0.8 else randf_range(0.45, 0.9)
	elif _mode == MODE_FIRST:
		_player.rotation.y = atan2(-_stage_dir.x, -_stage_dir.z)
		_player.set("_pitch", 0.0)


## 最近的、看得见的活着的敌人胸口；没有就返回 Vector3.INF。
func _nearest_visible_enemy(eye: Vector3) -> Vector3:
	if _squad == null or not is_instance_valid(_squad):
		return Vector3.INF
	var space := _level.get_world_3d().direct_space_state
	var best := Vector3.INF
	var best_d := 90.0
	for e in _squad.enemies:
		if e == null or not is_instance_valid(e):
			continue
		if int(e.get("state")) == 4 or float(e.get("health")) <= 0.0:
			continue
		var chest := (e as Node3D).global_position + Vector3(0.0, 1.2, 0.0)
		var d := eye.distance_to(chest)
		if d >= best_d:
			continue
		var q := PhysicsRayQueryParameters3D.create(eye, chest)
		q.collision_mask = 1
		q.exclude = [_player.get_rid()]
		if space.intersect_ray(q).is_empty():
			best_d = d
			best = chest
	return best


## 背景世界必须一直"活着"但不能出事。
## 玩家每帧兜底：血量/血容量给一个打不死的数、不失血、关掉随机倒地——
## 一旦被打倒，镜头会贴到地面、枪也藏起来，第一人称镜头就废了。
func _keep_alive(delta: float) -> void:
	if _player != null and is_instance_valid(_player):
		if not _player.is_alive() or bool(_player.get("downed")):
			# 兜底没拦住（极少见）：重摆一次当前镜头，并保证鼠标还给菜单。
			if debug_log:
				print("BG: 玩家倒地/阵亡，重摆当前镜头")
			_apply_mode(_mode)
			Input.mouse_mode = Input.MOUSE_MODE_VISIBLE
			return
		_player.set("downed_disabled", true)
		_player.health = 100000.0
		_player.blood = 500000.0
		_player.set("bleeding", false)
		if _player.weapon != null and _player.weapon.ammo <= 2:
			_player.weapon.ammo = 30
	_keeper -= delta
	if _keeper > 0.0:
		return
	_keeper = 0.4
	if _squad != null and is_instance_valid(_squad):
		for e in _squad.enemies:
			if e != null and is_instance_valid(e) and not e.has_meta("campaign_ally_kill"):
				e.set_meta("campaign_ally_kill", true)


func _exit_tree() -> void:
	Input.action_release("move_forward")
	Sfx.world_muted = false
	if _world != null and is_instance_valid(_world):
		_world.queue_free()

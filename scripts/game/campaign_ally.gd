extends CharacterBody3D

## 战役第 1 章的 AI 友军：跟着玩家走、自己找敌人开枪，无敌，不抢玩家的击杀结算。
##
## 为什么不复用 EnemyAgent：那套是完整战斗 AI（感知/GOAP/掩体/投掷），
## 友军只需要“跟队 + 看得见就打”，用轻量节点更可控，也不会误调用敌对逻辑。
## 命中不直接扣完：伤害把敌人打到 0 时给目标打 campaign_ally_kill 标记，
## EnemyAgent._die() 看到标记就跳过 GameState.on_enemy_killed，玩家拿不到这笔击杀钱。

const SPEED := 4.4
const GRAVITY := 18.0
const FIRE_RANGE := 55.0
const FIRE_INTERVAL := 0.9
const DAMAGE := 26.0
const AIM_HEIGHT := 1.1

var follow_target: Node3D
var squad: Node
var slot := 0
var agent: NavigationAgent3D
var _nav_target := Vector3.INF
var _cooldown := 0.6
var _materials: Array[StandardMaterial3D] = []
## 自检计数：只在探针里读，运行时无副作用。
var debug_seen := 0
var debug_shots := 0
var debug_hits := 0


func _ready() -> void:
	name = "CampaignAlly%d" % slot
	# 友军不参与任何射线/碰撞：敌人 mask 1|2 打不到，玩家 mask 1|4 也不会被挡住。
	collision_layer = 0
	collision_mask = 1
	add_to_group("campaign_allies")
	_build_collision()
	_build_body()
	agent = NavigationAgent3D.new()
	agent.path_desired_distance = 0.6
	agent.target_desired_distance = 0.9
	agent.avoidance_enabled = false
	agent.height = 1.8
	agent.radius = 0.45
	add_child(agent)


## player 是跟随目标，squad 用来在 enemies 里挑目标，index 决定站在玩家哪一侧。
func bind(player: Node3D, squad_ref: Node, index: int) -> void:
	follow_target = player
	squad = squad_ref
	slot = index


func _physics_process(delta: float) -> void:
	if follow_target == null or not is_instance_valid(follow_target):
		return
	_update_follow(delta)
	_cooldown -= delta
	if _cooldown <= 0.0:
		_cooldown = FIRE_INTERVAL
		var target := _pick_target()
		if target != null:
			_fire_at(target)


func _update_follow(delta: float) -> void:
	var basis := Basis(Vector3.UP, follow_target.global_rotation.y)
	var side := -1.0 if slot % 2 == 0 else 1.0
	var back := 1.8 + float(slot) * 0.7
	var want: Vector3 = follow_target.global_position + basis * Vector3(side * 2.2, 0.0, back)
	# 跟丢（被墙卡住/被自己人挤开）时直接归队，避免友军永远停在半路。
	if global_position.distance_to(follow_target.global_position) > 35.0:
		global_position = want + Vector3(0.0, 0.2, 0.0)
		_nav_target = Vector3.INF
	# 目标点移动很小就不重算路径：2 个友军每帧寻路没有必要。
	if _nav_target == Vector3.INF or _nav_target.distance_to(want) > 0.9:
		agent.target_position = want
		_nav_target = want
	var next := agent.get_next_path_position()
	var to := next - global_position
	to.y = 0.0
	var dist := to.length()
	if dist > 0.3:
		var dir := to / dist
		velocity.x = move_toward(velocity.x, dir.x * SPEED, SPEED * 8.0 * delta)
		velocity.z = move_toward(velocity.z, dir.z * SPEED, SPEED * 8.0 * delta)
		look_at(global_position + Vector3(dir.x, 0.0, dir.z), Vector3.UP)
	else:
		velocity.x = move_toward(velocity.x, 0.0, SPEED * 6.0 * delta)
		velocity.z = move_toward(velocity.z, 0.0, SPEED * 6.0 * delta)
	if not is_on_floor():
		velocity.y -= GRAVITY * delta
	else:
		velocity.y = -0.1
	move_and_slide()


func _pick_target() -> Node3D:
	if squad == null:
		return null
	var best: Node3D = null
	var best_dist := FIRE_RANGE
	for raw in squad.get("enemies"):
		if raw == null or not is_instance_valid(raw):
			continue
		if raw.has_method("is_dead") and bool(raw.is_dead()):
			continue
		var enemy := raw as Node3D
		if enemy == null:
			continue
		var d := global_position.distance_to(enemy.global_position)
		if d >= best_dist or not _can_see(enemy):
			continue
		best = enemy
		best_dist = d
		debug_seen += 1
	return best


func _can_see(enemy: Node3D) -> bool:
	var from := _muzzle()
	var to := enemy.global_position + Vector3(0.0, AIM_HEIGHT, 0.0)
	var query := PhysicsRayQueryParameters3D.create(from, to, 1 | 4)
	var exclude: Array[RID] = [get_rid()]
	query.exclude = exclude
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	return not hit.is_empty() and hit.get("collider") == enemy


func _fire_at(enemy: Node3D) -> void:
	var from := _muzzle()
	var aim := enemy.global_position + Vector3(0.0, AIM_HEIGHT, 0.0)
	var jitter := Vector3(randf_range(-0.22, 0.22), randf_range(-0.16, 0.16), randf_range(-0.22, 0.22))
	var to := aim + jitter
	var query := PhysicsRayQueryParameters3D.create(from, to, 1 | 4)
	var exclude: Array[RID] = [get_rid()]
	query.exclude = exclude
	var hit := get_world_3d().direct_space_state.intersect_ray(query)
	var end: Vector3 = to
	if not hit.is_empty():
		end = hit.get("position", to)
	debug_shots += 1
	Support.spawn_air_tracer(from, end)
	if not hit.is_empty() and hit.get("collider") == enemy:
		debug_hits += 1
		var dir := (end - from).normalized()
		# 友军打死的不给玩家结算：先看这一发是否会把目标打空。
		if float(enemy.get("health")) <= DAMAGE:
			enemy.set_meta("campaign_ally_kill", true)
		enemy.call("take_damage", DAMAGE, dir)
		Sfx.play_at("m249", from, -10.0, randf_range(1.02, 1.12))


func _muzzle() -> Vector3:
	return to_global(Vector3(0.26, 1.28, -0.55))


func _build_collision() -> void:
	# 没有碰撞体时 CharacterBody3D 不会贴地：友军会直接穿过地面掉到几百米下。
	var shape := CollisionShape3D.new()
	var capsule := CapsuleShape3D.new()
	capsule.radius = 0.30
	capsule.height = 1.70
	shape.shape = capsule
	shape.position = Vector3(0.0, 0.85, 0.0)
	add_child(shape)


func _build_body() -> void:
	var uniform := _mat(Color(0.33, 0.37, 0.26))
	var vest := _mat(Color(0.17, 0.19, 0.15))
	var skin := _mat(Color(0.66, 0.51, 0.39))
	var helmet := _mat(Color(0.25, 0.27, 0.21))
	var steel := _mat(Color(0.10, 0.11, 0.10))
	var amber := _mat(Color(0.86, 0.66, 0.24))
	_box(Vector3(0.46, 0.24, 0.30), Vector3(0.0, 0.12, 0.0), steel)
	_box(Vector3(0.17, 0.72, 0.20), Vector3(-0.12, 0.60, 0.0), uniform)
	_box(Vector3(0.17, 0.72, 0.20), Vector3(0.12, 0.60, 0.0), uniform)
	_box(Vector3(0.48, 0.56, 0.28), Vector3(0.0, 1.12, 0.0), uniform)
	_box(Vector3(0.52, 0.36, 0.34), Vector3(0.0, 1.12, 0.0), vest)
	_box(Vector3(0.14, 0.34, 0.16), Vector3(-0.31, 1.16, -0.02), uniform)
	_box(Vector3(0.14, 0.34, 0.16), Vector3(0.31, 1.16, -0.02), uniform)
	_box(Vector3(0.24, 0.24, 0.24), Vector3(0.0, 1.54, 0.0), skin)
	_box(Vector3(0.30, 0.16, 0.30), Vector3(0.0, 1.66, 0.0), helmet)
	_box(Vector3(0.08, 0.08, 0.05), Vector3(-0.18, 1.24, -0.18), amber)
	_box(Vector3(0.08, 0.08, 0.05), Vector3(0.18, 1.24, -0.18), amber)
	# 步枪：机匣 + 枪管 + 弹匣，朝 -Z。
	_box(Vector3(0.07, 0.10, 0.46), Vector3(0.17, 1.22, -0.28), steel)
	_box(Vector3(0.04, 0.04, 0.34), Vector3(0.17, 1.25, -0.66), steel)
	_box(Vector3(0.06, 0.16, 0.10), Vector3(0.17, 1.10, -0.22), steel)
	var label := Label3D.new()
	label.text = "友军"
	label.font_size = 28
	label.outline_size = 6
	label.billboard = BaseMaterial3D.BILLBOARD_ENABLED
	label.no_depth_test = true
	label.position = Vector3(0.0, 2.05, 0.0)
	label.modulate = Color(0.72, 0.88, 0.58)
	add_child(label)


func _box(size: Vector3, pos: Vector3, mat: Material) -> void:
	var mesh := BoxMesh.new()
	mesh.size = size
	var inst := MeshInstance3D.new()
	inst.mesh = mesh
	inst.material_override = mat
	inst.position = pos
	inst.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_ON
	add_child(inst)


func _mat(color: Color) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = 0.92
	_materials.append(mat)
	return mat

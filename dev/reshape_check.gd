extends Node

## 物件重构的硬门槛：
##   1. 建筑与建筑不许重叠（改建筑最容易出的错，肉眼很难发现）；
##   2. 敌人/玩家出生点不许卡在实体里（"AI 刷墙里"）；
##   3. 出生点必须在地图边界内。
## 任何重构改完都必须跑这个探针，输出 0 才算过。
##
## 用法: godot --headless --path . res://dev/reshape_check.tscn

## 允许的贴边重叠面积（m²）：两栋楼共用一面墙时会有极小交叠，不算错。
const OVERLAP_TOLERANCE := 0.25
## 出生点检测用的高度（米）：1.2 米避开路缘（0.7 米），但会撞到任何墙体。
const PROBE_HEIGHT := 1.2
## 允许的"被占"出生点数量（0 才合格，留这个常量是为了输出可读）。
const MAX_BLOCKED := 0

var _failures := 0


func _ready() -> void:
	GameState.skip_save_load = true
	GameState.set_time_mode("day")
	# 关卡是随机的：默认关卡每次 randomize()，单跑一次可能正好没重叠。
	# 用 TS_SEED 固定种子，配合外部脚本循环多个种子，才能查出"偶发重叠"。
	var seed_env := OS.get_environment("TS_SEED")
	if seed_env != "":
		LevelBuilder.forced_seed = int(seed_env)
		print("RESHAPE: 固定种子 %d" % LevelBuilder.forced_seed)
	var main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await get_tree().create_timer(2.0).timeout

	var deploy = main.get_node_or_null("DeployScreen")
	if deploy != null:
		deploy._deploy()
	await get_tree().create_timer(1.5).timeout

	var level = main.get("level")
	if level == null:
		push_error("RESHAPE: 没有关卡")
		get_tree().quit(1)
		return

	_check_buildings(level)
	_check_spawns(level)
	_check_player_spawn(level)

	print("RESHAPE: 完成，异常=%d" % _failures)
	# 种子里扫描时把结论写进一个文件，外部脚本只读这一行，
	# 免得 Godot 的 stderr 噪声把 CI 输出淹掉。
	var out_path := OS.get_environment("TS_OUT")
	if out_path != "":
		var f := FileAccess.open(out_path, FileAccess.WRITE)
		if f != null:
			f.store_string("异常=%d" % _failures)
	get_tree().quit(0 if _failures == 0 else 1)


## 建筑 AABB 两两相交面积超过容差 → 记为重叠。
func _check_buildings(level) -> void:
	var buildings: Array = level.buildings
	var boxes: Array[Rect2] = []
	for raw in buildings:
		if not (raw is Dictionary):
			continue
		var b: Dictionary = raw
		var c: Vector3 = b.get("center", Vector3.ZERO)
		var sz: Vector2 = b.get("size", Vector2.ZERO)
		if sz.x <= 0.0 or sz.y <= 0.0:
			continue
		# buildings[i].size 是"世界占地"，不是楼体局部尺寸：_add_building 在 rot=90 时
		# 已经先把局部边换成 footprint（local_size = swap(foot)），再整体旋转 90°，
		# 转回来的世界边正好还是 foot。所以这里**不能**再按 rot 换边——换了等于把 90°
		# 的楼当成转置矩形去比，会报出根本不存在的重叠（seed=1/3 那两对就是这种假重叠：
		# 网格实测 #8 真实占地 20.6×15.5，与其 size 18.9×13.9 同向，另一栋在 3.6 米外）。
		boxes.append(Rect2(c.x - sz.x * 0.5, c.z - sz.y * 0.5, sz.x, sz.y))

	var overlaps := 0
	var worst := 0.0
	for i in boxes.size():
		for j in range(i + 1, boxes.size()):
			var inter: Rect2 = boxes[i].intersection(boxes[j])
			if inter.size.x <= 0.0 or inter.size.y <= 0.0:
				continue
			var area := inter.size.x * inter.size.y
			if area > OVERLAP_TOLERANCE:
				overlaps += 1
				worst = maxf(worst, area)
	if overlaps == 0:
		print("RESHAPE: 建筑不重叠 OK（%d 栋）" % boxes.size())
	else:
		push_error("RESHAPE: 建筑重叠 %d 对（最大 %.1f m²）" % [overlaps, worst])
		_failures += 1


## 出生点：1.2 米高处有点查询命中就说明卡在墙/家具里。
func _check_spawns(level) -> void:
	var spawns: Array = level.enemy_spawns
	var space = level.get_world_3d().direct_space_state
	if space == null or spawns.is_empty():
		push_error("RESHAPE: 没有出生点或物理空间")
		_failures += 1
		return
	var blocked := 0
	var outside := 0
	var bounds: Rect2 = level.play_bounds
	for raw in spawns:
		if not (raw is Vector3):
			continue
		var p: Vector3 = raw
		if not bounds.grow(1.0).has_point(Vector2(p.x, p.z)):
			outside += 1
			continue
		var query := PhysicsPointQueryParameters3D.new()
		query.position = p + Vector3(0, PROBE_HEIGHT, 0)
		query.collision_mask = 1
		if not space.intersect_point(query, 1).is_empty():
			blocked += 1
	if blocked <= MAX_BLOCKED and outside == 0:
		print("RESHAPE: 出生点不卡墙 OK（%d 个）" % spawns.size())
	else:
		push_error("RESHAPE: 出生点卡墙 %d 个 / 越界 %d 个（共 %d）" % [
			blocked, outside, spawns.size()])
		_failures += 1


func _check_player_spawn(level) -> void:
	var player = get_tree().get_first_node_in_group("player")
	if player == null:
		return
	var bounds: Rect2 = level.play_bounds
	var p: Vector3 = player.global_position
	if not bounds.grow(2.0).has_point(Vector2(p.x, p.z)):
		push_error("RESHAPE: 玩家出生点在边界外 (%.0f, %.0f)" % [p.x, p.z])
		_failures += 1
		return
	print("RESHAPE: 玩家出生点在地图内 OK")

extends LevelBuilder

## 训练场：一块封闭的平坦射击区，按 25/50/75/100/150 米摆钢靶。
## 不生成敌人、不参与经济结算；main 在 GameState.training_range 时用这个 builder。
## 靶子挂在敌人层（4），玩家射线 mask 是 1|4，能打到且不会被导航烘焙进去。

const RANGE_HALF_W := 45.0
const RANGE_HALF_D := 90.0
# 靶位：z 是靶面位置，距离按射击线 z=78 计算。
## move = [单侧行程 m, 角速度]；不写的靶是固定靶。
const TARGET_LINES := [
	{"z": 53.0, "label": "25 m", "xs": [-5.0, 0.0, 5.0], "size": Vector2(0.5, 0.6)},
	{"z": 28.0, "label": "50 m", "xs": [-6.0, 6.0], "size": Vector2(0.55, 0.7)},
	{"z": 28.0, "label": "", "xs": [0.0], "size": Vector2(0.55, 0.7),
		"move": Vector2(4.5, 0.9)},
	{"z": 3.0, "label": "75 m", "xs": [-4.0, 4.0], "size": Vector2(0.6, 0.8),
		"move": Vector2(5.0, 1.1)},
	{"z": -22.0, "label": "100 m", "xs": [-6.0, 0.0, 6.0], "size": Vector2(0.7, 0.9)},
	{"z": -72.0, "label": "150 m", "xs": [-3.0, 3.0], "size": Vector2(1.0, 1.2)},
]
const PLATE_COLOR := Color(0.86, 0.42, 0.12)

const TrainingTargetScript := preload("res://scripts/game/training_target.gd")

## 与 RuinedCityBuilder 同名：main / BoundaryGuard 按基类字段名读取。
var play_bounds := Rect2(-RANGE_HALF_W, -RANGE_HALF_D,
	RANGE_HALF_W * 2.0, RANGE_HALF_D * 2.0)
var map_size_used := "training"

var _player: Player
var _score: Label3D
var _shots := 0
var _hits := 0
# 弹夹精度：打空一匣结算一次「命中 / 射击」，交给每日任务的准头模板。
var _mag_shots := 0
var _mag_hits := 0
# 连续爆头：一发只统计一次，任何脱靶或躯干命中断掉连击。
var _head_streak := 0
var _shot_hit := false


func build() -> void:
	cover_points.clear()
	enemy_spawns.clear()
	furniture_obstacles.clear()
	buildings.clear()
	_box_bodies = 0
	_merge_buffer.clear()
	play_bounds = Rect2(-RANGE_HALF_W, -RANGE_HALF_D,
		RANGE_HALF_W * 2.0, RANGE_HALF_D * 2.0)
	# 射击线在 z=78，面向 -Z。
	player_spawn = Vector3(0.0, 0.25, 78.0)

	_add_range_ground()
	_add_berms()
	_add_targets()
	_add_signs()
	_add_scoreboard()
	_add_floodlights()
	# 训练场的静态视觉件也走合并（_add_box 只把视觉件排队，不建 mesh），
	# 这里不 flush 的话整块地坪和挡墙会变成"只有碰撞、看不见"。
	_flush_merge(self)
	_bake()
	print("RANGE: static_boxes=%d targets=%d polys=%d" % [
		_box_bodies, get_tree().get_nodes_in_group("training_targets").size(),
		navigation_mesh.get_polygon_count()])


func _add_range_ground() -> void:
	var asphalt := _get_asphalt()
	var asphalt_n := _get_asphalt_normal()
	var asphalt_r := _get_asphalt_rough()
	_add_box(Vector3(0.0, -0.2, 0.0), Vector3(RANGE_HALF_W * 2.0, 0.4, RANGE_HALF_D * 2.0),
		Color(0.34, 0.35, 0.36), 2.0, asphalt, asphalt_n, asphalt_r)
	# 射击线：一条白漆，给玩家一个固定的站位参照。
	_add_box(Vector3(0.0, 0.02, 78.0), Vector3(RANGE_HALF_W * 1.6, 0.04, 0.25),
		Color(0.82, 0.82, 0.78))
	# 射击位矮台：站着靠一下，不挡视线。
	for x in [-12.0, 0.0, 12.0]:
		_add_box(Vector3(x, 0.55, 79.6), Vector3(6.0, 1.1, 0.5),
			Color(0.46, 0.46, 0.45), 1.0, _get_concrete())


func _add_berms() -> void:
	var dirt := Color(0.33, 0.29, 0.23)
	# 后挡墙 8 米高，把飞出去的子弹全部接住。
	_add_box(Vector3(0.0, 4.0, -RANGE_HALF_D + 1.0),
		Vector3(RANGE_HALF_W * 2.0, 8.0, 2.0), dirt, 1.5, _get_noise_texture())
	for side in [-1.0, 1.0]:
		_add_box(Vector3(side * (RANGE_HALF_W - 1.0), 3.0, 0.0),
			Vector3(2.0, 6.0, RANGE_HALF_D * 2.0), dirt, 1.5, _get_noise_texture())
	_add_box(Vector3(0.0, 3.0, RANGE_HALF_D - 1.0),
		Vector3(RANGE_HALF_W * 2.0, 6.0, 2.0), dirt, 1.5, _get_noise_texture())


func _add_targets() -> void:
	for line: Dictionary in TARGET_LINES:
		var z: float = float(line["z"])
		var size: Vector2 = line["size"]
		var move: Vector2 = line.get("move", Vector2.ZERO)
		for x: float in line["xs"]:
			var target := TrainingTargetScript.new()
			target.name = "Target"
			target.position = Vector3(x, 0.0, z)
			target.add_to_group("training_targets")
			add_child(target)
			target.build(size.x, size.y, PLATE_COLOR)
			if move != Vector2.ZERO:
				# 每个靶错开相位，避免整排同步摆动。
				target.set_motion(move.x, move.y, absf(x) * 0.6)
			# 每日任务取数用：距离按射击线 z=78 折算，移动靶单独标出来。
			target.set_meta("range_m", 78.0 - z)
			target.set_meta("moving", move != Vector2.ZERO)
			target.hit.connect(_on_target_hit.bind(target))


func _add_signs() -> void:
	for line: Dictionary in TARGET_LINES:
		var label := Label3D.new()
		label.text = String(line["label"])
		label.font_size = 96
		label.pixel_size = 0.011
		label.modulate = Color(0.95, 0.93, 0.86)
		label.outline_size = 18
		label.no_depth_test = false
		label.billboard = BaseMaterial3D.BILLBOARD_DISABLED
		label.position = Vector3(-RANGE_HALF_W + 7.0, 2.6, float(line["z"]))
		add_child(label)
	# 射击线提示牌。
	var tip := Label3D.new()
	tip.text = "训练场  ·  击中即倒，1.6 秒复位  ·  部分人形靶左右移动"
	tip.font_size = 44
	tip.pixel_size = 0.010
	tip.modulate = Color(0.80, 0.86, 0.78)
	tip.outline_size = 14
	tip.position = Vector3(0.0, 3.7, 72.5)
	add_child(tip)


## 靶场照明：阴天底图上钢靶容易糊成暗块，沿射击线补几盏泛光灯。
func _add_floodlights() -> void:
	var warm := Color(1.0, 0.94, 0.82)
	for entry in [
		[Vector3(-34.0, 7.0, 62.0), true],
		[Vector3(34.0, 7.0, 62.0), true],
		[Vector3(0.0, 8.0, 20.0), false],
		[Vector3(0.0, 8.0, -30.0), false],
	]:
		var pos: Vector3 = entry[0]
		_add_lamp(pos, warm, 3.0, 46.0, bool(entry[1]))
		if bool(entry[1]):
			# 有独立灯柱的只补两根，避免挡视线；中间两盏挂在看不见的高处。
			_add_box(Vector3(pos.x, pos.y * 0.5, pos.z),
				Vector3(0.16, pos.y, 0.16), Color(0.18, 0.18, 0.19))


func _add_scoreboard() -> void:
	_score = Label3D.new()
	# 牌面挂在射击台前方约 5 米、略高于视线，既在沙袋附近又不会糊满屏幕。
	_score.font_size = 48
	_score.pixel_size = 0.008
	_score.modulate = Color(0.72, 0.92, 0.62)
	_score.outline_size = 16
	_score.position = Vector3(0.0, 2.9, 73.0)
	add_child(_score)
	_update_score()


## main 在玩家建好后调用：接开火信号统计精度。
func attach_player(player_ref: Player) -> void:
	_player = player_ref
	if _player == null or _player.weapon == null:
		return
	if not _player.weapon.fired.is_connected(_on_player_fired):
		_player.weapon.fired.connect(_on_player_fired)


func _on_player_fired() -> void:
	# 上一发飞出去到这一发开火之间没有命中任何靶 = 脱靶，连击断在这里。
	if not _shot_hit:
		_head_streak = 0
	_shot_hit = false
	_shots += 1
	_mag_shots += 1
	# 扣弹在 fired.emit() 之前完成，这里读到的已经是打完这一发后的余弹。
	if _player != null and _player.weapon != null and _player.weapon.ammo <= 0:
		_settle_mag_accuracy()
	_update_score()


func _on_target_hit(head: bool, target_ref: Node) -> void:
	_hits += 1
	_mag_hits += 1
	_shot_hit = true
	var ctx: Dictionary = GameState._daily_ctx()
	# 连续爆头：每满 3 连记一轮，之后重新从零开始连。
	if head:
		_head_streak += 1
		if _head_streak % 3 == 0:
			GameState.daily.report("range_headshots", 1, ctx)
	else:
		_head_streak = 0
	var range_m := float(target_ref.get_meta("range_m", 0.0))
	# 100 米靶三个靶位，折算距离 100 米，留 5 米容差给靶宽与站位。
	if range_m >= 95.0 and range_m <= 105.0:
		GameState.daily.report("range_100", 1, ctx)
	if bool(target_ref.get_meta("moving", false)):
		GameState.daily.report("moving_target", 1, ctx)
	_update_score()


## 一匣打空才算一次精度：中途换弹/补弹的那一发不计入另一匣。
func _settle_mag_accuracy() -> void:
	var shots := _mag_shots
	var hits := _mag_hits
	_mag_shots = 0
	_mag_hits = 0
	if shots <= 0 or hits <= 0:
		return
	var acc := clampf(float(hits) / float(shots) * 100.0, 0.0, 100.0)
	GameState.daily.report_best("accuracy", int(round(acc)), GameState._daily_ctx())


func _update_score() -> void:
	if _score == null:
		return
	var acc := 0.0 if _shots <= 0 else float(_hits) / float(_shots) * 100.0
	_score.text = "命中 %d / 射击 %d  ·  精度 %d%%" % [_hits, _shots, int(round(acc))]

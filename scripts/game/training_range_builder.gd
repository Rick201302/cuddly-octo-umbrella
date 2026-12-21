extends LevelBuilder

## 训练场：一块封闭的平坦射击区，按 25/50/75/100/150 米摆真人形试炼靶（穿真实护甲）。
## 不生成敌人、不参与经济结算；main 在 GameState.training_range 时用这个 builder。
## 靶子挂在敌人层（4），玩家射线 mask 是 1|4，能打到且不会被导航烘焙进去。

const RANGE_HALF_W := 45.0
const RANGE_HALF_D := 90.0
# 靶位：z 是靶面位置，距离按射击线 z=78 计算。
## move = [单侧行程 m, 角速度]；不写的靶是固定靶。
const TARGET_LINES := [
	{"z": 68.0, "label": "10 m", "xs": [-7.0, 0.0, 7.0], "size": Vector2(0.45, 0.5)},
	{"z": 53.0, "label": "25 m", "xs": [-5.0, 0.0, 5.0], "size": Vector2(0.5, 0.6)},
	{"z": 28.0, "label": "50 m", "xs": [-6.0, 6.0], "size": Vector2(0.55, 0.7)},
	{"z": 28.0, "label": "", "xs": [0.0], "size": Vector2(0.55, 0.7),
		"move": Vector2(4.5, 0.9)},
	{"z": 3.0, "label": "75 m", "xs": [-4.0, 4.0], "size": Vector2(0.6, 0.8),
		"move": Vector2(5.0, 1.1)},
	{"z": -22.0, "label": "100 m", "xs": [-6.0, 0.0, 6.0], "size": Vector2(0.7, 0.9)},
	{"z": -72.0, "label": "150 m", "xs": [-3.0, 3.0], "size": Vector2(1.0, 1.2)},
	{"z": -42.0, "label": "120 m", "xs": [-9.0, 9.0], "size": Vector2(0.85, 1.0)},
]
const PLATE_COLOR := Color(0.86, 0.42, 0.12)

## 人物展示台：射击线东侧，与西侧挑战台左右对称。生涯训练单不摆。
const STAND_POS := Vector3(19.0, 0.0, 76.0)
## 提示只在玩家靠近这个距离内显示（米）。
const STAND_SHOW_DIST := 3.4
const CharacterStandScript := preload("res://scripts/game/character_stand.gd")
const PlayerVisualScript := preload("res://scripts/player/player_visual.gd")
const ItemsScript := preload("res://scripts/game/items.gd")

## 生涯训练合同（1–4）：同一块靶场按合同号换靶位与撤离点，不再另建围栏。
## 玩家站在射击线后 6 米出发，走到线前才开始打，第一张顺带练走位。
signal career_target_hit(head: bool, target: Node)
## 玩家在展示台前按 F：builder 不认识界面，交给 main 打开面板。
signal stand_requested

const CAREER_SPAWN := Vector3(0.0, 0.25, 84.0)
## 每张训练单的靶位：z 是靶面位置（射击线 z=78），move = [单侧行程 m, 角速度]。
const CAREER_TARGETS := {
	1: [
		{"z": 53.0, "xs": [-5.0, 0.0, 5.0], "size": Vector2(0.5, 0.6)},
		{"z": 28.0, "xs": [-6.0, 6.0], "size": Vector2(0.55, 0.7)},
	],
	2: [
		{"z": 53.0, "xs": [-5.0, 5.0], "size": Vector2(0.5, 0.6)},
	],
	3: [
		{"z": 28.0, "xs": [-6.0, 6.0], "size": Vector2(0.55, 0.7)},
		{"z": 3.0, "xs": [-4.0, 4.0], "size": Vector2(0.6, 0.8)},
	],
	4: [
		{"z": 53.0, "xs": [0.0], "size": Vector2(0.5, 0.6)},
		{"z": 28.0, "xs": [-6.0, 6.0], "size": Vector2(0.55, 0.7), "move": Vector2(4.5, 0.9)},
		{"z": 3.0, "xs": [-4.0, 4.0], "size": Vector2(0.6, 0.8), "move": Vector2(5.0, 1.1)},
	],
}
## 第 4 张升起的弹出靶数量（其余三张不摆弹出靶）。
const CAREER_POPUPS := 3

var career_slot := 0
var _career_count := 0

## 靶场挑战：射击线西侧的挑战台，按 E 开始 60 秒限时打靶。
## 躯干 1 分、爆头 2 分；结束后成绩上报「靶场挑战」两个每日任务。
const CHALLENGE_SECONDS := 60.0
const CHALLENGE_HEAD_POINTS := 2
const CONSOLE_POS := Vector3(-19.0, 0.0, 76.0)
## 挑战开始时才升起的弹出靶位置（普通练习时压在地下）。
const POPUP_SPOTS := [
	[Vector3(-13.0, 0.0, 40.0), Vector2(0.5, 0.62)],
	[Vector3(13.0, 0.0, 30.0), Vector2(0.5, 0.62)],
	[Vector3(-6.0, 0.0, 12.0), Vector2(0.55, 0.7)],
	[Vector3(6.0, 0.0, -4.0), Vector2(0.55, 0.7)],
	[Vector3(-16.0, 0.0, -26.0), Vector2(0.6, 0.75)],
	[Vector3(16.0, 0.0, -50.0), Vector2(0.7, 0.85)],
]

const TrialDummyScript := preload("res://scripts/game/trial_dummy.gd")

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
# 靶场挑战状态
var _challenge_active := false
var _challenge_left := 0.0
var _challenge_score := 0
var _challenge_hits := 0
var _challenge_heads := 0
var _challenge_best := 0
var _challenge_near := false
var _popups: Array = []
var _timer: Label3D
var _console_tip: Label3D
var _stand: Node3D
var _stand_tip: Label3D
var _stand_armor_label: Label3D
var _stand_near := false
## 面板打开期间不再抛出请求，也不再让 F 落到挑战台逻辑上。
var _stand_open := false


func build() -> void:
	_begin_range_build()
	_add_range_ground()
	_add_berms()
	_add_targets()
	_add_signs()
	_add_scoreboard()
	# 生涯训练合同是任务关，不摆靶场挑战台：接单后只能练合同要求的内容。
	if career_slot <= 0:
		_add_challenge_console()
		_add_character_booth()
	_add_timer()
	_add_floodlights()
	# 训练场的静态视觉件也走合并（_add_box 只把视觉件排队，不建 mesh），
	# 这里不 flush 的话整块地坪和挡墙会变成"只有碰撞、看不见"。
	_flush_merge(self)
	_bake()
	_report_range_build()


## 分帧建图：和 build() 一样，只是每一步之间让出帧，遮罩的进度条能走。
func build_staged(on_step: Callable = Callable()) -> void:
	_begin_range_build()
	await _advance(on_step, 0.10, "正在铺设靶场地面")
	_add_range_ground()
	_add_berms()
	await _advance(on_step, 0.40, "正在摆放靶子")
	_add_targets()
	_add_signs()
	_add_scoreboard()
	if career_slot <= 0:
		_add_challenge_console()
		_add_character_booth()
	await _advance(on_step, 0.62, "正在架设灯架")
	_add_timer()
	_add_floodlights()
	await _advance(on_step, 0.78, "正在合并静态网格")
	_flush_merge(self)
	await _advance(on_step, 0.90, "正在烘焙导航")
	_bake()
	await _advance(on_step, 0.97, "靶场就绪")
	_report_range_build()


func _advance(on_step: Callable, ratio: float, text: String) -> void:
	if on_step.is_valid():
		on_step.call(ratio, text)
	await get_tree().process_frame


func _begin_range_build() -> void:
	cover_points.clear()
	enemy_spawns.clear()
	furniture_obstacles.clear()
	buildings.clear()
	_box_bodies = 0
	_merge_buffer.clear()
	play_bounds = Rect2(-RANGE_HALF_W, -RANGE_HALF_D,
		RANGE_HALF_W * 2.0, RANGE_HALF_D * 2.0)
	# 射击线在 z=78，面向 -Z。生涯训练单从线后 6 米出发，先走位再开火。
	player_spawn = CAREER_SPAWN if career_slot > 0 else Vector3(0.0, 0.25, 78.0)
	_career_count = 0


func _report_range_build() -> void:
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
	# 射击位矮台：站着靠一下，不挡视线。生涯训练单从矮台后面走过来，
	# 这三块台子会把路堵死，训练时只留地面白线。
	if career_slot <= 0:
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
	if career_slot > 0:
		_add_career_targets()
		return
	for line: Dictionary in TARGET_LINES:
		var z: float = float(line["z"])
		var size: Vector2 = line["size"]
		var move: Vector2 = line.get("move", Vector2.ZERO)
		for x: float in line["xs"]:
			_make_target(Vector3(x, 0.0, z), size, move, false)
	# 弹出靶：只在挑战期间出现，藏在挡墙位置以下。
	for spot: Array in POPUP_SPOTS:
		_popups.append(_make_target(spot[0], spot[1], Vector2.ZERO, true))


## 生涯训练单只摆本张要打的那几排靶；第 4 张额外升起三个弹出靶。
func _add_career_targets() -> void:
	var lines: Array = CAREER_TARGETS.get(career_slot, [])
	for line: Dictionary in lines:
		var z: float = float(line["z"])
		var size: Vector2 = line["size"]
		var move: Vector2 = line.get("move", Vector2.ZERO)
		for x: float in line["xs"]:
			_make_target(Vector3(x, 0.0, z), size, move, false)
	if career_slot != 4:
		return
	for i in mini(CAREER_POPUPS, POPUP_SPOTS.size()):
		var spot: Array = POPUP_SPOTS[i]
		var popup := _make_target(spot[0], spot[1], Vector2.ZERO, true)
		_popups.append(popup)
		# 普通练习里弹出靶压在挡墙下，训练第 4 张要求一开场就立起来。
		popup.call("set_stowed", false)


func _make_target(pos: Vector3, size: Vector2, move: Vector2, popup: bool) -> Node3D:
	var target := TrialDummyScript.new()
	target.name = "Target"
	target.position = pos
	target.add_to_group("training_targets")
	add_child(target)
	target.build(size.x, size.y, PLATE_COLOR)
	if move != Vector2.ZERO:
		# 每个靶错开相位，避免整排同步摆动。
		target.set_motion(move.x, move.y, absf(pos.x) * 0.6)
	# 每日任务取数用：距离按射击线 z=78 折算，移动靶 / 弹出靶单独标出来。
	target.set_meta("range_m", 78.0 - pos.z)
	target.set_meta("moving", move != Vector2.ZERO)
	target.set_meta("popup", popup)
	if career_slot > 0:
		_career_count += 1
	target.hit.connect(_on_target_hit.bind(target))
	if popup:
		target.call("set_stowed", true)
	return target


## 生涯训练单：由 main 在建好后取靶数、接命中信号。
func career_target_count() -> int:
	return _career_count


## 生涯训练单的撤离点：出发位右侧 26 米，打完靶走几步就到。
## 原来钉在靶场纵深（离出生点 114～164 米），训练单变成了折返跑。
func career_extraction_point() -> Vector3:
	return Vector3(26.0, 0.0, 84.0)


func configure_career(slot: int) -> void:
	career_slot = clampi(slot, 1, 4)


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
	# 射击线提示牌：生涯训练单写本张要做的事，练习场写通用说明。
	var tip := Label3D.new()
	tip.text = _career_tip_text()
	tip.font_size = 44
	tip.pixel_size = 0.010
	tip.modulate = Color(0.80, 0.86, 0.78)
	tip.outline_size = 14
	tip.position = Vector3(0.0, 3.7, 72.5)
	add_child(tip)


func _career_tip_text() -> String:
	match career_slot:
		1:
			return "训练 1/4  ·  走到射击线，击倒 25 米与 50 米全部靶"
		2:
			return "训练 2/4  ·  捡起地上的物资，再去右侧撤离区"
		3:
			return "训练 3/4  ·  在射击线布置三件部署物，再去右侧撤离区"
		4:
			return "训练 4/4  ·  击倒全部靶（含移动靶与弹出靶）"
	return "训练场  ·  真人穿甲靶：插板/头盔按真实口径与弹种判定挡下或穿透  ·  击倒后 1.6 秒复位并补满插板  ·  部分人形靶左右移动"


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


## 射击线西侧的挑战台：靠近按 E 开 60 秒挑战。
func _add_challenge_console() -> void:
	if career_slot > 0:
		return
	_add_box(CONSOLE_POS + Vector3(0.0, 0.55, 0.0), Vector3(0.9, 1.1, 0.6),
		Color(0.24, 0.26, 0.24), 1.0)
	_add_box(CONSOLE_POS + Vector3(0.0, 1.16, 0.0), Vector3(1.0, 0.12, 0.7),
		Color(0.46, 0.50, 0.42), 0.8)
	_console_tip = Label3D.new()
	_console_tip.font_size = 56
	_console_tip.pixel_size = 0.009
	_console_tip.modulate = Color(0.96, 0.90, 0.55)
	_console_tip.outline_size = 16
	_console_tip.billboard = BaseMaterial3D.BILLBOARD_DISABLED
	_console_tip.position = CONSOLE_POS + Vector3(0.0, 1.9, 0.0)
	add_child(_console_tip)
	_update_console_tip()


## 射击线东侧的展示台：靠近按 F 打开面板，模型与护甲在面板里换。
func _add_character_booth() -> void:
	if career_slot > 0:
		return
	# 底座：一块方形地台，边缘略高一点，人偶站上去不悬空。
	_add_box(STAND_POS + Vector3(0.0, 0.09, 0.0), Vector3(1.6, 0.18, 1.6),
		Color(0.22, 0.23, 0.22), 1.0)
	_add_box(STAND_POS + Vector3(0.0, 0.22, 0.0), Vector3(1.2, 0.08, 1.2),
		Color(0.30, 0.31, 0.28), 0.8)
	_stand = CharacterStandScript.new()
	_stand.name = "CharacterStand"
	add_child(_stand)
	_stand.position = STAND_POS + Vector3(0.0, 0.26, 0.0)
	# 朝向射击线后方：玩家从 z=78 走过来看到的是正面。
	_stand.rotation.y = PI
	_stand.setup(CharacterStandScript.default_showcase_cfg())
	# 展示台也能打：命中计入练习精度（不进生涯合同与每日任务），倒下 1.6 秒自动立回。
	if not _stand.hit.is_connected(_on_stand_hit):
		_stand.hit.connect(_on_stand_hit)
	_stand_tip = Label3D.new()
	_stand_tip.font_size = 40
	_stand_tip.pixel_size = 0.0055
	_stand_tip.modulate = Color(0.96, 0.90, 0.55)
	_stand_tip.outline_size = 12
	_stand_tip.billboard = BaseMaterial3D.BILLBOARD_DISABLED
	_stand_tip.position = STAND_POS + Vector3(0.0, 2.06, 0.0)
	_stand_tip.text = "[F] 人物展示台 · 可直接射击试甲"
	_stand_tip.visible = false
	add_child(_stand_tip)
	# 护甲等级牌：写明当前插板/头盔档位，面板换装后由 main 调 refresh_stand_armor_label。
	_stand_armor_label = Label3D.new()
	_stand_armor_label.font_size = 34
	_stand_armor_label.pixel_size = 0.005
	_stand_armor_label.modulate = Color(0.80, 0.86, 0.78)
	_stand_armor_label.outline_size = 10
	_stand_armor_label.billboard = BaseMaterial3D.BILLBOARD_DISABLED
	_stand_armor_label.position = STAND_POS + Vector3(0.0, 2.34, 0.0)
	add_child(_stand_armor_label)
	refresh_stand_armor_label()


## 展示台命中：只计练习精度，不发 career_target_hit、不记每日任务。
func _on_stand_hit(_head: bool) -> void:
	_hits += 1
	_mag_hits += 1
	_shot_hit = true
	_update_score()


## main 用：面板换装后刷新护甲等级牌。
func refresh_stand_armor_label() -> void:
	if _stand_armor_label == null or _stand == null:
		return
	# 牌子直接读人偶身上那份 Loadout 的真实字段：背心、插板材质/等级/块数、头盔、面罩，
	# 和射击结算用的是同一份数据，换装后显示和实际防护不会对不上。
	if not _stand.has_method("get_loadout"):
		return
	var slo: Variant = _stand.call("get_loadout")
	if slo == null:
		return
	var carrier_id := String(slo.get("carrier_id"))
	var plate_parts: Array = slo.get("plate_parts")
	var carrier := ItemsScript.armor_carrier(carrier_id)
	var material := ItemsScript.plate_material(String(slo.get("plate_material")))
	var level := ItemsScript.plate_level(int(slo.get("plate_level")))
	var armor_text := String(carrier.get("name", "无背心"))
	if plate_parts.size() > 0:
		armor_text += " · %s%s级插板 ×%d" % [
			String(material.get("name", "")), String(level.get("name", "")), plate_parts.size()]
	else:
		armor_text += " · 无插板"
	var helmet_id := String(slo.get("helmet_id"))
	var helmet_name := "无头盔"
	if helmet_id != "helmet_none":
		helmet_name = String(ItemsScript.helmet_def(helmet_id).get("name", "头盔"))
	var mask_id := String(slo.get("mask_id"))
	if mask_id != "mask_none":
		helmet_name += " + %s" % String(ItemsScript.mask_def(mask_id).get("name", "面罩"))
	_stand_armor_label.text = "护甲：%s · 头盔：%s" % [armor_text, helmet_name]

## main 用：人偶实例，用来 setup 面板和重绑。
func character_stand() -> Node3D:
	return _stand


## main 用：面板开了/关了，开着的期间不再抛请求，也不再处理挑战台的 F。
func set_stand_open(on: bool) -> void:
	_stand_open = on
	_stand_near = false
	if _stand_tip != null:
		_stand_tip.visible = false
	# 面板换装可能改了护甲档位：关闭时刷新等级牌，保证射击前看到的是当前配置。
	refresh_stand_armor_label()


func _update_stand_prompt() -> void:
	if _stand == null or _stand_tip == null:
		return
	var player := get_tree().get_first_node_in_group("player")
	var near := player != null and not _stand_open \
		and (player as Node3D).global_position.distance_to(STAND_POS) <= STAND_SHOW_DIST
	_stand_near = near
	_stand_tip.visible = near
	if near and Input.is_action_just_pressed("interact"):
		stand_requested.emit()


func _add_timer() -> void:
	_timer = Label3D.new()
	_timer.font_size = 96
	_timer.pixel_size = 0.012
	_timer.modulate = Color(0.98, 0.86, 0.40)
	_timer.outline_size = 22
	_timer.position = Vector3(0.0, 5.2, 73.0)
	_timer.visible = false
	add_child(_timer)


func _process(delta: float) -> void:
	# 生涯训练合同没有挑战台，也不跑挑战计时。
	if career_slot > 0:
		return
	if _challenge_active:
		_challenge_left = maxf(0.0, _challenge_left - delta)
		_update_score()
		if _challenge_left <= 0.0:
			_finish_challenge()
		return
	_update_stand_prompt()
	if _stand_open:
		return
	var player := get_tree().get_first_node_in_group("player")
	var near := player != null \
		and (player as Node3D).global_position.distance_to(CONSOLE_POS) <= 3.4
	if near != _challenge_near:
		_challenge_near = near
		_update_console_tip()
	if near and Input.is_action_just_pressed("interact"):
		_start_challenge()


func _start_challenge() -> void:
	if career_slot > 0 or _challenge_active:
		return
	_challenge_active = true
	_challenge_left = CHALLENGE_SECONDS
	_challenge_score = 0
	_challenge_hits = 0
	_challenge_heads = 0
	for target in _popups:
		target.call("set_stowed", false)
	if _timer != null:
		_timer.visible = true
	_update_console_tip()
	_update_score()


func _finish_challenge() -> void:
	GameState.career_best("range_best", float(_challenge_score))
	GameState.career_bump("range_runs", 1)
	_challenge_active = false
	for target in _popups:
		target.call("set_stowed", true)
	if _timer != null:
		_timer.visible = false
	_challenge_best = maxi(_challenge_best, _challenge_score)
	var ctx: Dictionary = GameState._daily_ctx()
	GameState.daily.report_best("range_challenge_score", _challenge_score, ctx)
	GameState.daily.report("range_challenge_runs", 1, ctx)
	_update_console_tip()
	_update_score()


func _update_console_tip() -> void:
	if _console_tip == null:
		return
	if _challenge_active:
		_console_tip.text = "挑战进行中  ·  打完计时结束"
	elif _challenge_best > 0:
		_console_tip.text = "按 E 再来一次  ·  最好成绩 %d 分" % _challenge_best
	else:
		_console_tip.text = "按 E 开始靶场挑战  ·  60 秒限时"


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
	if career_slot > 0:
		career_target_hit.emit(head, target_ref)
	if _challenge_active:
		_challenge_hits += 1
		_challenge_score += CHALLENGE_HEAD_POINTS if head else 1
		if head:
			_challenge_heads += 1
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
	if _challenge_active:
		var left := int(ceil(_challenge_left))
		_score.text = "挑战 %d 秒  ·  %d 分  ·  命中 %d（爆头 %d）" % [
			left, _challenge_score, _challenge_hits, _challenge_heads]
		if _timer != null:
			_timer.text = "%02d" % left
		return
	if _timer != null:
		_timer.text = ""
	var acc := 0.0 if _shots <= 0 else float(_hits) / float(_shots) * 100.0
	_score.text = "命中 %d / 射击 %d  ·  精度 %d%%" % [_hits, _shots, int(round(acc))]

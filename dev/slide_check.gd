extends Node3D

## 滑铲（slide）无头自检：不加载整张地图，只搭一块地板 + 一个 Player。
##
## 覆盖：冲刺中按蹲下触发、起步速度爆发、摩擦减速、胶囊/相机平滑压低、
## 自然结束恢复站姿、短冷却阻止连滑、走路按蹲不触发、空中/离地不能触发、
## 松开方向/Shift 自然结束、横梁下方结束时不站起卡进天花板（移走横梁后再站起）、
## 非硬核体力保持满 / 硬核经 drain_stamina 扣体力。
##
## 用法: godot --headless --path . res://dev/slide_check.tscn
## 退出码: 0 全部通过，1 有失败。

const FLOOR_TOP := 0.0
## 横梁底面高度：比滑铲胶囊（1.2）高、比站姿探测胶囊（1.7）低。
const CEILING_BOTTOM := 1.45
## 横梁覆盖的 z 范围：只盖住滑铲后半段到终点（起步后约 1.9m 才完全蹲下）。
const CEILING_Z_FROM := -8.2
const CEILING_Z_TO := -13.2
## 冲刺助跑时长（秒）：决定起步位置（约 z=-5.9），配合上面的横梁范围。
const RUNUP := 0.7

var _fail := 0
var _checks := 0
var player: Player
var _ceiling: StaticBody3D


func _ready() -> void:
	GameState.test_invincible = true
	GameState.skip_save_load = true
	GameState.hardcore_mode = false
	_build_floor()
	await get_tree().physics_frame
	await get_tree().physics_frame
	await _spawn_player()
	if player == null:
		print("SLIDE: 检查=0 失败=1（Player 脚本未加载）")
		get_tree().quit(1)
		return
	await _run_checks()
	_release_all()
	GameState.hardcore_mode = false
	await _wait(0.05)
	print("SLIDE: 检查=%d 失败=%d" % [_checks, _fail])
	get_tree().quit(0 if _fail == 0 else 1)


# ================================================================ 场景搭建

func _build_floor() -> void:
	var body := StaticBody3D.new()
	body.name = "Floor"
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(200.0, 0.2, 200.0)
	shape.shape = box
	shape.position.y = FLOOR_TOP - 0.1
	body.add_child(shape)
	add_child(body)


func _spawn_player() -> void:
	player = Player.new()
	player.name = "Player"
	add_child(player)
	player.global_position = Vector3(0.0, FLOOR_TOP + 0.1, 0.0)
	await _wait(0.5)


func _spawn_ceiling() -> void:
	_ceiling = StaticBody3D.new()
	_ceiling.name = "Ceiling"
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	var thickness := 0.2
	box.size = Vector3(4.0, thickness, CEILING_Z_FROM - CEILING_Z_TO)
	shape.shape = box
	shape.position = Vector3(0.0, CEILING_BOTTOM + thickness * 0.5,
			(CEILING_Z_FROM + CEILING_Z_TO) * 0.5)
	_ceiling.add_child(shape)
	add_child(_ceiling)
	await _wait(0.1)


# ================================================================ 检查主体

func _run_checks() -> void:
	# ---- 1. 走路按蹲下不触发滑铲，普通蹲姿仍正常 ----
	print("-- 1. 走路按蹲下")
	_release_all()
	await _wait(0.3)
	Input.action_press("move_forward")
	await _wait(0.5)
	_check("走路速度已过阈值但不处于冲刺", _flat_speed() > 5.0 and not player.is_sprinting(),
			"速度=%.2f is_sprinting=%s" % [_flat_speed(), str(player.is_sprinting())])
	await _just_press("crouch")
	_check("走路按蹲下不触发滑铲", not player.is_sliding(),
			"is_sliding=%s 冷却=%.2f" % [str(player.is_sliding()), player.slide_cooldown_left()])
	_check("普通蹲姿仍然生效", player.get_crouch_amount() > 0.05,
			"crouch_amount=%.3f" % player.get_crouch_amount())
	Input.action_release("crouch")
	await _wait(0.3)
	_check("松开后站回", player.get_crouch_amount() <= 0.001, "crouch_amount=%.3f" % player.get_crouch_amount())

	# ---- 2. 空中/离地不能触发 ----
	print("-- 2. 空中限制")
	_release_all()
	await _reset_origin()
	while player.slide_cooldown_left() > 0.0:
		await get_tree().physics_frame
	await _start_sprint(RUNUP)
	_check("冲刺到位", player.is_sprinting() and _flat_speed() > 8.5, "速度=%.2f" % _flat_speed())
	player.global_position += Vector3(0.0, 1.2, 0.0)
	player.velocity.y = 0.0
	await _wait(0.05)
	_check("已离地", not player.is_on_floor(), "y=%.2f" % player.global_position.y)
	_check("空中仍挂冲刺意图", player.is_sprinting(), "is_sprinting=%s" % str(player.is_sprinting()))
	await _just_press("crouch")
	_check("空中按蹲下不触发滑铲", not player.is_sliding(),
			"is_sliding=%s on_floor=%s" % [str(player.is_sliding()), str(player.is_on_floor())])
	_check("空中不进入冷却", is_equal_approx(player.slide_cooldown_left(), 0.0),
			"冷却=%.3f" % player.slide_cooldown_left())
	Input.action_release("crouch")
	await _wait(0.7)
	_check("落地后恢复冲刺", player.is_on_floor() and player.is_sprinting(),
			"on_floor=%s is_sprinting=%s" % [str(player.is_on_floor()), str(player.is_sprinting())])
	_check("落地后冷却仍为 0", is_equal_approx(player.slide_cooldown_left(), 0.0),
			"冷却=%.3f" % player.slide_cooldown_left())

	# ---- 3. 冲刺触发、速度爆发、姿态平滑压低、摩擦减速、自然结束恢复站姿 ----
	print("-- 3. 触发 / 爆发 / 平滑压低 / 减速 / 结束")
	_release_all()
	await _reset_origin()
	while player.slide_cooldown_left() > 0.0:
		await get_tree().physics_frame
	await _start_sprint(RUNUP + 0.1)
	var v_sprint := _flat_speed()
	var h_before: float = player._capsule.height
	var eye_before: float = player.head.position.y
	_check("滑铲前是站姿", absf(h_before - 1.8) < 0.005 and absf(eye_before - 1.6) < 0.01
			and not player.is_crouched(),
			"胶囊=%.3f 眼高=%.3f" % [h_before, eye_before])
	_check("滑铲前处于冲刺", player.is_sprinting() and v_sprint > 8.5,
			"速度=%.2f" % v_sprint)
	await _just_press("crouch")
	_check("冲刺中按蹲下触发滑铲", player.is_sliding(),
			"is_sliding=%s" % str(player.is_sliding()))
	_check("滑铲期间仍算冲刺意图（收枪/禁射沿用）", player.is_sprinting(),
			"is_sprinting=%s" % str(player.is_sprinting()))
	var v_burst := _flat_speed()
	_check("起步速度爆发", v_burst > v_sprint * 1.25 and v_burst > v_sprint + 2.0,
			"冲刺 %.2f → 滑铲起步 %.2f m/s" % [v_sprint, v_burst])
	_check("起步帧方向朝前（-Z）", player.velocity.z < -v_burst * 0.99,
			"velocity=(%.2f, %.2f, %.2f)" % [player.velocity.x, player.velocity.y, player.velocity.z])
	await _wait(0.05)
	var h_mid: float = player._capsule.height
	var eye_mid: float = player.head.position.y
	_check("胶囊高度平滑降低（中间态）", h_mid < 1.77 and h_mid > 1.22,
			"1.80 → %.3f" % h_mid)
	_check("相机高度平滑降低（中间态）", eye_mid < 1.58 and eye_mid > 1.13,
			"1.60 → %.3f" % eye_mid)
	_check("胶囊低于相机且相机在胶囊内", eye_mid > 0.0 and eye_mid < h_mid,
			"眼高=%.3f 胶囊=%.3f" % [eye_mid, h_mid])
	await _wait(0.15)
	var h_low: float = player._capsule.height
	var eye_low: float = player.head.position.y
	_check("滑铲压低到蹲姿胶囊 1.2", absf(h_low - 1.2) < 0.005, "胶囊=%.3f" % h_low)
	_check("滑铲压低到蹲姿相机 1.12", absf(eye_low - 1.12) < 0.005, "眼高=%.3f" % eye_low)
	_check("滑铲中判定为蹲姿", player.is_crouched(), "crouch_amount=%.3f" % player.get_crouch_amount())
	var v1 := _flat_speed()
	await _wait(0.15)
	var v2 := _flat_speed()
	_check("摩擦减速（0.15s 后明显变慢）", v2 < v1 - 1.5, "%.2f → %.2f m/s" % [v1, v2])
	_check("减速期间方向仍锁定朝前", player.velocity.z < -2.0 and absf(player.velocity.x) < 0.01,
			"velocity=(%.2f, %.2f, %.2f)" % [player.velocity.x, player.velocity.y, player.velocity.z])
	var frames := 0
	while player.is_sliding() and frames < 180:
		await get_tree().physics_frame
		frames += 1
	_check("摩擦减速后自然结束", not player.is_sliding(), "剩余等待=%d 帧" % frames)
	_check("结束时速度已降到慢速", _flat_speed() < 4.2, "速度=%.2f" % _flat_speed())
	var cd_after_end := player.slide_cooldown_left()
	_check("结束后进入冷却", cd_after_end > 0.5 and cd_after_end <= 0.75,
			"冷却=%.3f s" % cd_after_end)
	_check("结束后不再算冲刺意图", not player.is_sprinting(), "is_sprinting=%s" % str(player.is_sprinting()))
	Input.action_release("crouch")
	await _wait(0.05)
	var h_rise: float = player._capsule.height
	_check("站起过程平滑（中间态）", h_rise > 1.22 and h_rise < 1.78, "1.20 → %.3f" % h_rise)
	await _wait(0.3)
	_check("站起完成胶囊=1.8", absf(player._capsule.height - 1.8) < 0.005,
			"胶囊=%.3f" % player._capsule.height)
	_check("站起完成相机=1.6", absf(player.head.position.y - 1.6) < 0.01,
			"眼高=%.3f" % player.head.position.y)
	_check("站起后不再蹲", not player.is_crouched() and player.get_crouch_amount() <= 0.001,
			"crouch_amount=%.3f" % player.get_crouch_amount())

	# ---- 4. 冷却期内不能连续再滑 ----
	print("-- 4. 短冷却")
	_check("冷却未结束时仍在冲刺", player.is_sprinting() and _flat_speed() > 8.0,
			"冷却=%.2f 速度=%.2f" % [player.slide_cooldown_left(), _flat_speed()])
	var cd_before := player.slide_cooldown_left()
	_check("进入冷却窗口", cd_before > 0.05, "冷却=%.3f s" % cd_before)
	await _just_press("crouch")
	_check("冷却中再按蹲下不会触发", not player.is_sliding(), "冷却剩余=%.3f s" % cd_before)
	Input.action_release("crouch")
	await _wait(0.3)
	while player.slide_cooldown_left() > 0.0:
		await get_tree().physics_frame
	_check("冷却结束后恢复可用", player.slide_cooldown_left() <= 0.0 and not player.is_sliding(),
			"冷却=%.3f" % player.slide_cooldown_left())
	_check("冷却结束已站好且仍冲刺", not player.is_crouched() and player.is_sprinting(),
			"crouch_amount=%.3f is_sprinting=%s" % [player.get_crouch_amount(), str(player.is_sprinting())])
	await _just_press("crouch")
	_check("冷却结束后可以再次滑铲", player.is_sliding(), "is_sliding=%s" % str(player.is_sliding()))

	# ---- 5. 松开方向键自然结束 ----
	print("-- 5. 松开方向结束")
	Input.action_release("move_forward")
	await _wait(0.05)
	_check("松开方向键滑铲自然结束", not player.is_sliding(),
			"is_sliding=%s 冷却=%.2f" % [str(player.is_sliding()), player.slide_cooldown_left()])
	_check("松开方向后进入冷却", player.slide_cooldown_left() > 0.4,
			"冷却=%.3f s" % player.slide_cooldown_left())
	Input.action_release("crouch")

	# ---- 6. 松开冲刺键自然结束 ----
	print("-- 6. 松开冲刺键结束")
	_release_all()
	await _reset_origin()
	while player.slide_cooldown_left() > 0.0:
		await get_tree().physics_frame
	await _start_sprint(RUNUP)
	await _just_press("crouch")
	_check("（第三段）滑铲已触发", player.is_sliding(), "is_sliding=%s" % str(player.is_sliding()))
	Input.action_release("sprint")
	await _wait(0.05)
	_check("松开冲刺键（Shift）滑铲自然结束", not player.is_sliding(),
			"is_sliding=%s 冷却=%.2f" % [str(player.is_sliding()), player.slide_cooldown_left()])
	_check("松开冲刺键后不再算冲刺", not player.is_sprinting(), "is_sprinting=%s" % str(player.is_sprinting()))
	Input.action_release("crouch")

	# ---- 7. 横梁下方结束时不站起卡进天花板 ----
	print("-- 7. 头顶障碍不卡墙")
	_release_all()
	await _reset_origin()
	while player.slide_cooldown_left() > 0.0:
		await get_tree().physics_frame
	await _spawn_ceiling()
	await _start_sprint(RUNUP)
	await _just_press("crouch")
	_check("头顶有横梁时仍能正常起步滑铲", player.is_sliding(),
			"is_sliding=%s 位置 z=%.2f" % [str(player.is_sliding()), player.global_position.z])
	frames = 0
	while player.is_sliding() and frames < 180:
		await get_tree().physics_frame
		frames += 1
	var z_end := player.global_position.z
	_check("滑铲自然结束", not player.is_sliding(), "剩余等待=%d 帧" % frames)
	_check("滑铲终点位于横梁下方", z_end < CEILING_Z_FROM - 0.2 and z_end > CEILING_Z_TO,
			"z=%.2f（横梁 %.1f..%.1f）" % [z_end, CEILING_Z_FROM, CEILING_Z_TO])
	Input.action_release("sprint")
	Input.action_release("move_forward")
	Input.action_release("crouch")
	await _wait(0.35)
	_check("横梁下松开蹲下也站不起来（crouch_blocked）", player.crouch_blocked,
			"crouch_blocked=%s" % str(player.crouch_blocked))
	_check("横梁下胶囊保持蹲姿 1.2（没有顶进横梁）", absf(player._capsule.height - 1.2) < 0.005,
			"胶囊=%.3f" % player._capsule.height)
	_check("横梁下相机保持低位 1.12", absf(player.head.position.y - 1.12) < 0.005,
			"眼高=%.3f" % player.head.position.y)
	_check("横梁下仍判定为蹲姿", player.is_crouched(), "crouch_amount=%.3f" % player.get_crouch_amount())
	_check("横梁下没有上移/卡墙位移", absf(player.global_position.y - FLOOR_TOP) < 0.03,
			"y=%.3f" % player.global_position.y)
	# 移走横梁后应自动站起
	_ceiling.queue_free()
	_ceiling = null
	await _wait(0.05)
	_check("横梁移走后头顶探测恢复", player._headroom_clear(), "headroom_clear=%s" % str(player._headroom_clear()))
	await _wait(0.35)
	_check("横梁移走后站起：胶囊=1.8", absf(player._capsule.height - 1.8) < 0.005,
			"胶囊=%.3f" % player._capsule.height)
	_check("横梁移走后站起：相机=1.6", absf(player.head.position.y - 1.6) < 0.01,
			"眼高=%.3f" % player.head.position.y)
	_check("横梁移走后 crouch_blocked 清除", not player.crouch_blocked,
			"crouch_blocked=%s" % str(player.crouch_blocked))

	# ---- 8. 体力兼容：非硬核恒满；硬核经 drain_stamina 扣减 ----
	print("-- 8. 体力兼容")
	_release_all()
	await _reset_origin()
	while player.slide_cooldown_left() > 0.0:
		await get_tree().physics_frame
	GameState.hardcore_mode = false
	player.stamina = player.max_stamina
	await _start_sprint(RUNUP)
	await _just_press("crouch")
	_check("非硬核滑铲触发", player.is_sliding(), "is_sliding=%s" % str(player.is_sliding()))
	await _wait(0.2)
	_check("非硬核模式体力保持满（无限）", is_equal_approx(player.stamina, player.max_stamina),
			"stamina=%.1f/%.1f" % [player.stamina, player.max_stamina])
	_release_all()
	await _reset_origin()
	while player.slide_cooldown_left() > 0.0:
		await get_tree().physics_frame
	GameState.hardcore_mode = true
	player.stamina = player.stamina_cap()
	var stamina_before: float = player.stamina
	await _start_sprint(RUNUP)
	_check("硬核模式仍能冲刺到触发阈值", player.is_sprinting() and _flat_speed() >= 4.0,
			"速度=%.2f m/s 体力=%.1f" % [_flat_speed(), player.stamina])
	await _just_press("crouch")
	_check("硬核模式滑铲触发", player.is_sliding(), "is_sliding=%s" % str(player.is_sliding()))
	await _wait(0.2)
	_check("硬核模式滑铲经 drain_stamina 扣体力", player.stamina < stamina_before - 5.0,
			"体力 %.1f → %.1f" % [stamina_before, player.stamina])
	_release_all()
	GameState.hardcore_mode = false


# ================================================================ 工具

func _check(label: String, ok: bool, detail: String) -> void:
	_checks += 1
	if not ok:
		_fail += 1
	print("  [%s] %s（%s）" % ["通过" if ok else "失败", label, detail])


func _wait(seconds: float) -> void:
	var frames := maxi(1, int(ceil(seconds * float(Engine.physics_ticks_per_second))))
	for i in frames:
		await get_tree().physics_frame


## 在测试根节点的 _physics_process 里按下动作：根节点是 Player 的父节点，
## 同一物理帧内先于 Player 的 _physics_process 执行，is_action_just_pressed 必然为真。
## 返回时“按下帧”的玩家物理帧已经跑完，可以直接断言起步结果。
var _pending_press := ""
var _press_frame := 0


func _physics_process(_delta: float) -> void:
	if _pending_press != "":
		_press_frame = Engine.get_physics_frames()
		Input.action_press(_pending_press)
		_pending_press = ""


func _just_press(action: String) -> void:
	_pending_press = action
	# 等到按下帧结束（physics_frame 在节点物理帧之前或之后发出都能保证已处理完）。
	while _pending_press != "":
		await get_tree().physics_frame
	await get_tree().physics_frame


func _flat_speed() -> float:
	return Vector2(player.velocity.x, player.velocity.z).length()


func _release_all() -> void:
	for action in ["sprint", "crouch", "move_forward", "move_back", "move_left", "move_right", "jump"]:
		if Input.is_action_pressed(action):
			Input.action_release(action)


func _reset_origin() -> void:
	_release_all()
	player.velocity = Vector3.ZERO
	player.global_position = Vector3(0.0, FLOOR_TOP + 0.02, 0.0)
	await _wait(0.45)


func _start_sprint(seconds: float) -> void:
	Input.action_press("move_forward")
	Input.action_press("sprint")
	await _wait(seconds)

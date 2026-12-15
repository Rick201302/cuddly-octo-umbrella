extends Node

## 越界惩罚：可行动区由关卡的 play_bounds 提供，玩家在界外停留 15 秒按阵亡结算。
## 不直接 queue_free —— 走 take_damage 才能触发正常的死亡信号、结算和重开流程。

const LIMIT_SECONDS := 15.0
# 没有 play_bounds 的旧关卡（实验场）退回正式关卡的街区尺度。
const FALLBACK_BOUNDS := Rect2(-36.0, -48.0, 72.0, 96.0)
const BANNER_SECONDS := 1.2

var player: Player
var level: LevelBuilder
var hud: Hud

var _outside_time := 0.0
var _last_shown := -1
var _outside := false


func setup(player_ref: Player, level_ref: LevelBuilder, hud_ref: Hud) -> void:
	player = player_ref
	level = level_ref
	hud = hud_ref


func _process(delta: float) -> void:
	if player == null or not is_instance_valid(player) or level == null:
		return
	# 部署台和背包会暂停世界；玩家死亡后也不再倒计时。
	if not player.is_alive() or GameState.deploying:
		_reset()
		return

	var bounds := _bounds()
	var flat := Vector2(player.global_position.x, player.global_position.z)
	if bounds.has_point(flat):
		if _outside and hud != null:
			hud.show_banner("已返回行动区域", 1.6)
		_reset()
		return

	if not _outside:
		_outside = true
		_last_shown = -1
	_outside_time += delta
	var left := int(ceil(LIMIT_SECONDS - _outside_time))
	if left > 0 and left != _last_shown:
		_last_shown = left
		if hud != null:
			hud.show_banner("请返回行动区域，否则你将被视为叛徒。\n%d" % left, BANNER_SECONDS)
	if _outside_time >= LIMIT_SECONDS:
		_outside_time = 0.0
		_outside = false
		# 伤害取当前血量 +1，护甲由 take_damage 自己处理；
		# ignore_invincible = true：越界是规则惩罚，不能被无敌/作弊免疫。
		player.take_damage(player.MAX_BLOOD + 1.0, true)


func _reset() -> void:
	_outside_time = 0.0
	_last_shown = -1
	_outside = false


func _bounds() -> Rect2:
	# 每帧重读，关卡若动态改 play_bounds（例如后续开放新街区）处罚边界也跟着走。
	var value: Variant = level.get("play_bounds")
	if typeof(value) == TYPE_RECT2:
		return value
	return FALLBACK_BOUNDS

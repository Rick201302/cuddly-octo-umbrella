extends Node

## 音频空间层：混响区 + 3D 距离衰减基线。
##
## 两种空间判定，按可用信息自动选择：
## 1) 关卡有 buildings 元数据（level_builder / ruined_city_builder 都写）→ 直接做
##    旋转矩形的包含判定，零物理开销，还能区分 warehouse（厂房）和普通室内；
## 2) 没有元数据 → 每 0.35 秒从玩家头顶打一条 20 米射线，命中屋顶算室内。
## 不在 _process 里逐帧写 AudioServer：只有空间变化时才写一次混响参数。
##
## 用法（main.gd 里 add_child 之后）：
##   audio.bind_player(player); audio.bind_level(level)

signal space_changed(space: String)

const REVERB_BUS := "WorldReverb"
const PROBE_INTERVAL := 0.35
const DEFAULT_SPACE := "street"

## 每个空间的混响与衰减参数。wet/room_size 决定尾音，unit_size/max_distance
## 是给 Sfx 3D 池的衰减基线：室内收得快、厂房传得远、街道居中。
const SPACES: Dictionary = {
	"street": {
		"wet": 0.06, "room_size": 0.22, "damping": 0.82, "spread": 0.45,
		"pre_delay": 12.0, "unit_size": 9.0, "max_distance": 110.0,
	},
	"indoor": {
		"wet": 0.18, "room_size": 0.46, "damping": 0.60, "spread": 0.70,
		"pre_delay": 22.0, "unit_size": 6.0, "max_distance": 60.0,
	},
	"factory": {
		"wet": 0.34, "room_size": 0.86, "damping": 0.42, "spread": 1.00,
		"pre_delay": 38.0, "unit_size": 12.0, "max_distance": 140.0,
	},
}

var _player: Node3D = null
var _level: Node = null
var _reverb: AudioEffectReverb = null
var _bus_index: int = -1
var _owns_bus: bool = false
var _space: String = ""
var _manual: bool = false
var _poll_left: float = 0.0


func _ready() -> void:
	add_to_group("audio_director")
	_setup_reverb_bus()
	_apply_space(DEFAULT_SPACE, true)


func _process(delta: float) -> void:
	if _manual:
		return
	_poll_left -= delta
	if _poll_left > 0.0:
		return
	_poll_left = PROBE_INTERVAL
	if _player == null or not is_instance_valid(_player):
		_auto_bind()
		if _player == null:
			return
	var next_space: String = _detect_space(_player.global_position)
	if next_space != _space:
		_apply_space(next_space, false)


## 外部显式绑定（main.gd 的 player 变量），比自动查找可靠。
func bind_player(player_node: Node3D) -> void:
	_player = player_node


## 绑定关卡根节点；它若有 buildings 数组，室内判定走元数据而不是射线。
func bind_level(level_node: Node) -> void:
	_level = level_node


func current_space() -> String:
	return _space


func _auto_bind() -> void:
	if _player == null and _level != null:
		var candidate: Variant = _level.get("player")
		if candidate is Node3D:
			_player = candidate as Node3D
	if _player == null:
		var found: Node = get_tree().get_first_node_in_group("player")
		if found is Node3D:
			_player = found as Node3D


func _detect_space(pos: Vector3) -> String:
	var indoor: String = _space_from_buildings(pos)
	if not indoor.is_empty():
		return indoor
	return _space_from_raycast(pos)


## 关卡元数据判定：把世界坐标换算到楼的局部坐标，做带旋转的矩形包含。
## 楼与楼重叠时取占地面积最小的那栋（玩家在小屋里就是小屋的混响）。
func _space_from_buildings(pos: Vector3) -> String:
	if _level == null or not is_instance_valid(_level):
		return ""
	var raw: Variant = _level.get("buildings")
	if not (raw is Array):
		return ""
	var buildings: Array = raw
	var best: String = ""
	var best_area: float = 1.0e30
	for entry in buildings:
		if not (entry is Dictionary):
			continue
		var info: Dictionary = entry
		var center_raw: Variant = info.get("center")
		var size_raw: Variant = info.get("size")
		if not (center_raw is Vector3) or not (size_raw is Vector2):
			continue
		var center: Vector3 = center_raw as Vector3
		var size: Vector2 = size_raw as Vector2
		var height: float = float(info.get("height", 6.0))
		var rot: float = float(info.get("rot", 0.0))
		var cos_r: float = float(info.get("rot_cos", cos(rot)))
		var sin_r: float = float(info.get("rot_sin", sin(rot)))
		var d: Vector3 = pos - center
		# 世界 → 楼的局部：绕 Y 轴反向旋转。
		var lx: float = d.x * cos_r + d.z * sin_r
		var lz: float = -d.x * sin_r + d.z * cos_r
		var margin: float = 0.6
		if absf(lx) > size.x * 0.5 + margin or absf(lz) > size.y * 0.5 + margin:
			continue
		if pos.y < center.y - 1.0 or pos.y > center.y + height + 1.5:
			continue
		var area: float = size.x * size.y
		if area < best_area:
			best_area = area
			best = "factory" if String(info.get("kind", "")) == "warehouse" else "indoor"
	return best


## 无元数据时的兜底：头顶 20 米有东西就是室内（屋顶/楼板/管线都算）。
func _space_from_raycast(pos: Vector3) -> String:
	var world: World3D = get_viewport().find_world_3d()
	if world == null:
		return DEFAULT_SPACE
	var query: PhysicsRayQueryParameters3D = PhysicsRayQueryParameters3D.create(
			pos + Vector3.UP * 0.25, pos + Vector3.UP * 20.0)
	if _player is CollisionObject3D:
		var exclude_ids: Array[RID] = []
		exclude_ids.append((_player as CollisionObject3D).get_rid())
		query.exclude = exclude_ids
	var hit: Dictionary = world.direct_space_state.intersect_ray(query)
	return "indoor" if not hit.is_empty() else DEFAULT_SPACE


func _setup_reverb_bus() -> void:
	_bus_index = AudioServer.get_bus_index(REVERB_BUS)
	if _bus_index < 0:
		AudioServer.add_bus()
		_bus_index = AudioServer.bus_count - 1
		AudioServer.set_bus_name(_bus_index, REVERB_BUS)
		AudioServer.set_bus_send(_bus_index, "Master")
		_owns_bus = true
	# 总线上可能已经挂了混响（换关时旧节点没清干净），复用第一个 Reverb。
	var effect_count: int = AudioServer.get_bus_effect_count(_bus_index)
	for i: int in range(effect_count):
		var effect: AudioEffect = AudioServer.get_bus_effect(_bus_index, i)
		if effect is AudioEffectReverb:
			_reverb = effect as AudioEffectReverb
			break
	if _reverb == null:
		_reverb = AudioEffectReverb.new()
		AudioServer.add_bus_effect(_bus_index, _reverb, 0)
	AudioServer.set_bus_volume_db(_bus_index, 0.0)
	AudioServer.set_bus_mute(_bus_index, false)
	# 3D 池整体切到这条总线；总线不存在时 Sfx 自己会退回 Master。
	Sfx.set_world_bus(REVERB_BUS)


## 空间变化时写一次 AudioServer：混响参数 + 3D 衰减基线。
func _apply_space(space_name: String, initial: bool) -> void:
	if not SPACES.has(space_name):
		space_name = DEFAULT_SPACE
	if not initial and space_name == _space:
		return
	_space = space_name
	var config: Dictionary = SPACES[space_name]
	if _reverb != null:
		_reverb.wet = float(config["wet"])
		_reverb.room_size = float(config["room_size"])
		_reverb.damping = float(config["damping"])
		_reverb.spread = float(config["spread"])
		_reverb.predelay_msec = float(config["pre_delay"])
		_reverb.dry = 1.0
	Sfx.set_world_attenuation(float(config["unit_size"]),
			float(config["max_distance"]),
			AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE)
	emit_signal("space_changed", _space)


func _exit_tree() -> void:
	# 把 3D 池还回 Master，再拆自己建的混响总线，避免声音发到已删除的总线上。
	Sfx.set_world_bus("Master")
	Sfx.set_world_attenuation(8.0, 80.0, AudioStreamPlayer3D.ATTENUATION_INVERSE_DISTANCE)
	if _owns_bus and _bus_index >= 0 and _bus_index < AudioServer.bus_count:
		AudioServer.remove_bus(_bus_index)
	_bus_index = -1
	_owns_bus = false

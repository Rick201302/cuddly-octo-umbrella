class_name EquipmentController
extends Node

## 手持道具的状态机：防弹盾牌 / 断线钳 / 激光测距仪。
## 挂在 Player 下面（player.gd 的 _ready 里创建），界面层只读 state()。

## 盾牌被挡下后扣耐久，扣到这个比例以下开始"发抖"（界面层可用）。
const SHIELD_CRACKED_RATIO := 0.3
## 测距要稳定照射 3 秒：移动或挨打都会打断，见 _advance_measure()。
const MEASURE_TIME := 3.0
## 判定"在移动"的水平速度阈值：站着微抖不算。
const MEASURE_MOVE_SPEED := 0.35

var player: Player = null
var current_id := ""
## 盾牌本局剩余耐久；换手/收起不恢复。
var shield_durability := 0.0
var shield_up := false

var _raise := 0.0
var _cooldown := 0.0
var _cutting := false
var _cut_elapsed := 0.0
var _cut_target: Node = null
var _last_measure: Dictionary = {}
var _cut_noise_cd := 0.0
var _measuring := false
var _measure_elapsed := 0.0


func setup(owner: Player) -> void:
	player = owner
	set_process(true)


func _process(delta: float) -> void:
	if _cooldown > 0.0:
		_cooldown = maxf(0.0, _cooldown - delta)
	if _cut_noise_cd > 0.0:
		_cut_noise_cd = maxf(0.0, _cut_noise_cd - delta)
	# 举盾/收盾的过渡，两个方向同速。
	var entry := GearDefs.def("ballistic_shield")
	var raise_time := maxf(0.05, float(entry.get("raise_time", 0.28)))
	if shield_up:
		_raise = minf(1.0, _raise + delta / raise_time)
	else:
		_raise = maxf(0.0, _raise - delta / raise_time)
	if _cutting:
		_advance_cut(delta)
	if _measuring:
		_advance_measure(delta)


# ================================================================ 装备槽

## 本局携带的那件手持道具（每局只能带 1 件，见 GameState.equipped_equipment）。
## 返回数组是为了兼容老调用方（HUD/背包按"可选列表"读）。
## 数量必须 > 0：道具丢出去/丢掉之后就不能再举着它了。
func owned_ids() -> Array:
	var ids: Array = []
	var id := GameState.equipped_equipment
	if id != "" and GameState.gear_available(id) and GameState.item_count(id) > 0:
		ids.append(id)
	return ids


## 切换手持：传空串 = 空手。返回是否成功。
func equip(item_id: String) -> bool:
	if item_id == "":
		_stop_cut()
		unequip()
		return true
	if not GearDefs.is_equipment(item_id):
		return false
	# 资格 = 已解锁 + 已买断 + 背包里还有这件（丢了就捡回来再用）。
	if not GameState.gear_available(item_id) or GameState.item_count(item_id) <= 0:
		return false
	interrupt_measure("cancelled")
	_stop_cut()
	current_id = item_id
	if item_id == "ballistic_shield":
		if shield_durability <= 0.0:
			var entry := GearDefs.def(item_id)
			shield_durability = float(entry.get("durability", 900.0))
		shield_up = false
		_raise = 0.0
	else:
		shield_up = false
		_raise = 0.0
	return true


func unequip() -> void:
	interrupt_measure("cancelled")
	current_id = ""
	shield_up = false
	_raise = 0.0
	_stop_cut()


## 左键按下：盾牌举起 / 断线钳开始剪 / 测距仪测一次。
func press_use() -> void:
	GameState.career_bump("tools", 1)
	match current_id:
		"ballistic_shield":
			if shield_durability > 0.0:
				shield_up = true
		"bolt_cutter":
			begin_cut()
		"laser_rangefinder":
			start_measure()


## 左键松开：盾牌放下 / 断线钳松手取消（剪到一半不保留进度）/
## 测距仪松手即断——读数必须"按住不放"才攒得满，避免点一下就自动测完。
func release_use() -> void:
	match current_id:
		"ballistic_shield":
			shield_up = false
		"bolt_cutter":
			cancel_cut()
		"laser_rangefinder":
			interrupt_measure("released")


## 只有激光测距仪能进瞄准镜（用户要求，其它道具不行）。
func can_ads() -> bool:
	return current_id == "laser_rangefinder"


func is_holding() -> bool:
	return current_id != ""


## 举盾时主武器要锁死；断线钳/测距仪同样占用双手，不能边按 F 边扫。
func blocks_fire() -> bool:
	if current_id == "":
		return false
	if current_id == "ballistic_shield":
		return shield_up
	return true


func shield_raise() -> float:
	return _raise


## 一个"点"的集合：位置始终是玩家前方，相机射线从眼睛出发。
func eye_position() -> Vector3:
	if player == null:
		return Vector3.ZERO
	return player.global_position + Vector3(0.0, 1.55, 0.0)


func forward() -> Vector3:
	if player == null:
		return Vector3.FORWARD
	var camera := player.get_viewport().get_camera_3d()
	if camera != null:
		return -camera.global_transform.basis.z
	return -player.global_transform.basis.z


# ================================================================ 盾牌

## 举盾/收盾。只有手持盾牌时有效。
func toggle_shield() -> bool:
	if current_id != "ballistic_shield" or shield_durability <= 0.0:
		return false
	shield_up = not shield_up
	return true


## 受击前调用：判断这一发是否被盾牌吃掉。
## from_dir 是"子弹来的方向"（从击中点指向射手），零向量时按打不到前面处理。
func try_block_shield(from_dir: Vector3, ammo_id: String, amount: float) -> bool:
	if current_id != "ballistic_shield" or not shield_up or _raise < 0.6:
		return false
	var entry := GearDefs.def("ballistic_shield")
	var half_cone := deg_to_rad(float(entry.get("cone_deg", 68.0)) * 0.5)
	var flat := Vector3(from_dir.x, 0.0, from_dir.z)
	if flat.length_squared() < 0.0001:
		return false
	var facing := Vector3(forward().x, 0.0, forward().z)
	if facing.length_squared() < 0.0001:
		return false
	# 子弹来自正面 = 来向与朝向相反；夹角超过半锥角就按侧后处理。
	if facing.normalized().dot(-flat.normalized()) < cos(half_cone):
		return false
	# 穿甲弹对盾牌更狠：按穿透系数放大耐久消耗。
	var wear := amount
	var ammo := Items.ammo_def(ammo_id)
	if not ammo.is_empty():
		wear = amount * maxf(0.6, float(ammo.get("armor_pen", 1.0)))
	shield_durability = maxf(0.0, shield_durability - wear)
	# 盾牌吃子弹的震动比挨打更"实"：这一下是被挡住的，不是身上挨的。
	GamepadSupport.pulse("shield_hit")
	if shield_durability <= 0.0:
		# 打碎后立刻收起：本局不能再用，界面层通过 state() 读到 cracked。
		shield_up = false
		_raise = 0.0
	return true


func shield_cracked() -> bool:
	if current_id != "ballistic_shield":
		return false
	var entry := GearDefs.def("ballistic_shield")
	return shield_durability <= float(entry.get("durability", 900.0)) * SHIELD_CRACKED_RATIO


## 观察窗裂纹档位：0 完好 / 1 细裂（耐久 ≤ 66%）/ 2 大裂（≤ 33% 或已碎裂）。
## 模型和远端替身都用这个档位，不各自算阈值。
func shield_crack_stage() -> int:
	if current_id != "ballistic_shield":
		return 0
	var max_dur := maxf(1.0, float(GearDefs.def("ballistic_shield").get("durability", 900.0)))
	if shield_cracked() or shield_durability <= max_dur * 0.33:
		return 2
	if shield_durability <= max_dur * 0.66:
		return 1
	return 0


# ================================================================ 测距仪

## 射线测距：不穿墙，打不到就返回 ok=false + reason，界面层必须给反馈。
## 左键按住：开始 3 秒测距读条，期间必须一直按住（松手见 release_use）；
## 移动/受击/换手同样会打断。
func start_measure() -> Dictionary:
	if current_id != "laser_rangefinder":
		return {"ok": false, "reason": "not_holding"}
	if _cooldown > 0.0:
		return {"ok": false, "reason": "cooldown"}
	_measuring = true
	_measure_elapsed = 0.0
	return {"ok": true, "started": true}


## 打断读条：移动、受击、换手都会走到这里。已经完成的一发不会被撤回。
func interrupt_measure(reason := "interrupted") -> void:
	if not _measuring:
		return
	_measuring = false
	_measure_elapsed = 0.0
	_last_measure = {"ok": false, "reason": reason}


func is_measuring() -> bool:
	return _measuring


func measure_progress() -> float:
	if not _measuring:
		return 0.0
	return clampf(_measure_elapsed / MEASURE_TIME, 0.0, 1.0)


## 读条推进：玩家一动就断；满 3 秒才真正打这一发激光。
func _advance_measure(delta: float) -> void:
	if player == null or current_id != "laser_rangefinder":
		interrupt_measure("cancelled")
		return
	var flat := Vector2(player.velocity.x, player.velocity.z).length()
	if flat > MEASURE_MOVE_SPEED:
		interrupt_measure("moved")
		return
	_measure_elapsed += delta
	if _measure_elapsed < MEASURE_TIME:
		return
	_measuring = false
	_measure_elapsed = 0.0
	measure()


func measure() -> Dictionary:
	if current_id != "laser_rangefinder":
		return {"ok": false, "reason": "not_holding"}
	if _cooldown > 0.0:
		return {"ok": false, "reason": "cooldown"}
	if player == null:
		return {"ok": false, "reason": "no_player"}
	_cooldown = float(GearDefs.def("laser_rangefinder").get("cooldown", 0.35))
	var origin := eye_position()
	var dir := forward()
	var max_range := float(GearDefs.def("laser_rangefinder").get("range", 600.0))
	var space := player.get_world_3d().direct_space_state
	var query := PhysicsRayQueryParameters3D.create(origin, origin + dir * max_range, GearDefs.COLLISION_LAYER)
	query.exclude = [player.get_rid()]
	var hit := space.intersect_ray(query)
	if hit.is_empty():
		_last_measure = {"ok": false, "reason": "no_target"}
		return _last_measure
	var point: Vector3 = hit.get("position", origin)
	_last_measure = {
		"ok": true,
		"distance": origin.distance_to(point),
		"point": point,
		"normal": hit.get("normal", Vector3.UP),
		"unit": "m",
	}
	return _last_measure


# ================================================================ 断线钳

## 按住时的入口：找最近的可剪对象，开始计时；已在进行中就继续。
func begin_cut() -> Dictionary:
	if current_id != "bolt_cutter":
		return {"ok": false, "reason": "not_holding"}
	if _cutting and _cut_target != null:
		return {"ok": true, "started": false}
	var entry := GearDefs.def("bolt_cutter")
	var reach := float(entry.get("reach", 2.6))
	var target := DeployField.nearest_cuttable(player.global_position, reach)
	if target == null:
		# 地雷/摄像头虽然也是部署物，但表格明确"不能拆雷/不能关电子设备"。
		return {"ok": false, "reason": "no_cuttable"}
	_cutting = true
	_cut_elapsed = 0.0
	_cut_target = target
	return {"ok": true, "started": true, "target": target}


func cancel_cut() -> void:
	_stop_cut()


func cut_progress() -> float:
	if not _cutting or _cut_target == null:
		return 0.0
	var entry := GearDefs.def("bolt_cutter")
	var total := maxf(0.1, float(entry.get("cut_time", 2.6)))
	return clampf(_cut_elapsed / total, 0.0, 1.0)


func _advance_cut(delta: float) -> void:
	if not is_instance_valid(_cut_target) or not _cut_target.has_method("apply_cut"):
		_stop_cut()
		return
	_cut_elapsed += delta
	# 铁丝网按"节"吃时间：整段剪穿要剪 4 次，每次都是一段独立的时间。
	var done: bool = bool(_cut_target.call("apply_cut", delta))
	if _cut_noise_cd <= 0.0:
		_cut_noise_cd = 0.5
		_emit_cut_noise()
	if done:
		_cut_elapsed = 0.0
		if not bool(_cut_target.call("can_cut")):
			_stop_cut()


## 剪切有声音：让半径内的 AI 知道这边在动，但不直接暴露坐标。
func _emit_cut_noise() -> void:
	var entry := GearDefs.def("bolt_cutter")
	var radius := float(entry.get("noise_radius", 18.0))
	for node in get_tree().get_nodes_in_group("enemies"):
		if not (node is Node3D) or not is_instance_valid(node):
			continue
		if node.global_position.distance_to(player.global_position) > radius:
			continue
		if node.has_method("hear_noise"):
			node.call("hear_noise", player.global_position, 0.6)


func _stop_cut() -> void:
	_cutting = false
	_cut_elapsed = 0.0
	_cut_target = null


# ================================================================ 给界面层

## HUD/背包只读这个字典，不用认识具体道具。
func state() -> Dictionary:
	var data := {
		"holding": current_id,
		"name": GearDefs.display_name(current_id) if current_id != "" else "",
		"shield_up": shield_up,
		"shield_raise": _raise,
		"shield_durability": shield_durability,
		"shield_cracked": shield_cracked(),
		"cutting": _cutting,
		"cut_progress": cut_progress(),
		"measuring": _measuring,
		"measure_progress": measure_progress(),
		"last_measure": _last_measure.duplicate(true),
	}
	return data

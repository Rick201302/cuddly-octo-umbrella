extends Node

## 空投链路探针（headless）：落地冒绿色信号烟、开箱不再补烟、
## 靠近箱子只有按住 F 才减速。
## 用法: godot --headless --path . res://dev/airdrop_probe.tscn

var _fail := 0
var _manager: AirdropManager
var _fake: Player


func _ready() -> void:
	_manager = AirdropManager.new()
	add_child(_manager)
	# 假玩家要进树才能读到真实的 global_position（不在树里 global_position 恒为原点，
	# 靠近判定会假阳性）；只用到距离和 crate_speed_mult，武器/HUD 那些由 _ready 自己搭。
	_fake = Player.new()
	add_child(_fake)
	# 场景里没有地面，玩家会一直往下掉；判距还要看高度差（2.2 米），所以停掉它的
	# 物理/逻辑帧，让它原地站着。
	_fake.set_physics_process(false)
	_fake.set_process(false)
	_fake.global_position = Vector3(1.4, 0, 0)
	_manager.player = _fake
	var crate = AirdropManager.AirdropCrate.new()
	crate.loot = []
	crate.ground_y = 0.0
	crate.manager = _manager
	_manager.add_child(crate)
	crate.global_position = Vector3(0, 0.4, 0)

	var life := float(crate.get_script().get_script_constant_map().get("LAND_SMOKE_LIFE", -1.0))
	_check(is_equal_approx(life, 15.0), "落地烟常量=15 秒", "%.1f" % life)

	var deadline := Time.get_ticks_msec() + 4000
	while Time.get_ticks_msec() < deadline and int(crate.get("_phase")) == 0:
		await get_tree().physics_frame
	_check(int(crate.get("_phase")) == 1, "箱子落地", "phase=%d" % int(crate.get("_phase")))
	await get_tree().process_frame

	var smokes := _smoke_nodes()
	_check(smokes.size() == 1, "落地冒了一团烟", "烟团=%d" % smokes.size())
	var green := false
	if smokes.size() == 1:
		var pm := (smokes[0] as GPUParticles3D).process_material as ParticleProcessMaterial
		green = pm != null and pm.color.g > pm.color.r
	_check(green, "落地烟是绿色信号烟（不是灰色扬尘）", "")

	# 站在范围内但不按 F：不许减速。
	_fake.crate_speed_mult = 1.0
	crate.call("_tick_open", 0.016)
	_check(is_equal_approx(_fake.crate_speed_mult, 1.0), "靠近不按 F 不减速",
		"mult=%.2f" % _fake.crate_speed_mult)

	# 按住 F：减速到 0.15。
	Input.action_press("interact")
	crate.call("_tick_open", 0.016)
	_check(is_equal_approx(_fake.crate_speed_mult, 0.15), "按住 F 减速到 0.15",
		"mult=%.2f" % _fake.crate_speed_mult)

	# 拆满 3 秒。
	for _i in 10:
		if not is_instance_valid(crate) or int(crate.get("_phase")) == 2:
			break
		crate.call("_tick_open", 0.5)
	Input.action_release("interact")
	await get_tree().process_frame

	_check(_smoke_nodes().size() == 1, "开箱后不再补烟", "烟团=%d" % _smoke_nodes().size())
	_finish()


func _smoke_nodes() -> Array:
	var out: Array = []
	for c in _manager.get_children():
		if c is GPUParticles3D:
			out.append(c)
	return out


func _check(ok: bool, name: String, detail: String) -> void:
	if ok:
		print("AIRD_PROBE: %s OK %s" % [name, detail])
	else:
		_fail += 1
		push_error("AIRD_PROBE: %s 失败 %s" % [name, detail])


func _finish() -> void:
	print("AIRD_PROBE: 失败=%d" % _fail)
	get_tree().quit(0 if _fail == 0 else 1)

extends Node3D

## 布娃娃物理防护回归检查：
##   godot --headless --path . res://dev/ragdoll_check.tscn
## 覆盖极端/NaN/Inf 冲量、嵌地生成（自适应抬升），以及模拟物理单步解算爆炸。
## 通过 process_physics_priority 排在 Ragdoll._physics_process 之后逐帧采样，
## 断言每个碎块在保险执行后都速度有限、不超速、不穿地、不超出生成原点保险范围。

const FLOOR_TOP := 0.0
const MONITOR_FRAMES := 90
const EPS := 1e-4
const BOUND_EPS := 0.02
const INJECT_TICK := 20

var _checks := 0
var _failures := 0
var _reported: Dictionary = {}
var _watched: Array[Dictionary] = []
var _stats: Dictionary = {}
var _total_chunks := 0
var _global_max_linear := 0.0
var _global_max_angular := 0.0
var _global_max_up := 0.0
var _global_max_horiz := 0.0
var _global_min_y := INF
var _sampling_enabled := false
var _tick := 0
var _inject_tick := INJECT_TICK
var _injected := false
var _post_inject_checked := false
var _inject_chunks: Array[RigidBody3D] = []


func _ready() -> void:
	process_physics_priority = 100
	_build_world()
	_setup_spawn_scenarios()
	_setup_injection_scenario()
	_sampling_enabled = true
	await _wait_ticks(INJECT_TICK + MONITOR_FRAMES)
	_finish()


func _wait_ticks(count: int) -> void:
	var target := _tick + count
	while _tick < target:
		await get_tree().physics_frame


func _physics_process(_delta: float) -> void:
	if not _sampling_enabled:
		return
	_sample_all()
	if _injected and not _post_inject_checked:
		_post_inject_checked = true
		_check_injection()
	if not _injected and _inject_chunks.size() == 3 and _tick >= _inject_tick:
		_do_inject()
	_tick += 1


func _build_world() -> void:
	var floor_body := StaticBody3D.new()
	floor_body.name = "Floor"
	floor_body.collision_layer = 1
	floor_body.collision_mask = 0
	var floor_shape := CollisionShape3D.new()
	var floor_box := BoxShape3D.new()
	floor_box.size = Vector3(40.0, 1.0, 40.0)
	floor_shape.shape = floor_box
	floor_body.add_child(floor_shape)
	floor_body.position = Vector3(0.0, FLOOR_TOP - 0.5, 0.0)
	add_child(floor_body)


static func _standard_parts() -> Array:
	return [
		{"size": Vector3(0.55, 0.6, 0.32), "pos": Vector3(0.0, 0.55, 0.0)},
		{"size": Vector3(0.24, 0.24, 0.24), "pos": Vector3(0.0, 1.0, 0.0)},
		{"size": Vector3(0.18, 0.7, 0.18), "pos": Vector3(0.35, 0.4, 0.0), "rot": Vector3(0.0, 0.0, 20.0)},
	]


static func _embedded_parts() -> Array:
	# 躯干中心仅离地 0.12m，半高 0.30m：原固定 3cm 抬升后底面仍在 -0.15m，严重嵌地。
	return [
		{"size": Vector3(0.8, 0.6, 0.4), "pos": Vector3(0.0, 0.12, 0.0)},
		{"size": Vector3(0.2, 0.9, 0.2), "pos": Vector3(0.3, 0.22, 0.0), "rot": Vector3(0.0, 0.0, 55.0)},
		{"size": Vector3(0.28, 0.28, 0.28), "pos": Vector3(-0.25, 0.05, 0.0)},
	]


func _make_source(parts: Array, offset: Vector3, name_text: String) -> Node3D:
	var root := Node3D.new()
	root.name = name_text
	root.position = offset
	add_child(root)
	for part in parts:
		var size: Vector3 = part["size"]
		var pos: Vector3 = part["pos"]
		var rot: Vector3 = part.get("rot", Vector3.ZERO)
		var mesh_inst := MeshInstance3D.new()
		var box := BoxMesh.new()
		box.size = size
		mesh_inst.mesh = box
		mesh_inst.position = pos
		mesh_inst.rotation_degrees = rot
		root.add_child(mesh_inst)
	return root


func _ragdoll_chunks(ragdoll: Ragdoll) -> Array[RigidBody3D]:
	var out: Array[RigidBody3D] = []
	for child in ragdoll.get_children():
		if child is RigidBody3D:
			out.append(child as RigidBody3D)
	return out


func _setup_spawn_scenarios() -> void:
	var scenarios: Array[Dictionary] = [
		{"name": "extreme_up", "dir": Vector3(0.0, 1.0, 0.0), "strength": 1.0e9, "parts": _standard_parts(), "no_upward": true},
		{"name": "upward_biased", "dir": Vector3(1.0, 100.0, 0.0), "strength": 5.0e8, "parts": _standard_parts(), "no_upward": true},
		{"name": "nan_dir", "dir": Vector3(NAN, NAN, NAN), "strength": 1.0, "parts": _standard_parts(), "no_upward": true},
		{"name": "inf_dir", "dir": Vector3(INF, -INF, 1.0), "strength": 1.0, "parts": _standard_parts(), "no_upward": true},
		{"name": "nan_strength", "dir": Vector3(1.0, 0.0, 0.0), "strength": NAN, "parts": _standard_parts(), "no_upward": true},
		{"name": "inf_strength", "dir": Vector3(1.0, 0.0, 0.0), "strength": INF, "parts": _standard_parts(), "no_upward": true},
		{"name": "huge_strength", "dir": Vector3(-1.0, 0.0, 0.0), "strength": 1.0e9, "parts": _standard_parts()},
		{"name": "embedded_ground", "dir": Vector3(0.3, 0.9, 0.3), "strength": 3.0, "parts": _embedded_parts(), "embedded": true},
	]
	var index := 0
	for sc in scenarios:
		var name_text: String = sc["name"]
		var offset := Vector3(float(index - 4) * 2.0, 0.0, 0.0)
		var parts: Array = sc["parts"]
		var source := _make_source(parts, offset, "Source_" + name_text)
		var ragdoll: Ragdoll = Ragdoll.spawn(source, sc["dir"], float(sc["strength"]), self)
		_check(ragdoll != null, "%s: Ragdoll.spawn 返回 null" % name_text)
		if ragdoll == null:
			index += 1
			continue
		source.visible = false
		var chunks := _ragdoll_chunks(ragdoll)
		_total_chunks += chunks.size()
		_check(chunks.size() == parts.size(), "%s: 碎块数 %d != 部件数 %d" % [name_text, chunks.size(), parts.size()])
		_stats[name_text] = {"chunks": chunks.size(), "max_linear": 0.0, "max_angular": 0.0, "max_up": 0.0, "max_horiz": 0.0, "min_y": INF, "frozen": 0}
		for body in chunks:
			var origin: Vector3 = body.get_meta(Ragdoll.META_SPAWN_ORIGIN, Vector3.ZERO)
			var xform: Transform3D = body.global_transform
			_check(_xform_finite(xform), "%s/%s: 生成变换非有限" % [name_text, body.name])
			_check(origin.is_finite(), "%s/%s: spawn 原点非有限" % [name_text, body.name])
			_check(body.linear_velocity.is_finite(), "%s/%s: 生成线速度非有限" % [name_text, body.name])
			_check(body.angular_velocity.is_finite(), "%s/%s: 生成角速度非有限" % [name_text, body.name])
			_check(body.linear_velocity.length() <= Ragdoll.MAX_LINEAR_SPEED + EPS, "%s/%s: 生成线速度超限 %.3f" % [name_text, body.name, body.linear_velocity.length()])
			_check(body.angular_velocity.length() <= Ragdoll.MAX_ANGULAR_SPEED + EPS, "%s/%s: 生成角速度超限 %.3f" % [name_text, body.name, body.angular_velocity.length()])
			if bool(sc.get("no_upward", false)):
				_check(body.linear_velocity.length() <= 1e-5, "%s/%s: 异常冲量未被净化，线速度 %.3f" % [name_text, body.name, body.linear_velocity.length()])
			if bool(sc.get("embedded", false)):
				var half_h: float = _chunk_half_height(body)
				var bottom: float = xform.origin.y - half_h
				_check(bottom >= FLOOR_TOP - EPS, "%s/%s: 自适应抬升后仍嵌地，底面 y=%.4f" % [name_text, body.name, bottom])
				var size: Vector3 = _chunk_size(body)
				var src_center_y: float = _find_source_center_y(parts, offset, size)
				var actual_lift: float = origin.y - src_center_y
				var expected_lift: float = maxf(Ragdoll.SPAWN_LIFT, half_h + Ragdoll.SPAWN_CLEARANCE)
				_check(absf(actual_lift - expected_lift) <= 1e-3, "%s/%s: 自适应抬升 %.4f != 预期 %.4f" % [name_text, body.name, actual_lift, expected_lift])
			_watched.append({"body": body, "origin": origin, "tag": name_text + "/" + body.name, "scenario": name_text})
		print("RAGDOLL_CHECK: spawn scenario %s -> %d chunks OK" % [name_text, chunks.size()])
		index += 1


static func _vec_near(a: Vector3, b: Vector3) -> bool:
	return a.distance_to(b) <= 1e-4


static func _find_source_center_y(parts: Array, offset: Vector3, size: Vector3) -> float:
	for part in parts:
		var part_size: Vector3 = part["size"]
		if _vec_near(part_size, size):
			var pos: Vector3 = part["pos"]
			return offset.y + pos.y
	return NAN


static func _chunk_size(body: RigidBody3D) -> Vector3:
	for child in body.get_children():
		if child is CollisionShape3D:
			var cs := child as CollisionShape3D
			if cs.shape is BoxShape3D:
				return (cs.shape as BoxShape3D).size
	return Vector3.ZERO


func _chunk_half_height(body: RigidBody3D) -> float:
	var b: Basis = body.global_transform.basis.orthonormalized()
	var s: Vector3 = _chunk_size(body)
	return 0.5 * (absf(b.x.y) * s.x + absf(b.y.y) * s.y + absf(b.z.y) * s.z)


func _setup_injection_scenario() -> void:
	var source := _make_source(_standard_parts(), Vector3(0.0, 0.0, 8.0), "Source_injection")
	var ragdoll: Ragdoll = Ragdoll.spawn(source, Vector3(0.0, 0.0, 1.0), 0.5, self)
	_check(ragdoll != null, "injection: Ragdoll.spawn 返回 null")
	if ragdoll == null:
		return
	source.visible = false
	var chunks := _ragdoll_chunks(ragdoll)
	_total_chunks += chunks.size()
	_check(chunks.size() == 3, "injection: 预期 3 块，实际 %d" % chunks.size())
	if chunks.size() < 3:
		return
	_inject_chunks = chunks
	_stats["injection"] = {"chunks": chunks.size(), "max_linear": 0.0, "max_angular": 0.0, "max_up": 0.0, "max_horiz": 0.0, "min_y": INF, "frozen": 0}
	for body in chunks:
		var origin: Vector3 = body.get_meta(Ragdoll.META_SPAWN_ORIGIN, Vector3.ZERO)
		_watched.append({"body": body, "origin": origin, "tag": "injection/" + body.name, "scenario": "injection"})


func _do_inject() -> void:
	_injected = true
	var c0: RigidBody3D = _inject_chunks[0]
	var c1: RigidBody3D = _inject_chunks[1]
	var c2: RigidBody3D = _inject_chunks[2]
	# 模拟物理解算爆炸：单步瞬移 + 1e9 速度。
	var origin0: Vector3 = c0.get_meta(Ragdoll.META_SPAWN_ORIGIN, Vector3.ZERO)
	c0.global_position = origin0 + Vector3(100.0, 50.0, 0.0)
	c0.linear_velocity = Vector3(1.0e9, 1.0e9, 1.0e9)
	c0.angular_velocity = Vector3(1.0e6, 1.0e6, 1.0e6)
	# 非有限速度：应被归零/回拉，且保持界内。
	c1.linear_velocity = Vector3(NAN, INF, -INF)
	c1.angular_velocity = Vector3(INF, NAN, NAN)
	# 有限但巨大的速度：下一步位移爆炸，必被位移保险回拉并冻结。
	c2.linear_velocity = Vector3(1.0e6, 0.0, 0.0)
	c2.angular_velocity = Vector3(0.0, 1.0e6, 0.0)


func _check_injection() -> void:
	var c0: RigidBody3D = _inject_chunks[0]
	var c1: RigidBody3D = _inject_chunks[1]
	var c2: RigidBody3D = _inject_chunks[2]
	_check(bool(c0.get_meta(Ragdoll.META_GUARD_FROZEN, false)), "injection: 瞬移碎块未被冻结")
	_check(c0.freeze, "injection: 瞬移碎块 body.freeze 未置位")
	_check(int(c0.get_meta(Ragdoll.META_GUARD_FREEZE_COUNT, 0)) >= 1, "injection: 瞬移碎块冻结计数未递增")
	_check(bool(c2.get_meta(Ragdoll.META_GUARD_FROZEN, false)), "injection: 1e6 速度碎块未被冻结")
	_check(c2.freeze, "injection: 1e6 速度碎块 body.freeze 未置位")
	_check(int(c2.get_meta(Ragdoll.META_GUARD_FREEZE_COUNT, 0)) >= 1, "injection: 1e6 速度碎块冻结计数未递增")
	_check(c1.linear_velocity.is_finite() and c1.angular_velocity.is_finite(), "injection: NaN/Inf 速度未被归零")
	_check(c1.linear_velocity.length() <= Ragdoll.MAX_LINEAR_SPEED + EPS, "injection: NaN/Inf 速度归零后仍超限")
	print("RAGDOLL_CHECK: injection handled: c0.freeze=%s c0.freeze_count=%d c2.freeze=%s c2.freeze_count=%d c1.lin=%s c1.ang=%s c1.freeze=%s" % [str(c0.freeze), int(c0.get_meta(Ragdoll.META_GUARD_FREEZE_COUNT, 0)), str(c2.freeze), int(c2.get_meta(Ragdoll.META_GUARD_FREEZE_COUNT, 0)), str(c1.linear_velocity), str(c1.angular_velocity), str(c1.freeze)])


func _sample_all() -> void:
	for entry in _watched:
		var body: RigidBody3D = entry["body"]
		var origin: Vector3 = entry["origin"]
		var tag: String = entry["tag"]
		var sc: String = entry["scenario"]
		if not is_instance_valid(body):
			_fail_once(tag + ":valid", "%s: 碎块句柄失效" % tag)
			continue
		var xform: Transform3D = body.global_transform
		var lin: Vector3 = body.linear_velocity
		var ang: Vector3 = body.angular_velocity
		var ok := true
		ok = _sample_check(ok, _xform_finite(xform), tag + ":xform", "%s: 变换非有限 pos=%s" % [tag, str(xform.origin)])
		ok = _sample_check(ok, lin.is_finite(), tag + ":lin", "%s: 线速度非有限 %s" % [tag, str(lin)])
		ok = _sample_check(ok, ang.is_finite(), tag + ":ang", "%s: 角速度非有限 %s" % [tag, str(ang)])
		if not ok:
			continue
		var lin_len: float = lin.length()
		var ang_len: float = ang.length()
		_sample_check(true, lin_len <= Ragdoll.MAX_LINEAR_SPEED + EPS, tag + ":linspeed", "%s: 线速度 %.3f 超过上限" % [tag, lin_len])
		_sample_check(true, ang_len <= Ragdoll.MAX_ANGULAR_SPEED + EPS, tag + ":angspeed", "%s: 角速度 %.3f 超过上限" % [tag, ang_len])
		var drift: Vector3 = xform.origin - origin
		var horiz: float = Vector2(drift.x, drift.z).length()
		_sample_check(true, drift.y <= Ragdoll.MAX_UPWARD_DRIFT + BOUND_EPS, tag + ":up", "%s: 向上位移 %.3f 超出 +%.1fm" % [tag, drift.y, Ragdoll.MAX_UPWARD_DRIFT])
		_sample_check(true, horiz <= Ragdoll.MAX_HORIZONTAL_DRIFT + BOUND_EPS, tag + ":horiz", "%s: 水平位移 %.3f 超出 %.1fm" % [tag, horiz, Ragdoll.MAX_HORIZONTAL_DRIFT])
		_sample_check(true, xform.origin.y >= FLOOR_TOP - 0.08, tag + ":floor", "%s: 穿地 y=%.3f" % [tag, xform.origin.y])
		_checks += 1
		if lin_len > _global_max_linear: _global_max_linear = lin_len
		if ang_len > _global_max_angular: _global_max_angular = ang_len
		if drift.y > _global_max_up: _global_max_up = drift.y
		if horiz > _global_max_horiz: _global_max_horiz = horiz
		if xform.origin.y < _global_min_y: _global_min_y = xform.origin.y
		var st: Dictionary = _stats[sc]
		st["max_linear"] = maxf(float(st["max_linear"]), lin_len)
		st["max_angular"] = maxf(float(st["max_angular"]), ang_len)
		st["max_up"] = maxf(float(st["max_up"]), drift.y)
		st["max_horiz"] = maxf(float(st["max_horiz"]), horiz)
		st["min_y"] = minf(float(st["min_y"]), xform.origin.y)
		st["frozen"] = int(st["frozen"]) + (1 if body.freeze else 0)


func _sample_check(prior: bool, cond: bool, key: String, msg: String) -> bool:
	if not cond:
		_fail_once(key, msg)
	return prior and cond


static func _xform_finite(xform: Transform3D) -> bool:
	return xform.origin.is_finite() and xform.basis.x.is_finite() and xform.basis.y.is_finite() and xform.basis.z.is_finite()


func _check(cond: bool, msg: String) -> void:
	_checks += 1
	if not cond:
		_failures += 1
		push_error("RAGDOLL_CHECK FAIL: " + msg)


func _fail_once(key: String, msg: String) -> void:
	_checks += 1
	_failures += 1
	if not _reported.has(key):
		_reported[key] = true
		push_error("RAGDOLL_CHECK FAIL: " + msg)


func _finish() -> void:
	print("RAGDOLL_CHECK: total_chunks=%d ticks=%d checks=%d failures=%d" % [_total_chunks, _tick, _checks, _failures])
	print("RAGDOLL_CHECK: global max_linear=%.3f m/s max_angular=%.3f rad/s max_up=%.3f m max_horiz=%.3f m min_center_y=%.3f m" % [_global_max_linear, _global_max_angular, _global_max_up, _global_max_horiz, _global_min_y])
	for sc in _stats.keys():
		var st: Dictionary = _stats[sc]
		print("RAGDOLL_CHECK: [%s] chunks=%d max_linear=%.3f max_angular=%.3f max_up=%.3f max_horiz=%.3f min_y=%.3f frozen_frames=%d" % [sc, int(st["chunks"]), float(st["max_linear"]), float(st["max_angular"]), float(st["max_up"]), float(st["max_horiz"]), float(st["min_y"]), int(st["frozen"])])
	if _failures > 0:
		print("RAGDOLL_CHECK: FAIL (%d failures)" % _failures)
		get_tree().quit(1)
	else:
		print("RAGDOLL_CHECK: PASS (all assertions passed)")
		get_tree().quit(0)

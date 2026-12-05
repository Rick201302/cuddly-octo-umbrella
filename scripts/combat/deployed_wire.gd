class_name DeployedWire
extends DeployedObject

## 便携铁丝网：挡人不伤人，整段被分成若干节，断线钳一次剪一节，剪过的节不再有碰撞。
## 全剪开就是一条完整通道；双方都能走这个缺口。

var length := 6.0
var segments := 4
var cut_sections := 0

var _segment_shapes: Array = []
var _segment_visuals: Array = []
var _cut_accum := 0.0
var _cut_time := 2.2


## 放置前调用：定长度。超过表格上限的异常长度会被夹住。
func configure_distance(value: float) -> void:
	var entry := GearDefs.def("wire_obstacle")
	length = clampf(value, 1.5, float(entry.get("max_length", 6.0)))
	segments = maxi(1, int(entry.get("segments", 4)))
	_cut_time = float(entry.get("cut_time_per_segment", 2.2))
	extra["length"] = length
	extra["segments"] = segments
	extra["cut_sections"] = 0


func _build_collision() -> void:
	var seg_width := length / float(segments)
	for i in segments:
		var body := CollisionShape3D.new()
		var box := BoxShape3D.new()
		box.size = Vector3(seg_width, 1.15, 0.16)
		body.shape = box
		body.position = Vector3(-length * 0.5 + seg_width * (float(i) + 0.5), 0.6, 0.0)
		add_child(body)
		_segment_shapes.append(body)


func _build_visual() -> Node3D:
	var root := Node3D.new()
	var seg_width := length / float(segments)
	var mat := _mat(Color(0.34, 0.35, 0.34), 0.6)
	var post_mat := _mat(Color(0.5, 0.5, 0.48), 0.4)
	for i in segments:
		var seg := Node3D.new()
		seg.position = Vector3(-length * 0.5 + seg_width * (float(i) + 0.5), 0.6, 0.0)
		# 三根横向铁丝 + 两根立柱，纯几何，不走贴图。
		for h in [0.15, 0.55, 0.95]:
			var wire := MeshInstance3D.new()
			var mesh := BoxMesh.new()
			mesh.size = Vector3(seg_width, 0.02, 0.02)
			wire.mesh = mesh
			wire.material_override = mat
			wire.position.y = float(h)
			seg.add_child(wire)
		for side in [-1.0, 1.0]:
			var post := MeshInstance3D.new()
			var post_mesh := BoxMesh.new()
			post_mesh.size = Vector3(0.06, 1.2, 0.06)
			post.mesh = post_mesh
			post.material_override = post_mat
			post.position = Vector3(float(side) * seg_width * 0.5, 0.0, 0.0)
			seg.add_child(post)
		root.add_child(seg)
		_segment_visuals.append(seg)
	return root


func _mat(color: Color, roughness: float) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = color
	mat.roughness = roughness
	return mat


## 断线钳按住时每帧推进；返回 true 表示这一帧剪完了一节。
func apply_cut(delta: float) -> bool:
	if not can_cut():
		return false
	_cut_accum += delta
	if _cut_accum < _cut_time:
		extra["cut_progress"] = _cut_accum / _cut_time
		return false
	_cut_accum = 0.0
	_cut_segment()
	return true


func _cut_segment() -> void:
	if cut_sections >= segments:
		return
	_apply_cut_visual(cut_sections)
	cut_sections += 1
	extra["cut_sections"] = cut_sections
	extra["cut_progress"] = 0.0
	# 每剪断一节同步一次：其它端按节数还原，比每帧发进度省包。
	_report_net_state()


## 把第 index 节变成"已剪"的样子（关碰撞 + 倒伏视觉）。
## 本地剪和联机回写共用，避免两套代码视觉不一致。
func _apply_cut_visual(index: int) -> void:
	var shape := _segment_shapes[index] as CollisionShape3D
	if shape != null:
		shape.set_deferred("disabled", true)
	var visual := _segment_visuals[index] as Node3D
	if visual != null:
		# 剪开的节留着"倒伏"的样子，让缺口一眼看出来，但不再挡人。
		visual.rotation_degrees = Vector3(0.0, 0.0, 78.0)
		visual.position.y = 0.12


## 联机回写：把剪切进度直接推到第 target 节。不推进计时、不重复上报，
## 否则镜像收到广播后会把同一节再"剪"一次并引发回环。
func _set_cut_sections(target: int) -> void:
	var goal := clampi(target, 0, segments)
	while cut_sections < goal:
		_apply_cut_visual(cut_sections)
		cut_sections += 1
	extra["cut_sections"] = cut_sections


## 联机用的进度：按"已剪节数 / 总节数"算，和广播的结构一致。
func net_cut_progress() -> float:
	return float(cut_sections) / float(maxi(1, segments))


func apply_net_state(new_hp: float, new_armed: bool, cut_progress: float, detonated: bool,
		power := -1.0) -> void:
	super.apply_net_state(new_hp, new_armed, cut_progress, detonated, power)
	if not is_alive():
		return
	var target := int(round(clampf(cut_progress, 0.0, 1.0) * float(segments)))
	_set_cut_sections(target)


func can_cut() -> bool:
	return is_alive() and cut_sections < segments


## 剩余可通行比例：0 表示整段还在，1 表示剪穿。
func open_ratio() -> float:
	return float(cut_sections) / float(maxi(1, segments))

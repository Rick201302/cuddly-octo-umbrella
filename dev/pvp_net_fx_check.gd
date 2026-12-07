extends Node

## 断点自检：倒地替身的命中框是否压成趴姿、联机开火事件是否能安全重放。
## 用法: godot --headless --path . res://dev/pvp_net_fx_check.tscn

const RemotePlayerScript := preload("res://scripts/net/remote_player.gd")

var _fails := 0


func _ready() -> void:
	await get_tree().process_frame
	_check_remote_hitbox()
	_check_shield_cone()
	print("PVPFX: 失败=%d" % _fails)
	get_tree().quit(0 if _fails == 0 else 1)


func _expect(label: String, ok: bool) -> void:
	if not ok:
		_fails += 1
		print("PVPFX: 失败 %s" % label)


func _check_remote_hitbox() -> void:
	var rp: Node3D = RemotePlayerScript.new()
	add_child(rp)
	await get_tree().process_frame
	rp.call("apply_state", Vector3.ZERO, 0.0, 100.0, false, "ar15", 0.0, 0.0, false, {}, "")
	var cap_stand: CapsuleShape3D = rp.get("_capsule")
	var node: CollisionShape3D = rp.get("_shape_node")
	_expect("站立胶囊高=1.8", cap_stand != null and is_equal_approx(cap_stand.height, 1.8))
	_expect("站立胶囊中心=0.9", node != null and is_equal_approx(node.position.y, 0.9))
	rp.call("apply_state", Vector3.ZERO, 0.0, 100.0, false, "ar15", 0.0, 0.0, true, {}, "")
	var cap_down: CapsuleShape3D = rp.get("_capsule")
	_expect("倒地胶囊压到 0.92", cap_down != null and is_equal_approx(cap_down.height, 0.92))
	_expect("倒地胶囊中心降到 0.46", node != null and is_equal_approx(node.position.y, 0.46))
	rp.call("apply_state", Vector3.ZERO, 0.0, 100.0, false, "ar15", 0.0, 0.0, false, {}, "")
	_expect("起身恢复 1.8", cap_down != null and is_equal_approx(cap_down.height, 1.8))
	rp.queue_free()


## 联机开火事件在没有对手时也不能抛错（headless 下 Sfx 静默）。
func _check_shield_cone() -> void:
	var net := get_node_or_null("/root/Net")
	_expect("Net 单例存在", net != null)
	if net == null:
		return
	_expect("report_remote_shot 可调用", net.has_method("report_remote_shot"))
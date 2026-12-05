extends Node

## 部署物多人同步的后端自检（headless，不真的联机）。
## 直接验证四条：无 peer 时空转、同 net_id 幂等建镜像、状态回写、清场。
## 用法：godot --headless --path . res://dev/net_deploy_check.tscn

var _failures := 0


func _ready() -> void:
	_check_offline_noop()
	_check_mirror_idempotent()
	_check_state_apply()
	_check_clear()
	await _check_camera_power()
	await _check_late_join_payload()
	await _check_deny_clears_orphan()
	print("NET_DEPLOY: 失败=%d" % _failures)
	get_tree().quit(1 if _failures > 0 else 0)


## 失败只计数并打印，让一轮跑完能看到全部问题，而不是第一条就停。
func _check(label: String, ok: bool) -> void:
	if not ok:
		_failures += 1
		print("NET_DEPLOY: 失败 %s" % label)


## 1. 没有 peer 时 request 必须安全返回 0，且不建节点、不动计数。
func _check_offline_noop() -> void:
	DeployField.clear_all()
	Net.clear_deploy_mirrors()
	var before := DeployField.objects().size()
	var id := Net.request_deploy_on_host("ap_mine", Vector3(1.0, 0.0, 1.0), 0.0, 0.0)
	_check("无 peer 时返回 0", id == 0)
	_check("无 peer 时不建节点", DeployField.objects().size() == before)
	_check("无 peer 时不建镜像", Net.deploy_mirror_count() == 0)


## 2. 同一 net_id 重复落点只认一个节点，注册表也不能翻倍。
func _check_mirror_idempotent() -> void:
	var pos := Vector3(3.0, 0.0, 3.0)
	var node: Node3D = Net.call("_apply_deploy_mirror", 101, "ap_mine", "player", pos, 0.0, 0.0)
	_check("按 net_id 建出节点", node != null and is_instance_valid(node))
	_check("镜像计数为 1", Net.deploy_mirror_count() == 1)
	_check("节点已登记注册表", DeployField.count_of("ap_mine", "player") == 1)
	var again: Node3D = Net.call("_apply_deploy_mirror", 101, "ap_mine", "player", pos, 0.0, 0.0)
	_check("同 net_id 不建第二个", again == node and Net.deploy_mirror_count() == 1)
	_check("注册表仍只有一个", DeployField.count_of("ap_mine", "player") == 1)


## 3. 状态包要能写回 hp / armed / 剪切节数；地雷收到引爆只播表现。
func _check_state_apply() -> void:
	var wire: Node3D = Net.call("_apply_deploy_mirror", 202, "wire_obstacle", "player",
			Vector3(5.0, 0.0, 5.0), 0.0, 6.0)
	_check("铁丝网镜像建出", wire != null and is_instance_valid(wire))
	Net.call("_recv_deploy_object_state", 202, 120.0, true, 0.5, false)
	_check("hp 写回", is_equal_approx(float(wire.get("hp")), 120.0))
	_check("armed 写回", bool(wire.get("armed")))
	_check("剪切进度写回两节", int(wire.get("cut_sections")) == 2)

	var mine: Node3D = Net.call("_apply_deploy_mirror", 203, "ap_mine", "player",
			Vector3(-4.0, 0.0, 4.0), 0.0, 0.0)
	_check("地雷镜像建出", mine != null and is_instance_valid(mine))
	Net.call("_recv_deploy_object_state", 203, 0.0, true, 0.0, true)
	_check("地雷收到引爆后隐藏", not bool(mine.get("visible")))
	_check("地雷收到引爆后 hp 归零", float(mine.get("hp")) == 0.0)


## 4. 清场必须同时清映射和节点，避免下一局拿旧 net_id 认错对象。
func _check_clear() -> void:
	_check("清场前有镜像", Net.deploy_mirror_count() > 0)
	Net.clear_deploy_mirrors()
	_check("清场后映射为空", Net.deploy_mirror_count() == 0)
	_check("清场后注册表为空", DeployField.objects().is_empty())


## 5. 摄像头电量按主机下发：客户端写回后读数一致，且镜像不再自己走表。
func _check_camera_power() -> void:
	var cam: Node3D = Net.call("_apply_deploy_mirror", 301, "security_camera", "player",
			Vector3(8.0, 0.0, 8.0), 0.0, 0.0)
	_check("摄像头镜像建出", cam != null and is_instance_valid(cam))
	_check("镜像默认不走表", bool(cam.get("visual_only")))
	var before := float(cam.call("power_ratio"))
	cam.call("_physics_process", 5.0)
	_check("镜像自己不走表", is_equal_approx(float(cam.call("power_ratio")), before))
	Net.call("_recv_deploy_object_state", 301, 30.0, true, 0.0, false, 0.42)
	_check("电量按主机写回", is_equal_approx(float(cam.call("power_ratio")), 0.42))
	_check("电量写回后仍在线", bool(cam.call("is_powered")))
	Net.call("_recv_deploy_object_state", 301, 30.0, true, 0.0, false, 0.0)
	_check("电量归零即断线", not bool(cam.call("is_powered")))
	Net.clear_deploy_mirrors()
	await get_tree().process_frame


## 6. 后加入的玩家要能拿到"生成参数 + 当前状态"两份补发数据。
func _check_late_join_payload() -> void:
	var cam: Node3D = Net.call("_apply_deploy_mirror", 401, "security_camera", "player",
			Vector3(9.0, 0.0, 9.0), 1.2, 0.0)
	_check("迟到补建前有镜像", cam != null and is_instance_valid(cam))
	var spawns: Dictionary = Net.get("_deploy_spawns")
	var spawn: Dictionary = spawns.get(401, {})
	_check("生成参数已记录", String(spawn.get("def_id", "")) == "security_camera")
	_check("朝向已记录", absf(float(spawn.get("yaw", 0.0)) - 1.2) < 0.01)
	_check("位置已记录", Vector3(spawn.get("pos", Vector3.ZERO)).distance_to(Vector3(9.0, 0.0, 9.0)) < 0.01)
	Net.clear_deploy_mirrors()
	_check("清场后参数一起清", (Net.get("_deploy_spawns") as Dictionary).is_empty())
	await get_tree().process_frame


## 7. 主机拒绝时，客户端那个 net_id 还是 0 的本地实例要被撤掉，不能留孤儿。
func _check_deny_clears_orphan() -> void:
	var orphan := DeployedMine.new()
	orphan.setup("ap_mine", "player")
	get_tree().current_scene.add_child(orphan)
	orphan.global_position = Vector3(12.0, 0.0, 12.0)
	_check("孤儿节点已登记", DeployField.count_of("ap_mine", "player") >= 1)
	Net.call("_recv_deploy_denied", "ap_mine", Vector3(12.0, 0.0, 12.0))
	await get_tree().process_frame
	_check("被拒后被清掉", not is_instance_valid(orphan) or orphan.is_queued_for_deletion())
	Net.clear_deploy_mirrors()
	DeployField.clear_all()
	await get_tree().process_frame

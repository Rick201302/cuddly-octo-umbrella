class_name DeployController
extends Node

## 部署物的放置端：合法性检查 + 数量/间距/坡度约束 + 生成节点。
## 挂在 Player 下面；界面层只需要调用 select() / can_place() / place()。

const PLACE_RANGE := 3.4
## 允许放置的地面坡度上限（度），超过就"地面太陡"。
const MAX_SLOPE_DEG := 32.0
## 与已有部署物的最小间距，防止叠成一坨挡死整条路。
const MIN_SPACING := 2.4
## 铁丝网相邻两段的最近距离：0.9×段长，允许首尾贴合但不重叠成一坨。
const WIRE_SPACING := 1.1

var player: Player = null
var selected_id := ""
## 建造模式：打开后才显示部署面板、才允许放置；关闭时左键仍是开枪。
var build_mode := false
var _last_error := ""
var _placing := false
var _place_elapsed := 0.0
var _place_total := 0.0


func setup(owner: Player) -> void:
	player = owner
	set_process(true)


func _process(delta: float) -> void:
	if not _placing:
		return
	if not can_place_now():
		_cancel_place()
		return
	_place_elapsed += delta
	if _place_elapsed >= _place_total:
		_finish_place()


## 本局身上还有存量的部署物类型（地雷 1 / 铁丝网 3 / 摄像头 2，按件算）。
## 携带数量由 GameState.sync_carried_gear() 按 GearDefs.max_per_round 写进背包。
func available_ids() -> Array:
	var ids: Array = []
	for item_id in GearDefs.deployable_ids():
		var id := String(item_id)
		if GameState.gear_available(id) and GameState.deployable_left(id) > 0:
			ids.append(id)
	return ids


## Z 键在几种部署物之间轮换；选中的类型放完自动跳到下一个还有存量的。
func cycle_selection() -> String:
	var ids := available_ids()
	if ids.is_empty():
		selected_id = ""
		_last_error = "no_deployable"
		return ""
	var index := ids.find(selected_id)
	selected_id = String(ids[(index + 1) % ids.size()])
	return selected_id


func toggle_build_mode() -> bool:
	if not build_mode:
		var ids := available_ids()
		if ids.is_empty():
			_last_error = "no_deployable"
			return false
		build_mode = true
		if selected_id == "" or GameState.deployable_left(selected_id) <= 0:
			selected_id = String(ids[0])
		return true
	build_mode = false
	_cancel_place()
	return true


func select(item_id: String) -> bool:
	if item_id == "":
		selected_id = ""
		return true
	if not GearDefs.is_deployable(item_id):
		return false
	if GameState.deployable_left(item_id) <= 0:
		return false
	selected_id = item_id
	return true


func clear_selection() -> void:
	selected_id = ""
	_cancel_place()


## 左键按下：开始读条。松手或条件失效就取消，不消耗库存。
func press_place() -> void:
	if not build_mode or selected_id == "":
		return
	if _placing:
		return
	if not can_place_now():
		return
	_placing = true
	_place_elapsed = 0.0
	_place_total = GearDefs.place_time(selected_id)


func release_place() -> void:
	_cancel_place()


func is_placing() -> bool:
	return _placing


func place_progress() -> float:
	if not _placing or _place_total <= 0.0:
		return 0.0
	return clampf(_place_elapsed / _place_total, 0.0, 1.0)


func _cancel_place() -> void:
	_placing = false
	_place_elapsed = 0.0
	_place_total = 0.0


func _finish_place() -> void:
	GameState.career_bump("deployables", 1)
	_cancel_place()
	place()
	# 放好了给一次轻振：读条结束那一下有"落位"的实感。
	GamepadSupport.pulse("deploy")
	# 当前类型放完就切到下一个还有存量的类型，都放完了才退出建造模式。
	if GameState.deployable_left(selected_id) <= 0:
		var left := available_ids()
		selected_id = String(left[0]) if not left.is_empty() else ""
		if selected_id == "":
			build_mode = false


## 只做"现在能不能放"的即时检查（不含读条）。
func can_place_now() -> bool:
	return bool(can_place().get("ok", false))


## 只做检查，不消耗任何东西。界面层的"可放置/不可放置"提示读这个。
func can_place() -> Dictionary:
	if selected_id == "":
		return {"ok": false, "reason": "no_selected"}
	if player == null or not player.is_alive():
		return {"ok": false, "reason": "not_alive"}
	if GameState.deployable_left(selected_id) <= 0:
		return {"ok": false, "reason": "out_of_stock"}
	# 上限已经按"每件携带数量 - 已放置数"卡在 deployable_left 里，
	# 不再额外做全队总件数限制（否则铁丝网 3 件永远放不出第 2 件）。
	var hit := _ray_from_eye()
	if hit.is_empty():
		return {"ok": false, "reason": "no_ground"}
	var point: Vector3 = hit.get("position", Vector3.ZERO)
	var normal: Vector3 = hit.get("normal", Vector3.UP)
	if normal.dot(Vector3.UP) < cos(deg_to_rad(MAX_SLOPE_DEG)):
		return {"ok": false, "reason": "too_steep"}
	# 铁丝网是按段接龙的，允许贴着上一段放（留 1.1 米不重叠就行）；
	# 地雷/摄像头是独立点位，仍按 MIN_SPACING 保持距离。
	var spacing: float = WIRE_SPACING if selected_id == "wire_obstacle" else MIN_SPACING
	if DeployField.has_neighbour(point, spacing):
		return {"ok": false, "reason": "too_close"}
	return {
		"ok": true,
		"point": point,
		"normal": normal,
		"distance": Vector3(player.global_position.x, 0.0, player.global_position.z).distance_to(Vector3(point.x, 0.0, point.z)),
	}


## 真正放置：检查通过才扣库存、生成节点。返回 {ok, reason?, object?}。
func place() -> Dictionary:
	var check := can_place()
	if not bool(check.get("ok", false)):
		_last_error = String(check.get("reason", "blocked"))
		return check
	var point: Vector3 = check["point"]
	var normal: Vector3 = check["normal"]
	var spread := float(check.get("distance", 1.0))
	var obj := _spawn(selected_id, point, normal, spread)
	if obj == null:
		_last_error = "spawn_failed"
		return {"ok": false, "reason": "spawn_failed"}
	GameState.remove_item(selected_id, 1)
	_sync_deploy(obj)
	# 这一件放完了：类型还有存量就留着，清零就切下一个。
	if GameState.deployable_left(selected_id) <= 0:
		var left := available_ids()
		selected_id = String(left[0]) if not left.is_empty() else ""
	_last_error = ""
	return {"ok": true, "object": obj}


## 联机下把刚放下的这一件交给主机：主机登记自己的节点并广播，客户端只上报请求。
## 单机时 Net.online() 为假，request_deploy_on_host 直接返回，不产生任何 RPC。
func _sync_deploy(obj: Node3D) -> void:
	if obj == null or not Net.online():
		return
	var yaw := obj.global_rotation.y
	var length := 0.0
	if obj is DeployedWire:
		length = (obj as DeployedWire).length
	Net.request_deploy_on_host(String(obj.get("def_id")), obj.global_position, yaw, length)


func last_error() -> String:
	return _last_error


func _spawn(item_id: String, point: Vector3, normal: Vector3, spread: float) -> Node3D:
	var tree := get_tree()
	if tree.current_scene == null:
		return null
	var node: Node3D = null
	match item_id:
		"ap_mine":
			var mine := DeployedMine.new()
			mine.setup("ap_mine", "player")
			node = mine
		"wire_obstacle":
			var wire := DeployedWire.new()
			# 铁丝网沿"垂直于视线"的方向铺，跨度不超过表格上限。
			wire.configure_distance(maxf(1.5, spread))
			wire.setup("wire_obstacle", "player")
			node = wire
		"security_camera":
			var cam := DeployedCamera.new()
			cam.setup("security_camera", "player")
			node = cam
		_:
			return null
	# 客户端本地这一份只做即时表现：伤害、引信、剪切都由主机结算。
	# 设 visual_only 必须在 add_child 之前——_ready() 一跑就开始注册和建碰撞。
	if node is DeployedObject:
		(node as DeployedObject).visual_only = Net.online() and not multiplayer.is_server()
	tree.current_scene.add_child(node)
	node.global_position = point + normal * 0.02
	if item_id == "security_camera" or item_id == "wire_obstacle":
		var look := _flat_forward()
		if item_id == "wire_obstacle":
			# 铺网时朝向沿切线，长度方向对齐到垂直于视线。
			look = Vector3(-look.z, 0.0, look.x)
		if look.length_squared() > 0.0001:
			node.global_rotation = Vector3(0.0, atan2(-look.x, -look.z), 0.0)
	return node


func _flat_forward() -> Vector3:
	if player == null:
		return Vector3.FORWARD
	var dir := -player.global_transform.basis.z
	dir.y = 0.0
	return dir.normalized()


func _ray_from_eye() -> Dictionary:
	if player == null:
		return {}
	var origin := player.global_position + Vector3(0.0, 1.55, 0.0)
	var dir := _flat_forward()
	var camera := player.get_viewport().get_camera_3d()
	if camera != null:
		dir = -camera.global_transform.basis.z
	var space := player.get_world_3d().direct_space_state
	# 先按视线打一段（够着远处的墙/坡）；打不到就落到"前方 2.2 米的正下方"，
	# 免得玩家必须低头盯着脚尖才能放东西。
	var query := PhysicsRayQueryParameters3D.create(
		origin, origin + dir * PLACE_RANGE, GearDefs.COLLISION_LAYER)
	query.exclude = [player.get_rid()]
	var hit := space.intersect_ray(query)
	if not hit.is_empty():
		return hit
	var ahead: Vector3 = player.global_position + _flat_forward() * 2.2
	var down := PhysicsRayQueryParameters3D.create(
		ahead + Vector3(0.0, 1.8, 0.0), ahead + Vector3(0.0, -1.2, 0.0),
		GearDefs.COLLISION_LAYER)
	down.exclude = [player.get_rid()]
	return space.intersect_ray(down)

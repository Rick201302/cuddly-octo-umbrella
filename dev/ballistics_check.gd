extends Node3D

## 弹道下坠探针：验证玩家武器走的是真实重力抛物线。
## 判据是解析解 0.5 * g * (d / v)^2 与逐段积分结果的差，以及远墙弹着点确实在准星下方。

const AR15_SPEED := 920.0
const AW50_SPEED := 860.0
const P320_SPEED := 360.0

var _fails := 0
var _wall: StaticBody3D = null


func _check(label: String, ok: bool, detail := "") -> void:
	if ok:
		print("BALL: %s OK %s" % [label, detail])
	else:
		_fails += 1
		print("BALL: %s 失败 %s" % [label, detail])


func _drop(distance: float, speed: float) -> float:
	var t := distance / speed
	return 0.5 * 9.81 * t * t


func _ready() -> void:
	GameState.skip_save_load = true
	var cam := Camera3D.new()
	add_child(cam)
	cam.global_position = Vector3(0, 1.6, 0)
	await get_tree().physics_frame

	var space := get_world_3d().direct_space_state
	var from := cam.global_position
	var dir := Vector3(0, 0, -1)

	var wc := _make_weapon(cam, "ar15")
	_check("5.56 初速 920", is_equal_approx(wc.muzzle_speed(), AR15_SPEED), "%s m/s" % wc.muzzle_speed())

	# 1) 无遮挡 300 米：末端应比水平基准低 0.52 米（允许积分离散误差）。
	var far: Dictionary = wc.call("_trace_bullet", space, from, dir, 300.0)
	var far_drop: float = from.y - float((far["end"] as Vector3).y)
	var far_expect := _drop(300.0, AR15_SPEED)
	_check("300 米下坠 ≈ 解析解", absf(far_drop - far_expect) < 0.12,
			"实测 %.3f / 解析 %.3f 米" % [far_drop, far_expect])
	_check("300 米空放无命中", (far["hit"] as Dictionary).is_empty(),
			"距离 %.1f 米" % float(far["distance"]))

	# 2) 100 米内下坠应该几乎看不出来（近距离交战不吃这个惩罚）。
	var near: Dictionary = wc.call("_trace_bullet", space, from, dir, 100.0)
	var near_drop: float = from.y - float((near["end"] as Vector3).y)
	_check("100 米下坠 < 10 厘米", near_drop < 0.10, "%.3f 米" % near_drop)

	# 3) 立一面 200 米外的墙：弹着点必须落在准星下方约 0.23 米。
	_build_wall(Vector3(0, 0, -200))
	await get_tree().physics_frame
	await get_tree().physics_frame
	var wall: Dictionary = wc.call("_trace_bullet", space, from, dir, 300.0)
	var wall_hit: Dictionary = wall["hit"]
	_check("200 米墙命中", not wall_hit.is_empty(), "z=%.1f" % float((wall_hit.get("position", Vector3.ZERO) as Vector3).z))
	if not wall_hit.is_empty():
		var wall_drop: float = from.y - float((wall_hit["position"] as Vector3).y)
		_check("200 米弹着点低于准星", absf(wall_drop - _drop(200.0, AR15_SPEED)) < 0.10,
				"实测 %.3f / 解析 %.3f 米" % [wall_drop, _drop(200.0, AR15_SPEED)])
	_wall.queue_free()
	_wall = null
	await get_tree().physics_frame
	await get_tree().physics_frame

	# 4) 反器材步枪 700 米：真实弹道要压 3 米多。
	var awc := _make_weapon(cam, "m24")
	_check("12.7mm 初速 860", is_equal_approx(awc.muzzle_speed(), AW50_SPEED), "%s m/s" % awc.muzzle_speed())
	var sniper: Dictionary = awc.call("_trace_bullet", space, from, dir, 700.0)
	var sniper_drop: float = from.y - float((sniper["end"] as Vector3).y)
	_check("700 米下坠 ≈ 解析解", absf(sniper_drop - _drop(700.0, AW50_SPEED)) < 0.4,
			"实测 %.3f / 解析 %.3f 米" % [sniper_drop, _drop(700.0, AW50_SPEED)])

	# 5) 手枪 9mm 60 米：下坠十几厘米，近距离仍有手感。
	var pwc := _make_weapon(cam, "p320")
	_check("9mm 初速 360", is_equal_approx(pwc.muzzle_speed(), P320_SPEED), "%s m/s" % pwc.muzzle_speed())
	var pistol: Dictionary = pwc.call("_trace_bullet", space, from, dir, 60.0)
	var pistol_drop: float = from.y - float((pistol["end"] as Vector3).y)
	_check("60 米手枪下坠 ≈ 解析解", absf(pistol_drop - _drop(60.0, P320_SPEED)) < 0.08,
			"实测 %.3f / 解析 %.3f 米" % [pistol_drop, _drop(60.0, P320_SPEED)])

	print("BALL: 失败=%d" % _fails)
	get_tree().quit(1 if _fails > 0 else 0)


func _build_wall(pos: Vector3) -> void:
	var wall := StaticBody3D.new()
	wall.collision_layer = 1
	wall.collision_mask = 0
	var shape := CollisionShape3D.new()
	var box := BoxShape3D.new()
	box.size = Vector3(400, 40, 1)
	shape.shape = box
	wall.add_child(shape)
	add_child(wall)
	wall.global_position = pos
	_wall = wall


func _make_weapon(cam: Camera3D, weapon_id: String) -> WeaponController:
	GameState.attachments_by_weapon.clear()
	GameState.equipped_attachments.clear()
	var wc := WeaponController.new()
	add_child(wc)
	wc.setup_with(null, cam, [weapon_id])
	return wc

extends Node3D

## 自建楼生成契约：旋转后掩体/依托墙面对齐、世界外包尺寸、楼梯端点。
## 运行: godot --headless --path . res://dev/building_kit_check.tscn
const BuildingKitScript := preload("res://scripts/game/building_kit.gd")
const ORIGIN := Vector3(10.0, 0.0, -4.0)

var _passed := 0
var _failed := 0

func _check(ok: bool, label: String, detail := "") -> void:
	if ok:
		_passed += 1
	else:
		_failed += 1
		print("BUILDING_KIT: FAIL %s %s" % [label, detail])

func _near(a: Vector3, b: Vector3, eps := 0.005) -> bool:
	return a.distance_to(b) <= eps

func _layout(with_stair := true) -> Dictionary:
	# 楼板占局部 X[-2,4]、Z[-2.5,1.5]；柱/内墙都在里面；楼梯向 +X 伸到 -2.6。
	var parts: Array = [
		{"kind": "floor", "x": 1.0, "y": 0.0, "z": -0.5, "w": 6.0, "d": 4.0},
		{"kind": "roof", "x": 1.0, "y": 3.0, "z": -0.5, "w": 6.0, "d": 4.0},
		{"kind": "pillar", "x": 1.0, "y": 0.0, "z": -0.5, "h": 3.0},
		{"kind": "wall", "x": 1.0, "y": 0.0, "z": -0.5, "len": 2.0, "h": 2.0, "rot": 0},
	]
	if with_stair:
		parts.append({"kind": "stair", "x": -1.0, "y": 0.0, "z": -2.0, "w": 1.2, "h": 3.2, "rot": 0})
	return {"parts": parts}

func _ready() -> void:
	var kit = BuildingKitScript.new()
	var holder := Node3D.new()
	add_child(holder)
	var local_size := Vector2(6.5, 4.1)
	var local_center := Vector3(0.75, 0.0, -0.55)
	for rot in [0.0, PI * 0.5, PI, -PI * 0.5, PI * 0.25]:
		var label := "rot=%.3f" % rot
		var meta: Dictionary = kit.build(holder, _layout(), ORIGIN, rot)
		var b: Dictionary = meta.get("building", {})
		var axis_x := Vector3(1, 0, 0).rotated(Vector3.UP, rot)
		var axis_z := Vector3(0, 0, 1).rotated(Vector3.UP, rot)
		var center := ORIGIN + local_center.rotated(Vector3.UP, rot)
		_check(_near(b.get("center", Vector3.ZERO), center), label + " center", str(b.get("center")))
		var expected_faces: Array = [
			center + axis_x * (local_size.x * 0.5), center - axis_x * (local_size.x * 0.5),
			center + axis_z * (local_size.y * 0.5), center - axis_z * (local_size.y * 0.5),
		]
		var covers: Array = meta.get("cover", [])
		var blocks: Array = meta.get("cover_blocks", [])
		_check(covers.size() == 4 and blocks.size() == 4, label + " four face pairs")
		if covers.size() == 4 and blocks.size() == 4:
			for i in 4:
				var face: Vector3 = expected_faces[i]
				var dir: Vector3 = (face - center).normalized()
				_check(_near(blocks[i], face), label + " block %d" % i, str(blocks[i]))
				_check(_near(covers[i], face + dir), label + " cover %d" % i, str(covers[i]))
				var axis_half: float = local_size.x * 0.5 if i < 2 else local_size.y * 0.5
				_check(is_equal_approx(covers[i].distance_to(center), axis_half + 1.0), label + " standoff %d" % i)
		# 独立由四个旋转角点重算世界 AABB，而非重复实现被测公式。
		var wx := 0.0
		var wz := 0.0
		for sx in [-1.0, 1.0]:
			for sz in [-1.0, 1.0]:
				var corner: Vector3 = Vector3(sx * local_size.x * 0.5, 0.0, sz * local_size.y * 0.5).rotated(Vector3.UP, rot)
				wx = maxf(wx, absf(corner.x))
				wz = maxf(wz, absf(corner.z))
		var got_size: Vector2 = b.get("size", Vector2.ZERO)
		_check(is_equal_approx(got_size.x, wx * 2.0) and is_equal_approx(got_size.y, wz * 2.0), label + " world AABB size", str(got_size))
		_check(int(b.get("floors", 0)) == 1 and is_equal_approx(float(b.get("height", 0.0)), 3.2), label + " height/floor")
		_check(is_equal_approx(float(b.get("rot", 0.0)), rot) and String(b.get("kind", "")) == "custom_building", label + " identity")
		var stair_bottom := ORIGIN + Vector3(-1.0, 0.1, -2.0).rotated(Vector3.UP, rot)
		var stair_top := ORIGIN + Vector3(2.0, 0.1, -2.0).rotated(Vector3.UP, rot)
		_check(_near(b.get("stair", Vector3.ZERO), stair_bottom), label + " stair bottom", str(b.get("stair")))
		_check(_near(b.get("stair_top", Vector3.ZERO), stair_top), label + " stair top", str(b.get("stair_top")))
		var node: Node3D = meta.get("node")
		_check(node != null and _near(node.position, ORIGIN) and is_equal_approx(node.rotation.y, rot), label + " pivot")
	# 无楼梯的楼仍返回四个正确朝向的掩体位，楼梯哨兵保持 ZERO。
	var plain: Dictionary = kit.build(holder, _layout(false), ORIGIN, PI * 0.5)
	var pb: Dictionary = plain.get("building", {})
	_check(_near(pb.get("stair", Vector3.ONE), Vector3.ZERO) and _near(pb.get("stair_top", Vector3.ONE), Vector3.ZERO), "no stair sentinel")
	_check(pb.get("size", Vector2.ZERO).is_equal_approx(Vector2(4.0, 6.0)), "plain footprint swapped 90deg", str(pb.get("size")))
	_check(plain.get("cover", []).size() == 4, "plain still has cover")
	print("BUILDING_KIT: 通过=%d 失败=%d" % [_passed, _failed])
	get_tree().quit(0 if _failed == 0 else 1)

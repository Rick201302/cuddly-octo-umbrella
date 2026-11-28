extends Node

## 直升机进出场探针：数它到落点的水平距离随时间怎么变。
## 期望：前 3.5 秒（前摇）没有机体 → 之后从 ~165 米收进到 15 米 → 打完后再次拉远 → 消失。

func _ready() -> void:
	await get_tree().create_timer(0.5).timeout
	var center := Vector3.ZERO
	Support.request_support("heli", center, false)
	var t := 0.0
	var prev := -1.0
	while t < 16.0:
		await get_tree().create_timer(0.5).timeout
		t += 0.5
		var heli = get_tree().current_scene.find_child("SupportHeli", true, false)
		var dist := -1.0
		if heli != null:
			dist = Vector2(heli.global_position.x - center.x,
				heli.global_position.z - center.z).length()
		if dist < 0.0:
			if prev >= 0.0:
				print("HELI t=%.1f 已消失" % t)
		else:
			print("HELI t=%.1f 水平距离=%.0f" % [t, dist])
		prev = dist
	get_tree().quit(0)

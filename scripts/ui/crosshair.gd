extends Control

## 简单的固定准心：四段短线 + 中心点，不做散布扩散，也不画投掷抛物线。


func _draw() -> void:
	var c := size * 0.5
	var col := Color(0.96, 0.98, 0.94, 0.9)
	var edge := Color(0.0, 0.0, 0.0, 0.55)
	var gap := 5.0
	var arm := 10.0
	for dir in [Vector2(1, 0), Vector2(-1, 0), Vector2(0, 1), Vector2(0, -1)]:
		# 先画黑边再画亮线，亮天空和暗室内都能看清。
		draw_line(c + dir * gap, c + dir * (gap + arm), edge, 3.2, true)
		draw_line(c + dir * gap, c + dir * (gap + arm), col, 1.6, true)
	draw_circle(c, 2.6, edge)
	draw_circle(c, 1.6, col)

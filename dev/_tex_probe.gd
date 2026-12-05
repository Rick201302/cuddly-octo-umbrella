extends Node

## 临时探针：打印 hq 贴图的平均 RGB（定模型材质取色用）。
func _ready() -> void:
	for prefix in ["metal", "wood", "fabric", "concrete", "brick", "asphalt", "tile", "sand"]:
		var path := "res://textures/hq/%s_color.jpg" % prefix
		if not ResourceLoader.exists(path):
			print("TEX %-9s 缺失" % prefix)
			continue
		var tex := load(path) as Texture2D
		var img := tex.get_image()
		img.resize(64, 64, Image.INTERPOLATE_BILINEAR)
		var r := 0.0
		var g := 0.0
		var b := 0.0
		var n := 0
		for y in 64:
			for x in 64:
				var c := img.get_pixel(x, y)
				r += c.r
				g += c.g
				b += c.b
				n += 1
		print("TEX %-9s mean=(%.3f, %.3f, %.3f) 亮度=%.3f" % [prefix, r / n, g / n, b / n,
			(r + g + b) / (3.0 * n)])
	get_tree().quit(0)

extends SceneTree

func _init() -> void:
	var img := Image.load_from_file("res://dev/optic_2x.png")
	var w := img.get_width()
	var h := img.get_height()
	# 镜片中心（瞄点）放大 10 倍看刻度细节
	var box := Rect2i(800 - 34, 419 - 14, 68, 56)
	var crop := img.get_region(box)
	crop.resize(crop.get_width() * 10, crop.get_height() * 10, Image.INTERPOLATE_NEAREST)
	crop.save_png("res://dev/_2x_zoom.png")
	print("ZOOM %s -> %dx%d" % [str(box), crop.get_width(), crop.get_height()])
	quit()

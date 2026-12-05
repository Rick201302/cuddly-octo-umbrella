extends SceneTree

func _init() -> void:
	var img := Image.load_from_file("res://dev/optic_8x.png")
	var w := img.get_width()
	var h := img.get_height()
	var box := Rect2i(int(w * 0.44), int(h * 0.18), int(w * 0.12), int(h * 0.56))
	var crop := img.get_region(box)
	crop.resize(crop.get_width() * 3, crop.get_height() * 3, Image.INTERPOLATE_LANCZOS)
	crop.save_png("res://dev/_mil_verify.png")
	print("CROP %s -> %dx%d" % [str(box), crop.get_width(), crop.get_height()])
	quit()

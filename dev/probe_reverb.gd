extends SceneTree

func _init() -> void:
	var props := []
	for p in ClassDB.class_get_property_list("AudioEffectReverb"):
		props.append(String(p["name"]))
	print("REVERB PROPS: ", ", ".join(props))
	quit()

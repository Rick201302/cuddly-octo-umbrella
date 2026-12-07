extends Node

## 校验消音器实录：分类表加载到了几组、每类枪取到的是不是 supp_ 文件、
## 以及 play_shot(suppressed=true) 真的把消音录音交给了播放器。

func _ready() -> void:
	var buckets: Dictionary = Sfx.get("_supp_real")
	var total := 0
	for k in buckets:
		var arr: Array = buckets[k]
		total += arr.size()
		var paths: Array = []
		for s in arr:
			paths.append(String(s.resource_path).get_file())
		print("SUPP bucket %-8s x%d %s" % [k, arr.size(), ", ".join(paths)])
	print("SUPP total clips=%d of=%d" % [total, (Sfx.get("_supp_of") as Dictionary).size()])

	for id in ["ar15", "akm", "m249", "smg", "mp7", "p320", "deagle", "m24", "m4s90"]:
		var s: AudioStream = Sfx.call("_pick_suppressed", id)
		print("SUPP %-7s -> %s" % [id, String(s.resource_path).get_file() if s else "NULL"])

	# 正常枪 vs 消音枪：实际交给播放器的流
	Sfx.play_shot("ar15", -7.0, 1.0, false)
	await get_tree().process_frame
	print("SUPP normal  playing=%s" % _playing_supp_tag())
	Sfx.play_shot("ar15", -7.0, 1.0, true)
	await get_tree().process_frame
	print("SUPP suppressed playing=%s" % _playing_supp_tag())
	get_tree().quit()


func _playing_supp_tag() -> String:
	var out: Array = []
	for p in Sfx.get_children():
		if p is AudioStreamPlayer and p.playing and p.stream != null:
			var f := String(p.stream.resource_path).get_file()
			out.append("%s(%.2f)" % [f, p.pitch_scale])
	return ", ".join(out) if not out.is_empty() else "-"

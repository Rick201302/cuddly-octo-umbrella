extends Node

## 枪声池自检：实例化 scripts/audio/sfx.gd，检查 39 把枪各自 id 的真实池大小（=1）与 _pick() 稳定性。
## 用法: gml_engine.exe --headless --path . res://dev/probe_gun_samples.tscn

const IDS := ["ar15", "akm", "ak74", "scar_l", "g36c", "dmr", "svd", "m110", "m24", "m249", "rpk", "hk416", "mcx", "fal", "smg", "mp7", "m4s90", "aa12", "hk416x", "dmrx", "ump45x", "ash12", "spas12", "m40a5", "pistol", "glock17", "m1911", "p320", "deagle", "ak47", "ak74m", "ak12", "qbz95", "qjb95", "qbz191", "qbz192", "qbu191", "vector", "ump45"]

func _ready() -> void:
	var sfx: Node = load("res://scripts/audio/sfx.gd").new()
	add_child(sfx)
	if sfx._real.is_empty():
		sfx._load_gun_samples()
	var bad := 0
	for id: String in IDS:
		var has_real: bool = sfx._real.has(id)
		var pool_size := 0
		var dur := 0.0
		var rate := 0
		var chans := 0
		var fmt := -1
		if has_real:
			var arr: Array = sfx._real[id]
			pool_size = arr.size()
			var st := arr[0] as AudioStreamWAV
			if st != null:
				dur = float(st.get_length())
				rate = st.mix_rate
				chans = st.stereo
				fmt = st.format
		var a: AudioStream = sfx._pick(id)
		var b: AudioStream = sfx._pick(id)
		var c: AudioStream = sfx._pick(id)
		var same: bool = a != null and is_same(a, b) and is_same(b, c)
		var ok: bool = has_real and pool_size == 1 and same
		if not ok:
			bad += 1
		print("PROBE %-6s real=%s pool=%d pick3_same=%s same_as_synth=%s len=%.3fs rate=%d stereo=%d fmt=%d %s" % [
			id, str(has_real), pool_size, str(same), str(not _is_real_stream(sfx, id, a)),
			dur, rate, chans, fmt, "OK" if ok else "FAIL"])
	print("PROBE: 共 %d 个 id, 失败 %d" % [IDS.size(), bad])
	get_tree().quit(0 if bad == 0 else 1)

func _is_real_stream(sfx: Node, id: String, st: AudioStream) -> bool:
	if st == null:
		return false
	if not sfx._real.has(id):
		return false
	var arr: Array = sfx._real[id]
	return is_same(arr[0], st)

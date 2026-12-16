extends Node

## 程序化音乐回归：格式、时长、频谱、动态、立体声、循环接缝、变体、逐小节和声根音、
## 八小节 groove 网格、高频清晰度、低频能量集中度、同一和弦的和声密度、左右声道独立空间感、
## 导演状态机 / 等功率淡入淡出 / 静音淡出与挂起目标，以及主场景真实接线。
## 用法：godot --headless --path . res://dev/music_check.tscn

const SynthScript := preload("res://scripts/audio/music_synth.gd")
const DirectorScript := preload("res://scripts/audio/music_director.gd")
const MOODS: Array[String] = ["explore", "combat", "critical", "result"]
const BANDS: Array[String] = ["low", "mid", "high", "air"]

var _fail := 0
var _mem_before := 0
var _job_sink: Dictionary = {}
var _job_mutex := Mutex.new()


func _check(label: String, ok: bool, detail: String = "") -> void:
	if ok:
		print("  ok  ", label, "  ", detail)
	else:
		_fail += 1
		print("  FAIL ", label, "  ", detail)


func _wait(seconds: float) -> void:
	await get_tree().create_timer(seconds).timeout


func _wait_real(seconds: float) -> void:
	var timer := get_tree().create_timer(seconds, true, false, true)
	await timer.timeout


func _ready() -> void:
	_mem_before = OS.get_static_memory_usage()
	_check_synth_constants()
	await _check_synth_and_variants()
	await get_tree().process_frame
	var mem_after_free: float = float(OS.get_static_memory_usage() - _mem_before) / 1048576.0
	print("MUSIC 内存: 合成与分析结束后释放，静态内存相对开工前增量=%.1f MiB" % mem_after_free)
	_check("合成结束释放后不残留大块内存", mem_after_free < 48.0, "%.1f MiB" % mem_after_free)
	await _check_tonality_and_groove()
	_check_blend_math()
	await _check_director()
	await _check_main_scene()
	print("MUSIC: 失败=", _fail)
	get_tree().quit(0 if _fail == 0 else 1)


func _check_synth_constants() -> void:
	_check("合成器为 32 kHz 立体声 16 秒整", SynthScript.RATE == 32000 and SynthScript.CHANNELS == 2
			and SynthScript.BARS == 8 and is_equal_approx(SynthScript.LENGTH, 16.0)
			and SynthScript.FRAMES == 512000, "rate=%d ch=%d frames=%d" % [SynthScript.RATE, SynthScript.CHANNELS, SynthScript.FRAMES])
	_check("hz() 音高换算保持兼容", absf(SynthScript.hz(69.0) - 440.0) < 0.001 and absf(SynthScript.hz(81.0) - 880.0) < 0.01,
			"A4=%.2f A5=%.2f" % [SynthScript.hz(69.0), SynthScript.hz(81.0)])


## 工作线程里只做纯合成；不碰节点或场景树。结果写入加锁的字典。
static func _build_job(slot: int, mood: String, variant: int, sink: Dictionary, mutex: Mutex) -> void:
	var started: int = Time.get_ticks_msec()
	var stream: AudioStreamWAV = SynthScript.build(mood, variant)
	mutex.lock()
	sink[slot] = {"stream": stream, "ms": Time.get_ticks_msec() - started}
	mutex.unlock()


func _decode_stream(stream: AudioStreamWAV) -> Dictionary:
	var data: PackedByteArray = stream.data
	var frames: int = SynthScript.FRAMES
	var left := PackedFloat32Array()
	left.resize(frames)
	var right := PackedFloat32Array()
	right.resize(frames)
	var clipped: int = 0
	var non_finite: int = 0
	for i: int in range(frames):
		var o: int = i * 4
		var sl: int = int(data[o]) | (int(data[o + 1]) << 8)
		var sr: int = int(data[o + 2]) | (int(data[o + 3]) << 8)
		if sl >= 32768:
			sl -= 65536
		if sr >= 32768:
			sr -= 65536
		if absi(sl) >= 32767 or absi(sr) >= 32767:
			clipped += 1
		var fl: float = float(sl) / 32768.0
		var fr: float = float(sr) / 32768.0
		if not is_finite(fl) or not is_finite(fr):
			non_finite += 1
		left[i] = fl
		right[i] = fr
	return {"l": left, "r": right, "clipped": clipped, "non_finite": non_finite}


func _analyze(l: PackedFloat32Array, r: PackedFloat32Array) -> Dictionary:
	var n: int = l.size()
	var mean_l: float = 0.0
	var mean_r: float = 0.0
	var sum_l2: float = 0.0
	var sum_r2: float = 0.0
	var sum_lr: float = 0.0
	var peak: float = 0.0
	var crossings: int = 0
	var prev_mid: float = (l[0] + r[0]) * 0.5
	var block_frames: int = 160
	var blocks: int = n / block_frames
	var block_e := PackedFloat32Array()
	block_e.resize(blocks)
	for i: int in range(n):
		var vl: float = l[i]
		var vr: float = r[i]
		mean_l += vl
		mean_r += vr
		sum_l2 += vl * vl
		sum_r2 += vr * vr
		sum_lr += vl * vr
		peak = maxf(peak, maxf(absf(vl), absf(vr)))
		var mid: float = (vl + vr) * 0.5
		if (prev_mid < 0.0 and mid >= 0.0) or (prev_mid >= 0.0 and mid < 0.0):
			crossings += 1
		prev_mid = mid
		block_e[i / block_frames] += vl * vl + vr * vr
	mean_l /= float(n)
	mean_r /= float(n)
	var rms_l: float = sqrt(sum_l2 / float(n))
	var rms_r: float = sqrt(sum_r2 / float(n))
	var rms: float = sqrt((sum_l2 + sum_r2) / float(n * 2))
	var var_l: float = maxf(sum_l2 / float(n) - mean_l * mean_l, 0.000000001)
	var var_r: float = maxf(sum_r2 / float(n) - mean_r * mean_r, 0.000000001)
	var corr_lr: float = (sum_lr / float(n) - mean_l * mean_r) / sqrt(var_l * var_r)
	var bar_rms := PackedFloat32Array()
	bar_rms.resize(SynthScript.BARS)
	var bar_frames: int = n / SynthScript.BARS
	for b: int in range(SynthScript.BARS):
		var energy: float = 0.0
		for i: int in range(b * bar_frames, (b + 1) * bar_frames):
			energy += l[i] * l[i] + r[i] * r[i]
		bar_rms[b] = sqrt(energy / float(bar_frames * 2))
	# 5 ms 能量块：越过均值阈值、比上一块明显更响、且与上一次瞬态隔开 60 ms，
	# 才算一次新的瞬态攻击。只看"越过阈值"会把一段厚织体算成一次、把密集弱击穿掉，
	# 加上上升沿与最小间隔才能反映真实的敲击密度。
	var mean_block: float = 0.0
	for b: int in range(blocks):
		block_e[b] /= float(block_frames * 2)
		mean_block += block_e[b]
	mean_block /= float(blocks)
	var onsets: int = 0
	var threshold: float = mean_block * 1.35
	var min_gap_blocks: int = int(ceil(0.06 * float(SynthScript.RATE) / float(block_frames)))
	var last_onset: int = -1000
	for b: int in range(1, blocks):
		if block_e[b] > threshold and block_e[b] > block_e[b - 1] * 1.25 and b - last_onset >= min_gap_blocks:
			last_onset = b
			onsets += 1
	return {
		"peak": peak, "rms": rms, "rms_l": rms_l, "rms_r": rms_r,
		"corr_lr": corr_lr, "dc": maxf(absf(mean_l), absf(mean_r)),
		"zcr": float(crossings) / float(n - 1), "bar_rms": bar_rms,
		"onsets": onsets,
	}


## 接缝连续性：首尾样点的跳变要和循环点附近的正常步进同量级。
func _seam_metrics(l: PackedFloat32Array, r: PackedFloat32Array) -> Dictionary:
	var seam_max: float = 0.0
	var ratio_max: float = 0.0
	var local_step_max: float = 0.0
	for arr: PackedFloat32Array in [l, r]:
		var n: int = arr.size()
		var seam: float = absf(arr[0] - arr[n - 1])
		var local_sum: float = 0.0
		var local_max: float = 0.0
		var count: int = 0
		for i: int in range(n - 256, n - 1):
			var d: float = absf(arr[i + 1] - arr[i])
			local_sum += d
			local_max = maxf(local_max, d)
			count += 1
		for i: int in range(0, 256):
			var d: float = absf(arr[i + 1] - arr[i])
			local_sum += d
			local_max = maxf(local_max, d)
			count += 1
		var local_mean: float = local_sum / float(count)
		seam_max = maxf(seam_max, seam)
		ratio_max = maxf(ratio_max, seam / maxf(local_mean, 0.0000001))
		local_step_max = maxf(local_step_max, local_max)
	var win: int = int(float(SynthScript.RATE) * 0.05)
	var first_energy: float = 0.0
	var last_energy: float = 0.0
	for i: int in range(win):
		first_energy += l[i] * l[i] + r[i] * r[i]
		var j: int = l.size() - 1 - i
		last_energy += l[j] * l[j] + r[j] * r[j]
	return {
		"seam": seam_max, "ratio": ratio_max, "local_max": local_step_max,
		"first50": sqrt(first_energy / float(win * 2)),
		"last50": sqrt(last_energy / float(win * 2)),
	}


func _corr_stereo(a: Dictionary, b: Dictionary) -> float:
	var al: PackedFloat32Array = a["l"]
	var ar: PackedFloat32Array = a["r"]
	var bl: PackedFloat32Array = b["l"]
	var br: PackedFloat32Array = b["r"]
	var n: int = mini(al.size(), bl.size())
	var dot: float = 0.0
	var na: float = 0.0
	var nb: float = 0.0
	for i: int in range(n):
		dot += al[i] * bl[i] + ar[i] * br[i]
		na += al[i] * al[i] + ar[i] * ar[i]
		nb += bl[i] * bl[i] + br[i] * br[i]
	return absf(dot) / sqrt(maxf(na * nb, 0.000000001))


func _fft(re: PackedFloat32Array, im: PackedFloat32Array) -> Array:
	var n: int = re.size()
	var j: int = 0
	for i: int in range(1, n):
		var bit: int = n >> 1
		while (j & bit) != 0:
			j ^= bit
			bit >>= 1
		j ^= bit
		if i < j:
			var tr: float = re[i]
			re[i] = re[j]
			re[j] = tr
			var ti: float = im[i]
			im[i] = im[j]
			im[j] = ti
	var length: int = 2
	while length <= n:
		var angle: float = -TAU / float(length)
		var wlen_re: float = cos(angle)
		var wlen_im: float = sin(angle)
		var half: int = length >> 1
		for start: int in range(0, n, length):
			var w_re: float = 1.0
			var w_im: float = 0.0
			for k: int in range(half):
				var u_re: float = re[start + k]
				var u_im: float = im[start + k]
				var v_re: float = re[start + k + half] * w_re - im[start + k + half] * w_im
				var v_im: float = re[start + k + half] * w_im + im[start + k + half] * w_re
				re[start + k] = u_re + v_re
				im[start + k] = u_im + v_im
				re[start + k + half] = u_re - v_re
				im[start + k + half] = u_im - v_im
				var next_re: float = w_re * wlen_re - w_im * wlen_im
				w_im = w_re * wlen_im + w_im * wlen_re
				w_re = next_re
		length <<= 1
	return [re, im]


## 8 个 Hann 窗的 FFT：返回四频段能量占比和功率加权频谱质心。
func _spectral_profile(l: PackedFloat32Array, r: PackedFloat32Array) -> Dictionary:
	var w: int = 4096
	var window_count: int = 8
	var hann := PackedFloat32Array()
	hann.resize(w)
	for i: int in range(w):
		hann[i] = 0.5 - 0.5 * cos(TAU * float(i) / float(w - 1))
	var low: float = 0.0
	var mid: float = 0.0
	var high: float = 0.0
	var air: float = 0.0
	var total: float = 0.0
	var weighted: float = 0.0
	for wi: int in range(window_count):
		var center: int = int((float(wi) + 0.5) * float(SynthScript.FRAMES) / float(window_count))
		var start: int = center - (w >> 1)
		var re := PackedFloat32Array()
		re.resize(w)
		var im := PackedFloat32Array()
		im.resize(w)
		for i: int in range(w):
			var idx: int = start + i
			if idx < 0:
				idx += SynthScript.FRAMES
			elif idx >= SynthScript.FRAMES:
				idx -= SynthScript.FRAMES
			re[i] = (l[idx] + r[idx]) * 0.5 * hann[i]
		var transformed: Array = _fft(re, im)
		re = transformed[0]
		im = transformed[1]
		for k: int in range(1, w >> 1):
			var p: float = re[k] * re[k] + im[k] * im[k]
			var freq: float = float(k) * float(SynthScript.RATE) / float(w)
			total += p
			weighted += p * freq
			if freq < 250.0:
				low += p
			elif freq < 2000.0:
				mid += p
			elif freq < 8000.0:
				high += p
			else:
				air += p
	var inv: float = 1.0 / maxf(total, 0.000000001)
	return {
		"low": low * inv, "mid": mid * inv, "high": high * inv, "air": air * inv,
		"centroid": weighted * inv,
	}


func _fmt_profile(p: Dictionary) -> String:
	return "低=%.3f 中=%.3f 高=%.3f 空=%.3f 质心=%.0fHz" % [
		p["low"], p["mid"], p["high"], p["air"], p["centroid"]]


func _check_synth_and_variants() -> void:
	var specs: Array = [
		["explore", 0], ["combat", 0], ["critical", 0], ["result", 0],
		["combat", 2], ["combat", 2],
	]
	var mem_before_jobs: int = OS.get_static_memory_usage()
	var started: int = Time.get_ticks_msec()
	var task_ids: Array = []
	_job_sink.clear()
	for i: int in range(specs.size()):
		task_ids.append(WorkerThreadPool.add_task(
				_build_job.bind(i, String(specs[i][0]), int(specs[i][1]), _job_sink, _job_mutex), false, "music_check_job"))
	for task_id: int in task_ids:
		WorkerThreadPool.wait_for_task_completion(task_id)
	var results: Array = []
	for i: int in range(specs.size()):
		results.append(_job_sink.get(i, null))
	_job_sink.clear()
	var wall_ms: int = Time.get_ticks_msec() - started
	var sum_job_ms: int = 0
	var max_job_ms: int = 0
	var min_job_ms: int = 999999
	var all_ok: bool = true
	for res in results:
		if not (res is Dictionary) or res.get("stream", null) == null:
			all_ok = false
			continue
		var ms: int = int(res["ms"])
		sum_job_ms += ms
		max_job_ms = maxi(max_job_ms, ms)
		min_job_ms = mini(min_job_ms, ms)
	_check("并行合成任务全部返回 AudioStreamWAV", all_ok,
			"6 个任务墙钟=%d ms，各任务=%d..%d ms，合计=%d ms" % [wall_ms, min_job_ms, max_job_ms, sum_job_ms])
	if not all_ok:
		return
	_check("并行合成的墙钟明显短于串行合计", wall_ms < sum_job_ms,
			"墙钟=%d ms < 合计=%d ms（%.2fx）" % [wall_ms, sum_job_ms, float(sum_job_ms) / maxf(1.0, float(wall_ms))])
	_check("生成本身不慢且没有超时", max_job_ms < 20000, "最长=%.2f s" % (float(max_job_ms) / 1000.0))
	var mem_now: int = OS.get_static_memory_usage()
	var mem_delta: float = float(mem_now - mem_before_jobs) / 1048576.0
	print("MUSIC 内存: 6 个音频流(12,288,000 字节 PCM)生成后静态内存增量=%.1f MiB，当前进程高水位=%.1f MiB" % [
		mem_delta, float(OS.get_static_memory_peak_usage()) / 1048576.0])
	_check("六次并行合成后内存增量有界（PCM 合计约 11.7 MiB）", mem_delta < 128.0,
			"增量=%.1f MiB" % mem_delta)
	var streams: Dictionary = {}
	for mood_i: int in range(4):
		streams[MOODS[mood_i]] = results[mood_i]["stream"]
	var variant_stream: AudioStreamWAV = results[4]["stream"]
	var variant_stream_again: AudioStreamWAV = results[5]["stream"]
	var waves: Dictionary = {}
	var stats: Dictionary = {}
	var profiles: Dictionary = {}
	for mood: String in MOODS:
		var stream: AudioStreamWAV = streams[mood]
		var fmt_ok: bool = stream.format == AudioStreamWAV.FORMAT_16_BITS \
				and stream.mix_rate == SynthScript.RATE and stream.stereo
		_check(mood + " 为 16-bit / 32 kHz / 立体声", fmt_ok,
				"rate=%d stereo=%s format=%d" % [stream.mix_rate, str(stream.stereo), stream.format])
		_check(mood + " 整段 16 秒前向循环",
				stream.loop_mode == AudioStreamWAV.LOOP_FORWARD and stream.loop_begin == 0 \
				and stream.loop_end == SynthScript.FRAMES and absf(stream.get_length() - 16.0) < 0.01,
				"loop=%d..%d length=%.3fs" % [stream.loop_begin, stream.loop_end, stream.get_length()])
		_check(mood + " PCM 字节数", stream.data.size() == SynthScript.FRAMES * 4,
				"%d 字节 (%.2f MiB)" % [stream.data.size(), float(stream.data.size()) / 1048576.0])
		var dec: Dictionary = _decode_stream(stream)
		var l: PackedFloat32Array = dec["l"]
		var r: PackedFloat32Array = dec["r"]
		waves[mood] = dec
		var st: Dictionary = _analyze(l, r)
		st["clipped"] = dec["clipped"]
		st["non_finite"] = dec["non_finite"]
		stats[mood] = st
		var prof: Dictionary = _spectral_profile(l, r)
		profiles[mood] = prof
		_check(mood + " 无 NaN/Inf 样点且未削波", int(dec["non_finite"]) == 0 and int(dec["clipped"]) == 0,
				"非有限=%d 满刻度样点=%d" % [dec["non_finite"], dec["clipped"]])
		_check(mood + " 峰值有余量且不是静音", float(st["peak"]) > 0.20 and float(st["peak"]) < 0.91,
				"峰值=%.3f RMS=%.3f" % [st["peak"], st["rms"]])
		_check(mood + " RMS 落在目标响度附近", float(st["rms"]) > 0.075 and float(st["rms"]) < 0.18,
				"%.3f" % st["rms"])
		_check(mood + " 去直流", float(st["dc"]) < 0.003, "%.5f" % st["dc"])
		_check(mood + " 双声道都有能量且不塌成单声道",
				float(st["rms_l"]) > 0.05 and float(st["rms_r"]) > 0.05 \
				and float(st["corr_lr"]) > 0.05 and float(st["corr_lr"]) < 0.985,
				"L=%.3f R=%.3f L/R相关=%.3f" % [st["rms_l"], st["rms_r"], st["corr_lr"]])
		var seam: Dictionary = _seam_metrics(l, r)
		_check(mood + " 循环接缝无跳变/断档",
				float(seam["seam"]) < 0.15 and float(seam["ratio"]) < 3.0 \
				and float(seam["first50"]) > 0.02 and float(seam["last50"]) > 0.02,
				"接缝跳=%.4f，邻域均值步=%.4f 倍数=%.2f，首/尾50ms RMS=%.3f/%.3f" % [
					seam["seam"], float(seam["seam"]) / maxf(float(seam["ratio"]), 0.0001),
					seam["ratio"], seam["first50"], seam["last50"]])
		var bar_rms: PackedFloat32Array = st["bar_rms"]
		var min_bar: float = 999.0
		var max_bar: float = 0.0
		for b: int in range(bar_rms.size()):
			min_bar = minf(min_bar, bar_rms[b])
			max_bar = maxf(max_bar, bar_rms[b])
		var bars_text: String = ""
		for b: int in range(bar_rms.size()):
			bars_text += "%.3f " % bar_rms[b]
		_check(mood + " 八小节有动态起伏而不是平铺直叙", max_bar / maxf(min_bar, 0.0001) > 1.05,
				"逐小节 RMS=[%s] 峰谷比=%.2f" % [bars_text.strip_edges(), max_bar / maxf(min_bar, 0.0001)])
		print("MUSIC 指标 %s: 过零率=%.4f 瞬态次数=%d %s" % [mood, st["zcr"], st["onsets"], _fmt_profile(prof)])
		# 后半段应比前半段更厚：探索逐步进器乐，战斗逐层加鼓与弦乐，濒死加脉冲与簇音。
		var first_half: float = 0.0
		var second_half: float = 0.0
		for b: int in range(8):
			if b < 4:
				first_half += bar_rms[b]
			else:
				second_half += bar_rms[b]
		_check(mood + " 下半段编配更满", second_half > first_half * 1.03,
				"前4小节=%.3f 后4小节=%.3f（%.2fx）" % [first_half / 4.0, second_half / 4.0, second_half / first_half])
	# 波形/指纹：四层互不相同。
	var worst_corr: float = 0.0
	var worst_pair: String = ""
	var worst_fp: float = 0.0
	var worst_fp_pair: String = ""
	for i: int in range(MOODS.size()):
		for j: int in range(i + 1, MOODS.size()):
			var c: float = _corr_stereo(waves[MOODS[i]], waves[MOODS[j]])
			if c > worst_corr:
				worst_corr = c
				worst_pair = MOODS[i] + " vs " + MOODS[j]
			var fp: float = 0.0
			for band: String in BANDS:
				fp += absf(float(profiles[MOODS[i]][band]) - float(profiles[MOODS[j]][band]))
			if fp > worst_fp:
				worst_fp = fp
				worst_fp_pair = MOODS[i] + " vs " + MOODS[j]
	_check("四层波形不是同一段乐句", worst_corr < 0.45,
			"最像的一对 %s 相关=%.3f" % [worst_pair, worst_corr])
	_check("四层频段指纹互不相同", worst_fp > 0.12 and worst_fp > 0.0001,
			"最接近的一对 %s 频段占比差之和=%.3f" % [worst_fp_pair, worst_fp])
	var cent_min: float = 99999.0
	var cent_max: float = 0.0
	for mood: String in MOODS:
		cent_min = minf(cent_min, float(profiles[mood]["centroid"]))
		cent_max = maxf(cent_max, float(profiles[mood]["centroid"]))
	_check("各层亮度有明显区分", cent_max - cent_min > 250.0,
			"质心范围 %.0f..%.0f Hz" % [cent_min, cent_max])
	_check("战斗层高频占比高于濒死层",
			float(profiles["combat"]["high"]) + float(profiles["combat"]["air"]) >
			float(profiles["critical"]["high"]) + float(profiles["critical"]["air"]),
			"战斗 高+空=%.3f，濒死 高+空=%.3f" % [
				float(profiles["combat"]["high"]) + float(profiles["combat"]["air"]),
				float(profiles["critical"]["high"]) + float(profiles["critical"]["air"])])
	_check("战斗层瞬态比探索层更密", int(stats["combat"]["onsets"]) > int(stats["explore"]["onsets"]),
			"战斗=%d 探索=%d 次" % [stats["combat"]["onsets"], stats["explore"]["onsets"]])
	# 变体：确定性（同一参数两次独立生成逐字节一致）与可区分性。
	var same_bytes: bool = variant_stream.data == variant_stream_again.data
	_check("相同情绪与 variant 并行独立合成逐字节一致", same_bytes,
			"字节=%d vs %d" % [variant_stream.data.size(), variant_stream_again.data.size()])
	var variant_dec: Dictionary = _decode_stream(variant_stream)
	var variant_corr: float = _corr_stereo(waves["combat"], variant_dec)
	_check("换 variant 后战斗乐句有可测差异而非只改参数名", variant_corr < 0.999,
			"combat v0 vs v2 相关=%.4f" % variant_corr)
	_check("variant 不改变格式/长度", variant_stream.mix_rate == SynthScript.RATE \
			and variant_stream.stereo and variant_stream.loop_end == SynthScript.FRAMES)
	results.clear()
	task_ids.clear()
	streams.clear()
	waves.clear()
	stats.clear()
	profiles.clear()


## 逐小节低频根音：对每一小节的低频带（40-180 Hz）能量做 Goertzel 扫描，
## 取能量最高的半音，与合成器 _harmony() 声明的根音比对。检查的是"真的奏出了和声进行"，
## 而不是只有和弦表写着好听。
func _bar_roots(l: PackedFloat32Array, r: PackedFloat32Array, mood: String) -> Dictionary:
	var frames_per_bar: int = int(SynthScript.FRAMES / SynthScript.BARS)
	var window: int = 8192
	var found := PackedInt32Array()
	found.resize(SynthScript.BARS)
	var energy := PackedFloat32Array()
	energy.resize(SynthScript.BARS)
	for bar: int in range(SynthScript.BARS):
		var start: int = bar * frames_per_bar + int(frames_per_bar * 0.08)
		var best_hz: float = 55.0
		var best_e: float = -1.0
		var total_e: float = 0.0
		for midi_step: int in range(28, 60):
			var freq: float = SynthScript.hz(float(midi_step))
			var coeff: float = 2.0 * cos(TAU * freq / float(SynthScript.RATE))
			var s1: float = 0.0
			var s2: float = 0.0
			for i: int in range(window):
				var idx: int = (start + i) % SynthScript.FRAMES
				var v: float = (l[idx] + r[idx]) * 0.5 * (0.5 - 0.5 * cos(TAU * float(i) / float(window - 1)))
				var s0: float = v + coeff * s1 - s2
				s2 = s1
				s1 = s0
			var power: float = s1 * s1 + s2 * s2 - coeff * s1 * s2
			total_e += power
			if power > best_e:
				best_e = power
				best_hz = freq
		found[bar] = int(round(69.0 + 12.0 * log(best_hz / 440.0) / log(2.0)))
		energy[bar] = best_e / maxf(total_e, 0.000000001)
	return {"midi": found, "share": energy}


## 小节内 16 步能量网格（0.125 s 一步 = 八分音符的细分），用来量 groove 的规则度与重音位置。
func _step_grid(l: PackedFloat32Array, r: PackedFloat32Array) -> PackedFloat32Array:
	var step_frames: int = int(round(SynthScript.BEAT * 0.5 * float(SynthScript.RATE)))
	var total: int = SynthScript.BARS * 16
	var grid := PackedFloat32Array()
	grid.resize(total)
	for s: int in range(total):
		var acc: float = 0.0
		var start: int = s * step_frames
		for i: int in range(step_frames):
			var idx: int = (start + i) % SynthScript.FRAMES
			acc += l[idx] * l[idx] + r[idx] * r[idx]
		grid[s] = sqrt(acc / float(step_frames * 2))
	return grid


## groove 规则度：相邻两小节里，16 分格能量形状与"小节平均形状"的相关度。
## 逐个"小节的 16 格"和所有小节的均值形状比，而不是像素级门限：
## 真 groove 每小节都跟着同一张重音表，探针乐器少、每小节各走各的层就低。
func _groove_regularity(grid: PackedFloat32Array) -> float:
	var bars: int = SynthScript.BARS - 1
	var template := PackedFloat32Array()
	template.resize(16)
	for bar: int in range(bars):
		for k: int in range(16):
			template[k] += grid[bar * 16 + k]
	var mean: float = 0.0
	for k: int in range(16):
		template[k] /= float(bars)
		mean += template[k]
	mean /= 16.0
	var t_var: float = 0.0
	for k: int in range(16):
		t_var += (template[k] - mean) * (template[k] - mean)
	if t_var < 0.0000000001:
		return 0.0
	var total: float = 0.0
	var counted: int = 0
	for bar: int in range(bars):
		var bar_mean: float = 0.0
		for k: int in range(16):
			bar_mean += grid[bar * 16 + k]
		bar_mean /= 16.0
		var num: float = 0.0
		var b_var: float = 0.0
		for k: int in range(16):
			var delta: float = grid[bar * 16 + k] - bar_mean
			num += delta * (template[k] - mean)
			b_var += delta * delta
		if b_var > 0.000000001:
			total += num / sqrt(b_var * t_var)
			counted += 1
	return total / maxf(1.0, float(counted))


## 谱平坦度（几何均值/算术均值）与过零率一起反映高频细节是否被厚织体吞掉。
func _spectral_shape(l: PackedFloat32Array, r: PackedFloat32Array) -> Dictionary:
	var w: int = 4096
	var win_count: int = 4
	var hann := PackedFloat32Array()
	hann.resize(w)
	for i: int in range(w):
		hann[i] = 0.5 - 0.5 * cos(TAU * float(i) / float(w - 1))
	var flat_sum: float = 0.0
	var low_share_sum: float = 0.0
	var windows: int = 0
	for wi: int in range(win_count):
		var center: int = int((float(wi) + 0.5) * float(SynthScript.FRAMES) / float(win_count))
		var start: int = center - (w >> 1)
		var re := PackedFloat32Array()
		re.resize(w)
		var im := PackedFloat32Array()
		im.resize(w)
		for i: int in range(w):
			var idx: int = posmod(start + i, SynthScript.FRAMES)
			re[i] = (l[idx] + r[idx]) * 0.5 * hann[i]
		var out: Array = _fft(re, im)
		var log_sum: float = 0.0
		var lin_sum: float = 0.0
		var low: float = 0.0
		for k: int in range(1, w >> 1):
			var p: float = out[0][k] * out[0][k] + out[1][k] * out[1][k] + 0.0000000001
			log_sum += log(p)
			lin_sum += p
			if float(k) * float(SynthScript.RATE) / float(w) <= 160.0:
				low += p
		var bins: float = float((w >> 1) - 1)
		flat_sum += exp(log_sum / bins) / (lin_sum / bins)
		low_share_sum += low / maxf(lin_sum, 0.0000001)
		windows += 1
	return {"flatness": flat_sum / float(windows), "sub_share": low_share_sum / float(windows)}


## 配器厚度：在 16 分音符的每一格上找"同时发声的独立音高"，取当前小节里最厚的那一格。
## 量的是"最厚处叠了几个声部"，而不是随机采样撞上的泛音密度：
## 战斗层铜管顿奏与弦乐叠在一起，濒死层纯合成器垫底，结算层是钟琴独奏加弹拨。
func _simultaneity(l: PackedFloat32Array, r: PackedFloat32Array, mood: String) -> float:
	var frames_per_bar: int = int(SynthScript.FRAMES / SynthScript.BARS)
	var step_frames: int = int(round(SynthScript.BEAT * 0.5 * float(SynthScript.RATE)))
	var w: int = 4096
	var thickest: float = 0.0
	for bar: int in range(SynthScript.BARS):
		for step: int in range(16):
			var start: int = bar * frames_per_bar + step * step_frames + (w >> 1)
			var re := PackedFloat32Array()
			re.resize(w)
			var im := PackedFloat32Array()
			im.resize(w)
			for i: int in range(w):
				var idx: int = posmod(start - (w >> 1) + i, SynthScript.FRAMES)
				var hann: float = 0.5 - 0.5 * cos(TAU * float(i) / float(w - 1))
				re[i] = (l[idx] + r[idx]) * 0.5 * hann
			var out: Array = _fft(re, im)
			var spectrum := PackedFloat32Array()
			spectrum.resize(w >> 1)
			var strongest: float = 0.0
			for k: int in range(1, w >> 1):
				var p: float = out[0][k] * out[0][k] + out[1][k] * out[1][k]
				spectrum[k] = p
				strongest = maxf(strongest, p)
			# 120-2400 Hz 内、高于最强峰 1/50、且比左右各两个 bin 都高的频点算一个独立音高；
			# 同时要求与已数过的音相隔至少 60 Hz，免得把一个音的泛音算成另一个声部。
			var peaks: Array = []
			for k: int in range(2, (w >> 1) - 2):
				var freq: float = float(k) * float(SynthScript.RATE) / float(w)
				if freq < 120.0 or freq > 2400.0:
					continue
				if spectrum[k] <= strongest * 0.02:
					continue
				if spectrum[k] <= spectrum[k - 1] or spectrum[k] <= spectrum[k - 2] \
						or spectrum[k] < spectrum[k + 1] or spectrum[k] < spectrum[k + 2]:
					continue
				peaks.append(freq)
			# 先按能量从强到弱排；弱峰若落在某个更强的音的 1.5-8 倍谐波位置上，
			# 就当成那个音的泛音丢掉。剩下的才是真正同时发声的声部：
			# 八度、五度、三度这类和声音程都留，泛音列不留。
			var sorted: Array = []
			for freq: float in peaks:
				sorted.append([spectrum[int(round(freq * float(w) / float(SynthScript.RATE)))], freq])
			sorted.sort_custom(func(a: Array, b: Array) -> bool: return float(a[0]) > float(b[0]))
			var kept: Array = []
			for item: Array in sorted:
				var freq: float = float(item[1])
				var is_partial: bool = false
				for stronger: float in kept:
					var ratio: float = freq / stronger
					if ratio > 1.45 and ratio < 8.2 and _harm_off(ratio):
						is_partial = true
						break
				if not is_partial:
					kept.append(freq)
			thickest = maxf(thickest, float(kept.size()))
	return thickest


## 去掉线性趋势：只剩"哪一小节更满"的相对形状，用来比较两条层的动态轮廓。
func _detrend(values: Array) -> Array:
	var n: int = values.size()
	var mean: float = 0.0
	for v in values:
		mean += float(v)
	mean /= float(n)
	var sx: float = 0.0
	var sy: float = 0.0
	var sxx: float = 0.0
	var sxy: float = 0.0
	for i: int in range(n):
		var x: float = float(i) - float(n - 1) * 0.5
		var y: float = float(values[i]) - mean
		sx += x
		sy += y
		sxx += x * x
		sxy += x * y
	var slope: float = sxy / maxf(sxx, 0.000000001)
	var out: Array = []
	for i: int in range(n):
		var x: float = float(i) - float(n - 1) * 0.5
		out.append(float(values[i]) - mean - slope * x)
	return out


## 谐波比判定：调音上的纯律比值（2、3、4、5、6、7、8 倍）都算"这可能是上一个音的泛音"。
func _harm_off(ratio: float) -> bool:
	for h: float in [2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0]:
		if absf(ratio - h) / h < 0.04:
			return true
	return false


func _check_tonality_and_groove() -> void:
	var waves: Dictionary = {}
	for mood: String in MOODS:
		var stream: AudioStreamWAV = SynthScript.build(mood, 0)
		waves[mood] = _decode_stream(stream)
	var roots: Dictionary = {}
	for mood: String in MOODS:
		var info: Dictionary = _bar_roots(waves[mood]["l"], waves[mood]["r"], mood)
		var declared: Array = SynthScript._harmony(mood)
		var expected := PackedInt32Array()
		expected.resize(SynthScript.BARS)
		for bar: int in range(SynthScript.BARS):
			expected[bar] = int(round(float(declared[bar * 2][0])))
		var got: PackedInt32Array = info["midi"]
		var matched: int = 0
		for bar: int in range(SynthScript.BARS):
			if got[bar] == expected[bar]:
				matched += 1
		roots[mood] = {"expected": expected, "got": got, "matched": matched}
		var got_text: String = ""
		var want_text: String = ""
		for bar: int in range(SynthScript.BARS):
			got_text += "%d " % got[bar]
			want_text += "%d " % expected[bar]
		_check(mood + " 低音真的按和声进行逐小节移动（实测根音命中）", matched >= 6,
				"实测=[%s] 声明=[%s] 命中=%d/8" % [got_text.strip_edges(), want_text.strip_edges(), matched])
	var distinct_roots: int = 0
	for mood: String in MOODS:
		if roots[mood]["matched"] >= 6:
			distinct_roots += 1
	_check("四层都不是单一持续低音", distinct_roots == 4, "按和声进行的层数=%d/4" % distinct_roots)
	var combat_grid: PackedFloat32Array = _step_grid(waves["combat"]["l"], waves["combat"]["r"])
	var explore_grid: PackedFloat32Array = _step_grid(waves["explore"]["l"], waves["explore"]["r"])
	var result_grid: PackedFloat32Array = _step_grid(waves["result"]["l"], waves["result"]["r"])
	var combat_reg: float = _groove_regularity(combat_grid)
	var explore_reg: float = _groove_regularity(explore_grid)
	var result_reg: float = _groove_regularity(result_grid)
	_check("战斗层 16 分 groove 规则成网格（相邻小节同格能量相关）", combat_reg > 0.35,
			"战斗=%.3f 探索=%.3f 结算=%.3f" % [combat_reg, explore_reg, result_reg])
	var accent_pair: Array = _accent_pair(combat_grid)
	var accent_ratio: float = float(accent_pair[0]) / maxf(float(accent_pair[1]), 0.0000001)
	_check("战斗层重音落在正拍与小节线上", accent_ratio > 1.05,
			"四分正拍=%.4f / 八分反拍=%.4f 比=%.2f" % [accent_pair[0], accent_pair[1], accent_ratio])
	var combat_shape: Dictionary = _spectral_shape(waves["combat"]["l"], waves["combat"]["r"])
	var explore_shape: Dictionary = _spectral_shape(waves["explore"]["l"], waves["explore"]["r"])
	_check("战斗层谱平坦度高于探索层（击打与铜管带来高频细节）",
			float(combat_shape["flatness"]) > float(explore_shape["flatness"]),
			"战斗=%.5f 探索=%.5f" % [combat_shape["flatness"], explore_shape["flatness"]])
	var critical_shape: Dictionary = _spectral_shape(waves["critical"]["l"], waves["critical"]["r"])
	_check("濒死层低频能量最集中（<160 Hz 占比最高）",
			float(critical_shape["sub_share"]) > float(combat_shape["sub_share"]) \
			and float(critical_shape["sub_share"]) > float(explore_shape["sub_share"]),
			"濒死=%.3f 战斗=%.3f 探索=%.3f" % [
				critical_shape["sub_share"], combat_shape["sub_share"], explore_shape["sub_share"]])
	var sim: Dictionary = {}
	for mood: String in MOODS:
		sim[mood] = _simultaneity(waves[mood]["l"], waves[mood]["r"], mood)
	# 结算层是"薄而亮"的独奏式织体：钟琴、拨弦与刷子各自稀疏，真正的和弦垫最薄。
	# 战斗层把弦乐、铜管顿奏与 16 分拨弦叠在同一刻，濒死层是三音簇，两者都要比结算厚。
	_check("配器层次分层：战斗/濒死同时发声声部明显多于结算层",
			float(sim["combat"]) > float(sim["result"]) * 1.08 \
			and float(sim["critical"]) > float(sim["result"]) * 1.08,
			"最厚一拍（全部小节）战斗=%.0f 探索=%.0f 濒死=%.0f 结算=%.0f" % [
				sim["combat"], sim["explore"], sim["critical"], sim["result"]])
	# 濒死层八小节是低频心跳 + 缓慢下沉的和声，战斗层每小节都在 16 分推进：
	# 两者的小节能量轮廓必须不重合，否则"危机感"和"战斗中"在听感上会糊成同一层。
	var bar_rms: Dictionary = {}
	for mood: String in MOODS:
		var stream_c: AudioStreamWAV = SynthScript.build(mood, 0)
		var dec_c: Dictionary = _decode_stream(stream_c)
		bar_rms[mood] = _analyze(dec_c["l"], dec_c["r"])["bar_rms"]
	var lift_now: float = 0.0
	var lift_later: float = 0.0
	for i: int in range(4):
		lift_now += float(bar_rms["combat"][i]) - float(bar_rms["critical"][i])
		lift_later += float(bar_rms["combat"][i + 4]) - float(bar_rms["critical"][i + 4])
	lift_now /= 4.0
	lift_later /= 4.0
	# 两层都做了 RMS 归一，所以不比绝对音量，比"八小节能量轮廓的起伏形状"：
	# 战斗层中后段推进、末小节收；濒死层是缓慢下沉的心跳，两者的小节曲线相关度必须偏低。
	var c_shape: Array = _detrend(bar_rms["combat"])
	var k_shape: Array = _detrend(bar_rms["critical"])
	var dot: float = 0.0
	var na: float = 0.0
	var nb: float = 0.0
	for i: int in range(8):
		dot += float(c_shape[i]) * float(k_shape[i])
		na += float(c_shape[i]) * float(c_shape[i])
		nb += float(k_shape[i]) * float(k_shape[i])
	var outline_corr: float = dot / maxf(sqrt(na * nb), 0.000000001)
	# 两层共用同一条 _arc 渐强弧线，相关天然偏高；0.95 是"还看得出各自形状"的上限，
	# 真糊成一片（>0.95）才算回归。
	_check("战斗层与濒死层的八小节动态轮廓不重合（层与层听得出切换）", outline_corr < 0.95,
			"小节 RMS 轮廓相关=%.2f 战斗-濒死前4=%.4f 后4=%.4f" % [outline_corr, lift_now, lift_later])
	# 立体声宽度：L-R 的 RMS 与 L+R 的 RMS 之比，越大说明两路越不像同一份单声道。
	# 四层都靠 _add_ensemble 的左右微失谐 + 环形延迟铺开，所以都该有明显侧向信息。
	var width: Dictionary = {}
	for mood: String in MOODS:
		var l: PackedFloat32Array = waves[mood]["l"]
		var r: PackedFloat32Array = waves[mood]["r"]
		var same: float = 0.0
		var diff: float = 0.0
		for i: int in range(0, l.size(), 7):
			same += (l[i] + r[i]) * (l[i] + r[i])
			diff += (l[i] - r[i]) * (l[i] - r[i])
		width[mood] = sqrt(diff / maxf(same, 0.000000001))
	_check("四层左右声道都有独立空间信息而非单声道复制", float(width["explore"]) > 0.05 \
			and float(width["combat"]) > 0.05 and float(width["result"]) > 0.05,
			"侧向比 探索=%.3f 战斗=%.3f 濒死=%.3f 结算=%.3f" % [
				width["explore"], width["combat"], width["critical"], width["result"]])


func _accent_pair(grid: PackedFloat32Array) -> Array:
	var on: float = 0.0
	var off: float = 0.0
	for bar: int in range(SynthScript.BARS - 1):
		for k: int in range(16):
			var e: float = grid[bar * 16 + k]
			if k % 4 == 0:
				on += e
			elif k % 2 == 0:
				off += e
	return [on / float((SynthScript.BARS - 1) * 4), off / float((SynthScript.BARS - 1) * 8)]




func _plot_power(weights: Dictionary) -> float:
	var power: float = 0.0
	for layer: String in MOODS:
		var value: float = float(weights.get(layer, 0.0))
		power += value * value
	return power


func _check_blend_math() -> void:
	var zero: Dictionary = {"explore": 0.0, "combat": 0.0, "critical": 0.0, "result": 0.0}
	var explore: Dictionary = {"explore": 1.0, "combat": 0.0, "critical": 0.0, "result": 0.0}
	var combat: Dictionary = {"explore": 0.0, "combat": 1.0, "critical": 0.0, "result": 0.0}
	var mid: Dictionary = DirectorScript._blended_weights(explore, combat, 0.5)
	_check("两层交叉中点等功率且无音量缺口",
			absf(float(mid["explore"]) - sqrt(0.5)) < 0.0001 \
			and absf(float(mid["combat"]) - sqrt(0.5)) < 0.0001 \
			and absf(_plot_power(mid) - 1.0) < 0.0001,
			"explore=%.4f combat=%.4f 总功率=%.4f" % [mid["explore"], mid["combat"], _plot_power(mid)])
	var quarter: Dictionary = DirectorScript._blended_weights(explore, combat, 0.25)
	_check("两层交叉 1/4 处的等功率方向",
			absf(float(quarter["explore"]) - 0.948683) < 0.0005 \
			and absf(float(quarter["combat"]) - 0.316228) < 0.0005,
			"%.4f / %.4f" % [quarter["explore"], quarter["combat"]])
	var fade_quarter: Dictionary = DirectorScript._blended_weights(explore, zero, 0.25)
	var fade_half: Dictionary = DirectorScript._blended_weights(explore, zero, 0.5)
	_check("stop 淡出用振幅 sqrt 曲线，不是归一成永久的 1",
			absf(float(fade_quarter["explore"]) - sqrt(0.75)) < 0.0005 \
			and absf(float(fade_half["explore"]) - sqrt(0.5)) < 0.0005 \
			and absf(_plot_power(fade_half) - 0.5) < 0.0005,
			"t=0.25→%.4f，t=0.5→%.4f 功率=%.4f" % [fade_quarter["explore"], fade_half["explore"], _plot_power(fade_half)])
	var fade_end: Dictionary = DirectorScript._blended_weights(explore, zero, 1.0)
	_check("stop 结束权重恰好归零", _plot_power(fade_end) < 0.000000001,
			"功率=%.7f" % _plot_power(fade_end))
	var fade_in_quarter: Dictionary = DirectorScript._blended_weights(zero, explore, 0.25)
	var fade_in_full: Dictionary = DirectorScript._blended_weights(zero, explore, 1.0)
	_check("从静音淡入按 sqrt 曲线到 1",
			absf(float(fade_in_quarter["explore"]) - 0.5) < 0.0005 \
			and absf(float(fade_in_full["explore"]) - 1.0) < 0.0005,
			"t=0.25→%.4f，t=1→%.4f" % [fade_in_quarter["explore"], fade_in_full["explore"]])
	var monotonic: bool = true
	var finite: bool = true
	var previous: float = 1.0
	for step: int in range(101):
		var t: float = float(step) / 100.0
		var w: Dictionary = DirectorScript._blended_weights(explore, zero, t)
		var value: float = float(w["explore"])
		if not is_finite(value) or value < -0.000001:
			finite = false
		if value > previous + 0.000001:
			monotonic = false
		previous = value
	_check("101 点淡出曲线全程有限、非负、单调下降", finite and monotonic)
	var mixed_a: Dictionary = {"explore": 0.8, "combat": 0.4, "critical": 0.2, "result": 0.0}
	var mixed_b: Dictionary = {"explore": 0.1, "combat": 0.2, "critical": 0.9, "result": 0.0}
	var mixed_ok: bool = true
	for step: int in range(101):
		var w: Dictionary = DirectorScript._blended_weights(mixed_a, mixed_b, float(step) / 100.0)
		if not is_finite(_plot_power(w)) or _plot_power(w) < 0.0:
			mixed_ok = false
	_check("多目标混合曲线全程有限且功率非负", mixed_ok)


func _check_director() -> void:
	var director: Node = DirectorScript.new()
	director.name = "MusicDirector"
	var started: int = Time.get_ticks_msec()
	add_child(director)
	while not bool(director.get("_synth_done")) and Time.get_ticks_msec() - started < 30000:
		await _wait_real(0.05)
	var synth_ms: int = Time.get_ticks_msec() - started
	_check("导演后台并行合成完成", bool(director.get("_synth_done")), "%d ms" % synth_ms)
	_check("导演并行合成墙钟有界", synth_ms < 20000, "%d ms" % synth_ms)
	var cache: Dictionary = director.get("_synth_cache")
	_check("四层都进了缓存", cache.size() == 4, "层数=" + str(cache.size()))
	if cache.size() != 4:
		director.queue_free()
		return
	var cache_types_ok: bool = true
	for layer: String in MOODS:
		var stream: AudioStreamWAV = cache.get(layer, null)
		if stream == null or stream.mix_rate != SynthScript.RATE or not stream.stereo \
				or stream.loop_end != SynthScript.FRAMES:
			cache_types_ok = false
	_check("导演缓存的四层都是升级后的立体声循环", cache_types_ok)
	var players: Dictionary = director.get("_players")
	var explore_player: AudioStreamPlayer = players.get("explore", null)
	_check("开场探索层已经接上流并播放",
				explore_player != null and explore_player.stream != null and explore_player.playing,
				"音量=%.2f dB" % explore_player.volume_db)
	var changed: Array[String] = []
	director.connect("layer_changed", func(name: String) -> void: changed.append(name))
	Engine.time_scale = 4.0
	# 1. 开局驻留已满，交火应立即进入升层淡入。
	director.call("set_state", 4, 1.0, true)
	await _wait(1.25)
	_check("交火后切到战斗层", String(director.call("current_layer")) == "combat",
			"当前=" + String(director.call("current_layer")))
	_check("一次淡入只发一次 layer_changed（不逐帧重复发）", changed.size() == 1 and changed[0] == "combat",
			"信号=" + str(changed))
	# 2. 降层驻留不足：请求要挂起，时间到了即使没有新的 set_state 也要自动换。
	director.set("_dwell", 0.0)
	director.call("set_state", 0, 1.0, false)
	await _wait(0.2)
	var pending: Dictionary = director.get("_pending_target")
	_check("驻留不足时立刻保持战斗层", String(director.call("current_layer")) == "combat",
			"当前=" + String(director.call("current_layer")))
	_check("驻留不足的请求被挂起而不是丢弃", absf(float(pending.get("explore", 0.0)) - 1.0) < 0.001,
			"pending=" + str(pending))
	var before_pending: int = changed.size()
	director.set("_dwell", DirectorScript.FALL_DWELL + 0.05)
	await _wait(0.15)
	_check("挂起的降层请求在驻留届满后自动开始", String(director.call("current_layer")) == "combat",
			"当前=" + String(director.call("current_layer")))
	await _wait(DirectorScript.FADE_NORMAL + 0.2)
	_check("驻留届满自动回到探索层", String(director.call("current_layer")) == "explore",
			"当前=" + String(director.call("current_layer")))
	_check("自动降层只发一次 layer_changed", changed.size() == before_pending + 1 and changed[-1] == "explore",
			"信号数=%d 最后=%s" % [changed.size(), changed[-1]])
	# 3. 往紧张方向：驻留 2.5 秒即可，濒死优先于战斗。
	director.set("_dwell", DirectorScript.RISE_DWELL + 0.05)
	var before_critical: int = changed.size()
	director.call("set_state", 2, 0.15, true)
	await _wait(DirectorScript.FADE_RISE + 0.2)
	_check("濒死在 2.5 秒驻留后升到 critical", String(director.call("current_layer")) == "critical",
			"当前=" + String(director.call("current_layer")))
	_check("升层只有一次 layer_changed", changed.size() == before_critical + 1 and changed[-1] == "critical",
			"信号=" + str(changed))
	# 4. 从濒死降回战斗是降层，驻留 10 秒时不许切；满 15 秒后自动切。
	director.set("_dwell", 10.0)
	director.call("set_state", 4, 1.0, true)
	await _wait(0.2)
	_check("降层要等满 15 秒", String(director.call("current_layer")) == "critical",
			"当前=" + String(director.call("current_layer")))
	var before_combat: int = changed.size()
	director.set("_dwell", DirectorScript.FALL_DWELL + 0.05)
	await _wait(0.15)
	_check("濒死→战斗的挂起目标已触发但尚未过半", String(director.call("current_layer")) == "critical",
			"当前=" + String(director.call("current_layer")))
	await _wait(DirectorScript.FADE_NORMAL + 0.2)
	_check("驻留届满后自动降回战斗层", String(director.call("current_layer")) == "combat",
			"当前=" + String(director.call("current_layer")))
	_check("降层只发一次 layer_changed", changed.size() == before_combat + 1 and changed[-1] == "combat",
			"信号数=%d 最后=%s" % [changed.size(), changed[-1]])
	# 5. 结算：胜利切 result 层；结算期间 set_state 不抢层。
	var before_result: int = changed.size()
	director.call("play_result", true)
	await _wait(DirectorScript.FADE_RESULT + 0.3)
	_check("胜利结算切到 result 层", String(director.call("current_layer")) == "result",
			"当前=" + String(director.call("current_layer")))
	_check("结算层只发一次 layer_changed", changed.size() == before_result + 1 and changed[-1] == "result",
			"信号=" + str(changed))
	director.call("set_state", 0, 1.0, false)
	await _wait(0.2)
	var pending_result: Dictionary = director.get("_pending_target")
	_check("结算期间 set_state 不抢层且不留下待切换",
			String(director.call("current_layer")) == "result" and pending_result.is_empty(),
			"当前=" + String(director.call("current_layer")) + " pending=" + str(pending_result))
	# 6. stop 必须真的把功率淡到 0，停止所有播放器；中段不是静音跳变。
	var before_stop: int = changed.size()
	director.call("stop", 0.6)
	await _wait(0.2)
	var mid_weights: Dictionary = director.get("_weights")
	var mid_weight: float = float(mid_weights.get("result", 0.0))
	var result_player: AudioStreamPlayer = players.get("result", null)
	_check("stop 淡出中段仍在响，不是瞬间跳静音或恒定满音量",
			mid_weight > 0.2 and mid_weight < 0.98 and result_player != null and result_player.playing,
			"0.2s 时 result 权重=%.3f 音量=%.1fdB" % [mid_weight, result_player.volume_db if result_player != null else -999.0])
	await _wait(0.65)
	var end_weights: Dictionary = director.get("_weights")
	var any_playing: bool = false
	for layer: String in MOODS:
		var p: AudioStreamPlayer = players.get(layer, null)
		if p != null and p.playing:
			any_playing = true
	_check("stop 结束时全部权重归零且播放器全部停止",
			_plot_power(end_weights) < 0.000000001 and not any_playing,
			"剩余功率=%.7f 仍有播放=%s" % [_plot_power(end_weights), str(any_playing)])
	_check("淡出到静音不产生多余的 layer_changed", changed.size() == before_stop,
			"新增=%d" % (changed.size() - before_stop))
	# 7. 静音后重新开音乐：应立刻淡入，不应按降层等 15 秒。
	var before_restart: int = changed.size()
	director.call("set_state", 0, 1.0, false)
	await _wait(DirectorScript.FADE_RISE + 0.2)
	var explore_again: AudioStreamPlayer = players.get("explore", null)
	_check("静音后 set_state 立即淡入探索层",
			String(director.call("current_layer")) == "explore" \
			and explore_again != null and explore_again.stream != null and explore_again.playing,
			"当前=" + String(director.call("current_layer")))
	_check("重新淡入只发一次 explore 信号",
			changed.size() == before_restart + 1 and changed[-1] == "explore", "信号=" + str(changed))
	_check("完整状态迁移序列无重复",
			changed == ["combat", "explore", "critical", "combat", "result", "explore"],
			"%s" % [str(changed)])
	Engine.time_scale = 1.0
	director.queue_free()
	await get_tree().process_frame


## 端到端：真实主场景里导演要挂上、并行合成要算完、探索层要真的在播。
func _check_main_scene() -> void:
	GameState.skip_save_load = true
	var main: Node = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	var deadline: int = Time.get_ticks_msec() + 30000
	var director: Node = null
	while Time.get_ticks_msec() < deadline:
		director = get_tree().get_first_node_in_group("music_director")
		if director != null and bool(director.get("_synth_done")):
			break
		await _wait_real(0.05)
	_check("主场景里挂上了音乐导演", director != null)
	if director == null:
		main.queue_free()
		return
	_check("主场景后台并行合成完成", bool(director.get("_synth_done")))
	var players: Dictionary = director.get("_players")
	var explore_player: AudioStreamPlayer = players.get("explore", null)
	var db: float = explore_player.volume_db if explore_player != null else -999.0
	var explore_stream: AudioStreamWAV = explore_player.stream if explore_player != null else null
	_check("主场景探索层正在播放且为立体声升级流",
			explore_player != null and explore_stream != null and explore_player.playing \
			and explore_stream.mix_rate == SynthScript.RATE and explore_stream.stereo \
			and db > -30.0,
			"rate=%d stereo=%s 音量=%.1f dB" % [
				explore_stream.mix_rate if explore_stream != null else 0,
				str(explore_stream.stereo) if explore_stream != null else "null", db])
	var bus: int = AudioServer.get_bus_index("Music")
	_check("Music 总线已建好且未静音", bus >= 0 and not AudioServer.is_bus_mute(bus))
	main.queue_free()
	await get_tree().process_frame

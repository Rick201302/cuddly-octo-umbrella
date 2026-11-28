extends Node

## C-130 涡桨循环音的生成自检。用法: godot --headless --path . res://dev/audio_check.tscn


func _ready() -> void:
	var stream: AudioStream = Sfx.c130_loop()
	print("AUDIO: 类型=%s 时长=%.3f 秒" % [stream.get_class(), stream.get_length()])
	if stream is AudioStreamWAV:
		var wav: AudioStreamWAV = stream
		print("AUDIO: 字节=%d 格式=%d 循环模式=%d 循环起=%d 循环止=%d 采样率=%d" % [
			wav.data.size(), wav.format, wav.loop_mode,
			wav.loop_begin, wav.loop_end, wav.mix_rate])
		var frames := wav.data.size() / 2
		print("AUDIO: 帧数=%d 循环止是否等于帧数=%s" % [frames, wav.loop_end == frames])
	get_tree().quit(0)

extends Node
## 商店账本 + 音乐音量/大厅音乐的自检。跑法：
## godot --headless --path . res://dev/shop_audio_check.tscn
## 通过标准：末行 SHOPAUDIO: 失败=0

const ShopLedgerScript := preload("res://scripts/game/shop_ledger.gd")
const MusicSynthScript := preload("res://scripts/audio/music_synth.gd")
const LobbyMusicScript := preload("res://scripts/ui/lobby_music.gd")

var fails := 0


func _ready() -> void:
	_check_ledger()
	_check_music_volume()
	_check_lobby_music()
	await get_tree().process_frame
	await get_tree().process_frame
	print("SHOPAUDIO: 失败=%d" % fails)
	get_tree().quit()


func _ok(cond: bool, what: String) -> void:
	if not cond:
		fails += 1
		print("SHOPAUDIO: 失败 " + what)


func _check_ledger() -> void:
	ShopLedgerScript.clear_history()
	_ok(ShopLedgerScript.recent_buys(10).is_empty(), "清空后还有记录")
	ShopLedgerScript.note_buy("weapon", "ak47", "AK-47", 1, 5200)
	ShopLedgerScript.note_buy("weapon", "ak47", "AK-47", 1, 5400)
	ShopLedgerScript.note_buy("medical", "medkit", "医疗包", 3, 40)
	var buys: Array = ShopLedgerScript.recent_buys(10)
	_ok(buys.size() == 3, "成交条数应为 3，实际 %d" % buys.size())
	_ok(int(Dictionary(buys[0]).get("unit", 0)) == 40, "最近一笔应是医疗包")
	_ok(ShopLedgerScript.total_spent() == 10720,
			"累计支出应为 10720，实际 %d" % ShopLedgerScript.total_spent())
	var changed: Array = ShopLedgerScript.changed_prices()
	_ok(changed.size() == 1, "变价条目应为 1，实际 %d" % changed.size())
	if changed.size() == 1:
		var entry: Dictionary = Dictionary(changed[0]).get("entry", {})
		_ok(int(entry.get("prev", 0)) == 5200 and int(entry.get("now", 0)) == 5400, "变价前后不对")
	# 上限裁剪：多买几笔后仍只保留最近 200 条，读到的是最新的。
	for i in 205:
		ShopLedgerScript.note_buy("item", "mag_std", "标准弹匣", 1, 10 + i)
	var tail: Array = ShopLedgerScript.recent_buys(1)
	_ok(int(Dictionary(tail[0]).get("unit", 0)) == 214, "裁剪后最近一笔单价不对")
	# 重新加载：静态缓存清掉后还能从磁盘读回来。
	ShopLedgerScript._loaded = false
	ShopLedgerScript._data = {}
	_ok(ShopLedgerScript.recent_buys(1).size() == 1, "磁盘读回失败")
	ShopLedgerScript.clear_history()


func _check_music_volume() -> void:
	var sfx: Node = get_node_or_null("/root/Sfx")
	_ok(sfx != null, "Sfx 缺失")
	if sfx == null:
		return
	var before: float = float(sfx.get("music_volume"))
	sfx.set_music_volume(0.5)
	_ok(is_equal_approx(float(sfx.get("music_volume")), 0.5), "音乐音量没写进去")
	sfx.set_music_volume(3.0)
	_ok(is_equal_approx(float(sfx.get("music_volume")), 1.0), "音乐音量没有夹到 1.0")
	sfx.set_music_volume(before)


func _check_lobby_music() -> void:
	var stream: AudioStreamWAV = MusicSynthScript.build("explore", 0)
	_ok(stream != null, "合成探索层失败")
	if stream != null:
		_ok(stream.get_length() > 10.0, "合成时长过短：%.1f" % stream.get_length())
		var data: PackedByteArray = stream.data
		var loud := 0
		for i in range(0, mini(data.size(), 22050 * 2 * 4), 2):
			if absi(data.decode_s16(i)) > 800:
				loud += 1
				break
		_ok(loud > 0, "合成结果是静音")
	var node: Node = LobbyMusicScript.new()
	add_child(node)
	var player: AudioStreamPlayer = node.get_node_or_null("AudioStreamPlayer")
	_ok(player == null or player.bus == "Music", "大厅音乐没挂在 Music 总线上")
	node.queue_free()

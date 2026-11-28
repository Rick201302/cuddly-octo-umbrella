extends Node

## 存档多槽自检：清空 -> 分别存 2/3 号槽 -> 列表 -> 读回 2 号槽。


func _ready() -> void:
	for slot in range(1, SaveSystem.SAVE_SLOTS + 1):
		SaveSystem.delete_save(slot)
	print("SAVE: 清空后 latest=%d has1=%s" % [
			SaveSystem.latest_slot(), SaveSystem.has_save(1)])

	GameState.credits = 5000
	SaveSystem.stats["kills"] = 7
	var ok2 := SaveSystem.save(2)
	# 两个槽的 mtime 必须拉不开就会撞成同一个，等一秒再写第三个。
	await get_tree().create_timer(1.2).timeout
	GameState.credits = 9000
	SaveSystem.stats["kills"] = 3
	var ok3 := SaveSystem.save(3)
	print("SAVE: 存2=%s 存3=%s latest=%d" % [
			ok2, ok3, SaveSystem.latest_slot()])

	for info in SaveSystem.list_slots():
		print("SAVE: 槽%d exists=%s 钱=%d 击杀=%d" % [
				int(info["slot"]), bool(info["exists"]),
				int(info["credits"]), int(info["kills"])])

	# 读 2 号槽应该把上一轮的 5000/7 拿回来，覆盖掉现在的 9000/3。
	GameState.credits = 1
	SaveSystem.stats["kills"] = 0
	var ok_load := SaveSystem.load(2)
	print("SAVE: 读槽2=%s 钱=%d 击杀=%d" % [
			ok_load, GameState.credits, int(SaveSystem.stats["kills"])])
	get_tree().quit(0)

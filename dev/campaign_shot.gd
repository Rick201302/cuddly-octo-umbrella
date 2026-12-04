extends Node

const LobbyScene := preload("res://scenes/lobby.tscn")
const MainScene := preload("res://scenes/main.tscn")


func _ready() -> void:
	DisplayServer.window_set_size(Vector2i(1600, 900))
	var done: Array[String] = ["01", "02"]
	GameState.campaign.completed = done
	await _shot_lobby()
	await _shot_brief()
	print("CAMPAIGNSHOT: 完成")
	get_tree().quit(0)


func _shot_lobby() -> void:
	var lobby := LobbyScene.instantiate()
	add_child(lobby)
	await get_tree().process_frame
	await get_tree().process_frame
	lobby._show_page(lobby.PAGE_SOLO)
	await get_tree().create_timer(0.25).timeout
	await _capture("res://dev/campaign_solo.png")
	var card := lobby.find_child("ModeCard_campaign", true, false) as Button
	print("CAMPAIGNSHOT: 战役槽位=%s disabled=%s" % [
		str(card != null), str(card.disabled if card != null else true)])
	if card != null:
		card.pressed.emit()
		await get_tree().process_frame
		print("CAMPAIGNSHOT: 当前页=%s" % String(lobby._current_page))
	await get_tree().create_timer(0.35).timeout
	await _capture("res://dev/campaign_lobby.png")

	# 每日任务现在和战役同排，一级菜单不再单列。
	lobby._show_page(lobby.PAGE_SOLO)
	await get_tree().process_frame
	print("CAMPAIGNSHOT: 一级菜单每日任务=%s" % str(
		lobby.find_child("Entry_daily", true, false) != null))
	var daily_card := lobby.find_child("ModeCard_daily", true, false) as Button
	print("CAMPAIGNSHOT: 每日任务槽位=%s disabled=%s" % [
		str(daily_card != null), str(daily_card.disabled if daily_card != null else true)])
	if daily_card != null:
		daily_card.pressed.emit()
		await get_tree().process_frame
		print("CAMPAIGNSHOT: 每日任务页=%s" % String(lobby._current_page))
	await get_tree().create_timer(0.25).timeout
	await _capture("res://dev/daily_lobby.png")
	lobby.queue_free()
	await get_tree().process_frame


func _shot_brief() -> void:
	GameState.start_campaign_chapter("03")
	var main := MainScene.instantiate()
	add_child(main)
	await get_tree().create_timer(0.5).timeout
	await _capture("res://dev/campaign_brief.png")
	get_tree().paused = false


func _capture(path: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	img.save_png(path)
	print("CAMPAIGNSHOT: ", path)

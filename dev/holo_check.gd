extends Node

## 方形全息开镜检查：装 holo_sq 后开镜，截 HUD 分划 + 镜片画面。
## 只验证外观与分划样式（全息不是倍镜，不做倍率阶梯断言）。

const OPTIC := "holo_sq"
const SHOT := "res://dev/holo_ads.png"


func _ready() -> void:
	GameState.skip_save_load = true
	GameState.set_time_mode("day")
	var main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await get_tree().create_timer(2.0).timeout

	var deploy = main.get_node_or_null("DeployScreen")
	if deploy != null:
		deploy._deploy()
	await get_tree().create_timer(1.5).timeout

	var player = main.get_node_or_null("Player")
	if player == null:
		push_error("HOLO: 场景里没有 Player")
		get_tree().quit(1)
		return

	var squad = main.get_node_or_null("Squad")
	if squad != null:
		for e in squad.enemies:
			e.set_physics_process(false)

	player._pitch = 0.0
	player.rotation.y = 0.0
	player.weapon.switch_to(0)
	await get_tree().create_timer(0.4).timeout
	var wid: String = player.weapon.def.id
	var ok: bool = GameState.force_attachment(wid, "optic", OPTIC)
	player.weapon.refresh_optic()
	await get_tree().create_timer(0.8).timeout
	if not ok:
		push_error("HOLO: %s 装不上（force_attachment 拒绝）" % OPTIC)
		get_tree().quit(1)
		return

	Input.action_press("aim")
	await get_tree().create_timer(1.4).timeout
	if not player.weapon.is_aiming():
		Input.action_release("aim")
		await get_tree().create_timer(0.15).timeout
		Input.action_press("aim")
		await get_tree().create_timer(1.0).timeout
	await get_tree().create_timer(0.4).timeout
	await RenderingServer.frame_post_draw
	get_viewport().get_texture().get_image().save_png(SHOT)

	var hud = main.get_node_or_null("HUD")
	var style := ""
	if hud != null and hud._reticle != null:
		style = String(hud._reticle.style)
	print("HOLO: 分划样式=%s 开镜=%s 截图=%s" % [style, str(player.weapon.is_aiming()), SHOT])
	if style != "holo_box":
		push_error("HOLO: 分划样式不是 holo_box（实际 %s）" % style)
		get_tree().quit(1)
		return
	print("HOLO: 完成")
	get_tree().quit(0)

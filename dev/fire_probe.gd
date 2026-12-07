extends Node

## 开枪反馈排查：进游戏、对着前方开三枪，打印枪声播放器状态与命中特效状态并截图。
## 用法: godot --path . res://dev/fire_probe.tscn

func _ready() -> void:
	GameState.skip_save_load = true
	var main: Node = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await get_tree().create_timer(2.0).timeout
	var deploy: CanvasLayer = main.get_node_or_null("DeployScreen")
	if deploy != null:
		deploy.call("_deploy")
		await get_tree().create_timer(1.0).timeout
	var player: Node = main.get_node_or_null("Player")
	if player == null:
		print("FIRE: 没有 Player")
		get_tree().quit(1)
		return
	var weapon = player.get("weapon")
	var squad: Node = main.get_node_or_null("Squad")
	if squad != null:
		for e in squad.enemies:
			e.set_physics_process(false)
	await get_tree().create_timer(0.4).timeout

	print("FIRE: 主音量=%.2f 世界=%.2f 枪械=%.2f duck=%.2f 总线=%.1f dB" % [
		Sfx.master_volume, Sfx.world_volume, Sfx.gun_volume, Sfx.duck_linear,
		AudioServer.get_bus_volume_db(0)])
	print("FIRE: 枪=%s sfx=%s 声音 id=%s" % [
		str(weapon.get("def").id), str(weapon.get("def").sfx),
		str(weapon.call("_sfx_for", weapon.get("def")))])

	print("FIRE: 直接调用 try_fire 三发（绕过输入）")
	for shot in 3:
		weapon.call("try_fire")
		await get_tree().create_timer(0.12).timeout
	var ammo_after_direct: int = weapon.get("ammo")
	print("FIRE: 直接开火后 ammo=%d" % ammo_after_direct)

	# 再走一次真正的输入路径：模拟按住左键 0.3 秒。
	print("FIRE: InputMap fire 事件数=%d" % InputMap.action_get_events("fire").size())
	Input.action_press("fire")
	await get_tree().create_timer(0.35).timeout
	Input.action_release("fire")
	await get_tree().create_timer(0.15).timeout
	print("FIRE: 输入路径开火后 ammo=%d（应小于 %d）" % [weapon.get("ammo"), ammo_after_direct])
	var sfx_node: Node = get_node_or_null("/root/Sfx")
	var playing := 0
	for c in sfx_node.get_children():
		if c is AudioStreamPlayer and c.playing:
			playing += 1
			print("FIRE: 2D 播放器 playing volume=%.1f dB pitch=%.2f stream=%s" % [
				c.volume_db, c.pitch_scale, str(c.stream.resource_path if c.stream else "-")])
		elif c is AudioStreamPlayer3D and c.playing:
			playing += 1
			print("FIRE: 3D 播放器 playing volume=%.1f dB" % c.volume_db)
	print("FIRE: 正在播放的播放器数=%d" % playing)

	var hit_fx: Node = get_node_or_null("/root/HitFx")
	if hit_fx != null:
		var alive := 0
		for c in hit_fx.get_children():
			if c is CPUParticles3D and c.emitting:
				alive += 1
		print("FIRE: HitFx 子节点=%d 发射中=%d" % [hit_fx.get_child_count(), alive])

	# 消音器对比：装上 SOCOM 消音器再打一发，看音量与枪口焰倍率
	GameState.equip_attachment("ar15", "muzzle", "suppressor")
	weapon.call("refresh_optic")
	await get_tree().create_timer(0.3).timeout
	print("FIRE: 装消音器后 is_suppressed=%s 枪口焰倍率=%.2f" % [
		str(weapon.call("is_suppressed")),
		float(weapon.call("_attachment_mult", "flash_mult"))])
	weapon.call("try_fire")
	await get_tree().create_timer(0.12).timeout
	var played: Array = []
	for c in Sfx.get_children():
		if c is AudioStreamPlayer and c.playing and c.stream != null:
			played.append("%s(%.2f)" % [String(c.stream.resource_path).get_file(), c.pitch_scale])
	print("FIRE: 消音这一发播放的是 %s" % ", ".join(played))

	# 对着脚下地面近距离开一枪，确认命中特效真的落在世界里。
	var cam: Camera3D = player.get("camera")
	if cam != null:
		var origin: Vector3 = cam.global_position
		var fwd: Vector3 = -cam.global_basis.z
		var pos: Vector3 = origin + fwd * 2.0
		print("FIRE: 手动打一发命中特效到 %s" % str(pos))
		HitFx.call("impact", "concrete", pos, -fwd)
		await get_tree().create_timer(0.05).timeout
		await RenderingServer.frame_post_draw
		var img := get_viewport().get_texture().get_image()
		img.save_png("res://dev/fire_after.png")
		print("FIRE: 截图完成")
	get_tree().quit(0)

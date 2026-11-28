extends Node

## 截图检查：腰射、红点 ADS、倍镜 ADS 三张。
## 用法: godot --path . res://dev/shot.tscn


func _ready() -> void:
	# 截图不是 headless，默认会读写真实存档。跳过存档避免部署扣款把余额耗光。
	GameState.skip_save_load = true
	var main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await get_tree().create_timer(2.0).timeout

	# 先拍一张部署配置台，再跳过它拍游戏画面。
	var deploy = main.get_node_or_null("DeployScreen")
	if deploy:
		await _capture("res://dev/shot_deploy.png")
		deploy._deploy()
		await get_tree().create_timer(0.3).timeout

	# 测试模式：打开面板并生成靶子。
	var test_mode = main.get_node_or_null("TestMode")
	if test_mode:
		test_mode._toggle()
		test_mode._spawn_dummies()
		await get_tree().create_timer(0.3).timeout
		await _capture("res://dev/shot_test.png")
		test_mode._toggle()

	# 截图期间停掉敌人，避免受击红闪糊屏影响判断。
	var squad = main.get_node_or_null("Squad")
	if squad:
		for e in squad.enemies:
			e.set_physics_process(false)

	var player = main.get_node_or_null("Player")

	await _capture("res://dev/shot_hip.png")

	# 射击模式：自动武器按 B 切到单发，确认 HUD 显示切换结果。
	if player and player.weapon and player.weapon.def.automatic:
		player.weapon.toggle_fire_mode()
		await get_tree().create_timer(0.2).timeout
		await _capture("res://dev/shot_fire_mode.png")
		player.weapon.toggle_fire_mode()

	# 碰炸雷外观：趁场景还没被烟雾覆盖，单独拍一张模型。
	if player:
		var impact_demo := Grenade.new()
		impact_demo.kind = "impact"
		impact_demo.fuse = 30.0
		main.add_child(impact_demo)
		impact_demo.gravity_scale = 0.0
		var fwd0: Vector3 = -player.camera.global_basis.z
		impact_demo.global_position = player.global_position + fwd0 * 2.2 + Vector3(0, 0.55, 0)
		await get_tree().create_timer(0.35).timeout
		await _capture("res://dev/shot_impact.png")
		impact_demo.queue_free()

	# 夜视仪：确认绿色增益、噪点和暗角。
	GameState.optic_device = "nvg_standard"
	await get_tree().create_timer(0.4).timeout
	await _capture("res://dev/shot_nvg.png")

	# 热成像：确认场景全黑、敌人和手上的枪被提成白色、单圆圈视野。
	GameState.optic_device = "thermal"
	await get_tree().create_timer(0.4).timeout
	await _capture("res://dev/shot_thermal.png")

	# 热成像下开枪：枪口焰把整幅热像冲白，确认过曝真的作用在全屏。
	if player and player.weapon:
		player.weapon.try_fire()
		await get_tree().create_timer(0.05).timeout
		await _capture("res://dev/shot_thermal_flash.png")
	GameState.optic_device = ""
	await get_tree().create_timer(0.2).timeout

	# 烟雾弹：用最小蓄力往正前方脚下轻抛，确认烟团铺开能遮住街道。
	if player:
		player.throw_slot = 1
		player._throw_charge = 0.0
		player._release_throw()
		await get_tree().create_timer(3.4).timeout
		await _capture("res://dev/shot_smoke.png")

		# 爆炸效果：正前方 7 米放一颗短引信手雷，抓爆炸瞬间的火球与冲击波环。
		var demo := Grenade.new()
		demo.kind = "frag"
		demo.fuse = 0.45
		main.add_child(demo)
		var forward: Vector3 = -player.camera.global_basis.z
		demo.global_position = player.global_position + forward * 7.0 + Vector3(0, 1.0, 0)
		await get_tree().create_timer(0.52).timeout
		await _capture("res://dev/shot_explosion.png")
		# 站进烟里：确认全屏灰雾真的把视线挡住，而不只是"远处有一团白"。
		SmokeField.register(player.global_position, 5.0, 8.0)
		await get_tree().create_timer(0.3).timeout
		await _capture("res://dev/shot_smoke_inside.png")

		# 热成像穿烟：同一位置切热成像，确认白雾只剩 5%。
		GameState.optic_device = "thermal"
		await get_tree().create_timer(0.4).timeout
		await _capture("res://dev/shot_thermal_smoke.png")
		GameState.optic_device = ""

		# 投掷物外观：先离开刚才那团烟，否则全屏白雾会把模型本身盖住。
		var fwd: Vector3 = -player.camera.global_basis.z
		player.global_position += fwd * 14.0
		await get_tree().create_timer(0.25).timeout
		var cans: Array = []
		for i in 2:
			var can := Grenade.new()
			can.kind = "smoke" if i == 0 else "flash"
			can.fuse = 30.0
			main.add_child(can)
			var side := fwd.rotated(Vector3.UP, PI * 0.5) * (0.35 if i == 0 else -0.35)
			can.global_position = player.global_position + fwd * 2.2 + side + Vector3(0, 0.5, 0)
			cans.append(can)
		await get_tree().create_timer(0.6).timeout
		await _capture("res://dev/shot_canisters.png")
		for can in cans:
			if is_instance_valid(can):
				can.queue_free()

		# 闪光弹效果：只有一小团灰白烟，不再有白色爆炸球。
		var flash_demo := Grenade.new()
		flash_demo.kind = "flash"
		flash_demo.fuse = 0.4
		main.add_child(flash_demo)
		flash_demo.global_position = player.global_position + fwd * 5.0 + Vector3(0, 1.0, 0)
		await get_tree().create_timer(0.55).timeout
		await _capture("res://dev/shot_flash.png")
		player.throw_slot = 0

	if player:
		Input.action_press("aim")
		await get_tree().create_timer(0.7).timeout
		await _capture("res://dev/shot_ads.png")

		Input.action_release("aim")
		# 槽位合并后只有大枪 1 / 大枪 2 / 手枪三个下标，倍镜要先把 DMR 换进大枪位 2。
		var dmr_ids: Array[String] = ["ar15", "dmr", "pistol"]
		player.equip_weapons(dmr_ids)
		player.weapon.switch_to(1)
		await get_tree().create_timer(0.4).timeout
		Input.action_press("aim")
		await get_tree().create_timer(0.8).timeout
		await _capture("res://dev/shot_scope.png")
		Input.action_release("aim")

		# 机械瞄具 ADS：确认准星清晰且 HUD 十字已隐藏。
		var sg_ids: Array[String] = ["ar15", "m4s90", "pistol"]
		player.equip_weapons(sg_ids)
		player.weapon.switch_to(1)
		await get_tree().create_timer(0.3).timeout
		Input.action_press("aim")
		await get_tree().create_timer(0.5).timeout
		await _capture("res://dev/shot_iron.png")
		Input.action_release("aim")

		# M249 管式红点：确认镜片中央不再有黑点遮挡。
		var lmg_ids: Array[String] = ["m249", "smg", "pistol"]
		player.equip_weapons(lmg_ids)
		player.weapon.switch_to(0)
		await get_tree().create_timer(0.4).timeout
		Input.action_press("aim")
		await get_tree().create_timer(0.7).timeout
		await _capture("res://dev/shot_lmg.png")
		Input.action_release("aim")

		# 蹲下低头：确认躯干和护甲跟着下沉，腿不穿地。
		Input.action_press("crouch")
		player._pitch = -0.7
		await get_tree().create_timer(0.7).timeout
		await _capture("res://dev/shot_crouch.png")
		Input.action_release("crouch")
		player._pitch = 0.0

		# 换弹动画中段：手拿着弹匣插到枪上。
		player.weapon.set_loaded_ammo(2)
		player.weapon.start_reload()
		await get_tree().create_timer(0.55).timeout
		await _capture("res://dev/shot_reload.png")

		# 楼梯：站在梯口往上看，确认六米深的洞口、坡道和护栏都在。
		if main.level != null:
			for b in main.level.buildings:
				var stair_bottom: Vector3 = b.get("stair", Vector3.ZERO)
				var stair_top: Vector3 = b.get("stair_top", Vector3.ZERO)
				if stair_bottom == Vector3.ZERO or stair_top == Vector3.ZERO:
					continue
				player.global_position = stair_bottom + Vector3(0, 0.2, 0)
				var look := stair_top - stair_bottom
				player.rotation.y = atan2(-look.x, -look.z)
				player._pitch = -0.18
				await get_tree().create_timer(0.7).timeout
				await _capture("res://dev/shot_stairs.png")
				break

		# 外观：站到楼外看两层楼、屋顶和窗户。地图是随机生成的，坐标必须现取。
		if main.level != null and not main.level.buildings.is_empty():
			var ext: Dictionary = main.level.buildings[0]
			var ext_c: Vector3 = ext["center"]
			player.global_position = Vector3(ext_c.x, 0.2, ext_c.z + 24.0)
			player.rotation.y = 0.0
			player._pitch = -0.12
			player.weapon.switch_to(0)
			await get_tree().create_timer(0.8).timeout
			await _capture("res://dev/shot_building.png")

		# 二层：确认二层楼板、上层墙面和屋顶都在，楼梯洞没有把楼板整块挖空。
		if main.level != null and not main.level.buildings.is_empty():
			var b2: Dictionary = main.level.buildings[0]
			var c2: Vector3 = b2["center"]
			player.global_position = Vector3(c2.x, 3.8, c2.z)
			player.rotation.y = 0.6
			player._pitch = 0.0
			await get_tree().create_timer(0.9).timeout
			await _capture("res://dev/shot_upper.png")

		# 室内：确认地板、天花板、顶灯和家具摆放。
		if main.level != null and not main.level.buildings.is_empty():
			var b: Dictionary = main.level.buildings[0]
			var c: Vector3 = b["center"]
			var s: Vector2 = b["size"]
			player.global_position = Vector3(c.x - s.x * 0.25, 0.2, c.z + s.y * 0.25)
			player.rotation.y = 0.8
			player._pitch = -0.05
			player.weapon.switch_to(0)
			await get_tree().create_timer(0.8).timeout
			await _capture("res://dev/shot_indoor.png")

		# 近景确认兵种外观：把玩家放到指挥官面前。
		if squad and squad.commander:
			var cmd = squad.commander
			player.global_position = cmd.global_position + Vector3(0, 0, 8)
			var dir = (cmd.global_position - player.global_position)
			player.rotation.y = atan2(-dir.x, -dir.z)
			player.weapon.switch_to(0)
			await get_tree().create_timer(0.6).timeout
			await _capture("res://dev/shot_enemies.png")

	# 压制效果：灌满压制值，确认屏幕边缘压暗、来源方向出现红色方位弧。
	if player:
		player.add_suppression(90.0, player.global_position + player.global_basis.x * 8.0)
		await get_tree().create_timer(0.2).timeout
		await _capture("res://dev/shot_suppression.png")
		player.suppression = 0.0

	# 肾上腺素：药效期间屏幕周边泛红，确认和失血/压制的红色能区分开。
	if player:
		player.adrenaline = 15.0
		await get_tree().create_timer(0.2).timeout
		await _capture("res://dev/shot_adrenaline.png")
		player.adrenaline = 0.0
		# 等 HUD 重绘一帧再暂停开菜单，否则截图会保留上一帧的红边。
		await get_tree().create_timer(0.15).timeout

	# 背包：确认弹匣清单（每匣余弹）和装入/取出子弹按钮。
	InventoryUI.open()
	await get_tree().create_timer(0.3).timeout
	await _capture("res://dev/shot_inventory.png")
	InventoryUI.close()

	get_tree().quit(0)


func _capture(path: String) -> void:
	await RenderingServer.frame_post_draw
	var img := get_viewport().get_texture().get_image()
	var err := img.save_png(path)
	if err != OK:
		push_error("SHOT: 保存失败 %s -> %s" % [path, err])
	else:
		print("SHOT: %s" % path)

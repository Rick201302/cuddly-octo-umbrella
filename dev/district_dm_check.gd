extends Node3D

## 死亡竞赛 × 临城街区：把「联机死亡竞赛能选临城街区」这条链路压一遍。
##
## 覆盖：
##   1) Net.host(死亡竞赛) 后 world_map_id 跟着 GameState.map_id 走；
##   2) 主场景真的建出 GridMapBuilder（临城街区预设），不是回退废墟街区；
##   3) 预设尺寸生效（小图 24×24 格 ×4 米 = 96×96 米）；
##   4) 死亡竞赛需要的三样东西都在：PVP 出生点、空投落点、玩家实际站位。
##
## 用法: godot --headless --path . res://dev/district_dm_check.tscn

const GridScript := preload("res://scripts/game/grid_map_builder.gd")

var failures := 0


func _ready() -> void:
	GameState.skip_save_load = true
	GameState.test_invincible = true
	GameState.training_range = false
	GameState.map_id = "district"
	GameState.map_size = "small"
	GameState.enemy_count_override = 0
	var err := Net.host(7777, "deathmatch")
	if err != OK:
		_fail("开死亡竞赛房间失败：%s" % error_string(err))
		_finish()
		return
	if Net.world_map_id == "district":
		print("DISTRICT: 主机 world_map_id 跟随选址 OK")
	else:
		_fail("host 后 world_map_id 不是 district（%s）" % Net.world_map_id)
	LevelBuilder.forced_seed = 20261122
	var main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await get_tree().create_timer(2.5).timeout
	var deploy = main.get_node_or_null("DeployScreen")
	if deploy != null:
		deploy.call("_deploy")
	await get_tree().create_timer(1.5).timeout
	var level = main.get_node_or_null("Level")
	if level == null:
		_fail("没有拿到 Level")
		_finish()
		return

	# 2) 建出来的是临城街区（GridMapBuilder），不是废墟街区。
	if level.get_script() == GridScript:
		print("DISTRICT: 死亡竞赛建的是临城街区 OK")
	else:
		_fail("死亡竞赛建的还是废墟街区（%s）" % str(level.get_script()))
	# 3) 尺寸跟着「地图大小=小」：24 格 ×4 米 = 96 米见方。
	var bounds: Rect2 = level.play_bounds
	if absf(bounds.size.x - 96.0) < 1.0 and absf(bounds.size.y - 96.0) < 1.0:
		print("DISTRICT: 小图尺寸 96×96 OK")
	else:
		_fail("临城街区小图尺寸不对：%.0f×%.0f" % [bounds.size.x, bounds.size.y])
	# 4) 出生点：两侧各 3 个。
	var spawns: Array = level.get("pvp_spawns")
	if spawns.size() == 6:
		print("DISTRICT: 出生点 6 个 OK")
	else:
		_fail("临城街区出生点数量异常：%d" % spawns.size())
	# 5) 空投落点：必须在场地内、且落在低处地面（屋顶不收）。
	var airdrop = main.get_node_or_null("Airdrop")
	if airdrop == null:
		_fail("死亡竞赛没有 AirdropManager")
	else:
		var spot: Vector3 = airdrop.call("_find_drop_point")
		if bounds.grow(2.0).has_point(Vector2(spot.x, spot.z)) and spot.y <= 2.0:
			print("DISTRICT: 空投落点在场地内地面 OK (%.1f, %.1f)" % [spot.x, spot.z])
		else:
			_fail("空投落点跑到界外/高处：%s" % str(spot))
	# 6) 玩家站到了选中的出生点附近。
	var player = main.get_node_or_null("Player")
	if player != null and not spawns.is_empty():
		var nearest := 1e9
		for s: Vector3 in spawns:
			nearest = minf(nearest, player.global_position.distance_to(s))
		if nearest < 10.0:
			print("DISTRICT: 玩家落在出生点附近 OK (%.1f 米)" % nearest)
		else:
			_fail("玩家没站在出生点上（最近 %.1f 米）" % nearest)
	Net.leave()
	_finish()


func _fail(message: String) -> void:
	push_error("DISTRICT: " + message)
	failures += 1


func _finish() -> void:
	print("DISTRICT: 失败=%d" % failures)
	get_tree().quit(1 if failures > 0 else 0)

extends Node3D

## 真实主场景接线：部署台选「废弃工厂」后，Main 必须按 map_size 现场生成
## 对应尺寸的瓦片 + 模块化房间，而不是读固定 JSON 或回退废墟街区。
## 用法: godot --headless --path . res://dev/ind04_flow_check.tscn

const MainScene := preload("res://scenes/main.tscn")

const SIZES := {
	"small": Vector2(80, 70),
	"medium": Vector2(100, 85),
	"large": Vector2(120, 100),
}

var _fails := 0


func _check(label: String, ok: bool, detail := "") -> void:
	if ok:
		print("IND04_FLOW: %s OK %s" % [label, detail])
	else:
		_fails += 1
		print("IND04_FLOW: %s 失败 %s" % [label, detail])


func _ready() -> void:
	GameState.skip_save_load = true
	GameState.map_id = "ind04"
	GameState.training_range = false
	GameState.campaign.end_run()
	GameState.enemy_count_override = 4

	for size_name in ["small", "medium", "large"]:
		GameState.map_size = size_name
		var main := MainScene.instantiate()
		add_child(main)
		for _i in 40:
			await get_tree().process_frame
		await get_tree().create_timer(0.2).timeout

		var tag: String = "[" + String(size_name) + "] "
		_check(tag + "Main 生成地图关卡", main.level != null)
		if main.level != null:
			_check(tag + "走瓦片地图构建器", main.level.has_method("world_size"))
			var want: Vector2 = SIZES[String(size_name)]
			_check(tag + "尺寸 %.0f×%.0f" % [want.x, want.y],
				(main.level.world_size() as Vector2).is_equal_approx(want),
				str(main.level.world_size()))
			var modules: Node = main.level.get_node_or_null("Modules")
			_check(tag + "模块化房间已进场", modules != null,
				str(modules.get_child_count() if modules != null else 0))
			_check(tag + "不再依赖旧固定场景", main.level.fixed_nodes.is_empty(),
				str(main.level.fixed_nodes.size()))
			_check(tag + "玩家在地图内", main.player != null
				and main.level.play_bounds.has_point(
					Vector2(main.player.global_position.x, main.player.global_position.z)),
				str(main.player.global_position if main.player != null else Vector3.INF))
		_check(tag + "敌人小队生成", main.squad != null and main.squad.enemies.size() == 4,
			str(main.squad.enemies.size() if main.squad != null else -1))
		_check(tag + "地图选择保持 ind04", GameState.map_id == "ind04", GameState.map_id)

		main.queue_free()
		await get_tree().process_frame
		await get_tree().process_frame

	print("IND04_FLOW: 完成，失败 %d" % _fails)
	get_tree().quit(1 if _fails > 0 else 0)

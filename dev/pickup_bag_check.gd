extends Node

## 复现：拾取掉落后的物品，TAB 开背包是否失效。用法: godot --path . res://dev/pickup_bag_check.tscn

func _ready() -> void:
	GameState.skip_save_load = true
	var main: Node = (load("res://scenes/main.tscn") as PackedScene).instantiate()
	add_child(main)
	await get_tree().create_timer(1.2).timeout
	var deploy: Node = main.get_node_or_null("DeployScreen")
	if deploy != null and deploy.has_method("_deploy"):
		deploy._deploy()
	await get_tree().create_timer(1.6).timeout
	var player: Node = main.get_node_or_null("Player")
	var inv: Node = get_node_or_null("/root/InventoryUI")
	if inv == null:
		for child in get_tree().root.get_children():
			if String(child.name).contains("Inventory"):
				inv = child
	print("BAG: player=%s inv=%s autoloads=%s" % [str(player != null), str(inv != null), str(get_tree().root.get_children().map(func(n): return String(n.name)))])
	if player == null or inv == null:
		get_tree().quit(1)
		return
	var report := func(tag: String) -> void:
		var p: Node = inv.call("_player")
		print("BAG %s: can_open=%s alive=%s deploying=%s cheat=%s paused=%s is_open=%s visible=%s" % [
			tag, str(inv.call("can_open")), str(p != null and bool(p.call("is_alive"))),
			str(GameState.deploying), str(GameState.cheat_mode), str(get_tree().paused),
			str(inv.get("_is_open")), str((inv as CanvasLayer).visible)])
	report.call("before")
	# 造一件"别人的"掉落武器 + 一件装备，然后拾取
	var weapon_drop: Node = (load("res://scripts/items/dropped_item.gd") as GDScript).new()
	weapon_drop.call("setup", "ar15", "M4A1", 1)
	main.add_child(weapon_drop)
	weapon_drop.set("global_position", (player as Node3D).global_position + Vector3(0.3, 0.0, -0.6))
	print("BAG: 武器拾取=", str(weapon_drop.call("pick_up")))
	report.call("after_weapon")
	var gear_drop: Node = (load("res://scripts/items/dropped_item.gd") as GDScript).new()
	gear_drop.call("setup", "ballistic_shield", "防弹盾牌", 1)
	main.add_child(gear_drop)
	gear_drop.set("global_position", (player as Node3D).global_position + Vector3(-0.3, 0.0, -0.6))
	print("BAG: 装备拾取=", str(gear_drop.call("pick_up")))
	report.call("after_gear")
	# 真实 TAB 事件
	var tab := InputEventKey.new()
	tab.physical_keycode = KEY_TAB
	tab.pressed = true
	inv.call("_input", tab)
	report.call("after_tab")
	inv.call("close")
	print("BAG: 直调 open()")
	inv.call("open")
	report.call("after_open_direct")
	get_tree().quit(0)

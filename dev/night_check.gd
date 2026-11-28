extends Node

## 夜战/夜视诊断：在自定义地图上部署一局夜战，读环境光照，再看开夜视后是否切到白天光照。
## 用法: godot --headless --path . --log-file dev\night_check.log res://dev/night_check.tscn


func _ready() -> void:
	GameState.skip_save_load = true
	GameState.set_time_mode("night")
	GameState.map_id = "custom"
	GameState.custom_map_name = "摩加迪沙巷战"
	var main = load("res://scenes/main.tscn").instantiate()
	add_child(main)
	await get_tree().create_timer(2.5).timeout
	var deploy = main.get_node_or_null("DeployScreen")
	if deploy != null:
		deploy.call("_deploy")
	await get_tree().create_timer(1.0).timeout

	var world_env = main.get("_world_env")
	var sun = main.get("_sun")
	if world_env == null or sun == null:
		push_error("NIGHT: 没有拿到 WorldEnvironment / DirectionalLight3D")
		get_tree().quit(1)
		return
	var env: Environment = world_env.environment
	var level = main.get_node_or_null("Level")
	var level_path := "-"
	if level != null and level.get_script() != null:
		level_path = String(level.get_script().resource_path)
	print("NIGHT: 关卡=%s night_mode=%s optic=%s" % [
		level_path, str(GameState.night_mode), GameState.optic_device])
	print("NIGHT: 部署后 ambient=%.3f sun=%.2f exposure=%.2f 路灯=%d 灯头=%d" % [
		env.ambient_light_energy, sun.light_energy, env.tonemap_exposure,
		get_tree().get_nodes_in_group("street_lights").size(),
		get_tree().get_nodes_in_group("street_light_heads").size()])

	var night_ambient: float = env.ambient_light_energy
	var night_sun: float = sun.light_energy
	var night_lights := 0
	for node in get_tree().get_nodes_in_group("street_lights"):
		if node is OmniLight3D and (node as OmniLight3D).light_energy > 0.01:
			night_lights += 1

	# 模拟按 N 开夜视：HUD 只是写 GameState.optic_device，环境由 main._process 重设。
	GameState.optic_device = "nvg_standard"
	await get_tree().create_timer(0.2).timeout
	print("NIGHT: 开夜视后 ambient=%.3f sun=%.2f exposure=%.2f" % [
		env.ambient_light_energy, sun.light_energy, env.tonemap_exposure])

	var day_visual: bool = env.ambient_light_energy > night_ambient + 0.2 \
		and sun.light_energy > night_sun + 0.2
	var lights_on: bool = night_lights > 0
	var ok := true
	if not GameState.night_mode:
		push_error("NIGHT: 部署后不是夜战（night_mode=false）")
		ok = false
	if not lights_on:
		push_error("NIGHT: 夜间没有任何路灯亮起")
		ok = false
	if not day_visual:
		push_error("NIGHT: 开夜视后环境没有切到白天光照（夜视的原理就是这一步）")
		ok = false
	if ok:
		print("NIGHT: 自定义图夜战 + 夜视环境切换 OK（路灯 %d 盏）" % night_lights)
	get_tree().quit(0 if ok else 1)

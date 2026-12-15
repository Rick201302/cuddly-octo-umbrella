extends Node

## 默认画质设置自检。两种模式，都要求窗口跑（headless 没有交换链，TAA 与 3D 缩放验不出来）：
##   godot --path . res://dev/graphics_defaults_check.tscn
##     验代码里的默认值，以及 LightControl 真的把它们应用到了 WorldEnvironment / 太阳灯 / 视口。
##   godot --path . res://dev/graphics_defaults_check.tscn -- --migrate
##     只打印 load_quality() 读出来的值，给外部脚本喂不同 settings.cfg 验迁移：
##     未动过的 v1 存档要被升级成视觉优先，玩家改过的不许动。
## 断言失败计数打到 GRAPHICS: 失败=N。

var _t := 0.0
var _done := false
var _fails := 0
var _mode := "defaults"


func _ready() -> void:
	for arg in OS.get_cmdline_user_args():
		if String(arg) == "--migrate":
			_mode = "migrate"
	if _mode == "migrate":
		print("GRAPHICS: dir=%s" % OS.get_user_data_dir())
		print("#CFG# " + FileAccess.get_file_as_string("user://settings.cfg").substr(0, 240).replace("\n", " / "))
		print("GRAPHICS: quality=%d shadow=%d gi=%d fog=%d aa=%d gpu=%s rt=%s" % [
			GameState.quality_level, GameState.shadow_quality, GameState.gi_mode,
			GameState.fog_quality, GameState.aa_mode, str(GameState.gpu_accel),
			str(GameState.rt_mode)])
		print("GRAPHICS: 失败=0")
		return
	GameState.skip_save_load = true

	var we := WorldEnvironment.new()
	var env := Environment.new()
	env.background_mode = Environment.BG_COLOR
	env.background_color = Color(0.2, 0.2, 0.22)
	we.environment = env
	add_child(we)

	var sun := DirectionalLight3D.new()
	sun.rotation_degrees = Vector3(-45.0, 30.0, 0.0)
	add_child(sun)


func _process(delta: float) -> void:
	if _done or _mode == "migrate":
		if _mode == "migrate" and not _done:
			_done = true
			get_tree().quit(0)
		return
	_t += delta
	# LightControl 每秒轮询一次，等两轮确保它已经覆盖过环境。
	if _t < 2.2:
		return
	_done = true
	_check()
	print("GRAPHICS: 失败=%d" % _fails)
	get_tree().quit(0)


func _check() -> void:
	_eq("画质档", GameState.quality_level, 2)
	_eq("阴影档", GameState.shadow_quality, 2)
	_eq("全局光照", GameState.gi_mode, 0)
	_eq("体积雾", GameState.fog_quality, 1)
	_eq("抗锯齿", GameState.aa_mode, 1)
	_eq("GPU 加速", GameState.gpu_accel, true)
	_eq("光追", GameState.rt_mode, false)

	var vp := get_viewport()
	_eq("视口 TAA", vp.use_taa, true)
	_eq("视口 MSAA", vp.msaa_3d, Viewport.MSAA_DISABLED)
	_ok("3D 缩放 = 1.0", is_equal_approx(vp.scaling_3d_scale, 1.0))

	var we: WorldEnvironment = null
	for node in find_children("*", "WorldEnvironment", true, false):
		we = node as WorldEnvironment
	var env: Environment = we.environment if we != null else null
	if env == null:
		_fails += 1
		print("  ✗ 场景里没有 Environment")
		return
	_eq("环境 SDFGI", env.sdfgi_enabled, false)
	_eq("环境 SSIL", env.ssil_enabled, false)
	_eq("环境 体积雾", env.volumetric_fog_enabled, true)
	_ok("环境 薄雾密度", absf(env.volumetric_fog_density - 0.0005) < 0.0001)
	_eq("环境 辉光", env.glow_enabled, true)
	_eq("环境 SSR", env.ssr_enabled, true)
	_eq("环境 SSAO", env.ssao_enabled, true)

	var sun: DirectionalLight3D = null
	for node in find_children("*", "DirectionalLight3D", true, false):
		sun = node as DirectionalLight3D
	if sun == null:
		_fails += 1
		print("  ✗ 场景里没有太阳灯")
		return
	_eq("太阳阴影", sun.shadow_enabled, true)
	_eq("阴影 4 级联", sun.directional_shadow_mode, DirectionalLight3D.SHADOW_PARALLEL_4_SPLITS)
	_ok("阴影距离 220m", is_equal_approx(sun.directional_shadow_max_distance, 220.0))
	_ok("阴影模糊 0.9", is_equal_approx(sun.shadow_blur, 0.9))


func _eq(label: String, got: Variant, want: Variant) -> void:
	if got == want:
		print("  ✓ %s = %s" % [label, str(got)])
	else:
		_fails += 1
		print("  ✗ %s = %s，期望 %s" % [label, str(got), str(want)])


func _ok(label: String, cond: bool) -> void:
	if cond:
		print("  ✓ %s" % label)
	else:
		_fails += 1
		print("  ✗ %s" % label)

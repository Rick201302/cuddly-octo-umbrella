class_name MarkerBeacon
extends Node3D

const JammerFieldScript := preload("res://scripts/combat/jammer_field.gd")

## 支援信标：标记弹落地后立在落点上的「支援还在路上」指示物。
##
## 两种形态，由标记弹种类决定（见 Grenade.SUPPORT_MARKERS 的 beacon 字段）：
##   smoke  — 持续冒对应颜色的烟柱，**一直冒到支援真正落地**；抵达后停发、慢慢淡出。
##   strobe — 红外频闪：完全不冒烟，只一闪一闪（夜里最显眼）；抵达后慢慢变暗。
##
## 为什么不再是一次性粒子：以前烟只炸 2.6 秒就没了，玩家看到烟散会以为呼叫失败，
## 而真正的支援（导弹 7 秒、迫击炮 4.5 秒）还在路上。现在信标的寿命跟"支援到没到"
## 绑定，只有真的到了才收工 —— 而且是淡出而不是瞬间消失，玩家能看出"这一发已经落完"。
##
## 连线：support_director 在每发支援开始执行的那一刻 emit support_arrived(kind, pos)，
## 信标按 kind + 落点匹配；联机的纯视觉复刻路径同样会收到，两端表现一致。

## 烟雾软边贴图：和烟雾弹/迫击炮共用同一张，三处烟的观感保持一致。
const SmokeTextureScript := preload("res://scripts/combat/smoke_texture.gd")

## 与 GM 无关的观感参数：烟柱单颗粒子寿命 3.4 秒，26 发/秒，
## 抵达成团后淡出 4.5 秒（约等于烟自然飘散的时间）。
const SMOKE_LIFETIME := 3.4
const SMOKE_RATE := 26.0
## 抵达后淡出时长（秒）。
const FADE_OUT := 4.5
## 兜底：支援被冷却拒绝、或对端没接住 arrived 时，最多亮这么久就必须自己收。
const MAX_LIFE := 32.0
## 被信号干扰器压制时多久复查一次。0.4 秒足够让玩家看不出延迟，
## 又不会因为每帧查一遍干扰器列表把开销摊到所有信标上。
const JAM_CHECK_INTERVAL := 0.4
## 频闪节奏：0.85 秒一个周期，亮 0.085 秒 —— 现实中的红外频闪器就是这个量级。
const STROBE_PERIOD := 0.85
const STROBE_FLASH := 0.085
const STROBE_PEAK := 7.0
const STROBE_IDLE := 0.25

## 对应的支援种类（mortar / missile / supply / heli / drone）。
var call_kind := ""
## "smoke" 或 "strobe"。
var mode := "smoke"
var tint := Color.WHITE

var _plume: GPUParticles3D
var _light: OmniLight3D
var _bulb: MeshInstance3D
var _bulb_material: StandardMaterial3D
var _smoke_material: StandardMaterial3D
var _age := 0.0
var _phase := 0.0
var _fading := false
## 被信号干扰器压制中：不频闪、不冒烟，但仍留在原地（打掉干扰器就会恢复）。
var _suppressed := false
var _jam_tick := 0.0


## 在 root 下生成一个信标。root 必须是场景根（不是标记弹自己——弹体落地就 queue_free 了）。
static func spawn(root: Node, pos: Vector3, support_kind: String, color: Color,
		beacon_mode: String) -> MarkerBeacon:
	if root == null:
		return null
	var beacon := MarkerBeacon.new()
	beacon.name = "SupportBeacon"
	beacon.call_kind = support_kind
	beacon.mode = beacon_mode
	beacon.tint = color
	root.add_child(beacon)
	beacon.global_position = pos
	return beacon


func _ready() -> void:
	add_to_group("support_beacons")
	# 不叠第二份：信标自己就是个 3D 节点，不参与物理。
	if mode == "strobe":
		_build_strobe()
	else:
		_build_smoke()
	if Support.has_signal("support_arrived") and not Support.support_arrived.is_connected(_on_support_arrived):
		Support.support_arrived.connect(_on_support_arrived)
	# 落在干扰器作用范围里就直接是"哑"的：这是信号干扰器最关键的那一下手感。
	_refresh_jam()


func _process(delta: float) -> void:
	_age += delta
	if not _fading and _age > MAX_LIFE:
		begin_fade()
	# 干扰器随时可能被搓出来或被打掉，信标自己定期复查，不靠外部推。
	_jam_tick += delta
	if not _fading and _jam_tick >= JAM_CHECK_INTERVAL:
		_jam_tick = 0.0
		_refresh_jam()
	if mode != "strobe" or _fading or _light == null or _suppressed:
		return
	_phase += delta
	var t := fmod(_phase, STROBE_PERIOD)
	var lit := t < STROBE_FLASH
	var energy := STROBE_PEAK if lit else STROBE_IDLE
	_light.light_energy = energy
	if _bulb_material != null:
		_bulb_material.emission_energy_multiplier = 9.0 if lit else 0.4


## 烟柱信标：持续发射 + 一盏同色小灯。持续发烟靠 emitting 常开，
## 淡出靠把材质 alpha 拉到 0（已经在空中的粒子跟着一起淡，不会留一截断头烟）。
func _build_smoke() -> void:
	var plume := GPUParticles3D.new()
	plume.name = "BeaconSmoke"
	plume.amount = int(SMOKE_RATE * SMOKE_LIFETIME) + 8
	plume.lifetime = SMOKE_LIFETIME
	plume.one_shot = false
	plume.emitting = true
	# 预跑一段：落地那一刻烟柱就该是成型的，而不是从零开始攒。
	plume.preprocess = 1.6
	plume.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var process := ParticleProcessMaterial.new()
	process.emission_shape = ParticleProcessMaterial.EMISSION_SHAPE_SPHERE
	process.emission_sphere_radius = 0.55
	process.direction = Vector3(0, 1, 0)
	process.spread = 18.0
	process.initial_velocity_min = 1.9
	process.initial_velocity_max = 3.2
	process.gravity = Vector3(0, 0.55, 0)
	process.damping_min = 0.4
	process.damping_max = 0.9
	process.scale_min = 2.2
	process.scale_max = 3.8
	process.color = tint
	plume.process_material = process

	var quad := QuadMesh.new()
	quad.size = Vector2(3.4, 3.4)
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = SmokeTextureScript.make()
	mat.albedo_color = Color(tint.r, tint.g, tint.b, 0.82)
	mat.emission_enabled = true
	mat.emission = tint
	mat.emission_energy_multiplier = 0.55
	mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	mat.billboard_mode = BaseMaterial3D.BILLBOARD_PARTICLES
	mat.vertex_color_use_as_albedo = true
	mat.cull_mode = BaseMaterial3D.CULL_DISABLED
	quad.material = mat
	plume.draw_pass_1 = quad
	plume.visibility_aabb = AABB(Vector3(-16, -4, -16), Vector3(32, 26, 32))
	add_child(plume)
	_plume = plume
	_smoke_material = mat

	var light := OmniLight3D.new()
	light.name = "BeaconLight"
	light.light_color = tint
	light.light_energy = 1.7
	light.omni_range = 7.0
	light.shadow_enabled = false
	light.position = Vector3(0, 1.2, 0)
	add_child(light)
	_light = light


## 频闪信标：地上一个小灯罩 + 一盏会脉动的灯，绝不生成任何粒子
## ——这就是"红外频闪"和"烟标"的区别：没有烟，只有一闪一闪的点。
func _build_strobe() -> void:
	var bulb := MeshInstance3D.new()
	bulb.name = "StrobeBulb"
	var sphere := SphereMesh.new()
	sphere.radius = 0.075
	sphere.height = 0.15
	sphere.radial_segments = 8
	sphere.rings = 4
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(tint.r, tint.g, tint.b, 0.9)
	mat.emission_enabled = true
	mat.emission = tint
	mat.emission_energy_multiplier = 0.4
	mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	sphere.material = mat
	bulb.mesh = sphere
	bulb.position = Vector3(0, 0.12, 0)
	bulb.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	add_child(bulb)
	_bulb = bulb
	_bulb_material = mat

	var light := OmniLight3D.new()
	light.name = "StrobeLight"
	light.light_color = tint
	light.light_energy = STROBE_IDLE
	light.omni_range = 10.0
	light.shadow_enabled = false
	light.position = Vector3(0, 0.35, 0)
	add_child(light)
	_light = light
	_phase = 0.0


## 支援到了：先停掉"还在路上"的表现，再淡出。淡出期间信标仍然存在，
## 但不会再吸引注意力（烟只剩残迹、灯降到接近熄灭）。
func begin_fade() -> void:
	if _fading:
		return
	_fading = true
	if _plume != null and is_instance_valid(_plume):
		_plume.emitting = false
	var tween := create_tween()
	tween.set_parallel(true)
	if _smoke_material != null:
		tween.tween_property(_smoke_material, "albedo_color:a", 0.0, FADE_OUT)
	if _light != null and is_instance_valid(_light):
		tween.tween_property(_light, "light_energy", 0.0, FADE_OUT)
	if _bulb_material != null:
		tween.tween_property(_bulb_material, "emission_energy_multiplier", 0.0, FADE_OUT)
	tween.set_parallel(false)
	tween.tween_callback(queue_free)


## 干扰器压制/解除：停烟、灯灭，节点本身留着 —— 打掉干扰器当场恢复。
func _refresh_jam() -> void:
	if _fading:
		return
	var jammed: bool = JammerFieldScript.is_jammed(global_position)
	if jammed == _suppressed:
		return
	_set_suppressed(jammed)


func _set_suppressed(on: bool) -> void:
	_suppressed = on
	if _plume != null and is_instance_valid(_plume):
		_plume.emitting = not on
	if _light != null and is_instance_valid(_light):
		_light.visible = not on


## 只给自检用：信标当前是否被干扰器压着。
func is_suppressed() -> bool:
	return _suppressed


## 只给自检用：烟柱当前还在不在发烟。
func is_emitting() -> bool:
	if _suppressed:
		return false
	if mode == "strobe":
		return _light != null and is_instance_valid(_light) and _light.light_energy > 0.6
	return _plume != null and is_instance_valid(_plume) and _plume.emitting


func is_fading() -> bool:
	return _fading


func _on_support_arrived(kind: String, pos: Vector3) -> void:
	if _fading:
		return
	if kind != call_kind:
		return
	# 落点必须对得上：同一种支援可能同时在图上呼叫两次，别把别人的抵达当成自己的。
	if Vector2(global_position.x - pos.x, global_position.z - pos.z).length() > 2.5:
		return
	begin_fade()

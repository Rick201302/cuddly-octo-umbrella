class_name CharacterMaterials
extends RefCounted

## 人物材质工厂：敌人 / Boss / 第一人称手共用一套材质。
##
## 以前每个部件各自 new 一个 StandardMaterial3D，纯色、没有纹理，
## 所以塑料感很重。这里集中做三件事：
##
##   1) 三平面（uv1_triplanar）细节法线：布料织纹、皮革颗粒、金属拉丝。
##      人物网格大多没有 UV，三平面是唯一不依赖 UV 的贴图方式。
##   2) 粗糙度噪声：同一块布不同位置粗糙度不一样（磨亮的地方发亮）。
##   3) 顶点色当 AO：Blender 烘出来的顶点 AO 写进 COLOR_0，
##      开 vertex_color_use_as_albedo 之后缝里、腋下、装备夹缝会自然变暗。
##
## 所有材质都按 key 缓存：同屏十几个敌人只生成一套贴图。

static var _mat_cache: Dictionary = {}
static var _tex_cache: Dictionary = {}

## 单位长度肢体网格（Blender 里沿轴 1.0m，运行时只把 Y 缩放到实际长度）用三平面时，
## 局部坐标沿轴有 1.0、横向只有 0.12，噪声被拉成一条条螺旋「软管」条纹。
## 把沿轴的 UV 压到 0.6，横向保持 1.0，接近世界比例，条纹就消失了。
const LIMB_UV := Vector3(1.0, 0.28, 1.0)


## 程序化噪声贴图（全场共用同一张，只生成一次）。
static func _noise_tex(key: String, freq: float, octaves: int,
		bump: float, normal_map: bool) -> NoiseTexture2D:
	if _tex_cache.has(key):
		return _tex_cache[key]
	var noise := FastNoiseLite.new()
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.seed = 20260107
	noise.frequency = freq
	noise.fractal_octaves = octaves
	noise.fractal_gain = 0.55
	var tex := NoiseTexture2D.new()
	tex.width = 256
	tex.height = 256
	tex.seamless = true
	tex.generate_mipmaps = true
	tex.noise = noise
	tex.as_normal_map = normal_map
	if normal_map:
		tex.bump_strength = bump
	_tex_cache[key] = tex
	return tex


## 平纹布的经纬线高度：经线沿 Y、纬线沿 X，在交叉处交替一上一下。
## 用连续函数保证平铺无缝；不是把 Blender 的法线烘图留作唯一来源。
static func _weave_height(u: float, v: float, threads: float) -> float:
	var su := u * threads
	var sv := v * threads
	var fu := fposmod(su, 1.0)
	var fv := fposmod(sv, 1.0)
	var iu := floori(su)
	var iv := floori(sv)
	var warp := pow(sin(fu * PI), 1.2) * (0.5 + 0.5 * cos((sv + float(iu)) * PI))
	var weft := pow(sin(fv * PI), 1.2) * (0.5 + 0.5 * cos((su + float(iv) + 1.0) * PI))
	return 0.15 + 0.55 * warp + 0.45 * weft


## 运行时生成的平纹布料织纹法线（64×64，可平铺）。
## 原先的 cloth_n 只是各向同性的噪点，近看像沙纸；这里改由经/纬高度场求梯度，
## 效果不依赖 GLB 内嵌法线（那些会被运行时材质覆盖），也不依赖导入缓存。
static func cloth_normal() -> Texture2D:
	if _tex_cache.has("cloth_weave_n"):
		return _tex_cache["cloth_weave_n"] as Texture2D
	const SIZE := 64
	const THREADS := 16.0
	var height := PackedFloat32Array()
	height.resize(SIZE * SIZE)
	for y in SIZE:
		for x in SIZE:
			height[y * SIZE + x] = _weave_height(float(x) / SIZE, float(y) / SIZE, THREADS)
	var img := Image.create(SIZE, SIZE, false, Image.FORMAT_RGB8)
	const STRENGTH := 5.5
	for y in SIZE:
		for x in SIZE:
			var xl := (x + SIZE - 1) % SIZE
			var xr := (x + 1) % SIZE
			var yu := (y + SIZE - 1) % SIZE
			var yd := (y + 1) % SIZE
			var nx := (height[y * SIZE + xl] - height[y * SIZE + xr]) * STRENGTH
			var ny := (height[yu * SIZE + x] - height[yd * SIZE + x]) * STRENGTH
			var inv := 1.0 / sqrt(nx * nx + ny * ny + 1.0)
			img.set_pixel(x, y, Color(nx * inv * 0.5 + 0.5, ny * inv * 0.5 + 0.5, inv * 0.5 + 0.5))
	img.generate_mipmaps()
	var tex := ImageTexture.create_from_image(img)
	_tex_cache["cloth_weave_n"] = tex
	return tex


## 皮革 / 橡胶颗粒法线：比布粗，用于手套、靴子、护具。
static func leather_normal() -> NoiseTexture2D:
	return _noise_tex("leather_n", 0.26, 2, 0.30, true)


## 金属拉丝法线：很浅，只在边角反光上起作用。
static func metal_normal() -> NoiseTexture2D:
	return _noise_tex("metal_n", 0.62, 2, 0.18, true)


## 粗糙度噪声：灰度，用作 roughness_texture。大块、低频，
## 表现「同一块布有的地方磨亮了、有的地方还是毛的」。
static func rough_noise() -> NoiseTexture2D:
	if _tex_cache.has("rough"):
		return _tex_cache["rough"]
	var noise := FastNoiseLite.new()
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
	noise.seed = 20260107
	noise.frequency = 0.05
	noise.fractal_octaves = 2
	noise.fractal_gain = 0.55
	# 粗糙度贴图在 Godot 里是乘数：全幅 0~1 的噪声会让材质在「全镜面」和
	# 「全粗糙」之间乱跳，整块布看起来像发霉的云。这里用色阶压到 0.72~1.0。
	var ramp := Gradient.new()
	ramp.offsets = PackedFloat32Array([0.0, 1.0])
	ramp.colors = PackedColorArray([Color(0.72, 0.72, 0.72, 1.0), Color(1.0, 1.0, 1.0, 1.0)])
	var tex := NoiseTexture2D.new()
	tex.width = 256
	tex.height = 256
	tex.seamless = true
	tex.generate_mipmaps = true
	tex.noise = noise
	tex.color_ramp = ramp
	_tex_cache["rough"] = tex
	return tex


## 程序化迷彩：噪声 + 常量插值色阶，直接出几块深浅不同的斑。
## 用 NoiseTexture2D 的色阶而不是自己逐像素画，代价小一个数量级。
static func camo_texture(base: Color, key: String) -> NoiseTexture2D:
	if _tex_cache.has(key):
		return _tex_cache[key]
	var noise := FastNoiseLite.new()
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX
	noise.seed = 913371
	noise.frequency = 0.024
	noise.fractal_octaves = 3
	noise.fractal_gain = 0.6
	var ramp := Gradient.new()
	# 常量插值 = 色阶每段之间不渐变，噪声才会分成一块块的迷彩。
	# Godot 4.7 里 Gradient 的枚举常量名变了，直接用数值（0=LINEAR 1=CONSTANT）。
	ramp.set("interpolation_mode", 1)
	ramp.offsets = PackedFloat32Array([0.0, 0.40, 0.50, 0.60, 1.0])
	ramp.colors = PackedColorArray([
		base.darkened(0.34),
		base.lightened(0.07),
		base,
		base.darkened(0.16),
		base.lightened(0.07),
	])
	var tex := NoiseTexture2D.new()
	tex.width = 256
	tex.height = 256
	tex.seamless = true
	tex.generate_mipmaps = true
	tex.noise = noise
	tex.color_ramp = ramp
	_tex_cache[key] = tex
	return tex


## 组装一个带三平面细节的材质。
## vertex_ao: 开 vertex_color_use_as_albedo（网格必须有 COLOR_0，否则会变黑）。
static func _make(key: String, albedo: Color, metallic: float, roughness: float,
		normal_tex: Texture2D, normal_scale: float, rough_var: float,
		triplanar_scale: float, vertex_ao: bool, emissive: float,
		uv_scale: Vector3 = Vector3.ONE) -> StandardMaterial3D:
	if _mat_cache.has(key):
		return _mat_cache[key]
	var mat := StandardMaterial3D.new()
	mat.albedo_color = albedo
	mat.metallic = metallic
	mat.roughness = roughness
	if normal_tex != null:
		mat.normal_enabled = true
		mat.normal_texture = normal_tex
		mat.normal_scale = normal_scale
	if rough_var > 0.0:
		mat.roughness_texture = rough_noise()
		mat.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_RED
		mat.roughness = clampf(roughness + rough_var * 0.5, 0.05, 1.0)
	if triplanar_scale > 0.0:
		mat.uv1_triplanar = true
		mat.uv1_triplanar_sharpness = 1.4
		mat.uv1_scale = uv_scale * triplanar_scale
	if vertex_ao:
		mat.vertex_color_use_as_albedo = true
	if emissive > 0.0:
		mat.emission_enabled = true
		mat.emission = albedo
		mat.emission_energy_multiplier = emissive
	_mat_cache[key] = mat
	return mat


## 制服：程序化迷彩 + 布料织纹。
static func uniform(color: Color, vertex_ao: bool = false) -> StandardMaterial3D:
	var key := "uniform_%s_%s" % [str(color), str(vertex_ao)]
	if _mat_cache.has(key):
		return _mat_cache[key]
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(1, 1, 1)
	mat.albedo_texture = camo_texture(color, "camo_%s" % str(color))
	mat.metallic = 0.0
	mat.roughness = 0.92
	mat.normal_enabled = true
	mat.normal_texture = cloth_normal()
	mat.normal_scale = 0.28
	mat.roughness_texture = rough_noise()
	mat.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_RED
	mat.uv1_triplanar = true
	mat.uv1_triplanar_sharpness = 1.4
	mat.uv1_scale = Vector3(1.25, 1.25, 1.25)
	if vertex_ao:
		mat.vertex_color_use_as_albedo = true
	_mat_cache[key] = mat
	return mat


## 战术装具：耐磨尼龙，比制服紧实。
static func gear(color: Color, vertex_ao: bool = false) -> StandardMaterial3D:
	return _make("gear_%s_%s" % [str(color), str(vertex_ao)], color, 0.05, 0.68,
		cloth_normal(), 0.26, 0.22, 1.1, vertex_ao, 0.0)


## 皮肤：几乎不反光，只有一层很浅的起伏。
static func skin(vertex_ao: bool = false) -> StandardMaterial3D:
	return _make("skin_%s" % str(vertex_ao), Color(0.55, 0.42, 0.34), 0.0, 0.62,
		leather_normal(), 0.18, 0.10, 2.2, vertex_ao, 0.0)


## 靴子：粗糙皮革。
static func boot(vertex_ao: bool = false) -> StandardMaterial3D:
	return _make("boot_%s" % str(vertex_ao), Color(0.075, 0.070, 0.065), 0.05, 0.82,
		leather_normal(), 0.45, 0.20, 1.6, vertex_ao, 0.0)


## 护目镜片：深色玻璃，强反射。
static func goggle() -> StandardMaterial3D:
	return _make("goggle", Color(0.03, 0.035, 0.04), 0.85, 0.10,
		null, 0.0, 0.0, 0.0, false, 0.0)


## 金属件：枪械挂具、护具扣具。
static func metal() -> StandardMaterial3D:
	return _make("metal", Color(0.12, 0.12, 0.13), 0.72, 0.38,
		metal_normal(), 0.24, 0.16, 1.8, false, 0.0)


## 第一人称手套：深色战术手套，掌面加一层细纹。
static func glove(emissive: float = 0.0, vertex_ao: bool = false) -> StandardMaterial3D:
	var key := "glove_%s_%s" % [str(emissive), str(vertex_ao)]
	return _make(key, Color(0.150, 0.140, 0.128), 0.0, 0.72,
		leather_normal(), 0.55, 0.24, 3.0, vertex_ao, emissive)


## 手套护具垫（指关节）：更硬更亮。
static func glove_pad(emissive: float = 0.0, vertex_ao: bool = false) -> StandardMaterial3D:
	var key := "glove_pad_%s_%s" % [str(emissive), str(vertex_ao)]
	return _make(key, Color(0.090, 0.085, 0.080), 0.08, 0.45,
		leather_normal(), 0.32, 0.14, 3.4, vertex_ao, emissive)


## 手套魔术贴 / 缝线：浅灰，粗糙。
static func glove_strap(emissive: float = 0.0, vertex_ao: bool = false) -> StandardMaterial3D:
	var key := "glove_strap_%s_%s" % [str(emissive), str(vertex_ao)]
	return _make(key, Color(0.26, 0.25, 0.23), 0.0, 0.88,
		cloth_normal(), 0.22, 0.18, 4.0, vertex_ao, emissive)


## 袖子：作战服布料。
static func sleeve(emissive: float = 0.0, vertex_ao: bool = false) -> StandardMaterial3D:
	var key := "sleeve_%s_%s" % [str(emissive), str(vertex_ao)]
	return _make(key, Color(0.100, 0.105, 0.098), 0.0, 0.93,
		cloth_normal(), 0.26, 0.20, 1.8, vertex_ao, emissive, LIMB_UV)


## 袖子/四肢：和制服同色系但没有迷彩花纹。
## 迷彩贴到圆柱形的手臂上会变成一圈圈条纹，非常出戏，袖子必须用纯色。
static func sleeve_tinted(color: Color, vertex_ao: bool = false,
		emissive: float = 0.0) -> StandardMaterial3D:
	var key := "sleeve_t_%s_%s_%s" % [str(color), str(vertex_ao), str(emissive)]
	return _make(key, color.darkened(0.42), 0.0, 0.93,
		cloth_normal(), 0.26, 0.20, 1.8, vertex_ao, emissive, LIMB_UV)


## Boss 内衬作战服：深灰绿，比制服更硬。
static func boss_cloth(vertex_ao: bool = false) -> StandardMaterial3D:
	return _make("boss_cloth_%s" % str(vertex_ao), Color(0.085, 0.088, 0.080), 0.0, 0.92,
		cloth_normal(), 0.26, 0.20, 1.6, vertex_ao, 0.0)


## Boss 手臂：单位长度网格，三平面 UV 要压轴向，否则会变成波纹软管。
static func boss_cloth_limb(vertex_ao: bool = false) -> StandardMaterial3D:
	return _make("boss_cloth_limb_%s" % str(vertex_ao), Color(0.085, 0.088, 0.080), 0.0, 0.92,
		cloth_normal(), 0.26, 0.20, 1.6, vertex_ao, 0.0, LIMB_UV)


## Boss 装甲主板：哑黑 composites 板。
static func boss_plate() -> StandardMaterial3D:
	return _make("boss_plate", Color(0.045, 0.045, 0.050), 0.22, 0.58,
		metal_normal(), 0.24, 0.22, 1.2, false, 0.0)


## Boss 方格面板：比主板亮一档，分块才看得出来。
static func boss_panel() -> StandardMaterial3D:
	return _make("boss_panel", Color(0.105, 0.105, 0.115), 0.30, 0.50,
		metal_normal(), 0.26, 0.20, 1.4, false, 0.0)


## Boss 面罩橡胶 / 滤罐。
static func boss_mask() -> StandardMaterial3D:
	return _make("boss_mask", Color(0.025, 0.025, 0.028), 0.0, 0.70,
		leather_normal(), 0.24, 0.14, 2.4, false, 0.0)


## Boss 镜片 / 观察窗。
static func boss_lens() -> StandardMaterial3D:
	return _make("boss_lens", Color(0.30, 0.035, 0.020), 0.55, 0.14,
		null, 0.0, 0.0, 0.0, false, 0.0)


## 终局 Boss 的熔红发光体（六眼、胸核、獠牙槽）：暗场里的唯一光源。
static func boss_accent() -> StandardMaterial3D:
	return _make("boss_accent", Color(0.62, 0.035, 0.018), 0.10, 0.35,
		null, 0.0, 0.0, 0.0, false, 2.2)

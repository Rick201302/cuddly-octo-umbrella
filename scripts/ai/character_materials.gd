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

# ============================================================ 拟真皮肤 / 眼牙材质
## 暗影小队与终局 Boss 的面部材质：运行时生成可平铺的色斑贴图、毛孔法线与血丝眼白，
## 不依赖 GLB 内嵌贴图（GLB 里的材质会被这里按槽位覆写）。

## 整数哈希 → 0..1（确定性，保证每次进游戏贴图一致）。
static func _hash01(x: int, y: int, seed: int) -> float:
	var n := (x * 374761393 + y * 668265263 + seed * 1442695041) & 0x7fffffff
	n = ((n ^ (n >> 13)) * 1274126177) & 0x7fffffff
	n = (n ^ (n >> 16)) & 0x7fffffff
	return float(n) / 2147483647.0


## 可平铺的 2D 值噪声，u/v ∈ [0,1)，freq 为整数周期。返回 -1..1。
static func _vnoise2(u: float, v: float, freq: int, seed: int) -> float:
	var x := fposmod(u, 1.0) * freq
	var y := fposmod(v, 1.0) * freq
	var x0 := floori(x)
	var y0 := floori(y)
	var tx := x - x0
	var ty := y - y0
	tx = tx * tx * (3.0 - 2.0 * tx)
	ty = ty * ty * (3.0 - 2.0 * ty)
	var xa := posmod(x0, freq)
	var xb := posmod(x0 + 1, freq)
	var ya := posmod(y0, freq)
	var yb := posmod(y0 + 1, freq)
	var a := _hash01(xa, ya, seed)
	var b := _hash01(xb, ya, seed)
	var c := _hash01(xa, yb, seed)
	var d := _hash01(xb, yb, seed)
	return lerpf(lerpf(a, b, tx), lerpf(c, d, tx), ty) * 2.0 - 1.0


static func _fbm2(u: float, v: float, freq: int, octaves: int, seed: int, gain: float = 0.5) -> float:
	var total := 0.0
	var amp := 1.0
	var norm := 0.0
	for i in octaves:
		total += _vnoise2(u, v, freq << i, seed + i * 17) * amp
		norm += amp
		amp *= gain
	return total / maxf(norm, 0.0001)


## 皮肤综合贴图：大块血色/淤色斑驳 + 细毛孔明暗 + 稀疏雀斑。256×256，可无缝平铺。
static func skin_texture(key: String, base: Color, pale: bool) -> ImageTexture:
	var ck := "skin_tex_" + key
	if _tex_cache.has(ck):
		return _tex_cache[ck] as ImageTexture
	const SIZE := 256
	var img := Image.create(SIZE, SIZE, false, Image.FORMAT_RGB8)
	var dark := Color(base.r * 0.74, base.g * 0.72, base.b * 0.70)
	var light := Color(minf(base.r * 1.11, 1.0), minf(base.g * 1.10, 1.0), minf(base.b * 1.08, 1.0))
	var warm := Color(base.r * 1.10, base.g * 0.80, base.b * 0.74)
	var cool := Color(base.r * 0.80, base.g * 0.86, base.b * 0.90)
	for y in SIZE:
		var v := float(y) / SIZE
		for x in SIZE:
			var u := float(x) / SIZE
			var n_big := _fbm2(u, v, 3, 3, 4101, 0.55)
			var n_mid := _fbm2(u, v, 7, 2, 5237, 0.55)
			var n_pore := _fbm2(u, v, 40, 2, 6619, 0.5)
			var n_spot := _vnoise2(u, v, 72, 7307)
			var col := base
			if n_big >= 0.0:
				col = col.lerp(light, clampf(n_big * 0.62, 0.0, 0.55))
			else:
				col = col.lerp(dark, clampf(-n_big * 0.72, 0.0, 0.55))
			if pale:
				col = col.lerp(cool, clampf(n_mid * 0.55 + 0.18, 0.0, 0.55) * 0.86)
				col = col.lerp(warm, clampf(-n_mid * 0.5, 0.0, 0.4) * 0.28)
			else:
				col = col.lerp(warm, clampf(n_mid * 0.55 + 0.16, 0.0, 0.5) * 0.24)
				col = col.lerp(cool, clampf(-n_mid * 0.45, 0.0, 0.4) * 0.14)
			# 细毛孔：一明一暗的微对比（压低幅度，避免橘皮脸）
			if n_pore >= 0.0:
				col = col.lightened(n_pore * 0.028)
			else:
				col = col.darkened(-n_pore * 0.045)
			# 雀斑 / 老年斑 / 污点：稀疏小点，别盖满整张脸
			if n_spot > 0.82:
				col = col.darkened((n_spot - 0.82) * 0.38)
			elif n_spot < -0.88:
				col = col.darkened((-n_spot - 0.88) * 0.24)
			img.set_pixel(x, y, Color(clampf(col.r, 0.0, 1.0), clampf(col.g, 0.0, 1.0), clampf(col.b, 0.0, 1.0)))
	img.generate_mipmaps()
	var tex := ImageTexture.create_from_image(img)
	_tex_cache[ck] = tex
	return tex


## 毛孔/细纹法线：128×128 高度场求中心差分。
static func skin_pore_normal() -> ImageTexture:
	if _tex_cache.has("skin_pore_n"):
		return _tex_cache["skin_pore_n"] as ImageTexture
	const SIZE := 128
	var height := PackedFloat32Array()
	height.resize(SIZE * SIZE)
	for y in SIZE:
		var v := float(y) / SIZE
		for x in SIZE:
			var u := float(x) / SIZE
			height[y * SIZE + x] = _fbm2(u, v, 24, 2, 8101, 0.55) * 0.62 + _vnoise2(u, v, 56, 9203) * 0.38
	var img := Image.create(SIZE, SIZE, false, Image.FORMAT_RGB8)
	const STRENGTH := 2.1
	for y in SIZE:
		var yu := posmod(y - 1, SIZE)
		var yd := posmod(y + 1, SIZE)
		for x in SIZE:
			var xl := posmod(x - 1, SIZE)
			var xr := posmod(x + 1, SIZE)
			var nx := (height[y * SIZE + xl] - height[y * SIZE + xr]) * STRENGTH
			var ny := (height[yu * SIZE + x] - height[yd * SIZE + x]) * STRENGTH
			var inv := 1.0 / sqrt(nx * nx + ny * ny + 1.0)
			img.set_pixel(x, y, Color(nx * inv * 0.5 + 0.5, ny * inv * 0.5 + 0.5, inv * 0.5 + 0.5))
	img.generate_mipmaps()
	var tex := ImageTexture.create_from_image(img)
	_tex_cache["skin_pore_n"] = tex
	return tex


## 眼白贴图：泛黄/泛红基底 + 血丝网。
static func eye_texture(key: String, sclera: Color, redness: float, vein: Color) -> ImageTexture:
	var ck := "eye_tex_" + key
	if _tex_cache.has(ck):
		return _tex_cache[ck] as ImageTexture
	const SIZE := 160
	var img := Image.create(SIZE, SIZE, false, Image.FORMAT_RGB8)
	for y in SIZE:
		var v := float(y) / SIZE
		for x in SIZE:
			var u := float(x) / SIZE
			var n_base := _fbm2(u, v, 3, 2, 11213, 0.55)
			var col := sclera.lerp(sclera.darkened(0.17), clampf(n_base * 0.5 + 0.25, 0.0, 1.0))
			# 脊状噪声的过零点形成细长分叉血丝
			var r1 := absf(_fbm2(u, v, 4, 2, 12289, 0.55))
			var r2 := absf(_fbm2(u, v, 7, 2, 13327, 0.55))
			var v1 := clampf(1.0 - r1 * 22.0, 0.0, 1.0)
			var v2 := clampf(1.0 - r2 * 30.0, 0.0, 1.0) * 0.55
			var vein_a := clampf(maxf(v1, v2) * redness, 0.0, 0.85)
			col = col.lerp(vein, vein_a)
			img.set_pixel(x, y, Color(clampf(col.r, 0.0, 1.0), clampf(col.g, 0.0, 1.0), clampf(col.b, 0.0, 1.0)))
	img.generate_mipmaps()
	var tex := ImageTexture.create_from_image(img)
	_tex_cache[ck] = tex
	return tex


static func _skin_material(key: String, base: Color, pale: bool, vertex_ao: bool,
		roughness: float = 0.72, pore_scale: float = 11.0) -> StandardMaterial3D:
	if _mat_cache.has(key):
		return _mat_cache[key]
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(1, 1, 1)
	mat.albedo_texture = skin_texture(key, base, pale)
	mat.metallic = 0.0
	mat.metallic_specular = 0.42
	mat.roughness = roughness
	mat.roughness_texture = rough_noise()
	mat.roughness_texture_channel = BaseMaterial3D.TEXTURE_CHANNEL_RED
	mat.normal_enabled = true
	mat.normal_texture = skin_pore_normal()
	mat.normal_scale = 0.32 if pale else 0.20
	mat.uv1_triplanar = true
	mat.uv1_triplanar_sharpness = 1.6
	mat.uv1_scale = Vector3(pore_scale, pore_scale, pore_scale)
	if vertex_ao:
		mat.vertex_color_use_as_albedo = true
	_mat_cache[key] = mat
	return mat


## 暗影小队：风霜感小麦色人皮，真正露出的上半脸。
static func shadow_skin(vertex_ao: bool = false) -> StandardMaterial3D:
	return _skin_material("shadow_skin_%s" % str(vertex_ao), Color(0.43, 0.32, 0.25), false, vertex_ao, 0.74, 17.0)


static func shadow_eye() -> StandardMaterial3D:
	if _mat_cache.has("shadow_eye"):
		return _mat_cache["shadow_eye"]
	var mat := _make("shadow_eye", Color(1, 1, 1), 0.0, 0.16, null, 0.0, 0.0, 0.0, false, 0.0)
	mat.albedo_texture = eye_texture("shadow", Color(0.80, 0.76, 0.70), 0.38, Color(0.56, 0.14, 0.11))
	mat.uv1_triplanar = true
	mat.uv1_triplanar_sharpness = 1.6
	mat.uv1_scale = Vector3(38.0, 38.0, 38.0)
	return mat


static func shadow_iris() -> StandardMaterial3D:
	return _make("shadow_iris", Color(0.27, 0.14, 0.050), 0.0, 0.15, null, 0.0, 0.0, 0.0, false, 0.0)


static func shadow_pupil() -> StandardMaterial3D:
	return _make("shadow_pupil", Color(0.010, 0.008, 0.007), 0.0, 0.12, null, 0.0, 0.0, 0.0, false, 0.0)


static func shadow_brow() -> StandardMaterial3D:
	return _make("shadow_brow", Color(0.040, 0.032, 0.025), 0.0, 0.94, leather_normal(), 0.25, 0.10, 12.0, false, 0.0)


static func shadow_scar() -> StandardMaterial3D:
	return _make("shadow_scar", Color(0.58, 0.35, 0.30), 0.0, 0.50, skin_pore_normal(), 0.35, 0.12, 14.0, false, 0.0)


## 暗影小队装备上的暗红微光：胸核红菱形、护目镜缝隙。比 Boss 弱一档。
static func shadow_accent() -> StandardMaterial3D:
	return _make("shadow_accent", Color(0.55, 0.028, 0.016), 0.12, 0.35, null, 0.0, 0.0, 0.0, false, 1.55)


## 终局 Boss：病态苍灰的人皮，血管淤斑更重、更干。
static func boss_skin(vertex_ao: bool = false) -> StandardMaterial3D:
	return _skin_material("boss_skin_%s" % str(vertex_ao), Color(0.55, 0.51, 0.465), true, vertex_ao, 0.80, 15.0)


static func boss_eye() -> StandardMaterial3D:
	if _mat_cache.has("boss_eye"):
		return _mat_cache["boss_eye"]
	var mat := _make("boss_eye", Color(1, 1, 1), 0.0, 0.14, null, 0.0, 0.0, 0.0, false, 0.0)
	mat.albedo_texture = eye_texture("boss", Color(0.66, 0.59, 0.43), 0.72, Color(0.50, 0.075, 0.055))
	mat.uv1_triplanar = true
	mat.uv1_triplanar_sharpness = 1.6
	mat.uv1_scale = Vector3(42.0, 42.0, 42.0)
	return mat


static func boss_iris() -> StandardMaterial3D:
	return _make("boss_iris", Color(0.92, 0.065, 0.020), 0.0, 0.20, null, 0.0, 0.0, 0.0, false, 2.4)


static func boss_teeth() -> StandardMaterial3D:
	return _make("boss_teeth", Color(0.64, 0.56, 0.37), 0.0, 0.40, leather_normal(), 0.28, 0.18, 10.0, true, 0.0)


static func boss_gum() -> StandardMaterial3D:
	return _make("boss_gum", Color(0.30, 0.045, 0.040), 0.0, 0.34, leather_normal(), 0.26, 0.12, 9.0, true, 0.0)


static func boss_socket() -> StandardMaterial3D:
	return _make("boss_socket", Color(0.030, 0.014, 0.012), 0.0, 0.74, leather_normal(), 0.30, 0.10, 7.0, false, 0.0)


static func boss_scar() -> StandardMaterial3D:
	return _make("boss_scar", Color(0.52, 0.32, 0.28), 0.0, 0.48, skin_pore_normal(), 0.42, 0.14, 9.0, true, 0.0)

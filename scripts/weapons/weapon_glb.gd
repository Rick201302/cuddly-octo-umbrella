class_name WeaponGlb
extends RefCounted

## Blender 生成的枪械 GLB 装载器（tools/blender/gen_weapons.py 产出）。
##
## 一把枪一个 GLB，里面除了固定件 Base，还把每个配件各建了一个节点：
##   Mag_<id> / Muzzle_<id> / Stock_<id> / Grip_<id>
## 这里按当前装备的配件挑出对应节点显示、其余释放，于是"装了什么配件，模型就变成什么样"。
##
## 对外契约与程序化模型一致：
##   · 弹匣单独做成名为 "Mag" 的 MeshInstance3D（换弹动画要移动/淡出它），meta base_y = 0；
##   · 握点与枪口位置由 GLB 里的空物体给出（Anchor_* / MuzzleTip_*）；
##   · 材质按名字统一覆盖（GLB 只带材质名，颜色与细节贴图都在这里做）。
##
## 坐标与脚本里写的一致：x 右、y 上、z 朝后，枪口在 -z。

const DIR := "res://assets/weapons/"
const SLOTS := ["mag", "muzzle", "stock", "grip"]

static var _scenes: Dictionary = {}
static var _mats: Dictionary = {}
static var _noise_normal: NoiseTexture2D
static var _noise_rough: NoiseTexture2D


static func available(id: String) -> bool:
	return id != "" and ResourceLoader.exists(DIR + id + ".glb")


## 没有指定配件时用什么：特殊武器锁死在 WeaponDefs.special_attachments()，
## 其余按原厂件（弹匣/枪托 standard，枪口与握把 none）。
static func default_attachment(def: WeaponDef, slot: String) -> String:
	var special: Dictionary = WeaponDefs.special_attachments(def.id)
	if special.has(slot):
		return String(special[slot])
	match slot:
		"mag":
			return "standard"
		"stock":
			return "standard"
		"muzzle", "grip":
			return "none"
	return ""


## 返回 {root, muzzle, grip_rear, grip_front, optic}；GLB 缺失时返回空字典。
static func build(def: WeaponDef, attachments: Dictionary = {}) -> Dictionary:
	if not available(def.id):
		return {}
	var scene := load(DIR + def.id + ".glb") as PackedScene
	if scene == null:
		return {}
	var inst := scene.instantiate() as Node3D
	if inst == null:
		return {}

	var anchors: Dictionary = {}
	var variants: Dictionary = {}
	for slot in SLOTS:
		variants[slot] = {}
	for node in inst.find_children("*", "Node3D", true, false):
		var nm := String(node.name)
		var lower := nm.to_lower()
		if lower.begins_with("anchor_") or lower.begins_with("muzzletip_"):
			anchors[nm] = (node as Node3D).position
			continue
		for slot in SLOTS:
			if lower.begins_with(slot + "_"):
				variants[slot][nm.substr(slot.length() + 1)] = node
				break

	var chosen: Dictionary = {}
	for slot in SLOTS:
		var want := String(attachments.get(slot, ""))
		if want == "":
			want = default_attachment(def, slot)
		var group: Dictionary = variants[slot]
		var pick: Node3D = null
		for vid: String in group:
			if vid.to_lower() == want.to_lower():
				pick = group[vid]
				break
		# 这把枪没有做这个配件的模型（比如手枪不装弹鼓）：退回原厂件，
		# 原厂件也没有就整槽不装，绝不让模型缺一块。
		if pick == null and not group.is_empty():
			var fallback := default_attachment(def, slot)
			for vid: String in group:
				if vid.to_lower() == fallback.to_lower():
					pick = group[vid]
					break
		chosen[slot] = pick
		for vid: String in group:
			var node: Node3D = group[vid]
			if node != pick:
				node.get_parent().remove_child(node)
				node.free()

	# 弹匣：控制器按名字取 "Mag" 这个 MeshInstance3D，并按 meta base_y 归位。
	var mag_src := chosen["mag"] as MeshInstance3D
	if mag_src != null:
		var mag := MeshInstance3D.new()
		mag.name = "Mag"
		mag.mesh = mag_src.mesh
		_apply_materials(mag)
		mag.set_meta("base_y", 0.0)
		mag_src.get_parent().remove_child(mag_src)
		mag_src.free()
		inst.add_child(mag)
	# 源节点已经释放，后面按槽位套材质时不能再碰它。
	chosen["mag"] = null

	# 固定件与选中的配件变体都换成统一的材质（GLB 只带材质名）。
	for node in inst.find_children("*", "MeshInstance3D", true, false):
		_apply_materials(node as MeshInstance3D)

	var muzzle_id := String(attachments.get("muzzle", ""))
	if muzzle_id == "":
		muzzle_id = default_attachment(def, "muzzle")
	var tip := Vector3.ZERO
	for key: String in anchors:
		if key.to_lower() == ("muzzletip_" + muzzle_id).to_lower():
			tip = anchors[key]
	if tip == Vector3.ZERO:
		tip = _anchor(anchors, "Anchor_Muzzle", Vector3(0.0, 0.016, -0.55))

	var front := _anchor(anchors, "Anchor_GripFront", Vector3(0.0, -0.04, -0.26))
	# 左手握点取护木底面：握点前后 3cm、左右 1.2cm 内最低的顶点。
	# 旧模型的 Anchor_GripFront 是给老手写的"掌心位置"，比护木底面低 2-3cm，
	# 新手模型按掌心贴护木底面摆，再用它就会悬空。
	var low := INF
	for node in inst.find_children("Base", "MeshInstance3D", true, false):
		var base := node as MeshInstance3D
		if base.mesh == null:
			continue
		for s in base.mesh.get_surface_count():
			var verts: PackedVector3Array = base.mesh.surface_get_arrays(s)[Mesh.ARRAY_VERTEX]
			for v in verts:
				if absf(v.x) <= 0.012 and absf(v.z - front.z) <= 0.03:
					low = minf(low, v.y)
	if low < INF:
		front.y = low

	return {
		"root": inst,
		"muzzle": tip,
		"grip_rear": _anchor(anchors, "Anchor_GripRear", Vector3(0.0, -0.09, 0.10)),
		"grip_front": front,
		"optic": _anchor(anchors, "Anchor_Optic", Vector3(0.0, 0.051, -0.05)),
	}


static func _anchor(anchors: Dictionary, key: String, fallback: Vector3) -> Vector3:
	for k: String in anchors:
		if k.to_lower() == key.to_lower():
			return anchors[k]
	return fallback


static func _apply_materials(mi: MeshInstance3D) -> void:
	if mi.mesh == null:
		return
	for i in mi.mesh.get_surface_count():
		var src := mi.mesh.surface_get_material(i)
		var mname := src.resource_name if src != null else ""
		mi.set_surface_override_material(i, _mat(mname))


## 细节噪声：三平面投影，不需要 UV。金属/聚合物的喷砂与注塑颗粒都靠它。
static func _noise_normal_tex() -> NoiseTexture2D:
	if _noise_normal == null:
		var n := FastNoiseLite.new()
		n.noise_type = FastNoiseLite.TYPE_SIMPLEX_SMOOTH
		n.frequency = 0.045
		n.fractal_octaves = 3
		_noise_normal = NoiseTexture2D.new()
		_noise_normal.width = 256
		_noise_normal.height = 256
		_noise_normal.seamless = true
		_noise_normal.as_normal_map = true
		_noise_normal.bump_strength = 5.0
		_noise_normal.noise = n
	return _noise_normal


static func _noise_rough_tex() -> NoiseTexture2D:
	if _noise_rough == null:
		var n := FastNoiseLite.new()
		n.noise_type = FastNoiseLite.TYPE_CELLULAR
		n.frequency = 0.02
		n.fractal_octaves = 2
		var ramp := Gradient.new()
		ramp.set_color(0, Color(0.62, 0.62, 0.62))
		ramp.set_color(1, Color(1.0, 1.0, 1.0))
		_noise_rough = NoiseTexture2D.new()
		_noise_rough.width = 256
		_noise_rough.height = 256
		_noise_rough.seamless = true
		_noise_rough.color_ramp = ramp
		_noise_rough.noise = n
	return _noise_rough


## 三把特殊枪的皮肤着色器。
## 花纹按模型空间坐标生成（GLB 没有 UV）：用模型法线挑投影平面，侧面沿枪身方向展开。
##   pattern 0 = 破晓（靛蓝→绛紫→熔金渐变 + 六边形网格）
##   pattern 1 = 猎手（虎纹迷彩）
##   pattern 2 = 寒鸦（鸦羽鳞片 + 冷光边缘）
const SKIN_SHADER := """
shader_type spatial;
render_mode cull_back, diffuse_burley, specular_schlick_ggx;

uniform int pattern = 0;

varying vec3 mpos;
varying vec3 mnorm;

float hash21(vec2 p) {
	p = fract(p * vec2(123.34, 456.21));
	p += dot(p, p + 45.32);
	return fract(p.x * p.y);
}

float vnoise(vec2 p) {
	vec2 i = floor(p);
	vec2 f = fract(p);
	f = f * f * (3.0 - 2.0 * f);
	float a = hash21(i);
	float b = hash21(i + vec2(1.0, 0.0));
	float c = hash21(i + vec2(0.0, 1.0));
	float d = hash21(i + vec2(1.0, 1.0));
	return mix(mix(a, b, f.x), mix(c, d, f.x), f.y);
}

float fbm(vec2 p) {
	float v = 0.0;
	float a = 0.5;
	for (int i = 0; i < 4; i++) {
		v += a * vnoise(p);
		p = p * 2.03 + vec2(11.7, 5.3);
		a *= 0.5;
	}
	return v;
}

// 到最近六边形格边的距离（0 = 在格线上）
float hex_edge(vec2 p) {
	const vec2 s = vec2(1.0, 1.7320508);
	vec2 a = mod(p, s) - s * 0.5;
	vec2 b = mod(p - s * 0.5, s) - s * 0.5;
	vec2 g = dot(a, a) < dot(b, b) ? a : b;
	g = abs(g);
	return 0.5 - max(dot(g, s * 0.5), g.x);
}

// 错位排布的鳞片：上层压下层，返回到本鳞片边缘的距离
float scallop(vec2 p, out vec2 id) {
	float win_d = 10.0;
	vec2 win_id = vec2(-999.0, -999.0);
	float base = floor(p.y);
	for (int j = -1; j <= 1; j++) {
		float row = base + float(j);
		float ox = mod(row, 2.0) * 0.5;
		float cx = floor(p.x - ox) + 0.5 + ox;
		vec2 c = vec2(cx, row + 0.5);
		float d = length(p - c);
		if (d < 0.75 && row > win_id.y) {
			win_d = d;
			win_id = vec2(floor(p.x - ox), row);
		}
	}
	id = win_id;
	return 0.75 - win_d;
}

void vertex() {
	mpos = VERTEX;
	mnorm = NORMAL;
}

void fragment() {
	vec3 an = abs(mnorm);
	vec2 uv;
	if (an.x >= an.y && an.x >= an.z) {
		uv = mpos.zy;
	} else if (an.y >= an.z) {
		uv = mpos.xz;
	} else {
		uv = mpos.xy;
	}
	float micro = vnoise(uv * 900.0);
	vec3 col = vec3(0.2);
	float metal = 0.3;
	float rough = 0.5;
	vec3 emit = vec3(0.0);

	if (pattern == 0) {
		// 破晓：枪托靛蓝 → 机匣绛紫 → 枪口熔金，六边形网格越靠近枪口越亮
		float t = clamp((0.36 - mpos.z) / 0.90, 0.0, 1.0);
		vec3 c0 = vec3(0.030, 0.040, 0.080);
		vec3 c1 = vec3(0.260, 0.060, 0.150);
		vec3 c2 = vec3(0.900, 0.400, 0.080);
		vec3 c3 = vec3(1.000, 0.780, 0.320);
		col = mix(c0, c1, smoothstep(0.0, 0.42, t));
		col = mix(col, c2, smoothstep(0.34, 0.78, t));
		col = mix(col, c3, smoothstep(0.78, 1.0, t));
		float he = hex_edge(uv * 85.0);
		float line = 1.0 - smoothstep(0.02, 0.09, he);
		float cell = smoothstep(0.09, 0.30, he);
		col *= mix(0.72, 1.0, cell);
		float glow = smoothstep(0.15, 0.95, t);
		vec3 gold = vec3(1.0, 0.72, 0.30);
		col = mix(col, gold, line * (0.18 + 0.62 * glow));
		float ray = sin((uv.x * 0.6 + uv.y) * 420.0);
		float ray_m = smoothstep(0.92, 1.0, ray) * smoothstep(0.30, 0.85, t);
		col = mix(col, vec3(1.0, 0.86, 0.55), ray_m * 0.5);
		emit = gold * line * glow * 0.30 + vec3(1.0, 0.5, 0.12) * ray_m * 0.15;
		metal = mix(0.18, 0.55, t);
		rough = mix(0.52, 0.30, t);
	} else if (pattern == 1) {
		// 猎手：虎纹迷彩，墨绿底 + 苔绿带 + 骨色斑块 + 琥珀细纹
		float n = fbm(vec2(uv.x * 9.0, uv.y * 24.0) + vec2(3.7, 1.3));
		float ph = uv.y * 68.0 + n * 13.0 + uv.x * 9.0;
		float band = smoothstep(-0.20, 0.30, sin(ph));
		vec3 dark = vec3(0.026, 0.034, 0.028);
		vec3 moss = vec3(0.082, 0.112, 0.060);
		vec3 bone = vec3(0.230, 0.205, 0.130);
		col = mix(dark, moss, band);
		float blotch = smoothstep(0.55, 0.75, fbm(uv * 16.0 + vec2(9.1, 4.4)));
		col = mix(col, bone, blotch * band * 0.45);
		float thin = smoothstep(0.90, 0.99, sin(ph + 1.25));
		col = mix(col, vec3(0.520, 0.240, 0.045), thin * 0.45);
		metal = 0.10;
		rough = 0.58;
	} else {
		// 寒鸦：鸦羽鳞片，深蓝黑底 + 蓝紫虹彩 + 冷光边缘
		vec2 id;
		float e = scallop(uv * 52.0, id);
		float rnd = hash21(id);
		vec3 deep = vec3(0.013, 0.018, 0.036);
		vec3 blue = vec3(0.060, 0.190, 0.360);
		vec3 violet = vec3(0.210, 0.095, 0.380);
		vec3 tint = mix(blue, violet, rnd);
		float body = smoothstep(0.0, 0.45, e);
		col = mix(deep, tint, body * 0.60);
		float ox = mod(id.y, 2.0) * 0.5;
		float lx = fract(uv.x * 52.0 - ox) - 0.5;
		float shaft = 1.0 - smoothstep(0.0, 0.05, abs(lx));
		col = mix(col, tint * 1.6, shaft * body * 0.20);
		float rim = 1.0 - smoothstep(0.0, 0.085, e);
		col = mix(col, vec3(0.400, 0.780, 1.000), rim * 0.52);
		emit = vec3(0.100, 0.380, 0.600) * rim * 0.38 + tint * 0.02;
		metal = 0.50;
		rough = 0.34;
	}

	ALBEDO = col;
	METALLIC = metal;
	ROUGHNESS = clamp(rough + (micro - 0.5) * 0.14, 0.05, 1.0);
	EMISSION = emit;
}
"""

static var _skin_shader: Shader


static func _skin_material(mname: String) -> ShaderMaterial:
	if _skin_shader == null:
		_skin_shader = Shader.new()
		_skin_shader.code = SKIN_SHADER
	var m := ShaderMaterial.new()
	m.shader = _skin_shader
	match mname:
		"skin_dawn":
			m.set_shader_parameter("pattern", 0)
		"skin_hunter":
			m.set_shader_parameter("pattern", 1)
		"skin_crow":
			m.set_shader_parameter("pattern", 2)
	return m

static func _mat(mname: String) -> Material:
	if _mats.has(mname):
		return _mats[mname]
	if mname.begins_with("skin_"):
		var skin := _skin_material(mname)
		_mats[mname] = skin
		return skin
	var m := StandardMaterial3D.new()
	var grain := 0.0        # 法线细节强度
	var rough_var := 0.0    # 粗糙度扰动强度
	var scale := 18.0
	match mname:
		"steel":
			m.albedo_color = Color(0.185, 0.190, 0.198)
			m.metallic = 0.32
			m.roughness = 0.46
			grain = 0.22
			rough_var = 1.0
			scale = 22.0
		"steel_dark":
			m.albedo_color = Color(0.098, 0.100, 0.108)
			m.metallic = 0.35
			m.roughness = 0.50
			grain = 0.25
			rough_var = 1.0
			scale = 22.0
		"polymer":
			m.albedo_color = Color(0.165, 0.168, 0.176)
			m.metallic = 0.0
			m.roughness = 0.60
			grain = 0.35
			rough_var = 0.6
			scale = 30.0
		"rubber":
			m.albedo_color = Color(0.060, 0.060, 0.064)
			m.metallic = 0.0
			m.roughness = 0.94
			grain = 0.4
			scale = 34.0
		"brass":
			m.albedo_color = Color(0.72, 0.55, 0.24)
			m.metallic = 1.0
			m.roughness = 0.28
		"port":
			m.albedo_color = Color(0.018, 0.018, 0.020)
			m.metallic = 0.1
			m.roughness = 0.85
		"wood":
			m.albedo_color = Color(0.30, 0.165, 0.075)
			m.metallic = 0.0
			m.roughness = 0.48
			grain = 0.3
			rough_var = 1.0
			scale = 10.0
		"carbon":
			m.albedo_color = Color(0.055, 0.056, 0.062)
			m.metallic = 0.25
			m.roughness = 0.34
			grain = 0.2
			scale = 40.0
		"accent":
			m.albedo_color = Color(0.35, 0.33, 0.30)
			m.metallic = 0.8
			m.roughness = 0.3
		"od_green":
			# 沙漠之鹰专属军绿涂装：低饱和橄榄绿，metallic 压到 0.18，
			# 否则大面积绿色会把天空反射成灰白。
			m.albedo_color = Color(0.255, 0.286, 0.170)
			m.metallic = 0.18
			m.roughness = 0.52
			grain = 0.25
			rough_var = 0.8
			scale = 24.0
		_:
			m.albedo_color = Color(0.4, 0.4, 0.4)
			m.roughness = 0.6
	if grain > 0.0:
		m.normal_enabled = true
		m.normal_texture = _noise_normal_tex()
		m.normal_scale = grain
		m.uv1_triplanar = true
		m.uv1_scale = Vector3.ONE * scale
	if rough_var > 0.0:
		m.roughness_texture = _noise_rough_tex()
		m.uv1_triplanar = true
		m.uv1_scale = Vector3.ONE * scale
	_mats[mname] = m
	return m

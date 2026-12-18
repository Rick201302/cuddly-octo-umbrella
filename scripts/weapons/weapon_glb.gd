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
const DlcManagerScript := preload("res://scripts/game/dlc_manager.gd")
const SLOTS := ["mag", "muzzle", "stock", "grip"]

static var _scenes: Dictionary = {}
static var _mats: Dictionary = {}
static var _noise_normal: NoiseTexture2D
static var _noise_rough: NoiseTexture2D


## DLC 可以给某把枪换模型（manifest 里 content.models["weapon:<id>"] = 资源路径）。
static func model_path(id: String) -> String:
	if id == "":
		return ""
	var override := DlcManagerScript.model_path("weapon:" + id)
	if override != "":
		return override
	var base := DIR + id + ".glb"
	if ResourceLoader.exists(base):
		return base
	return ""


static func available(id: String) -> bool:
	return model_path(id) != ""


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
	var scene := load(model_path(def.id)) as PackedScene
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
##   pattern 2 = 玄鸦（2/2 斜纹碳纤维 + 清漆层）
##   pattern 3 = 血纹（暗红枪铁 + 血斑 + 溅射血点 + 血挂，ASH-12 用）
##   pattern 4 = 沙漠黄战损（FDE 底漆 + 棱边掉漆 + 划痕 + 浮尘，AA-12 用）
const SKIN_SHADER := """
shader_type spatial;
render_mode cull_back, diffuse_burley, specular_schlick_ggx;

uniform int pattern = 0;

varying vec3 mpos;
varying vec3 mnorm;
varying vec3 ax;   // 模型 x 轴在视图空间的方向
varying vec3 ay;
varying vec3 az;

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

// 溅射血点：网格里随机长出一颗大小不一的水珠。stretch 把有的点拉长成甩出去的血条。
float drops(vec2 p, float seed, float stretch) {
	vec2 id = floor(p);
	vec2 f = fract(p) - 0.5;
	float r = 0.07 + 0.20 * hash21(id + seed);
	vec2 off = (vec2(hash21(id + seed + 3.7), hash21(id + seed + 9.1)) - 0.5) * 0.34;
	vec2 dd = f - off;
	dd.y *= mix(1.0, stretch, hash21(id + seed + 13.9));
	float d = length(dd);
	float on = step(0.66, hash21(id + seed + 21.3));
	return on * smoothstep(r, r * 0.50, d);
}

void vertex() {
	mpos = VERTEX;
	mnorm = NORMAL;
	ax = normalize((MODELVIEW_MATRIX * vec4(1.0, 0.0, 0.0, 0.0)).xyz);
	ay = normalize((MODELVIEW_MATRIX * vec4(0.0, 1.0, 0.0, 0.0)).xyz);
	az = normalize((MODELVIEW_MATRIX * vec4(0.0, 0.0, 1.0, 0.0)).xyz);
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
	vec3 bump = vec3(0.0); // 视图空间的法线偏移（已含坡度），只有碳纤维皮肤赋值
	float coat = 0.0;     // 清漆层强度
	float coat_rough = 0.1;
	float micro_amt = 0.14; // 逐像素粗糙度噪声的幅度；碳纤维要成片的丝光，不要亮粉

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
	} else if (pattern == 2) {
		// 玄鸦：2/2 斜纹碳纤维，外面罩一层清漆。
		// 每一束碳丝是一段圆弧截面的「浮长」：经纱竖走、纬纱横走，按 2/2 斜纹错位压叠。
		// 明暗不是画上去的——束的弧面把法线掰向两侧，经纬两向的高光朝向不同，
		// 于是布面上出现斜向的明暗棋盘，转动视角时亮块会在经纬之间换边。
		vec2 p = uv * 200.0;
		float fw = max(fwidth(p.x), fwidth(p.y));
		float detail = 1.0 - smoothstep(0.28, 0.90, fw);   // 远看只剩平均色，不闪摩尔纹
		vec2 ip = floor(p);
		vec2 fp = fract(p);
		float k = mod(ip.x + ip.y, 4.0);
		bool warp = k < 2.0;
		float across = warp ? fp.x : fp.y;                      // 束的宽度方向 0..1
		float along = warp ? fp.y + k : fp.x + (k - 2.0);       // 束的长度方向 0..2
		float a01 = along * 0.5;
		// 抛物线截面：两端归零，斜率有限，束与束之间不会出现导数尖峰
		float pa = 1.0 - (2.0 * across - 1.0) * (2.0 * across - 1.0);
		float pl = 1.0 - (2.0 * a01 - 1.0) * (2.0 * a01 - 1.0);
		float ridge = pa * (0.35 + 0.65 * pl);
		// 沿纤维方向的细丝纹：只在束的宽度方向上变化
		float fiber = vnoise(vec2(across * 20.0, along * 1.2 + (warp ? 0.0 : 17.0)));
		float tone = warp ? 1.0 : 0.0;
		vec3 dark = vec3(0.0110, 0.0120, 0.0145);
		vec3 lite = vec3(0.1050, 0.1130, 0.1320);
		// 大尺度的云状起伏：整块布面不是一张均匀的灰，丝光带过处有浓淡
		float cloud = fbm(uv * 13.0 + vec2(4.7, 1.9));
		float base_t = mix(0.14, 0.88, tone) + (fiber - 0.5) * 0.24;
		base_t *= 0.82 + 0.36 * cloud;
		col = mix(dark, lite, clamp(base_t, 0.0, 1.0));
		// 经纬反相的横向渐变：两向碳丝反光朝向相反，亮块会随视角在经纬之间换边
		col *= 1.0 + (warp ? 0.55 : -0.55) * (across - 0.5) * detail;
		float edge = min(across, 1.0 - across);
		col *= mix(0.45, 1.0, smoothstep(0.0, 0.22, edge));
		col = mix(vec3(0.0340, 0.0365, 0.0420), col, detail);
		// 掠射角带一层冷蓝，和枪上的冷钢环呼应
		float fres = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 4.0);
		col += vec3(0.0090, 0.0160, 0.0340) * fres;
		metal = 0.42;
		rough = mix(0.44, 0.40, detail) + (fiber - 0.5) * 0.06 * detail;
		micro_amt = 0.03;
		// 解析坡度：每束碳丝是一段圆弧，按模型轴向直接掰法线。
		// 不用屏幕空间求导——三角面边界上导数会跳，出来的是一颗颗白点。
		float amp = 0.00016 * 200.0 * detail;
		float dr_da = 4.0 * (1.0 - 2.0 * across) * (0.35 + 0.65 * pl);
		float dr_dl = pa * 0.65 * (-2.0 * (2.0 * a01 - 1.0));
		float su = amp * (warp ? dr_da : dr_dl);   // 沿 uv.x 的坡度
		float sv = amp * (warp ? dr_dl : dr_da);   // 沿 uv.y 的坡度
		vec3 tu = an.x >= an.y && an.x >= an.z ? az : ax;
		vec3 tv = an.x >= an.y && an.x >= an.z ? ay : (an.y >= an.z ? az : ay);
		bump = -(tu * su + tv * sv);
		// 丝光带：拿掰过的法线对一条假想的上方光源求高光。
		// 带内金属度拉高、粗糙度压低、底色提亮——于是光带会随视角在枪身上滑动，
		// 带过的地方经纬对比最锐利，带外是一整片沉稳的黑。
		vec3 nb = normalize(NORMAL + bump);
		float sweep = pow(clamp(dot(nb, normalize(VIEW + vec3(0.0, 0.60, 0.0))), 0.0, 1.0), 5.0);
		col *= 1.0 + 0.85 * sweep;
		metal = mix(metal, 0.90, sweep);
		rough = mix(rough, 0.17, sweep);
		coat_rough = 0.18;

		// ---- 钛合金分区 ----
		// 所有部件的顶点都在同一把枪的坐标系里（枪口 -z、枪托 +z、弹匣在机匣下方），
		// 所以可以按位置分：护木与一体消音管（z < -0.185）和弹匣用钛合金，
		// 机匣与枪托留碳纤维。
		float m_front = 1.0 - smoothstep(-0.1885, -0.1815, mpos.z);
		// 弹匣只取机匣底（y = -0.058）以下的部分，插在弹匣井里的那一截留碳纤维
		float m_mag = (1.0 - smoothstep(-0.0640, -0.0600, mpos.y)) * step(-0.0200, mpos.z) * step(mpos.z, 0.0520);
		float ti = max(m_front, m_mag);
		if (ti > 0.0) {
			// 拉丝：沿枪身方向的细纹。侧面跨 y、顶面跨 x，直接取模型坐标算，
			// 不依赖 uv 的展开方向。
			float along = mpos.z;
			float across = an.x >= an.y && an.x >= an.z ? mpos.y : mpos.x;
			float brush = vnoise(vec2(along * 24.0, across * 1100.0));
			float brush2 = vnoise(vec2(along * 9.0, across * 420.0));
			float streak = (brush - 0.5) * 0.6 + (brush2 - 0.5) * 0.4;
			float fres2 = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 2.5);
			// 钛：偏暖的暗灰；掠射角带一点蓝紫，是钛氧化膜的干涉色
			vec3 tcol = vec3(0.1750, 0.1720, 0.1680) * (1.0 + streak * 0.26);
			tcol += vec3(0.0180, 0.0260, 0.0700) * fres2;
			// 烧色：靠近接缝的一段被烧出蓝紫，往枪口方向退回中性灰
			float heat = exp(-abs(mpos.z + 0.1850) * 15.0) * m_front;
			tcol *= mix(vec3(1.0), vec3(0.6200, 0.7200, 1.3800), heat * 0.85);
			// 接缝处一道车削亮边：机加工留下的高光带
			float seam = 1.0 - smoothstep(0.0012, 0.0030, abs(mpos.z + 0.1850));
			tcol = mix(tcol, vec3(0.3800, 0.3850, 0.4000), seam * 0.70);
			col = mix(col, tcol, ti);
			metal = mix(metal, 1.0, ti);
			rough = mix(rough, 0.34 + streak * 0.12, ti);
			// 拉丝的各向异性：把法线沿纹路方向轻轻拨一下，高光会被拉成一条
			float slope = (vnoise(vec2(along * 24.0, (across + 0.0006) * 1100.0)) - brush) * 0.5;
			vec3 tdir = an.x >= an.y && an.x >= an.z ? ay : ax;
			bump = mix(bump, -tdir * slope, ti);
			coat_rough = mix(coat_rough, 0.30, ti);
		}
		coat = mix(1.0, 0.12, ti);
	} else if (pattern == 3) {
		// 血纹（ASH-12）：深血红枪铁 + 不规则血斑 + 溅射血点 + 血挂 + 抛壳口放射喷溅。
		// 红色为主调：枪身本身就是泡过血的深红铁，血迹是更亮更新鲜的那一层。
		vec3 body_dark = vec3(0.050, 0.010, 0.008);
		vec3 body_red = vec3(0.150, 0.016, 0.013);
		vec3 blood = vec3(0.400, 0.030, 0.020);
		vec3 blood_dry = vec3(0.082, 0.009, 0.007);
		// 越靠枪口越脏：打完一匣 12.7 的枪，护木和制退器上全是血。
		float t = clamp((0.20 - mpos.z) / 0.78, 0.0, 1.0);
		// 大片不规则血斑
		float blob = fbm(uv * 4.6 + vec2(1.7, 5.3));
		float splat = smoothstep(0.50, 0.68, blob);
		// 溅射血点：两层，大小不一，有的圆有的被甩长
		float drop_a = drops(uv * 19.0, 3.1, 2.2);
		float drop_b = drops(uv * 46.0, 11.7, 1.4);
		// 往下流的血挂：沿世界 y 拉长的噪声
		float drip = smoothstep(0.58, 0.88, vnoise(vec2(mpos.x * 30.0 + mpos.z * 9.0, mpos.y * 2.0)));
		// 抛壳口往外的放射喷溅（只在右侧那半边）
		vec2 pv = vec2(mpos.z + 0.098, mpos.y - 0.024);
		float pang = atan(pv.y, pv.x);
		float prad = length(pv);
		float rays = smoothstep(0.52, 0.92, sin(pang * 9.0 + fbm(uv * 2.6) * 7.0) * 0.5 + 0.5);
		float spray = rays * smoothstep(0.22, 0.02, prad) * step(0.0, mpos.x);
		float wet = smoothstep(0.46, 0.92, fbm(uv * 11.0 + vec2(4.3, 8.1)));
		float mask = clamp(splat * (0.30 + 0.70 * t) + drop_a * 0.95 + drop_b * 0.70
				+ drip * (0.30 + 0.70 * t) + spray * 0.85, 0.0, 1.0);
		// 底色：深血红枪铁，磨到的地方发亮
		float wear = fbm(uv * 2.6 + vec2(9.0, 2.0));
		col = mix(body_dark, body_red, smoothstep(0.28, 0.80, wear));
		// 干涸的旧血：压在底色上，更暗更哑
		col = mix(col, blood_dry, splat * (0.50 + 0.50 * (1.0 - wet)) * 0.70);
		// 新鲜的血：亮、湿、滑
		col = mix(col, blood, mask * (0.30 + 0.70 * wet));
		metal = mix(0.45, 0.10, mask);
		rough = mix(0.46, 0.12, mask * (0.30 + 0.70 * wet));
		// 湿血在掠射角下的红边
		float fres = pow(1.0 - clamp(dot(NORMAL, VIEW), 0.0, 1.0), 3.0);
		col += vec3(0.45, 0.03, 0.02) * fres * mask * 0.70;
		// 划痕：细长亮线，把铁面刮出底色
		float scratch = smoothstep(0.90, 0.99, vnoise(vec2(uv.x * 320.0, uv.y * 9.0)));
		col = mix(col, vec3(0.200, 0.095, 0.085), scratch * 0.45);
		// 血层有厚度：法线往外推一点点
		bump = NORMAL * mask * 0.0009;
		micro_amt = 0.10;
	} else if (pattern == 4) {
		// 沙漠黄战损（AA-12）：FDE 底漆 + 棱边掉漆露钢 + 划痕 + 朝上面的浮尘。
		vec3 tan_a = vec3(0.415, 0.320, 0.180);
		vec3 tan_b = vec3(0.320, 0.240, 0.135);
		vec3 tan_c = vec3(0.500, 0.410, 0.260);
		float n1 = fbm(uv * 7.0 + vec2(2.3, 7.9));
		float n2 = fbm(uv * 23.0 + vec2(5.1, 1.7));
		col = mix(tan_a, tan_b, smoothstep(0.35, 0.70, n1));
		col = mix(col, tan_c, smoothstep(0.55, 0.85, n2) * 0.45);
		// 棱边：法线随位置的变化率（曲率，1/m）——倒角处大、平面为 0。
		// 除以位置的变化量是为了让远近一致：直接用 fwidth(mnorm) 的话，
		// 枪离远了每像素跨过的法线更多，整把枪会一起变成磨光的钢。
		float curv = length(fwidth(mnorm)) / max(length(fwidth(mpos)), 1e-6);
		float edge = smoothstep(120.0, 420.0, curv * (0.55 + 0.90 * n2));
		// 常碰的地方整片磨薄
		float rub = smoothstep(0.62, 0.86, fbm(uv * 3.2 + vec2(8.4, 3.1)));
		float chip = clamp(edge * smoothstep(0.35, 0.65, vnoise(uv * 260.0))
			+ rub * smoothstep(0.45, 0.75, vnoise(uv * 120.0)) * 0.80, 0.0, 1.0);
		col = mix(col, vec3(0.115, 0.118, 0.125), chip);
		// 划痕：沿枪身方向的细长亮线
		float scr = smoothstep(0.93, 0.995, vnoise(vec2(uv.x * 380.0, uv.y * 11.0)));
		col = mix(col, vec3(0.300, 0.270, 0.220), scr * 0.55);
		// 浮尘：朝上的面积得多
		float up = clamp(mnorm.y, 0.0, 1.0);
		float dust = smoothstep(0.40, 0.80, fbm(uv * 9.0 + vec2(1.1, 4.4))) * (0.25 + 0.55 * up);
		col = mix(col, vec3(0.520, 0.450, 0.330), dust * 0.55);
		metal = mix(0.04, 0.75, chip);
		rough = mix(0.62, 0.38, chip);
		rough = mix(rough, 0.90, dust * 0.60);
		micro_amt = 0.12;
	}

	NORMAL = normalize(NORMAL + bump);

	ALBEDO = col;
	METALLIC = metal;
	ROUGHNESS = clamp(rough + (micro - 0.5) * micro_amt, 0.05, 1.0);
	CLEARCOAT = coat;
	CLEARCOAT_ROUGHNESS = coat_rough;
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
		"skin_blood":
			m.set_shader_parameter("pattern", 3)
		"skin_desert":
			m.set_shader_parameter("pattern", 4)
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
		"ice":
			# 玄鸦专属的冷钢色：给黑化涂装留一点反光边，不然整枪糊成一团黑。
			m.albedo_color = Color(0.520, 0.580, 0.620)
			m.metallic = 0.70
			m.roughness = 0.44
			grain = 0.12
			scale = 26.0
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

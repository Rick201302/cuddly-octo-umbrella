shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

// 立体表面（墙、楼板侧、箱体、车辆……）通用的三平面材质。
//
// 为什么不用 grunge_ground.gdshader：那个 shader 是给"水平大平面"写的，
// 纹理坐标只取世界坐标的 xz。贴在地上是对的，贴到竖直墙面上就只剩 x 一个方向
// 在变化、y 方向完全不采样——一面 7 米高的墙会把贴图里一条十几厘米宽的横向
// 细节拉成贯穿到屋顶的竖条，就是玩家看到的"墙上一道道白线"。
// 这里改成标准三平面：X/Y/Z 三个投影各采一次，按法线权重混合，任何朝向都不会
// 被拉长；污渍噪声也走三平面，所以它是方向中性的，不会再生成规则条纹。
//
// 粗糙度：base 由 GDScript 按材质类型给（水泥 0.85 / 金属 0.42 / 玻璃 0.05），
// 这里只用贴图在 ±variation 内做微调，再让污渍区更粗一点。

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap, repeat_enable;
uniform sampler2D rough_tex : filter_linear_mipmap, repeat_enable;
// GDScript 里用 NoiseTexture2D 生成的可平铺噪声
uniform sampler2D grunge_tex : filter_linear_mipmap, repeat_enable;

uniform vec3 albedo_tint : source_color = vec3(1.0);
uniform vec3 grunge_color : source_color = vec3(0.62, 0.60, 0.57);
// 一张贴图多少米循环一次：0.25 → 4 米
uniform float uv_scale = 0.25;
uniform float rough_base = 0.85;
uniform float rough_variation = 0.12;
uniform float grunge_strength = 0.30;
uniform float grunge_scale = 0.06;
uniform bool has_normal = false;
uniform bool has_rough = false;

vec3 tri_albedo(vec3 wp, vec3 b) {
	return texture(albedo_tex, wp.zy * uv_scale).rgb * b.x
		+ texture(albedo_tex, wp.xz * uv_scale).rgb * b.y
		+ texture(albedo_tex, wp.xy * uv_scale).rgb * b.z;
}

float tri_rough(vec3 wp, vec3 b) {
	return texture(rough_tex, wp.zy * uv_scale).r * b.x
		+ texture(rough_tex, wp.xz * uv_scale).r * b.y
		+ texture(rough_tex, wp.xy * uv_scale).r * b.z;
}

// 三平面噪声：低频大片污渍（雨痕、灰、油渍），各投影都采，方向中性。
float tri_grunge(vec3 wp, vec3 b) {
	return texture(grunge_tex, wp.zy * grunge_scale).r * b.x
		+ texture(grunge_tex, wp.xz * grunge_scale).r * b.y
		+ texture(grunge_tex, wp.xy * grunge_scale).r * b.z;
}

void fragment() {
	vec3 wp = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec3 wn = normalize((INV_VIEW_MATRIX * vec4(NORMAL, 0.0)).xyz);
	// 盒体的每个面只有一个轴占主导；指数取 6 让混合区很窄，墙面不会被糊成一片。
	vec3 b = pow(abs(wn), vec3(6.0));
	b /= (b.x + b.y + b.z);

	vec3 base = tri_albedo(wp, b) * albedo_tint;

	float g = tri_grunge(wp, b);
	g = clamp((g - 0.45) * 2.2, 0.0, 1.0) * grunge_strength;
	// 脏的地方压暗并偏土色，干净的地方保留贴图原色。
	ALBEDO = mix(base, base * grunge_color * 1.55, g);

	// 法线只取主导投影：轴对齐的墙面这一个投影就是精确的，三张混反而会互相抵消。
	// 切空间基：X 面 (z,y)、Y 面 (x,z)、Z 面 (x,y)，和上面的 uv 取法一致。
	if (has_normal) {
		vec3 nm = texture(normal_tex, wp.xy * uv_scale).xyz * 2.0 - 1.0;
		vec3 world_n;
		if (b.y >= b.x && b.y >= b.z) {
			nm = texture(normal_tex, wp.xz * uv_scale).xyz * 2.0 - 1.0;
			world_n = nm.x * vec3(1.0, 0.0, 0.0) + nm.y * vec3(0.0, 0.0, 1.0) + nm.z * wn;
		} else if (b.x >= b.z) {
			nm = texture(normal_tex, wp.zy * uv_scale).xyz * 2.0 - 1.0;
			world_n = nm.x * vec3(0.0, 0.0, 1.0) + nm.y * vec3(0.0, 1.0, 0.0) + nm.z * wn;
		} else {
			world_n = nm.x * vec3(1.0, 0.0, 0.0) + nm.y * vec3(0.0, 1.0, 0.0) + nm.z * wn;
		}
		NORMAL = normalize((VIEW_MATRIX * vec4(world_n, 0.0)).xyz);
	}

	float rough = rough_base;
	if (has_rough) {
		rough += (tri_rough(wp, b) - 0.5) * rough_variation;
	}
	// 有污渍的地方更粗：灰、油、水痕都吃高光。
	ROUGHNESS = clamp(rough + g * 0.10, 0.04, 1.0);
}

shader_type spatial;
render_mode blend_add, unshaded, cull_disabled, depth_draw_never;

// 红点/全息的准直投影（collimator 光学）。
//
// 核心原理：真实红点的分划不是贴在镜片玻璃上的，而是由一块曲面/全息片把 LED 的
// 虚像反射成“无限远”的平行光。所以从任何角度看，红点都指向枪管方向。
// 这里在 fragment 里把片元的视线方向投影到镜片平面：
//   vert_prime = VIEW / dot(VIEW, n)   —— 归一化到 z'=1 的投影平面
//   uv = (-dot(vert_prime, u_dir), dot(vert_prime, v_dir))
// uv 只由“视线方向 + 镜片朝向”决定，与镜片在屏幕上的位置/透视无关。
// 因此玩家偏轴看镜片时，红点仍然落在枪管轴线上，而不是跟着镜片一起被拉斜。
uniform sampler2D reticle_tex : source_color, filter_linear;
uniform float reticle_scale = 0.06;
uniform vec3 dot_color : source_color = vec3(1.0, 0.12, 0.06);
uniform float intensity = 2.5;

void fragment() {
	mat3 model_rotation = mat3(MODEL_MATRIX[0].xyz, MODEL_MATRIX[1].xyz, MODEL_MATRIX[2].xyz);
	mat3 view_rotation = mat3(VIEW_MATRIX[0].xyz, VIEW_MATRIX[1].xyz, VIEW_MATRIX[2].xyz);
	mat3 modelview_rotation = view_rotation * model_rotation;

	// 枪模可能沿 z 轴做 model_len 缩放，方向向量归一化后才能保证分划的角尺寸不随型号变化。
	vec3 n = normalize(modelview_rotation * vec3(0.0, 0.0, -1.0));
	vec3 u_dir = normalize(modelview_rotation * vec3(1.0, 0.0, 0.0));
	vec3 v_dir = normalize(modelview_rotation * vec3(0.0, 1.0, 0.0));

	vec3 vert = VIEW;
	// 镜片接近侧视时 dot 会趋近 0，夹一个下限避免除零产生爆炸的 uv。
	float a = 1.0 / max(dot(vert, n), 0.0001);
	vec3 vert_prime = a * vert;

	vec2 uv = vec2(-dot(vert_prime, u_dir), dot(vert_prime, v_dir));
	uv = uv / max(reticle_scale, 0.0001) + vec2(0.5);

	vec4 tex = texture(reticle_tex, uv);
	// 超出纹理方形范围直接丢弃，防止 repeat 采样把图案从另一侧绕回来。
	if (uv.x < 0.0 || uv.x > 1.0 || uv.y < 0.0 || uv.y > 1.0) {
		tex.a = 0.0;
	}

	// 加色混合、不参与光照。颜色必须写进 ALBEDO：unshaded 模式下
	// EMISSION 不参与最终输出，写进去会被直接丢弃，红点就完全看不见。
	ALBEDO = dot_color * intensity;
	ALPHA = tex.a;
}

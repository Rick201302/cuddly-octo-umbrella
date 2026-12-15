shader_type canvas_item;

// 全屏后处理层：低血量去饱和 + 通用后处理（暗角 / 胶片颗粒 / 分离色调）。
// 两件事合在同一个 pass 里：再单开一层就要多一次整屏取样，暗角这种廉价效果不值得。
uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;
uniform float amount : hint_range(0.0, 1.0) = 0.0;
// 0 = 只有低血量去饱和；1 = 叠上后处理。由 HUD 按画质档里的抗锯齿档位写入。
uniform float post_amount : hint_range(0.0, 1.0) = 0.0;
uniform float vignette : hint_range(0.0, 1.0) = 0.45;
uniform float grain : hint_range(0.0, 0.1) = 0.022;
uniform float grade_contrast : hint_range(0.8, 1.4) = 1.05;
uniform float grade_saturation : hint_range(0.6, 1.4) = 1.03;
uniform vec3 shadow_tint : source_color = vec3(0.96, 0.99, 1.05);
uniform vec3 highlight_tint : source_color = vec3(1.04, 1.0, 0.95);
uniform float tint_mix : hint_range(0.0, 1.0) = 0.35;

float hash12(vec2 p) {
	vec3 p3 = fract(vec3(p.xyx) * 0.1031);
	p3 += dot(p3, p3.yzx + 33.33);
	return fract((p3.x + p3.y) * p3.z);
}

void fragment() {
	vec4 src = texture(screen_tex, SCREEN_UV);
	vec3 color = src.rgb;

	// ---- 低血量：去饱和 + 压曝光 ----
	float gray = dot(color, vec3(0.299, 0.587, 0.114));
	color = mix(color, vec3(gray), amount);
	color *= mix(1.0, 0.62, amount);

	// ---- 后处理：post_amount 为 0 时整段跳过，低画质档不多花一次取样与运算 ----
	if (post_amount > 0.001) {
		float lum = dot(color, vec3(0.2126, 0.7152, 0.0722));
		// 分离色调：暗部偏冷、高光偏暖。整体调色会把夜景一起染黄，分离才有胶片感。
		vec3 tint = mix(shadow_tint, highlight_tint, smoothstep(0.15, 0.85, lum));
		color = mix(color, color * tint, tint_mix * post_amount);
		// 轻提对比与饱和：压掉引擎直出的灰，又不至于把阴影压死。
		color = (color - 0.5) * mix(1.0, grade_contrast, post_amount) + 0.5;
		float lum2 = dot(color, vec3(0.2126, 0.7152, 0.0722));
		color = mix(vec3(lum2), color, mix(1.0, grade_saturation, post_amount));
		// 暗角按椭圆收：宽屏两侧不会被切掉太多画面。
		vec2 d = SCREEN_UV - vec2(0.5);
		float r = length(d * vec2(1.0, 1.08));
		float v = smoothstep(0.42, 0.86, r);
		color *= 1.0 - v * vignette * post_amount;
		// 胶片颗粒：随时间抖动，暗部更明显。
		float n = hash12(SCREEN_UV * vec2(1920.0, 1080.0) + vec2(TIME * 37.0, TIME * 91.0)) - 0.5;
		color += n * grain * post_amount * mix(1.25, 0.55, clamp(lum2, 0.0, 1.0));
	}

	COLOR = vec4(clamp(color, vec3(0.0), vec3(1.0)), 1.0);
}

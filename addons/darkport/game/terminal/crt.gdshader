shader_type canvas_item;

// 假画中画的表面处理：扫描线 / 暗角 / 轻微色偏。
// 作用对象是 SubViewportContainer，所以文字和背景一起吃这些效果。
uniform bool crt_enabled = true;
uniform float scanline_strength : hint_range(0.0, 0.5) = 0.10;
uniform float scanline_count = 680.0;
uniform float vignette_strength : hint_range(0.0, 1.0) = 0.42;
uniform float aberration : hint_range(0.0, 0.01) = 0.0010;
uniform float brightness : hint_range(0.5, 1.5) = 1.06;

void fragment() {
	vec2 uv = UV;

	if (!crt_enabled) {
		COLOR = texture(TEXTURE, uv);
	} else {
		// 边缘不参与色偏采样，否则 clamp 会把边缘像素拉成色块
		float edge = smoothstep(0.0, 0.03, min(min(uv.x, 1.0 - uv.x), min(uv.y, 1.0 - uv.y)));
		float ab = aberration * edge;
		float r = texture(TEXTURE, uv + vec2(ab, 0.0)).r;
		float g = texture(TEXTURE, uv).g;
		float b = texture(TEXTURE, uv - vec2(ab, 0.0)).b;
		vec3 col = vec3(r, g, b);

		// 水平扫描线
		float scan = sin(uv.y * scanline_count * 3.14159265);
		col *= 1.0 - scanline_strength * (0.5 + 0.5 * scan);

		// 四角压暗
		float d = length(uv - vec2(0.5)) * 1.42;
		float vig = smoothstep(0.38, 1.0, d);
		col *= 1.0 - vignette_strength * vig;

		COLOR = vec4(col * brightness, 1.0);
	}
}

shader_type canvas_item;

// 夜视仪全屏后处理。采样屏幕画面后压成单色绿，再叠像增强管特有的噪点、暗角和扫描线。
// 用一到两个圆形视场模拟单管/双管目镜，圈外纯黑，不是一整块绿色屏幕。
// 只有设备开启（HUD 把整张 ColorRect 设为 visible）时才会请求 screen texture 拷贝，
// 关闭时节点隐藏，材质完全不参与渲染，不产生额外开销。

uniform sampler2D screen_texture : hint_screen_texture, filter_linear_mipmap;

uniform float gain = 2.2;          // 亮度增益：越大越亮，强光下也越容易过曝
uniform float black_lift = 0.03;   // 底噪抬亮：夜间配合曝光提升，把接近纯黑的像素拉起来
uniform float gamma_curve = 0.85;  // 小于 1 时提暗部，夜间用 0.70 左右
uniform float noise_amount = 0.08; // 噪点强度
uniform float vignette = 0.55;     // 暗角强度
uniform vec3 tint : source_color = vec3(0.55, 1.0, 0.45); // P43 荧光屏绿色调
uniform float scanline = 0.0;      // 扫描线强度（0=关）

// 圆形视场：count=1 是单管居中，count=2 是双管左右各一个。
// radius 和 offset 都按屏幕高度归一化，具体值由 HUD 的 NVG_PRESETS 按型号写入。
uniform float circle_count = 2.0;
uniform float circle_radius = 0.34;
uniform float circle_offset = 0.26;

// 便宜的伪随机：用屏幕坐标+时间生成逐像素噪声，不需要额外贴图。
float hash(vec2 p) {
	return fract(sin(dot(p, vec2(127.1, 311.7))) * 43758.5453);
}

void fragment() {
	vec4 src = texture(screen_texture, SCREEN_UV);

	// 像管只认亮度：先转灰度再放大，画面颜色完全由荧光屏的 tint 决定。
	float lum = dot(src.rgb, vec3(0.299, 0.587, 0.114));
	// 加一点底噪抬亮：夜间场景亮度可能只有 0.01，纯乘法增益仍然接近全黑。
	float boosted = pow(clamp(lum * gain + black_lift, 0.0, 1.0), gamma_curve);
	vec3 col = tint * boosted;

	// 动态噪点：随时间滚动，模拟像增强管的光子噪声，而不是静态脏点。
	float n = hash(SCREEN_UV * 1000.0 + TIME * 60.0) - 0.5;
	col += vec3(n) * noise_amount;

	// 暗角：边缘逐渐失去增益，和真实夜视仪圆形视场的衰减一致。
	vec2 d = SCREEN_UV - vec2(0.5);
	float vig = 1.0 - smoothstep(0.25, 0.72, length(d)) * vignette;
	col *= vig;

	// 可选扫描线：默认关闭，留给以后做更老的像管型号。
	if (scanline > 0.0) {
		float line = sin(SCREEN_UV.y * 900.0) * 0.5 + 0.5;
		col *= 1.0 - line * scanline;
	}

	// 圆形视场：先把 x 按宽高比拉回等比例，否则宽屏上圆会被拉成扁椭圆。
	vec2 p = SCREEN_UV - vec2(0.5);
	p.x *= SCREEN_PIXEL_SIZE.y / SCREEN_PIXEL_SIZE.x;
	float dist = length(p);
	if (circle_count > 1.5) {
		// 双管：左右两个圆取并集，圆心偏移也要换算到等比空间里。
		float side = circle_offset * (SCREEN_PIXEL_SIZE.y / SCREEN_PIXEL_SIZE.x);
		dist = min(length(vec2(p.x - side, p.y)), length(vec2(p.x + side, p.y)));
	}
	// 双管的两个圆在中间重叠，但保留一条很窄的暗缝：
	// 视野是连起来的（"合在一起"），又能读出是两根独立像管（"不完全融合"）。
	if (circle_count > 1.5) {
		float seam = smoothstep(0.0, 0.02, abs(p.x));
		col *= mix(0.42, 1.0, seam);
	}

	// 约 3 像素的柔化边（按 900 高度基准），硬切会出现明显锯齿。
	float mask = 1.0 - smoothstep(circle_radius - 0.004, circle_radius, dist);

	// 圈外纯黑：真实像管只有目镜那片视场，画面不会漏到圆外。
	COLOR = vec4(clamp(col, 0.0, 1.0) * mask, 1.0);
}

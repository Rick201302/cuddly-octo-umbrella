shader_type spatial;
render_mode unshaded, cull_disabled;

// 倍镜目镜：把 SubViewport 渲染出的放大画面贴到 3D 镜片上，并用圆形裁出镜片口。
// 同一个 shader 有两种用法，靠 rim_opaque 区分：
//   rim_opaque = 1：镜筒式目镜，圆外输出纯黑，代替镜筒内壁。
//   rim_opaque = 0：棱镜/红点式镜片（开镜保留枪身）。圆外透明，镜片就是枪上一块真的玻璃：
//                   外面是真实的目镜环和枪身，画面和红点镜一样随枪摆动。
// 热成像棱镜把 thermal 打开：色键提白 + 低分辨率点阵 + 老式 CRT 扫描线/噪点，
// 观感和头戴热像仪一致（HUD 的 thermal.gdshader 那套算法），不再是普通的白热灰度。
uniform sampler2D scope_tex : source_color, filter_linear, repeat_disable;
uniform float aperture = 0.48;
uniform float edge_softness = 0.02;
uniform float rim_opaque = 1.0;
// 圆外那圈黑色镜筒壁的透明度与衰减宽度（单位是圆半径的倍数）。
// 旧行为是 1.0 = 圆外纯黑到四边形边；现在留 0.92 的黑，并在 1 + rim_fade 倍半径处淡到透明，
// 于是举镜时镜筒外还能看到一点环境，圆口边缘是柔和的圆而不是一块黑框。
uniform float rim_solid = 0.92;
uniform float rim_fade = 0.12;
uniform float thermal = 0.0;
// 镜片四边形的宽高比（宽 / 高）。热像目镜是横向长方屏，1.6 表示宽是高的 1.6 倍；
// 其它倍镜是正方形四边形容器，保持 1.0。裁剪形状要按这个比例换算成"屏幕上的方形"。
uniform float lens_aspect = 1.0;
// 点阵分辨率：横竖各多少格。格数越少越像早期热像仪的低清屏。
// 横向格数按宽高比放大，方格才是正方形而不是被拉成长条。
uniform vec2 thermal_grid = vec2(64.0, 40.0);
// 击发白屏：热像仪受枪口冲击整幅过曝，1 = 纯白，0 = 正常。只作用在镜片里。
uniform float flash = 0.0;

// 矩形覆盖：p 在 [lo, hi] 内返回 1，边缘按 aa 做 1 像素羽化。
float bat_band(vec2 p, vec2 lo, vec2 hi, float aa) {
	vec2 a = smoothstep(lo - aa, lo + aa, p) * (1.0 - smoothstep(hi - aa, hi + aa, p));
	return a.x * a.y;
}

// 只保留边框（外矩形减去内矩形）。
float bat_frame(vec2 p, vec2 lo, vec2 hi, float t, float aa) {
	return max(0.0, bat_band(p, lo, hi, aa) - bat_band(p, lo + vec2(t), hi - vec2(t), aa));
}

// 热像画面左下角的电量图标（3 格）。画在 UV 空间里，不依赖贴图：
// 镜片多大它都只占画面一个小角，也不会因为枪身摆动跑到镜片外面。
float thermal_battery(vec2 uv, float aa) {
	// 镜片四边形是 1.6:1 的横向矩形，UV 的 y 每单位只对应约一半的像素，
	// 所以高度要按宽高比补偿，画出来才是接近 2:1 的电池（屏幕约 22×11 像素）。
	vec2 lo = vec2(0.086, 0.678);
	vec2 hi = vec2(0.167, 0.743);
	float icon = bat_frame(uv, lo, hi, 0.0045, aa);
	// 正极凸起：右侧一小块，电池才认得出是电池而不是普通方框。
	icon = max(icon, bat_frame(uv, vec2(hi.x, lo.y + 0.0170),
			vec2(hi.x + 0.0070, lo.y + 0.0480), 0.0045, aa));
	// 三格电量：实心绿条，格间留黑缝。
	for (int i = 0; i < 3; i++) {
		float x0 = lo.x + 0.0100 + float(i) * 0.0225;
		icon = max(icon, bat_band(uv, vec2(x0, lo.y + 0.0110),
				vec2(x0 + 0.0160, hi.y - 0.0110), aa));
	}
	return icon;
}

void fragment() {
	vec2 c = UV - vec2(0.5);
	float d = length(c);
	// aperture 是 UV 半径，0.5 正好等于四边形边缘。
	float inside_circle = 1.0 - smoothstep(aperture - edge_softness, aperture + edge_softness, d);
	// 把 UV 的横轴按宽高比压回去，超椭圆就变成"屏幕上的方形"而不是被拉长的椭圆。
	vec2 s = vec2(c.x / max(lens_aspect, 0.001), c.y);
	// 热像仪是块方屏：裁切换成四角略圆的方形，圆镜头里嵌出方格画面。
	float box = pow(pow(abs(s.x), 4.0) + pow(abs(s.y), 4.0), 0.25);
	float inside_square = 1.0 - smoothstep(aperture - edge_softness, aperture + edge_softness, box);
	// 只有热像棱镜用方屏，其余倍镜仍是圆孔目镜。
	float inside = thermal > 0.5 ? inside_square : inside_circle;
	vec3 img;
	if (thermal > 0.5) {
		// 点阵取样：每格取格中心一个像素，整块画面变成硬边方格（老式热像仪的低分辨率屏）。
		vec2 cell = floor(UV * thermal_grid);
		vec2 cell_uv = (cell + 0.5) / thermal_grid;
		vec3 src = texture(scope_tex, cell_uv).rgb;
		// 色键提白：热源在场景里被换成品红材质，只有这里提成纯白，其余一律压成黑底噪。
		float key = clamp((min(src.r, src.b) - src.g - 0.10) * 3.2, 0.0, 1.0);
		vec3 col = mix(vec3(0.008, 0.008, 0.010), vec3(1.0, 0.99, 0.96), pow(key, 0.70));
		col = clamp(col * 1.5, 0.0, 1.0);
		// 环境轮廓：热源之外保留一点场景明暗，否则镜内只剩敌人，分不清自己在看哪。
		float env = dot(src.rgb, vec3(0.299, 0.587, 0.114));
		float ambient = 0.06 + (1.0 - exp(-env * 2.4)) * 0.38;
		col = max(col, vec3(ambient));
		// 老式 CRT：扫描线 + 缓缓滚动的横条 + 雪花噪点。
		float scan = step(0.5, fract(cell_uv.y * 220.0));
		col *= 1.0 - scan * 0.16;
		float roll = fract(cell_uv.y - TIME * 0.12);
		float bar = smoothstep(0.0, 0.02, roll) * (1.0 - smoothstep(0.02, 0.05, roll));
		col *= 1.0 - bar * 0.12;
		float noise = fract(sin(dot(cell_uv + vec2(TIME * 0.13), vec2(12.9898, 78.233))) * 43758.5453);
		col += (noise - 0.5) * 0.05;
		// 格线：方格之间压暗，方格结构才看得出来。
		vec2 f = fract(UV * thermal_grid);
		float line = smoothstep(0.0, 0.16, min(f.x, f.y));
		col *= mix(0.34, 1.0, line);
		img = col;
	} else {
		img = texture(scope_tex, UV).rgb;
	}
	// 击发白屏：热像传感器被冲击冲白，整幅画面（含格线）一起提白。
	img = mix(img, vec3(1.0), clamp(flash, 0.0, 1.0));
	// 电量图标是叠加在画面上的 UI，和真实热像仪一样压在最上层（白屏之后画）。
	if (thermal > 0.5) {
		// 抗锯齿宽度按屏幕像素换算并夹住上限：直接拿 fwidth 会把 14px 高的图标整个糊平。
		float bat_aa = clamp(min(fwidth(UV.x), fwidth(UV.y)) * 0.6, 0.0005, 0.0018);
		float bat = thermal_battery(UV, bat_aa);
		img = mix(img, vec3(0.22, 0.95, 0.40), bat);
	}
	// 靠近圆边压暗，模拟目镜边缘失光，也让镜片口边界更自然。
	float vig = mix(1.0, 0.55, smoothstep(aperture * 0.55, aperture, box));
	vec3 rgb = mix(vec3(0.0), img * vig, inside);
	// 镜片口的金属环：很淡的一圈冷色高光，暗处也能看出这是个光滑的圆而不是黑块边缘。
	float rim_line = smoothstep(aperture - 0.008, aperture - 0.001, box)
			* (1.0 - smoothstep(aperture, aperture + 0.005, box));
	rgb = mix(rgb, vec3(0.40, 0.45, 0.52), rim_line * inside * 0.45);
	// 圆外不再是整块死黑：按半径衰减到透明，镜筒外能看到一点真实环境。
	float r_norm = box / max(aperture, 0.001);
	float outside_fade = 1.0 - smoothstep(1.0, 1.0 + rim_fade, r_norm);
	float a = mix(inside, max(inside, outside_fade * rim_solid), rim_opaque);
	// 不能把 alpha 预乘进 ALBEDO：Godot 默认是普通 alpha 混合，预乘会让整个四边形都发灰、看穿到镜筒内壁。
	ALBEDO = rgb;
	ALPHA = a;
}

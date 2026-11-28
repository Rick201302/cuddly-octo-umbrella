shader_type canvas_item;

// 热成像全屏后处理：色键提白。
// 开启时 HUD 把敌人、玩家自己、武器和护甲的 material_override 换成品红热源材质，
// 这里只把品红像素提成白色，其余物体一律压成黑色。不再用可见光亮度猜温度，
// 白墙、天空、灯光这类亮面不会被误判成热源过曝。
// 再叠扫描线、缓慢滚动横条和很重的圆形暗角，模拟手持热像仪的小视场。

uniform sampler2D screen_texture : hint_screen_texture, filter_linear;

uniform float circle_radius = 0.32;      // 视场圆半径，按屏幕高度归一化
uniform float vignette = 0.40;           // 圆内暗角强度：只轻微压边缘，整幅画面都要亮
uniform float scanline_strength = 0.12;  // 每 3 像素一条暗线，只做轻微颗粒感
uniform float roll_speed = 0.12;         // 滚动横条速度
uniform float flash = 0.0;               // 开枪过曝：1 = 整幅画面全白（枪口焰把热像冲爆）
uniform float ambient_floor = 0.15;      // 背景最低亮度；白天底图下要能读出街道
uniform float ambient_gain = 0.78;       // 背景轮廓增益

void fragment() {
	vec4 src = texture(screen_texture, SCREEN_UV);

	// 品红键：场景里没有任何材质用这个颜色，只有 HUD 标记的热源是品红。
	// 经过 ACES 和颜色调整后 r、b 仍远高于 g，减 0.10 再乘 3.2 留足了余量；
	// 灰、白、红、黄、蓝的 min(r,b)-g 都是 0 或负数，不会被误判成热源。
	float key = clamp((min(src.r, src.b) - src.g - 0.10) * 3.2, 0.0, 1.0);
	vec3 col = mix(vec3(0.008, 0.008, 0.01), vec3(1.0, 0.99, 0.96), pow(key, 0.70));

	// 热源提亮：敌人模型是许多薄方块拼的，色调映射后白色会掉到中灰，
	// 乘 1.7 再截断才能维持"白热"的读法；背景 0.008 乘完仍接近纯黑。
	col = clamp(col * 1.7, 0.0, 1.0);

	// 环境轮廓：把原始画面转成灰阶后做一次软压缩再抬亮。
	// 暗角（室内角落）也能到 0.2 左右的可读亮度，中间调约 0.45，亮面 0.6；
	// 热源仍然是 1.0，所以画面整体亮但不刺眼，也不会把敌人淹没在背景里。
	float env = dot(src.rgb, vec3(0.299, 0.587, 0.114));
	float ambient = ambient_floor + (1.0 - exp(-env * 4.0)) * ambient_gain;
	col = max(col, vec3(ambient));

	// 开枪过曝：枪口焰在热像仪里是一团极亮的热源，整幅画面直接冲白。
	col = mix(col, vec3(1.0, 0.995, 0.98), flash);

	// 扫描线：设计分辨率 900 高，周期 300 刚好每 3 像素一条暗线。
	float scan = step(0.5, fract(SCREEN_UV.y * 300.0));
	col *= 1.0 - scan * scanline_strength;

	// 缓慢滚动的横条：模拟模拟信号不稳。
	float roll = fract(SCREEN_UV.y - TIME * roll_speed);
	float roll_bar = smoothstep(0.0, 0.02, roll) * (1.0 - smoothstep(0.02, 0.05, roll));
	col *= 1.0 - roll_bar * 0.12;

	// 圆形视场：x 按宽高比校正，宽屏上仍是正圆。
	vec2 p = SCREEN_UV - vec2(0.5);
	p.x *= SCREEN_PIXEL_SIZE.y / SCREEN_PIXEL_SIZE.x;
	float d = length(p);

	// 暗角只作用在圆内：先压暗再乘遮罩，圆边界保持柔化，不会被暗角糊掉。
	// 起点抬到 0.16，屏幕中间三分之一不参与压暗，站在近处的敌人保持纯白。
	float vig = 1.0 - smoothstep(0.16, circle_radius, d) * vignette;
	col *= vig;

	// 圈外纯黑，边缘约 3 像素柔化。
	float mask = 1.0 - smoothstep(circle_radius - 0.004, circle_radius, d);
	COLOR = vec4(col * mask, 1.0);
}

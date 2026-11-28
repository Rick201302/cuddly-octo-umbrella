shader_type spatial;
render_mode unshaded, cull_disabled;

// 倍镜目镜：把 SubViewport 渲染出的放大画面贴到 3D 镜片上，并裁成圆形。
//
// 为什么用不透明输出而不是 alpha 裁剪：开镜时整把枪被隐藏，只留这块目镜镜片。
// 如果圆外是透明的，玩家会透过镜片方角看到未放大的世界，镜筒看起来像不存在。
// 圆外直接输出纯黑，代替镜筒内壁，加上 HUD 的圆形遮罩后就是完整的瞄准镜画面。
uniform sampler2D scope_tex : source_color, filter_linear, repeat_disable;
uniform float aperture = 0.48;
uniform float edge_softness = 0.02;

void fragment() {
	vec2 c = UV - vec2(0.5);
	float d = length(c);
	// aperture 是 UV 半径，0.5 正好等于四边形边缘；0.48 留一圈黑边当目镜框。
	float inside = 1.0 - smoothstep(aperture - edge_softness, aperture + edge_softness, d);
	vec3 img = texture(scope_tex, UV).rgb;
	// 靠近圆边压暗，模拟目镜边缘失光，也让圆孔边界更自然。
	float vig = mix(1.0, 0.55, smoothstep(aperture * 0.55, aperture, d));
	ALBEDO = mix(vec3(0.0), img * vig, inside);
}

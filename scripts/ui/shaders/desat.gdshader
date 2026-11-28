shader_type canvas_item;

// 隐藏血量表现：低血量时整屏去饱和并逐步压暗，不显示任何数字。
// 用屏幕纹理取样，才能给 3D 画面上色；纯 _draw 只能叠半透明色块。
uniform sampler2D screen_tex : hint_screen_texture, filter_linear_mipmap;
uniform float amount : hint_range(0.0, 1.0) = 0.0;

void fragment() {
	vec4 src = texture(screen_tex, SCREEN_UV);
	float gray = dot(src.rgb, vec3(0.299, 0.587, 0.114));
	vec3 color = mix(src.rgb, vec3(gray), amount);
	// 去饱和的同时压一档曝光，临近死亡时画面明显发灰发暗。
	color *= mix(1.0, 0.62, amount);
	COLOR = vec4(color, 1.0);
}

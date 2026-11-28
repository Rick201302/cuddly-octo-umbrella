shader_type canvas_item;

// 倍镜圆形遮罩：圆外纯黑，圆内透明，边缘一像素柔化。
uniform float radius : hint_range(0.1, 0.6) = 0.32;
uniform float aspect = 1.777;
uniform vec4 mask_color : source_color = vec4(0.0, 0.0, 0.0, 1.0);

void fragment() {
	vec2 c = UV - vec2(0.5);
	c.x *= aspect;
	float d = length(c);
	float a = smoothstep(radius - 0.003, radius + 0.003, d);
	COLOR = vec4(mask_color.rgb, mask_color.a * a);
}

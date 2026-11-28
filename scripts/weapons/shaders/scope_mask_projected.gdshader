shader_type canvas_item;

// 倍镜圆形遮罩。和 scripts/ui/scope_mask.gdshader 的区别是多了一个 center：
// 开镜过渡过程中目镜还没完全移到屏幕中心，遮罩圆必须跟着镜片的投影位置走，
// 否则会出现“中间一个洞、右边一块放大画面”的错位。
uniform vec2 center = vec2(0.5, 0.5);
uniform float radius : hint_range(0.01, 0.75) = 0.32;
uniform float aspect = 1.777;
uniform vec4 mask_color : source_color = vec4(0.0, 0.0, 0.0, 1.0);
// fill=0：普通倍镜，圆内透明（透出放大的 3D 画面）、圆外黑。
// fill=1：热成像目镜，圆内纯白、圆外黑，整幅不透明 —— 视线不能穿过镜片看外面。
uniform float fill : hint_range(0.0, 1.0) = 0.0;

void fragment() {
	vec2 c = UV - center;
	// UV 的 x 轴比 y 轴长 aspect 倍；乘回去之后 d 才是“屏幕像素空间”的圆。
	c.x *= aspect;
	float d = length(c);
	// a: 0 = 圆内，1 = 圆外。
	float a = smoothstep(radius - 0.003, radius + 0.003, d);
	vec3 rgb = mix(mask_color.rgb, vec3(0.97, 0.98, 1.0), fill * (1.0 - a));
	float alpha = mix(mask_color.a * a, 1.0, fill);
	COLOR = vec4(rgb, alpha);
}

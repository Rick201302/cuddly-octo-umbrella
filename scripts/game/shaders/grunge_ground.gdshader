shader_type spatial;
render_mode blend_mix, depth_draw_opaque, cull_back, diffuse_burley, specular_schlick_ggx;

// 地面/大平面的污渍层。
//
// 思路（没有烘焙贴图时的行业近似）：污渍 = 两张不同频率的噪声叠出来的斑驳，
// 乘到 albedo 上并抬高粗糙度——油渍、积水痕、灰尘都表现为"更暗 + 更粗"。
// 法线走 XZ 平面切线空间：地面本来就是平面，不需要完整三平面，省一半采样。
//
// 注意：纹理坐标用世界坐标（INV_VIEW_MATRIX * VERTEX），所以合并后的
// 大 mesh 也不会出现贴图拉伸——和标准材质的 uv1_triplanar 是同一个道理。

uniform sampler2D albedo_tex : source_color, filter_linear_mipmap_anisotropic, repeat_enable;
uniform sampler2D normal_tex : hint_normal, filter_linear_mipmap, repeat_enable;
uniform sampler2D rough_tex : filter_linear_mipmap, repeat_enable;
// 程序化噪声（GDScript 里用 NoiseTexture2D 生成，可平铺）
uniform sampler2D grunge_tex : filter_linear_mipmap, repeat_enable;

uniform vec3 albedo_tint : source_color = vec3(1.0);
uniform vec3 grunge_color : source_color = vec3(0.14, 0.12, 0.10);
uniform float uv_scale = 0.25;
uniform float grunge_strength = 0.55;
// 污渍的对比度：越大越像"一块块油渍"，越小越像均匀脏。
uniform float grunge_contrast = 1.9;

void fragment() {
	vec3 world_pos = (INV_VIEW_MATRIX * vec4(VERTEX, 1.0)).xyz;
	vec2 uv = world_pos.xz * uv_scale;

	vec3 base = texture(albedo_tex, uv).rgb * albedo_tint;

	// 细噪声（颗粒感）+ 粗噪声（大片油渍），错开周期避免看出重复。
	float fine = texture(grunge_tex, uv * 0.62).r;
	float broad = texture(grunge_tex, uv * 0.11 + vec2(0.37, 0.61)).r;
	float grunge = clamp((fine * 0.45 + broad * 0.75 - 0.42) * grunge_contrast, 0.0, 1.0);
	grunge *= grunge_strength;

	// 脏的地方压暗、偏土色；干净地方保留原贴图。
	ALBEDO = mix(base, base * grunge_color * 2.4, grunge);

	float rough = texture(rough_tex, uv).r;
	ROUGHNESS = clamp(mix(rough, 0.98, grunge), 0.04, 1.0);

	// 刻意不写 NORMAL_MAP：地面本来就是一个平面，收益很小；而程序化法线是异步生成的，
	// 未就绪时采样到纯黑会把切线空间法线翻成朝下，整片地面直接变黑。
	// "脏"由 ALBEDO 压暗 + ROUGHNESS 抬高表达就够了。
}

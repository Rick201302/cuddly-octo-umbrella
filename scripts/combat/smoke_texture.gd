extends RefCounted

## 烟团粒子的软边贴图。
##
## 烟雾弹和烟雾迫击炮以前各用一套：烟雾弹有径向渐变（边缘自然），
## 迫击炮是纯色方块（近看能看出一个个多边形）。这里统一成同一张 64×64
## 径向渐变，两套烟共用，观感一致。


## 生成一张中心不透明、边缘全透明的径向渐变贴图。
## 用 GradientTexture2D 的 FILL_RADIAL，比在 GDScript 里逐像素画快得多。
static func make() -> GradientTexture2D:
	var gradient := Gradient.new()
	gradient.set_color(0, Color(1, 1, 1, 1.0))
	gradient.set_color(1, Color(1, 1, 1, 0.0))
	gradient.add_point(0.55, Color(1, 1, 1, 0.6))
	var texture := GradientTexture2D.new()
	texture.gradient = gradient
	texture.fill = GradientTexture2D.FILL_RADIAL
	texture.fill_from = Vector2(0.5, 0.5)
	texture.fill_to = Vector2(1.0, 0.5)
	texture.width = 64
	texture.height = 64
	return texture
